// Which processes hold which GPU nodes (/dev/dri/*, /dev/nvidiaN): the guard's holders and the per-process
// GPU columns both read this. Reading every fd of every process is the expensive part of a GPU monitor (500
// processes x ~50 fds of readlink a beat), so it runs only when somebody needs it -- the guard of an awake headless
// card, or a client watching processes -- and a known process is re-walked every `FULL_EVERY` beats; a new one
// at once (`every`). A process's DRM fds are kept between walks (their fdinfo is re-read every beat by the caller).
use crate::roots::Roots;
use crate::util::list_dir;
use std::collections::HashMap;
use std::fs;

/// A known process is re-walked every this many beats while a client watches; `CLOSED_EVERY` with nobody
/// listening (the guard of an awake headless GPU only). A new process is walked at once either way, and one that
/// holds a guarded card's node every beat. 10: the walk was 40 % of a watched beat at 3 (measured); an old
/// process that opens a GPU late (a browser starting a video) shows its share within 10 s.
pub const FULL_EVERY: u64 = 10;
pub const CLOSED_EVERY: u64 = 15;
/// THE COUNT (round 4, feedback/ltop.md "Ltopd optimizations"): a due process whose number of open fds is the
/// number its last walk found is not walked again (the readlinks were a third of a watched beat: ~400 a beat,
/// 2.5 us each, against one stat of its fd directory, whose size the kernel reports as the count since 6.2; a kernel
/// before that says 0 for a directory with fds, which never matches, and walks as before; a kernel thread has none,
/// and an unreadable directory stays unreadable). One that swapped an fd for a GPU node at the same count is still
/// found by the walk every `BACKSTOP` beats.
pub const BACKSTOP: u64 = 60;

#[derive(Clone, Debug)]
pub struct Held {
    pub fd: String,
    pub node: String, // "/dev/dri/renderD128"
}

#[derive(Default)]
pub struct FdScan {
    /// pid -> (comm, held GPU nodes, beat walked or counted)
    pub procs: HashMap<u32, (String, Vec<Held>, u64)>,
    /// pid -> (the fds its last walk found -- the stat's count where the directory could not be read; the beat of that walk)
    counts: HashMap<u32, (Option<u64>, u64)>,
}

/// How many fds `pid` has open: the size of /proc/<pid>/fd (Linux 6.2+); a fixture's tree counts its entries.
fn fd_count(r: &Roots, fd_dir: &std::path::Path) -> Option<u64> {
    if r.is_live() {
        fs::metadata(fd_dir).ok().map(|m| m.len())
    } else {
        fs::read_dir(fd_dir).ok().map(|rd| rd.count() as u64)
    }
}

fn is_gpu_node(t: &str) -> bool {
    t.starts_with("/dev/dri/") || (t.starts_with("/dev/nvidia") && t != "/dev/nvidiactl" && !t.starts_with("/dev/nvidia-"))
}

impl FdScan {
    /// Bring the map up to date for this beat. `pids` is the live process list (None: list /proc here).
    /// `hot`: the nodes of guarded cards (a holder of one is re-walked every beat).
    pub fn update(&mut self, r: &Roots, tick: u64, pids: Option<&[u32]>, every: u64, hot: &[String]) {
        let listed: Vec<u32>;
        let pids = match pids {
            Some(p) => p,
            None => {
                listed = list_dir(&r.proc_.clone()).iter().filter_map(|n| n.parse().ok()).collect();
                &listed
            }
        };
        let mut alive: HashMap<u32, ()> = HashMap::with_capacity(pids.len());
        for &pid in pids {
            alive.insert(pid, ());
            // `counted`: a due process that may be passed over when its fd count stands still
            let (due, counted) = match self.procs.get(&pid) {
                None => (true, false),
                // One that holds a GPU node is re-walked every beat: when the last real user lets go the guard
                // stops reading at once (slow only in the safe direction: a new holder is seen a few beats late).
                Some((_, held, _)) if held.iter().any(|h| hot.contains(&h.node)) => (true, false),
                Some((_, _, at)) => (tick >= at + every && (pid as u64 + tick) % every == 0, true),
            };
            if !due {
                continue;
            }
            let base = r.proc_path(&pid.to_string());
            let fd_dir = base.join("fd");
            let n = fd_count(r, &fd_dir);
            if counted {
                if let Some(&(was, walked)) = self.counts.get(&pid) {
                    if n == was && tick < walked + BACKSTOP {
                        if let Some(e) = self.procs.get_mut(&pid) {
                            e.2 = tick;
                        }
                        continue;
                    }
                }
            }
            let comm = fs::read_to_string(base.join("comm")).map(|s| s.trim_end().to_string()).unwrap_or_default();
            let mut held = Vec::new();
            let mut found = None;
            if let Ok(rd) = fs::read_dir(&fd_dir) {
                let mut k = 0u64;
                for e in rd.flatten() {
                    k += 1;
                    if let Ok(t) = fs::read_link(e.path()) {
                        let t = t.to_string_lossy();
                        if is_gpu_node(&t) {
                            held.push(Held { fd: e.file_name().to_string_lossy().into_owned(), node: t.into_owned() });
                        }
                    }
                }
                found = Some(k);
            }
            self.procs.insert(pid, (comm, held, tick));
            // a directory we may not read is known by its count (root reads every one; a test run as a user does not)
            self.counts.insert(pid, (found.or(n), tick));
        }
        self.procs.retain(|p, _| alive.contains_key(p));
        self.counts.retain(|p, _| alive.contains_key(p));
    }

    /// Forget every process (nobody needs the walk).
    pub fn clear(&mut self) {
        self.procs.clear();
        self.counts.clear();
    }

    /// node -> comms holding it (the guard's input).
    pub fn devices(&self) -> HashMap<String, Vec<String>> {
        let mut m: HashMap<String, Vec<String>> = HashMap::new();
        for (comm, held, _) in self.procs.values() {
            for h in held {
                let e = m.entry(h.node.clone()).or_default();
                if !e.contains(comm) {
                    e.push(comm.clone());
                }
            }
        }
        m
    }
}
