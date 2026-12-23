// The whole machine's power draw, where the machine has a sensor for it: the tick's `power` {totalW, source}.
// In order: RAPL's `psys` (platform) domain (an energy counter, differenced over the beat; it wraps at
// max_energy_range_uj), else an hwmon chip that measures the whole machine or its PSU (power1_input, else
// power1_average, in microwatts), else nothing (null: the shell estimates, from the battery and what it learned).
// Never the battery (the shell's), never a GPU's own hwmon (that is the card's draw, and reading one under a
// sleeping card can wake it), never an hwmon under a card the guard keeps untouched this beat.
use crate::roots::Roots;
use crate::util::{list_dir, r1, read_trim, read_u64};
use serde_json::{json, Value};
use std::path::PathBuf;

/// hwmon chip names that measure a whole machine's or a PSU's draw: ACPI's power meter (servers, some
/// desktops), and the PSUs with a driver (corsair-psu's `corsairpsu`, or any chip whose name says psu). Matched lowercased; anything else is not taken (a wrong total is worse than none).
fn whole_machine(name: &str) -> bool {
    let n = name.to_lowercase();
    n == "acpi_power_meter" || n == "power_meter" || n.contains("psu")
}

#[derive(Debug, Clone)]
enum Src {
    Psys { dir: PathBuf, max: u64 },
    Hwmon { dir: PathBuf, name: String },
}

#[derive(Default)]
pub struct Power {
    src: Option<Src>,
    listed_at: Option<u64>,
    last: Option<(u64, u64)>, // psys: (uJ, ms)
}

fn find(r: &Roots) -> Option<Src> {
    let pc = r.sys_path("class/powercap");
    for d in list_dir(&pc) {
        let dir = pc.join(&d);
        if read_trim(&dir.join("name")).as_deref() == Some("psys") && read_u64(&dir.join("energy_uj")).is_some() {
            let max = read_u64(&dir.join("max_energy_range_uj")).unwrap_or(0);
            return Some(Src::Psys { dir, max });
        }
    }
    let hw = r.sys_path("class/hwmon");
    let mut names = list_dir(&hw);
    names.sort();
    for d in names {
        let p = hw.join(&d);
        let dir = std::fs::canonicalize(&p).unwrap_or(p);
        let Some(name) = read_trim(&dir.join("name")) else { continue };
        if !whole_machine(&name) || dir.to_string_lossy().contains("/power_supply/") {
            continue;
        }
        if dir.join("power1_input").exists() || dir.join("power1_average").exists() {
            return Some(Src::Hwmon { dir, name });
        }
    }
    None
}

impl Power {
    /// One whole beat. `wt`: whole beats so far (the source is looked for again every 60); `blocked`: the device
    /// paths the GPU guard keeps untouched this beat.
    pub fn collect(&mut self, r: &Roots, wt: u64, now_ms: u64, blocked: &[String]) -> Value {
        if self.listed_at.is_none_or(|t| wt >= t + 60) {
            self.listed_at = Some(wt);
            let s = find(r);
            if !matches!((&s, &self.src), (Some(Src::Psys { .. }), Some(Src::Psys { .. }))) {
                self.last = None;
            }
            self.src = s;
        }
        let Some(src) = self.src.clone() else { return json!({ "totalW": null, "source": null }) };
        match src {
            Src::Psys { dir, max } => {
                let w = read_u64(&dir.join("energy_uj")).and_then(|e| {
                    let out = match self.last {
                        Some((pe, pt)) if now_ms > pt => {
                            let de = if e >= pe { e - pe } else { max.saturating_sub(pe) + e };
                            Some(r1(de as f64 / ((now_ms - pt) as f64 * 1000.0)))
                        }
                        _ => None,
                    };
                    self.last = Some((e, now_ms));
                    out
                });
                json!({ "totalW": w, "source": "psys" })
            }
            Src::Hwmon { dir, name } => {
                let d = dir.to_string_lossy();
                let w = if blocked.iter().any(|b| !b.is_empty() && d.starts_with(b.as_str())) {
                    None
                } else {
                    read_u64(&dir.join("power1_input"))
                        .or_else(|| read_u64(&dir.join("power1_average")))
                        .map(|uw| r1(uw as f64 / 1e6))
                };
                json!({ "totalW": w, "source": format!("hwmon:{name}") })
            }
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
