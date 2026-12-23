// One beat of everything: the totals always (they feed the 30-minute history), the per-process scan only while
// a client watches processes. What runs with nobody listening is exactly: /proc/stat, meminfo, diskstats,
// mounts, the net counters, sensors, the battery, the GPUs' guard (and their figures where the guard allows),
// the NPUs. No fd walk unless an awake headless GPU needs its holders.
use crate::cpu::Cpu;
use crate::fdscan::FdScan;
use crate::gpu::Gpus;
use crate::history::History;
use crate::mem::Mem;
use crate::net::Net;
use crate::netbpf::NetBpf;
use crate::npu::Npus;
use crate::power::Power;
use crate::procs::Procs;
use crate::roots::Roots;
use crate::sensors::Sensors;
use crate::util::wall_ms;
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};

/// The slow sources of the last whole beat: gpus, sensors, npus, the processes' GPU figures, power.
type Slow = (Value, Value, Value, HashMap<u32, crate::gpu::ProcGpu>, Value);

pub struct Collector {
    pub roots: Roots,
    pub cpu: Cpu,
    mem: Mem,
    net: Net,
    sensors: Sensors,
    gpus: Gpus,
    npus: Npus,
    power: Power,
    pub procs: Procs,
    scan: FdScan,
    pub bpf: Option<NetBpf>,
    pub history: History,
    pub tick: u64,
    /// Whole beats so far: the clock of every slow cadence (mounts, addresses, sensors, the GPU list), which
    /// a faster rate asked by a client must not speed up.
    pub whole: u64,
    pub beat_ms: u64,
    /// What a sub-beat repeats from the last whole beat (the GPUs, the sensors, the NPUs and the processes'
    /// GPU figures are read once a whole beat whatever the rate).
    slow: Option<Slow>,
    pub host: String,
    /// Thread CPU per section, summed (`LTOPD_PROFILE=1` with --beats: the cost probe's ablation).
    pub prof: Option<BTreeMap<&'static str, u64>>,
}

fn hostname(r: &Roots) -> String {
    crate::util::read_trim(&r.proc_path("sys/kernel/hostname")).unwrap_or_default()
}

impl Collector {
    pub fn new(roots: Roots, beat_ms: u64, history_beats: usize) -> Self {
        let cpu = Cpu::new(&roots);
        let mem = Mem::new(&roots);
        let sensors = Sensors::new(&roots);
        let host = hostname(&roots);
        Collector {
            cpu,
            mem,
            net: Net::default(),
            sensors,
            gpus: Gpus::default(),
            npus: Npus::default(),
            power: Power::default(),
            procs: Procs::new(),
            scan: FdScan::default(),
            bpf: None,
            history: History::new(history_beats),
            tick: 0,
            whole: 0,
            beat_ms,
            slow: None,
            host,
            prof: None,
            roots,
        }
    }

    /// Whether ltop is open (any client said so): the GPU watch rule's input (guard.rs `Watch`).
    pub fn set_open(&mut self, open: bool) {
        self.gpus.open = open;
    }

    /// The GPU watch rule's parameters (the shell's config/ltop.jsonc `gpuWatch`).
    pub fn set_gpu_watch(&mut self, cfg: crate::guard::WatchCfg) {
        self.gpus.watch_cfg = cfg;
    }

    /// The static facts a client gets on connecting.
    pub fn hello(&self) -> Value {
        json!({
            "t": "hello", "v": 1, "beatMs": self.beat_ms, "historyBeats": self.history.cap(), "historyCap": self.history.cap(),
            "cpuName": self.cpu.name, "cores": self.cpu.cores, "memTotal": self.mem.total,
            "host": self.host, "clkTck": self.procs.clk_tck,
            "netPerProcess": self.bpf.is_some(),
            "kernel": crate::util::read_trim(&self.roots.proc_path("sys/kernel/osrelease")),
        })
    }

    /// One beat. `want_procs`: somebody watches the process list.
    /// One beat. `want_procs`: a client watches the process list; `attended`: any client is connected (the
    /// sources that are costly and slow to change are read on their attended cadence, else a slower one).
    pub fn beat(&mut self, now_ms: u64, want_procs: bool, attended: bool) -> Value {
        self.beat_at(now_ms, want_procs, attended, true)
    }

    /// One beat, whole or not. A sub-beat (a client asked for a rate faster than the beat: the `rate` command)
    /// reads the cheap fast sources again (cpu, memory and disks' rates, the network, the processes) and repeats
    /// the slow ones; it carries no history sample (`h`): the history stays one sample a whole beat.
    pub fn beat_at(&mut self, now_ms: u64, want_procs: bool, attended: bool, whole: bool) -> Value {
        self.tick += 1;
        let whole = whole || self.slow.is_none();
        if whole {
            self.whole += 1;
        }
        let wt = self.whole;
        let r = self.roots.clone();
        let want_procs = want_procs || cfg!(feature = "arm-alwaysprocs");
        let mut t0 = thread_ns();
        let cpu = self.cpu.collect(&r, now_ms);
        lap(&mut self.prof, "cpu", &mut t0);
        let mem = self.mem.collect(&r, now_ms, wt, attended);
        lap(&mut self.prof, "mem", &mut t0);
        let net = self.net.collect(&r, now_ms, wt);
        lap(&mut self.prof, "net", &mut t0);
        let pids = if want_procs { self.procs.pids(&r, wt) } else { Vec::new() };
        lap(&mut self.prof, "pids", &mut t0);
        let (gpus, sensors, npus, gpu_procs, power) = if whole {
        // The fd walk: for the process columns, or for the holders of an awake headless GPU (the guard).
        self.gpus.refresh(&r, wt);
        lap(&mut self.prof, "gpulist", &mut t0);
        let need_holders = self.gpus.cards().iter().any(|c| {
            let st = crate::util::read_trim(&c.dev.join("power/runtime_status"));
            st.as_deref() == Some("active") && !c.boot_vga
        });
        let scan = if want_procs || need_holders {
            let every = if want_procs { crate::fdscan::FULL_EVERY } else { crate::fdscan::CLOSED_EVERY };
            let hot: Vec<String> =
                self.gpus.cards().iter().filter(|c| !c.boot_vga).flat_map(|c| c.nodes.iter().cloned()).collect();
            self.scan.update(&r, wt, if want_procs { Some(&pids) } else { None }, every, &hot);
            Some(&self.scan)
        } else {
            self.scan.clear();
            None
        };
        lap(&mut self.prof, "scan", &mut t0);
        let (gpus, gpu_procs) = self.gpus.collect(&r, wt, now_ms, scan, want_procs);
        lap(&mut self.prof, "gpus", &mut t0);
        let sensors = self.sensors.collect(&r, wt, self.cpu.cores, &self.gpus.blocked, attended, want_procs);
        lap(&mut self.prof, "sensors", &mut t0);
        let npus = self.npus.collect(&r, now_ms);
        lap(&mut self.prof, "npus", &mut t0);
        let power = self.power.collect(&r, wt, now_ms, &self.gpus.blocked);
        lap(&mut self.prof, "power", &mut t0);
        self.slow = Some((gpus.clone(), sensors.clone(), npus.clone(), gpu_procs.clone(), power.clone()));
        (gpus, sensors, npus, gpu_procs, power)
        } else {
            let s = self.slow.clone().unwrap_or_default();
            (s.0, s.1, s.2, s.3, s.4)
        };
        let procs = if want_procs {
            let net_p: HashMap<u32, (u64, u64)> = match self.bpf.as_mut() {
                Some(b) => b.rates(now_ms),
                None => HashMap::new(),
            };
            Some(self.procs.collect(&r, self.tick, now_ms, &pids, self.cpu.cputimes, self.mem.total, &net_p, &gpu_procs))
        } else {
            self.procs.reset();
            None
        };
        lap(&mut self.prof, "procs", &mut t0);
        let out = json!({
            "t": "tick", "seq": self.tick, "wall": wall_ms(), "whole": whole,
            "cpu": cpu, "mem": mem, "net": net, "gpus": gpus, "npus": npus, "sensors": sensors,
            "power": power, "procs": procs,
        });
        // The sample is in the tick too (`h`): a client continues the history it was sent with the very figures
        // the ring keeps, with no second copy of this function to drift from it.
        let mut out = out;
        if whole {
            let sample = history_sample(&out);
            self.history.push(&sample);
            out["h"] = json!(sample);
        }
        lap(&mut self.prof, "history", &mut t0);
        out
    }

}

fn lap(prof: &mut Option<BTreeMap<&'static str, u64>>, name: &'static str, t0: &mut u64) {
    if let Some(p) = prof.as_mut() {
        let t = thread_ns();
        *p.entry(name).or_insert(0) += t - *t0;
        *t0 = t;
    }
}

fn thread_ns() -> u64 {
    // LTOPD_PROFILE=ctx counts the section's voluntary context switches (blocking reads) instead of its CPU.
    if std::env::var_os("LTOPD_PROFILE").is_some_and(|v| v == "ctx") {
        return std::fs::read_to_string("/proc/thread-self/status")
            .ok()
            .and_then(|t| t.lines().find(|l| l.starts_with("voluntary_ctxt_switches")).and_then(|l| l.split_whitespace().nth(1)?.parse().ok()))
            .unwrap_or(0)
            * 1_000_000;
    }
    let mut ts = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { libc::clock_gettime(libc::CLOCK_THREAD_CPUTIME_ID, &mut ts) };
    ts.tv_sec as u64 * 1_000_000_000 + ts.tv_nsec as u64
}

/// The figures a graph draws, by series name.
pub fn history_sample(t: &Value) -> BTreeMap<String, f64> {
    let mut s = BTreeMap::new();
    let mut put = |k: String, v: &Value| {
        if let Some(x) = v.as_f64() {
            s.insert(k, x);
        }
    };
    put("cpu.total".into(), &t["cpu"]["total"]);
    if let Some(f) = t["cpu"]["fields"].as_object() {
        for (k, v) in f {
            put(format!("cpu.{k}"), v);
        }
    }
    if let Some(c) = t["cpu"]["cores"].as_array() {
        for (i, v) in c.iter().enumerate() {
            put(format!("cpu.core.{i}"), v);
        }
    }
    put("cpu.watts".into(), &t["cpu"]["watts"]);
    put("cpu.freq".into(), &t["cpu"]["freqMHz"]);
    put("cpu.temp".into(), &t["sensors"]["cpu"]["c"]);
    let total = t["mem"]["total"].as_f64().unwrap_or(1.0).max(1.0);
    for k in ["used", "available", "cached", "free"] {
        if let Some(v) = t["mem"][k].as_f64() {
            put(format!("mem.{k}"), &json!(v * 100.0 / total));
        }
    }
    if let (Some(u), Some(tt)) = (t["mem"]["swapUsed"].as_f64(), t["mem"]["swapTotal"].as_f64()) {
        if tt > 0.0 {
            put("mem.swap".into(), &json!(u * 100.0 / tt));
        }
    }
    if let Some(a) = t["mem"]["devices"].as_array() {
        for d in a {
            let n = d["dev"].as_str().unwrap_or("");
            put(format!("dev.{n}.read"), &d["read"]);
            put(format!("dev.{n}.write"), &d["write"]);
            put(format!("dev.{n}.busy"), &d["busy"]);
        }
    }
    if let Some(a) = t["mem"]["disks"].as_array() {
        for d in a {
            let n = d["mount"].as_str().unwrap_or("");
            put(format!("disk.{n}.read"), &d["read"]);
            put(format!("disk.{n}.write"), &d["write"]);
        }
    }
    if let Some(a) = t["net"]["ifaces"].as_array() {
        for i in a {
            let n = i["name"].as_str().unwrap_or("");
            put(format!("net.{n}.down"), &i["down"]);
            put(format!("net.{n}.up"), &i["up"]);
        }
    }
    if let Some(a) = t["gpus"].as_array() {
        for g in a {
            let n = g["id"].as_str().unwrap_or("");
            put(format!("gpu.{n}.util"), &g["util"]);
            put(format!("gpu.{n}.watts"), &g["watts"]);
            put(format!("gpu.{n}.temp"), &g["tempC"]);
            put(format!("gpu.{n}.clock"), &g["clockMHz"]);
            put(format!("gpu.{n}.memutil"), &g["memUtil"]);
            if let (Some(u), Some(tt)) = (g["vramUsed"].as_f64(), g["vramTotal"].as_f64()) {
                if tt > 0.0 {
                    put(format!("gpu.{n}.vram"), &json!(u * 100.0 / tt));
                }
            }
        }
    }
    if let Some(a) = t["npus"].as_array() {
        for g in a {
            put(format!("npu.{}.util", g["id"].as_str().unwrap_or("")), &g["util"]);
        }
    }
    if let Some(a) = t["sensors"]["temps"].as_array() {
        for x in a {
            put(format!("temp.{}", x["id"].as_str().unwrap_or("")), &x["c"]);
        }
    }
    if let Some(a) = t["sensors"]["fans"].as_array() {
        for x in a {
            put(format!("fan.{}", x["id"].as_str().unwrap_or("")), &x["rpm"]);
        }
    }
    put("power.total".into(), &t["power"]["totalW"]);
    put("bat.percent".into(), &t["sensors"]["battery"]["percent"]);
    put("bat.watts".into(), &t["sensors"]["battery"]["watts"]);
    drop(put);
    s
}
