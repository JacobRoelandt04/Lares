// NPUs: every compute accelerator the kernel lists under /sys/class/accel (Intel's intel_vpu keeps
// npu_busy_time_us; a driver that keeps no busy counter is listed without a figure). The guard's first rule
// holds here too: a runtime-suspended device is idle and nothing under it is read.
use crate::guard;
use crate::history::History;
use crate::roots::Roots;
use crate::util::{link_name, list_dir, r1, read_hex, Kept, APART_MS};
use serde_json::{json, Value};

struct Npu {
    id: String,
    driver: String,
    vendor: u32,
    device: u32,
    status: Kept,
    busy_us: Option<Kept>,
    clock: Kept,
    mhz: Option<u64>,
    asleep: bool,
    last: Option<(u64, u64)>, // (busy us, ms)
    util: Option<f64>,
    slot: usize,
}

#[derive(Default)]
pub struct Npus {
    list: Vec<Npu>,
}

impl Npus {
    /// Which there are. One that stays keeps its counter's base.
    pub fn lay_out(&mut self, r: &Roots, h: &mut History) {
        let base = r.sys_path("class/accel");
        let found: Vec<_> = list_dir(&base)
            .into_iter()
            .filter(|id| id.starts_with("accel"))
            .filter_map(|id| Some((std::fs::canonicalize(base.join(&id).join("device")).ok()?, id)))
            .collect();
        self.list.retain(|n| {
            let stays = found.iter().any(|(dev, id)| n.id == *id && n.status.path().starts_with(dev));
            if !stays {
                h.release(n.slot);
            }
            stays
        });
        for (dev, id) in found {
            if self.list.iter().any(|n| n.id == id) {
                continue;
            }
            self.list.push(Npu {
                driver: link_name(&dev.join("driver")).unwrap_or_default(),
                vendor: read_hex(&dev.join("vendor")).unwrap_or(0),
                device: read_hex(&dev.join("device")).unwrap_or(0),
                status: Kept::new(dev.join("power/runtime_status")),
                busy_us: Kept::there(dev.join("npu_busy_time_us")),
                clock: Kept::new(dev.join("npu_current_frequency_mhz")),
                mhz: None,
                asleep: false,
                last: None,
                util: None,
                slot: h.slot(&format!("npu.{id}.util")),
                id,
            });
        }
    }

    /// `look`: its clock too.
    pub fn read(&mut self, now_ms: u64, look: bool, h: &mut History) {
        for n in &mut self.list {
            n.asleep = guard::asleep(n.status.word(&mut [0; 64]));
            n.mhz = if look && !n.asleep { n.clock.u64() } else { None };
            n.util = if n.asleep {
                // the counter does not move while it sleeps: its last reading stays the base
                n.last = n.last.map(|(us, _)| (us, now_ms));
                Some(0.0)
            } else if n.last.is_some_and(|(_, at)| now_ms < at + APART_MS) {
                n.util
            } else {
                let was = n.last;
                n.last = n.busy_us.as_mut().and_then(Kept::u64).map(|us| (us, now_ms));
                was.zip(n.last).map(|((a, from), (b, _))| {
                    r1((b.saturating_sub(a) as f64 / ((now_ms - from) as f64 * 10.0)).min(100.0))
                })
            };
            if let Some(u) = n.util {
                h.set(n.slot, u as f32);
            }
        }
    }

    pub fn json(&self) -> Value {
        self.list
            .iter()
            .map(|n| {
                json!({
                    "id": n.id, "driver": n.driver, "vendor": format!("{:04x}", n.vendor), "device": format!("{:04x}", n.device),
                    "state": if n.asleep { "asleep" } else { "awake" }, "util": n.util,
                    "freqMHz": n.mhz,
                })
            })
            .collect()
    }
}
