// THE dGPU GUARD: ltopd never wakes a GPU and never keeps one awake.
//
// A card whose PCI device is runtime-suspended is never touched: nothing under it is read, no NVML, no fdinfo
// of its nodes, no hwmon on it (an amdgpu sysfs or hwmon read can resume the card; NVML opens every NVIDIA card).
// A card that is awake is read only when reading cannot be what keeps it awake: it drives a display (it never
// sleeps then), its runtime PM is off (`control` on), it has no runtime PM at all, or something other than the
// session's plumbing and ltopd itself has it open -- silicon's rule (CardwireParse.lsofHolders), one case table
// for both: tools/dev/ltop_gpu_guard_cases.json. The `runtime_status` read itself is the PCI core's and wakes
// nothing.
use std::collections::HashMap;

/// silicon's IGNORED_HOLDERS (modules/silicon/data/CardwireParse.js) plus ltopd: the daemons, the session's
/// plumbing, the watchers. Matched on the lowercased kernel comm, the WHOLE name.
pub const IGNORED: &[&str] = &[
    "cardwired",
    "nvidia-persiste",
    "nvidia-persistenced",
    "hyprland",
    "xwayland",
    "xorg",
    "systemd",
    "systemd-logind",
    "btop",
    "nvidia-smi",
    "quickshell",
    "ltopd",
];

/// Who uses the card: the comms holding ITS nodes, minus `ignored`; /dev/nvidiactl never counts. Sorted, unique.
pub fn holders(devices: &HashMap<String, Vec<String>>, nodes: &[String], ignored: &[&str]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for n in nodes {
        if n.is_empty() || n == "/dev/nvidiactl" {
            continue;
        }
        for name in devices.get(n).map(|v| v.as_slice()).unwrap_or(&[]) {
            let low = name.to_lowercase();
            if ignored.iter().any(|i| *i == low) || out.contains(name) {
                continue;
            }
            out.push(name.clone());
        }
    }
    out.sort();
    out
}

/// The ignored list in force (an ARM build counts the plumbing as users).
pub fn ignored() -> &'static [&'static str] {
    if cfg!(feature = "arm-plumbing") {
        &["ltopd"]
    } else {
        IGNORED
    }
}

/// May the card be read this beat?
pub fn may_read(status: Option<&str>, control: Option<&str>, display: bool, has_users: bool) -> bool {
    if cfg!(feature = "arm-pollasleep") {
        return true;
    }
    match status {
        None => true,
        Some(s) if s.starts_with("suspend") => false,
        Some(_) => display || control == Some("on") || has_users,
    }
}

pub fn asleep(status: Option<&str>) -> bool {
    status.is_some_and(|s| s.starts_with("suspend"))
}

/// The card cannot sleep whatever ltopd does: no runtime PM, runtime PM off, or it drives a display (the MUX's
/// dGPU-only mode: the NVIDIA card drives the panel). Such a card is read whenever the guard allows, open or not.
pub fn sleepless(status: Option<&str>, control: Option<&str>, display: bool) -> bool {
    status.is_none() || control == Some("on") || display
}

/// THE WATCH RULE (the user's, 2026-12-19): the guard says when a card MAY be read; this says when it IS, from
/// whether ltop is open. Open: whenever the guard allows. Closed: ltopd lets go of the card at once (nothing read,
/// NVML's process ended: every fd on the card's nodes closed) unless its utilisation averaged at least `busy_pct`
/// over the last `window_ms` -- then it keeps watching while that holds and lets go the first beat it does not.
/// Let go, only `power/runtime_status` is read (the PCI core's: it wakes nothing); watching starts again once the
/// card has stayed awake `resume_ms` without ltopd (counted from the wake or the let-go, the later) and the guard
/// allows (another real holder). A card that cannot sleep (`sleepless`) is not let go: it never sleeps anyway.
/// Parameters: config/ltop.jsonc `gpuWatch`, sent by the shell (`{"cmd":"gpuWatch",...}`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WatchCfg {
    pub busy_pct: f64,
    pub window_ms: u64,
    pub resume_ms: u64,
}

impl Default for WatchCfg {
    fn default() -> Self {
        WatchCfg { busy_pct: 30.0, window_ms: 60_000, resume_ms: 10_000 }
    }
}

impl WatchCfg {
    /// From a client's numbers, clamped to the spec's ranges (modules/common/config/specs/ltop.js `gpuWatch`); a
    /// number not given keeps its default.
    pub fn clamped(busy_pct: Option<f64>, window_s: Option<f64>, resume_s: Option<f64>) -> Self {
        let d = WatchCfg::default();
        let fin = |v: Option<f64>| v.filter(|x| x.is_finite());
        WatchCfg {
            busy_pct: fin(busy_pct).map_or(d.busy_pct, |v| v.clamp(0.0, 100.0)),
            window_ms: fin(window_s).map_or(d.window_ms, |v| (v.clamp(5.0, 600.0) * 1000.0) as u64),
            resume_ms: fin(resume_s).map_or(d.resume_ms, |v| (v.clamp(1.0, 600.0) * 1000.0) as u64),
        }
    }
}

/// One card's watch state (pure: the beat's facts in, read or not out).
#[derive(Default, Debug, Clone)]
pub struct Watch {
    pub reading: bool,
    /// The closed-state judgement waits until here: a resume while closed watches one whole window first (a
    /// window of one beat would judge a bursty job by a single sample).
    grace_until: u64,
    /// Awake without ltopd since (the later of the wake and the let-go).
    awake_since: Option<u64>,
    /// (ms, util %) while reading, the last window's.
    samples: std::collections::VecDeque<(u64, f64)>,
}

impl Watch {
    /// Decide this beat. `verdict`: the guard's `may_read`; `sleepless`: see there.
    pub fn decide(
        &mut self,
        cfg: &WatchCfg,
        now: u64,
        open: bool,
        status: Option<&str>,
        verdict: bool,
        sleepless: bool,
    ) -> bool {
        if status == Some("active") {
            self.awake_since.get_or_insert(now);
        } else {
            self.awake_since = None;
        }
        let read = verdict && (sleepless || self.wants(cfg, now, open));
        if read && !self.reading {
            self.samples.clear();
            self.grace_until = if open { 0 } else { now + cfg.window_ms };
        }
        if open {
            self.grace_until = 0;
        }
        if !read && self.reading && status == Some("active") {
            // Let go: the resume clock starts now (the card must stay awake for something else).
            self.awake_since = Some(now);
        }
        self.reading = read;
        read
    }

    /// Whether a card the guard allows is read: always with ltop open; closed, one that is watched while it is busy, and one let go
    /// once it has stayed awake without ltopd.
    pub fn wants(&self, cfg: &WatchCfg, now: u64, open: bool) -> bool {
        open || if self.reading {
            now < self.grace_until || self.average(cfg, now) >= cfg.busy_pct
        } else {
            self.awake_since.is_some_and(|a| now >= a + cfg.resume_ms)
        }
    }

    /// The reading this beat gave (only while reading).
    pub fn sample(&mut self, cfg: &WatchCfg, now: u64, util: Option<f64>) {
        if let (true, Some(u)) = (self.reading, util) {
            self.samples.push_back((now, u));
        }
        while self.samples.front().is_some_and(|(t, _)| *t + cfg.window_ms <= now) {
            self.samples.pop_front();
        }
    }

    /// The mean utilisation over the last window (0 with nothing seen: nothing seen is not busy).
    pub fn average(&self, cfg: &WatchCfg, now: u64) -> f64 {
        let v: Vec<f64> = self.samples.iter().filter(|(t, _)| *t + cfg.window_ms > now).map(|(_, u)| *u).collect();
        if v.is_empty() {
            0.0
        } else {
            v.iter().sum::<f64>() / v.len() as f64
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn table() -> Value {
        let p = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tools/dev/ltop_gpu_guard_cases.json");
        serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap()
    }

    fn strs(v: &Value) -> Vec<String> {
        v.as_array().unwrap().iter().map(|x| x.as_str().unwrap().to_string()).collect()
    }

    #[test]
    fn holder_cases() {
        let t = table();
        let mut bad = Vec::new();
        for c in t["holders"].as_array().unwrap() {
            let mut devices = HashMap::new();
            for (k, v) in c["devices"].as_object().unwrap() {
                devices.insert(k.clone(), strs(v));
            }
            let got = holders(&devices, &strs(&c["nodes"]), ignored());
            if got != strs(&c["expect"]) {
                bad.push(format!("{}: got {:?}", c["name"], got));
            }
        }
        assert!(bad.is_empty(), "{bad:#?}");
    }

    /// The watch rule's table: each case is a run of beats (1 s apart unless `ms` says) with the facts of each
    /// beat and what must be read; `cfg` overrides the defaults.
    #[test]
    fn watch_cases() {
        let t = table();
        let mut bad = Vec::new();
        for c in t["watch"].as_array().unwrap() {
            let cf = &c["cfg"];
            let cfg = WatchCfg::clamped(cf["busyPct"].as_f64(), cf["windowS"].as_f64(), cf["resumeS"].as_f64());
            let mut w = Watch::default();
            let mut now = 0u64;
            for (i, b) in c["beats"].as_array().unwrap().iter().enumerate() {
                let reps = b["n"].as_u64().unwrap_or(1);
                for k in 0..reps {
                    now += b["ms"].as_u64().unwrap_or(1000);
                    let status = b["status"].as_str().or(Some("active"));
                    let got = w.decide(
                        &cfg,
                        now,
                        b["open"].as_bool().unwrap_or(false),
                        status,
                        b["verdict"].as_bool().unwrap_or(true),
                        b["sleepless"].as_bool().unwrap_or(false),
                    );
                    w.sample(&cfg, now, b["util"].as_f64());
                    // `read` is judged on every repetition, `last` on the last one only.
                    let want = b["read"].as_bool().or(if k + 1 == reps { b["last"].as_bool() } else { None });
                    if let Some(want) = want {
                        if got != want {
                            bad.push(format!("{} beat {i}.{k} (t={now}): read {got}", c["name"]));
                        }
                    }
                }
            }
        }
        assert!(bad.is_empty(), "{bad:#?}");
    }

    #[test]
    fn watch_cfg_is_clamped_to_the_spec() {
        let c = WatchCfg::clamped(Some(150.0), Some(1.0), Some(9999.0));
        assert_eq!(c, WatchCfg { busy_pct: 100.0, window_ms: 5000, resume_ms: 600_000 });
        assert_eq!(WatchCfg::clamped(None, None, None), WatchCfg::default());
        assert_eq!(WatchCfg::clamped(Some(f64::NAN), Some(30.0), None).window_ms, 30_000);
    }

    #[test]
    fn read_cases() {
        let t = table();
        let mut bad = Vec::new();
        for c in t["read"].as_array().unwrap() {
            let got = may_read(
                c["status"].as_str(),
                c["control"].as_str(),
                c["display"].as_bool().unwrap(),
                !c["holders"].as_array().unwrap().is_empty(),
            );
            if got != c["expect"].as_bool().unwrap() {
                bad.push(c["name"].to_string());
            }
        }
        assert!(bad.is_empty(), "{bad:#?}");
    }
}
