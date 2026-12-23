// CPU: usage (total, per field, per core), name, frequency, load, uptime, package power.
// Ported from btop 1.4.8 src/linux/btop_collect.cpp (Cpu::collect, get_cpuName, get_cpuHz,
// get_cpuConsumptionWatts) and src/btop_shared.cpp (trim_name). Apache-2.0, see NOTICE.
use crate::roots::Roots;
use crate::util::{list_dir, read_trim, read_u64, r1};
use serde_json::{json, Value};

/// /proc/stat's field names, in order (kernel 2.6.33+).
pub const FIELDS: [&str; 10] = ["user", "nice", "system", "idle", "iowait", "irq", "softirq", "steal", "guest", "guest_nice"];

#[derive(Default, Clone, Debug)]
struct Times {
    totals: u64,
    idles: u64,
    fields: [u64; 10],
}

/// One /proc/stat line's numbers -> (totals, idles, fields). Totals leave guest and guest_nice out (they are
/// already inside user and nice), idles take iowait in, as btop does.
fn parse_times(nums: &[u64]) -> Option<Times> {
    if nums.len() < 4 {
        return None;
    }
    let mut t = Times::default();
    for (i, v) in nums.iter().take(10).enumerate() {
        t.fields[i] = *v;
    }
    let sum: u64 = nums.iter().sum();
    let extra: u64 = if nums.len() > 8 { nums[8..].iter().sum() } else { 0 };
    t.totals = sum.saturating_sub(extra);
    t.idles = nums[3] + nums.get(4).copied().unwrap_or(0);
    Some(t)
}

fn pct(busy: u64, total: u64) -> f64 {
    if total == 0 {
        0.0
    } else {
        (busy as f64 * 100.0 / total as f64).clamp(0.0, 100.0)
    }
}

#[derive(Default)]
pub struct Cpu {
    old: Option<Times>,
    old_cores: Vec<Option<Times>>,
    pub name: String,
    pub cores: usize,
    rapl: Option<(u64, u64)>, // (energy uJ, mono ms)
    rapl_max: Option<u64>,
    /// The latest CPU time sum up to steal (btop's `cputimes`, the process collector's clock).
    pub cputimes: u64,
}

impl Cpu {
    pub fn new(r: &Roots) -> Self {
        let mut c = Cpu { name: cpu_name(r), ..Default::default() };
        c.cores = count_cores(r);
        c
    }

    /// One reading. `now_ms` is the monotonic clock (the power figure's clock).
    pub fn collect(&mut self, r: &Roots, now_ms: u64) -> Value {
        let text = read_trim(&r.proc_path("stat")).unwrap_or_default();
        let mut total_pct = 0.0;
        let mut field_pct = [0.0f64; 10];
        let mut cores: Vec<f64> = Vec::new();
        for line in text.lines() {
            let Some(rest) = line.strip_prefix("cpu") else { continue };
            let (idx, nums) = match rest.split_once(' ') {
                Some((id, n)) => (id, n),
                None => continue,
            };
            let nums: Vec<u64> = nums.split_ascii_whitespace().filter_map(|x| x.parse().ok()).collect();
            let Some(t) = parse_times(&nums) else { continue };
            if idx.is_empty() {
                // The machine's line.
                self.cputimes = nums.iter().take(8).sum();
                if let Some(o) = &self.old {
                    let dt = t.totals.saturating_sub(o.totals).max(1);
                    let di = t.idles.saturating_sub(o.idles);
                    total_pct = pct(dt.saturating_sub(di), dt);
                    for i in 0..10 {
                        field_pct[i] = pct(t.fields[i].saturating_sub(o.fields[i]), dt);
                    }
                }
                self.old = Some(t);
            } else if let Ok(n) = idx.parse::<usize>() {
                // A missing core number (offline) is a zero, as btop fills it.
                while cores.len() < n {
                    cores.push(0.0);
                }
                while self.old_cores.len() <= n {
                    self.old_cores.push(None);
                }
                let p = match &self.old_cores[n] {
                    Some(o) => {
                        let dt = t.totals.saturating_sub(o.totals).max(1);
                        let di = t.idles.saturating_sub(o.idles);
                        pct(dt.saturating_sub(di), dt)
                    }
                    None => 0.0,
                };
                self.old_cores[n] = Some(t);
                cores.push(p);
            }
        }
        if cores.len() > self.cores {
            self.cores = cores.len();
        }
        let mut fields = serde_json::Map::new();
        for (i, f) in FIELDS.iter().enumerate() {
            fields.insert((*f).into(), json!(r1(field_pct[i])));
        }
        let (fmax, favg, freqs) = freqs(r, self.cores);
        json!({
            "total": r1(total_pct),
            "fields": fields,
            "cores": cores.iter().map(|x| r1(*x)).collect::<Vec<_>>(),
            "freqMHz": fmax,
            "freqAvgMHz": favg,
            "coreFreqMHz": freqs,
            "load": loadavg(r),
            "uptime": uptime(r),
            "watts": self.watts(r, now_ms),
        })
    }

    /// Package power from RAPL (intel-rapl:0, which AMD's rapl driver also names so). btop reads the same
    /// counter; the counter wraps at max_energy_range_uj.
    fn watts(&mut self, r: &Roots, now_ms: u64) -> Value {
        let p = r.sys_path("class/powercap/intel-rapl:0/energy_uj");
        let Some(e) = read_u64(&p) else { return Value::Null };
        if self.rapl_max.is_none() {
            self.rapl_max = read_u64(&r.sys_path("class/powercap/intel-rapl:0/max_energy_range_uj"));
        }
        let out = match self.rapl {
            Some((pe, pt)) if now_ms > pt => {
                let de = if e >= pe { e - pe } else { self.rapl_max.unwrap_or(0).saturating_sub(pe) + e };
                json!(r1(de as f64 / ((now_ms - pt) as f64 * 1000.0)))
            }
            _ => Value::Null,
        };
        self.rapl = Some((e, now_ms));
        out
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
        .map(|t| t.lines().filter(|l| l.starts_with("cpu") && l.as_bytes().get(3).is_some_and(|c| c.is_ascii_digit())).count())
        .unwrap_or(1)
        .max(1)
}

/// Per-core current frequency in MHz (cpufreq policy per cpu; a missing one is absent, not 0): (max, avg, list).
fn freqs(r: &Roots, cores: usize) -> (Value, Value, Vec<Value>) {
    let mut list = Vec::with_capacity(cores);
    let (mut max, mut sum, mut n) = (0u64, 0u64, 0u64);
    for i in 0..cores {
        let p = r.sys_path(&format!("devices/system/cpu/cpu{i}/cpufreq/scaling_cur_freq"));
        match read_u64(&p) {
            Some(khz) if khz > 0 => {
                let mhz = khz / 1000;
                max = max.max(mhz);
                sum += mhz;
                n += 1;
                list.push(json!(mhz));
            }
            _ => list.push(Value::Null),
        }
    }
    if n == 0 {
        // btop's fallback: /proc/cpuinfo's "cpu MHz".
        if let Some(t) = read_trim(&r.proc_path("cpuinfo")) {
            let v: Vec<f64> = t
                .lines()
                .filter(|l| l.to_ascii_lowercase().starts_with("cpu mhz"))
                .filter_map(|l| l.split(':').nth(1)?.trim().parse().ok())
                .collect();
            if !v.is_empty() {
                let mx = v.iter().cloned().fold(0.0, f64::max);
                let avg = v.iter().sum::<f64>() / v.len() as f64;
                return (json!(mx.round() as u64), json!(avg.round() as u64), list);
            }
        }
        return (Value::Null, Value::Null, list);
    }
    (json!(max), json!(sum / n), list)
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
        let t = parse_times(&[10, 0, 5, 80, 5, 0, 0, 0, 3, 0]).unwrap();
        assert_eq!(t.totals, 100);
        assert_eq!(t.idles, 85);
    }
}
