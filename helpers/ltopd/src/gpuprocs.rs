// Which GPU nodes (/dev/dri/*, /dev/nvidiaN) each process has open, and what it has of the cards through them: its busiest engine's share
// and its memory, from the DRM fdinfo of its clients (every driver that keeps the standard keys), and from NVML's process lists for
// NVIDIA. The guard's holders (guard.rs) come from the same nodes.
//
// WHAT IS LEFT ALONE. Going through a process's descriptors is the expensive part of a GPU monitor: it is done again when others are open
// than before (`Raw::fds`; through /proc not at every look), and every `WALK_MS` for what that number cannot show. An fdinfo is written by
// the driver, which goes through the client's buffers for it: it is read again when its process ran, or when its engines were busy.
use crate::bpf::Bpf;
use crate::gpu::Gpus;
use crate::procs::Proc;
use crate::roots::Roots;
use crate::tasks::Raw;
use crate::util::{list_dir, read_trim};
use std::collections::HashMap;
use std::os::fd::AsRawFd;
use std::path::Path;

/// One process's share, summed over cards: busy % (the busiest engine), memory (VRAM, or the GPU's resident memory on an integrated card).
#[derive(Default, Clone, Copy, Debug)]
pub struct Share {
    pub pct: Option<f64>,
    pub mem: Option<u64>,
}

/// What a process has open.
#[derive(Default)]
pub struct Clients {
    nodes: Vec<Node>,
    list: Vec<Client>,
    /// The last walk's `Raw::fds`, and when it was.
    fds: u64,
    walked_ms: Option<u64>,
    /// NVML's word on it, this look's.
    nvidia: Option<Share>,
}

struct Node {
    fd: u32,
    path: String,
    /// Its DRM client: several descriptors can be one client's (61 of 20 clients here).
    client: Option<u64>,
}

struct Client {
    id: u64,
    card: String,
    engines: Vec<Engine>,
    pct: Option<f64>,
    mem: Option<u64>,
}

struct Engine {
    name: String,
    /// Busy ns, or cycles of `of`.
    busy: u64,
    of: Option<u64>,
}

const WALK_MS: u64 = 60_000;
/// Through /proc a walk is a link to read for each descriptor (a browser has hundreds, others every second): no sooner than this.
const WALK_PROC_MS: u64 = 10_000;

fn is_gpu_node(t: &str) -> bool {
    t.starts_with("/dev/dri/")
        || t.strip_prefix("/dev/nvidia").is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
}

fn nodes_of(r: &Roots, bpf: Option<&Bpf>, pid: u32) -> Vec<Node> {
    let node = |fd: u32, path: String| Node { fd, path, client: None };
    if let Some(open) = bpf.and_then(|b| b.nodes(pid)) {
        return open
            .filter_map(|(fd, major, minor)| {
                let path = match (major, minor) {
                    (195, 0..=253) => format!("/dev/nvidia{minor}"),
                    (226, 128..=191) => format!("/dev/dri/renderD{minor}"),
                    (226, 0..=63) => format!("/dev/dri/card{minor}"),
                    _ => return None,
                };
                Some(node(fd, path))
            })
            .collect();
    }
    let path = r.proc_path(&format!("{pid}/fd"));
    let Ok(dir) = std::fs::File::open(&path) else { return Vec::new() };
    let mut to = [0u8; 256];
    // (from the folder: a path from the root down for each of them costs as much again)
    let mut link = |name: &str| {
        let name = std::ffi::CString::new(name).ok()?;
        let n = unsafe { libc::readlinkat(dir.as_raw_fd(), name.as_ptr(), to.as_mut_ptr() as *mut _, to.len()) };
        std::str::from_utf8(to.get(..usize::try_from(n).ok()?)?).ok().filter(|t| is_gpu_node(t)).map(String::from)
    };
    list_dir(&path).iter().filter_map(|fd| Some(node(fd.parse().ok()?, link(fd)?))).collect()
}

impl Clients {
    /// Bring the nodes up to a look. `guarded`: the nodes of the cards the guard asks the holders of: whoever holds one is walked at every
    /// look, so the card is let go when its last user is.
    pub fn walk(&mut self, r: &Roots, bpf: Option<&Bpf>, raw: &Raw, guarded: &[String], now_ms: u64) {
        if raw.kernel {
            return;
        }
        if let Some(at) = self.walked_ms {
            let soon = if bpf.is_some_and(Bpf::looks) { 0 } else { WALK_PROC_MS };
            // (0: the kernel does not say)
            let others = raw.fds != self.fds || raw.fds == 0;
            if !(now_ms >= at + WALK_MS
                || (now_ms >= at + soon && others)
                || self.nodes.iter().any(|n| guarded.contains(&n.path)))
            {
                return;
            }
        }
        // every process is new to the first look: their next walks are spread over the time to come
        let spread = if self.walked_ms.is_none() { raw.pid as u64 * 997 % WALK_MS } else { 0 };
        self.walked_ms = Some(now_ms.saturating_sub(spread));
        self.fds = raw.fds;
        let was = std::mem::replace(&mut self.nodes, nodes_of(r, bpf, raw.pid));
        for n in &mut self.nodes {
            n.client = was.iter().find(|w| w.fd == n.fd && w.path == n.path).and_then(|w| w.client);
        }
    }

    pub fn share(&self, gpus: &Gpus) -> Share {
        let mut s = self.nvidia.unwrap_or_default();
        for c in &self.list {
            // a share only from a card known to attribute: before that, and on one that never does, "—"
            if let Some(p) = c.pct.filter(|_| gpus.attributes(&c.card) == Some(true)) {
                s.pct = Some(s.pct.unwrap_or(0.0).max(p));
            }
            if let Some(m) = c.mem {
                s.mem = Some(s.mem.unwrap_or(0) + m);
            }
        }
        s
    }

    /// Read a card's clients again. Returns the time its engines were busy for this process, % of the time since the last look.
    fn read(&mut self, dir: &Path, card: &str, nodes: &[String], shared_memory: bool, ran: bool, ms: u64) -> f64 {
        let mine = |n: &Node| nodes.contains(&n.path);
        let known = |n: &Node| n.client.is_some_and(|id| self.list.iter().any(|c| c.id == id && c.card == card));
        let still = |c: &Client| c.engines.is_empty() || c.pct == Some(0.0);
        if !ran
            && self.nodes.iter().filter(|n| mine(n)).all(known)
            && self.list.iter().filter(|c| c.card == card).all(still)
        {
            return 0.0;
        }
        let mut busy = 0.0;
        let mut seen: Vec<u64> = Vec::new();
        for n in self.nodes.iter_mut().filter(|n| mine(n)) {
            if n.client.is_some_and(|id| seen.contains(&id)) {
                continue;
            }
            let Some(text) = read_trim(&dir.join(n.fd.to_string())) else { continue };
            n.client = value(&text, "drm-client-id").and_then(|v| v.parse().ok());
            let Some(id) = n.client.filter(|id| !seen.contains(id)) else { continue };
            seen.push(id);
            let at = self.list.iter().position(|c| c.id == id && c.card == card);
            let was = at.map(|i| self.list.swap_remove(i).engines).unwrap_or_default();
            let (client, b) = Client::read(id, card, &text, shared_memory, &was, ms);
            busy += b;
            self.list.push(client);
        }
        self.list.retain(|c| c.card != card || seen.contains(&c.id));
        busy
    }
}

fn value<'a>(text: &'a str, key: &str) -> Option<&'a str> {
    text.lines().find_map(|l| l.strip_prefix(key)?.strip_prefix(':')).map(str::trim)
}

impl Client {
    fn read(id: u64, card: &str, text: &str, shared_memory: bool, was: &[Engine], ms: u64) -> (Client, f64) {
        let mut c = Client { id, card: card.into(), engines: Vec::new(), pct: None, mem: None };
        let mut all = 0.0;
        for (k, v) in text.lines().filter_map(|l| l.split_once(':')).map(|(k, v)| (k.trim(), v.trim())) {
            let first = || v.split_ascii_whitespace().next().and_then(|x| x.parse::<u64>().ok()).unwrap_or(0);
            if let Some(name) = k.strip_prefix("drm-engine-").filter(|n| !n.starts_with("capacity-")) {
                let cap = value(text, &format!("drm-engine-capacity-{name}"))
                    .and_then(|x| x.parse::<f64>().ok())
                    .unwrap_or(1.0)
                    .max(1.0);
                let e = Engine { name: name.into(), busy: first(), of: None };
                if let Some(o) = was.iter().find(|o| o.name == e.name && o.of.is_none()).filter(|_| ms > 0) {
                    let u = e.busy.saturating_sub(o.busy) as f64 / (ms as f64 * 1e4 * cap);
                    all += u;
                    c.pct = Some(c.pct.unwrap_or(0.0).max(u.min(100.0)));
                }
                c.engines.push(e);
            } else if let Some(name) = k.strip_prefix("drm-cycles-") {
                let of = value(text, &format!("drm-total-cycles-{name}")).and_then(|x| x.parse().ok()).unwrap_or(0);
                let e = Engine { name: name.into(), busy: first(), of: Some(of) };
                if let Some((busy, was_of)) =
                    was.iter().find(|o| o.name == e.name).and_then(|o| Some((o.busy, o.of?))).filter(|(_, w)| of > *w)
                {
                    let u = e.busy.saturating_sub(busy) as f64 * 100.0 / (of - was_of) as f64;
                    all += u;
                    c.pct = Some(c.pct.unwrap_or(0.0).max(u.min(100.0)));
                }
                c.engines.push(e);
            } else if k == "drm-memory-vram"
                || k.starts_with("drm-resident-vram")
                || k.starts_with("drm-resident-local")
                || (shared_memory && (k.starts_with("drm-resident-system") || k == "drm-memory-gtt"))
            {
                c.mem = Some(c.mem.unwrap_or(0) + mem_bytes(v));
            }
        }
        (c, all)
    }
}

/// "123 KiB" / "4 MiB" / "123" -> bytes
fn mem_bytes(v: &str) -> u64 {
    let mut it = v.split_ascii_whitespace();
    let n: u64 = it.next().and_then(|x| x.parse().ok()).unwrap_or(0);
    match it.next() {
        Some("KiB") | Some("kB") => n << 10,
        Some("MiB") => n << 20,
        Some("GiB") => n << 30,
        _ => n,
    }
}

/// Every process's share of the cards that are read this beat. `ms`: since the last time.
pub fn read(r: &Roots, gpus: &mut Gpus, procs: &mut [Proc], ms: u64) {
    for g in gpus.list.iter_mut().filter(|g| g.has_fdinfo()) {
        let mut busy = 0.0;
        for p in procs.iter_mut().filter(|p| !p.gpu.nodes.is_empty()) {
            let dir = r.proc_path(&format!("{}/fdinfo", p.raw.pid));
            busy += p.gpu.read(&dir, g.id(), &g.nodes, g.shares_memory(), p.ran, ms);
        }
        g.judge(busy);
    }
    let nvidia: HashMap<u32, Share> =
        gpus.nvml_procs().map(|(pid, pct, mem)| (pid, Share { pct: pct.map(f64::from), mem })).collect();
    for p in procs.iter_mut() {
        p.gpu.nvidia = nvidia.get(&p.raw.pid).copied();
        p.ran = false;
    }
}

/// Node -> the names of the processes that hold it (the guard's input).
pub fn holders(procs: &[Proc]) -> HashMap<String, Vec<String>> {
    let mut m: HashMap<String, Vec<String>> = HashMap::new();
    for p in procs {
        for n in &p.gpu.nodes {
            let of = m.entry(n.path.clone()).or_default();
            let name = p.raw.comm();
            if !of.contains(&name) {
                of.push(name);
            }
        }
    }
    m
}

#[cfg(test)]
mod tests {
    #[test]
    fn mem_units() {
        assert_eq!(super::mem_bytes("12 KiB"), 12 << 10);
        assert_eq!(super::mem_bytes("3 MiB"), 3 << 20);
        assert_eq!(super::mem_bytes("4096"), 4096);
    }

    #[test]
    fn a_card_s_own_nodes_only() {
        for (n, yes) in [
            ("/dev/dri/card0", true),
            ("/dev/nvidia0", true),
            ("/dev/nvidiactl", false),
            ("/dev/nvidia-uvm", false),
            ("/dev/null", false),
        ] {
            assert_eq!(super::is_gpu_node(n), yes, "{n}");
        }
    }
}
