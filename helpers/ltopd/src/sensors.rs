// Sensors (every hwmon temperature and fan, thermal zones as the fallback), the CPU's own sensor, and the battery. Ported from btop
// 1.4.8 src/linux/btop_collect.cpp (get_sensors, update_sensors, get_battery). Apache-2.0, see NOTICE.
//
// WHAT IS READ WHEN. The CPU's own sensor every beat (its graph). Every other one only while somebody looks at the sensors: a core's
// sensor is an interrupt to that core, waking it (16 cores: 2.7 ms here); an ACPI zone asks the embedded controller, an NVMe drive
// leaves its low-power state (7 ms) and a Wi-Fi card runs a firmware command, so those three are read every 2nd beat even then.
//
// Unlike btop, NVMe and every other device's sensors are KEPT (ltop has a sensors box); btop's rule that an "nvme" sensor is never the
// CPU's still holds for the pick. A sensor whose device is a GPU the guard keeps asleep is never read: an amdgpu hwmon read can wake
// the card.
use crate::history::History;
use crate::roots::Roots;
use crate::util::{list_dir, r1, read_i64, read_trim, Kept};
use serde_json::{json, Value};
use std::fs;
use std::path::PathBuf;

struct Temp {
    id: String, // "<chip>/<label>"
    chip: String,
    label: String,
    input: Kept,
    crit: i64,
    /// The canonical sysfs path of the device the chip sits on ("" for a virtual chip, a thermal zone).
    dev: String,
    /// Read through firmware or a device's controller: every 2nd beat.
    slow: bool,
    c: Option<i64>,
}

struct Fan {
    id: String,
    input: Kept,
    dev: String,
    rpm: Option<i64>,
}

#[derive(Default)]
pub struct Sensors {
    temps: Vec<Temp>,
    fans: Vec<Fan>,
    cpu: Option<usize>,
    slot: Option<usize>,
    battery: Option<Battery>,
}

impl Sensors {
    /// Which sensors there are.
    pub fn lay_out(&mut self, r: &Roots) {
        self.temps.clear();
        self.fans.clear();
        let hw = r.sys_path("class/hwmon");
        let mut dirs: Vec<PathBuf> = Vec::new();
        for d in list_dir(&hw) {
            let p = hw.join(&d);
            let canon = fs::canonicalize(&p).unwrap_or(p);
            if dirs.contains(&canon) {
                continue;
            }
            // Old drivers put the inputs under hwmonN/device/ (btop's search).
            let names = list_dir(&canon);
            if names.iter().any(|n| (n.starts_with("temp") || n.starts_with("fan")) && n.ends_with("_input")) {
                dirs.push(canon);
            } else if list_dir(&canon.join("device")).iter().any(|n| n.starts_with("temp") && n.ends_with("_input")) {
                dirs.push(canon.join("device"));
            }
        }
        for dir in &dirs {
            let chip =
                read_trim(&dir.join("name")).unwrap_or_else(|| dir.file_name().unwrap().to_string_lossy().into());
            let dev =
                fs::canonicalize(dir.join("device")).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
            let slow = chip == "acpitz"
                || dev.contains("nvme")
                || chip.starts_with("iwlwifi")
                || dir.to_string_lossy().contains("/virtual/thermal/");
            for f in list_dir(dir) {
                if let Some(num) = f.strip_prefix("temp").and_then(|x| x.strip_suffix("_input")) {
                    let label =
                        read_trim(&dir.join(format!("temp{num}_label"))).unwrap_or_else(|| format!("temp{num}"));
                    self.temps.push(Temp {
                        id: format!("{chip}/{label}"),
                        chip: chip.clone(),
                        label,
                        input: Kept::new(dir.join(&f)),
                        crit: read_i64(&dir.join(format!("temp{num}_crit"))).map(|v| v / 1000).unwrap_or(95),
                        dev: dev.clone(),
                        slow,
                        c: None,
                    });
                } else if let Some(num) = f.strip_prefix("fan").and_then(|x| x.strip_suffix("_input")) {
                    let label = read_trim(&dir.join(format!("fan{num}_label"))).unwrap_or_else(|| format!("fan{num}"));
                    self.fans.push(Fan {
                        id: format!("{chip}/{label}"),
                        input: Kept::new(dir.join(&f)),
                        dev: dev.clone(),
                        rpm: None,
                    });
                }
            }
        }
        // The CPU's sensor (btop): the first "Package id" / "Tdie" / "SoC Temperature".
        self.cpu = self.temps.iter().position(|t| {
            !t.dev.contains("nvme")
                && (t.label.starts_with("Package id")
                    || t.label.starts_with("Tdie")
                    || t.label.starts_with("SoC Temperature"))
        });
        // No good candidate: thermal zones, then anything named like a CPU, then the first sensor.
        if self.cpu.is_none() {
            self.zones(r);
            self.cpu = self
                .temps
                .iter()
                .position(|t| {
                    let n = t.id.to_ascii_lowercase();
                    n.contains("cpu") || n.contains("k10temp") || n.contains("x86_pkg_temp")
                })
                .or(if self.temps.is_empty() { None } else { Some(0) });
        }
        let dir = find_battery(r);
        if self.battery.as_ref().map(|b| &b.dir) != dir.as_ref() {
            self.battery = dir.map(Battery::new);
        }
    }

    fn zones(&mut self, r: &Roots) {
        let zone = |i: usize| r.sys_path(&format!("class/thermal/thermal_zone{i}"));
        for (i, base) in (0..).map(|i| (i, zone(i))).take_while(|(_, base)| base.exists()) {
            if !base.join("temp").exists() {
                continue;
            }
            let label = read_trim(&base.join("type")).unwrap_or_else(|| format!("temp{i}"));
            let trips = (0..).map_while(|n| Some((n, read_trim(&base.join(format!("trip_point_{n}_type")))?)));
            let crit = trips
                .filter(|(_, ty)| ty == "critical")
                .last()
                .and_then(|(n, _)| read_i64(&base.join(format!("trip_point_{n}_temp"))));
            self.temps.push(Temp {
                id: format!("thermal{i}/{label}"),
                chip: format!("thermal{i}"),
                slow: label == "acpitz",
                label,
                input: Kept::new(base.join("temp")),
                crit: crit.map(|v| v / 1000).filter(|c| *c >= 1).unwrap_or(95),
                dev: String::new(),
                c: None,
            });
        }
    }

    /// The CPU's own sensor. `look`: somebody looks (the battery too), at every sensor there is or not. `blocked`: the devices the GPU
    /// guard keeps untouched. `whole` counts the whole beats.
    pub fn read(&mut self, whole: u64, now_ms: u64, blocked: &[String], look: Option<bool>, row: Option<&mut History>) {
        let all = look == Some(true);
        if let (Some(_), Some(b)) = (look, self.battery.as_mut()) {
            b.read(now_ms);
        }
        let kept = |dev: &str| !dev.is_empty() && blocked.iter().any(|b| dev.starts_with(b.as_str()));
        for (i, t) in self.temps.iter_mut().enumerate() {
            let cpu = self.cpu == Some(i);
            if kept(&t.dev) {
                t.c = None;
            } else if cpu || (all && (!t.slow || whole % 2 == 0 || t.c.is_none())) {
                t.c = t.input.num().map(|m| m / 1000);
            }
        }
        if all {
            for f in &mut self.fans {
                f.rpm = if kept(&f.dev) { None } else { f.input.num() };
            }
        }
        if let (Some(h), Some(c)) = (row, self.cpu.and_then(|i| self.temps[i].c)) {
            let slot = *self.slot.get_or_insert_with(|| h.slot("cpu.temp"));
            h.set(slot, c as f32);
        }
    }

    /// `all`: every sensor there is.
    pub fn json(&self, all: bool) -> Value {
        let cpu = self.cpu.map(|i| &self.temps[i]);
        let mut o = json!({
            "cpu": { "c": cpu.and_then(|t| t.c), "crit": cpu.map(|t| t.crit), "id": cpu.map(|t| &t.id) },
            "battery": self.battery.as_ref().map(|b| &b.now),
        });
        if all {
            o["temps"] = self
                .temps
                .iter()
                .map(|t| json!({ "id": t.id, "chip": t.chip, "label": t.label, "c": t.c, "crit": t.crit }))
                .collect();
            o["fans"] = self.fans.iter().map(|f| json!({ "id": f.id, "rpm": f.rpm })).collect();
        }
        o
    }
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

/// THE BATTERY, read for a look only: the kernel asks the firmware (3 ms, 1.2 ms of it CPU, here). While it discharges its draw IS the
/// machine's: read for every tick. On AC its figures hardly move: every `ON_AC_MS`.
struct Battery {
    dir: PathBuf,
    /// Every property in one read ("POWER_SUPPLY_CAPACITY=80").
    uevent: Kept,
    now: Value,
    read_ms: Option<u64>,
}

const ON_AC_MS: u64 = 5000;

impl Battery {
    fn new(dir: PathBuf) -> Self {
        Battery { uevent: Kept::new(dir.join("uevent")), dir, now: Value::Null, read_ms: None }
    }

    fn read(&mut self, now_ms: u64) {
        if self.now["status"] == "discharging" || self.read_ms.is_none_or(|at| now_ms >= at + ON_AC_MS) {
            let mut buf = Vec::new();
            let text = self.uevent.text(&mut buf).map(String::from_utf8_lossy).unwrap_or_default();
            (self.now, self.read_ms) = (battery(&text, &self.dir), Some(now_ms));
        }
    }
}

/// btop's get_battery: percent, watts, seconds to empty / full, status.
fn battery(uevent: &str, dir: &std::path::Path) -> Value {
    let word =
        |k: &str| uevent.lines().find_map(|l| l.strip_prefix("POWER_SUPPLY_")?.strip_prefix(k)?.strip_prefix('='));
    let f = |k: &str| word(k)?.trim().parse::<f64>().ok();
    let (now, full) = match (f("ENERGY_NOW"), f("ENERGY_FULL")) {
        (Some(n), Some(x)) => (Some(n), Some(x)),
        _ => (f("CHARGE_NOW"), f("CHARGE_FULL")),
    };
    let percent = f("CAPACITY").or_else(|| Some((100.0 * now? / full.filter(|x| *x > 0.0)?).round()));
    let Some(percent) = percent else { return Value::Null };
    let mut status = word("STATUS").unwrap_or("unknown").to_ascii_lowercase();
    if status == "unknown" {
        if let Some(on) = read_trim(&dir.join("AC0/online")).or_else(|| read_trim(&dir.join("AC/online"))) {
            status = if on != "1" {
                "discharging"
            } else if percent < 100.0 {
                "charging"
            } else {
                "full"
            }
            .into();
        }
    }
    let watts = f("POWER_NOW").map(|p| p / 1e6).or_else(|| Some(f("CURRENT_NOW")? / 1e6 * f("VOLTAGE_NOW")? / 1e6));
    let draw = f("POWER_NOW").or_else(|| f("CURRENT_NOW")).map(f64::abs).filter(|d| *d > 0.0);
    let hours = |left: f64| draw.map(|d| (left / d * 3600.0).round().abs());
    let seconds = match status.as_str() {
        "charging" => full.zip(now).and_then(|(x, n)| hours(x - n)),
        "full" => None,
        _ => now.and_then(hours).or_else(|| f("TIME_TO_EMPTY_NOW")),
    };
    json!({ "percent": percent, "watts": watts.map(r1), "seconds": seconds, "status": status })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bat(props: &str) -> Value {
        battery(
            &props.split(' ').map(|p| format!("POWER_SUPPLY_{p}\n")).collect::<String>(),
            std::path::Path::new("/nowhere"),
        )
    }

    #[test]
    fn battery_figures() {
        let b = bat("STATUS=Discharging POWER_NOW=12500000 ENERGY_FULL=50000000 ENERGY_NOW=25000000 CAPACITY=50");
        assert_eq!(b, json!({ "percent": 50.0, "watts": 12.5, "seconds": 7200.0, "status": "discharging" }));
        // a pack that counts charge: amperes times volts, and a capacity of its own making
        let b = bat("STATUS=Charging CURRENT_NOW=2000000 VOLTAGE_NOW=15000000 CHARGE_FULL=4000000 CHARGE_NOW=3000000");
        assert_eq!(b, json!({ "percent": 75.0, "watts": 30.0, "seconds": 1800.0, "status": "charging" }));
        let b = bat("STATUS=Full POWER_NOW=0 ENERGY_FULL=50000000 ENERGY_NOW=50000000 CAPACITY=100");
        assert_eq!(b, json!({ "percent": 100.0, "watts": 0.0, "seconds": null, "status": "full" }));
        assert!(bat("STATUS=Unknown").is_null(), "no figure at all is no battery");
    }
}
