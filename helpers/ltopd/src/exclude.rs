// Traffic exclusion for aerial (docs/aerial.md, docs/contracts/ltop.md): counts bytes on each interface belonging to
// processes, destinations or ports that a client asked to exclude, using ltopd's eBPF probes (bpf/ltop.bpf.c).
//
// Nothing runs when no client has rules: zero /proc reads, zero eBPF probes attached, zero cost to an idle ltopd.
// ltop's own interface and per-process counts are never modified.
use crate::bpf::{Bpf, ExclCfg, ExclRule, EXCL_F_DEST_LAN, EXCL_F_DEST_V6, EXCL_F_HAS_DEST, EXCL_F_HAS_PID, EXCL_F_HAS_PORT, EXCL_MAX_RULES};
use crate::net::Net;
use crate::roots::Roots;
use crate::tasks::{Ask, Raw, Tasks};
use crate::util::{read_bytes, read_trim};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

/// Remote peer filter of one rule.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Dest {
    Lan,
    V4 { net: u32, mask: u32 },       // network byte order (big-endian bytes in u32::from_ne_bytes)
    V6 { net: [u32; 4], mask: [u32; 4] },
}

/// One exclusion rule. Every present condition must match (AND).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Rule {
    pub process: Option<String>, // lowercased
    pub cmd: Option<String>,     // lowercased substring
    pub dest: Option<Dest>,
    pub port: Option<(u16, u16)>, // inclusive host-order range
}

impl Rule {
    pub fn has_pid_filter(&self) -> bool {
        self.process.is_some() || self.cmd.is_some()
    }

    pub fn is_pid_only(&self) -> bool {
        self.has_pid_filter() && self.dest.is_none() && self.port.is_none()
    }

    pub fn to_bpf(&self) -> ExclRule {
        let mut r = ExclRule::default();
        if self.has_pid_filter() {
            r.flags |= EXCL_F_HAS_PID;
        }
        if let Some(d) = &self.dest {
            r.flags |= EXCL_F_HAS_DEST;
            match *d {
                Dest::Lan => r.flags |= EXCL_F_DEST_LAN,
                Dest::V4 { net, mask } => {
                    r.ip4 = net;
                    r.ip4_mask = mask;
                }
                Dest::V6 { net, mask } => {
                    r.flags |= EXCL_F_DEST_V6;
                    r.ip6 = net;
                    r.ip6_mask = mask;
                }
            }
        }
        if let Some((lo, hi)) = self.port {
            r.flags |= EXCL_F_HAS_PORT;
            r.port_lo = lo;
            r.port_hi = hi;
        }
        r
    }
}

fn ipv4_mask_be(prefix: u32) -> u32 {
    let host = if prefix == 0 { 0u32 } else { !0u32 << (32 - prefix) };
    host.to_be()
}

fn ipv4_be(ip: Ipv4Addr) -> u32 {
    u32::from_ne_bytes(ip.octets())
}

fn ipv6_words_be(ip: Ipv6Addr) -> [u32; 4] {
    let o = ip.octets();
    [
        u32::from_ne_bytes([o[0], o[1], o[2], o[3]]),
        u32::from_ne_bytes([o[4], o[5], o[6], o[7]]),
        u32::from_ne_bytes([o[8], o[9], o[10], o[11]]),
        u32::from_ne_bytes([o[12], o[13], o[14], o[15]]),
    ]
}

fn ipv6_mask_be(prefix: u32) -> [u32; 4] {
    let mut out = [0u32; 4];
    for (i, w) in out.iter_mut().enumerate() {
        let rem = prefix.saturating_sub(i as u32 * 32);
        let bits = rem.min(32);
        let host = if bits == 0 { 0u32 } else { !0u32 << (32 - bits) };
        *w = host.to_be();
    }
    out
}

pub fn parse_dest(s: &str) -> Option<Dest> {
    let t = s.trim();
    if t.eq_ignore_ascii_case("lan") {
        return Some(Dest::Lan);
    }
    let (addr_s, prefix_s) = match t.split_once('/') {
        Some((a, p)) => (a, Some(p)),
        None => (t, None),
    };
    match addr_s.parse::<IpAddr>().ok()? {
        IpAddr::V4(ip) => {
            let p: u32 = match prefix_s {
                Some(ps) => ps.parse().ok().filter(|&n| n <= 32)?,
                None => 32,
            };
            let mask = ipv4_mask_be(p);
            Some(Dest::V4 { net: ipv4_be(ip) & mask, mask })
        }
        IpAddr::V6(ip) => {
            let p: u32 = match prefix_s {
                Some(ps) => ps.parse().ok().filter(|&n| n <= 128)?,
                None => 128,
            };
            let mask = ipv6_mask_be(p);
            let raw = ipv6_words_be(ip);
            let net = [raw[0] & mask[0], raw[1] & mask[1], raw[2] & mask[2], raw[3] & mask[3]];
            Some(Dest::V6 { net, mask })
        }
    }
}

pub fn parse_port(v: &Value) -> Option<(u16, u16)> {
    if let Some(n) = v.as_u64() {
        let p = u16::try_from(n).ok().filter(|&p| p >= 1)?;
        return Some((p, p));
    }
    let s = v.as_str()?.trim();
    if let Some((a, b)) = s.split_once('-') {
        let lo: u16 = a.trim().parse().ok().filter(|&p| p >= 1)?;
        let hi: u16 = b.trim().parse().ok().filter(|&p| p >= 1)?;
        return (lo <= hi).then_some((lo, hi));
    }
    let p: u16 = s.parse().ok().filter(|&p| p >= 1)?;
    Some((p, p))
}

fn non_empty_lower(v: &Value) -> Option<String> {
    let s = v.as_str()?.trim();
    (!s.is_empty()).then(|| s.to_ascii_lowercase())
}

pub fn parse_rule(v: &Value) -> Option<Rule> {
    if let Some(s) = v.as_str() {
        let p = s.trim();
        return (!p.is_empty()).then(|| Rule {
            process: Some(p.to_ascii_lowercase()),
            cmd: None,
            dest: None,
            port: None,
        });
    }
    let o = v.as_object()?;
    let process = match o.get("process") {
        None | Some(Value::Null) => None,
        Some(x) => Some(non_empty_lower(x)?),
    };
    let cmd = match o.get("cmd") {
        None | Some(Value::Null) => None,
        Some(x) => Some(non_empty_lower(x)?),
    };
    let dest = match o.get("dest") {
        None | Some(Value::Null) => None,
        Some(x) => Some(parse_dest(x.as_str()?)?),
    };
    let port = match o.get("port") {
        None | Some(Value::Null) => None,
        Some(x) => Some(parse_port(x)?),
    };
    if process.is_none() && cmd.is_none() && dest.is_none() && port.is_none() {
        return None;
    }
    Some(Rule { process, cmd, dest, port })
}

pub fn parse_rules(v: &Value) -> Vec<Rule> {
    let Some(arr) = v.as_array() else { return Vec::new() };
    let mut out = Vec::new();
    for item in arr {
        if out.len() >= EXCL_MAX_RULES {
            break;
        }
        if let Some(r) = parse_rule(item) {
            if !out.contains(&r) {
                out.push(r);
            }
        }
    }
    out
}

fn basename(s: &str) -> &str {
    let trimmed = s.strip_suffix(" (deleted)").unwrap_or(s);
    trimmed.rsplit('/').next().unwrap_or(trimmed)
}

fn is_interpreter(name: &str) -> bool {
    let b = name.to_ascii_lowercase();
    b == "env"
        || b == "sh"
        || b == "bash"
        || b == "dash"
        || b == "zsh"
        || b == "fish"
        || b == "node"
        || b == "nodejs"
        || b == "deno"
        || b == "bun"
        || b == "ruby"
        || b == "perl"
        || b == "java"
        || b == "electron"
        || b == "flatpak"
        || b == "flatpak-spawn"
        || b == "python"
        || b.starts_with("python2")
        || b.starts_with("python3")
}

fn strip_script_ext(s: &str) -> &str {
    for ext in [".py", ".sh", ".js", ".mjs", ".cjs", ".pl", ".rb"] {
        if let Some(stem) = s.strip_suffix(ext) {
            return stem;
        }
    }
    s
}

/// Match a `process` token against comm, exe basename, argv[0] basename, or (for interpreters like python3/bash/env)
/// a script path's components/basename or `-m <module>`. Case-insensitive.
pub fn matches_process_name(needle_lower: &str, comm: &str, exe: &str, argv: &[&str]) -> bool {
    if comm.eq_ignore_ascii_case(needle_lower) {
        return true;
    }
    if !exe.is_empty() && basename(exe).eq_ignore_ascii_case(needle_lower) {
        return true;
    }
    let Some(&a0) = argv.first() else { return false };
    let b0 = basename(a0);
    if b0.eq_ignore_ascii_case(needle_lower) {
        return true;
    }
    if is_interpreter(b0) || (!exe.is_empty() && is_interpreter(basename(exe))) {
        let mut prev_m = false;
        let mut checked = 0usize;
        for &arg in argv.iter().skip(1) {
            if arg.is_empty() {
                continue;
            }
            if prev_m {
                let top = arg.split('.').next().unwrap_or(arg);
                if arg.eq_ignore_ascii_case(needle_lower) || top.eq_ignore_ascii_case(needle_lower) {
                    return true;
                }
                break;
            }
            if arg == "-m" {
                prev_m = true;
                continue;
            }
            if arg.starts_with('-') {
                continue;
            }
            // Skip intermediate interpreter tokens after `env` (e.g. `env python3 /opt/fluxcast/main.py`).
            if is_interpreter(basename(arg)) {
                continue;
            }
            // Script path or name: match any path component or stem (e.g. /opt/fluxcast/main.py -> fluxcast,
            // .../tools/panorama/lares-cast -> lares-cast).
            let b = basename(arg);
            if b.eq_ignore_ascii_case(needle_lower) || strip_script_ext(b).eq_ignore_ascii_case(needle_lower) {
                return true;
            }
            if arg.contains('/') {
                for seg in arg.split('/') {
                    if !seg.is_empty() && seg.eq_ignore_ascii_case(needle_lower) {
                        return true;
                    }
                }
            }
            checked += 1;
            if checked >= 2 {
                break;
            }
        }
    }
    false
}

pub fn matches_rule_proc(rule: &Rule, comm: &str, exe: &str, argv: &[&str], cmd_joined: &str) -> bool {
    if !rule.has_pid_filter() {
        return false;
    }
    if let Some(p) = &rule.process {
        if !matches_process_name(p, comm, exe, argv) {
            return false;
        }
    }
    if let Some(c) = &rule.cmd {
        if !cmd_joined.to_ascii_lowercase().contains(c.as_str()) {
            return false;
        }
    }
    true
}

struct CachedProc {
    start_ns: u64,
    comm: [u8; 16],
    rule_gen: u64,
    mask: u64,
}

#[derive(Default)]
pub struct Exclude {
    rules: Vec<Rule>,
    gen: u64,
    any_pid_mask: u64,
    pid_only_mask: u64,
    has_pid_rules: bool,
    pids_in_bpf: HashMap<u32, u64>,
    cache: HashMap<u32, CachedProc>,
    ifidx: HashMap<u32, String>,
    lo_ifindex: u32,
}

impl Exclude {
    pub fn active(&self) -> bool {
        !self.rules.is_empty()
    }

    pub fn needs_pid_refresh(&self) -> bool {
        self.has_pid_rules
    }

    pub fn gen(&self) -> u64 {
        self.gen
    }

    fn read_ifindexes(&mut self, r: &Roots) {
        self.ifidx.clear();
        self.lo_ifindex = 1;
        let dir = r.sys_path("class/net");
        let Ok(rd) = std::fs::read_dir(&dir) else { return };
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            if let Some(idx) = read_trim(&e.path().join("ifindex")).and_then(|s| s.parse::<u32>().ok()) {
                if name == "lo" {
                    self.lo_ifindex = idx;
                }
                self.ifidx.insert(idx, name);
            }
        }
    }

    /// Replace the merged active ruleset. Returns true if the rules changed.
    pub fn set_rules(
        &mut self,
        rules: Vec<Rule>,
        r: &Roots,
        bpf: Option<&mut Bpf>,
        tasks: &mut Tasks,
        now_ms: u64,
    ) -> bool {
        if rules == self.rules {
            return false;
        }
        self.rules = rules;
        self.gen = self.gen.wrapping_add(1).max(1);
        self.any_pid_mask = 0;
        self.pid_only_mask = 0;
        self.has_pid_rules = false;
        for (i, rule) in self.rules.iter().enumerate() {
            let bit = 1u64 << i;
            if rule.has_pid_filter() {
                self.has_pid_rules = true;
            } else {
                self.any_pid_mask |= bit;
            }
            if rule.is_pid_only() {
                self.pid_only_mask |= bit;
            }
        }
        if self.rules.is_empty() {
            self.cache.clear();
            if let Some(b) = bpf {
                b.count_excl(false);
                b.sync_excl_pids(&HashMap::new(), &mut self.pids_in_bpf);
                b.set_excl_rules(&ExclCfg::default(), &[]);
            } else {
                self.pids_in_bpf.clear();
            }
            return true;
        }
        self.read_ifindexes(r);
        let cfg = ExclCfg {
            any_pid_mask: self.any_pid_mask,
            pid_only_mask: self.pid_only_mask,
            rule_count: self.rules.len() as u32,
            lo_ifindex: self.lo_ifindex,
        };
        let bpf_rules: Vec<ExclRule> = self.rules.iter().map(Rule::to_bpf).collect();
        if let Some(b) = bpf {
            b.set_excl_rules(&cfg, &bpf_rules);
            if self.has_pid_rules {
                self.refresh_pids_inner(r, Some(b), tasks, now_ms);
            } else {
                b.sync_excl_pids(&HashMap::new(), &mut self.pids_in_bpf);
                b.count_excl(self.any_pid_mask != 0);
            }
        }
        true
    }

    /// Refresh `excl_pids` against current processes, reusing cached exe/cmdline for known (pid, start_ns, comm).
    pub fn refresh_pids(&mut self, r: &Roots, bpf: Option<&mut Bpf>, tasks: &mut Tasks, now_ms: u64) {
        if !self.has_pid_rules {
            return;
        }
        self.refresh_pids_inner(r, bpf, tasks, now_ms);
    }

    /// Same as `refresh_pids`, when `raws` were already scanned on this beat.
    pub fn refresh_from_raws(&mut self, r: &Roots, bpf: Option<&mut Bpf>, raws: &[Raw]) {
        if !self.has_pid_rules {
            return;
        }
        self.apply_raws(r, bpf, raws);
    }

    fn refresh_pids_inner(&mut self, r: &Roots, mut bpf: Option<&mut Bpf>, tasks: &mut Tasks, now_ms: u64) {
        let ask = Ask::default();
        // Copy out the pid/start/comm tuples so we can borrow `bpf` mutably again when syncing the map.
        let scanned: Vec<(u32, u64, [u8; 16], bool)> = {
            let raws = tasks.scan(r, bpf.as_deref_mut(), &ask, now_ms);
            raws.iter().map(|p| (p.pid, p.start_ns, p.comm, p.kernel)).collect()
        };
        self.apply_tuples(r, bpf, &scanned);
    }

    fn apply_raws(&mut self, r: &Roots, bpf: Option<&mut Bpf>, raws: &[Raw]) {
        let scanned: Vec<(u32, u64, [u8; 16], bool)> =
            raws.iter().map(|p| (p.pid, p.start_ns, p.comm, p.kernel)).collect();
        self.apply_tuples(r, bpf, &scanned);
    }

    fn apply_tuples(&mut self, r: &Roots, bpf: Option<&mut Bpf>, scanned: &[(u32, u64, [u8; 16], bool)]) {
        let mut want: HashMap<u32, u64> = HashMap::new();
        let mut next_cache: HashMap<u32, CachedProc> = HashMap::with_capacity(scanned.len());
        for &(pid, start_ns, comm_raw, kernel) in scanned {
            if kernel {
                continue;
            }
            let mask = match self.cache.get(&pid) {
                Some(c) if c.start_ns == start_ns && c.comm == comm_raw && c.rule_gen == self.gen => c.mask,
                _ => self.eval_proc(r, pid, &comm_raw),
            };
            if mask != 0 {
                want.insert(pid, mask);
            }
            next_cache.insert(pid, CachedProc { start_ns, comm: comm_raw, rule_gen: self.gen, mask });
        }
        self.cache = next_cache;
        if let Some(b) = bpf {
            b.sync_excl_pids(&want, &mut self.pids_in_bpf);
            b.count_excl(self.any_pid_mask != 0 || !self.pids_in_bpf.is_empty());
        }
    }

    fn eval_proc(&self, r: &Roots, pid: u32, comm_raw: &[u8; 16]) -> u64 {
        let comm = String::from_utf8_lossy(comm_raw.split(|b| *b == 0).next().unwrap_or_default()).into_owned();
        let base = r.proc_path(&pid.to_string());
        let exe = std::fs::read_link(base.join("exe")).ok().map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
        let raw_cmd = read_bytes(&base.join("cmdline"), 2048).unwrap_or_default();
        let args_owned: Vec<String> = raw_cmd
            .split(|&b| b == 0)
            .filter(|s| !s.is_empty())
            .map(|s| String::from_utf8_lossy(s).into_owned())
            .collect();
        let argv: Vec<&str> = args_owned.iter().map(String::as_str).collect();
        let joined = argv.join(" ");
        let mut mask = 0u64;
        for (i, rule) in self.rules.iter().enumerate() {
            if matches_rule_proc(rule, &comm, &exe, &argv, &joined) {
                mask |= 1u64 << i;
            }
        }
        mask
    }

    /// Atomic snapshot: /proc/net/dev totals and eBPF excluded counters read back-to-back.
    pub fn snapshot(&mut self, r: &Roots, bpf: Option<&Bpf>, net: &mut Net, buf: &mut Vec<u8>) -> Value {
        let supported = bpf.is_some_and(Bpf::excl_supported);
        let totals = net.raw_counters(buf);
        let excl = bpf.map(Bpf::excl_bytes).unwrap_or_default();
        if excl.keys().any(|k| !self.ifidx.contains_key(k)) || self.ifidx.is_empty() {
            self.read_ifindexes(r);
        }
        let mut excl_by_name: HashMap<&str, (u64, u64)> = HashMap::new();
        for (idx, counts) in &excl {
            if let Some(name) = self.ifidx.get(idx) {
                excl_by_name.insert(name.as_str(), *counts);
            }
        }
        let mut map = serde_json::Map::with_capacity(totals.len());
        for (name, [tot_rx, tot_tx]) in totals {
            let (ex_rx, ex_tx) = excl_by_name.get(name.as_str()).copied().unwrap_or((0, 0));
            map.insert(name, json!([tot_rx, tot_tx, ex_rx, ex_tx]));
        }
        json!({
            "t": "exclude",
            "ok": true,
            "supported": supported,
            "gen": self.gen,
            "ifaces": map,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_strings_and_objects() {
        let rules = parse_rules(&json!([
            "sunshine",
            "  fluxcast ",
            "",
            {},
            { "process": "chromium", "dest": "lan" },
            { "cmd": "--protocol dlna", "port": 8080 },
            { "dest": "192.168.0.50", "port": "47998-48000" },
            { "dest": "192.168.0.0/24" },
            { "dest": "fe80::1/64" },
            { "dest": "not-an-ip" },
            { "port": 0 },
            { "port": "500-100" },
            "sunshine"
        ]));
        assert_eq!(rules.len(), 7);
        assert_eq!(rules[0].process.as_deref(), Some("sunshine"));
        assert!(rules[0].is_pid_only());
        assert_eq!(rules[1].process.as_deref(), Some("fluxcast"));
        assert_eq!(rules[2].process.as_deref(), Some("chromium"));
        assert_eq!(rules[2].dest, Some(Dest::Lan));
        assert!(!rules[2].is_pid_only());
        assert_eq!(rules[3].cmd.as_deref(), Some("--protocol dlna"));
        assert_eq!(rules[3].port, Some((8080, 8080)));
        assert_eq!(rules[4].port, Some((47998, 48000)));
        assert!(matches!(rules[4].dest, Some(Dest::V4 { .. })));
        assert!(matches!(rules[5].dest, Some(Dest::V4 { .. })));
        assert!(matches!(rules[6].dest, Some(Dest::V6 { .. })));
    }

    #[test]
    fn ipv4_and_ipv6_cidr_masks() {
        let d4 = parse_dest("192.168.1.42/24").unwrap();
        let Dest::V4 { net, mask } = d4 else { panic!("expected v4") };
        assert_eq!(net.to_ne_bytes(), [192, 168, 1, 0]);
        assert_eq!(mask.to_ne_bytes(), [255, 255, 255, 0]);

        let d6 = parse_dest("fe80::1234/64").unwrap();
        let Dest::V6 { net, mask } = d6 else { panic!("expected v6") };
        assert_eq!(net[0].to_ne_bytes(), [0xfe, 0x80, 0, 0]);
        assert_eq!(net[1].to_ne_bytes(), [0, 0, 0, 0]);
        assert_eq!(mask[0], !0u32);
        assert_eq!(mask[1], !0u32);
        assert_eq!(mask[2], 0);
        assert_eq!(mask[3], 0);
    }

    #[test]
    fn process_matching_handles_interpreters_and_long_names() {
        // Sunshine (portable AppImage binary)
        assert!(matches_process_name(
            "sunshine",
            "sunshine",
            "/home/u/.local/share/lares/moonlight/sunshine/usr/bin/sunshine",
            &["/home/u/.local/share/lares/moonlight/sunshine/usr/bin/sunshine", "-0", "sunshine.conf"]
        ));
        // Long binary name truncated to 15 chars in comm
        assert!(matches_process_name(
            "gnome-network-displays",
            "gnome-network-d",
            "/usr/bin/gnome-network-displays",
            &["/usr/bin/gnome-network-displays"]
        ));
        // Python script inside a named folder (FluxCast)
        assert!(matches_process_name(
            "fluxcast",
            "python3",
            "/usr/bin/python3.13",
            &["python3", "/opt/fluxcast/main.py", "--protocol", "dlna"]
        ));
        // Must NOT match grep looking for fluxcast
        assert!(!matches_process_name("fluxcast", "grep", "/usr/bin/grep", &["grep", "fluxcast"]));
        // Lares Miracast script
        assert!(matches_process_name(
            "lares-cast",
            "python3",
            "/usr/bin/python3.13",
            &["python3", "/home/u/tools/panorama/lares-cast", "start", "--device", "wfd:00:11"]
        ));
        // Python -m module
        assert!(matches_process_name(
            "catt",
            "python3",
            "/usr/bin/python3.13",
            &["python3", "-m", "catt.cli", "cast", "movie.mp4"]
        ));
        // PipeWire vs pipewire-pulse
        assert!(matches_process_name("pipewire", "pipewire", "/usr/bin/pipewire", &["/usr/bin/pipewire"]));
        assert!(!matches_process_name(
            "pipewire",
            "pipewire-pulse",
            "/usr/bin/pipewire-pulse",
            &["/usr/bin/pipewire-pulse"]
        ));
        // Deleted binary after upgrade
        assert!(matches_process_name(
            "chromium",
            "chrome",
            "/usr/lib/chromium/chromium (deleted)",
            &["/usr/lib/chromium/chromium", "--type=utility"]
        ));
    }
}
