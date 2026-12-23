// Processes: the /proc walk, per-process CPU, memory, disk I/O, and the detail of one. Ported from btop 1.4.8
// src/linux/btop_collect.cpp (Proc::collect, Proc::_collect_details). Apache-2.0, see NOTICE.
// Sorting, filtering, the tree and app grouping are the client's: the daemon hands out rows.
//
// The wire is delta-encoded: a process's unchanging facts (name, command, user, start) go once, in `new`; every
// beat carries one short row per live process and the pids that went.
use crate::gpu::ProcGpu;
use crate::roots::Roots;
use crate::util::{rate, read_bytes, read_trim, r1};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::time::SystemTime;

#[derive(Clone, Debug)]
struct P {
    cpu_t: u64,
    io: (u64, u64),
    seen: u64,
    /// THE QUIET PROCESS: what the last full read gave (state, ppid, mem, threads, nice, io readable), its time on
    /// the CPU by schedstat, and when that read was (ms).
    state: char,
    ppid: u64,
    mem: u64,
    threads: u64,
    nice: i64,
    io_known: bool,
    ran_ns: Option<u64>,
    read_ms: u64,
}

/// THE QUIET PROCESS (round 4, feedback/ltop.md "Ltopd optimizations"): a stat read is ~4 us of kernel time (it walks
/// the thread group for the times and the mm for the sizes) and three quarters of a desktop's processes are
/// single-threaded and did not run since the last beat (379 of 582 here: mostly kernel threads). Such a process's
/// schedstat (0.8 us: one thread's time on the CPU) is read first; unchanged, nothing a row shows can have moved --
/// its times, state, thread count and I/O change only while it runs -- and the last row stands with CPU and rates 0.
/// What can move without it running (a nice set from outside, pages reclaimed from it) is read every `QUIET_MS`.
/// A thread group of more than one thread is always read (schedstat names only its leader).
const QUIET_MS: u64 = 10_000;

fn ran_ns(f: &mut Option<std::fs::File>, path: impl FnOnce() -> std::path::PathBuf, buf: &mut Vec<u8>) -> Option<u64> {
    if !read_kept(f, path, buf) {
        return None;
    }
    let end = buf.iter().position(|&b| b == b' ')?;
    std::str::from_utf8(&buf[..end]).ok()?.parse().ok()
}

pub struct Procs {
    known: HashMap<u32, P>,
    users: HashMap<u32, String>,
    passwd_mtime: Option<SystemTime>,
    old_cputimes: u64,
    old_ms: u64,
    pub clk_tck: u64,
    page: u64,
    buf: String,
    /// Each process's stat and io, kept open while it lives (pread at 0: 60 % of the per-process cost, measured).
    /// A reaped process's fd answers ESRCH, so a reused pid never reads another process: the fd is dropped and the
    /// path opened afresh once. `None` io: not ours to read (another user's process without root): not retried.
    files: HashMap<u32, PidFiles>,
    /// THE NEWEST PID: the last pid the kernel handed out at the last listing (/proc/loadavg's fifth field), and the
    /// whole beat of the last full /proc listing (`pids`).
    last_pid: Option<u32>,
    listed_at: u64,
}

/// A full /proc listing at least this often (whole beats), whatever the newest pid says.
const LIST_EVERY: u64 = 30;
/// More new pids than this since the last listing (a build forking): list /proc instead of probing each.
const NEW_MAX: u32 = 256;
/// The newest pids probed again at the next beat: a pid handed out a moment before the probe may not have its
/// /proc entry yet (the kernel allocates the pid, then attaches the task).
const REPROBE: u32 = 4;

/// The newest pid the kernel handed out (/proc/loadavg: "0.88 1.47 1.19 2/1963 177127").
fn newest_pid(r: &Roots) -> Option<u32> {
    read_trim(&r.proc_path("loadavg"))?.split_ascii_whitespace().nth(4)?.parse().ok()
}

/// Whether `n` is a process (a thread group's leader), not a thread: /proc/<tid> answers for threads too.
fn is_process(r: &Roots, n: u32) -> bool {
    read_trim(&r.proc_path(&format!("{n}/status")))
        .and_then(|t| t.lines().find(|l| l.starts_with("Tgid:"))?.split_ascii_whitespace().nth(1)?.parse::<u32>().ok())
        == Some(n)
}

#[derive(Default)]
struct PidFiles {
    stat: Option<std::fs::File>,
    io: Option<std::fs::File>,
    schedstat: Option<std::fs::File>,
    io_denied: bool,
}

/// pread the whole of `f` into `buf`, reopening the file `path()` names once if the kept fd fails or reads nothing
/// (the path is built only then: a beat reads ~1500 of these). A process's stat, io and schedstat are built in one
/// show, so a read that comes back short is the end.
fn read_kept(f: &mut Option<std::fs::File>, path: impl FnOnce() -> std::path::PathBuf, buf: &mut Vec<u8>) -> bool {
    use std::os::unix::fs::FileExt;
    let pread = |f: &std::fs::File, buf: &mut Vec<u8>| -> bool {
        buf.clear();
        let mut chunk = [0u8; 4096];
        loop {
            match f.read_at(&mut chunk, buf.len() as u64) {
                Ok(0) => return !buf.is_empty(),
                Ok(n) if n < chunk.len() => {
                    buf.extend_from_slice(&chunk[..n]);
                    return true;
                }
                Ok(n) => buf.extend_from_slice(&chunk[..n]),
                Err(_) => return false,
            }
        }
    };
    if let Some(k) = f.as_ref() {
        if pread(k, buf) {
            return true;
        }
    }
    *f = std::fs::File::open(path()).ok();
    match f.as_ref() {
        Some(k) => pread(k, buf),
        None => false,
    }
}

/// The fields of /proc/<pid>/stat after the command (which may hold spaces and parentheses: cut at the LAST ')').
fn stat_fields(s: &str) -> Option<(&str, Vec<&str>)> {
    let open = s.find('(')?;
    let close = s.rfind(')')?;
    let comm = &s[open + 1..close];
    Some((comm, s[close + 1..].split_ascii_whitespace().collect()))
}

impl Procs {
    pub fn new() -> Self {
        Procs {
            known: HashMap::new(),
            users: HashMap::new(),
            passwd_mtime: None,
            old_cputimes: 0,
            old_ms: 0,
            clk_tck: (unsafe { libc::sysconf(libc::_SC_CLK_TCK) }).max(1) as u64,
            page: (unsafe { libc::sysconf(libc::_SC_PAGESIZE) }).max(1) as u64,
            buf: String::with_capacity(4096),
            files: HashMap::new(),
            last_pid: None,
            listed_at: 0,
        }
    }

    fn refresh_users(&mut self, r: &Roots) {
        let p = r.etc.join("passwd");
        let m = std::fs::metadata(&p).and_then(|m| m.modified()).ok();
        if m == self.passwd_mtime && !self.users.is_empty() {
            return;
        }
        self.passwd_mtime = m;
        self.users.clear();
        for l in read_trim(&p).unwrap_or_default().lines() {
            let f: Vec<&str> = l.split(':').collect();
            if f.len() > 2 {
                if let Ok(uid) = f[2].parse() {
                    self.users.entry(uid).or_insert_with(|| f[0].to_string());
                }
            }
        }
    }

    pub fn user_of(&self, uid: u32) -> String {
        self.users.get(&uid).cloned().unwrap_or_else(|| uid.to_string())
    }

    /// Forget every process (nobody listens: the next listener gets every one as new).
    pub fn reset(&mut self) {
        self.known.clear();
        self.files.clear();
        self.old_ms = 0;
        self.last_pid = None;
    }

    /// The live processes (the known ones; a pid gone answers its stat read with an error and leaves in `collect`).
    /// THE NEWEST PID (round 4, feedback/ltop.md "Ltopd optimizations"): listing /proc was a tenth of a watched
    /// beat (1.4 ms for 510 processes: the kernel makes a dentry per pid). Pids are handed out in order, so the
    /// processes born since the last beat are among the pids above the newest one then: those few are probed and the
    /// rest is the known list. /proc is listed in full at the first beat, every `LIST_EVERY` whole beats, after more
    /// than `NEW_MAX` new pids and when the counter wrapped. A fixture tree is always listed.
    pub fn pids(&mut self, r: &Roots, whole: u64) -> Vec<u32> {
        let newest = if r.is_live() { newest_pid(r) } else { None };
        if let (Some(now), Some(was)) = (newest, self.last_pid) {
            if !self.known.is_empty() && now >= was && now - was <= NEW_MAX && whole < self.listed_at + LIST_EVERY {
                let mut out: Vec<u32> = self.known.keys().copied().collect();
                for n in was.saturating_sub(REPROBE) + 1..=now {
                    if !self.known.contains_key(&n) && is_process(r, n) {
                        out.push(n);
                    }
                }
                out.sort_unstable();
                self.last_pid = Some(now);
                return out;
            }
        }
        self.listed_at = whole;
        self.last_pid = newest;
        match std::fs::read_dir(&r.proc_) {
            Ok(rd) => rd.flatten().filter_map(|e| e.file_name().to_str()?.parse().ok()).collect(),
            Err(_) => Vec::new(),
        }
    }

    /// One beat. `cputimes` is the CPU collector's sum (btop's clock for process CPU); `mem_total` caps a bogus
    /// RSS. `net` is pid -> (down B/s, up B/s), `gpu` pid -> share. Returns {new, gone, rows}.
    #[allow(clippy::too_many_arguments)]
    pub fn collect(
        &mut self,
        r: &Roots,
        tick: u64,
        now_ms: u64,
        pids: &[u32],
        cputimes: u64,
        mem_total: u64,
        net: &HashMap<u32, (u64, u64)>,
        gpu: &HashMap<u32, ProcGpu>,
    ) -> Value {
        self.refresh_users(r);
        let dt_cpu = cputimes.saturating_sub(self.old_cputimes).max(1);
        let dt_ms = now_ms.saturating_sub(self.old_ms);
        let first = self.old_ms == 0;
        let mut new = Vec::new();
        let mut rows = Vec::with_capacity(pids.len());
        let mut bytes: Vec<u8> = Vec::with_capacity(4096);
        for &pid in pids {
            let base = || r.proc_path(&pid.to_string());
            let files = self.files.entry(pid).or_default();
            // THE QUIET PROCESS: a known single thread that has not run since its last read keeps its row.
            let ran = match self.known.get(&pid) {
                Some(p) if p.threads == 1 && !first => ran_ns(&mut files.schedstat, || base().join("schedstat"), &mut bytes),
                _ => None,
            };
            if let (Some(ran), Some(p)) = (ran, self.known.get_mut(&pid)) {
                if p.ran_ns == Some(ran) && now_ms < p.read_ms + QUIET_MS {
                    let (nd, nu) = match net.get(&pid) {
                        Some((d, u)) => (json!(d), json!(u)),
                        None => (Value::Null, Value::Null),
                    };
                    let gp = gpu.get(&pid).cloned().unwrap_or_default();
                    let (rd, wr) = if p.io_known { (json!(0), json!(0)) } else { (Value::Null, Value::Null) };
                    rows.push(json!([pid, p.ppid, p.state.to_string(), 0.0, p.mem, p.threads, p.nice, rd, wr,
                                     gp.pct.map(r1), gp.mem, nd, nu, p.cpu_t]));
                    p.seen = tick;
                    continue;
                }
            }
            if !read_kept(&mut files.stat, || base().join("stat"), &mut bytes) {
                self.files.remove(&pid);
                continue;
            }
            self.buf.clear();
            match std::str::from_utf8(&bytes) {
                Ok(t) => self.buf.push_str(t),
                Err(_) => self.buf.push_str(&String::from_utf8_lossy(&bytes)),
            }
            let Some((comm, f)) = stat_fields(&self.buf) else { continue };
            // f[0] = state (field 3), f[1] = ppid (4), f[11] utime (14), f[12] stime (15), f[16] nice (19),
            // f[17] threads (20), f[19] starttime (22), f[21] rss pages (24)
            if f.len() < 22 {
                continue;
            }
            let g = |i: usize| f[i].parse::<u64>().unwrap_or(0);
            let state = f[0].chars().next().unwrap_or('?');
            let ppid = g(1);
            let cpu_t = g(11) + g(12);
            let nice: i64 = f[16].parse().unwrap_or(0);
            let threads = g(17);
            let start = g(19);
            let mut mem = g(21) * self.page;
            let comm = comm.to_string();
            if mem >= mem_total && mem_total > 0 {
                // btop: stat's RSS can be wrong; statm's second field.
                if let Some(s) = read_trim(&base().join("statm")) {
                    mem = s.split_ascii_whitespace().nth(1).and_then(|x| x.parse::<u64>().ok()).unwrap_or(0) * self.page;
                }
            }
            let io = if files.io_denied {
                None
            } else if read_kept(&mut files.io, || base().join("io"), &mut bytes) {
                std::str::from_utf8(&bytes).ok().and_then(io_of)
            } else {
                files.io_denied = files.io.is_none();
                None
            };
            let fresh = !self.known.contains_key(&pid);
            if fresh {
                let cmd = read_bytes(&base().join("cmdline"), 1000)
                    .map(|b| {
                        let mut s = String::from_utf8_lossy(&b).replace('\0', " ");
                        while s.ends_with(' ') {
                            s.pop();
                        }
                        s
                    })
                    .unwrap_or_default();
                let uid = read_trim(&base().join("status"))
                    .and_then(|t| t.lines().find(|l| l.starts_with("Uid:"))?.split_ascii_whitespace().nth(1)?.parse::<u32>().ok());
                let user = uid.map(|u| self.user_of(u)).unwrap_or_default();
                new.push(json!([pid, comm, cmd, user, uid, r1(start as f64 / self.clk_tck as f64),
                                ppid == 2 || pid == 2]));
            }
            let prev = self.known.get(&pid).cloned();
            let cpu = match &prev {
                // a share of the whole machine to 0.001 % (round 4: ltop's per-core view multiplies it by the core
                // count, and 0.1 % of 22 cores was 2.2 % steps)
                Some(p) if !first => (100_000.0 * cpu_t.saturating_sub(p.cpu_t) as f64 / dt_cpu as f64).round() / 1000.0,
                _ => 0.0,
            };
            let (rd, wr) = match (&prev, io) {
                (Some(p), Some(io)) if dt_ms > 0 => (json!(rate(io.0, p.io.0, dt_ms)), json!(rate(io.1, p.io.1, dt_ms))),
                (_, None) => (Value::Null, Value::Null),
                _ => (json!(0), json!(0)),
            };
            let (nd, nu) = match net.get(&pid) {
                Some((d, u)) => (json!(d), json!(u)),
                None => (Value::Null, Value::Null),
            };
            let gp = gpu.get(&pid).cloned().unwrap_or_default();
            rows.push(json!([pid, ppid, state.to_string(), cpu.min(100.0), mem, threads, nice, rd, wr,
                             gp.pct.map(r1), gp.mem, nd, nu, cpu_t]));
            self.known.insert(pid, P {
                cpu_t,
                io: io.unwrap_or((0, 0)),
                seen: tick,
                state,
                ppid,
                mem,
                threads,
                nice,
                io_known: io.is_some(),
                ran_ns: ran,
                read_ms: now_ms,
            });
        }
        let gone: Vec<u32> = self.known.iter().filter(|(_, p)| p.seen != tick).map(|(k, _)| *k).collect();
        for g in &gone {
            self.known.remove(g);
        }
        self.files.retain(|p, _| self.known.contains_key(p));
        self.old_cputimes = cputimes;
        self.old_ms = now_ms;
        json!({ "new": new, "gone": gone, "rows": rows })
    }

    /// The detail of one process (btop's _collect_details): what is too costly for every row.
    pub fn detail(&self, r: &Roots, pid: u32, uptime: f64) -> Value {
        let base = r.proc_path(&pid.to_string());
        let Some(stat) = read_trim(&base.join("stat")) else { return json!({ "pid": pid, "gone": true }) };
        let (comm, f) = stat_fields(&stat).unwrap_or(("", Vec::new()));
        let start = f.get(19).and_then(|x| x.parse::<u64>().ok()).unwrap_or(0) as f64 / self.clk_tck as f64;
        let mut rollup = HashMap::new();
        for l in read_trim(&base.join("smaps_rollup")).unwrap_or_default().lines() {
            if let Some((k, v)) = l.split_once(':') {
                if let Some(kb) = v.split_ascii_whitespace().next().and_then(|x| x.parse::<u64>().ok()) {
                    rollup.insert(k.to_string(), kb << 10);
                }
            }
        }
        let io = read_trim(&base.join("io")).and_then(|t| io_of(&t));
        let link = |n: &str| std::fs::read_link(base.join(n)).ok().map(|p| p.to_string_lossy().into_owned());
        let state = f.first().copied().unwrap_or("?");
        let state_word = match state {
            "R" => "Running",
            "S" => "Sleeping",
            "D" => "Waiting",
            "Z" => "Zombie",
            "T" => "Stopped",
            "t" => "Tracing stop",
            "X" => "Dead",
            "I" => "Idle",
            "P" => "Parked",
            _ => "Unknown",
        };
        let status = read_trim(&base.join("status")).unwrap_or_default();
        let sf = |k: &str| status.lines().find(|l| l.starts_with(k)).and_then(|l| l.split(':').nth(1)).map(|s| s.trim().to_string());
        json!({
            "pid": pid, "comm": comm, "state": state, "status": state_word,
            "elapsed": (uptime - start).max(0.0).round(),
            "rss": rollup.get("Rss"), "pss": rollup.get("Pss"), "swap": rollup.get("Swap"),
            "readTotal": io.map(|x| x.0), "writeTotal": io.map(|x| x.1),
            "exe": link("exe"), "cwd": link("cwd"),
            "ctxVoluntary": sf("voluntary_ctxt_switches"), "ctxInvoluntary": sf("nonvoluntary_ctxt_switches"),
            "oomScore": read_trim(&base.join("oom_score")),
            "cgroup": read_trim(&base.join("cgroup")).and_then(|c| c.lines().last().map(|l| l.splitn(3, ':').nth(2).unwrap_or("").to_string())),
        })
    }
}

impl Default for Procs {
    fn default() -> Self {
        Self::new()
    }
}

/// /proc/<pid>/io read_bytes and write_bytes (the storage layer's, as btop shows); None without the right to read.
fn io_of(t: &str) -> Option<(u64, u64)> {
    let mut rd = None;
    let mut wr = None;
    for l in t.lines() {
        if let Some(v) = l.strip_prefix("read_bytes:") {
            rd = v.trim().parse().ok();
        } else if let Some(v) = l.strip_prefix("write_bytes:") {
            wr = v.trim().parse().ok();
        }
    }
    Some((rd?, wr?))
}

#[cfg(test)]
mod tests {
    #[test]
    fn stat_with_spaces_and_parens() {
        let s = "1234 (my (odd) prog) S 1 1234 1234 0 -1 4194304 100 0 0 0 7 3 0 0 20 0 4 0 555 1000 250 18446744073709551615";
        let (comm, f) = super::stat_fields(s).unwrap();
        assert_eq!(comm, "my (odd) prog");
        assert_eq!(f[0], "S");
        assert_eq!(f[1], "1");
        assert_eq!(f[11], "7");
        assert_eq!(f[12], "3");
        assert_eq!(f[17], "4");
        assert_eq!(f[19], "555");
        assert_eq!(f[21], "250");
    }
}
