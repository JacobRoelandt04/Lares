// The process list: every process there is, brought up to date by a look (tasks.rs), and the detail of one. Ported from btop 1.4.8
// src/linux/btop_collect.cpp (Proc::collect, Proc::_collect_details). Apache-2.0, see NOTICE. Sorting, filtering, the tree and app
// grouping are the client's: the daemon hands out rows.
//
// ONLY WHAT CHANGED IS SENT. A process's facts (name, command, user, start) go once, in `new`, and again when it becomes another program;
// its row goes when a figure in it is another than the one sent before; `gone` names the pids that ended. Most processes of a desktop
// sleep through a beat.
use crate::gpu::Gpus;
use crate::gpuprocs::Clients;
use crate::roots::Roots;
use crate::tasks::{clk_tck, from_proc, Ask, Raw, NO_UID};
use crate::util::{push_int, push_num, r1, rate, read_bytes, read_trim, APART_MS};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::time::SystemTime;

pub struct Proc {
    pub raw: Raw,
    /// It ran since its GPU clients were last read.
    pub ran: bool,
    /// What it has of the GPUs.
    pub gpu: Clients,
    /// The look that last found it.
    seen: u64,
    /// Its row's figures, and those that were sent.
    now: Row,
    sent: Option<Row>,
    /// Its facts were sent.
    told: bool,
}

/// A row's figures, as whole numbers: two that say the same are equal.
#[derive(Clone, Copy, PartialEq, Default)]
struct Row {
    ppid: u32,
    threads: u32,
    /// Thousandths of a percent of the whole machine (ltop's per-core view multiplies it by the core count).
    cpu: u32,
    mem: u64,
    ticks: u64,
    /// Bytes a second read, written, received, sent; `NONE` where nobody counted.
    rates: [i64; 4],
    /// Tenths of a percent, bytes.
    gpu: i64,
    gpu_mem: i64,
    nice: i8,
    state: u8,
}

const NONE: i64 = -1;

/// What a look's counters are held against.
struct Since {
    /// Since the look before, 0 at the first.
    ms: u64,
    /// Too close to it for a share: those it gave stand, and the next look counts from where it did.
    close: bool,
    cores: f64,
    /// The look before counted the network.
    net: bool,
}

#[derive(Default)]
pub struct Procs {
    /// In the order of the looks: a look finds each process where the one before had it.
    pub list: Vec<Proc>,
    gone: Vec<u32>,
    looks: u64,
    at_ms: u64,
    /// What the last look brought.
    asked: Ask,
    users: HashMap<u32, String>,
    passwd: Option<SystemTime>,
}

impl Procs {
    /// Forget every process: the next look finds all of them new.
    pub fn reset(&mut self) {
        self.list = Vec::new();
        self.gone.clear();
        self.at_ms = 0;
    }

    /// Bring the list up to a look. `cores`: the machine's.
    pub fn take(&mut self, raws: &[Raw], ask: &Ask, now_ms: u64, cores: usize) {
        let first = self.at_ms == 0;
        let ms = if first { 0 } else { now_ms.saturating_sub(self.at_ms).max(1) };
        let since = Since { ms, close: !first && ms < APART_MS, cores: cores.max(1) as f64, net: self.asked.net };
        if !since.close {
            (self.asked, self.at_ms) = (*ask, now_ms);
        }
        self.looks += 1;
        let mut at = 0;
        for raw in raws {
            let known = match self.list.get(at) {
                Some(p) if p.raw.pid == raw.pid => true,
                _ if first => false,
                _ => match self.list.iter().position(|p| p.raw.pid == raw.pid) {
                    Some(i) => {
                        at = i;
                        true
                    }
                    None => false,
                },
            };
            if !known {
                self.list.insert(at, Proc::new(raw));
            } else if self.list[at].raw.start_ns != raw.start_ns {
                // another process with the pid of one that ended
                self.list[at] = Proc::new(raw);
            }
            self.list[at].take(raw, &since, self.looks);
            at += 1;
        }
        let (looks, gone) = (self.looks, &mut self.gone);
        self.list.retain(|p| {
            if p.seen != looks && p.told {
                gone.push(p.raw.pid);
            }
            p.seen == looks
        });
    }

    /// The tick's `procs`: {new, gone, rows}. `total`: the machine's memory. `all`: every row, whether it changed or not.
    pub fn json(&mut self, r: &Roots, gpus: &Gpus, total: u64, all: bool, out: &mut Vec<u8>) {
        if self.list.iter().any(|p| !p.told) {
            self.read_users(r);
        }
        let page = (unsafe { libc::sysconf(libc::_SC_PAGESIZE) }).max(1) as u64;
        let tick = 1_000_000_000 / clk_tck();
        out.extend_from_slice(b"{\"new\":[");
        let mut sep: &[u8] = b"";
        for p in self.list.iter_mut().filter(|p| !p.told) {
            p.told = true;
            p.sent = None;
            out.extend_from_slice(std::mem::replace(&mut sep, b","));
            let _ = serde_json::to_writer(&mut *out, &facts(r, &p.raw, &self.users));
        }
        out.extend_from_slice(b"],\"gone\":[");
        sep = b"";
        for pid in self.gone.drain(..) {
            out.extend_from_slice(std::mem::replace(&mut sep, b","));
            push_int(out, pid as i64);
        }
        out.extend_from_slice(b"],\"rows\":[");
        sep = b"";
        for p in &mut self.list {
            let row = &mut p.now;
            row.mem = (p.raw.rss * page).min(total);
            row.ticks = p.raw.ran_ns / tick;
            let g = p.gpu.share(gpus);
            row.gpu = g.pct.map_or(NONE, |v| (v * 10.0).round() as i64);
            row.gpu_mem = g.mem.map_or(NONE, |v| v as i64);
            if all || p.sent != Some(*row) {
                p.sent = Some(*row);
                out.extend_from_slice(std::mem::replace(&mut sep, b","));
                row.write(p.raw.pid, out);
            }
        }
        out.extend_from_slice(b"]}");
    }

    fn read_users(&mut self, r: &Roots) {
        let p = r.etc.join("passwd");
        let changed = std::fs::metadata(&p).and_then(|m| m.modified()).ok();
        if changed == self.passwd && !self.users.is_empty() {
            return;
        }
        self.passwd = changed;
        self.users.clear();
        for l in read_trim(&p).unwrap_or_default().lines() {
            let mut f = l.split(':');
            if let (Some(name), Some(uid)) = (f.next(), f.nth(1).and_then(|u| u.parse().ok())) {
                self.users.entry(uid).or_insert_with(|| name.into());
            }
        }
    }
}

impl Proc {
    fn new(raw: &Raw) -> Proc {
        // born since the look before: all it did, it did since then (the first look's shares are 0: `Since::ms`)
        let at_birth = Raw { ran_ns: 0, read: 0, written: 0, ..*raw };
        Proc {
            raw: at_birth,
            ran: true,
            gpu: Clients::default(),
            seen: 0,
            now: Row { rates: [NONE; 4], ..Row::default() },
            sent: None,
            told: false,
        }
    }

    fn take(&mut self, raw: &Raw, since: &Since, look: u64) {
        let was = std::mem::replace(&mut self.raw, *raw);
        if was.comm != raw.comm && !raw.kernel {
            self.told = false;
        }
        self.ran |= raw.ran_ns != was.ran_ns;
        self.seen = look;
        self.now = Row { ppid: raw.ppid, threads: raw.threads, nice: raw.nice, state: raw.state, ..self.now };
        if since.close {
            self.raw = Raw {
                ran_ns: was.ran_ns,
                read: was.read,
                written: was.written,
                rx: was.rx,
                tx: was.tx,
                net: was.net,
                io: was.io,
                ..*raw
            };
            return;
        }
        let a_second = |counted: bool, a: u64, b: u64| if counted { rate(b, a, since.ms).round() as i64 } else { NONE };
        // counted for the first time: from nothing where the look before was counting, else from where it stands
        let (rx, tx) = if was.net {
            (was.rx, was.tx)
        } else if since.net {
            (0, 0)
        } else {
            (raw.rx, raw.tx)
        };
        let ran = raw.ran_ns.saturating_sub(was.ran_ns) as f64;
        self.now.cpu = if since.ms == 0 { 0 } else { (ran / (since.ms as f64 * 10.0 * since.cores)).round() as u32 };
        self.now.rates = [
            a_second(raw.io && was.io, was.read, raw.read),
            a_second(raw.io && was.io, was.written, raw.written),
            a_second(raw.net, rx, raw.rx),
            a_second(raw.net, tx, raw.tx),
        ];
    }
}

impl Row {
    /// [pid, ppid, state, cpu, mem, threads, nice, read, written, gpu, gpu memory, received, sent, clock ticks on a CPU]
    fn write(&self, pid: u32, out: &mut Vec<u8>) {
        let some = |out: &mut Vec<u8>, v: i64, scale: f64| {
            out.push(b',');
            push_num(out, if v == NONE { f64::NAN } else { v as f64 / scale }, 1);
        };
        out.push(b'[');
        push_int(out, pid as i64);
        out.push(b',');
        push_int(out, self.ppid as i64);
        out.extend_from_slice(&[b',', b'"', self.state, b'"', b',']);
        push_num(out, self.cpu.min(100_000) as f64 / 1000.0, 3);
        for v in [self.mem as i64, self.threads as i64, self.nice as i64] {
            out.push(b',');
            push_int(out, v);
        }
        some(out, self.rates[0], 1.0);
        some(out, self.rates[1], 1.0);
        some(out, self.gpu, 10.0);
        some(out, self.gpu_mem, 1.0);
        some(out, self.rates[2], 1.0);
        some(out, self.rates[3], 1.0);
        out.push(b',');
        push_int(out, self.ticks as i64);
        out.push(b']');
    }
}

/// [pid, name, command, user, uid, seconds since the boot at its start, a kernel thread]
fn facts(r: &Roots, raw: &Raw, users: &HashMap<u32, String>) -> Value {
    let dir = r.proc_path(&raw.pid.to_string());
    // a kernel thread has no command, and more of a name than its 15 letters
    let (name, cmd) = if raw.kernel {
        (read_trim(&dir.join("comm")).unwrap_or_else(|| raw.comm()), String::new())
    } else {
        let cmd = read_bytes(&dir.join("cmdline"), 1000).unwrap_or_default();
        (raw.comm(), String::from_utf8_lossy(&cmd).replace('\0', " ").trim_end_matches(' ').to_string())
    };
    let uid = Some(raw.uid).filter(|u| *u != NO_UID).or_else(|| {
        let status = read_trim(&dir.join("status"))?;
        status.lines().find(|l| l.starts_with("Uid:"))?.split_ascii_whitespace().nth(1)?.parse().ok()
    });
    let user = uid.map(|u| users.get(&u).cloned().unwrap_or_else(|| u.to_string())).unwrap_or_default();
    json!([raw.pid, name, cmd, user, uid, r1(raw.start_ns as f64 / 1e9), raw.kernel])
}

/// The detail of one process (btop's _collect_details): what is too costly for every row.
pub fn detail(r: &Roots, pid: u32, uptime: f64) -> Value {
    let base = r.proc_path(&pid.to_string());
    let Some(raw) = from_proc(r, pid, true) else { return json!({ "pid": pid, "gone": true }) };
    let rollup = read_trim(&base.join("smaps_rollup")).unwrap_or_default();
    let kb = |k: &str| {
        rollup
            .lines()
            .find_map(|l| l.strip_prefix(k)?.strip_prefix(':')?.split_ascii_whitespace().next()?.parse::<u64>().ok())
    };
    let link = |n: &str| std::fs::read_link(base.join(n)).ok().map(|p| p.to_string_lossy().into_owned());
    let state_word = match raw.state {
        b'R' => "Running",
        b'S' => "Sleeping",
        b'D' => "Waiting",
        b'Z' => "Zombie",
        b'T' => "Stopped",
        b't' => "Tracing stop",
        b'X' => "Dead",
        b'I' => "Idle",
        b'P' => "Parked",
        _ => "Unknown",
    };
    let status = read_trim(&base.join("status")).unwrap_or_default();
    let of = |k: &str| {
        status.lines().find(|l| l.starts_with(k)).and_then(|l| l.split(':').nth(1)).map(|s| s.trim().to_string())
    };
    json!({
        "pid": pid, "comm": raw.comm(), "state": (raw.state as char).to_string(), "status": state_word,
        "elapsed": (uptime - raw.start_ns as f64 / 1e9).max(0.0).round(),
        "rss": kb("Rss").map(|v| v << 10), "pss": kb("Pss").map(|v| v << 10), "swap": kb("Swap").map(|v| v << 10),
        "readTotal": raw.io.then_some(raw.read), "writeTotal": raw.io.then_some(raw.written),
        "exe": link("exe"), "cwd": link("cwd"),
        "ctxVoluntary": of("voluntary_ctxt_switches"), "ctxInvoluntary": of("nonvoluntary_ctxt_switches"),
        "oomScore": read_trim(&base.join("oom_score")),
        "cgroup": read_trim(&base.join("cgroup")).and_then(|c| c.lines().last().map(|l| l.splitn(3, ':').nth(2).unwrap_or("").to_string())),
    })
}
