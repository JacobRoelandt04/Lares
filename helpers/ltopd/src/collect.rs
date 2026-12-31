// One beat of everything. What a beat reads follows who looks:
//
//   nobody (ltop closed, what runs all day)   the figures the graphs draw, straight from the kernel's counters into the history's row:
//                                             a handful of files kept open, no text written, no process looked at
//   somebody                                  a tick: those, what else the boxes show, and the processes if they are watched
//
// Only an awake card that drives no display makes a closed ltop look at the processes (who holds it: guard.rs).
use crate::bpf::Bpf;
use crate::cpu::Cpu;
use crate::exclude::{Exclude, Rule};
use crate::gpu::Gpus;
use crate::gpuprocs;
use crate::history::{Drawn, History};
use crate::mem::Mem;
use crate::net::Net;
use crate::npu::Npus;
use crate::power::Power;
use crate::procs::Procs;
use crate::roots::Roots;
use crate::sensors::Sensors;
use crate::tasks::{Ask, Tasks};
use crate::util::{list_dir, read_trim, wall_ms, APART_MS};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::io::Write;

/// What a tick is for.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Look {
    /// Every sensor, not the CPU's alone.
    pub sensors: bool,
    /// The processes, with what the columns shown need (`fds`: the GPUs').
    pub procs: Option<Ask>,
    /// Every process's row, changed or not (a client of the first protocol).
    pub every_row: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Pace {
    /// The beat (a second): the history's row.
    Whole,
    /// One between whole beats, for a client that asked for a faster rate: the cheap fast sources again (cpu, memory, the disks', the
    /// network, the processes), the slow ones as they were.
    Sub,
    /// A tick somebody asked for now: the last beat's figures as they are, and what only a look needs.
    Again,
}

/// Nobody looking, the energy counters are read every this many beats (`power::Energy`), and what the machine consists of is looked over
/// every `LAY_OUT` (every `LAY_OUT_OPEN` while somebody looks).
const WARM: u64 = 10;
const LAY_OUT: u64 = 60;
const LAY_OUT_OPEN: u64 = 10;
const START: u64 = 5;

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
    tasks: Tasks,
    pub bpf: Option<Bpf>,
    pub exclude: Exclude,
    pub history: History,
    drawn: Drawn,
    /// What those who follow the processes want of them, None: nobody does. Their list is kept from look to look.
    follow: Option<Ask>,
    pub tick: u64,
    /// Whole beats so far: the clock of every slow cadence, which a faster rate must not speed up.
    pub whole: u64,
    pub beat_ms: u64,
    /// The beat of the last layout (0: due now), and what was there.
    laid_at: u64,
    names: Vec<String>,
    /// The slow sources were read for a look since the last whole beat.
    looked: bool,
    gpu_procs_ms: u64,
    buf: Vec<u8>,
    host: String,
    /// The CPU time of each part of the beats so far, ns (`LTOPD_PROFILE=1`); not of the first `START`, which find everything anew.
    pub prof: Option<BTreeMap<&'static str, u64>>,
}

impl Collector {
    pub fn new(roots: Roots, beat_ms: u64, history_beats: usize) -> Self {
        let mut c = Collector {
            cpu: Cpu::new(&roots),
            mem: Mem::new(&roots),
            net: Net::new(&roots),
            sensors: Sensors::default(),
            gpus: Gpus::default(),
            npus: Npus::default(),
            power: Power::default(),
            procs: Procs::default(),
            tasks: Tasks::default(),
            bpf: None,
            exclude: Exclude::default(),
            history: History::new(history_beats),
            drawn: Drawn(Some(Vec::new())),
            follow: None,
            tick: 0,
            whole: 0,
            beat_ms,
            laid_at: 0,
            names: Vec::new(),
            looked: false,
            gpu_procs_ms: 0,
            buf: Vec::new(),
            host: read_trim(&roots.proc_path("sys/kernel/hostname")).unwrap_or_default(),
            prof: None,
            roots,
        };
        c.draw(Drawn::default());
        c
    }

    /// Whether ltop is open (any client said so): the GPU watch rule's input (guard.rs `Watch`).
    pub fn set_open(&mut self, open: bool) {
        if open && !self.gpus.open {
            self.laid_at = 0;
        }
        self.gpus.open = open;
    }

    /// The GPU watch rule's parameters (the shell's config/ltop.jsonc `gpuWatch`).
    pub fn set_gpu_watch(&mut self, cfg: crate::guard::WatchCfg) {
        self.gpus.watch_cfg = cfg;
    }

    /// Which series the graphs draw.
    pub fn draw(&mut self, drawn: Drawn) {
        if drawn != self.drawn {
            self.cpu.draw(&mut self.history, &drawn);
            self.drawn = drawn;
        }
    }

    /// What those who follow the processes want of them together, None: nobody does.
    pub fn follow(&mut self, what: Option<Ask>) {
        self.follow = what;
        if let Some(b) = self.bpf.as_mut() {
            b.count_net(what.is_some_and(|a| a.net));
        }
    }

    /// Traffic exclusion rules for aerial (merged across clients).
    pub fn set_exclude(&mut self, rules: Vec<Rule>, now_ms: u64) {
        self.exclude.set_rules(rules, &self.roots, self.bpf.as_mut(), &mut self.tasks, now_ms);
    }

    /// Atomic snapshot of interface total + excluded counters.
    pub fn exclude_snapshot(&mut self) -> Value {
        self.exclude.snapshot(&self.roots, self.bpf.as_ref(), &mut self.net, &mut self.buf)
    }

    /// The static facts a client gets on connecting.
    pub fn hello(&self) -> Value {
        json!({
            "t": "hello", "v": 2, "beatMs": self.beat_ms, "historyBeats": self.history.cap(), "historyCap": self.history.cap(),
            "cpuName": self.cpu.name, "cores": self.cpu.cores, "memTotal": self.mem.total,
            "host": self.host, "clkTck": crate::tasks::clk_tck(),
            "netPerProcess": self.bpf.is_some(),
            "netExclude": self.bpf.as_ref().is_some_and(Bpf::excl_supported),
            // what this boot is: the kernel, its options (not where it was loaded from) and the firmware
            "kernel": read_trim(&self.roots.proc_path("sys/kernel/osrelease")),
            "cmdline": read_trim(&self.roots.proc_path("cmdline")).map(|l| {
                l.split_ascii_whitespace().filter(|w| !w.starts_with("BOOT_IMAGE=") && !w.starts_with("initrd=")).collect::<Vec<_>>().join(" ")
            }),
            "bios": read_trim(&self.roots.sys_path("class/dmi/id/bios_version")),
        })
    }

    /// One beat. `look`: somebody gets a tick, and it is given back as JSON without its closing brace (server.rs adds each client's rows of
    /// the history).
    pub fn beat(&mut self, now_ms: u64, pace: Pace, look: Option<&Look>) -> Option<Vec<u8>> {
        let whole = pace == Pace::Whole || self.whole == 0;
        let mut t0 = thread_ns(&self.prof);
        if whole {
            self.whole += 1;
            self.looked = false;
        }
        self.lay_out(whole, look.is_some());
        self.lap("layout", &mut t0);
        if whole || pace == Pace::Sub {
            self.cpu.read(&mut self.buf, whole.then_some(&mut self.history));
            self.lap("cpu", &mut t0);
            self.mem.read(&self.roots, now_ms, &mut self.buf, whole.then_some(&mut self.history));
            self.lap("mem", &mut t0);
            self.net.read(&self.roots, now_ms, &mut self.buf, whole.then_some(&mut self.history));
            self.lap("net", &mut t0);
        }
        let slow = whole || (look.is_some() && !self.looked);
        let procs = look.and_then(|l| l.procs).or(cfg!(feature = "arm-alwaysprocs").then(Ask::default));
        self.look_at_procs(now_ms, slow, procs);
        self.lap("procs", &mut t0);
        if slow {
            self.slow_sources(now_ms, look, &mut t0);
        }
        if whole {
            self.history.push();
        } else {
            self.history.clear();
        }
        let line = look.map(|l| self.write(whole, l));
        self.lap("write", &mut t0);
        line
    }

    /// What the machine consists of: a card, a sensor, an NPU that came or went.
    fn lay_out(&mut self, whole: bool, looks: bool) {
        let due = whole && self.whole >= self.laid_at + if looks { LAY_OUT_OPEN } else { LAY_OUT };
        if self.laid_at > 0 && !due {
            return;
        }
        self.laid_at = self.whole;
        let r = &self.roots;
        let names: Vec<String> = ["drm", "hwmon", "accel", "powercap", "power_supply"]
            .iter()
            .flat_map(|c| list_dir(&r.sys_path("class").join(c)))
            .collect();
        if names == self.names && self.whole > 1 {
            return;
        }
        self.names = names;
        self.gpus.lay_out(r, &mut self.history);
        self.npus.lay_out(r, &mut self.history);
        self.sensors.lay_out(r);
        self.power.lay_out(r);
    }

    /// The processes, where the look wants them or the guard asks who holds a card.
    fn look_at_procs(&mut self, now_ms: u64, slow: bool, wanted: Option<Ask>) {
        let guarded = slow && self.gpus.wake(self.whole, now_ms);
        if wanted.is_none() && !guarded {
            if slow && self.exclude.needs_pid_refresh() {
                self.exclude.refresh_pids(&self.roots, self.bpf.as_mut(), &mut self.tasks, now_ms);
            } else if slow && self.follow.is_none() {
                self.procs.reset();
                self.tasks.rest();
            }
            return;
        }
        // (the guard's own look between two ticks counts for those who follow too)
        let mut ask = wanted.or(self.follow).unwrap_or_default();
        ask.fds |= guarded;
        let r = &self.roots;
        let raws = self.tasks.scan(r, self.bpf.as_mut(), &ask, now_ms);
        self.procs.take(raws, &ask, now_ms, self.cpu.cores);
        if slow && self.exclude.needs_pid_refresh() {
            let raws_copy: Vec<crate::tasks::Raw> = self.procs.list.iter().map(|p| p.raw).collect();
            self.exclude.refresh_from_raws(r, self.bpf.as_mut(), &raws_copy);
        }
        if ask.fds {
            let guarded: &[String] = if guarded { &self.gpus.guarded } else { &[] };
            for p in &mut self.procs.list {
                p.gpu.walk(r, self.bpf.as_ref(), &p.raw, guarded, now_ms);
            }
        }
    }

    /// The sources read once a whole beat, and once more for a look that comes after it.
    fn slow_sources(&mut self, now_ms: u64, look: Option<&Look>, t0: &mut u64) {
        let r = &self.roots;
        let looks = look.is_some();
        self.looked |= looks;
        let gpu_procs = look.and_then(|l| l.procs).is_some_and(|a| a.fds);
        let holders = gpuprocs::holders(&self.procs.list);
        self.gpus.read(r, self.whole, now_ms, &holders, looks, gpu_procs, &self.drawn, &mut self.history);
        let since = now_ms.saturating_sub(self.gpu_procs_ms);
        if gpu_procs && since >= APART_MS {
            gpuprocs::read(r, &mut self.gpus, &mut self.procs.list, since);
            self.gpu_procs_ms = now_ms;
        }
        self.lap("gpus", t0);
        self.sensors.read(self.whole, now_ms, &self.gpus.blocked, look.map(|l| l.sensors), Some(&mut self.history));
        self.lap("sensors", t0);
        self.npus.read(now_ms, looks, &mut self.history);
        self.lap("npus", t0);
        self.cpu.read_more(&self.roots, now_ms, looks, Some(&mut self.history));
        if looks {
            self.power.read(now_ms, &self.gpus.blocked);
        } else if self.whole % WARM == 0 {
            self.cpu.package.read(now_ms);
            self.gpus.warm(now_ms);
            self.power.warm(now_ms);
        }
        self.lap("power", t0);
    }

    fn write(&mut self, whole: bool, look: &Look) -> Vec<u8> {
        self.tick += 1;
        let r = &self.roots;
        let mut o = Vec::with_capacity(16 << 10);
        let _ = write!(o, "{{\"t\":\"tick\",\"seq\":{},\"wall\":{},\"whole\":{whole}", self.tick, wall_ms());
        let parts = [
            ("cpu", self.cpu.json(r)),
            ("mem", self.mem.json(r)),
            ("net", self.net.json(r, self.whole)),
            ("gpus", self.gpus.json()),
            ("npus", self.npus.json()),
            ("sensors", self.sensors.json(look.sensors)),
            ("power", self.power.json()),
        ];
        for (name, v) in parts {
            let _ = write!(o, ",\"{name}\":{v}");
        }
        o.extend_from_slice(b",\"procs\":");
        if look.procs.is_some() {
            self.procs.json(r, &self.gpus, self.mem.total, look.every_row, &mut o);
        } else {
            o.extend_from_slice(b"null");
        }
        o
    }

    fn lap(&mut self, name: &'static str, t0: &mut u64) {
        if self.prof.is_some() {
            let t = thread_ns(&self.prof);
            if let Some(p) = self.prof.as_mut().filter(|_| self.whole > START) {
                *p.entry(name).or_insert(0) += t - *t0;
            }
            *t0 = t;
        }
    }

    /// Each part and its µs a beat.
    pub fn profile(&self) -> Vec<(&'static str, f64)> {
        let beats = self.whole.saturating_sub(START).max(1) as f64;
        self.prof.iter().flatten().map(|(part, ns)| (*part, *ns as f64 / 1e3 / beats)).collect()
    }
}

/// The CPU time this thread has used (0 without a profile).
fn thread_ns(prof: &Option<BTreeMap<&'static str, u64>>) -> u64 {
    if prof.is_none() {
        return 0;
    }
    let mut ts = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { libc::clock_gettime(libc::CLOCK_THREAD_CPUTIME_ID, &mut ts) };
    ts.tv_sec as u64 * 1_000_000_000 + ts.tv_nsec as u64
}
