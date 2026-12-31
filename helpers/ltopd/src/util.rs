// Small readers. Every collector reads through these so a missing or unreadable file is an answer
// (None / the fallback), never a panic: a sysfs node can vanish between the listing and the read.
//
//   Kept          a kernel file read beat after beat: it owns its descriptor
//   read_trim ... a file read now and then: opened, read, closed
use std::fs;
use std::io::Read;
use std::os::unix::fs::FileExt;
use std::path::{Path, PathBuf};

/// A KERNEL FILE KEPT OPEN: the kernel writes a sysfs attribute or a /proc table afresh for every read at offset 0, so one
/// pread is the whole of it (0.5 us; open + read + close is 3 to 7). A read that fails opens the path again once: a device that
/// went away and came back answers ENODEV on the old descriptor. Opening an attribute wakes no device; what the GPU guard
/// governs is the read.
#[derive(Debug)]
pub struct Kept {
    path: PathBuf,
    file: Option<fs::File>,
}

/// A table's kernel buffer is one page: a read that leaves more than this of it empty was the last one (no record of the tables
/// read here is longer), so the end needs no read of its own.
const LAST_RECORD: usize = 512;

impl Kept {
    /// The file is opened by the first read.
    pub fn new(path: PathBuf) -> Self {
        Kept { path, file: None }
    }

    /// Only where there is such a file now.
    pub fn there(path: PathBuf) -> Option<Self> {
        path.exists().then(|| Kept::new(path))
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    fn with(&mut self, read: &mut dyn FnMut(&fs::File) -> std::io::Result<usize>) -> Option<usize> {
        if let Some(n) = self.file.as_ref().and_then(|f| read(f).ok()) {
            return Some(n);
        }
        self.file = fs::File::open(&self.path).ok();
        read(self.file.as_ref()?).ok()
    }

    /// The whole of it into `buf` (which keeps its room from beat to beat).
    pub fn text<'b>(&mut self, buf: &'b mut Vec<u8>) -> Option<&'b [u8]> {
        if buf.len() < 16384 {
            buf.resize(16384, 0);
        }
        let n = self.with(&mut |f| {
            let mut at = 0;
            loop {
                if buf.len() - at < 8192 {
                    buf.resize(buf.len() * 2, 0);
                }
                let n = f.read_at(&mut buf[at..], at as u64)?;
                at += n;
                if n < 4096 - LAST_RECORD {
                    return Ok(at);
                }
            }
        })?;
        Some(&buf[..n])
    }

    /// An attribute of one word or number, without its newline.
    pub fn word<'b>(&mut self, buf: &'b mut [u8; 64]) -> Option<&'b str> {
        let n = self.with(&mut |f| f.read_at(&mut buf[..], 0))?;
        std::str::from_utf8(&buf[..n]).ok().map(str::trim)
    }

    pub fn num(&mut self) -> Option<i64> {
        self.word(&mut [0; 64])?.parse().ok()
    }

    pub fn u64(&mut self) -> Option<u64> {
        self.word(&mut [0; 64])?.parse().ok()
    }
}

/// The numbers of a line of a table, one after another ("  123 45 6"): what is not a digit between them is passed over, and the end
/// of the line ends them.
pub struct Nums<'a>(pub &'a [u8]);

impl Iterator for Nums<'_> {
    type Item = u64;
    fn next(&mut self) -> Option<u64> {
        let from = self.0.iter().position(|b| b.is_ascii_digit())?;
        let mut v = 0u64;
        let mut i = from;
        while let Some(d) = self.0.get(i).filter(|b| b.is_ascii_digit()) {
            v = v.wrapping_mul(10).wrapping_add((d - b'0') as u64);
            i += 1;
        }
        self.0 = &self.0[i..];
        Some(v)
    }
}

/// The next word of a line, taken off it.
pub fn word<'a>(line: &mut &'a [u8]) -> Option<&'a [u8]> {
    let from = line.iter().position(|b| *b != b' ')?;
    let rest = &line[from..];
    let (word, rest) = rest.split_at(rest.iter().position(|b| *b == b' ').unwrap_or(rest.len()));
    *line = rest;
    Some(word)
}

/// A table's lines, without their newline.
pub fn lines(b: &[u8]) -> impl Iterator<Item = &[u8]> {
    b.split(|c| *c == b'\n').filter(|l| !l.is_empty())
}

/// The file's text, trimmed of the trailing newline; None when it cannot be read.
pub fn read_trim(p: &Path) -> Option<String> {
    let mut s = String::from_utf8(fs::read(p).ok()?).ok()?;
    while s.ends_with('\n') || s.ends_with(' ') || s.ends_with('\0') {
        s.pop();
    }
    Some(s)
}

/// Raw bytes (cmdline holds NULs and may not be UTF-8).
pub fn read_bytes(p: &Path, cap: usize) -> Option<Vec<u8>> {
    let f = fs::File::open(p).ok()?;
    let mut v = Vec::new();
    f.take(cap as u64).read_to_end(&mut v).ok()?;
    Some(v)
}

pub fn read_u64(p: &Path) -> Option<u64> {
    read_trim(p)?.trim().parse().ok()
}

pub fn read_i64(p: &Path) -> Option<i64> {
    read_trim(p)?.trim().parse().ok()
}

/// "0x10de" -> 0x10de
pub fn read_hex(p: &Path) -> Option<u32> {
    let s = read_trim(p)?;
    u32::from_str_radix(s.trim().trim_start_matches("0x"), 16).ok()
}

pub fn link_name(p: &Path) -> Option<String> {
    let t = fs::read_link(p).ok()?;
    t.file_name().map(|n| n.to_string_lossy().into_owned())
}

/// The entries of a directory, sorted, as names (an unreadable dir is empty).
pub fn list_dir(p: &Path) -> Vec<String> {
    let mut v: Vec<String> = match fs::read_dir(p) {
        Ok(rd) => rd.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().into_owned()).collect(),
        Err(_) => Vec::new(),
    };
    v.sort();
    v
}

/// Monotonic milliseconds.
pub fn mono_ms() -> u64 {
    let mut ts = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { libc::clock_gettime(libc::CLOCK_MONOTONIC, &mut ts) };
    ts.tv_sec as u64 * 1000 + ts.tv_nsec as u64 / 1_000_000
}

/// Wall clock, ms since the epoch.
pub fn wall_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

/// Round to one decimal (what is sent: the wire carries no noise digits).
pub fn r1(x: f64) -> f64 {
    (x * 10.0).round() / 10.0
}

/// A figure of the tick without decimals, null for none (NaN).
pub fn whole(v: f32) -> serde_json::Value {
    if v.is_finite() {
        serde_json::Value::from(v.round() as i64)
    } else {
        serde_json::Value::Null
    }
}

/// A whole number, as text.
pub fn push_int(out: &mut Vec<u8>, v: i64) {
    let mut b = [0u8; 20];
    let mut i = b.len();
    let mut u = v.unsigned_abs();
    loop {
        i -= 1;
        b[i] = b'0' + (u % 10) as u8;
        u /= 10;
        if u == 0 {
            break;
        }
    }
    if v < 0 {
        out.push(b'-');
    }
    out.extend_from_slice(&b[i..]);
}

/// A figure with at most `decimals` places, as JSON: no noise digits, null for no figure.
pub fn push_num(out: &mut Vec<u8>, v: f64, decimals: u32) {
    if !v.is_finite() {
        out.extend_from_slice(b"null");
        return;
    }
    let scale = 10i64.pow(decimals);
    let n = (v * scale as f64).round() as i64;
    if n < 0 && n > -scale {
        out.push(b'-');
    }
    push_int(out, n / scale);
    let mut frac = (n % scale).unsigned_abs();
    if frac == 0 {
        return;
    }
    out.push(b'.');
    let mut unit = scale as u64 / 10;
    while frac > 0 {
        out.push(b'0' + (frac / unit) as u8);
        frac %= unit;
        unit /= 10;
    }
}

/// A word as JSON.
pub fn push_str(out: &mut Vec<u8>, s: &str) {
    let _ = serde_json::to_writer(out, s);
}

/// Two readings of a counter closer together than this say nothing of its pace: the figure before stands.
pub const APART_MS: u64 = 200;

/// What a counter gained, a second, over `ms`; one that went back (a reset, a wrap) starts afresh.
pub fn rate(now: u64, was: u64, ms: u64) -> f32 {
    if ms == 0 {
        return 0.0;
    }
    (now.saturating_sub(was) as f64 * 1000.0 / ms as f64) as f32
}

#[cfg(test)]
mod tests {
    use super::*;

    fn num(v: f64, d: u32) -> String {
        let mut o = Vec::new();
        push_num(&mut o, v, d);
        String::from_utf8(o).unwrap()
    }

    #[test]
    fn figures_as_json() {
        for (v, d, want) in [
            (0.0, 1, "0"),
            (12.34, 1, "12.3"),
            (12.96, 1, "13"),
            (-0.4, 1, "-0.4"),
            (-12.5, 1, "-12.5"),
            (0.045, 3, "0.045"),
            (100.0, 3, "100"),
            (7.1e9, 1, "7100000000"),
            (1.05, 3, "1.05"),
            (f64::NAN, 1, "null"),
            (-0.01, 1, "0"),
        ] {
            assert_eq!(num(v, d), want, "{v} to {d} places");
        }
    }

    #[test]
    fn numbers_of_a_line() {
        assert_eq!(Nums(b"  12 0 7:89").collect::<Vec<_>>(), [12, 0, 7, 89]);
        assert_eq!(Nums(b"none").count(), 0);
        let mut line = &b" 259  0 nvme0n1p2 10"[..];
        assert_eq!(
            (word(&mut line), word(&mut line), word(&mut line)),
            (Some(&b"259"[..]), Some(&b"0"[..]), Some(&b"nvme0n1p2"[..]))
        );
        assert_eq!(Nums(line).next(), Some(10));
    }

    #[test]
    fn a_kept_file_is_read_afresh_and_opened_again() {
        let p = std::env::temp_dir().join(format!("ltopd-kept-{}", std::process::id()));
        fs::write(&p, "41\n").unwrap();
        let mut k = Kept::new(p.clone());
        assert_eq!(k.num(), Some(41));
        fs::write(&p, "-7\n").unwrap();
        assert_eq!(k.num(), Some(-7));
        // longer than the kernel's page, and than the first buffer
        let long = "0123456789abcdef\n".repeat(3000);
        fs::write(&p, &long).unwrap();
        assert_eq!(k.text(&mut Vec::new()).unwrap(), long.as_bytes());
        fs::remove_file(&p).unwrap();
        assert_eq!(Kept::new(p).num(), None);
    }
}
