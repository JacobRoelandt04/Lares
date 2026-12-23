// GPUs: every DRM card (Intel i915/xe, AMD amdgpu, NVIDIA through NVML, anything else listed with what sysfs
// says), each behind the guard (guard.rs), and the per-process columns from DRM fdinfo (and NVML's process
// lists for NVIDIA). Ported in part from btop 1.4.8 src/linux/btop_collect.cpp (Gpu::Nvml, Gpu::Intel,
// Gpu::Asysfs). Apache-2.0, see NOTICE. Nothing is baked for a machine: cards, their nodes, their names
// (hwdata's pci.ids) and what each can report are found at run time.
use crate::fdscan::FdScan;
use crate::guard;
use crate::nvml::{Child, Reading};
use crate::roots::Roots;
use crate::util::{link_name, list_dir, read_hex, read_trim, read_u64, r1};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::PathBuf;

#[derive(Clone, Debug)]
pub struct Card {
    pub id: String, // "card1"
    pub pci: String,  // "0000:00:02.0"
    pub dev: PathBuf, // canonical device dir
    pub vendor: u32,
    pub device: u32,
    pub driver: String,
    pub boot_vga: bool,
    pub nodes: Vec<String>, // /dev/dri/card1, /dev/dri/renderD128, /dev/nvidia0
    pub name: String,
    /// Its connectors' status files (class/drm/card1-eDP-1/status ...), listed with the card.
    pub connectors: Vec<PathBuf>,
}

#[derive(Default)]
struct IntelPmu {
    fds: Vec<(String, i32)>, // engine -> perf fd
    old: HashMap<String, u64>,
    old_ms: u64,
}

impl Drop for IntelPmu {
    fn drop(&mut self) {
        for (_, fd) in &self.fds {
            unsafe { libc::close(*fd) };
        }
    }
}

/// ltopd's hold on NVIDIA's cards: the NVML process live; in a fixture, the fake card nodes held open (DIR/dev/
/// nvidia*: what NVML's init opens), so a test can count what a let-go leaves open.
pub enum NvHandle {
    Live(Child),
    Fake(#[allow(dead_code)] Vec<std::fs::File>),
}

#[derive(Default)]
pub struct Gpus {
    cards: Vec<Card>,
    listed_at: Option<u64>,
    nvml: Option<NvHandle>,
    nvml_failed_at: Option<u64>,
    /// Whether ltop is open (some client said so): the watch rule's input (guard.rs).
    pub open: bool,
    pub watch_cfg: guard::WatchCfg,
    watch: HashMap<String, guard::Watch>,
    pmu: HashMap<String, IntelPmu>,
    energy: HashMap<String, (u64, u64)>, // card -> (uJ, ms)
    /// (pid, card, client id, engine) -> counter (ns busy or cycles), and the xe total cycles
    old_eng: HashMap<(u32, String, String, String), (u64, u64)>,
    /// (pid, fd) -> its DRM client id, from the last read: a process's fds that are dups of one client (61 fds, 20
    /// clients here) are not read again once that client has been read this beat (an fdinfo read walks the
    /// client's buffers in the kernel).
    fd_client: HashMap<(u32, String), String>,
    old_ms: u64,
    /// card -> whether its fdinfo ever attributed busy time (i915 under GuC leaves it at 0: then "—", never 0 %)
    attributes: HashMap<String, bool>,
    /// The sysfs device paths the guard keeps untouched this beat (sensors skip their hwmon).
    pub blocked: Vec<String>,
}

/// One process's GPU share, summed over cards: busy % (the busiest engine), memory (VRAM, or the GPU's
/// resident memory on an integrated card).
#[derive(Default, Clone, Debug)]
pub struct ProcGpu {
    pub pct: Option<f64>,
    pub mem: Option<u64>,
}

fn pci_name(r: &Roots, vendor: u32, device: u32) -> Option<String> {
    let p = r.fake_file("pci.ids").unwrap_or_else(|| PathBuf::from("/usr/share/hwdata/pci.ids"));
    let text = std::fs::read(&p).ok()?;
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

fn vendor_word(v: u32) -> &'static str {
    match v {
        0x8086 => "intel",
        0x1002 => "amd",
        0x10de => "nvidia",
        _ => "other",
    }
}

fn enumerate(r: &Roots, prev: &[Card]) -> Vec<Card> {
    let drm = r.sys_path("class/drm");
    let mut out = Vec::new();
    for e in list_dir(&drm) {
        let Some(num) = e.strip_prefix("card") else { continue };
        if num.is_empty() || !num.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let dlink = drm.join(&e).join("device");
        let Ok(dev) = std::fs::canonicalize(&dlink) else { continue };
        let pci = dev.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        let vendor = read_hex(&dev.join("vendor")).unwrap_or(0);
        let device = read_hex(&dev.join("device")).unwrap_or(0);
        let driver = link_name(&dev.join("driver")).unwrap_or_default();
        let boot_vga = read_trim(&dev.join("boot_vga")).as_deref() == Some("1");
        let mut nodes = vec![format!("/dev/dri/{e}")];
        for n in list_dir(&dev.join("drm")) {
            if n.starts_with("renderD") {
                nodes.push(format!("/dev/dri/{n}"));
            }
        }
        if vendor == 0x10de {
            let info = r.proc_path(&format!("driver/nvidia/gpus/{pci}/information"));
            if let Some(m) = read_trim(&info).and_then(|t| {
                t.lines().find(|l| l.starts_with("Device Minor")).and_then(|l| l.split(':').nth(1)?.trim().parse::<u32>().ok())
            }) {
                nodes.push(format!("/dev/nvidia{m}"));
            }
        }
        // pci.ids is 1.4 MB: a card already named keeps its name across the re-enumeration.
        let name = prev
            .iter()
            .find(|c| c.pci == pci && c.vendor == vendor && c.device == device)
            .map(|c| c.name.clone())
            .or_else(|| pci_name(r, vendor, device))
            .unwrap_or_else(|| format!("GPU ({vendor:04x}:{device:04x})"));
        let connectors = list_dir(&drm)
            .into_iter()
            .filter(|n| n.starts_with(&format!("{e}-")))
            .map(|n| drm.join(n).join("status"))
            .collect();
        out.push(Card { id: e, pci, dev, vendor, device, driver, boot_vga, nodes, name, connectors });
    }
    out
}

/// "123 KiB" / "4 MiB" / "123" -> bytes
fn mem_bytes(v: &str) -> u64 {
    let mut it = v.split_ascii_whitespace();
    let n: u64 = it.next().and_then(|x| x.parse().ok()).unwrap_or(0);
    match it.next() {
        Some("KiB") | Some("kB") => n << 10,
        Some("MiB") => n << 20,
        Some("GiB") => n << 30,
        _ => n,
    }
}

// ---- perf events (Intel engine busy) -----------------------------------------------------------------

fn perf_open(ty: u32, config: u64, cpu: i32) -> Option<i32> {
    // perf_event_attr, PERF_ATTR_SIZE_VER8 (136 bytes): type, size, config; everything else 0 (counting, enabled).
    let mut attr = [0u8; 136];
    attr[0..4].copy_from_slice(&ty.to_ne_bytes());
    attr[4..8].copy_from_slice(&136u32.to_ne_bytes());
    attr[8..16].copy_from_slice(&config.to_ne_bytes());
    let fd = unsafe { libc::syscall(libc::SYS_perf_event_open, attr.as_ptr(), -1i32, cpu, -1i32, 8u64 /* PERF_FLAG_FD_CLOEXEC */) };
    if fd < 0 {
        None
    } else {
        Some(fd as i32)
    }
}

fn perf_read(fd: i32) -> Option<u64> {
    let mut v: u64 = 0;
    let n = unsafe { libc::read(fd, &mut v as *mut u64 as *mut libc::c_void, 8) };
    if n == 8 {
        Some(v)
    } else {
        None
    }
}

fn intel_pmu_open(r: &Roots, card: &Card) -> Option<IntelPmu> {
    if !r.is_live() || card.driver != "i915" {
        return None;
    }
    let es = r.sys_path("bus/event_source/devices");
    let name = if card.boot_vga { "i915".to_string() } else { format!("i915_{}", card.pci.replace(':', "_")) };
    let dir = if es.join(&name).exists() { es.join(&name) } else { es.join("i915") };
    let ty: u32 = read_trim(&dir.join("type"))?.parse().ok()?;
    let cpu: i32 = read_trim(&dir.join("cpumask")).and_then(|c| c.split([',', '-']).next()?.parse().ok()).unwrap_or(0);
    let mut pmu = IntelPmu::default();
    for ev in list_dir(&dir.join("events")) {
        let Some(eng) = ev.strip_suffix("-busy") else { continue };
        let cfg = read_trim(&dir.join("events").join(&ev))?;
        let hex = cfg.split(',').find_map(|kv| kv.strip_prefix("config="))?;
        let config = u64::from_str_radix(hex.trim_start_matches("0x"), 16).ok()?;
        if let Some(fd) = perf_open(ty, config, cpu) {
            pmu.fds.push((eng.to_string(), fd));
        }
    }
    if pmu.fds.is_empty() {
        None
    } else {
        Some(pmu)
    }
}

impl Gpus {
    pub fn cards(&self) -> &[Card] {
        &self.cards
    }

    /// List the cards again every 10 beats (a card leaves the bus in a MUX's Integrated mode, comes back in Hybrid).
    pub fn refresh(&mut self, r: &Roots, tick: u64) {
        if self.listed_at.map_or(true, |t| tick >= t + 10) {
            self.cards = enumerate(r, &self.cards);
            self.listed_at = Some(tick);
        }
    }

    /// One beat. `scan` is the fd map (filled by the caller when somebody needs holders or per-process
    /// columns); `want_procs`: fill per-process GPU. Returns (cards json, pid -> ProcGpu).
    pub fn collect(
        &mut self,
        r: &Roots,
        tick: u64,
        now_ms: u64,
        scan: Option<&FdScan>,
        want_procs: bool,
    ) -> (Value, HashMap<u32, ProcGpu>) {
        self.refresh(r, tick);
        let devices = scan.map(|s| s.devices()).unwrap_or_default();
        self.blocked.clear();
        let mut json_cards = Vec::new();
        let mut nv_ok = true;
        let mut any_nv = false;
        for c in &self.cards {
            let status = read_trim(&c.dev.join("power/runtime_status"));
            let control = read_trim(&c.dev.join("power/control"));
            let asleep = guard::asleep(status.as_deref());
            // A connector that says `connected` with no CRTC on it drives nothing: NVIDIA's driver (620) keeps a pulled HDMI
            // `connected` (Panorama), which would make a headless dGPU look sleepless for ever. Its `enabled`
            // says so; the boot GPU's own word is taken as it is (a closed lid's panel is still that GPU's).
            let display = !asleep
                && c.connectors.iter().any(|p| {
                    read_trim(p).as_deref() == Some("connected")
                        && (c.boot_vga || read_trim(&p.with_file_name("enabled")).as_deref() != Some("disabled"))
                });
            let users = guard::holders(&devices, &c.nodes, guard::ignored());
            let verdict = guard::may_read(status.as_deref(), control.as_deref(), display, !users.is_empty());
            let sleepless = guard::sleepless(status.as_deref(), control.as_deref(), display);
            let open = self.open;
            let cfg = self.watch_cfg;
            let ok = self.watch.entry(c.id.clone()).or_default().decide(&cfg, now_ms, open, status.as_deref(), verdict, sleepless);
            let let_go = verdict && !ok;
            if !ok {
                self.blocked.push(c.dev.to_string_lossy().into_owned());
            }
            if c.vendor == 0x10de {
                any_nv = true;
                nv_ok &= ok;
            }
            json_cards.push((c.clone(), ok, asleep, display, users, status, let_go));
        }
        let ids: Vec<String> = self.cards.iter().map(|c| c.id.clone()).collect();
        self.watch.retain(|k, _| ids.contains(k));
        // NVML opens every NVIDIA card: only while all of them are to be read. Letting go ends its process.
        if self.nvml.as_ref().is_some_and(|h| matches!(h, NvHandle::Live(c) if !c.alive())) {
            self.nvml = None;
            self.nvml_failed_at = Some(tick);
        }
        if !(any_nv && nv_ok) {
            if !cfg!(feature = "arm-keepnvml") {
                self.nvml = None;
            }
        } else if self.nvml.is_none() && self.nvml_failed_at.map_or(true, |t| tick >= t + 30) {
            self.nvml = if r.is_live() {
                Child::spawn().map(NvHandle::Live)
            } else {
                Some(NvHandle::Fake(fake_nodes(r, &self.cards)))
            };
            if self.nvml.is_none() {
                self.nvml_failed_at = Some(tick);
            }
        }
        let dt = now_ms.saturating_sub(self.old_ms);
        // Counters seen this beat (a process or client that went is forgotten with it).
        let mut next_eng: HashMap<(u32, String, String, String), (u64, u64)> = HashMap::new();
        let mut next_fd_client: HashMap<(u32, String), String> = HashMap::new();
        let mut out = Vec::new();
        let mut procs: HashMap<u32, ProcGpu> = HashMap::new();
        for (c, ok, asleep, display, users, status, let_go) in json_cards {
            let mut j = json!({
                "id": c.id, "pci": c.pci, "vendor": vendor_word(c.vendor), "driver": c.driver,
                "name": c.name, "bootVga": c.boot_vga, "display": display,
                "state": if asleep { "asleep" } else if ok { "read" } else { "idle" },
                "runtime": status, "users": users,
            });
            if let_go {
                j["letGo"] = json!(true);
            }
            if !ok {
                self.pmu.remove(&c.id);
                self.energy.remove(&c.id);
                out.push(j);
                continue;
            }
            let o = j.as_object_mut().unwrap();
            match c.vendor {
                0x10de => {
                    let rd: Option<Reading> = match self.nvml.as_mut() {
                        Some(NvHandle::Live(n)) => n.read(&c.pci, want_procs),
                        Some(NvHandle::Fake(_)) => r.fake_file(&format!("nvml-{}.json", c.pci)).and_then(|f| fake_nvml(&f)),
                        None => None,
                    };
                    if let Some(rd) = rd {
                        if let Some(n) = rd.name {
                            o.insert("name".into(), json!(n));
                        }
                        o.insert("util".into(), json!(rd.util));
                        o.insert("memUtil".into(), json!(rd.mem_util));
                        o.insert("vramUsed".into(), json!(rd.vram_used));
                        o.insert("vramTotal".into(), json!(rd.vram_total));
                        o.insert("tempC".into(), json!(rd.temp));
                        o.insert("watts".into(), json!(rd.watts.map(r1)));
                        o.insert("wattsMax".into(), json!(rd.watts_max.map(r1)));
                        o.insert("clockMHz".into(), json!(rd.clock));
                        o.insert("memClockMHz".into(), json!(rd.mem_clock));
                        o.insert("pstate".into(), json!(rd.pstate));
                        o.insert("enc".into(), json!(rd.enc));
                        o.insert("dec".into(), json!(rd.dec));
                        o.insert("fan".into(), json!(rd.fan));
                        for (pid, pct, mem) in rd.procs {
                            let e = procs.entry(pid).or_default();
                            if let Some(p) = pct {
                                e.pct = Some(e.pct.unwrap_or(0.0).max(p as f64));
                            }
                            if let Some(m) = mem {
                                e.mem = Some(e.mem.unwrap_or(0) + m);
                            }
                        }
                        self.attributes.insert(c.id.clone(), true);
                    }
                }
                0x1002 => {
                    let d = &c.dev;
                    o.insert("util".into(), json!(read_u64(&d.join("gpu_busy_percent")).map(|v| v.min(100))));
                    o.insert("vramUsed".into(), json!(read_u64(&d.join("mem_info_vram_used"))));
                    o.insert("vramTotal".into(), json!(read_u64(&d.join("mem_info_vram_total"))));
                    o.insert("gttUsed".into(), json!(read_u64(&d.join("mem_info_gtt_used"))));
                    if let Some(h) = list_dir(&d.join("hwmon")).first().map(|h| d.join("hwmon").join(h)) {
                        o.insert("tempC".into(), json!(read_u64(&h.join("temp1_input")).map(|v| v / 1000)));
                        let pw = read_u64(&h.join("power1_average")).or_else(|| read_u64(&h.join("power1_input")));
                        o.insert("watts".into(), json!(pw.map(|v| r1(v as f64 / 1e6))));
                        o.insert("wattsMax".into(), json!(read_u64(&h.join("power1_cap")).map(|v| r1(v as f64 / 1e6))));
                        o.insert("clockMHz".into(), json!(read_u64(&h.join("freq1_input")).map(|v| v / 1_000_000)));
                        o.insert("memClockMHz".into(), json!(read_u64(&h.join("freq2_input")).map(|v| v / 1_000_000)));
                        o.insert("fan".into(), json!(read_u64(&h.join("fan1_input"))));
                    }
                }
                0x8086 => {
                    // Busy: the busiest engine from i915's PMU (btop's intel_gpu_top port), else fdinfo below.
                    if !self.pmu.contains_key(&c.id) {
                        if let Some(p) = intel_pmu_open(r, &c) {
                            self.pmu.insert(c.id.clone(), p);
                        }
                    }
                    if let Some(p) = self.pmu.get_mut(&c.id) {
                        let mut best: Option<f64> = None;
                        let pdt = now_ms.saturating_sub(p.old_ms);
                        let mut engines = serde_json::Map::new();
                        for (eng, fd) in &p.fds {
                            if let Some(v) = perf_read(*fd) {
                                if let (Some(old), true) = (p.old.get(eng), pdt > 0 && p.old_ms > 0) {
                                    let u = (v.saturating_sub(*old) as f64 / (pdt as f64 * 1e4)).clamp(0.0, 100.0);
                                    engines.insert(eng.clone(), json!(r1(u)));
                                    best = Some(best.unwrap_or(0.0).max(u));
                                }
                                p.old.insert(eng.clone(), v);
                            }
                        }
                        p.old_ms = now_ms;
                        o.insert("util".into(), json!(best.map(r1)));
                        o.insert("engines".into(), Value::Object(engines));
                    }
                    let gt = r.sys_path(&format!("class/drm/{}", c.id));
                    let f = read_u64(&gt.join("gt_act_freq_mhz")).or_else(|| read_u64(&gt.join("gt/gt0/rps_act_freq_mhz")));
                    o.insert("clockMHz".into(), json!(f));
                    o.insert("clockMaxMHz".into(), json!(read_u64(&gt.join("gt_max_freq_mhz"))));
                    if c.boot_vga {
                        // The integrated GPU's power: RAPL's "uncore" domain.
                        let pc = r.sys_path("class/powercap");
                        if let Some(dom) = list_dir(&pc).into_iter().find(|d| {
                            d.starts_with("intel-rapl:0:") && read_trim(&pc.join(d).join("name")).as_deref() == Some("uncore")
                        }) {
                            if let Some(e) = read_u64(&pc.join(&dom).join("energy_uj")) {
                                if let Some((pe, pt)) = self.energy.get(&c.id) {
                                    if now_ms > *pt && e >= *pe {
                                        o.insert("watts".into(), json!(r1((e - pe) as f64 / ((now_ms - pt) as f64 * 1000.0))));
                                    }
                                }
                                self.energy.insert(c.id.clone(), (e, now_ms));
                            }
                        }
                    }
                }
                _ => {}
            }
            let util = o.get("util").and_then(|v| v.as_f64());
            let cfg = self.watch_cfg;
            if let Some(w) = self.watch.get_mut(&c.id) {
                w.sample(&cfg, now_ms, util);
            }
            // Per-process busy and memory from DRM fdinfo (every driver that keeps the standard keys).
            if want_procs && c.vendor != 0x10de {
                if let Some(s) = scan {
                    let mut total_busy = 0.0;
                    let mut card_pct: Vec<(u32, f64)> = Vec::new();
                    for (pid, (_, held, _)) in &s.procs {
                        let mut seen_clients: Vec<String> = Vec::new();
                        for h in held.iter().filter(|h| c.nodes.contains(&h.node)) {
                            let fk = (*pid, h.fd.clone());
                            if let Some(cl) = self.fd_client.get(&fk) {
                                if seen_clients.contains(cl) {
                                    next_fd_client.insert(fk, cl.clone());
                                    continue;
                                }
                            }
                            let p = r.proc_path(&format!("{pid}/fdinfo/{}", h.fd));
                            let Some(text) = read_trim(&p) else { continue };
                            let mut kv: HashMap<&str, &str> = HashMap::new();
                            for l in text.lines() {
                                if let Some((k, v)) = l.split_once(':') {
                                    kv.insert(k.trim(), v.trim());
                                }
                            }
                            let Some(client) = kv.get("drm-client-id").map(|s| s.to_string()) else { continue };
                            next_fd_client.insert(fk, client.clone());
                            if seen_clients.contains(&client) {
                                continue;
                            }
                            seen_clients.push(client.clone());
                            let mut best: Option<f64> = None;
                            let mut mem = 0u64;
                            let mut has_mem = false;
                            for (k, v) in &kv {
                                if let Some(eng) = k.strip_prefix("drm-engine-") {
                                    if eng.starts_with("capacity-") {
                                        continue;
                                    }
                                    let cap = kv
                                        .get(format!("drm-engine-capacity-{eng}").as_str())
                                        .and_then(|x| x.parse::<f64>().ok())
                                        .unwrap_or(1.0)
                                        .max(1.0);
                                    let ns = v.split_ascii_whitespace().next().and_then(|x| x.parse::<u64>().ok()).unwrap_or(0);
                                    let key = (*pid, c.id.clone(), client.clone(), eng.to_string());
                                    if let Some((old, _)) = self.old_eng.get(&key) {
                                        if dt > 0 {
                                            let u = ns.saturating_sub(*old) as f64 / (dt as f64 * 1e4 * cap);
                                            total_busy += u;
                                            best = Some(best.unwrap_or(0.0).max(u.min(100.0)));
                                        }
                                    }
                                    next_eng.insert(key, (ns, now_ms));
                                } else if let Some(eng) = k.strip_prefix("drm-cycles-") {
                                    let cyc: u64 = v.parse().unwrap_or(0);
                                    let tot: u64 = kv.get(format!("drm-total-cycles-{eng}").as_str()).and_then(|x| x.parse().ok()).unwrap_or(0);
                                    let key = (*pid, c.id.clone(), client.clone(), format!("cyc-{eng}"));
                                    if let Some((oc, ot)) = self.old_eng.get(&key) {
                                        if tot > *ot {
                                            let u = cyc.saturating_sub(*oc) as f64 * 100.0 / (tot - ot) as f64;
                                            total_busy += u;
                                            best = Some(best.unwrap_or(0.0).max(u.min(100.0)));
                                        }
                                    }
                                    next_eng.insert(key, (cyc, tot));
                                } else if *k == "drm-memory-vram"
                                    || k.starts_with("drm-resident-vram")
                                    || k.starts_with("drm-resident-local")
                                    || (c.boot_vga && k.starts_with("drm-resident-system"))
                                    || (c.boot_vga && *k == "drm-memory-gtt")
                                {
                                    mem += mem_bytes(v);
                                    has_mem = true;
                                }
                            }
                            if let Some(b) = best {
                                card_pct.push((*pid, b));
                            }
                            let e = procs.entry(*pid).or_default();
                            if has_mem {
                                e.mem = Some(e.mem.unwrap_or(0) + mem);
                            }
                        }
                    }
                    // A driver that keeps engine time at 0 (i915 under GuC) attributes nothing: its columns are
                    // "—", never a row of zeros. Judged against the card's own busy figure.
                    let card_busy = o.get("util").and_then(|v| v.as_f64()).unwrap_or(0.0);
                    if total_busy > 0.0 {
                        self.attributes.insert(c.id.clone(), true);
                    } else if card_busy > 5.0 && !self.attributes.get(&c.id).copied().unwrap_or(false) {
                        self.attributes.insert(c.id.clone(), false);
                    }
                    // Shares only from a card known to attribute: before that, and on one that never does, "—".
                    if self.attributes.get(&c.id).copied() == Some(true) {
                        for (pid, b) in card_pct {
                            let e = procs.entry(pid).or_default();
                            e.pct = Some(e.pct.unwrap_or(0.0).max(b));
                        }
                    }
                }
            }
            o.insert("attributes".into(), json!(self.attributes.get(&c.id).copied()));
            out.push(j);
        }
        self.old_eng = next_eng;
        self.fd_client = next_fd_client;
        self.old_ms = now_ms;
        (json!(out), procs)
    }
}

/// A fixture's NVML answer (fake/nvml-<pci>.json): the Reading's fields by name.
fn fake_nvml(p: &std::path::Path) -> Option<Reading> {
    Reading::from_json(&serde_json::from_str(&std::fs::read_to_string(p).ok()?).ok()?)
}

/// A fixture's stand-in for NVML's opens: every NVIDIA card's /dev/nvidia* node under the fixture's dev, held open.
fn fake_nodes(r: &Roots, cards: &[Card]) -> Vec<std::fs::File> {
    cards
        .iter()
        .filter(|c| c.vendor == 0x10de)
        .flat_map(|c| c.nodes.iter().filter(|n| n.starts_with("/dev/nvidia")))
        .filter_map(|n| std::fs::File::open(r.map_abs(n)).ok())
        .collect()
}

#[cfg(test)]
mod tests {
    #[test]
    fn mem_units() {
        assert_eq!(super::mem_bytes("12 KiB"), 12 << 10);
        assert_eq!(super::mem_bytes("3 MiB"), 3 << 20);
        assert_eq!(super::mem_bytes("4096"), 4096);
    }
}
