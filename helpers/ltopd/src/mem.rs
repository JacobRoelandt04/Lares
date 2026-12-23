// Memory, swap, mounted disks (space + I/O) and every physical block device's I/O.
// Ported from btop 1.4.8 src/linux/btop_collect.cpp (Mem::collect, convert_ascii_escapes, the ZFS ARC read).
// Apache-2.0, see NOTICE. Filtering (btop's disks_filter / use_fstab) is the client's: the daemon sends every
// physical mount and lets ltop.jsonc decide what shows.
use crate::roots::Roots;
use crate::util::{list_dir, rate, read_trim, read_u64};
use serde_json::{json, Value};
use std::collections::HashMap;

#[derive(Default)]
pub struct Mem {
    old_io: HashMap<String, (u64, u64, u64)>, // device -> (read bytes, written bytes, io ticks ms)
    old_ms: u64,
    pub total: u64,
    /// The physical mounts (mount, source, fstype), re-read every 5th beat attended, 30th otherwise; and each
    /// mount's statvfs (total, available) on the same rule, every beat attended (33 mounts: 0.35 ms, measured).
    mounts: Vec<(String, String, String)>,
    mounts_at: Option<u64>,
    space: HashMap<String, (u64, u64)>,
    space_at: Option<u64>,
    /// The whole disks (device/ present), with their model, size and kind: re-listed with the mounts.
    blocks: Vec<(String, Option<u64>, Option<String>, bool)>,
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

/// Whole physical disks: a block device with a device/ link (partitions, loop, ram, zram and dm-* have none).
fn whole_disks(r: &Roots) -> Vec<(String, Option<u64>, Option<String>, bool)> {
    let mut out = Vec::new();
    for name in list_dir(&r.sys_path("block")) {
        if !r.sys_path(&format!("block/{name}/device")).exists() {
            continue;
        }
        let size = read_u64(&r.sys_path(&format!("block/{name}/size"))).map(|s| s * 512);
        let model = read_trim(&r.sys_path(&format!("block/{name}/device/model"))).map(|s| s.trim().to_string());
        let rot = read_trim(&r.sys_path(&format!("block/{name}/queue/rotational"))).as_deref() == Some("1");
        out.push((name, size, model, rot));
    }
    out
}

fn meminfo(r: &Roots) -> HashMap<String, u64> {
    let mut m = HashMap::new();
    for line in read_trim(&r.proc_path("meminfo")).unwrap_or_default().lines() {
        if let Some((k, v)) = line.split_once(':') {
            if let Some(n) = v.split_ascii_whitespace().next().and_then(|x| x.parse::<u64>().ok()) {
                m.insert(k.to_string(), n << 10);
            }
        }
    }
    m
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

/// statvfs of a mount point (live), or the fixture's fake/statvfs line "<mount>\t<total>\t<avail>\t<free>".
fn space(r: &Roots, mount: &str) -> Option<(u64, u64, u64)> {
    if let Some(p) = r.fake_file("statvfs") {
        for l in read_trim(&p)?.lines() {
            let f: Vec<&str> = l.split('\t').collect();
            if f.len() == 4 && f[0] == mount {
                return Some((f[1].parse().ok()?, f[2].parse().ok()?, f[3].parse().ok()?));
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
    Some((s.f_blocks as u64 * fr, s.f_bavail as u64 * fr, s.f_bfree as u64 * fr))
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

impl Mem {
    pub fn new(r: &Roots) -> Self {
        let m = meminfo(r);
        Mem { total: m.get("MemTotal").copied().unwrap_or(0), ..Default::default() }
    }

    pub fn collect(&mut self, r: &Roots, now_ms: u64, tick: u64, attended: bool) -> Value {
        let m = meminfo(r);
        let g = |k: &str| m.get(k).copied().unwrap_or(0);
        let total = g("MemTotal").max(1);
        self.total = total;
        let free = g("MemFree");
        // ZFS's ARC is cache that gives itself back down to c_min (btop's zfs_arc_cached).
        let (arc, arc_min) = zfs_arc(r);
        let mut cached = g("Cached") + arc;
        let mut available = if m.contains_key("MemAvailable") { g("MemAvailable") } else { free + cached };
        if arc > arc_min {
            available += arc - arc_min;
        }
        if cached > total {
            cached = total;
        }
        let used = total - if available <= total { available } else { free };
        let swap_total = g("SwapTotal");
        let swap_free = g("SwapFree");
        let dt = now_ms.saturating_sub(self.old_ms);

        // Every block device's counters, once (mounts and the devices box share them).
        let mut io: HashMap<String, (u64, u64, u64)> = HashMap::new();
        for line in read_trim(&r.proc_path("diskstats")).unwrap_or_default().lines() {
            let f: Vec<&str> = line.split_ascii_whitespace().collect();
            if f.len() < 13 {
                continue;
            }
            let n = |i: usize| f[i].parse::<u64>().unwrap_or(0);
            // sectors are always 512 bytes in diskstats, whatever the device's block size.
            io.insert(f[2].to_string(), (n(5) * 512, n(9) * 512, n(12)));
        }
        let rates = |name: &str| -> (Value, Value, Value) {
            match (io.get(name), self.old_io.get(name)) {
                (Some(a), Some(b)) if dt > 0 => (
                    json!(rate(a.0, b.0, dt)),
                    json!(rate(a.1, b.1, dt)),
                    json!(((a.2.saturating_sub(b.2)) as f64 * 100.0 / dt as f64).clamp(0.0, 100.0).round()),
                ),
                _ => (Value::Null, Value::Null, Value::Null),
            }
        };

        if self.mounts_at.map_or(true, |t| tick >= t + if attended { 5 } else { 30 }) {
            self.mounts_at = Some(tick);
            self.mounts = physical_mounts(r);
            self.blocks = whole_disks(r);
        }
        let space_due = attended || self.space_at.map_or(true, |t| tick >= t + 30);
        if space_due {
            self.space_at = Some(tick);
        }
        let mut disks = Vec::new();
        let mut seen: Vec<String> = Vec::new();
        let mut seen_src: Vec<String> = Vec::new();
        for (mount, src, fstype) in &self.mounts {
            if seen.contains(mount) {
                continue;
            }
            seen.push(mount.clone());
            let f = [src.as_str(), mount.as_str(), fstype.as_str()];
            // One btrfs device mounted as several subvolumes is one disk: the first mount (shortest path) speaks.
            let first_of_src = !seen_src.iter().any(|s| s == f[0]);
            seen_src.push(f[0].to_string());
            let dev = dev_name(r, f[0]);
            let (rd, wr, act) = dev.as_deref().map(rates).unwrap_or((Value::Null, Value::Null, Value::Null));
            if space_due || !self.space.contains_key(mount) {
                let (tot, avail, _free) = space(r, mount).unwrap_or((0, 0, 0));
                self.space.insert(mount.clone(), (tot, avail));
            }
            let (tot, avail) = self.space[mount];
            let used = tot.saturating_sub(avail);
            disks.push(json!({
                "mount": mount,
                "name": if mount == "/" { "root".to_string() } else { mount.rsplit('/').next().unwrap_or("").to_string() },
                "fstype": f[2], "dev": dev, "total": tot, "used": used, "free": avail,
                "read": rd, "write": wr, "busy": act, "same": !first_of_src,
            }));
        }
        // The devices box: whole physical disks only (they have a device/ link; partitions, loop, ram,
        // zram and dm-* do not).
        let mut devices = Vec::new();
        for (name, size, model, rot) in &self.blocks {
            let (rd, wr, act) = rates(name);
            devices.push(json!({ "dev": name, "model": model, "size": size, "rotational": rot,
                                 "read": rd, "write": wr, "busy": act }));
        }
        self.space.retain(|m, _| seen.contains(m));
        self.old_io = io;
        self.old_ms = now_ms;
        json!({
            "total": total, "used": used, "available": available, "cached": cached, "free": free,
            "swapTotal": swap_total, "swapUsed": swap_total.saturating_sub(swap_free), "swapFree": swap_free,
            "disks": disks, "devices": devices,
        })
    }
}

fn zfs_arc(r: &Roots) -> (u64, u64) {
    let Some(t) = read_trim(&r.proc_path("spl/kstat/zfs/arcstats")) else { return (0, 0) };
    let mut size = 0;
    let mut min = 0;
    for l in t.lines() {
        let f: Vec<&str> = l.split_ascii_whitespace().collect();
        if f.len() == 3 {
            match f[0] {
                "size" => size = f[2].parse().unwrap_or(0),
                "c_min" => min = f[2].parse().unwrap_or(0),
                _ => {}
            }
        }
    }
    (size, min)
}

#[cfg(test)]
mod tests {
    #[test]
    fn unescape_octal() {
        assert_eq!(super::unescape("/mnt/my\\040disk"), "/mnt/my disk");
        assert_eq!(super::unescape("/plain"), "/plain");
    }
}
