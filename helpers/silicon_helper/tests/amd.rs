//! An AMD machine: turbo is cpufreq's own `boost`, the EPP list shrinks under one governor, the sensor is `k10temp`, and the power
//! limits are the laptop maker's (asus-armoury) or nobody's. No such machine was at hand: the trees are written after the kernel's
//! own sources (amd-pstate, cpufreq and asus-armoury of 7.3).

mod common;
use common::*;

const CPU: &str = "devices/system/cpu";
const BOOST: &str = "devices/system/cpu/cpufreq/boost";
const PROFILE: &str = "devices/platform/synth-wmi/platform-profile/platform-profile-1/profile";
const ARMOURY: &str = "devices/virtual/firmware-attributes/asus-armoury";
const POLICIES: [u32; 4] = [0, 1, 3, 7];
const EPPS: &str = "default performance balance_performance balance_power power custom dynamic";

fn policy(n: u32, file: &str) -> String {
    format!("{CPU}/cpufreq/policy{n}/{file}")
}

/// amd-pstate in its active mode, on a laptop whose maker offers no power limit.
fn amd() -> Sandbox {
    let sb = Sandbox::new("synth_base");
    sb.remove(&format!("{CPU}/intel_pstate"));
    sb.remove("devices/virtual/powercap/intel-rapl-mmio");
    // AMD's package zone has the one constraint
    let rapl = "devices/virtual/powercap/intel-rapl/intel-rapl:0";
    for n in [1, 2] {
        for file in ["name", "power_limit_uw", "max_power_uw", "time_window_us"] {
            let rel = format!("{rapl}/constraint_{n}_{file}");
            if sb.sys(&rel).exists() {
                sb.remove(&rel);
            }
        }
    }
    sb.set("class/hwmon/hwmon2/name", "k10temp");
    sb.set(BOOST, "1");
    for n in POLICIES {
        sb.set(&policy(n, "boost"), "1");
        sb.set(&policy(n, "energy_performance_available_preferences"), EPPS);
    }
    sb
}

fn limit(sb: &Sandbox, name: &str, now: u32, min: u32, own: u32, max: u32) {
    for (file, v) in [("current", now), ("min", min), ("default", own), ("max", max)] {
        sb.set(&format!("{ARMOURY}/attributes/{name}/{file}_value"), &v.to_string());
    }
}

/// asus-armoury's limits beside whatever else `sb` has: SPL 15 to 45 W, SPPT 35 to 65 W.
fn armoury(sb: Sandbox) -> Sandbox {
    limit(&sb, "ppt_pl1_spl", 45, 15, 45, 80);
    limit(&sb, "ppt_pl2_sppt", 65, 35, 65, 80);
    limit(&sb, "ppt_pl3_fppt", 80, 35, 80, 80);
    let class = sb.sys("class/firmware-attributes");
    std::fs::create_dir_all(&class).unwrap();
    let link = class.join("asus-armoury");
    if !link.exists() {
        std::os::unix::fs::symlink(format!("../../{ARMOURY}"), link).unwrap();
    }
    sb
}

fn asus() -> Sandbox {
    armoury(amd())
}

fn now(sb: &Sandbox, name: &str) -> String {
    sb.read(&format!("{ARMOURY}/attributes/{name}/current_value"))
}

#[test]
fn amd_pstate_has_everything_but_the_limits() {
    let sb = amd();
    let r = sb.status();
    let s = r.status();
    for (f, there) in
        [("profile", true), ("epp", true), ("turbo", true), ("governor", true), ("maxPerfPct", false), ("caps", false)]
    {
        assert_eq!(s.at(&format!("features.{f}")).bool(), there, "{f}");
    }
    assert_eq!(s.at("lists.epps").strs(), ["performance", "balance_performance", "balance_power", "power"]);
    assert!(s.at("values.caps").is_null());
    assert_eq!(s.at("paths.coretemp").str(), sb.sys("class/hwmon/hwmon2").display().to_string());
    let r = sb.run(&["apply", "pl1_w=30"]);
    r.expect(2);
    assert_eq!(r.code_of("pl1W"), "absent");
}

#[test]
fn turbo_is_written_the_right_way_round_and_to_the_one_file_for_all() {
    let sb = amd();
    assert!(sb.status().status().at("values.turbo").bool());
    let r = sb.run(&["apply", "turbo=0"]);
    r.expect(0);
    assert_eq!(sb.read(BOOST), "0");
    assert!(!r.result("turbo").at("got").bool());
    assert_eq!(sb.read(&policy(3, "boost")), "1", "the kernel brings the copies along, the helper does not write them");
    assert!(!sb.status().status().at("values.turbo").bool());
    sb.run(&["apply", "turbo=1"]).expect(0);
    assert_eq!(sb.read(BOOST), "1");
    let r = sb.run_env(&["apply", "turbo=0"], &[("SILICON_TEST_FAULTS", "turbo:clamp:1")]);
    r.expect(1);
    assert_eq!(r.code_of("turbo"), "mismatch");
}

#[test]
fn turbo_that_every_core_has_off_is_off_whatever_the_file_for_all_says() {
    let sb = amd();
    for n in POLICIES {
        sb.set(&policy(n, "boost"), "0");
    }
    assert!(!sb.status().status().at("values.turbo").bool());
    sb.set(&policy(7, "boost"), "1");
    assert!(sb.status().status().at("values.turbo").bool(), "a core without turbo does not switch the others off");
    // a kernel without the copies
    for n in POLICIES {
        sb.remove(&policy(n, "boost"));
    }
    assert!(sb.status().status().at("values.turbo").bool());
    sb.set(BOOST, "yes");
    assert!(!sb.status().status().at("features.turbo").bool(), "a text that is neither is no switch");
}

#[test]
fn the_performance_governor_shortens_the_epp_list_and_a_switch_still_gets_out_of_it() {
    let sb = amd();
    for n in POLICIES {
        sb.set(&policy(n, "scaling_governor"), "performance");
        sb.set(&policy(n, "energy_performance_available_preferences"), "performance");
        sb.set(&policy(n, "energy_performance_preference"), "performance");
    }
    let r = sb.status();
    assert_eq!(r.status().at("lists.epps").strs(), ["performance", "balance_performance", "balance_power", "power"]);
    assert!(r.status().at("limits.eppLocked").bool());
    let r = sb.run(&["apply", "epp=power"]);
    r.expect(2);
    assert_eq!(r.code_of("epp"), "locked");
    sb.run(&["apply", "profile=low-power", "governor=powersave", "epp=power", "turbo=0"]).expect(0);
    assert_eq!(sb.read(&policy(7, "energy_performance_preference")), "power");
    // the short list under another governor is the kernel's word
    assert_eq!(sb.status().status().at("lists.epps").strs(), ["performance"]);
}

#[test]
fn asus_limits_are_read_and_written_in_watts_with_a_floor_of_their_own() {
    let sb = asus();
    let r = sb.status();
    let s = r.status();
    assert!(s.at("features.caps").bool());
    assert_eq!((s.at("values.caps.pl1W").num(), s.at("values.caps.pl2W").num()), (45.0, 65.0));
    assert!(s.at("values.caps.zones").is_null());
    assert_eq!((s.at("limits.capFloorW.pl1").num(), s.at("limits.capFloorW.pl2").num()), (15.0, 35.0));
    assert_eq!((s.at("limits.capCeilW.pl1").num(), s.at("limits.capCeilW.pl2").num()), (45.0, 65.0));

    let r = sb.run(&["apply", "pl1_w=30", "pl2_w=50"]);
    r.expect(0);
    assert_eq!(r.result("pl1W").at("got").num(), 30.0);
    assert_eq!((now(&sb, "ppt_pl1_spl").as_str(), now(&sb, "ppt_pl2_sppt").as_str()), ("30", "50"));
    assert_eq!(now(&sb, "ppt_pl3_fppt"), "80", "the peak is nobody's to set");

    let before = sb.snapshot();
    for (words, why) in [
        (&["apply", "pl1_w=14"][..], "below the 15 W floor"),
        (&["apply", "pl2_w=34"], "below the 35 W floor"),
        (&["apply", "pl1_w=46"], "above the firmware's 45 W"),
        (&["apply", "pl1_w=30.5"], "whole watts"),
        (&["apply", "pl1_w=44", "pl2_w=40"], "above PL2 (40 W)"),
    ] {
        let r = sb.run(words);
        r.expect(2);
        assert!(r.stdout.contains(why), "{words:?}: {}", r.stdout);
    }
    assert_untouched(&before, &sb.snapshot());
}

#[test]
fn a_profile_switch_hands_the_limits_back_and_writes_nothing_where_none_was_asked() {
    let sb = asus();
    let before = sb.snapshot();
    let r = sb.run(&["apply", "pl1_w=firmware", "pl2_w=firmware"]);
    r.expect(0);
    assert_eq!(r.result("pl1W").at("got").num(), 45.0);
    assert_untouched(&before, &sb.snapshot());

    sb.run(&["apply", "pl1_w=20"]).expect(0);
    let r = sb.run(&["apply", "profile=performance", "pl1_w=firmware", "pl2_w=firmware"]);
    r.expect(0);
    assert_eq!((sb.read(PROFILE).as_str(), now(&sb, "ppt_pl1_spl").as_str()), ("performance", "45"));
    assert_eq!(r.result("profile").at("got").str(), "performance");

    // a switch that does not name them keeps them
    sb.run(&["apply", "pl1_w=20"]).expect(0);
    let r = sb.run(&["apply", "profile=balanced"]);
    r.expect(0);
    assert_eq!(r.result("profile").at("got").str(), "balanced");
    assert_eq!(now(&sb, "ppt_pl1_spl"), "20");
}

#[test]
fn rapl_goes_first_and_a_limit_without_room_is_no_limit() {
    let sb = asus();
    limit(&sb, "ppt_pl2_sppt", 65, 65, 65, 65);
    assert!(!sb.status().status().at("features.caps").bool());

    // an Intel ASUS has both: the package zones are the ones it always had
    let sb = armoury(Sandbox::new("synth_base")).with_caps();
    let r = sb.status();
    assert_eq!(r.status().at("limits.capFloorW").num(), 8.0);
    assert_eq!(r.status().at("values.caps.zones.msr.pl1W").num(), 30.0);
}

#[test]
fn a_boot_applies_a_stored_limit_and_records_none() {
    let sb = asus();
    sb.run(&["set-boot", "profile=low-power", "turbo=0", "pl1_w=25"]).expect(0);
    assert_eq!(now(&sb, "ppt_pl1_spl"), "45", "set-boot only stores");
    sb.new_boot(BOOT_B);
    sb.boot_apply();
    assert_eq!((now(&sb, "ppt_pl1_spl").as_str(), sb.read(BOOST).as_str()), ("25", "0"));
    assert!(!sb.has_state("firmware_caps.json"));
}

#[test]
fn the_panel_on_amds_graphics_is_hybrid() {
    let sb = Sandbox::new("synth_base");
    sb.set("devices/pci0000:00/0000:00:02.0/vendor", "0x1002");
    assert_eq!(sb.status().status().at("mux.wiringNow").str(), "hybrid");
    sb.rewire("dgpu");
    assert_eq!(sb.status().status().at("mux.wiringNow").str(), "dgpu");
}
