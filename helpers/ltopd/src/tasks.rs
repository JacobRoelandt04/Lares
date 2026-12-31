// One look at every process: what the kernel says of each, taken by ltopd's own program inside it (bpf.rs: one system call, no text),
// or read from /proc, a file or two a process, where the kernel or the build has no such program. Both give the same `Raw`.
use crate::bpf::Bpf;
use crate::roots::Roots;
use crate::util::{lines, list_dir, read_trim, Kept, Nums};
use std::collections::HashMap;
use std::fs::File;
use std::path::Path;

/// One process as the kernel has it: `struct row` of bpf/ltop.bpf.c, member for member.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct Raw {
    pub pid: u32,
    pub ppid: u32,
    /// `NO_UID`: /proc's stat does not say.
    pub uid: u32,
    pub threads: u32,
    /// On a CPU, all its threads, the ended ones too.
    pub ran_ns: u64,
    /// Since the boot.
    pub start_ns: u64,
    /// Pages.
    pub rss: u64,
    /// Bytes from and to the disks.
    pub read: u64,
    pub written: u64,
    /// Bytes from and to the network.
    pub rx: u64,
    pub tx: u64,
    /// Which file descriptors are open, as one number: another number, others are. 0: not known.
    pub fds: u64,
    pub nice: i8,
    /// /proc/<pid>/stat's letter.
    pub state: u8,
    pub kernel: bool,
    /// `rx` and `tx` count for something.
    pub net: bool,
    pub io: bool,
    pub pad: [u8; 3],
    pub comm: [u8; 16],
}

pub const NO_UID: u32 = u32::MAX;

/// What a look must bring beyond the usual: each costs something a process.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Ask {
    pub io: bool,
    pub net: bool,
    pub fds: bool,
}

impl Raw {
    pub fn comm(&self) -> String {
        String::from_utf8_lossy(self.comm.split(|b| *b == 0).next().unwrap_or_default()).into_owned()
    }

    /// Whether two looks at a process a moment apart are of the same one, member by member (its counters have moved on; /proc adds what a
    /// kernel worker is at to its name).
    pub fn same_as(&self, o: &Raw) -> bool {
        let near = |a: u64, b: u64, by: u64| a.abs_diff(b) <= by;
        (self.pid, self.ppid, self.threads, self.nice, self.kernel) == (o.pid, o.ppid, o.threads, o.nice, o.kernel)
            && (self.kernel || self.comm == o.comm)
            && near(self.start_ns, o.start_ns, 20_000_000)
            && near(self.ran_ns, o.ran_ns, 1_000_000_000)
            && near(self.rss, o.rss, 4096)
    }
}

/// /proc/<pid>/io's read_bytes and write_bytes (the storage layer's, as btop shows).
pub fn io_of(text: &[u8]) -> Option<(u64, u64)> {
    let of = |k: &[u8]| lines(text).find_map(|l| Nums(l.strip_prefix(k)?).next());
    Some((of(b"read_bytes:")?, of(b"write_bytes:")?))
}

pub fn clk_tck() -> u64 {
    (unsafe { libc::sysconf(libc::_SC_CLK_TCK) }).max(1) as u64
}

/// /proc/<pid>/stat: "pid (command) state ppid ...". The command may hold spaces and parentheses: it ends at the LAST ')'.
fn raw_of(pid: u32, stat: &[u8], io: Option<(u64, u64)>) -> Option<Raw> {
    let from = stat.iter().position(|b| *b == b'(')? + 1;
    let to = stat.iter().rposition(|b| *b == b')')?;
    let mut fields = stat.get(to + 2..)?.split(|b| *b == b' ');
    let state = *fields.next()?.first()?;
    // the one that many places after the last
    let mut after = |n: usize| {
        fields.nth(n - 1).map_or(0, |f| Nums(f).next().unwrap_or(0) as i64 * if f.starts_with(b"-") { -1 } else { 1 })
    };
    let ppid = after(1) as u32; // the 4th
    let ran = after(10) + after(1); // utime (14th), stime
    let nice = after(4) as i8; // the 19th
    let threads = after(1) as u32;
    let start = after(2) as u64; // the 22nd
    let rss = after(2) as u64;
    let tick = 1_000_000_000 / clk_tck();
    let mut raw = Raw {
        pid,
        ppid,
        uid: NO_UID,
        threads,
        ran_ns: ran as u64 * tick,
        start_ns: start * tick,
        rss,
        nice,
        state,
        kernel: pid == 2 || ppid == 2,
        io: io.is_some(),
        ..Raw::default()
    };
    (raw.read, raw.written) = io.unwrap_or_default();
    let comm = &stat[from..to];
    let n = comm.len().min(15);
    raw.comm[..n].copy_from_slice(&comm[..n]);
    Some(raw)
}

/// One process, from /proc.
pub fn from_proc(r: &Roots, pid: u32, io: bool) -> Option<Raw> {
    let dir = r.proc_path(&pid.to_string());
    let io = if io { read_trim(&dir.join("io")).and_then(|t| io_of(t.as_bytes())) } else { None };
    raw_of(pid, read_trim(&dir.join("stat"))?.as_bytes(), io)
}

/// A process's files, kept open while it lives: a reaped one's descriptor answers ESRCH, so a pid used again never reads another process.
struct Files {
    stat: Kept,
    io: Kept,
    fd: Option<File>,
    /// Its leader's time on a CPU: the cheapest file of all, and what it said.
    ran: Kept,
    ran_ns: Option<u64>,
    read_ms: u64,
    raw: Raw,
}

/// A process of one thread that did not run since the look before did nothing: what others did to it (a nice, pages taken back) is read
/// this much later. (Of more threads the kernel's word is the leader's alone.)
const QUIET_MS: u64 = 10_000;

/// Listing /proc is a third of such a look: done once a second, however often somebody looks (a process that ended answers for itself).
const LIST_MS: u64 = 900;

/// /proc's side of the look.
#[derive(Default)]
pub struct Tasks {
    pids: Vec<u32>,
    listed_ms: Option<u64>,
    files: HashMap<u32, Files>,
    asked: Ask,
    raws: Vec<Raw>,
    buf: Vec<u8>,
}

impl Tasks {
    pub fn scan<'a>(&'a mut self, r: &Roots, bpf: Option<&'a mut Bpf>, ask: &Ask, now_ms: u64) -> &'a [Raw] {
        if let Some(b) = bpf {
            if let Some(n) = b.scan(ask) {
                return b.rows(n);
            }
            self.read(r, Some(b), ask, now_ms);
        } else {
            self.read(r, None, ask, now_ms);
        }
        &self.raws
    }

    fn read(&mut self, r: &Roots, bpf: Option<&Bpf>, ask: &Ask, now_ms: u64) {
        let same_ask = std::mem::replace(&mut self.asked, *ask) == *ask;
        if self.listed_ms.is_none_or(|at| now_ms >= at + LIST_MS) {
            self.pids = list_dir(&r.proc_).iter().filter_map(|n| n.parse().ok()).collect();
            self.listed_ms = Some(now_ms);
        }
        let mut known = std::mem::replace(&mut self.files, HashMap::with_capacity(self.pids.len()));
        self.raws.clear();
        for &pid in &self.pids {
            let mut f = known.remove(&pid).unwrap_or_else(|| Files::of(&r.proc_path(&pid.to_string())));
            let ran = if f.raw.threads < 2 { f.ran.text(&mut self.buf).and_then(|t| Nums(t).next()) } else { None };
            let quiet = ran.is_some() && ran == f.ran_ns && now_ms < f.read_ms + QUIET_MS;
            if !(quiet && same_ask) {
                if !f.read(r, pid, ask, &mut self.buf) {
                    continue; // it ended
                }
                (f.ran_ns, f.read_ms) = (ran, now_ms);
            }
            if let Some((rx, tx)) = bpf.filter(|_| ask.net).and_then(|b| b.net_of(pid)) {
                (f.raw.net, f.raw.rx, f.raw.tx) = (true, rx, tx);
            }
            self.raws.push(f.raw);
            self.files.insert(pid, f);
        }
    }

    /// Nobody asks: the files are closed.
    pub fn rest(&mut self) {
        if self.listed_ms.is_some() {
            *self = Tasks::default();
        }
    }
}

impl Files {
    fn of(dir: &Path) -> Files {
        let k = |n: &str| Kept::new(dir.join(n));
        Files {
            stat: k("stat"),
            io: k("io"),
            fd: File::open(dir.join("fd")).ok(),
            ran: k("schedstat"),
            ran_ns: None,
            read_ms: 0,
            raw: Raw::default(),
        }
    }

    fn read(&mut self, r: &Roots, pid: u32, ask: &Ask, buf: &mut Vec<u8>) -> bool {
        let io = if ask.io { self.io.text(buf).and_then(io_of) } else { None };
        let Some(raw) = self.stat.text(buf).and_then(|t| raw_of(pid, t, io)) else { return false };
        self.raw = raw;
        if ask.fds && !raw.kernel {
            self.raw.fds = self.open_fds(r, pid).map_or(0, |n| n + 1);
        }
        true
    }

    /// How many descriptors it has open: the size of /proc/<pid>/fd (Linux 6.2; before it says 0); a fixture's tree counts its entries.
    fn open_fds(&self, r: &Roots, pid: u32) -> Option<u64> {
        if r.is_live() {
            self.fd.as_ref()?.metadata().ok().map(|m| m.len()).filter(|n| *n > 0)
        } else {
            Some(list_dir(&r.proc_path(&format!("{pid}/fd"))).len() as u64)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stat_with_spaces_and_parens() {
        let s = "1234 (my (odd) prog) S 1 1234 1234 0 -1 4194304 100 0 0 0 7 3 0 0 20 -5 4 0 555 1000 250 18446744073709551615";
        let r = raw_of(1234, s.as_bytes(), Some((1, 2))).unwrap();
        let tick = 1_000_000_000 / clk_tck();
        assert_eq!(
            (r.comm().as_str(), r.state, r.ppid, r.nice, r.threads, r.rss),
            ("my (odd) prog", b'S', 1, -5, 4, 250)
        );
        assert_eq!((r.ran_ns, r.start_ns, r.read, r.written, r.io), (10 * tick, 555 * tick, 1, 2, true));
        assert!(raw_of(1, b"1 (cut", None).is_none());
    }

    #[test]
    fn io_counts_the_disks() {
        assert_eq!(io_of(b"rchar: 9\nwchar: 9\nsyscr: 1\nsyscw: 1\nread_bytes: 4096\nwrite_bytes: 8192\ncancelled_write_bytes: 0\n"), Some((4096, 8192)));
        assert_eq!(io_of(b""), None);
    }
}
