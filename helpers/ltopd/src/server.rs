// The daemon's loop: one beat clock, a unix socket of JSON lines, clients checked by SO_PEERCRED.
//
//   client -> ltopd   {"cmd":"quiet","draws":["cpu.user"]}   the second protocol: no tick comes by itself, only at the client's `rate`
//                                                      and when it asks for one; each brings the history's rows it has not had. `draws`:
//                                                      which of the series that cost a reading of their own its graphs draw
//                     {"cmd":"tick"}                   a tick now
//                     {"cmd":"rate","ms":2000}         ticks this often: 250, 500, or so many whole beats; 0: none. A faster one's first
//                                                      tick comes at once
//                     {"cmd":"watch","procs":true,"cols":["gpu","net","io"],"sensors":true}   what the ticks are for: the processes and
//                                                      what their columns need (no `cols`: all of it), every sensor
//                     {"cmd":"open","on":true}         ltop is open on this client (dropped with the client): while any client is open
//                                                      the GPUs are read whenever the guard allows; with none, a dGPU is let go at once
//                                                      unless it is busy
//                     {"cmd":"gpuWatch","busyPct":30,"windowS":60,"resumeS":10}   the watch rule's numbers (config/ltop.jsonc
//                                                      `gpuWatch`, clamped to its spec; the last one sent wins)
//                     {"cmd":"detail","pid":N}         -> {"t":"detail",...}
//                     {"cmd":"signal","pid":N,"sig":15,"id":"x"[,"password":"..."]}  -> {"t":"signal",...}
//   ltopd -> client   {"t":"hello",...} at connect, {"t":"tick",...}
//
// A client that never says `quiet` (a shell from before it) gets a tick a beat with that beat's row in it, every process's row, and the
// whole history when it asks (`history`).
//
// The contract is docs/contracts/ltop.md. A client that does not read is dropped once 8 MiB wait for it.
use crate::collect::{Collector, Look, Pace};
use crate::exclude::{self, Rule};
use crate::history::Drawn;
use crate::signal;
use crate::tasks::Ask;
use crate::util::mono_ms;
use serde_json::{json, Value};
use std::os::fd::RawFd;
use std::sync::atomic::{AtomicBool, Ordering};

static STOP: AtomicBool = AtomicBool::new(false);

extern "C" fn on_term(_: libc::c_int) {
    STOP.store(true, Ordering::SeqCst);
}

struct Client {
    fd: RawFd,
    uid: u32,
    inbuf: Vec<u8>,
    out: Vec<u8>,
    /// It speaks the second protocol, and what its graphs draw.
    quiet: bool,
    draws: Vec<String>,
    /// A tick comes by itself this often, ms (`on_ladder`); 0: only when it asks.
    every: u64,
    /// Whole beats since its last tick.
    since: u64,
    /// It gets a tick now.
    asked: bool,
    sensors: bool,
    procs: Option<Ask>,
    open: bool,
    /// Traffic exclusion rules asked for by this client (aerial).
    exclude: Option<Vec<Rule>>,
    /// The rows of the history it has had.
    have: u64,
}

impl Client {
    /// Whether ticks come to it by themselves.
    fn follows(&self) -> bool {
        self.every > 0
    }

    /// Whether one of them is due on this beat.
    fn due(&self, pace: Pace, beat_ms: u64) -> bool {
        match pace {
            Pace::Whole => self.follows() && self.since * beat_ms >= self.every,
            Pace::Sub => (1..beat_ms).contains(&self.every),
            Pace::Again => false,
        }
    }
}

pub struct Opts {
    pub listen_fd: RawFd,
    pub allow: Vec<u32>,
    pub beat_ms: u64,
}

fn set_nonblock(fd: RawFd) {
    unsafe {
        let fl = libc::fcntl(fd, libc::F_GETFL);
        libc::fcntl(fd, libc::F_SETFL, fl | libc::O_NONBLOCK);
    }
}

fn peer_uid(fd: RawFd) -> Option<u32> {
    let mut cred = libc::ucred { pid: 0, uid: 0, gid: 0 };
    let mut len = std::mem::size_of::<libc::ucred>() as libc::socklen_t;
    let rc = unsafe {
        libc::getsockopt(fd, libc::SOL_SOCKET, libc::SO_PEERCRED, &mut cred as *mut _ as *mut libc::c_void, &mut len)
    };
    if rc == 0 {
        Some(cred.uid)
    } else {
        None
    }
}

/// Bind a socket at `path` (development and tests; the installed daemon gets its socket from systemd).
pub fn bind(path: &str) -> std::io::Result<RawFd> {
    let _ = std::fs::remove_file(path);
    let l = std::os::unix::net::UnixListener::bind(path)?;
    use std::os::fd::IntoRawFd;
    Ok(l.into_raw_fd())
}

/// systemd's socket activation: fd 3 when LISTEN_PID is us.
pub fn activated() -> Option<RawFd> {
    let pid: u32 = std::env::var("LISTEN_PID").ok()?.parse().ok()?;
    let n: u32 = std::env::var("LISTEN_FDS").ok()?.parse().ok()?;
    if pid == std::process::id() && n >= 1 {
        Some(3)
    } else {
        None
    }
}

fn send(c: &mut Client, v: &Value) {
    let _ = serde_json::to_writer(&mut c.out, v);
    c.out.push(b'\n');
}

/// The wake-up may come this much late while ltop is closed: it then falls together with another of the machine's, and an idle core is not
/// woken for ltopd alone. (Rates are counted over the time that went by.)
const SLACK_NS: libc::c_ulong = 50_000_000;

/// The daemon as the clients want it now: said again when one of them says something, comes or goes. Gives the rate of the sub-beats, None
/// without a client that wants them.
fn settle(col: &mut Collector, clients: &[Client]) -> Option<u64> {
    let open = clients.iter().any(|c| c.open);
    col.set_open(open);
    unsafe { libc::prctl(libc::PR_SET_TIMERSLACK, if open { 50_000 } else { SLACK_NS }, 0, 0, 0) };
    col.follow(look_of(clients.iter().filter(|c| c.follows())).and_then(|l| l.procs));
    if clients.iter().any(|c| !c.quiet) {
        col.draw(Drawn::default());
    } else if !clients.is_empty() {
        col.draw(Drawn(Some(clients.iter().flat_map(|c| c.draws.iter().cloned()).collect())));
    }
    let mut rules: Vec<Rule> = Vec::new();
    for c in clients {
        if let Some(rs) = &c.exclude {
            for r in rs {
                if rules.len() >= crate::bpf::EXCL_MAX_RULES {
                    break;
                }
                if !rules.contains(r) {
                    rules.push(r.clone());
                }
            }
        }
    }
    col.set_exclude(rules, mono_ms());
    clients.iter().map(|c| c.every).filter(|ms| (1..col.beat_ms).contains(ms)).min()
}

/// What a tick for these clients holds.
fn look_of<'a>(clients: impl Iterator<Item = &'a Client>) -> Option<Look> {
    clients.fold(None, |l, c| {
        let l: Look = l.unwrap_or_default();
        let procs = match (l.procs, c.procs) {
            (Some(a), Some(b)) => Some(Ask { io: a.io || b.io, net: a.net || b.net, fds: a.fds || b.fds }),
            (a, b) => a.or(b),
        };
        Some(Look { sensors: l.sensors || c.sensors || !c.quiet, procs, every_row: l.every_row || !c.quiet })
    })
}

/// A tick for a client: the beat's line, and the rows of the history it has not had.
fn deliver(col: &Collector, c: &mut Client, line: &[u8], whole: bool) {
    c.out.extend_from_slice(line);
    if c.quiet {
        c.out.extend_from_slice(b",\"past\":{");
        col.history.past(c.have, &mut c.out);
        c.out.push(b'}');
        c.have = col.history.n();
    } else if whole {
        c.out.extend_from_slice(b",\"h\":");
        col.history.last(&mut c.out);
    }
    c.out.extend_from_slice(b"}\n");
}

pub fn run(col: &mut Collector, o: Opts) -> i32 {
    unsafe {
        libc::signal(libc::SIGTERM, on_term as *const () as usize);
        libc::signal(libc::SIGINT, on_term as *const () as usize);
        libc::signal(libc::SIGPIPE, libc::SIG_IGN);
    }
    set_nonblock(o.listen_fd);
    // systemd hands the listening socket over without close-on-exec: NVML's process (nvml.rs) must not inherit it.
    unsafe {
        libc::fcntl(o.listen_fd, libc::F_SETFD, libc::FD_CLOEXEC);
    }
    let mut clients: Vec<Client> = Vec::new();
    let mut rate = settle(col, &clients);
    // The whole beats' grid; a rate under the beat puts sub-beats on it, whole beats stay where they were.
    let mut next_whole = mono_ms();
    let mut next = next_whole;
    while !STOP.load(Ordering::SeqCst) {
        let now = mono_ms();
        let whole = now >= next_whole;
        if now >= next || clients.iter().any(|c| c.asked) {
            let pace = if whole {
                Pace::Whole
            } else if now >= next {
                Pace::Sub
            } else {
                Pace::Again
            };
            for c in &mut clients {
                c.since += whole as u64;
                c.asked |= c.due(pace, o.beat_ms);
            }
            // a process's row goes out once, when it changed: with one who watches them all who do get the tick
            if clients.iter().any(|c| c.asked && c.procs.is_some()) {
                clients.iter_mut().for_each(|c| c.asked |= c.procs.is_some());
            }
            let look = look_of(clients.iter().filter(|c| c.asked));
            if let Some(line) = col.beat(now, pace, look.as_ref()) {
                for c in clients.iter_mut().filter(|c| c.asked) {
                    deliver(col, c, &line, whole);
                    (c.asked, c.since) = (false, 0);
                }
            }
            // The next beat on the grid (a late beat does not shift the ones after it).
            while next_whole <= now {
                next_whole += o.beat_ms;
            }
            next = next_beat(now, next_whole, rate);
        }
        let mut pfds = vec![libc::pollfd { fd: o.listen_fd, events: libc::POLLIN, revents: 0 }];
        for c in &clients {
            let mut ev = libc::POLLIN;
            if !c.out.is_empty() {
                ev |= libc::POLLOUT;
            }
            pfds.push(libc::pollfd { fd: c.fd, events: ev, revents: 0 });
        }
        let wait = next.saturating_sub(mono_ms()) as i32;
        let n = unsafe { libc::poll(pfds.as_mut_ptr(), pfds.len() as libc::nfds_t, wait.max(0)) };
        if n <= 0 {
            continue;
        }
        // The clients polled this turn (one accepted below gets its slot on the next turn).
        let polled = clients.len();
        let mut changed = false;
        if pfds[0].revents & libc::POLLIN != 0 {
            loop {
                let fd = unsafe {
                    libc::accept4(
                        o.listen_fd,
                        std::ptr::null_mut(),
                        std::ptr::null_mut(),
                        libc::SOCK_CLOEXEC | libc::SOCK_NONBLOCK,
                    )
                };
                if fd < 0 {
                    break;
                }
                match peer_uid(fd) {
                    Some(uid) if uid == 0 || o.allow.contains(&uid) => {
                        let mut c = Client {
                            fd,
                            uid,
                            inbuf: Vec::new(),
                            out: Vec::new(),
                            quiet: false,
                            draws: Vec::new(),
                            every: o.beat_ms,
                            since: 0,
                            asked: false,
                            sensors: false,
                            procs: None,
                            open: false,
                            exclude: None,
                            have: 0,
                        };
                        send(&mut c, &col.hello());
                        clients.push(c);
                        changed = true;
                    }
                    _ => unsafe {
                        libc::close(fd);
                    },
                }
            }
        }
        let mut dead = Vec::new();
        let mut excl_reply = Vec::new();
        for (i, c) in clients.iter_mut().enumerate().take(polled) {
            let re = pfds[i + 1].revents;
            if re & (libc::POLLHUP | libc::POLLERR | libc::POLLNVAL) != 0 && re & libc::POLLIN == 0 {
                dead.push(i);
                continue;
            }
            if re & libc::POLLIN != 0 {
                let mut buf = [0u8; 8192];
                let r = unsafe { libc::read(c.fd, buf.as_mut_ptr() as *mut libc::c_void, buf.len()) };
                if r <= 0 {
                    dead.push(i);
                    continue;
                }
                c.inbuf.extend_from_slice(&buf[..r as usize]);
                if c.inbuf.len() > 1 << 20 {
                    dead.push(i);
                    continue;
                }
                while let Some(nl) = c.inbuf.iter().position(|b| *b == b'\n') {
                    let line: Vec<u8> = c.inbuf.drain(..=nl).collect();
                    if let Ok(v) = serde_json::from_slice::<Value>(&line) {
                        if handle(col, c, &v) {
                            excl_reply.push(i);
                        }
                        changed = true;
                    }
                }
            }
            if re & libc::POLLOUT != 0 && !c.out.is_empty() {
                let w = unsafe { libc::write(c.fd, c.out.as_ptr() as *const libc::c_void, c.out.len()) };
                if w > 0 {
                    c.out.drain(..w as usize);
                } else if w < 0 && std::io::Error::last_os_error().kind() != std::io::ErrorKind::WouldBlock {
                    dead.push(i);
                    continue;
                }
            }
            if c.out.len() > 8 << 20 {
                dead.push(i);
            }
        }
        dead.sort_unstable();
        dead.dedup();
        changed |= !dead.is_empty();
        for i in dead.into_iter().rev() {
            unsafe { libc::close(clients[i].fd) };
            clients.remove(i);
            excl_reply.retain(|&j| j != i);
            for j in &mut excl_reply {
                if *j > i {
                    *j -= 1;
                }
            }
        }
        if changed {
            rate = settle(col, &clients);
            // A new ask (or a client gone with its ask) moves the next beat: sooner, never past the whole beat.
            next = next.min(next_beat(mono_ms(), next_whole, rate));
        }
        if !excl_reply.is_empty() {
            excl_reply.sort_unstable();
            excl_reply.dedup();
            let snap = col.exclude_snapshot();
            for i in excl_reply {
                send(&mut clients[i], &snap);
            }
        }
    }
    0
}

/// Returns true when the client wants an `exclude` snapshot sent once `settle` has applied any new rules.
fn handle(col: &mut Collector, c: &mut Client, v: &Value) -> bool {
    let words =
        |v: &Value| v.as_array().map(|a| a.iter().filter_map(|w| w.as_str().map(String::from)).collect::<Vec<_>>());
    match v["cmd"].as_str() {
        Some("quiet") => {
            if !std::mem::replace(&mut c.quiet, true) {
                c.every = 0;
            }
            c.draws = words(&v["draws"]).unwrap_or_default();
        }
        Some("tick") => c.asked = true,
        Some("rate") => {
            let was = std::mem::replace(&mut c.every, on_ladder(col.beat_ms, v["ms"].as_u64().unwrap_or(0)));
            if c.quiet {
                c.asked |= c.follows() && (was == 0 || c.every < was);
            } else {
                // the first protocol has a tick a beat at least
                c.every = if c.follows() { c.every.min(col.beat_ms) } else { col.beat_ms };
            }
        }
        Some("watch") => {
            let cols = words(&v["cols"]);
            let col_of = |n: &str| cols.as_ref().is_none_or(|l| l.iter().any(|w| w == n));
            let new = v["procs"].as_bool().unwrap_or(false).then(|| Ask {
                io: col_of("io"),
                net: col_of("net"),
                fds: col_of("gpu"),
            });
            let sensors = v["sensors"].as_bool().unwrap_or(false);
            if new.is_some() && c.procs.is_none() {
                // It has seen no process: everybody gets every one as new on the next tick (upserts on the client side).
                col.procs.reset();
            }
            // what comes into view comes at once
            c.asked |= c.quiet && c.follows() && ((new.is_some() && new != c.procs) || (sensors && !c.sensors));
            (c.procs, c.sensors) = (new, sensors);
        }
        Some("open") => c.open = v["on"].as_bool().unwrap_or(false),
        Some("gpuWatch") => col.set_gpu_watch(crate::guard::WatchCfg::clamped(
            v["busyPct"].as_f64(),
            v["windowS"].as_f64(),
            v["resumeS"].as_f64(),
        )),
        Some("detail") => {
            let mut d =
                crate::procs::detail(&col.roots, v["pid"].as_u64().unwrap_or(0) as u32, crate::cpu::uptime(&col.roots));
            d["t"] = json!("detail");
            send(c, &d);
        }
        Some("signal") => {
            let ans = signal::request(&col.roots, c.uid, v);
            send(c, &ans);
        }
        Some("exclude") => {
            let rs = exclude::parse_rules(&v["rules"]);
            c.exclude = (!rs.is_empty()).then_some(rs);
            return true;
        }
        Some("excludePoll") => {
            return true;
        }
        Some("ping") => send(c, &json!({ "t": "pong", "seq": col.tick })),
        Some("history") => {
            c.out.extend_from_slice(format!("{{\"t\":\"history\",\"len\":{},", col.history.len()).as_bytes());
            col.history.past(0, &mut c.out);
            c.out.extend_from_slice(b"}\n");
        }
        _ => send(c, &json!({ "t": "error", "why": "unknown command" })),
    }
    false
}

/// An ask on the ladder: 250, 500, or so many whole beats (one in between is rounded up: a client never gets more ticks than it asked for).
pub fn on_ladder(beat_ms: u64, ask: u64) -> u64 {
    match ask {
        0 => 0,
        1..=250 => 250,
        251..=500 => 500,
        _ => ask.div_ceil(beat_ms) * beat_ms,
    }
}

/// The next beat after `now`: the whole beat at `next_whole`, or with a rate of sub-beats the one counted back from it.
pub fn next_beat(now: u64, next_whole: u64, rate: Option<u64>) -> u64 {
    match rate {
        Some(ms) if next_whole > now => next_whole - (next_whole - now - 1) / ms * ms,
        _ => next_whole,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_ask_takes_a_step_of_the_ladder() {
        for (ask, want) in
            [(0, 0), (100, 250), (250, 250), (300, 500), (600, 1000), (1000, 1000), (2000, 2000), (2500, 3000)]
        {
            assert_eq!(on_ladder(1000, ask), want, "{ask}");
        }
    }

    #[test]
    fn sub_beats_land_on_the_whole_grid() {
        // a whole beat at 1000, rate 250: 1250, 1500, 1750, then the whole beat at 2000
        let mut b = 1000;
        let mut seen = Vec::new();
        let mut nw = 2000;
        for _ in 0..5 {
            b = next_beat(b, nw, Some(250));
            seen.push(b);
            if b >= nw {
                nw += 1000;
            }
        }
        assert_eq!(seen, vec![1250, 1500, 1750, 2000, 2250]);
        // with nobody who wants them every whole beat comes
        assert_eq!(next_beat(1000, 2000, None), 2000);
        // an ask that arrives mid-second takes the next step on the grid
        assert_eq!(next_beat(1300, 2000, Some(250)), 1500);
    }
}
