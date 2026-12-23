// Network interfaces: rates, totals (counter rollover kept), addresses, and btop's automatic pick.
// Ported from btop 1.4.8 src/linux/btop_collect.cpp (Net::collect). Apache-2.0, see NOTICE.
// The graph's auto scale is the client's (it draws the graph); the daemon gives rates and totals.
use crate::roots::Roots;
use crate::util::{list_dir, rate, read_trim, read_u64};
use serde_json::{json, Value};
use std::collections::HashMap;

#[derive(Default, Clone)]
struct Stat {
    last: u64,
    rollover: u64,
    total: u64,
    top: u64,
}

#[derive(Default)]
pub struct Net {
    stats: HashMap<String, [Stat; 2]>, // [download, upload]
    old_ms: u64,
    /// getifaddrs is a netlink dump: re-asked every 10th beat (an address seldom changes).
    addrs: HashMap<String, (Option<String>, Option<String>)>,
    /// What each interface is (wifi / virtual / wired) and its link speed: an interface's kind never changes
    /// (asked once per name), the speed is re-read every 10th beat.
    kinds: HashMap<String, &'static str>,
    speeds: HashMap<String, Option<i64>>,
}

/// The first IPv4 and IPv6 of every interface (getifaddrs, live only).
fn addresses() -> HashMap<String, (Option<String>, Option<String>)> {
    let mut out: HashMap<String, (Option<String>, Option<String>)> = HashMap::new();
    let mut head: *mut libc::ifaddrs = std::ptr::null_mut();
    if unsafe { libc::getifaddrs(&mut head) } != 0 {
        return out;
    }
    let mut p = head;
    while !p.is_null() {
        let ifa = unsafe { &*p };
        p = ifa.ifa_next;
        if ifa.ifa_addr.is_null() {
            continue;
        }
        let name = unsafe { std::ffi::CStr::from_ptr(ifa.ifa_name) }.to_string_lossy().into_owned();
        let fam = unsafe { (*ifa.ifa_addr).sa_family } as i32;
        let e = out.entry(name).or_default();
        if fam == libc::AF_INET && e.0.is_none() {
            let a = unsafe { &*(ifa.ifa_addr as *const libc::sockaddr_in) };
            e.0 = Some(std::net::Ipv4Addr::from(u32::from_be(a.sin_addr.s_addr)).to_string());
        } else if fam == libc::AF_INET6 && e.1.is_none() {
            let a = unsafe { &*(ifa.ifa_addr as *const libc::sockaddr_in6) };
            e.1 = Some(std::net::Ipv6Addr::from(a.sin6_addr.s6_addr).to_string());
        }
    }
    unsafe { libc::freeifaddrs(head) };
    out
}

impl Net {
    pub fn collect(&mut self, r: &Roots, now_ms: u64, tick: u64) -> Value {
        let dt = now_ms.saturating_sub(self.old_ms);
        if r.is_live() && (tick % 10 == 1 || self.addrs.is_empty()) {
            self.addrs = addresses();
        }
        let addrs = std::mem::take(&mut self.addrs);
        let base = r.sys_path("class/net");
        let mut list = Vec::new();
        let mut names = Vec::new();
        let mut best: Option<(bool, u64, String)> = None;
        for name in list_dir(&base) {
            if name == "lo" {
                continue;
            }
            let d = base.join(&name);
            // IFF_RUNNING (0x40) is btop's "connected".
            let flags = read_trim(&d.join("flags"))
                .and_then(|s| u32::from_str_radix(s.trim_start_matches("0x"), 16).ok())
                .unwrap_or(0);
            let connected = flags & 0x40 != 0;
            let st = self.stats.entry(name.clone()).or_default();
            let mut speed = [0u64; 2];
            for (i, file) in ["statistics/rx_bytes", "statistics/tx_bytes"].iter().enumerate() {
                let val = read_u64(&d.join(file)).unwrap_or(0);
                let s = &mut st[i];
                if val < s.last {
                    s.rollover += s.last;
                    s.last = 0;
                }
                speed[i] = if self.old_ms == 0 { 0 } else { rate(val, s.last, dt) };
                s.top = s.top.max(speed[i]);
                s.total = val + s.rollover;
                s.last = val;
            }
            let kind = *self.kinds.entry(name.clone()).or_insert_with(|| {
                let virt = std::fs::canonicalize(&d).map(|p| p.to_string_lossy().contains("/virtual/")).unwrap_or(false);
                if d.join("wireless").exists() || d.join("phy80211").exists() {
                    "wifi"
                } else if virt {
                    "virtual"
                } else {
                    "wired"
                }
            });
            if tick % 10 == 1 || !self.speeds.contains_key(&name) {
                let v = read_trim(&d.join("speed")).and_then(|s| s.parse::<i64>().ok()).filter(|v| *v > 0);
                self.speeds.insert(name.clone(), v);
            }
            let link = self.speeds[&name];
            let (v4, v6) = addrs.get(&name).cloned().unwrap_or((None, None));
            let mac = if v4.is_none() && v6.is_none() { read_trim(&d.join("address")) } else { None };
            let sum = st[0].total + st[1].total;
            // btop's pick: the connected interface with the most traffic, else the busiest one.
            let cand = (connected, sum, name.clone());
            if best.as_ref().map_or(true, |b| (cand.0, cand.1) > (b.0, b.1)) {
                best = Some(cand);
            }
            names.push(name.clone());
            list.push(json!({
                "name": name, "kind": kind, "connected": connected,
                "down": speed[0], "up": speed[1], "downTotal": st[0].total, "upTotal": st[1].total,
                "downTop": st[0].top, "upTop": st[1].top,
                "ipv4": v4, "ipv6": v6, "mac": mac,
                "linkMbps": link,
            }));
        }
        self.addrs = addrs;
        self.stats.retain(|k, _| names.contains(k));
        self.kinds.retain(|k, _| names.contains(k));
        self.speeds.retain(|k, _| names.contains(k));
        self.old_ms = now_ms;
        json!({ "ifaces": list, "auto": best.map(|b| b.2) })
    }
}
