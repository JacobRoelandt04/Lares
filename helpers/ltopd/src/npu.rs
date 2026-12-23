// NPUs: every compute accelerator the kernel lists under /sys/class/accel (Intel's intel_vpu keeps
// npu_busy_time_us; a driver that keeps no busy counter is listed without a figure). The guard's first rule
// holds here too: a runtime-suspended device is idle and nothing under it is read.
use crate::guard;
use crate::roots::Roots;
use crate::util::{link_name, list_dir, read_hex, read_trim, read_u64, r1};
use serde_json::{json, Value};
use std::collections::HashMap;

#[derive(Default)]
pub struct Npus {
    old: HashMap<String, (u64, u64)>, // accel -> (busy us, ms)
}

impl Npus {
    pub fn collect(&mut self, r: &Roots, now_ms: u64) -> Value {
        let base = r.sys_path("class/accel");
        let mut out = Vec::new();
        for a in list_dir(&base) {
            if !a.starts_with("accel") {
                continue;
            }
            let dev = match std::fs::canonicalize(base.join(&a).join("device")) {
                Ok(d) => d,
                Err(_) => continue,
            };
            let status = read_trim(&dev.join("power/runtime_status"));
            let asleep = guard::asleep(status.as_deref());
            let vendor = read_hex(&dev.join("vendor")).unwrap_or(0);
            let device = read_hex(&dev.join("device")).unwrap_or(0);
            let driver = link_name(&dev.join("driver")).unwrap_or_default();
            let mut util: Option<f64> = None;
            if asleep {
                util = Some(0.0);
                // The counter does not move while it sleeps: keep the last reading as the base.
                if let Some(o) = self.old.get_mut(&a) {
                    o.1 = now_ms;
                }
            } else if let Some(us) = read_u64(&dev.join("npu_busy_time_us")) {
                if let Some((ou, om)) = self.old.get(&a) {
                    if now_ms > *om {
                        util = Some(r1((us.saturating_sub(*ou) as f64 / ((now_ms - om) as f64 * 10.0)).clamp(0.0, 100.0)));
                    }
                }
                self.old.insert(a.clone(), (us, now_ms));
            }
            out.push(json!({
                "id": a, "driver": driver, "vendor": format!("{vendor:04x}"), "device": format!("{device:04x}"),
                "state": if asleep { "asleep" } else { "awake" }, "util": util,
                "freqMHz": read_u64(&dev.join("npu_current_frequency_mhz")),
            }));
        }
        json!(out)
    }
}
