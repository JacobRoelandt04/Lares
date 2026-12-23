// Hand-made machines, built under target/ at test time (nothing captured from a real machine is committed):
// a hybrid laptop (Intel iGPU driving the panel + an NVIDIA dGPU that sleeps, wakes for a game, or wakes for
// nobody), an AMD desktop, a box with no GPU and no battery. Each runs through the real collector.
//
// ARMs (cargo test --features ...): arm-pollasleep must fail `sleeping_dgpu_is_never_read` and
// `sleeping_card_sensors_are_not_read`; arm-plumbing must fail `plumbing_does_not_wake_the_reader`; arm-keepnvml
// must fail `closing_ltop_lets_go_of_an_idle_dgpu` and `a_busy_dgpu_is_let_go_when_the_minute_is_quiet` (the fake
// card's node stays open after the let-go).
use ltopd::collect::Collector;
use ltopd::roots::Roots;
use serde_json::Value;
use std::fs;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};

struct M {
    dir: PathBuf,
}

impl M {
    fn new(name: &str) -> M {
        let dir = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join("fixtures").join(name);
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let m = M { dir };
        m.base();
        m
    }
    fn w(&self, rel: &str, text: &str) -> &Self {
        let p = self.dir.join(rel);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, text).unwrap();
        self
    }
    fn ln(&self, rel: &str, target: &str) -> &Self {
        let p = self.dir.join(rel);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        let _ = fs::remove_file(&p);
        symlink(target, p).unwrap();
        self
    }
    fn abs(&self, rel: &str) -> String {
        self.dir.join(rel).to_string_lossy().into_owned()
    }
    fn base(&self) {
        self.w("proc/stat", "cpu  100 0 50 800 10 0 0 0 0 0\ncpu0 50 0 25 400 5 0 0 0 0 0\ncpu1 50 0 25 400 5 0 0 0 0 0\n")
            .w("proc/meminfo", "MemTotal: 16000000 kB\nMemFree: 4000000 kB\nMemAvailable: 8000000 kB\nCached: 3000000 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n")
            .w("proc/cpuinfo", "processor\t: 0\nmodel name\t: AMD Ryzen 7 7840U w/ Radeon 780M Graphics\ncore id\t: 0\n\nprocessor\t: 1\nmodel name\t: AMD Ryzen 7 7840U w/ Radeon 780M Graphics\ncore id\t: 1\n")
            .w("proc/uptime", "1000.00 1500.00\n")
            .w("proc/loadavg", "0.50 0.40 0.30 1/100 999\n")
            .w("proc/filesystems", "nodev\tsysfs\n\text4\nnodev\tproc\n")
            .w("proc/self/mounts", "/dev/nvme0n1p2 / ext4 rw 0 0\nproc /proc proc rw 0 0\n")
            .w("proc/diskstats", " 259 0 nvme0n1 10 0 2000 0 20 0 4000 0 0 100 0\n 259 2 nvme0n1p2 10 0 2000 0 20 0 4000 0 0 100 0\n")
            .w("sys/devices/system/cpu/present", "0-1\n")
            .w("etc/passwd", "root:x:0:0::/:/bin/bash\nuser:x:1000:1000::/:/bin/bash\nother:x:1001:1001::/:/bin/bash\n")
            .w("etc/group", "wheel:x:998:user\n");
        fs::create_dir_all(self.dir.join("sys/class/drm")).unwrap();
    }
    /// A PCI GPU: its device dir under sys/devices/pci0000:00/<pci>, the DRM card link, runtime PM.
    fn gpu(&self, card: &str, pci: &str, vendor: &str, driver: &str, boot_vga: bool, status: &str, render: &str) -> String {
        let dev = format!("sys/devices/pci0000:00/{pci}");
        self.w(&format!("{dev}/vendor"), &format!("{vendor}\n"))
            .w(&format!("{dev}/device"), "0x1234\n")
            .w(&format!("{dev}/boot_vga"), if boot_vga { "1\n" } else { "0\n" })
            .w(&format!("{dev}/power/runtime_status"), &format!("{status}\n"))
            .w(&format!("{dev}/power/control"), "auto\n")
            .w(&format!("sys/bus/pci/drivers/{driver}/.keep"), "")
            .ln(&format!("{dev}/driver"), &self.abs(&format!("sys/bus/pci/drivers/{driver}")))
            .w(&format!("{dev}/drm/{card}/.keep"), "")
            .w(&format!("{dev}/drm/{render}/.keep"), "")
            .ln(&format!("sys/class/drm/{card}"), &self.abs(&format!("{dev}/drm/{card}")))
            .ln(&format!("{dev}/drm/{card}/device"), &self.abs(&dev));
        dev
    }
    fn connector(&self, card: &str, name: &str, connected: bool) {
        self.w(&format!("sys/class/drm/{card}-{name}/status"), if connected { "connected\n" } else { "disconnected\n" });
    }
    /// A process: stat, status, comm, cmdline, io; `fds` are (fd number, absolute node).
    fn proc_(&self, pid: u32, comm: &str, uid: u32, utime: u64, fds: &[(u32, &str)]) {
        let b = format!("proc/{pid}");
        self.w(&format!("{b}/stat"), &format!("{pid} ({comm}) S 1 {pid} {pid} 0 -1 0 0 0 0 0 {utime} 0 0 0 20 0 3 0 500 1000 100 0\n"))
            .w(&format!("{b}/status"), &format!("Name:\t{comm}\nPPid:\t1\nUid:\t{uid}\t{uid}\t{uid}\t{uid}\n"))
            .w(&format!("{b}/comm"), &format!("{comm}\n"))
            .w(&format!("{b}/cmdline"), &format!("/usr/bin/{comm}\0--flag\0"))
            .w(&format!("{b}/io"), "read_bytes: 4096\nwrite_bytes: 8192\n");
        fs::create_dir_all(self.dir.join(format!("{b}/fd"))).unwrap();
        for (fd, node) in fds {
            self.ln(&format!("{b}/fd/{fd}"), node);
        }
    }
    /// The collector as with ltop open (the guard alone decides, as before the watch rule).
    fn col(&self) -> Collector {
        let mut c = Collector::new(Roots::fixture(&self.dir), 1000, 60);
        c.set_open(true);
        c
    }
    /// How many fds of this test process are open on the fixture's `rel` (the fake NVML handle's nodes).
    fn open_fds(&self, rel: &str) -> usize {
        let want = self.dir.join(rel);
        fs::read_dir("/proc/self/fd").unwrap().flatten().filter(|e| fs::read_link(e.path()).ok().as_deref() == Some(want.as_path())).count()
    }
}

fn gpu<'a>(t: &'a Value, id: &str) -> &'a Value {
    t["gpus"].as_array().unwrap().iter().find(|g| g["id"] == id).unwrap_or_else(|| panic!("no {id} in {}", t["gpus"]))
}

/// The hybrid laptop with the NVIDIA card in `status`, held by `holders` (comm list) on /dev/nvidia0.
fn hybrid(name: &str, status: &str, holders: &[&str]) -> M {
    let m = M::new(name);
    m.gpu("card1", "0000:00:02.0", "0x8086", "i915", true, "active", "renderD128");
    m.connector("card1", "eDP-1", true);
    let nv = m.gpu("card0", "0000:01:00.0", "0x10de", "nvidia", false, status, "renderD129");
    m.connector("card0", "HDMI-A-1", false);
    m.w("proc/driver/nvidia/gpus/0000:01:00.0/information", "Model: Some GPU\nDevice Minor: 0\n");
    m.w("fake/nvml-0000:01:00.0.json", r#"{"name":"GeForce Test","util":42,"vramUsed":1000,"vramTotal":8000,"tempC":55,"procs":[[201,40,500]]}"#);
    // A hwmon on the NVIDIA card (as amdgpu has): must not be read while it sleeps.
    m.w(&format!("{nv}/hwmon/hwmon9/name"), "dgpu\n").w(&format!("{nv}/hwmon/hwmon9/temp1_input"), "66000\n");
    m.ln("sys/class/hwmon/hwmon9", &m.abs(&format!("{nv}/hwmon/hwmon9")));
    m.ln(&format!("{nv}/hwmon/hwmon9/device"), &m.abs(&nv));
    m.proc_(100, "Hyprland", 1000, 10, &[(5, "/dev/dri/card1"), (6, "/dev/dri/card0")]);
    m.proc_(300, "ltopd", 0, 1, &[(4, "/dev/nvidia0")]);
    for (i, h) in holders.iter().enumerate() {
        m.proc_(200 + i as u32 + 1, h, 1000, 5, &[(7, "/dev/nvidia0")]);
    }
    m
}

#[test]
fn sleeping_dgpu_is_never_read() {
    let m = hybrid("asleep", "suspended", &["blender"]);
    let mut c = m.col();
    let t = c.beat(1000, true, true);
    let g = gpu(&t, "card0");
    assert_eq!(g["state"], "asleep", "{g}");
    assert!(g.get("util").is_none(), "a sleeping card was read: {g}");
}

#[test]
fn sleeping_card_sensors_are_not_read() {
    let m = hybrid("asleep-sensors", "suspended", &[]);
    let mut c = m.col();
    let t = c.beat(1000, false, true);
    let s = t["sensors"]["temps"].as_array().unwrap().iter().find(|s| s["chip"] == "dgpu").expect("sensor listed").clone();
    assert!(s["c"].is_null(), "the sleeping card's hwmon was read: {s}");
}

#[test]
fn plumbing_does_not_wake_the_reader() {
    // Awake, held only by Hyprland and ltopd itself: it is falling asleep, ltopd must not keep it up.
    let m = hybrid("plumbing", "active", &[]);
    let mut c = m.col();
    c.beat(1000, false, true);
    let t = c.beat(2000, false, true);
    let g = gpu(&t, "card0");
    assert_eq!(g["state"], "idle", "{g}");
    assert!(g.get("util").is_none(), "{g}");
}

#[test]
fn a_real_user_lets_it_be_read() {
    let m = hybrid("user", "active", &["blender"]);
    let mut c = m.col();
    let t = c.beat(1000, true, true);
    let g = gpu(&t, "card0");
    assert_eq!(g["state"], "read", "{g}");
    assert_eq!(g["util"], 42);
    assert_eq!(g["users"], serde_json::json!(["blender"]));
    // NVML's per-process share reaches the row.
    let row = t["procs"]["rows"].as_array().unwrap().iter().find(|r| r[0] == 201).unwrap().clone();
    assert_eq!(row[9], 40.0);
    assert_eq!(row[10], 500);
}

#[test]
fn igpu_driving_the_panel_is_read_and_named() {
    let m = hybrid("igpu", "suspended", &[]);
    let mut c = m.col();
    let t = c.beat(1000, false, true);
    let g = gpu(&t, "card1");
    assert_eq!(g["state"], "read");
    assert_eq!(g["display"], true);
    assert_eq!(g["vendor"], "intel");
}

#[test]
fn amd_desktop_and_fdinfo_shares() {
    let m = M::new("amd");
    let dev = m.gpu("card0", "0000:03:00.0", "0x1002", "amdgpu", true, "active", "renderD128");
    m.connector("card0", "DP-1", true);
    m.w(&format!("{dev}/gpu_busy_percent"), "37\n")
        .w(&format!("{dev}/mem_info_vram_used"), "2000\n")
        .w(&format!("{dev}/mem_info_vram_total"), "8000\n")
        .w(&format!("{dev}/hwmon/hwmon2/temp1_input"), "51000\n");
    m.proc_(400, "game", 1000, 10, &[(9, "/dev/dri/renderD128")]);
    let fdinfo = |ns: u64| format!("drm-driver:\tamdgpu\ndrm-client-id:\t7\ndrm-engine-gfx:\t{ns} ns\ndrm-memory-vram:\t2048 KiB\n");
    m.w("proc/400/fdinfo/9", &fdinfo(1_000_000_000));
    let mut c = m.col();
    let t1 = c.beat(1000, true, true);
    assert_eq!(gpu(&t1, "card0")["util"], 37);
    assert_eq!(gpu(&t1, "card0")["tempC"], 51);
    // 250 ms of gfx time in a 1000 ms beat: 25 %.
    m.w("proc/400/fdinfo/9", &fdinfo(1_250_000_000));
    let t2 = c.beat(2000, true, true);
    let row = t2["procs"]["rows"].as_array().unwrap().iter().find(|r| r[0] == 400).unwrap().clone();
    assert_eq!(row[9], 25.0, "{row:?}");
    assert_eq!(row[10], 2048 * 1024);
}

#[test]
fn intel_guc_zero_engine_time_is_a_dash_not_zero() {
    let m = M::new("guc");
    m.gpu("card1", "0000:00:02.0", "0x8086", "i915", true, "active", "renderD128");
    m.connector("card1", "eDP-1", true);
    m.proc_(500, "browser", 1000, 10, &[(3, "/dev/dri/renderD128")]);
    m.w("proc/500/fdinfo/3", "drm-driver:\ti915\ndrm-client-id:\t3\ndrm-engine-render:\t0 ns\ndrm-resident-system0:\t1024 KiB\n");
    let mut c = m.col();
    c.beat(1000, true, true);
    let t = c.beat(2000, true, true);
    let row = t["procs"]["rows"].as_array().unwrap().iter().find(|r| r[0] == 500).unwrap().clone();
    assert!(row[9].is_null(), "an unattributed share must be null: {row:?}");
    assert_eq!(row[10], 1024 * 1024);
}

#[test]
fn no_gpu_no_battery_and_cpu_percent() {
    let m = M::new("bare");
    let mut c = m.col();
    let t1 = c.beat(1000, true, true);
    assert_eq!(t1["gpus"], serde_json::json!([]));
    assert!(t1["sensors"]["battery"].is_null());
    assert_eq!(t1["cpu"]["total"], 0.0);
    assert_eq!(c.cpu.name, "Ryzen 7 7840U");
    // +60 busy, +40 idle on the machine line: 60 %.
    m.w("proc/stat", "cpu  140 0 70 840 10 0 0 0 0 0\ncpu0 80 0 40 420 5 0 0 0 0 0\ncpu1 60 0 30 420 5 0 0 0 0 0\n");
    let t2 = c.beat(2000, false, true);
    assert_eq!(t2["cpu"]["total"], 60.0);
    assert_eq!(t2["cpu"]["cores"], serde_json::json!([69.2, 42.9]));
    // Disks: the root mount with its device, devices box needs a device/ link (none here).
    assert_eq!(t2["mem"]["disks"][0]["mount"], "/");
    assert_eq!(t2["mem"]["disks"][0]["dev"], Value::Null, "no /sys/class/block entry in this fixture");
}

#[test]
fn history_holds_the_totals() {
    let m = M::new("hist");
    let mut c = m.col();
    for i in 1..=5 {
        c.beat(i * 1000, false, true);
    }
    let h = c.history.dump();
    assert_eq!(h["len"], 5);
    assert_eq!(h["series"]["cpu.total"].as_array().unwrap().len(), 5);
    assert!(h["series"]["mem.used"][4].as_f64().unwrap() > 49.0);
}

#[test]
fn signals_follow_kill_and_ask_a_password_for_others() {
    let m = M::new("sig");
    m.proc_(600, "mine", 1000, 1, &[]);
    m.proc_(601, "theirs", 1001, 1, &[]);
    let r = Roots::fixture(&m.dir);
    assert!(ltopd::signal::decide(&r, 1000, 600, 15, None).is_ok());
    let a = ltopd::signal::decide(&r, 1000, 601, 15, None).unwrap_err();
    assert_eq!(a["needs"], "password");
    assert!(ltopd::signal::decide(&r, 1000, 601, 15, Some(true)).is_ok());
    // Not an administrator: refused without a password prompt.
    let b = ltopd::signal::decide(&r, 1001, 600, 15, None).unwrap_err();
    assert!(b.get("needs").is_none(), "{b}");
    // pid 1 and gone processes.
    assert!(ltopd::signal::decide(&r, 0, 1, 9, None).is_err());
    assert_eq!(ltopd::signal::decide(&r, 1000, 9999, 15, None).unwrap_err()["why"], "the process is gone");
    let _ = Path::new("");
}

#[test]
fn firmware_sensors_are_read_on_a_slow_beat() {
    // An ACPI thermal zone (an EC evaluation per read) and an NVMe drive (an admin command) beside a plain coretemp.
    let m = M::new("slow");
    m.w("sys/devices/virtual/thermal/thermal_zone0/hwmon1/name", "acpitz\n")
        .w("sys/devices/virtual/thermal/thermal_zone0/hwmon1/temp1_input", "40000\n");
    m.ln("sys/class/hwmon/hwmon1", &m.abs("sys/devices/virtual/thermal/thermal_zone0/hwmon1"));
    let nvme = "sys/devices/pci0000:00/0000:00:06.0/nvme/nvme0";
    m.w(&format!("{nvme}/hwmon2/name"), "nvme\n").w(&format!("{nvme}/hwmon2/temp1_input"), "30000\n");
    m.ln("sys/class/hwmon/hwmon2", &m.abs(&format!("{nvme}/hwmon2")));
    m.ln(&format!("{nvme}/hwmon2/device"), &m.abs(nvme));
    m.w("sys/devices/platform/coretemp.0/hwmon3/name", "coretemp\n")
        .w("sys/devices/platform/coretemp.0/hwmon3/temp1_input", "50000\n")
        .w("sys/devices/platform/coretemp.0/hwmon3/temp1_label", "Package id 0\n");
    m.ln("sys/class/hwmon/hwmon3", &m.abs("sys/devices/platform/coretemp.0/hwmon3"));
    let c_of = |t: &Value, chip: &str| t["sensors"]["temps"].as_array().unwrap().iter().find(|s| s["chip"] == chip).unwrap()["c"].clone();
    let set = |v: i64| {
        m.w("sys/devices/virtual/thermal/thermal_zone0/hwmon1/temp1_input", &format!("{v}000\n"))
            .w(&format!("{nvme}/hwmon2/temp1_input"), &format!("{}000\n", v - 10))
            .w("sys/devices/platform/coretemp.0/hwmon3/temp1_input", &format!("{}000\n", v + 10));
    };
    // Nobody attached: beat 1 reads everything, beats 2-9 keep the slow ones, beat 10 reads them again.
    let mut c = m.col();
    c.beat(1000, false, false);
    set(60);
    let t2 = c.beat(2000, false, false);
    assert_eq!(c_of(&t2, "acpitz"), 40, "the ACPI zone was read off its beat: {t2}");
    assert_eq!(c_of(&t2, "nvme"), 30, "the NVMe drive was read off its beat");
    assert_eq!(c_of(&t2, "coretemp"), 70, "a plain sensor is read every beat");
    for i in 3..=9 {
        c.beat(i * 1000, false, false);
    }
    let t10 = c.beat(10_000, false, false);
    assert_eq!(c_of(&t10, "acpitz"), 60);
    assert_eq!(c_of(&t10, "nvme"), 50);
    // Attended with ltop closed (the shell's history connection, always there on the desktop): still every 10th
    // (round 4; round 3 read them every 2nd beat for any client).
    set(80);
    let t11 = c.beat(11_000, false, true);
    assert_eq!(c_of(&t11, "acpitz"), 60);
    let t12 = c.beat(12_000, false, true);
    assert_eq!(c_of(&t12, "acpitz"), 60, "a closed ltop read the ACPI zone on the watched beat");
    // Watched (ltop open): every 2nd beat.
    let t13 = c.beat(13_000, true, true);
    assert_eq!(c_of(&t13, "acpitz"), 60);
    let t14 = c.beat(14_000, true, true);
    assert_eq!(c_of(&t14, "acpitz"), 80);
}

#[test]
fn a_sub_beat_carries_no_history_and_repeats_the_slow_sources() {
    let m = hybrid("subbeat", "active", &["blender"]);
    let mut c = m.col();
    let t1 = c.beat_at(1000, true, true, true);
    assert!(t1.get("h").is_some(), "a whole beat carries its sample");
    assert_eq!(t1["whole"], true);
    let t2 = c.beat_at(1250, true, true, false);
    assert!(t2.get("h").is_none(), "a sub-beat carried a history sample: the ring would run 4x fast");
    assert_eq!(t2["whole"], false);
    assert_eq!(t2["gpus"], t1["gpus"], "the GPUs are read once a whole beat");
    assert_eq!(c.whole, 1, "a sub-beat moved the slow cadences' clock");
    assert!(t2["procs"].is_object(), "the processes are read on a sub-beat");
    let t3 = c.beat_at(2000, true, true, true);
    assert!(t3.get("h").is_some());
    assert_eq!(c.whole, 2);
}

// ---- the watch rule (guard.rs Watch; the user's rule, 2026-12-19) ------------------------------------------------

fn set_util(m: &M, util: u32) {
    m.w("fake/nvml-0000:01:00.0.json", &format!(r#"{{"name":"GeForce Test","util":{util},"vramUsed":1000,"vramTotal":8000}}"#));
}

#[test]
fn closing_ltop_lets_go_of_an_idle_dgpu() {
    let m = hybrid("watch-idle", "active", &["ollama"]);
    m.w("dev/nvidia0", "");
    set_util(&m, 5);
    let mut c = m.col();
    let t = c.beat(1000, false, true);
    assert_eq!(gpu(&t, "card0")["state"], "read");
    assert_eq!(m.open_fds("dev/nvidia0"), 1, "the NVML handle (the fake node) is held while it is read");
    c.set_open(false);
    let t = c.beat(2000, false, true);
    let g = gpu(&t, "card0");
    assert_eq!(g["state"], "idle", "{g}");
    assert_eq!(g["letGo"], true, "{g}");
    assert!(g.get("util").is_none(), "{g}");
    assert_eq!(m.open_fds("dev/nvidia0"), 0, "a let-go left the card's node open: ltopd would keep the dGPU awake");
    // Still held by a real user, it is not read again before resumeS (10 s) has passed since the let-go.
    for i in 3..12 {
        let t = c.beat(i * 1000, false, true);
        assert_eq!(gpu(&t, "card0")["state"], "idle", "beat {i}");
    }
    let t = c.beat(12_000, false, true);
    assert_eq!(gpu(&t, "card0")["state"], "read", "a real holder for resumeS: watched again");
    assert_eq!(m.open_fds("dev/nvidia0"), 1);
}

#[test]
fn a_busy_dgpu_is_let_go_when_the_minute_is_quiet() {
    let m = hybrid("watch-busy", "active", &["ollama"]);
    m.w("dev/nvidia0", "");
    set_util(&m, 90);
    let mut c = m.col();
    let mut now = 0;
    for _ in 0..60 {
        now += 1000;
        c.beat(now, false, true);
    }
    c.set_open(false);
    for _ in 0..30 {
        now += 1000;
        let t = c.beat(now, false, true);
        assert_eq!(gpu(&t, "card0")["state"], "read", "busy: watched after the close (t={now})");
    }
    set_util(&m, 0);
    let mut let_go_at = None;
    for _ in 0..70 {
        now += 1000;
        let t = c.beat(now, false, true);
        if gpu(&t, "card0")["state"] == "idle" {
            let_go_at = Some(now);
            break;
        }
        assert_eq!(m.open_fds("dev/nvidia0"), 1);
    }
    assert!(let_go_at.is_some(), "a quiet minute never let go");
    assert_eq!(m.open_fds("dev/nvidia0"), 0, "the let-go left the card's node open");
}

#[test]
fn closed_from_the_start_a_busy_dgpu_is_watched_after_resume_s() {
    let m = hybrid("watch-start", "active", &["ollama"]);
    set_util(&m, 90);
    let mut c = Collector::new(Roots::fixture(&m.dir), 1000, 60);
    for i in 1..=10 {
        let t = c.beat(i * 1000, false, true);
        assert_eq!(gpu(&t, "card0")["state"], "idle", "beat {i}");
    }
    let t = c.beat(11_000, false, true);
    assert_eq!(gpu(&t, "card0")["util"], 90, "a card awake 10 s for a real holder is watched, ltop closed");
}

#[test]
fn dgpu_only_mode_is_read_closed() {
    // The MUX's dGPU-only mode: the NVIDIA card is the boot GPU and drives the panel. It never sleeps: read always.
    let m = M::new("watch-dgpuonly");
    m.gpu("card0", "0000:01:00.0", "0x10de", "nvidia", true, "active", "renderD128");
    m.connector("card0", "eDP-1", true);
    m.w("proc/driver/nvidia/gpus/0000:01:00.0/information", "Device Minor: 0\n");
    set_util(&m, 3);
    let mut c = Collector::new(Roots::fixture(&m.dir), 1000, 60);
    let t = c.beat(1000, false, true);
    assert_eq!(gpu(&t, "card0")["util"], 3, "{}", gpu(&t, "card0"));
}

#[test]
fn a_connector_with_no_crtc_drives_nothing() {
    // NVIDIA keeps a pulled HDMI `connected`; its `enabled` says disabled: the card is not kept read for it.
    let m = hybrid("stale-hdmi", "active", &[]);
    m.connector("card0", "HDMI-A-1", true);
    m.w("sys/class/drm/card0-HDMI-A-1/enabled", "disabled\n");
    let mut c = m.col();
    let t = c.beat(1000, false, true);
    let g = gpu(&t, "card0");
    assert_eq!(g["display"], false, "{g}");
    assert_eq!(g["state"], "idle", "{g}");
    m.w("sys/class/drm/card0-HDMI-A-1/enabled", "enabled\n");
    let t = c.beat(2000, false, true);
    assert_eq!(gpu(&t, "card0")["display"], true);
    assert_eq!(gpu(&t, "card0")["state"], "read");
}

// ---- the machine's total power ----------------------------------------------------------------------------------

#[test]
fn total_power_from_psys_with_its_wrap() {
    let m = M::new("power-psys");
    m.w("sys/class/powercap/intel-rapl:0/name", "package-0\n").w("sys/class/powercap/intel-rapl:0/energy_uj", "5\n");
    m.w("sys/class/powercap/intel-rapl:1/name", "psys\n")
        .w("sys/class/powercap/intel-rapl:1/max_energy_range_uj", "1000000000\n")
        .w("sys/class/powercap/intel-rapl:1/energy_uj", "999000000\n");
    let mut c = m.col();
    let t = c.beat(1000, false, true);
    assert_eq!(t["power"], serde_json::json!({ "totalW": null, "source": "psys" }), "no delta on the first beat");
    m.w("sys/class/powercap/intel-rapl:1/energy_uj", "11000000\n"); // wrapped: 1e6 + 11e6 uJ over 1 s
    let t = c.beat(2000, false, true);
    assert_eq!(t["power"]["totalW"], 12.0);
    assert_eq!(t["h"]["power.total"], 12.0, "the history keeps the total");
    let s = c.beat_at(2250, false, true, false);
    assert_eq!(s["power"], t["power"], "a sub-beat repeats the whole beat's power");
}

#[test]
fn total_power_from_a_psu_chip_never_a_battery_or_a_gpu() {
    let m = M::new("power-psu");
    m.w("sys/class/hwmon/hwmon1/name", "amdgpu\n").w("sys/class/hwmon/hwmon1/power1_input", "50000000\n");
    m.w("sys/class/hwmon/hwmon2/name", "BAT0\n").w("sys/class/hwmon/hwmon2/power1_input", "20000000\n");
    let mut c = m.col();
    let t = c.beat(1000, false, true);
    assert_eq!(t["power"], serde_json::json!({ "totalW": null, "source": null }), "a GPU's or a battery's draw is no total");
    let m = M::new("power-psu2");
    m.w("sys/class/hwmon/hwmon1/name", "amdgpu\n").w("sys/class/hwmon/hwmon1/power1_input", "50000000\n");
    m.w("sys/class/hwmon/hwmon3/name", "corsairpsu\n").w("sys/class/hwmon/hwmon3/power1_input", "123456789\n");
    let mut c = m.col();
    let t = c.beat(1000, false, true);
    assert_eq!(t["power"], serde_json::json!({ "totalW": 123.5, "source": "hwmon:corsairpsu" }));
}

#[test]
fn a_quiet_single_thread_keeps_its_row() {
    // THE QUIET PROCESS: a single-threaded process whose schedstat run time stood still is not read again (its stat
    // here changes behind the daemon's back, which a real one cannot do without running), until it runs or QUIET_MS.
    let m = M::new("quiet");
    m.proc_(700, "idle", 1000, 10, &[]);
    let stat = |utime: u64, nice: i64, threads: u64| {
        m.w("proc/700/stat", &format!("700 (idle) S 1 700 700 0 -1 0 0 0 0 0 {utime} 0 0 0 20 {nice} {threads} 0 500 1000 100 0\n"));
    };
    stat(10, 0, 1);
    m.w("proc/700/schedstat", "5000 0 1\n");
    let row = |t: &Value| t["procs"]["rows"].as_array().unwrap().iter().find(|r| r[0] == 700).cloned().unwrap();
    let mut c = m.col();
    c.beat(1000, true, true);
    c.beat(2000, true, true); // learns the run time
    stat(20, 5, 1);
    let r3 = row(&c.beat(3000, true, true));
    assert_eq!(r3[13], 10, "a process that did not run was read again: {r3}");
    assert_eq!(r3[3], 0.0);
    m.w("proc/700/schedstat", "6000 0 2\n");
    let r4 = row(&c.beat(4000, true, true));
    assert_eq!(r4[13], 20, "a process that ran kept its old row: {r4}");
    assert_eq!(r4[6], 5);
    // Unchanged again, but past QUIET_MS: read (a nice set from outside, pages reclaimed).
    stat(20, 7, 1);
    c.beat(5000, true, true);
    let r = row(&c.beat(15_000, true, true));
    assert_eq!(r[6], 7, "the backstop never read the quiet process: {r}");
    // More than one thread: always read (schedstat names only the leader). Making threads is running.
    stat(30, 7, 4);
    m.w("proc/700/schedstat", "7000 0 3\n");
    c.beat(16_000, true, true);
    stat(40, 7, 4);
    let r = row(&c.beat(17_000, true, true));
    assert_eq!(r[13], 40, "a thread group was taken for quiet by its leader: {r}");
}
