// GPUs: every DRM card (Intel i915/xe, AMD amdgpu, NVIDIA through NVML, anything else listed with what sysfs says), each behind the
// guard (guard.rs). Ported in part from btop 1.4.8 src/linux/btop_collect.cpp (Gpu::Nvml, Gpu::Intel, Gpu::Asysfs). Apache-2.0, see
// NOTICE. Nothing is baked for a machine: cards, their nodes, their names (hwdata's pci.ids) and what each can report are found at
// run time. What each process has of a card is gpuprocs.rs.
use crate::guard;
use crate::history::{Drawn, History};
use crate::nvml::{Child, Reading};
use crate::power::Energy;
use crate::roots::Roots;
use crate::util::{link_name, list_dir, read_hex, read_trim, Kept, APART_MS};
use serde_json::{json, Value};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::path::PathBuf;

/// What a card is: the same from one listing to the next while it stays.
#[derive(Clone, Debug, PartialEq)]
struct Card {
    id: String,   // "card1"
    pci: String,  // "0000:00:02.0"
    dev: PathBuf, // canonical device dir
    vendor: u32,
    device: u32,
    driver: String,
    boot_vga: bool,
    separate: bool,
}

pub struct Gpu {
    card: Card,
    name: String,
    /// /dev/dri/card1, /dev/dri/renderD128, /dev/nvidia0
    pub nodes: Vec<String>,
    status: Kept,
    control: Kept,
    /// Its connectors' `status` and `enabled` (class/drm/card1-eDP-1/...).
    connectors: Vec<[Kept; 2]>,
    meter: Meter,
    watch: guard::Watch,
    /// This beat's: the kernel's word on its sleep and on its runtime PM, whether it drives a display, who uses it, whether it is read.
    runtime: Option<String>,
    pm: Option<String>,
    display: bool,
    users: Vec<String>,
    read: bool,
    figures: Reading,
    /// Whether its fdinfo ever attributed busy time (i915 under GuC leaves it at 0: then "—", never 0 %).
    attributes: Option<bool>,
    slots: [Option<usize>; 6],
}

impl Gpu {
    pub fn id(&self) -> &str {
        &self.card.id
    }

    /// Read this beat, by a driver that tells each client's share.
    pub fn has_fdinfo(&self) -> bool {
        self.read && self.card.vendor != NVIDIA
    }

    /// Graphics in the processor: its memory is the machine's, so a client's system memory is what it has of it.
    pub fn shares_memory(&self) -> bool {
        !self.card.separate
    }

    /// `busy`: what its clients say they used, together. A driver that keeps its engines' time at 0 is found out by the card's own figure.
    pub fn judge(&mut self, busy: f64) {
        if busy > 0.0 {
            self.attributes = Some(true);
        } else if self.figures.util.is_some_and(|u| u > 5.0) {
            self.attributes.get_or_insert(false);
        }
    }
}

/// Where a card's figures come from.
enum Meter {
    Nvidia,
    Amd(Box<Amd>),
    /// `pmu`: opened by the first beat that reads the card, None until then; Some(None) where there is none to open.
    Intel {
        pmu: Option<Option<Pmu>>,
        clock: Option<Kept>,
        uncore: Option<Energy>,
    },
    None,
}

struct Amd {
    busy: Kept,
    vram_used: Kept,
    vram_total: Kept,
    temp: Option<Kept>,
    watts: Option<Kept>,
    watts_max: Option<Kept>,
    clock: Option<Kept>,
    mem_clock: Option<Kept>,
    fan: Option<Kept>,
}

/// ltopd's hold on NVIDIA's cards: the NVML process live; in a fixture, the fake card nodes held open (DIR/dev/nvidia*: what NVML's
/// init opens), so a test can count what a let-go leaves open.
pub enum NvHandle {
    Live(Child),
    Fake(#[allow(dead_code)] Vec<std::fs::File>),
}

#[derive(Default)]
pub struct Gpus {
    pub list: Vec<Gpu>,
    nvml: Option<NvHandle>,
    nvml_failed_at: Option<u64>,
    /// Whether ltop is open (some client said so): the watch rule's input (guard.rs).
    pub open: bool,
    pub watch_cfg: guard::WatchCfg,
    /// The sysfs device paths the guard keeps untouched this beat (sensors skip their hwmon).
    pub blocked: Vec<String>,
    /// The nodes of the cards whose holders matter this beat (`wake`).
    pub guarded: Vec<String>,
}

/// Where the system's list of PCI names can be: hwdata's folder or pciutils' own, under every data folder (NixOS has nothing in
/// /usr/share). tools/lib/hardware_names.sh looks in the same places, for the machine file.
fn pci_ids_paths(data_dirs: &str) -> Vec<PathBuf> {
    std::iter::once("/usr/share")
        .chain(data_dirs.split(':').filter(|d| !d.is_empty() && *d != "/usr/share"))
        .chain(std::iter::once("/run/current-system/sw/share"))
        .flat_map(|d| [format!("{d}/hwdata/pci.ids"), format!("{d}/misc/pci.ids")])
        .map(PathBuf::from)
        .collect()
}

fn pci_name(r: &Roots, vendor: u32, device: u32) -> Option<String> {
    let text = match r.fake_file("pci.ids") {
        Some(p) => std::fs::read(p).ok()?,
        None => pci_ids_paths(&std::env::var("XDG_DATA_DIRS").unwrap_or_default())
            .iter()
            .find_map(|p| std::fs::read(p).ok())?,
    };
    let text = String::from_utf8_lossy(&text);
    let v = format!("{vendor:04x}  ");
    let d = format!("\t{device:04x}  ");
    let mut in_vendor = false;
    for line in text.lines() {
        if !line.starts_with('\t') && !line.starts_with('#') {
            if in_vendor {
                break;
            }
            in_vendor = line.starts_with(&v);
        } else if in_vendor {
            if let Some(n) = line.strip_prefix(&d) {
                // "GA106M [GeForce RTX 3060 Mobile / Max-Q]" -> the bracketed marketing name.
                return Some(match (n.find('['), n.rfind(']')) {
                    (Some(a), Some(b)) if b > a => n[a + 1..b].to_string(),
                    _ => n.to_string(),
                });
            }
        }
    }
    None
}

/// Is it a card of its own? NVIDIA makes no other kind. Intel's and AMD's in a processor is on the processor's own bus 00, or (AMD,
/// newer) shares its device with parts of the processor, whose maker is AMD the processor maker (1022). The machine file has it by the
/// same rule (tools/lib/machine.py). Not by `boot_vga`: that is a desktop's card too, and a laptop's when its panel hangs on it.
fn separate(r: &Roots, pci: &str, vendor: u32) -> bool {
    let all = r.sys_path("bus/pci/devices");
    let device = pci.split('.').next().unwrap_or(pci);
    match vendor {
        NVIDIA => true,
        AMD | INTEL => {
            pci.split(':').nth(1) != Some("00")
                && !list_dir(&all)
                    .iter()
                    .any(|f| f.starts_with(device) && read_hex(&all.join(f).join("vendor")) == Some(0x1022))
        }
        _ => false,
    }
}

fn enumerate(r: &Roots) -> Vec<Card> {
    let drm = r.sys_path("class/drm");
    list_dir(&drm)
        .into_iter()
        .filter(|e| e.strip_prefix("card").is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit())))
        .filter_map(|id| {
            let dev = std::fs::canonicalize(drm.join(&id).join("device")).ok()?;
            let pci = dev.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
            let vendor = read_hex(&dev.join("vendor")).unwrap_or(0);
            Some(Card {
                separate: separate(r, &pci, vendor),
                pci,
                vendor,
                device: read_hex(&dev.join("device")).unwrap_or(0),
                driver: link_name(&dev.join("driver")).unwrap_or_default(),
                boot_vga: read_trim(&dev.join("boot_vga")).as_deref() == Some("1"),
                dev,
                id,
            })
        })
        .collect()
}

impl Card {
    fn nodes(&self, r: &Roots) -> Vec<String> {
        let mut nodes = vec![format!("/dev/dri/{}", self.id)];
        nodes.extend(
            list_dir(&self.dev.join("drm"))
                .iter()
                .filter(|n| n.starts_with("renderD"))
                .map(|n| format!("/dev/dri/{n}")),
        );
        if self.vendor == NVIDIA {
            let info =
                read_trim(&r.proc_path(&format!("driver/nvidia/gpus/{}/information", self.pci))).unwrap_or_default();
            let minor = info
                .lines()
                .find(|l| l.starts_with("Device Minor"))
                .and_then(|l| l.split(':').nth(1)?.trim().parse::<u32>().ok());
            nodes.extend(minor.map(|m| format!("/dev/nvidia{m}")));
        }
        nodes
    }

    fn connectors(&self, r: &Roots) -> Vec<[Kept; 2]> {
        let drm = r.sys_path("class/drm");
        let own = format!("{}-", self.id);
        list_dir(&drm)
            .iter()
            .filter(|n| n.starts_with(&own))
            .map(|n| ["status", "enabled"].map(|f| Kept::new(drm.join(n).join(f))))
            .collect()
    }

    fn meter(&self, r: &Roots) -> Meter {
        match self.vendor {
            NVIDIA => Meter::Nvidia,
            AMD => {
                let f = |n: &str| Kept::new(self.dev.join(n));
                let hwmon = list_dir(&self.dev.join("hwmon")).first().map(|h| self.dev.join("hwmon").join(h));
                let h = |n: &str| hwmon.as_ref().and_then(|d| Kept::there(d.join(n)));
                Meter::Amd(Box::new(Amd {
                    busy: f("gpu_busy_percent"),
                    vram_used: f("mem_info_vram_used"),
                    vram_total: f("mem_info_vram_total"),
                    temp: h("temp1_input"),
                    watts: h("power1_average").or_else(|| h("power1_input")),
                    watts_max: h("power1_cap"),
                    clock: h("freq1_input"),
                    mem_clock: h("freq2_input"),
                    fan: h("fan1_input"),
                }))
            }
            INTEL => {
                let gt = r.sys_path(&format!("class/drm/{}", self.id));
                // The power of the graphics in the processor: RAPL's "uncore" domain.
                let pc = r.sys_path("class/powercap");
                let uncore = list_dir(&pc)
                    .into_iter()
                    .filter(|d| !self.separate && d.starts_with("intel-rapl:0:"))
                    .find(|d| read_trim(&pc.join(d).join("name")).as_deref() == Some("uncore"));
                Meter::Intel {
                    pmu: None,
                    clock: Kept::there(gt.join("gt_act_freq_mhz"))
                        .or_else(|| Kept::there(gt.join("gt/gt0/rps_act_freq_mhz"))),
                    uncore: uncore.map(|d| Energy::new(pc.join(d))),
                }
            }
            _ => Meter::None,
        }
    }
}

impl Amd {
    fn read(&mut self, more: bool) -> Reading {
        let hw = |k: &mut Option<Kept>| k.as_mut().and_then(Kept::u64);
        let mut f = Reading {
            util: self.busy.u64().map(|v| v.min(100) as f64),
            vram_used: self.vram_used.u64(),
            vram_total: self.vram_total.u64(),
            temp: hw(&mut self.temp).map(|v| (v / 1000) as u32),
            ..Reading::default()
        };
        if more {
            f.watts = hw(&mut self.watts).map(|v| v as f64 / 1e6);
            f.watts_max = hw(&mut self.watts_max).map(|v| v as f64 / 1e6);
            f.clock = hw(&mut self.clock).map(|v| (v / 1_000_000) as u32);
            f.mem_clock = hw(&mut self.mem_clock).map(|v| (v / 1_000_000) as u32);
            f.fan = hw(&mut self.fan).map(|v| v as u32);
        }
        f
    }
}

// ---- perf events (Intel engine busy) -------------------------------------------------------------------------------------------------

/// How long each of a card's engines was busy, by the kernel's own counters (i915's PMU, as btop and intel_gpu_top read them): opened as
/// ONE group, so a beat is one read.
pub struct Pmu {
    /// The group's leader first.
    fds: Vec<OwnedFd>,
    last: Vec<u64>, // ns
    read_ms: u64,
    busy: Option<f64>,
}

const GROUP_MAX: usize = 32;

impl Pmu {
    /// The counters `configs` of the PMU `ty`, on `cpu`.
    pub fn open(ty: u32, configs: &[u64], cpu: i32) -> Option<Pmu> {
        let mut fds: Vec<OwnedFd> = Vec::new();
        for config in configs.iter().take(GROUP_MAX) {
            // perf_event_attr, PERF_ATTR_SIZE_VER0 (64 bytes): type, size, config, read_format = PERF_FORMAT_GROUP; everything else 0
            // (counting, enabled).
            let mut attr = [0u8; 64];
            attr[0..4].copy_from_slice(&ty.to_ne_bytes());
            attr[4..8].copy_from_slice(&64u32.to_ne_bytes());
            attr[8..16].copy_from_slice(&config.to_ne_bytes());
            attr[32..40].copy_from_slice(&8u64.to_ne_bytes());
            let group = fds.first().map_or(-1, |f| f.as_raw_fd());
            let fd = unsafe {
                libc::syscall(
                    libc::SYS_perf_event_open,
                    attr.as_ptr(),
                    -1i32,
                    cpu,
                    group,
                    8u64, /* PERF_FLAG_FD_CLOEXEC */
                )
            };
            if fd >= 0 {
                fds.push(unsafe { OwnedFd::from_raw_fd(fd as i32) });
            }
        }
        (!fds.is_empty()).then_some(Pmu { fds, last: Vec::new(), read_ms: 0, busy: None })
    }

    /// The counters now.
    pub fn counts(&self) -> Option<Vec<u64>> {
        let mut v = [0u64; 1 + GROUP_MAX]; // how many, then each
        let want = (1 + self.fds.len()) * 8;
        let n = unsafe { libc::read(self.fds[0].as_raw_fd(), v.as_mut_ptr() as *mut libc::c_void, want) };
        (n == want as isize).then(|| v[1..=self.fds.len()].to_vec())
    }

    /// The busiest engine's share of the time since the last reading, %.
    fn busiest(&mut self, now_ms: u64) -> Option<f64> {
        let ms = now_ms.saturating_sub(self.read_ms);
        if self.last.is_empty() || ms >= APART_MS {
            let now = self.counts()?;
            let best = now.iter().zip(&self.last).map(|(b, a)| b.saturating_sub(*a)).max();
            self.busy = best.map(|ns| (ns as f64 / (ms as f64 * 1e4)).min(100.0));
            (self.last, self.read_ms) = (now, now_ms);
        }
        self.busy
    }

    fn i915(r: &Roots, card: &Card) -> Option<Pmu> {
        if !r.is_live() || card.driver != "i915" {
            return None;
        }
        let es = r.sys_path("bus/event_source/devices");
        let own = es.join(format!("i915_{}", card.pci.replace(':', "_")));
        // (a card of its own has its address in the name)
        let dir = if own.exists() { own } else { es.join("i915") };
        let ty: u32 = read_trim(&dir.join("type"))?.parse().ok()?;
        let cpu: i32 =
            read_trim(&dir.join("cpumask")).and_then(|c| c.split([',', '-']).next()?.parse().ok()).unwrap_or(0);
        let busy = list_dir(&dir.join("events")).into_iter().filter(|e| e.ends_with("-busy")).filter_map(|e| {
            let cfg = read_trim(&dir.join("events").join(e))?;
            let hex = cfg.split(',').find_map(|kv| kv.strip_prefix("config="))?;
            u64::from_str_radix(hex.trim_start_matches("0x"), 16).ok()
        });
        Pmu::open(ty, &busy.collect::<Vec<_>>(), cpu)
    }
}

impl Gpus {
    /// Which cards there are (one leaves the bus in a MUX's Integrated mode and comes back in Hybrid). One that stays keeps its state.
    pub fn lay_out(&mut self, r: &Roots, h: &mut History) {
        let mut old = std::mem::take(&mut self.list);
        for card in enumerate(r) {
            let (nodes, connectors) = (card.nodes(r), card.connectors(r));
            let g = match old.iter().position(|g| g.card == card) {
                Some(i) => Gpu { nodes, connectors, ..old.swap_remove(i) },
                None => Gpu {
                    name: pci_name(r, card.vendor, card.device)
                        .unwrap_or_else(|| format!("GPU ({:04x}:{:04x})", card.vendor, card.device)),
                    nodes,
                    status: Kept::new(card.dev.join("power/runtime_status")),
                    control: Kept::new(card.dev.join("power/control")),
                    connectors,
                    meter: card.meter(r),
                    watch: guard::Watch::default(),
                    runtime: None,
                    pm: None,
                    display: false,
                    users: Vec::new(),
                    read: false,
                    figures: Reading::default(),
                    attributes: None,
                    slots: [None; 6],
                    card,
                },
            };
            self.list.push(g);
        }
        for slot in old.iter().flat_map(|g| g.slots).flatten() {
            h.release(slot);
        }
    }

    /// The guard's first look at every card: whether it sleeps. Says whether who holds them matters this beat (an awake card that
    /// drives no display, and that would be read if somebody used it).
    pub fn wake(&mut self, whole: u64, now_ms: u64) -> bool {
        self.guarded.clear();
        for g in &mut self.list {
            g.runtime = g.status.word(&mut [0; 64]).map(String::from);
            g.pm = None;
            if guard::asleep(g.runtime.as_deref()) {
                g.display = false;
                continue;
            }
            g.pm = g.control.word(&mut [0; 64]).map(String::from);
            // A connector that says `connected` with no CRTC on it drives nothing: NVIDIA's driver (620) keeps a pulled HDMI
            // `connected` (Panorama), which would make a headless dGPU look sleepless for ever. Its `enabled` says so; the boot GPU's own
            // word is taken as it is (a closed lid's panel is still that GPU's), and asked now and then: it is awake for its display.
            let boot = g.card.boot_vga;
            if !boot || !g.display || whole % 10 == 0 {
                g.display = g.connectors.iter_mut().any(|[status, enabled]| {
                    status.word(&mut [0; 64]) == Some("connected")
                        && (boot || enabled.word(&mut [0; 64]) != Some("disabled"))
                });
            }
            let sure = guard::may_read(g.runtime.as_deref(), g.pm.as_deref(), g.display, false);
            if !sure && g.watch.wants(&self.watch_cfg, now_ms, self.open) {
                self.guarded.extend(g.nodes.iter().cloned());
            }
        }
        !self.guarded.is_empty()
    }

    /// One beat. `holders`: who holds which node (gpuprocs.rs), where `wake` asked for it or somebody looks at the processes. `look`: the
    /// figures no history needs too; `procs`: NVIDIA's processes too.
    #[allow(clippy::too_many_arguments)]
    pub fn read(
        &mut self,
        r: &Roots,
        whole: u64,
        now_ms: u64,
        holders: &Holders,
        look: bool,
        procs: bool,
        drawn: &Drawn,
        h: &mut History,
    ) {
        self.blocked.clear();
        for g in &mut self.list {
            let (status, control) = (g.runtime.as_deref(), g.pm.as_deref());
            g.users = guard::holders(holders, &g.nodes, guard::ignored());
            let may = guard::may_read(status, control, g.display, !g.users.is_empty());
            let sleepless = guard::sleepless(status, control, g.display);
            g.read = g.watch.decide(&self.watch_cfg, now_ms, self.open, status, may, sleepless);
            if !g.read {
                self.blocked.push(g.card.dev.to_string_lossy().into_owned());
                g.figures = Reading::default();
                if let Meter::Intel { pmu, .. } = &mut g.meter {
                    *pmu = None;
                }
            }
        }
        self.hold_nvml(r, whole);
        let (watts, clock) = (drawn.has("gpu.watts"), drawn.has("gpu.clock"));
        let more = look || watts || clock;
        for g in self.list.iter_mut().filter(|g| g.read) {
            g.figures = match &mut g.meter {
                Meter::Nvidia => match self.nvml.as_mut() {
                    Some(NvHandle::Live(n)) => n.read(&g.card.pci, more, procs),
                    Some(NvHandle::Fake(_)) => {
                        r.fake_file(&format!("nvml-{}.json", g.card.pci)).and_then(|f| fake_nvml(&f))
                    }
                    None => None,
                }
                .unwrap_or_default(),
                Meter::Amd(a) => a.read(more),
                Meter::Intel { pmu, clock, uncore } => {
                    let pmu = pmu.get_or_insert_with(|| Pmu::i915(r, &g.card));
                    let mut f = Reading { util: pmu.as_mut().and_then(|p| p.busiest(now_ms)), ..Reading::default() };
                    if more {
                        f.clock = clock.as_mut().and_then(Kept::u64).map(|v| v as u32);
                        f.watts = uncore.as_mut().and_then(|e| {
                            e.read(now_ms);
                            e.watts()
                        });
                    }
                    f
                }
                Meter::None => Reading::default(),
            };
            let f = &g.figures;
            if let Some(n) = &f.name {
                g.name = n.clone();
            }
            g.watch.sample(&self.watch_cfg, now_ms, f.util);
            let vram =
                f.vram_used.zip(f.vram_total).filter(|(_, of)| *of > 0).map(|(v, of)| v as f64 * 100.0 / of as f64);
            let row = [
                ("util", f.util),
                ("vram", vram),
                ("memutil", f.mem_util.map(f64::from)),
                ("temp", f.temp.map(f64::from)),
                ("watts", f.watts.filter(|_| watts)),
                ("clock", f.clock.filter(|_| clock).map(f64::from)),
            ];
            for ((name, v), slot) in row.into_iter().zip(&mut g.slots) {
                if let Some(v) = v {
                    let slot = *slot.get_or_insert_with(|| h.slot(&format!("gpu.{}.{name}", g.card.id)));
                    h.set(slot, v as f32);
                }
            }
        }
    }

    /// The energy counters of the cards that are read (`power::Energy`).
    pub fn warm(&mut self, now_ms: u64) {
        for g in self.list.iter_mut().filter(|g| g.read) {
            if let Meter::Intel { uncore: Some(e), .. } = &mut g.meter {
                e.read(now_ms);
            }
        }
    }

    /// Whether a card's clients tell their share (`Gpu::judge`).
    pub fn attributes(&self, id: &str) -> Option<bool> {
        self.list.iter().find(|g| g.card.id == id)?.attributes
    }

    /// NVML's word on the processes: (pid, busy %, bytes).
    pub fn nvml_procs(&self) -> impl Iterator<Item = (u32, Option<u32>, Option<u64>)> + '_ {
        self.list.iter().flat_map(|g| g.figures.procs.iter().copied())
    }

    /// NVML opens every NVIDIA card: only while all of them are to be read. Letting go ends its process.
    fn hold_nvml(&mut self, r: &Roots, whole: u64) {
        if self.nvml.as_ref().is_some_and(|h| matches!(h, NvHandle::Live(c) if !c.alive())) {
            self.nvml = None;
            self.nvml_failed_at = Some(whole);
        }
        let mut nv = self.list.iter().filter(|g| g.card.vendor == NVIDIA).peekable();
        if nv.peek().is_none() || !nv.all(|g| g.read) {
            if !cfg!(feature = "arm-keepnvml") {
                self.nvml = None;
            }
        } else if self.nvml.is_none() && self.nvml_failed_at.is_none_or(|t| whole >= t + 30) {
            self.nvml =
                if r.is_live() { Child::spawn().map(NvHandle::Live) } else { Some(NvHandle::Fake(self.fake_nodes(r))) };
            if self.nvml.is_none() {
                self.nvml_failed_at = Some(whole);
            }
        }
    }

    /// A fixture's stand-in for NVML's opens: every NVIDIA card's /dev/nvidia* node under the fixture's dev, held open.
    fn fake_nodes(&self, r: &Roots) -> Vec<std::fs::File> {
        let nodes = self.list.iter().flat_map(|g| &g.nodes).filter(|n| n.starts_with("/dev/nvidia"));
        nodes.filter_map(|n| std::fs::File::open(r.map_abs(n)).ok()).collect()
    }

    pub fn json(&self) -> Value {
        self.list
            .iter()
            .map(|g| {
                let c = &g.card;
                let vendor = match c.vendor {
                    INTEL => "intel",
                    AMD => "amd",
                    NVIDIA => "nvidia",
                    _ => "other",
                };
                let state = if guard::asleep(g.runtime.as_deref()) { "asleep" } else if g.read { "read" } else { "idle" };
                let mut o = json!({
                    "id": c.id, "pci": c.pci, "vendor": vendor, "driver": c.driver, "name": g.name, "separate": c.separate,
                    "display": g.display, "state": state, "runtime": g.runtime, "users": g.users,
                });
                if g.read {
                    o.as_object_mut().unwrap().extend(g.figures.figures());
                }
                o
            })
            .collect()
    }
}

/// A fixture's NVML answer (fake/nvml-<pci>.json): the Reading's fields by name.
fn fake_nvml(p: &std::path::Path) -> Option<Reading> {
    Reading::from_json(&serde_json::from_str(&std::fs::read_to_string(p).ok()?).ok()?)
}

/// Node -> the names of the processes that hold it.
pub type Holders = std::collections::HashMap<String, Vec<String>>;

const INTEL: u32 = 0x8086;
const AMD: u32 = 0x1002;
const NVIDIA: u32 = 0x10de;

#[cfg(test)]
mod tests {
    #[test]
    fn pci_ids_places() {
        let p: Vec<String> = super::pci_ids_paths("/usr/local/share::/usr/share:/nix/share")
            .iter()
            .map(|p| p.display().to_string())
            .collect();
        let dirs = ["/usr/share", "/usr/local/share", "/nix/share", "/run/current-system/sw/share"];
        let want: Vec<String> =
            dirs.iter().flat_map(|d| [format!("{d}/hwdata/pci.ids"), format!("{d}/misc/pci.ids")]).collect();
        assert_eq!(p, want);
    }
}
