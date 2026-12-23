// Sensors (every hwmon temperature and fan, thermal zones as the fallback), the CPU's own sensor and its
// per-core temperatures, and the battery. Ported from btop 1.4.8 src/linux/btop_collect.cpp (get_sensors,
// update_sensors, get_core_mapping, get_battery). Apache-2.0, see NOTICE.
//
// Unlike btop, NVMe and every other device's sensors are KEPT (ltop has a sensors box); btop's rule that an
// "nvme" sensor is never the CPU's still holds for the pick. A sensor whose device is a GPU the guard keeps
// asleep is never read: an amdgpu hwmon read can wake the card.
use crate::roots::Roots;
use crate::util::{list_dir, read_i64, read_trim};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;

#[derive(Clone, Debug)]
struct Temp {
    id: String, // "<chip>/<label>"
    chip: String,
    label: String,
    input: PathBuf,
    crit: i64,
    /// The canonical sysfs path of the device the chip sits on ("" for a virtual chip, a thermal zone).
    dev: String,
    /// Read through firmware or a device's controller (an ACPI thermal zone: an EC evaluation per read; an NVMe
    /// drive: an admin command that brings it out of its low-power state, 7 ms here; a Wi-Fi card's: a firmware
    /// command, 0.6 ms): read on a slower beat (`collect`).
    slow: bool,
    /// A per-core sensor (coretemp "Core N", k10temp "Tccd"): its read is an IPI to that core, waking it from its idle
    /// state (16 cores: 2.7 ms a beat here), so while ltop is closed it is refreshed on the slow beat too (the package
    /// sensor stays every beat: the cpu box's temperature and its history).
    percore: bool,
    last: Option<i64>,
}

#[derive(Clone, Debug)]
struct Fan {
    id: String,
    input: PathBuf,
    dev: String,
}

#[derive(Default)]
pub struct Sensors {
    temps: Vec<Temp>,
    fans: Vec<Fan>,
    cpu: Option<usize>,
    core_sensors: Vec<usize>,
    core_map: HashMap<usize, usize>,
    scanned_at: u64,
    battery: Option<PathBuf>,
    battery_last: Value,
}

impl Sensors {
    pub fn new(r: &Roots) -> Self {
        let mut s = Sensors::default();
        s.scan(r, 0);
        s
    }

    fn scan(&mut self, r: &Roots, tick: u64) {
        self.scanned_at = tick;
        self.temps.clear();
        self.fans.clear();
        let hw = r.sys_path("class/hwmon");
        let mut dirs: Vec<PathBuf> = Vec::new();
        for d in list_dir(&hw) {
            let p = hw.join(&d);
            let canon = fs::canonicalize(&p).unwrap_or(p.clone());
            if dirs.contains(&canon) {
                continue;
            }
            // Old drivers put the inputs under hwmonN/device/ (btop's search).
            let names = list_dir(&canon);
            if names.iter().any(|n| (n.starts_with("temp") || n.starts_with("fan")) && n.ends_with("_input")) {
                dirs.push(canon.clone());
            } else if list_dir(&canon.join("device")).iter().any(|n| n.starts_with("temp") && n.ends_with("_input")) {
                dirs.push(canon.join("device"));
            }
        }
        for dir in &dirs {
            let chip = read_trim(&dir.join("name")).unwrap_or_else(|| dir.file_name().unwrap().to_string_lossy().into());
            let dev = fs::canonicalize(dir.join("device")).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
            for f in list_dir(dir) {
                if let Some(num) = f.strip_prefix("temp").and_then(|x| x.strip_suffix("_input")) {
                    let label = read_trim(&dir.join(format!("temp{num}_label"))).unwrap_or_else(|| format!("temp{num}"));
                    let crit = read_i64(&dir.join(format!("temp{num}_crit"))).map(|v| v / 1000).unwrap_or(95);
                    let slow = chip == "acpitz"
                        || dev.contains("nvme")
                        || chip.starts_with("iwlwifi")
                        || dir.to_string_lossy().contains("/virtual/thermal/");
                    self.temps.push(Temp {
                        id: format!("{chip}/{label}"),
                        chip: chip.clone(),
                        label,
                        input: dir.join(&f),
                        crit,
                        dev: dev.clone(),
                        slow,
                        percore: false,
                        last: None,
                    });
                } else if let Some(num) = f.strip_prefix("fan").and_then(|x| x.strip_suffix("_input")) {
                    let label = read_trim(&dir.join(format!("fan{num}_label"))).unwrap_or_else(|| format!("fan{num}"));
                    self.fans.push(Fan { id: format!("{chip}/{label}"), input: dir.join(&f), dev: dev.clone() });
                }
            }
        }
        // The CPU's sensor (btop): the first "Package id" / "Tdie" / "SoC Temperature"; cores "Core" / "Tccd".
        self.cpu = self.temps.iter().position(|t| {
            !t.dev.contains("nvme")
                && (t.label.starts_with("Package id") || t.label.starts_with("Tdie") || t.label.starts_with("SoC Temperature"))
        });
        let mut cores: Vec<usize> = (0..self.temps.len())
            .filter(|&i| self.temps[i].label.starts_with("Core") || self.temps[i].label.starts_with("Tccd"))
            .collect();
        // btop sorts by name, then stably by length ("Core 2" before "Core 10").
        cores.sort_by(|&a, &b| self.temps[a].id.cmp(&self.temps[b].id));
        cores.sort_by_key(|&i| self.temps[i].id.len());
        for t in &mut self.temps {
            t.percore = false;
        }
        for &i in &cores {
            self.temps[i].percore = true;
        }
        self.core_sensors = cores;
        // No good candidate: thermal zones, then anything named like a CPU, then the first sensor.
        if self.cpu.is_none() {
            let tz = r.sys_path("class/thermal");
            let mut i = 0;
            loop {
                let base = tz.join(format!("thermal_zone{i}"));
                if !base.exists() {
                    break;
                }
                if base.join("temp").exists() {
                    let label = read_trim(&base.join("type")).unwrap_or_else(|| format!("temp{i}"));
                    let mut crit = 95;
                    let mut ii = 0;
                    while let Some(ty) = read_trim(&base.join(format!("trip_point_{ii}_type"))) {
                        if ty == "critical" {
                            crit = read_i64(&base.join(format!("trip_point_{ii}_temp"))).map(|v| v / 1000).unwrap_or(95);
                        }
                        ii += 1;
                    }
                    let slow = label == "acpitz";
                    self.temps.push(Temp {
                        id: format!("thermal{i}/{label}"),
                        chip: format!("thermal{i}"),
                        label,
                        input: base.join("temp"),
                        crit: if crit < 1 { 95 } else { crit },
                        dev: String::new(),
                        slow,
                        percore: false,
                        last: None,
                    });
                }
                i += 1;
            }
            self.cpu = self
                .temps
                .iter()
                .position(|t| {
                    let n = t.id.to_ascii_lowercase();
                    n.contains("cpu") || n.contains("k10temp") || n.contains("x86_pkg_temp")
                })
                .or(if self.temps.is_empty() { None } else { Some(0) });
        }
        self.core_map = core_mapping(r, self.core_sensors.len());
        self.battery = find_battery(r);
    }

    /// One reading. `skip` names device paths the GPU guard keeps asleep (their sensors are not read);
    /// `attended`: a client is connected (the battery every beat); `watched`: a client shows ltop (the slow sources
    /// and the per-core sensors every 2nd beat and every beat, else both every 10th). THE SHELL IS ALWAYS ATTACHED
    /// (round 4, feedback/ltop.md "Ltopd optimizations"): its history connection never closes, so round 3's rule
    /// "slow while unattended" never applied on the desktop and a closed ltop read the NVMe drive every 2nd beat and
    /// every core's sensor every beat -- the sensors were the closed beat's largest part.
    pub fn collect(&mut self, r: &Roots, tick: u64, cores: usize, skip: &[String], attended: bool, watched: bool) -> Value {
        if tick >= self.scanned_at + 60 {
            self.scan(r, tick);
        }
        let slow_due = tick % if watched { 2 } else { 10 } == 0;
        let blocked = |dev: &str| !dev.is_empty() && skip.iter().any(|s| dev.starts_with(s.as_str()));
        let mut vals: Vec<Option<i64>> = Vec::with_capacity(self.temps.len());
        let mut temps = Vec::with_capacity(self.temps.len());
        for t in &mut self.temps {
            let v = if blocked(&t.dev) {
                None
            } else if (t.slow || (t.percore && !watched)) && !slow_due && t.last.is_some() {
                t.last
            } else {
                read_i64(&t.input).map(|m| m / 1000)
            };
            t.last = v;
            vals.push(v);
            temps.push(json!({ "id": t.id, "chip": t.chip, "label": t.label, "c": v, "crit": t.crit,
                               "nvme": t.dev.contains("nvme") }));
        }
        let fans: Vec<Value> = self
            .fans
            .iter()
            .map(|f| {
                let v = if blocked(&f.dev) { None } else { read_i64(&f.input) };
                json!({ "id": f.id, "rpm": v })
            })
            .collect();
        let core_temps: Vec<Value> = (0..cores)
            .map(|c| {
                self.core_map
                    .get(&c)
                    .and_then(|&s| self.core_sensors.get(s))
                    .and_then(|&i| vals[i])
                    .map(Value::from)
                    .unwrap_or(Value::Null)
            })
            .collect();
        // The battery is ACPI too (_BST: 3.2 ms and 1.2 ms of CPU a read here, the driver keeps it 1 s): every beat
        // while ltop shows, every 2nd while the shell is only attached (the history and the power estimate's fit), every
        // 10th with nobody there.
        if watched || (attended && tick % 2 == 0) || slow_due || self.battery_last.is_null() {
            self.battery_last = self.battery.as_ref().map(|b| battery(b)).unwrap_or(Value::Null);
        }
        let (cpu_c, cpu_crit) = match self.cpu {
            Some(i) => (vals[i].map(Value::from).unwrap_or(Value::Null), json!(self.temps[i].crit)),
            None => (Value::Null, Value::Null),
        };
        json!({
            "temps": temps,
            "fans": fans,
            "cpu": { "c": cpu_c, "crit": cpu_crit, "id": self.cpu.map(|i| self.temps[i].id.clone()) },
            "coreTemps": core_temps,
            "battery": self.battery_last.clone(),
        })
    }
}

/// btop's get_core_mapping: cpu -> core id from /proc/cpuinfo, the core id space divided evenly over the sensors
/// (AMD multi-CCD: ids 0-7 -> Tccd1, 8-15 -> Tccd2); SMT siblings mirror the first half; else 0-0 1-1 ...
fn core_mapping(r: &Roots, sensors: usize) -> HashMap<usize, usize> {
    let mut map = HashMap::new();
    if sensors == 0 {
        return map;
    }
    let cpuinfo = read_trim(&r.proc_path("cpuinfo")).unwrap_or_default();
    let mut cpu = 0usize;
    let mut to_core: Vec<(usize, usize)> = Vec::new();
    for line in cpuinfo.lines() {
        let Some((k, v)) = line.split_once(':') else { continue };
        let k = k.trim();
        if k == "processor" {
            cpu = v.trim().parse().unwrap_or(cpu);
        } else if k == "core id" {
            if let Ok(c) = v.trim().parse() {
                to_core.push((cpu, c));
            }
        }
    }
    let max_core = to_core.iter().map(|x| x.1).max().unwrap_or(0);
    for (c, core) in &to_core {
        map.insert(*c, core * sensors / (max_core + 1));
    }
    let count = crate::cpu::count_cores(r);
    if map.len() < count {
        if count % 2 == 0 && map.len() == count / 2 {
            for i in 0..count / 2 {
                let v = map.get(&i).copied().unwrap_or(i % sensors);
                map.insert(count / 2 + i, v);
            }
        } else {
            map.clear();
            for i in 0..count {
                map.insert(i, i * sensors / count);
            }
        }
    }
    map
}

fn find_battery(r: &Roots) -> Option<PathBuf> {
    let ps = r.sys_path("class/power_supply");
    let mut fallback = None;
    for d in list_dir(&ps) {
        let p = ps.join(&d);
        if read_trim(&p.join("present")).as_deref() != Some("1") {
            continue;
        }
        match read_trim(&p.join("type")).as_deref() {
            Some("Battery") => {
                // A device's own battery (a mouse, a headset: scope "Device") is not the machine's.
                if read_trim(&p.join("scope")).as_deref() == Some("Device") {
                    continue;
                }
                return Some(p);
            }
            Some("UPS") => fallback = fallback.or(Some(p)),
            _ => {}
        }
    }
    fallback
}

/// btop's get_battery: percent, watts, seconds to empty / full, status.
fn battery(b: &PathBuf) -> Value {
    let f = |n: &str| read_trim(&b.join(n)).and_then(|s| s.trim().parse::<f64>().ok());
    let (now, full) = match (f("energy_now"), f("energy_full")) {
        (Some(n), Some(x)) => (Some(n), Some(x)),
        _ => (f("charge_now"), f("charge_full")),
    };
    let percent = f("capacity").or_else(|| match (now, full) {
        (Some(n), Some(x)) if x > 0.0 => Some((100.0 * n / x).round()),
        _ => None,
    });
    let Some(percent) = percent else { return Value::Null };
    let mut status = read_trim(&b.join("status")).unwrap_or_else(|| "unknown".into()).to_ascii_lowercase();
    if status == "unknown" {
        if let Some(on) = read_trim(&b.join("AC0/online")).or_else(|| read_trim(&b.join("AC/online"))) {
            status = if on == "1" { if percent < 100.0 { "charging" } else { "full" } } else { "discharging" }.into();
        }
    }
    let watts = match f("power_now") {
        Some(p) => Some(p / 1e6),
        None => match (f("current_now"), f("voltage_now")) {
            (Some(c), Some(v)) => Some(c / 1e6 * v / 1e6),
            _ => None,
        },
    };
    let draw = f("power_now").or_else(|| f("current_now"));
    let mut seconds: Option<f64> = None;
    if status == "charging" {
        if let (Some(n), Some(x), Some(d)) = (now, full, draw) {
            if d.abs() > 0.0 {
                seconds = Some(((x - n) / d.abs() * 3600.0).round());
            }
        }
    } else if status != "full" {
        if let (Some(n), Some(d)) = (now, draw) {
            if d.abs() > 0.0 {
                seconds = Some((n / d.abs() * 3600.0).round().abs());
            }
        }
        if seconds.is_none() {
            seconds = f("time_to_empty").map(|m| m * 60.0);
        }
    }
    json!({ "percent": percent, "watts": watts.map(crate::util::r1), "seconds": seconds, "status": status })
}
