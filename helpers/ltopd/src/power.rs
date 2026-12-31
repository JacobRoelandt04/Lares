// The whole machine's power draw, where the machine has a sensor for it: the tick's `power` {totalW, source}.
// In order: RAPL's `psys` (platform) domain (an energy counter, differenced over the beat; it wraps at
// max_energy_range_uj), else an hwmon chip that measures the whole machine or its PSU (power1_input, else
// power1_average, in microwatts), else nothing (null: the shell estimates, from the battery and what it learned).
// Never the battery (the shell's), never a GPU's own hwmon (that is the card's draw, and reading one under a
// sleeping card can wake it), never an hwmon under a card the guard keeps untouched this beat.
use crate::roots::Roots;
use crate::util::{list_dir, r1, read_trim, read_u64, Kept, APART_MS};
use serde_json::{json, Value};
use std::path::PathBuf;

/// AN ENERGY COUNTER (a RAPL domain): microjoules that only go up and wrap at max_energy_range_uj. A draw is what it gained over the
/// time between two readings, so one is read now and then even with nobody looking (`collect::WARM`): the first look has its watts.
/// A reading interrupts a core of the package: never every beat for nothing.
pub struct Energy {
    dir: PathBuf,
    uj: Kept,
    wraps: Option<u64>,
    last: Option<(u64, u64)>, // (uJ, ms)
    watts: Option<f64>,
}

impl Energy {
    pub fn new(dir: PathBuf) -> Self {
        Energy { uj: Kept::new(dir.join("energy_uj")), dir, wraps: None, last: None, watts: None }
    }

    pub fn read(&mut self, now_ms: u64) {
        if self.last.is_some_and(|(_, at)| now_ms < at + APART_MS) {
            return;
        }
        let now = self.uj.u64();
        self.watts = match (self.last, now) {
            (Some((was, at)), Some(now)) => {
                let wraps =
                    *self.wraps.get_or_insert_with(|| read_u64(&self.dir.join("max_energy_range_uj")).unwrap_or(0));
                let gained = if now >= was { now - was } else { wraps.saturating_sub(was) + now };
                Some(r1(gained as f64 / ((now_ms - at) as f64 * 1000.0)))
            }
            _ => None,
        };
        self.last = now.map(|uj| (uj, now_ms));
    }

    pub fn watts(&self) -> Option<f64> {
        self.watts
    }
}

/// hwmon chip names that measure a whole machine's or a PSU's draw: ACPI's power meter (servers, some
/// desktops), and the PSUs with a driver (corsair-psu's `corsairpsu`, or any chip whose name says psu). Matched lowercased; anything else is not taken (a wrong total is worse than none).
fn whole_machine(name: &str) -> bool {
    let n = name.to_lowercase();
    n == "acpi_power_meter" || n == "power_meter" || n.contains("psu")
}

enum Src {
    Psys(Energy),
    Hwmon { dir: PathBuf, name: String, uw: Kept, watts: Option<f64> },
}

#[derive(Default)]
pub struct Power {
    src: Option<Src>,
}

fn find(r: &Roots) -> Option<Src> {
    let pc = r.sys_path("class/powercap");
    for d in list_dir(&pc) {
        let dir = pc.join(&d);
        if read_trim(&dir.join("name")).as_deref() == Some("psys") && read_u64(&dir.join("energy_uj")).is_some() {
            return Some(Src::Psys(Energy::new(dir)));
        }
    }
    let hw = r.sys_path("class/hwmon");
    for d in list_dir(&hw) {
        let p = hw.join(&d);
        let dir = std::fs::canonicalize(&p).unwrap_or(p);
        let Some(name) = read_trim(&dir.join("name")) else { continue };
        if !whole_machine(&name) || dir.to_string_lossy().contains("/power_supply/") {
            continue;
        }
        if let Some(uw) = ["power1_input", "power1_average"].iter().find_map(|f| Kept::there(dir.join(f))) {
            return Some(Src::Hwmon { dir, name, uw, watts: None });
        }
    }
    None
}

impl Power {
    /// Look for the source again (it keeps the one it has: a counter's last reading is its base).
    pub fn lay_out(&mut self, r: &Roots) {
        if self.src.is_none() {
            self.src = find(r);
        }
    }

    /// The energy counter's reading (a chip gives watts by itself).
    pub fn warm(&mut self, now_ms: u64) {
        if let Some(Src::Psys(e)) = &mut self.src {
            e.read(now_ms);
        }
    }

    /// `blocked`: the device paths the GPU guard keeps untouched.
    pub fn read(&mut self, now_ms: u64, blocked: &[String]) {
        self.warm(now_ms);
        if let Some(Src::Hwmon { dir, uw, watts, .. }) = &mut self.src {
            let kept = blocked.iter().any(|b| !b.is_empty() && dir.to_string_lossy().starts_with(b.as_str()));
            *watts = if kept { None } else { uw.u64().map(|uw| r1(uw as f64 / 1e6)) };
        }
    }

    pub fn json(&self) -> Value {
        match &self.src {
            None => json!({ "totalW": null, "source": null }),
            Some(Src::Psys(e)) => json!({ "totalW": e.watts(), "source": "psys" }),
            Some(Src::Hwmon { name, watts, .. }) => json!({ "totalW": watts, "source": format!("hwmon:{name}") }),
        }
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn whole_machine_names() {
        for n in ["corsairpsu", "nzxt-psu", "acpi_power_meter", "power_meter", "PSU"] {
            assert!(super::whole_machine(n), "{n}");
        }
        for n in ["amdgpu", "BAT0", "nvme", "coretemp", "ucsi_source_psy_USBC000:001", "asus"] {
            assert!(!super::whole_machine(n), "{n}");
        }
    }
}
