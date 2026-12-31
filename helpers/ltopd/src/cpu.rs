// CPU: usage (total, per field, per core), name, frequency, load, uptime, package power.
// Ported from btop 1.4.8 src/linux/btop_collect.cpp (Cpu::collect, get_cpuName, get_cpuHz,
// get_cpuConsumptionWatts) and src/btop_shared.cpp (trim_name). Apache-2.0, see NOTICE.
use crate::history::{Drawn, History};
use crate::power::Energy;
use crate::roots::Roots;
use crate::util::{lines, list_dir, r1, read_trim, Kept, Nums};
use serde_json::{json, Value};

/// /proc/stat's field names, in order (kernel 2.6.33+).
pub const FIELDS: [&str; 10] =
    ["user", "nice", "system", "idle", "iowait", "irq", "softirq", "steal", "guest", "guest_nice"];
type Times = [u64; FIELDS.len()];

/// What a CPU did from `a` to `b`: (busy %, its total). guest and guest_nice stay out of the total (they are already inside user
/// and nice) and iowait is idle, as btop has it.
fn busy(a: &Times, b: &Times) -> (f32, u64) {
    let sum = |t: &Times| t[..8].iter().sum::<u64>();
    let total = sum(b).saturating_sub(sum(a));
    if total == 0 {
        return (0.0, 1);
    }
    let idle = (b[3] + b[4]).saturating_sub(a[3] + a[4]).min(total);
    ((total - idle) as f32 * 100.0 / total as f32, total)
}

/// Shares of the time from one reading to another: the machine's, its fields', every core's.
#[derive(Default, Clone)]
struct Shares {
    total: f32,
    fields: [f32; FIELDS.len()],
    cores: Vec<f32>,
}

impl Shares {
    /// `from` and `to`: the machine's line, then a line a core. A line that was not there before is all zeros: nothing to compare.
    fn between(&mut self, from: &[Times], to: &[Times]) {
        let mut pairs = to.iter().enumerate().map(|(i, b)| (from.get(i).unwrap_or(b), b));
        let Some((a, b)) = pairs.next() else { return };
        let (total, all) = busy(a, b);
        self.total = total;
        for (i, f) in self.fields.iter_mut().enumerate() {
            *f = (b[i].saturating_sub(a[i]) as f32 * 100.0 / all as f32).min(100.0);
        }
        self.cores.clear();
        self.cores.extend(pairs.map(|(a, b)| busy(a, b).0));
    }
}

pub struct Cpu {
    stat: Kept,
    /// The last reading: the machine's line, then a line a core (one that is off has none: zeros, as btop fills it). And the one before.
    times: Vec<Times>,
    was: Vec<Times>,
    /// The reading at the last whole beat, while sub-beats run between them.
    whole: Option<Vec<Times>>,
    live: Shares,
    slots: Vec<usize>,
    /// (field of FIELDS, slot)
    fields: Vec<(usize, usize)>,
    freq: Vec<Kept>,
    freq_mhz: Option<u64>,
    freq_slot: Option<usize>,
    pub package: Energy,
    watts_slot: Option<usize>,
    pub name: String,
    pub cores: usize,
}

impl Cpu {
    pub fn new(r: &Roots) -> Self {
        let cores = count_cores(r);
        Cpu {
            stat: Kept::new(r.proc_path("stat")),
            times: Vec::new(),
            was: Vec::new(),
            whole: None,
            live: Shares::default(),
            slots: Vec::new(),
            fields: Vec::new(),
            freq: (0..cores)
                .map(|i| Kept::new(r.sys_path(&format!("devices/system/cpu/cpu{i}/cpufreq/scaling_cur_freq"))))
                .collect(),
            freq_mhz: None,
            freq_slot: None,
            package: Energy::new(r.sys_path("class/powercap/intel-rapl:0")),
            watts_slot: None,
            name: cpu_name(r),
            cores,
        }
    }

    /// The series the graphs draw besides the usual ones.
    pub fn draw(&mut self, h: &mut History, drawn: &Drawn) {
        for slot in self.fields.iter().map(|(_, s)| *s).chain(self.freq_slot).chain(self.watts_slot) {
            h.release(slot);
        }
        let mut want = |name: &str| Some(format!("cpu.{name}")).filter(|n| drawn.has(n)).map(|n| h.slot(&n));
        self.freq_slot = want("freq");
        self.watts_slot = want("watts");
        self.fields = FIELDS.iter().enumerate().filter_map(|(i, f)| Some((i, want(f)?))).collect();
    }

    /// The counters, and the row of a whole beat.
    pub fn read(&mut self, buf: &mut Vec<u8>, row: Option<&mut History>) {
        std::mem::swap(&mut self.was, &mut self.times);
        self.times.clear();
        for line in self.stat.text(buf).map(lines).into_iter().flatten() {
            let Some(rest) = line.strip_prefix(b"cpu") else { break };
            let mut nums = Nums(rest);
            let i = if rest.starts_with(b" ") { 0 } else { nums.next().map_or(0, |n| n as usize + 1) };
            if self.times.len() <= i {
                self.times.resize(i + 1, Times::default());
            }
            for (t, n) in self.times[i].iter_mut().zip(nums) {
                *t = n;
            }
        }
        self.cores = self.cores.max(self.times.len().saturating_sub(1));
        self.live.between(&self.was, &self.times);
        let Some(h) = row else {
            // the first sub-beat: what stood until now is the last whole beat's reading
            if self.whole.is_none() {
                self.whole = Some(self.was.clone());
            }
            return;
        };
        // The row is the whole beat's: with sub-beats in it, counted from the whole beat before.
        let beat = self.whole.take().map(|from| {
            let mut s = Shares::default();
            s.between(&from, &self.times);
            s
        });
        let s = beat.as_ref().unwrap_or(&self.live);
        if self.slots.len() != s.cores.len() + 1 {
            self.slots = (0..=s.cores.len())
                .map(|i| if i == 0 { h.slot("cpu.total") } else { h.slot(&format!("cpu.core.{}", i - 1)) })
                .collect();
        }
        if self.was.is_empty() {
            return;
        }
        h.set(self.slots[0], s.total);
        for (slot, v) in self.slots[1..].iter().zip(&s.cores) {
            h.set(*slot, *v);
        }
        for (i, slot) in &self.fields {
            h.set(*slot, s.fields[*i]);
        }
    }

    /// The two figures a graph seldom draws and that cost a read of every core, or an interrupt: read when a graph draws them, and
    /// when somebody `looks`.
    pub fn read_more(&mut self, r: &Roots, now_ms: u64, looks: bool, row: Option<&mut History>) {
        if looks || self.freq_slot.is_some() {
            self.freq_mhz =
                self.freq.iter_mut().filter_map(Kept::u64).max().map(|khz| khz / 1000).or_else(|| cpuinfo_mhz(r));
        }
        if looks || self.watts_slot.is_some() {
            self.package.read(now_ms);
        }
        let Some(h) = row else { return };
        if let (Some(slot), Some(v)) = (self.freq_slot, self.freq_mhz) {
            h.set(slot, v as f32);
        }
        if let (Some(slot), Some(v)) = (self.watts_slot, self.package.watts()) {
            h.set(slot, v as f32);
        }
    }

    pub fn json(&self, r: &Roots) -> Value {
        json!({
            "total": r1(self.live.total as f64),
            "cores": self.live.cores.iter().map(|x| r1(*x as f64)).collect::<Vec<_>>(),
            "freqMHz": self.freq_mhz, "load": loadavg(r), "uptime": uptime(r), "watts": self.package.watts(),
        })
    }
}

/// Online cores as the kernel counts them (/sys/devices/system/cpu/present "0-21"), else the cpuN lines.
pub fn count_cores(r: &Roots) -> usize {
    if let Some(s) = read_trim(&r.sys_path("devices/system/cpu/present")) {
        let mut n = 0;
        for part in s.split(',') {
            match part.split_once('-') {
                Some((a, b)) => {
                    if let (Ok(a), Ok(b)) = (a.parse::<usize>(), b.parse::<usize>()) {
                        n += b.saturating_sub(a) + 1;
                    }
                }
                None => {
                    if part.parse::<usize>().is_ok() {
                        n += 1;
                    }
                }
            }
        }
        if n > 0 {
            return n;
        }
    }
    read_trim(&r.proc_path("stat"))
        .map(|t| {
            t.lines()
                .filter(|l| l.starts_with("cpu") && l.as_bytes().get(3).is_some_and(|c| c.is_ascii_digit()))
                .count()
        })
        .unwrap_or(1)
        .max(1)
}

/// btop's fallback where cpufreq has nothing: /proc/cpuinfo's "cpu MHz", the highest.
fn cpuinfo_mhz(r: &Roots) -> Option<u64> {
    let t = read_trim(&r.proc_path("cpuinfo"))?;
    let mhz = t
        .lines()
        .filter(|l| l.to_ascii_lowercase().starts_with("cpu mhz"))
        .filter_map(|l| l.split(':').nth(1)?.trim().parse::<f64>().ok());
    mhz.reduce(f64::max).map(|v| v.round() as u64)
}

fn loadavg(r: &Roots) -> Value {
    let t = read_trim(&r.proc_path("loadavg")).unwrap_or_default();
    let v: Vec<f64> = t.split_ascii_whitespace().take(3).filter_map(|x| x.parse().ok()).collect();
    json!(v)
}

pub fn uptime(r: &Roots) -> f64 {
    read_trim(&r.proc_path("uptime")).and_then(|t| t.split_ascii_whitespace().next()?.parse().ok()).unwrap_or(0.0)
}

/// The CPU's name from /proc/cpuinfo, cleaned as btop's trim_name; ARM boards without "model name" read the
/// /sys/devices/arm* name.
pub fn cpu_name(r: &Roots) -> String {
    let t = read_trim(&r.proc_path("cpuinfo")).unwrap_or_default();
    if let Some(line) = t.lines().find(|l| l.starts_with("model name")) {
        if let Some(n) = line.split_once(':').map(|x| x.1.trim()) {
            return trim_name(n);
        }
    }
    for d in list_dir(&r.sys_path("devices")) {
        if d.starts_with("arm") {
            let parts: Vec<&str> = d.split('_').collect();
            let cap = |s: &str| {
                let mut c = s.chars();
                c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default()
            };
            return match parts.len() {
                0 | 1 => cap(&d),
                2 => cap(parts[1]),
                _ => format!("{} {}", cap(parts[1]), cap(parts[2])),
            };
        }
    }
    String::new()
}

/// btop_shared.cpp trim_name: "Intel(R) Core(TM) i7-8565U CPU @ 1.80GHz" -> "i7-8565U",
/// "AMD Ryzen 7 7840U w/ Radeon 780M Graphics" -> "Ryzen 7 7840U".
pub fn trim_name(name: &str) -> String {
    let v: Vec<&str> = name.split_ascii_whitespace().collect();
    let idx = |w: &str| v.iter().position(|x| *x == w);
    let mut out = String::new();
    if (name.contains("Xeon") || v.contains(&"Duo")) && v.contains(&"CPU") {
        let p = idx("CPU").unwrap();
        if p + 1 < v.len() && !v[p + 1].ends_with(')') {
            out = v[p + 1].to_string();
        }
    } else if let Some(p) = idx("Ryzen") {
        out = "Ryzen".into();
        let mut tokens = 0;
        let mut i = p + 1;
        while i < v.len() && tokens < 2 {
            if !matches!(v[i], "AI" | "PRO" | "H" | "HX") {
                tokens += 1;
            }
            out.push(' ');
            out.push_str(v[i]);
            i += 1;
        }
    } else if name.contains("Intel") && v.contains(&"CPU") {
        let p = idx("CPU").unwrap();
        if p + 1 < v.len() && !v[p + 1].ends_with(')') && v[p + 1] != "@" {
            out = v[p + 1].to_string();
        }
    }
    if out.is_empty() && !v.is_empty() {
        let mut s = String::new();
        for w in &v {
            if *w == "@" {
                break;
            }
            s.push_str(w);
            s.push(' ');
        }
        for rep in ["Processor", "CPU", "(R)", "(TM)", "Intel", "AMD", "Apple", "Core"] {
            s = s.replace(rep, "");
            while s.contains("  ") {
                s = s.replace("  ", " ");
            }
        }
        out = s.trim().to_string();
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names() {
        assert_eq!(trim_name("Intel(R) Core(TM) i7-8565U CPU @ 1.80GHz"), "i7-8565U");
        assert_eq!(trim_name("AMD Ryzen 7 7840U w/ Radeon 780M Graphics"), "Ryzen 7 7840U");
        assert_eq!(trim_name("AMD Ryzen AI 9 HX 370 w/ Radeon 890M"), "Ryzen AI 9 HX 370");
        assert_eq!(trim_name("Intel(R) Core(TM) Ultra 7 155H"), "Ultra 7 155H");
        assert_eq!(trim_name("Intel(R) Xeon(R) CPU E5-2680 v4 @ 2.40GHz"), "E5-2680");
        assert_eq!(trim_name("Intel(R) Core(TM)2 Duo CPU     E8400  @ 3.00GHz"), "E8400");
    }

    #[test]
    fn times_leave_guest_out_and_take_iowait_in() {
        // user nice system idle iowait irq softirq steal guest guest_nice
        assert_eq!(busy(&[0; 10], &[10, 0, 5, 80, 5, 0, 0, 0, 3, 0]), (15.0, 100));
        // a counter that went back (iowait may) is no negative share
        assert_eq!(busy(&[0, 0, 0, 50, 10, 0, 0, 0, 0, 0], &[10, 0, 0, 50, 5, 0, 0, 0, 0, 0]).1, 5);
    }
}
