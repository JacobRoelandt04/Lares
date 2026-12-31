// Memory, swap, mounted disks (space + I/O) and every physical block device's I/O.
// Ported from btop 1.4.8 src/linux/btop_collect.cpp (Mem::collect, convert_ascii_escapes, the ZFS ARC read).
// Apache-2.0, see NOTICE. Filtering (btop's disks_filter / use_fstab) is the client's: the daemon sends every
// physical mount and lets ltop.jsonc decide what shows.
use crate::history::History;
use crate::roots::Roots;
use crate::util::{lines, list_dir, rate, read_trim, read_u64, whole, word, Kept, Nums};
use serde_json::{json, Value};
use std::os::fd::AsRawFd;

const ARCSTATS: &str = "spl/kstat/zfs/arcstats";

/// /proc/meminfo's figures, in bytes; `cached` and `available` with ZFS's ARC as btop counts it.
#[derive(Default)]
struct Info {
    available: u64,
    cached: u64,
    free: u64,
    swap_total: u64,
    swap_free: u64,
}

/// A line of /proc/diskstats: bytes read, bytes written, ms busy.
struct Io {
    name: String,
    now: [u64; 3],
    was: [u64; 3],
    /// When `now` was, ms.
    at: u64,
    /// The count at the last whole beat, while sub-beats run between them.
    whole: Option<[u64; 3]>,
    /// Bytes a second read and written, % of the time busy (NaN before a second reading).
    rate: [f32; 3],
    /// The (read, write) slots of the series it feeds: a mount's, the disk's own. Without one its numbers are passed over.
    feeds: Vec<[usize; 2]>,
}

impl Io {
    /// `line`: what stands after its name.
    fn new(name: &[u8], line: &[u8], now_ms: u64) -> Io {
        let now = Io::numbers(line);
        Io {
            name: String::from_utf8_lossy(name).into_owned(),
            now,
            was: now,
            at: now_ms,
            whole: None,
            rate: [f32::NAN; 3],
            feeds: Vec::new(),
        }
    }

    fn numbers(line: &[u8]) -> [u64; 3] {
        // reads merged sectors ms, writes merged sectors ms, in flight, ms busy; a sector is 512 bytes here whatever the device's is
        let mut n = Nums(line);
        [n.nth(2).unwrap_or(0) * 512, n.nth(3).unwrap_or(0) * 512, n.nth(2).unwrap_or(0)]
    }

    fn count(&mut self, line: &[u8], now_ms: u64) {
        if self.feeds.is_empty() || now_ms <= self.at {
            return;
        }
        (self.was, self.now) = (self.now, Io::numbers(line));
        self.rate = rates(&self.now, &self.was, now_ms - self.at);
        self.at = now_ms;
    }
}

/// A line of /proc/diskstats after its two numbers: (name, what stands after it).
fn device(mut line: &[u8]) -> Option<(&[u8], &[u8])> {
    word(&mut line)?;
    word(&mut line)?;
    Some((word(&mut line)?, line))
}

struct Mount {
    path: String,
    fstype: String,
    /// Its place in `Mem::io`.
    io: Option<usize>,
}

struct Disk {
    io: usize,
    model: Option<String>,
    size: Option<u64>,
}

pub struct Mem {
    meminfo: Kept,
    diskstats: Kept,
    arcstats: Option<Kept>,
    /// /proc/self/mounts, held for its poll: the kernel says there when the table changed.
    table: Option<std::fs::File>,
    pub total: u64,
    now: Info,
    /// Every line of diskstats, in its order.
    io: Vec<Io>,
    /// The physical mounts, one a device: the first of several of one source (btrfs subvolumes) speaks for all.
    mounts: Vec<Mount>,
    /// The whole physical disks.
    disks: Vec<Disk>,
    /// used, available, cached, free, swap
    slots: Option<[usize; 5]>,
    whole_ms: u64,
}

/// Physical filesystems (btop's only_physical): /proc/filesystems minus nodev, squashfs, nullfs; plus zfs.
/// (mount, source, fstype) in /proc/self/mounts' order.
fn physical_mounts(r: &Roots) -> Vec<(String, String, String)> {
    let mut fstypes: Vec<String> = vec!["zfs".into(), "wslfs".into(), "drvfs".into()];
    for l in read_trim(&r.proc_path("filesystems")).unwrap_or_default().lines() {
        if !l.starts_with("nodev") {
            let t = l.trim();
            if !matches!(t, "squashfs" | "nullfs" | "") {
                fstypes.push(t.to_string());
            }
        }
    }
    let mut out = Vec::new();
    for l in read_trim(&r.proc_path("self/mounts")).unwrap_or_default().lines() {
        let f: Vec<&str> = l.split_ascii_whitespace().collect();
        if f.len() < 3 || !fstypes.iter().any(|t| t == f[2]) {
            continue;
        }
        out.push((unescape(f[1]), f[0].to_string(), f[2].to_string()));
    }
    out
}

/// "\040" -> " " (a mount point with a space).
pub fn unescape(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'\\' && i + 3 < b.len() && b[i + 1..i + 4].iter().all(|c| (b'0'..=b'7').contains(c)) {
            out.push((b[i + 1] - b'0') * 64 + (b[i + 2] - b'0') * 8 + (b[i + 3] - b'0'));
            i += 4;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// (total, available) of a mount point: statvfs live, or the fixture's fake/statvfs line "<mount>\t<total>\t<avail>".
fn space(r: &Roots, mount: &str) -> Option<(u64, u64)> {
    if let Some(p) = r.fake_file("statvfs") {
        for l in read_trim(&p)?.lines() {
            let f: Vec<&str> = l.split('\t').collect();
            if f.len() == 3 && f[0] == mount {
                return Some((f[1].parse().ok()?, f[2].parse().ok()?));
            }
        }
        return None;
    }
    if !r.is_live() {
        return None;
    }
    let c = std::ffi::CString::new(mount).ok()?;
    let mut s: libc::statvfs = unsafe { std::mem::zeroed() };
    if unsafe { libc::statvfs(c.as_ptr(), &mut s) } != 0 {
        return None;
    }
    let fr = s.f_frsize as u64;
    Some((s.f_blocks as u64 * fr, s.f_bavail as u64 * fr))
}

/// The block device a mount's source is: "/dev/nvme0n1p2" -> "nvme0n1p2" (a link like /dev/mapper/x resolved
/// through the device tree: /sys/class/block/<name>).
fn dev_name(r: &Roots, src: &str) -> Option<String> {
    let p = r.map_abs(src);
    let canon = std::fs::canonicalize(&p).unwrap_or(p);
    let name = canon.file_name()?.to_string_lossy().into_owned();
    if r.sys_path(&format!("class/block/{name}")).exists() {
        Some(name)
    } else {
        None
    }
}

fn rates(now: &[u64; 3], was: &[u64; 3], ms: u64) -> [f32; 3] {
    [rate(now[0], was[0], ms), rate(now[1], was[1], ms), (rate(now[2], was[2], ms) / 10.0).min(100.0)]
}

impl Mem {
    pub fn new(r: &Roots) -> Self {
        let mut m = Mem {
            meminfo: Kept::new(r.proc_path("meminfo")),
            diskstats: Kept::new(r.proc_path("diskstats")),
            arcstats: None,
            table: std::fs::File::open(r.proc_path("self/mounts")).ok(),
            total: 1,
            now: Info::default(),
            io: Vec::new(),
            mounts: Vec::new(),
            disks: Vec::new(),
            slots: None,
            whole_ms: 0,
        };
        m.read_info(&mut Vec::new());
        m
    }

    fn read_info(&mut self, buf: &mut Vec<u8>) {
        let mut n = Info::default();
        let mut available = None;
        for line in self.meminfo.text(buf).map(lines).into_iter().flatten() {
            let to = match line.split(|b| *b == b':').next().unwrap_or_default() {
                b"MemTotal" => &mut self.total,
                b"MemFree" => &mut n.free,
                b"MemAvailable" => available.insert(0),
                b"Cached" => &mut n.cached,
                b"SwapTotal" => &mut n.swap_total,
                b"SwapFree" => {
                    n.swap_free = Nums(line).next().unwrap_or(0) << 10;
                    break; // the last one wanted
                }
                _ => continue,
            };
            *to = Nums(line).next().unwrap_or(0) << 10;
        }
        self.total = self.total.max(1);
        // ZFS's ARC is cache that gives itself back down to c_min (btop's zfs_arc_cached).
        let (arc, arc_min) = self.arcstats.as_mut().and_then(|k| k.text(buf)).map(arc).unwrap_or((0, 0));
        n.available = available.unwrap_or(n.free + n.cached + arc) + arc.saturating_sub(arc_min);
        n.cached = (n.cached + arc).min(self.total);
        self.now = n;
    }

    fn used(&self) -> u64 {
        let n = &self.now;
        self.total - if n.available <= self.total { n.available } else { n.free.min(self.total) }
    }

    /// The counters, and the row of a whole beat.
    pub fn read(&mut self, r: &Roots, now_ms: u64, buf: &mut Vec<u8>, row: Option<&mut History>) {
        self.read_info(buf);
        let mut at = 0;
        for (name, line) in self.diskstats.text(buf).map(lines).into_iter().flatten().filter_map(device) {
            let Some(io) = self.io.get_mut(at).filter(|io| io.name.as_bytes() == name) else {
                at = usize::MAX;
                break;
            };
            io.count(line, now_ms);
            at += 1;
        }
        let Some(h) = row else {
            for io in &mut self.io {
                io.whole.get_or_insert(io.was);
            }
            return;
        };
        let slots = *self.slots.get_or_insert_with(|| {
            ["used", "available", "cached", "free", "swap"].map(|k| h.slot(&format!("mem.{k}")))
        });
        let share = |v: u64, of: u64| v as f32 * 100.0 / of as f32;
        let n = &self.now;
        for (slot, v) in slots.iter().zip([self.used(), n.available, n.cached, n.free]) {
            h.set(*slot, share(v, self.total));
        }
        if n.swap_total > 0 {
            h.set(slots[4], share(n.swap_total.saturating_sub(n.swap_free), n.swap_total));
        }
        if self.table_changed() || at != self.io.len() {
            self.lay_out(r, now_ms, h, buf);
        }
        let ms = now_ms - self.whole_ms.min(now_ms);
        for io in &mut self.io {
            // the row is the whole beat's: with sub-beats in it, counted from the whole beat before
            let rate = io.whole.take().map_or(io.rate, |from| rates(&io.now, &from, ms));
            for [rd, wr] in &io.feeds {
                h.set(*rd, rate[0]);
                h.set(*wr, rate[1]);
            }
        }
        self.whole_ms = now_ms;
    }

    /// Whether something was mounted or unmounted since the last ask.
    fn table_changed(&self) -> bool {
        let Some(t) = &self.table else { return false };
        let mut p = libc::pollfd { fd: t.as_raw_fd(), events: libc::POLLPRI, revents: 0 };
        unsafe { libc::poll(&mut p, 1, 0) > 0 && p.revents & (libc::POLLPRI | libc::POLLERR) != 0 }
    }

    /// Which devices there are and what is mounted from them: at the start, when diskstats has other lines than before and when the mount
    /// table changed. One that stays goes on counting.
    fn lay_out(&mut self, r: &Roots, now_ms: u64, h: &mut History, buf: &mut Vec<u8>) {
        self.arcstats = Kept::there(r.proc_path(ARCSTATS));
        for slot in self.io.iter().flat_map(|io| &io.feeds).flatten() {
            h.release(*slot);
        }
        let mut old = std::mem::take(&mut self.io);
        for (name, line) in self.diskstats.text(buf).map(lines).into_iter().flatten().filter_map(device) {
            let counted = old.iter().position(|o| o.name.as_bytes() == name && !o.feeds.is_empty());
            let mut io = counted.map_or_else(|| Io::new(name, line, now_ms), |i| old.swap_remove(i));
            io.count(line, now_ms);
            io.feeds.clear();
            self.io.push(io);
        }
        let mut feed = |io: &mut Io, series: &str| {
            io.feeds.push([h.slot(&format!("{series}.read")), h.slot(&format!("{series}.write"))])
        };
        self.mounts.clear();
        let mut sources: Vec<String> = Vec::new();
        for (path, src, fstype) in physical_mounts(r) {
            if sources.contains(&src) || self.mounts.iter().any(|m| m.path == path) {
                continue;
            }
            let io = dev_name(r, &src).and_then(|d| self.io.iter().position(|io| io.name == d));
            if let Some(i) = io {
                feed(&mut self.io[i], &format!("disk.{path}"));
            }
            sources.push(src);
            self.mounts.push(Mount { path, fstype, io });
        }
        // Whole physical disks: a block device with a device/ link (partitions, loop, ram, zram and dm-* have none).
        self.disks.clear();
        for name in list_dir(&r.sys_path("block")) {
            let dir = r.sys_path(&format!("block/{name}"));
            let Some(i) = self.io.iter().position(|io| io.name == name).filter(|_| dir.join("device").exists()) else {
                continue;
            };
            feed(&mut self.io[i], &format!("dev.{name}"));
            self.disks.push(Disk {
                io: i,
                size: read_u64(&dir.join("size")).map(|s| s * 512),
                model: read_trim(&dir.join("device/model")).map(|s| s.trim().to_string()),
            });
        }
    }

    pub fn json(&self, r: &Roots) -> Value {
        let mounts = self.mounts.iter().map(|m| {
            let (total, free) = space(r, &m.path).unwrap_or((0, 0));
            let io = m.io.map(|i| &self.io[i]);
            let [rd, wr, busy] = io.map_or([f32::NAN; 3], |io| io.rate).map(whole);
            json!({
                "mount": m.path, "name": if m.path == "/" { "root" } else { m.path.rsplit('/').next().unwrap_or("") },
                "fstype": m.fstype, "dev": io.map(|io| &io.name), "total": total, "used": total.saturating_sub(free), "free": free,
                "read": rd, "write": wr, "busy": busy,
            })
        });
        let disks = self.disks.iter().map(|d| {
            let io = &self.io[d.io];
            let [rd, wr, busy] = io.rate.map(whole);
            json!({ "dev": io.name, "model": d.model, "size": d.size, "read": rd, "write": wr, "busy": busy })
        });
        let n = &self.now;
        json!({
            "total": self.total, "used": self.used(), "available": n.available, "cached": n.cached, "free": n.free,
            "swapTotal": n.swap_total, "swapUsed": n.swap_total.saturating_sub(n.swap_free), "swapFree": n.swap_free,
            "disks": mounts.collect::<Vec<_>>(), "devices": disks.collect::<Vec<_>>(),
        })
    }
}

/// The ARC's (size, c_min).
fn arc(text: &[u8]) -> (u64, u64) {
    let mut v = (0, 0);
    for mut line in lines(text) {
        match word(&mut line) {
            // name type data
            Some(b"size") => v.0 = Nums(line).nth(1).unwrap_or(0),
            Some(b"c_min") => v.1 = Nums(line).nth(1).unwrap_or(0),
            _ => {}
        }
    }
    v
}

#[cfg(test)]
mod tests {
    #[test]
    fn unescape_octal() {
        assert_eq!(super::unescape("/mnt/my\\040disk"), "/mnt/my disk");
        assert_eq!(super::unescape("/plain"), "/plain");
    }
}
