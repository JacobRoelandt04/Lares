// Network interfaces: rates, totals (counter rollover kept), addresses, and btop's automatic pick.
// Ported from btop 1.4.8 src/linux/btop_collect.cpp (Net::collect). Apache-2.0, see NOTICE.
// The graph's auto scale is the client's (it draws the graph); the daemon gives rates and totals.
//
// Every beat reads ONE file, /proc/net/dev: sysfs has a file a counter, and each read of one gathers the interface's counters from
// every core again. What only a look needs (connected, the address) is read for the look.
use crate::history::History;
use crate::roots::Roots;
use crate::util::{lines, rate, whole, Kept, Nums};
use serde_json::{json, Value};
use std::collections::HashMap;

/// One direction of an interface.
#[derive(Default, Clone, Copy)]
struct Stat {
    last: u64,
    was: u64,
    /// The count at the last whole beat, while sub-beats run between them.
    whole: Option<u64>,
    /// What a counter that started again had reached.
    rollover: u64,
    speed: f32,
    top: f32,
}

impl Stat {
    fn count(&mut self, now: u64, ms: u64) {
        if now < self.last {
            self.rollover += self.last;
            (self.last, self.whole) = (0, self.whole.map(|_| 0));
        }
        (self.was, self.last) = (self.last, now);
        self.speed = rate(now, self.was, ms);
        self.top = self.top.max(self.speed);
    }
}

struct Iface {
    name: String,
    kind: &'static str,
    /// download, upload
    dirs: [Stat; 2],
    /// When they were counted, ms.
    at: u64,
    slots: [usize; 2],
    flags: Kept,
}

impl Iface {
    fn count(&mut self, bytes: [u64; 2], now_ms: u64) {
        if now_ms <= self.at {
            return;
        }
        for (d, now) in self.dirs.iter_mut().zip(bytes) {
            d.count(now, now_ms - self.at);
        }
        self.at = now_ms;
    }
}

pub struct Net {
    dev: Kept,
    /// Every line of /proc/net/dev but the loopback's, in its order.
    ifaces: Vec<Iface>,
    /// getifaddrs is a netlink dump: asked at a look, every `ADDRESSES`th beat of it (an address seldom changes).
    addrs: HashMap<String, String>,
    addrs_at: Option<u64>,
    whole_ms: u64,
}

const ADDRESSES: u64 = 10;

/// The first IPv4 address of every interface (getifaddrs, live only).
fn addresses() -> HashMap<String, String> {
    let mut out: HashMap<String, String> = HashMap::new();
    let mut head: *mut libc::ifaddrs = std::ptr::null_mut();
    if unsafe { libc::getifaddrs(&mut head) } != 0 {
        return out;
    }
    let mut p = head;
    while !p.is_null() {
        let ifa = unsafe { &*p };
        p = ifa.ifa_next;
        if ifa.ifa_addr.is_null() || unsafe { (*ifa.ifa_addr).sa_family } as i32 != libc::AF_INET {
            continue;
        }
        let name = unsafe { std::ffi::CStr::from_ptr(ifa.ifa_name) }.to_string_lossy().into_owned();
        let a = unsafe { &*(ifa.ifa_addr as *const libc::sockaddr_in) };
        out.entry(name).or_insert_with(|| std::net::Ipv4Addr::from(u32::from_be(a.sin_addr.s_addr)).to_string());
    }
    unsafe { libc::freeifaddrs(head) };
    out
}

/// What an interface is: it never changes, so it is asked once a name.
fn kind(r: &Roots, name: &str) -> &'static str {
    let d = r.sys_path(&format!("class/net/{name}"));
    if d.join("wireless").exists() || d.join("phy80211").exists() {
        "wifi"
    } else if std::fs::canonicalize(&d).is_ok_and(|p| p.to_string_lossy().contains("/virtual/")) {
        "virtual"
    } else {
        "wired"
    }
}

/// A line of /proc/net/dev: (interface, bytes received, bytes sent). None: a heading, the loopback.
fn counters(line: &[u8]) -> Option<(&[u8], [u64; 2])> {
    let (name, numbers) = line.split_at(line.iter().position(|b| *b == b':')?);
    let name = name.trim_ascii();
    // bytes packets errs drop fifo frame compressed multicast, then the same of what was sent
    let mut n = Nums(numbers);
    (name != b"lo").then_some((name, [n.next()?, n.nth(7)?]))
}

impl Net {
    pub fn new(r: &Roots) -> Self {
        Net {
            dev: Kept::new(r.proc_path("net/dev")),
            ifaces: Vec::new(),
            addrs: HashMap::new(),
            addrs_at: None,
            whole_ms: 0,
        }
    }

    /// Current raw counters of every non-loopback interface from the kept /proc/net/dev handle: name -> [rx, tx].
    pub fn raw_counters(&mut self, buf: &mut Vec<u8>) -> Vec<(String, [u64; 2])> {
        self.dev
            .text(buf)
            .map(lines)
            .into_iter()
            .flatten()
            .filter_map(counters)
            .map(|(n, b)| (String::from_utf8_lossy(n).into_owned(), b))
            .collect()
    }

    /// The counters, and the row of a whole beat.
    pub fn read(&mut self, r: &Roots, now_ms: u64, buf: &mut Vec<u8>, row: Option<&mut History>) {
        let mut at = 0;
        for (name, bytes) in self.dev.text(buf).map(lines).into_iter().flatten().filter_map(counters) {
            let Some(i) = self.ifaces.get_mut(at).filter(|i| i.name.as_bytes() == name) else {
                at = usize::MAX;
                break;
            };
            i.count(bytes, now_ms);
            at += 1;
        }
        let Some(h) = row else {
            for d in self.ifaces.iter_mut().flat_map(|i| &mut i.dirs) {
                d.whole.get_or_insert(d.was);
            }
            return;
        };
        if at != self.ifaces.len() {
            self.lay_out(r, now_ms, h, buf);
        }
        let ms = now_ms - self.whole_ms.min(now_ms);
        for i in &mut self.ifaces {
            for (d, slot) in i.dirs.iter_mut().zip(i.slots) {
                // the row is the whole beat's: with sub-beats in it, counted from the whole beat before
                h.set(slot, d.whole.take().map_or(d.speed, |from| rate(d.last, from, ms)));
            }
        }
        self.whole_ms = now_ms;
    }

    /// Which interfaces there are, when the table has other lines than before. One that stays keeps its totals and goes on counting.
    fn lay_out(&mut self, r: &Roots, now_ms: u64, h: &mut History, buf: &mut Vec<u8>) {
        let mut old = std::mem::take(&mut self.ifaces);
        for slot in old.iter().flat_map(|i| i.slots) {
            h.release(slot);
        }
        for (name, bytes) in self.dev.text(buf).map(lines).into_iter().flatten().filter_map(counters) {
            let name = String::from_utf8_lossy(name).into_owned();
            let slots = ["down", "up"].map(|d| h.slot(&format!("net.{name}.{d}")));
            let mut i = match old.iter().position(|i| i.name == name) {
                Some(i) => Iface { slots, ..old.swap_remove(i) },
                None => Iface {
                    kind: kind(r, &name),
                    flags: Kept::new(r.sys_path(&format!("class/net/{name}/flags"))),
                    dirs: bytes.map(|b| Stat { last: b, was: b, ..Stat::default() }),
                    at: now_ms,
                    slots,
                    name,
                },
            };
            i.count(bytes, now_ms);
            self.ifaces.push(i);
        }
        self.addrs_at = None;
    }

    /// `beat`: whole beats so far.
    pub fn json(&mut self, r: &Roots, beat: u64) -> Value {
        if r.is_live() && self.addrs_at.is_none_or(|at| beat >= at + ADDRESSES) {
            (self.addrs, self.addrs_at) = (addresses(), Some(beat));
        }
        let mut best: Option<(bool, u64, &str)> = None;
        let mut list = Vec::new();
        for i in &mut self.ifaces {
            // IFF_RUNNING (0x40) is btop's "connected".
            let flags = i
                .flags
                .word(&mut [0; 64])
                .and_then(|s| u32::from_str_radix(s.trim_start_matches("0x"), 16).ok())
                .unwrap_or(0);
            let connected = flags & 0x40 != 0;
            let [down, up] = i.dirs;
            let total = |d: Stat| d.last + d.rollover;
            // btop's pick: the connected interface with the most traffic, else the busiest one.
            if best.is_none_or(|b| (connected, total(down) + total(up)) > (b.0, b.1)) {
                best = Some((connected, total(down) + total(up), &i.name));
            }
            list.push(json!({
                "name": i.name, "kind": i.kind, "connected": connected, "down": whole(down.speed), "up": whole(up.speed),
                "downTotal": total(down), "upTotal": total(up), "downTop": whole(down.top), "upTop": whole(up.top),
                "ipv4": self.addrs.get(&i.name),
            }));
        }
        list.sort_by(|a, b| a["name"].as_str().cmp(&b["name"].as_str()));
        json!({ "ifaces": list, "auto": best.map(|b| b.2) })
    }
}
