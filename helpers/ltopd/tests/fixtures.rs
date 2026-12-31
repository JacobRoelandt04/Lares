// Hand-made machines, built under target/ at test time (nothing captured from a real machine is committed):
// a hybrid laptop (Intel iGPU driving the panel + an NVIDIA dGPU that sleeps, wakes for a game, or wakes for
// nobody), an AMD desktop, a box with no GPU and no battery. Each runs through the real collector.
//
// ARMs (cargo test --features ...): arm-pollasleep must fail `sleeping_dgpu_is_never_read` and
// `sleeping_card_sensors_are_not_read`; arm-plumbing must fail `plumbing_does_not_wake_the_reader`; arm-keepnvml
// must fail `closing_ltop_lets_go_of_an_idle_dgpu` and `a_busy_dgpu_is_let_go_when_the_minute_is_quiet` (the fake
// card's node stays open after the let-go).
use ltopd::collect::{Collector, Look, Pace};
use ltopd::roots::Roots;
use ltopd::tasks::Ask;
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::symlink;
use std::path::PathBuf;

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
            .w("proc/net/dev", "Inter-| Receive | Transmit\n face |bytes packets|bytes\n    lo: 9 0 0 0 0 0 0 0 9 0 0 0 0 0 0 0\n  eth0: 5000 9 0 0 0 0 0 0 700 9 0 0 0 0 0 0\n")
            .w("sys/devices/system/cpu/present", "0-1\n")
            .w("etc/passwd", "root:x:0:0::/:/bin/bash\nuser:x:1000:1000::/:/bin/bash\nother:x:1001:1001::/:/bin/bash\n")
            .w("etc/group", "wheel:x:998:user\n");
        fs::create_dir_all(self.dir.join("sys/class/drm")).unwrap();
    }
    /// A PCI GPU: its device dir under sys/devices/pci0000:00/<pci>, the DRM card link, runtime PM.
    fn gpu(
        &self,
        card: &str,
        pci: &str,
        vendor: &str,
        driver: &str,
        boot_vga: bool,
        status: &str,
        render: &str,
    ) -> String {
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
        self.w(
            &format!("sys/class/drm/{card}-{name}/status"),
            if connected { "connected\n" } else { "disconnected\n" },
        );
    }
    /// A process: stat, status, comm, cmdline, io; `fds` are (fd number, absolute node).
    fn proc_(&self, pid: u32, comm: &str, uid: u32, utime: u64, fds: &[(u32, &str)]) {
        let b = format!("proc/{pid}");
        self.w(
            &format!("{b}/stat"),
            &format!("{pid} ({comm}) S 1 {pid} {pid} 0 -1 0 0 0 0 0 {utime} 0 0 0 20 0 3 0 500 1000 100 0\n"),
        )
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
        fs::read_dir("/proc/self/fd")
            .unwrap()
            .flatten()
            .filter(|e| fs::read_link(e.path()).ok().as_deref() == Some(want.as_path()))
            .count()
    }
}

const EVERY: Ask = Ask { io: true, net: true, fds: true };

fn look(c: &mut Collector, now: u64, pace: Pace, l: Look) -> Value {
    let mut line = c.beat(now, pace, Some(&l)).expect("a look gives a tick");
    line.push(b'}');
    serde_json::from_slice(&line).unwrap()
}

/// A tick of everything there is, and one of the totals alone.
fn full(c: &mut Collector, now: u64) -> Value {
    look(c, now, Pace::Whole, Look { sensors: true, procs: Some(EVERY), every_row: true })
}

fn totals(c: &mut Collector, now: u64) -> Value {
    look(c, now, Pace::Whole, Look::default())
}

/// A beat with nobody looking.
fn closed(c: &mut Collector, now: u64) {
    assert!(c.beat(now, Pace::Whole, None).is_none(), "nobody looks: nothing is written");
}

/// The history's rows after the first `have`, by series.
fn past(c: &Collector, have: u64) -> Value {
    let mut o = vec![b'{'];
    c.history.past(have, &mut o);
    o.push(b'}');
    serde_json::from_slice(&o).unwrap()
}

/// The last row's figure of a series.
fn last(c: &Collector, series: &str) -> Value {
    past(c, c.history.n() - 1)["series"][series].clone()
}

fn row(t: &Value, pid: u32) -> Option<Value> {
    t["procs"]["rows"].as_array().unwrap().iter().find(|r| r[0] == pid).cloned()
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
    m.w(
        "fake/nvml-0000:01:00.0.json",
        r#"{"name":"GeForce Test","util":42,"vramUsed":1000,"vramTotal":8000,"tempC":55,"procs":[[201,40,500]]}"#,
    );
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
    let t = full(&mut c, 1000);
    let g = gpu(&t, "card0");
    assert_eq!(g["state"], "asleep", "{g}");
    assert!(g.get("util").is_none(), "a sleeping card was read: {g}");
}

#[test]
fn sleeping_card_sensors_are_not_read() {
    let m = hybrid("asleep-sensors", "suspended", &[]);
    let mut c = m.col();
    let t = full(&mut c, 1000);
    let s =
        t["sensors"]["temps"].as_array().unwrap().iter().find(|s| s["chip"] == "dgpu").expect("sensor listed").clone();
    assert!(s["c"].is_null(), "the sleeping card's hwmon was read: {s}");
}

#[test]
fn plumbing_does_not_wake_the_reader() {
    // Awake, held only by Hyprland and ltopd itself: it is falling asleep, ltopd must not keep it up.
    let m = hybrid("plumbing", "active", &[]);
    let mut c = m.col();
    totals(&mut c, 1000);
    let t = totals(&mut c, 2000);
    let g = gpu(&t, "card0");
    assert_eq!(g["state"], "idle", "{g}");
    assert!(g.get("util").is_none(), "{g}");
}

#[test]
fn a_real_user_lets_it_be_read() {
    let m = hybrid("user", "active", &["blender"]);
    let mut c = m.col();
    let t = full(&mut c, 1000);
    let g = gpu(&t, "card0");
    assert_eq!(g["state"], "read", "{g}");
    assert_eq!(g["util"], 42.0);
    assert_eq!(g["users"], json!(["blender"]));
    // NVML's per-process share reaches the row.
    let row = row(&t, 201).unwrap();
    assert_eq!(row[9], 40.0);
    assert_eq!(row[10], 500);
}

#[test]
fn igpu_driving_the_panel_is_read_and_named() {
    let m = hybrid("igpu", "suspended", &[]);
    let mut c = m.col();
    let t = totals(&mut c, 1000);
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
    let fdinfo = |ns: u64| {
        format!(
            "drm-driver:\tamdgpu\ndrm-client-id:\t7\ndrm-engine-gfx:\t{ns} ns\ndrm-memory-vram:\t2048 KiB\ndrm-memory-gtt:\t512 KiB\n"
        )
    };
    m.w("proc/400/fdinfo/9", &fdinfo(1_000_000_000));
    let mut c = m.col();
    let t1 = full(&mut c, 1000);
    assert_eq!(gpu(&t1, "card0")["util"], 37.0);
    assert_eq!(gpu(&t1, "card0")["tempC"], 51);
    // 250 ms of gfx time in a 1000 ms beat: 25 %.
    m.w("proc/400/fdinfo/9", &fdinfo(1_250_000_000));
    let t2 = full(&mut c, 2000);
    let row = row(&t2, 400).unwrap();
    assert_eq!(row[9], 25.0, "{row:?}");
    // the card the machine starts with is a card of its own: what a program has in the machine's memory is not the card's
    assert_eq!((gpu(&t2, "card0")["separate"].clone(), row[10].clone()), (json!(true), json!(2048 * 1024)));
    // graphics in the processor on a bus of its own (AMD): its device has parts of the processor beside it, and its memory is the machine's
    m.w("sys/bus/pci/devices/0000:03:00.0/vendor", "0x1002\n").w("sys/bus/pci/devices/0000:03:00.2/vendor", "0x1022\n");
    let mut c = m.col();
    full(&mut c, 1000);
    let t = full(&mut c, 2000);
    let (g, row) = (gpu(&t, "card0")["separate"].clone(), self::row(&t, 400).unwrap());
    assert_eq!((g, row[10].clone()), (json!(false), json!((2048 + 512) * 1024)));
}

#[test]
fn intel_guc_zero_engine_time_is_a_dash_not_zero() {
    let m = M::new("guc");
    m.gpu("card1", "0000:00:02.0", "0x8086", "i915", true, "active", "renderD128");
    m.connector("card1", "eDP-1", true);
    m.proc_(500, "browser", 1000, 10, &[(3, "/dev/dri/renderD128")]);
    m.w(
        "proc/500/fdinfo/3",
        "drm-driver:\ti915\ndrm-client-id:\t3\ndrm-engine-render:\t0 ns\ndrm-resident-system0:\t1024 KiB\n",
    );
    let mut c = m.col();
    full(&mut c, 1000);
    let t = full(&mut c, 2000);
    let row = row(&t, 500).unwrap();
    assert!(row[9].is_null(), "an unattributed share must be null: {row:?}");
    assert_eq!(row[10], 1024 * 1024);
}

#[test]
fn no_gpu_no_battery_and_cpu_percent() {
    let m = M::new("bare");
    let mut c = m.col();
    let t1 = full(&mut c, 1000);
    assert_eq!(t1["gpus"], json!([]));
    assert!(t1["sensors"]["battery"].is_null());
    assert_eq!(t1["cpu"]["total"], 0.0);
    assert_eq!(c.cpu.name, "Ryzen 7 7840U");
    // +60 busy, +40 idle on the machine line: 60 %.
    m.w("proc/stat", "cpu  140 0 70 840 10 0 0 0 0 0\ncpu0 80 0 40 420 5 0 0 0 0 0\ncpu1 60 0 30 420 5 0 0 0 0 0\n");
    let t2 = totals(&mut c, 2000);
    assert_eq!(t2["cpu"]["total"], 60.0);
    assert_eq!(t2["cpu"]["cores"], json!([69.2, 42.9]));
    // Disks: the root mount with its device, devices box needs a device/ link (none here).
    assert_eq!(t2["mem"]["disks"][0]["mount"], "/");
    assert_eq!(t2["mem"]["disks"][0]["dev"], Value::Null, "no /sys/class/block entry in this fixture");
}

#[test]
fn a_closed_ltop_keeps_its_history() {
    let m = hybrid("closed", "suspended", &[]);
    m.w("sys/devices/platform/coretemp.0/hwmon3/name", "coretemp\n")
        .w("sys/devices/platform/coretemp.0/hwmon3/temp1_input", "50000\n")
        .w("sys/devices/platform/coretemp.0/hwmon3/temp1_label", "Package id 0\n");
    m.ln("sys/class/hwmon/hwmon3", &m.abs("sys/devices/platform/coretemp.0/hwmon3"));
    let mut c = Collector::new(Roots::fixture(&m.dir), 1000, 60);
    for i in 1..=5 {
        m.w("proc/net/dev", &format!("  eth0: {} 9 0 0 0 0 0 0 {} 9 0 0 0 0 0 0\n", 5000 + i * 4000, 700 + i * 1000));
        closed(&mut c, i * 1000);
    }
    let h = past(&c, 0);
    assert_eq!(h["n"], 5);
    assert_eq!(h["series"]["mem.used"], 50, "a series that never moved is one number: {h}");
    assert_eq!(h["series"]["cpu.temp"], 50);
    assert_eq!(h["series"]["cpu.total"], json!([null, 0, 0, 0, 0]), "no share before a second reading");
    assert_eq!(h["series"]["net.eth0.down"], json!([0, 4000, 4000, 4000, 4000]));
    assert_eq!(h["series"]["net.eth0.up"][4], 1000);
    assert!(h["series"].get("gpu.card0.util").is_none(), "the sleeping card was read: {h}");
    // the first tick somebody asks for has all of it, and no process before somebody watches them
    let t = totals(&mut c, 6000);
    assert_eq!(t["sensors"]["cpu"]["c"], 50);
    assert!(t["procs"].is_null() && t["sensors"].get("temps").is_none(), "{t}");
}

#[test]
fn a_row_covers_its_whole_second() {
    // 250 ms beats between two whole ones: the row of the second is the second's, not its last quarter's.
    let m = M::new("subrow");
    m.w("sys/class/block/nvme0n1p2/size", "1\n");
    let mut c = m.col();
    full(&mut c, 1000);
    let everything = |cpu: u64, bytes: u64| {
        m.w(
            "proc/stat",
            &format!("cpu  {} 0 50 {} 10 0 0 0 0 0\ncpu0 0 0 0 0 0 0 0 0 0 0\n", 100 + cpu, 800 + 100 - cpu),
        );
        m.w("proc/net/dev", &format!("  eth0: {} 9 0 0 0 0 0 0 700 9 0 0 0 0 0 0\n", 5000 + bytes));
        m.w(
            "proc/diskstats",
            &format!(
                " 259 0 nvme0n1 10 0 2000 0 20 0 4000 0 0 100 0\n 259 2 nvme0n1p2 10 0 {} 0 20 0 4000 0 0 100 0\n",
                2000 + bytes / 512
            ),
        );
    };
    let sub = Look { procs: Some(EVERY), ..Look::default() };
    everything(80, 512_000);
    let t = look(&mut c, 1250, Pace::Sub, sub);
    assert_eq!((t["cpu"]["total"].clone(), t["net"]["ifaces"][0]["down"].clone()), (json!(80.0), json!(2_048_000)));
    assert_eq!(c.history.n(), 1, "a sub-beat wrote a row: the history would run four times as fast");
    look(&mut c, 1500, Pace::Sub, sub);
    let t = full(&mut c, 2000);
    assert_eq!(t["net"]["ifaces"][0]["down"], 0, "the tick shows the last half second");
    assert_eq!(last(&c, "cpu.total"), 80, "{}", past(&c, 0));
    assert_eq!(last(&c, "net.eth0.down"), 512_000);
    assert_eq!(last(&c, "disk./.read"), 512_000);
}

#[test]
fn a_device_that_comes_leaves_no_gap_in_the_others() {
    let m = M::new("plug");
    m.w("sys/class/block/nvme0n1p2/size", "1\n");
    let table = |i: u64, usb: bool| {
        let up = |n: u64| 5000 + n * 1000;
        m.w(
            "proc/net/dev",
            &format!(
                "{}  eth0: {} 9 0 0 0 0 0 0 700 9 0 0 0 0 0 0\n",
                if usb { "  br0: 7 0 0 0 0 0 0 0 7 0 0 0 0 0 0 0\n" } else { "" },
                up(i)
            ),
        );
        let sda = if usb { "   8 0 sda 1 0 2 0 1 0 2 0 0 1 0\n" } else { "" };
        m.w("proc/diskstats", &format!("{sda} 259 2 nvme0n1p2 10 0 {} 0 20 0 4000 0 0 100 0\n", 2000 + i * 2));
    };
    let mut c = m.col();
    for i in 1..=6 {
        table(i, i >= 4);
        closed(&mut c, i * 1000);
    }
    let h = past(&c, 1);
    assert_eq!(h["series"]["net.eth0.down"], 1000, "every second had its thousand: {h}");
    assert_eq!(h["series"]["disk./.read"], 1024);
    assert_eq!(h["series"]["net.br0.down"], json!([null, null, 0, 0, 0]));
}

#[test]
fn only_what_a_graph_draws_is_read_for_it() {
    let m = M::new("drawn");
    m.w("sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq", "2400000\n");
    let mut c = Collector::new(Roots::fixture(&m.dir), 1000, 60);
    closed(&mut c, 1000);
    closed(&mut c, 2000);
    let names =
        |c: &Collector| past(c, c.history.n() - 1)["series"].as_object().unwrap().keys().cloned().collect::<Vec<_>>();
    assert!(
        names(&c).contains(&"cpu.freq".to_string()) && names(&c).contains(&"cpu.user".to_string()),
        "nobody said: all of them"
    );
    c.draw(ltopd::history::Drawn(Some(vec!["cpu.user".into()])));
    closed(&mut c, 3000);
    assert!(
        names(&c).contains(&"cpu.user".to_string()) && !names(&c).contains(&"cpu.freq".to_string()),
        "{:?}",
        names(&c)
    );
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
    let c_of = |t: &Value, chip: &str| {
        t["sensors"]["temps"].as_array().unwrap().iter().find(|s| s["chip"] == chip).unwrap()["c"].clone()
    };
    let set = |v: i64| {
        m.w("sys/devices/virtual/thermal/thermal_zone0/hwmon1/temp1_input", &format!("{v}000\n"))
            .w(&format!("{nvme}/hwmon2/temp1_input"), &format!("{}000\n", v - 10))
            .w("sys/devices/platform/coretemp.0/hwmon3/temp1_input", &format!("{}000\n", v + 10));
    };
    // Closed: the CPU's own sensor alone. A look at the sensors: every one, the slow three every 2nd beat of it.
    let mut c = m.col();
    closed(&mut c, 1000);
    let t2 = full(&mut c, 2000);
    assert_eq!(
        (c_of(&t2, "acpitz"), c_of(&t2, "nvme"), c_of(&t2, "coretemp")),
        (json!(40), json!(30), json!(50)),
        "a first look has them all"
    );
    set(60);
    let t3 = full(&mut c, 3000);
    assert_eq!(c_of(&t3, "acpitz"), 40, "the ACPI zone was read off its beat: {t3}");
    assert_eq!(c_of(&t3, "nvme"), 30, "the NVMe drive was read off its beat");
    assert_eq!(c_of(&t3, "coretemp"), 70, "a plain sensor is read every beat");
    let t4 = full(&mut c, 4000);
    assert_eq!((c_of(&t4, "acpitz"), c_of(&t4, "nvme")), (json!(60), json!(50)));
    // A look at something else asks none of them.
    set(80);
    let t = totals(&mut c, 6000);
    assert_eq!(t["sensors"]["cpu"]["c"], 90);
    assert!(t["sensors"].get("temps").is_none(), "{t}");
}

#[test]
fn a_sub_beat_repeats_the_slow_sources() {
    let m = hybrid("subbeat", "active", &["blender"]);
    let mut c = m.col();
    let all = Look { sensors: true, procs: Some(EVERY), every_row: true };
    let t1 = full(&mut c, 1000);
    assert_eq!(t1["whole"], true);
    set_util(&m, 7);
    let t2 = look(&mut c, 1250, Pace::Sub, all);
    assert_eq!(t2["whole"], false);
    assert_eq!(t2["gpus"], t1["gpus"], "the GPUs are read once a whole beat");
    assert_eq!(c.whole, 1, "a sub-beat moved the slow cadences' clock");
    assert!(t2["procs"].is_object(), "the processes are read on a sub-beat");
    assert_eq!(gpu(&full(&mut c, 2000), "card0")["util"], 7.0);
    // A tick asked for between two beats that nobody looked at reads the slow sources then.
    closed(&mut c, 3000);
    set_util(&m, 9);
    let t = look(&mut c, 3100, Pace::Again, all);
    assert_eq!((gpu(&t, "card0")["util"].clone(), t["whole"].clone()), (json!(9.0), json!(false)));
    set_util(&m, 11);
    assert_eq!(
        gpu(&look(&mut c, 3200, Pace::Again, all), "card0")["util"],
        9.0,
        "once a beat, however often somebody asks"
    );
    assert_eq!(c.history.n(), 3);
}

// ---- the watch rule (guard.rs Watch; the user's rule, 2026-12-19) ------------------------------------------------

fn set_util(m: &M, util: u32) {
    m.w(
        "fake/nvml-0000:01:00.0.json",
        &format!(r#"{{"name":"GeForce Test","util":{util},"vramUsed":1000,"vramTotal":8000}}"#),
    );
}

#[test]
fn closing_ltop_lets_go_of_an_idle_dgpu() {
    let m = hybrid("watch-idle", "active", &["ollama"]);
    m.w("dev/nvidia0", "");
    set_util(&m, 5);
    let mut c = m.col();
    let t = totals(&mut c, 1000);
    assert_eq!(gpu(&t, "card0")["state"], "read");
    assert_eq!(m.open_fds("dev/nvidia0"), 1, "the NVML handle (the fake node) is held while it is read");
    c.set_open(false);
    let t = totals(&mut c, 2000);
    let g = gpu(&t, "card0");
    assert_eq!(g["state"], "idle", "{g}");
    assert!(g.get("util").is_none(), "{g}");
    assert_eq!(m.open_fds("dev/nvidia0"), 0, "a let-go left the card's node open: ltopd would keep the dGPU awake");
    // Still held by a real user, it is not read again before resumeS (10 s) has passed since the let-go.
    for i in 3..12 {
        let t = totals(&mut c, i * 1000);
        assert_eq!(gpu(&t, "card0")["state"], "idle", "beat {i}");
    }
    let t = totals(&mut c, 12_000);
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
        totals(&mut c, now);
    }
    c.set_open(false);
    for _ in 0..30 {
        now += 1000;
        let t = totals(&mut c, now);
        assert_eq!(gpu(&t, "card0")["state"], "read", "busy: watched after the close (t={now})");
    }
    set_util(&m, 0);
    let mut let_go_at = None;
    for _ in 0..70 {
        now += 1000;
        let t = totals(&mut c, now);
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
        let t = totals(&mut c, i * 1000);
        assert_eq!(gpu(&t, "card0")["state"], "idle", "beat {i}");
    }
    let t = totals(&mut c, 11_000);
    assert_eq!(gpu(&t, "card0")["util"], 90.0, "a card awake 10 s for a real holder is watched, ltop closed");
    // and with nobody looking at all
    let mut c = Collector::new(Roots::fixture(&m.dir), 1000, 60);
    for i in 1..=12 {
        closed(&mut c, i * 1000);
    }
    assert_eq!(past(&c, 9)["series"]["gpu.card0.util"], json!([null, 90, 90]));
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
    let t = totals(&mut c, 1000);
    assert_eq!(gpu(&t, "card0")["util"], 3.0, "{}", gpu(&t, "card0"));
}

#[test]
fn a_connector_with_no_crtc_drives_nothing() {
    // NVIDIA keeps a pulled HDMI `connected`; its `enabled` says disabled: the card is not kept read for it.
    let m = hybrid("stale-hdmi", "active", &[]);
    m.connector("card0", "HDMI-A-1", true);
    m.w("sys/class/drm/card0-HDMI-A-1/enabled", "disabled\n");
    let mut c = m.col();
    let t = totals(&mut c, 1000);
    let g = gpu(&t, "card0");
    assert_eq!(g["display"], false, "{g}");
    assert_eq!(g["state"], "idle", "{g}");
    m.w("sys/class/drm/card0-HDMI-A-1/enabled", "enabled\n");
    let t = totals(&mut c, 2000);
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
    let t = totals(&mut c, 1000);
    assert_eq!(t["power"], json!({ "totalW": null, "source": "psys" }), "no delta on the first beat");
    m.w("sys/class/powercap/intel-rapl:1/energy_uj", "11000000\n"); // wrapped: 1e6 + 11e6 uJ over 1 s
    let t = totals(&mut c, 2000);
    assert_eq!(t["power"]["totalW"], 12.0);
    let s = look(&mut c, 2250, Pace::Sub, Look::default());
    assert_eq!(s["power"], t["power"], "a sub-beat repeats the whole beat's power");
    // Nobody looks: the counter is still read now and then, so the first tick has its watts at once.
    for i in 3..=10 {
        closed(&mut c, i * 1000);
    }
    m.w("sys/class/powercap/intel-rapl:1/energy_uj", "31000000\n");
    assert_eq!(totals(&mut c, 12_000)["power"]["totalW"], 10.0, "20 J in the two seconds since beat 10");
}

#[test]
fn total_power_from_a_psu_chip_never_a_battery_or_a_gpu() {
    let m = M::new("power-psu");
    m.w("sys/class/hwmon/hwmon1/name", "amdgpu\n").w("sys/class/hwmon/hwmon1/power1_input", "50000000\n");
    m.w("sys/class/hwmon/hwmon2/name", "BAT0\n").w("sys/class/hwmon/hwmon2/power1_input", "20000000\n");
    let mut c = m.col();
    let t = totals(&mut c, 1000);
    assert_eq!(t["power"], json!({ "totalW": null, "source": null }), "a GPU's or a battery's draw is no total");
    let m = M::new("power-psu2");
    m.w("sys/class/hwmon/hwmon1/name", "amdgpu\n").w("sys/class/hwmon/hwmon1/power1_input", "50000000\n");
    m.w("sys/class/hwmon/hwmon3/name", "corsairpsu\n").w("sys/class/hwmon/hwmon3/power1_input", "123456789\n");
    let mut c = m.col();
    let t = totals(&mut c, 1000);
    assert_eq!(t["power"], json!({ "totalW": 123.5, "source": "hwmon:corsairpsu" }));
}

// ---- the processes ----------------------------------------------------------------------------------------------

#[test]
fn a_row_goes_when_it_says_something_else() {
    let m = M::new("rows");
    let stat = |pid: u32, comm: &str, utime: u64, start: u64| {
        m.w(
            &format!("proc/{pid}/stat"),
            &format!("{pid} ({comm}) S 1 {pid} {pid} 0 -1 0 0 0 0 0 {utime} 0 0 0 20 0 3 0 {start} 1000 100 0\n"),
        );
    };
    m.proc_(700, "busy", 1000, 10, &[]);
    m.proc_(701, "idle", 1001, 10, &[]);
    m.proc_(702, "thread", 0, 0, &[]);
    m.w("proc/702/stat", "702 (thread) S 2 0 0 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 5 0 0 0\n")
        .w("proc/702/comm", "thread_with_a_long_name\n");
    let l = Look { procs: Some(EVERY), ..Look::default() };
    let pids = |v: &Value| v.as_array().unwrap().iter().map(|r| r[0].as_u64().unwrap()).collect::<Vec<_>>();
    let mut c = m.col();
    let t = look(&mut c, 1000, Pace::Whole, l);
    let p = &t["procs"];
    assert_eq!((pids(&p["new"]), pids(&p["rows"])), (vec![700, 701, 702], vec![700, 701, 702]));
    assert_eq!(p["new"][0], json!([700, "busy", "/usr/bin/busy --flag", "user", 1000, 5.0, false]));
    assert_eq!(p["new"][2], json!([702, "thread_with_a_long_name", "", "root", 0, 0.1, true]));
    // 30 ticks of 10 ms in a second, of two cores: 15 % of the machine
    stat(700, "busy", 40, 500);
    let t = look(&mut c, 2000, Pace::Whole, l);
    assert_eq!((pids(&t["procs"]["new"]), pids(&t["procs"]["rows"])), (vec![], vec![700]), "{}", t["procs"]);
    assert_eq!((row(&t, 700).unwrap()[3].clone(), row(&t, 700).unwrap()[13].clone()), (json!(15), json!(40)));
    // it stops: one row more, with its 0; then nothing
    assert_eq!(row(&look(&mut c, 3000, Pace::Whole, l), 700).unwrap()[3], 0);
    assert_eq!(look(&mut c, 4000, Pace::Whole, l)["procs"], json!({ "new": [], "gone": [], "rows": [] }));
    // one ends, one becomes another program, and one's number is another process's
    m.proc_(703, "late", 1000, 10, &[]);
    look(&mut c, 5000, Pace::Whole, l);
    fs::remove_dir_all(m.dir.join("proc/701")).unwrap();
    stat(700, "exec", 40, 500);
    stat(703, "late", 10, 900);
    let t = look(&mut c, 6000, Pace::Whole, l);
    let p = &t["procs"];
    assert_eq!(
        (pids(&p["new"]), p["gone"].clone(), pids(&p["rows"])),
        (vec![700, 703], json!([701]), vec![700, 703]),
        "{p}"
    );
    assert_eq!(p["new"][0][1], "exec");
    // a client of the first protocol gets every row, changed or not
    assert_eq!(pids(&full(&mut c, 7000)["procs"]["rows"]), [700, 702, 703]);
}

#[test]
fn a_look_brings_what_its_columns_need() {
    let m = hybrid("cols", "suspended", &[]);
    m.w("proc/100/fdinfo/5", "drm-driver:\ti915\ndrm-client-id:\t3\ndrm-resident-system0:\t1024 KiB\n");
    let mut c = m.col();
    let only =
        |io: bool, fds: bool| Look { procs: Some(Ask { io, net: false, fds }), every_row: true, ..Look::default() };
    let cells = |t: &Value| [7, 8, 10].map(|i| row(t, 100).unwrap()[i].clone());
    look(&mut c, 1000, Pace::Whole, only(false, false));
    m.w("proc/100/io", "read_bytes: 5096\nwrite_bytes: 8192\n");
    assert_eq!(cells(&look(&mut c, 2000, Pace::Whole, only(false, false))), [Value::Null, Value::Null, Value::Null]);
    // the disks' columns come into view: their first look has nothing to count from
    assert_eq!(cells(&look(&mut c, 3000, Pace::Whole, only(true, false))), [Value::Null, Value::Null, Value::Null]);
    m.w("proc/100/io", "read_bytes: 6096\nwrite_bytes: 8192\n");
    assert_eq!(cells(&look(&mut c, 4000, Pace::Whole, only(true, true))), [json!(1000), json!(0), json!(1024 * 1024)]);
}

#[test]
fn a_quiet_single_thread_is_not_read_again() {
    // Its stat changes behind the daemon's back here, which a real one's cannot without running.
    let m = M::new("quiet");
    m.proc_(700, "idle", 1000, 10, &[]);
    let stat = |utime: u64, nice: i64, threads: u64, ran: u64| {
        m.w(
            "proc/700/stat",
            &format!("700 (idle) S 1 700 700 0 -1 0 0 0 0 0 {utime} 0 0 0 20 {nice} {threads} 0 500 1000 100 0\n"),
        )
        .w("proc/700/schedstat", &format!("{ran} 0 1\n"));
    };
    let mut c = m.col();
    let mut now = 0;
    let mut cells = |c: &mut Collector| {
        now += 1000;
        let r = row(&full(c, now), 700).unwrap();
        (r[13].as_u64().unwrap(), r[6].as_i64().unwrap())
    };
    stat(10, 0, 1, 5000);
    assert_eq!(cells(&mut c), (10, 0));
    stat(20, 5, 1, 5000);
    assert_eq!(cells(&mut c), (10, 0), "a process that did not run was read again");
    stat(20, 5, 1, 6000);
    assert_eq!(cells(&mut c), (20, 5), "a process that ran kept its old row");
    // what others do to it shows after a while
    stat(20, 7, 1, 6000);
    assert!((0..11).any(|_| cells(&mut c).1 == 7), "the backstop never read the quiet process");
    // more than one thread: the leader stood still, the others may not have
    stat(30, 7, 4, 7000);
    assert_eq!(cells(&mut c), (30, 7));
    stat(40, 7, 4, 7000);
    assert_eq!(cells(&mut c), (40, 7), "a thread group was taken for quiet by its leader");
}

#[test]
fn a_look_right_after_another_keeps_its_shares() {
    let m = M::new("close");
    let stat = |utime: u64| {
        m.w("proc/700/stat", &format!("700 (busy) S 1 700 700 0 -1 0 0 0 0 0 {utime} 0 0 0 20 0 3 0 500 1000 100 0\n"));
    };
    m.proc_(700, "busy", 1000, 0, &[]);
    let all = Look { procs: Some(EVERY), every_row: true, ..Look::default() };
    let share = |t: &Value| row(t, 700).unwrap()[3].clone();
    let mut c = m.col();
    look(&mut c, 1000, Pace::Whole, all);
    stat(20);
    assert_eq!(share(&look(&mut c, 2000, Pace::Whole, all)), 10);
    // asked again 20 ms on: a process that ran 10 ms of them has no 25 %
    stat(21);
    assert_eq!(share(&look(&mut c, 2020, Pace::Again, all)), 10);
    stat(40);
    assert_eq!(share(&look(&mut c, 3000, Pace::Whole, all)), 10, "and the next look counts from the first");
}

#[test]
fn the_guards_own_look_keeps_the_rates_of_those_who_follow() {
    // An awake dGPU in use: its holders are looked for every second. Somebody follows the processes every other second.
    let m = hybrid("follow", "active", &["ollama"]);
    let mut c = m.col();
    let all = Look { procs: Some(EVERY), every_row: true, ..Look::default() };
    c.follow(all.procs);
    look(&mut c, 1000, Pace::Whole, all);
    for i in 1..=2 {
        m.w("proc/201/io", &format!("read_bytes: {}\nwrite_bytes: 8192\n", 4096 + i * 1000));
        closed(&mut c, i * 2000);
        m.w("proc/201/io", &format!("read_bytes: {}\nwrite_bytes: 8192\n", 4096 + i * 1000 + 500));
        let t = look(&mut c, i * 2000 + 1000, Pace::Whole, all);
        assert_eq!(row(&t, 201).unwrap()[7], 500, "{t}");
    }
}

// ---- the socket -------------------------------------------------------------------------------------------------

struct Talk(std::io::BufReader<std::os::unix::net::UnixStream>);

impl Talk {
    fn to(path: &std::path::Path) -> Talk {
        Talk(std::io::BufReader::new(std::os::unix::net::UnixStream::connect(path).unwrap()))
    }
    fn say(&mut self, v: Value) {
        use std::io::Write;
        self.0.get_mut().write_all(format!("{v}\n").as_bytes()).unwrap();
    }
    /// The next line within `ms`, None: silence.
    fn hear(&mut self, ms: u64) -> Option<Value> {
        use std::io::BufRead;
        self.0.get_ref().set_read_timeout(Some(std::time::Duration::from_millis(ms))).unwrap();
        let mut l = String::new();
        self.0.read_line(&mut l).ok().filter(|n| *n > 0)?;
        Some(serde_json::from_str(&l).unwrap())
    }
}

#[test]
fn the_hello_says_which_boot_this_is() {
    // (a new image name after a kernel update is not another boot option)
    let m = M::new("boot");
    let hello = |m: &M| Collector::new(Roots::fixture(&m.dir), 1000, 600).hello();
    assert_eq!((hello(&m)["cmdline"].clone(), hello(&m)["bios"].clone()), (Value::Null, Value::Null));
    m.w(
        "proc/cmdline",
        "BOOT_IMAGE=/vmlinuz-linux root=UUID=0 rw initrd=\\initramfs-linux.img i915.enable_psr=1 quiet\n",
    )
    .w("proc/sys/kernel/osrelease", "7.3.8-arch1-1\n")
    .w("sys/class/dmi/id/bios_version", "UX.312\n");
    let h = hello(&m);
    assert_eq!(
        (h["kernel"].clone(), h["cmdline"].clone(), h["bios"].clone()),
        (json!("7.3.8-arch1-1"), json!("root=UUID=0 rw i915.enable_psr=1 quiet"), json!("UX.312"))
    );
}

#[test]
fn the_server_speaks_when_it_is_asked() {
    let m = hybrid("server", "suspended", &[]);
    let path = std::env::temp_dir().join(format!("ltopd-test-{}.sock", std::process::id()));
    let _ = fs::remove_file(&path);
    let listen = std::os::unix::net::UnixListener::bind(&path).unwrap();
    let roots = Roots::fixture(&m.dir);
    const BEAT: u64 = 100;
    std::thread::spawn(move || {
        use std::os::fd::IntoRawFd;
        let opts = ltopd::server::Opts {
            listen_fd: listen.into_raw_fd(),
            allow: vec![unsafe { libc::geteuid() }],
            beat_ms: BEAT,
        };
        ltopd::server::run(&mut Collector::new(roots, BEAT, 600), opts)
    });
    // The second protocol: nothing by itself.
    let mut q = Talk::to(&path);
    let hello = q.hear(1000).unwrap();
    assert_eq!(
        (hello["t"].clone(), hello["v"].clone(), hello["beatMs"].clone()),
        (json!("hello"), json!(2), json!(BEAT))
    );
    q.say(json!({ "cmd": "quiet", "draws": ["cpu.user"] }));
    q.say(json!({ "cmd": "watch", "procs": true, "cols": ["io"] }));
    while q.hear(BEAT * 4).is_some() {} // (a beat may fall between the connect and the first word)
    assert!(q.hear(BEAT * 5).is_none(), "a tick nobody asked for");
    // One tick for one ask, with every row it has not had: a beat's more than there were.
    q.say(json!({ "cmd": "tick" }));
    let t = q.hear(1000).unwrap();
    let n = t["past"]["n"].as_u64().unwrap();
    assert!(t["t"] == "tick" && n >= 8, "{}", t["past"]);
    assert!(
        t["past"]["series"].get("cpu.user").is_some() && t["past"]["series"].get("mem.used").is_some(),
        "{}",
        t["past"]
    );
    assert_eq!(t["procs"]["new"].as_array().unwrap().len(), 2);
    assert!(q.hear(BEAT * 3).is_none(), "one ask, one tick");
    q.say(json!({ "cmd": "tick" }));
    let more = q.hear(1000).unwrap()["past"]["n"].as_u64().unwrap();
    assert!((2..=6).contains(&more), "only what it had not had: {more} rows");
    // Its rate, over the beat: every 6th beat, the first at once, six rows each.
    q.say(json!({ "cmd": "rate", "ms": 6 * BEAT }));
    q.hear(BEAT / 2).expect("the first of them comes at once");
    let rows: Vec<Value> = (0..3).map(|_| q.hear(1000).unwrap()["past"]["n"].clone()).collect();
    assert!(rows[1..].iter().all(|n| *n == 6), "{rows:?}");
    // A client of the first protocol beside it: a tick a beat with its row, the whole past on asking, and the first keeps its own.
    let mut old = Talk::to(&path);
    old.hear(1000).unwrap();
    old.say(json!({ "cmd": "history" }));
    let mut heard = (0..6).map(|_| old.hear(1000).unwrap()).collect::<Vec<_>>();
    let past = heard.iter().position(|h| h["t"] == "history").map(|i| heard.remove(i)).expect("its past");
    assert!(past["len"].as_u64().unwrap() > 20 && past["series"].get("cpu.total").is_some(), "{past}");
    assert!(
        heard.iter().all(|t| t["whole"] == true
            && t["h"].get("mem.used").is_some()
            && t.get("past").is_none()
            && t["sensors"].get("temps").is_some()),
        "{heard:?}"
    );
    let rows: Vec<Value> = (0..3).map(|_| q.hear(1000).unwrap()["past"]["n"].clone()).collect();
    assert!(rows[1..].iter().all(|n| *n == 6), "the other one's pace is not its own: {rows:?}");
    drop(old);
    // A faster rate comes at once, a slower one in its time.
    q.say(json!({ "cmd": "rate", "ms": 3 * BEAT }));
    q.hear(BEAT / 2).expect("the first of a faster rate comes at once");
    q.say(json!({ "cmd": "rate", "ms": 30 * BEAT }));
    assert!(q.hear(BEAT * 5).is_none(), "a slower one does not");
    // A changed row goes out once: who asks for the processes asks for all who watch them.
    let mut other = Talk::to(&path);
    other.hear(1000).unwrap();
    other.say(json!({ "cmd": "quiet" }));
    while other.hear(BEAT * 2).is_some() {}
    other.say(json!({ "cmd": "watch", "procs": true }));
    other.say(json!({ "cmd": "tick" }));
    assert_eq!(other.hear(1000).unwrap()["procs"]["new"].as_array().unwrap().len(), 2);
    assert!(q.hear(1000).unwrap()["procs"].is_object(), "the tick another watcher asked for");
    drop(other);
    // No rate: silence again.
    q.say(json!({ "cmd": "rate", "ms": 0 }));
    while q.hear(BEAT).is_some() {}
    assert!(q.hear(BEAT * 5).is_none());
    q.say(json!({ "cmd": "ping" }));
    assert_eq!(q.hear(1000).unwrap()["t"], "pong");

    // Traffic exclusion protocol: set rules, poll atomic total+excluded counters, bump gen only on change, keep silent otherwise.
    let mut ex = Talk::to(&path);
    let ehello = ex.hear(1000).unwrap();
    assert_eq!(ehello["netExclude"], json!(false));
    ex.say(json!({ "cmd": "quiet", "draws": [] }));
    ex.say(json!({ "cmd": "rate", "ms": 0 }));
    while ex.hear(BEAT * 2).is_some() {}
    ex.say(json!({ "cmd": "exclude", "rules": ["sunshine", { "process": "chromium", "dest": "lan" }] }));
    let r1 = ex.hear(1000).expect("exclude reply");
    assert_eq!((r1["t"].clone(), r1["ok"].clone(), r1["supported"].clone()), (json!("exclude"), json!(true), json!(false)));
    let g1 = r1["gen"].as_u64().unwrap();
    assert!(g1 >= 1, "gen bumped on rules: {r1}");
    assert_eq!(r1["ifaces"]["eth0"], json!([5000, 700, 0, 0]));
    // Same rules keep the same generation; poll returns fresh /proc/net/dev counters.
    ex.say(json!({ "cmd": "exclude", "rules": ["sunshine", { "process": "chromium", "dest": "lan" }] }));
    let r2 = ex.hear(1000).expect("repeat exclude reply");
    assert_eq!(r2["gen"].as_u64().unwrap(), g1);
    m.w("proc/net/dev", "Inter-| Receive | Transmit\n face |bytes packets|bytes\n    lo: 9 0 0 0 0 0 0 0 9 0 0 0 0 0 0 0\n  eth0: 15000 9 0 0 0 0 0 0 2700 9 0 0 0 0 0 0\n");
    ex.say(json!({ "cmd": "excludePoll" }));
    let r3 = ex.hear(1000).expect("poll reply");
    assert_eq!(r3["ifaces"]["eth0"], json!([15000, 2700, 0, 0]));
    assert_eq!(r3["gen"].as_u64().unwrap(), g1);
    // Changing rules bumps gen; clearing resets to inactive and stays silent.
    ex.say(json!({ "cmd": "exclude", "rules": [] }));
    let r4 = ex.hear(1000).expect("clear reply");
    assert!(r4["gen"].as_u64().unwrap() > g1);
    assert!(ex.hear(BEAT * 4).is_none(), "no unsolicited ticks for exclusion client");
    drop(ex);

    let _ = fs::remove_file(&path);
}
