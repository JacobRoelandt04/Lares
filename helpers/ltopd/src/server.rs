// The daemon's loop: one beat clock, a unix socket of JSON lines, clients checked by SO_PEERCRED.
//
//   client -> ltopd   {"cmd":"watch","procs":true}     the per-process scan runs while any client watches
//                     {"cmd":"history"}                -> {"t":"history","len":N,"series":{name:[...]}}
//                     {"cmd":"detail","pid":N}         -> {"t":"detail",...}
//                     {"cmd":"signal","pid":N,"sig":15,"id":"x"[,"password":"..."]}  -> {"t":"signal",...}
//                     {"cmd":"rate","ms":250}           beats this often while the client asks (250, 500 or the
//                                                      beat; 0 takes the ask back); history stays one a whole beat
//                     {"cmd":"open","on":true}         ltop is open on this client (dropped with the client): while
//                                                      any client is open the GPUs are read whenever the guard allows;
//                                                      with none, a dGPU is let go at once unless it is busy
//                     {"cmd":"gpuWatch","busyPct":30,"windowS":60,"resumeS":10}   the watch rule's numbers
//                                                      (config/ltop.jsonc `gpuWatch`, clamped to its spec; these
//                                                      defaults until a client sends one; the last one sent wins)
//   ltopd -> client   {"t":"hello",...} at connect, {"t":"tick",...} every beat
//
// The contract is docs/contracts/ltop.md. A client that does not read is dropped once 8 MiB wait for it.
use crate::collect::Collector;
use crate::signal;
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
    procs: bool,
    rate: u64,
    open: bool,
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
    let mut s = serde_json::to_vec(v).unwrap_or_default();
    s.push(b'\n');
    c.out.extend_from_slice(&s);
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
    let start = mono_ms();
    let mut next = start;
    // The whole beats' grid; a faster rate asked by a client puts sub-beats on it, whole beats stay where they were.
    let mut next_whole = start;
    while !STOP.load(Ordering::SeqCst) {
        let now = mono_ms();
        if now >= next {
            let watching = clients.iter().any(|c| c.procs);
            if let Some(b) = col.bpf.as_mut() {
                b.set_attached(watching);
            }
            let whole = now >= next_whole;
            col.set_open(clients.iter().any(|c| c.open));
            let tick = col.beat_at(now, watching, !clients.is_empty(), whole);
            if !clients.is_empty() {
                let mut line = serde_json::to_vec(&tick).unwrap_or_default();
                line.push(b'\n');
                for c in clients.iter_mut() {
                    c.out.extend_from_slice(&line);
                }
            }
            if col.tick % 30 == 0 {
                if let Some(b) = col.bpf.as_mut() {
                    let r = col.roots.clone();
                    b.forget(&|pid| r.proc_path(&pid.to_string()).exists());
                }
            }
            // The next beat on the grid (a late beat does not shift the ones after it).
            while next_whole <= now {
                next_whole += o.beat_ms;
            }
            next = next_beat(now, next_whole, effective_rate(o.beat_ms, &clients));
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
        if pfds[0].revents & libc::POLLIN != 0 {
            loop {
                let fd = unsafe { libc::accept4(o.listen_fd, std::ptr::null_mut(), std::ptr::null_mut(), libc::SOCK_CLOEXEC | libc::SOCK_NONBLOCK) };
                if fd < 0 {
                    break;
                }
                match peer_uid(fd) {
                    Some(uid) if uid == 0 || o.allow.contains(&uid) => {
                        let mut c = Client { fd, uid, inbuf: Vec::new(), out: Vec::new(), procs: false, rate: 0, open: false };
                        send(&mut c, &col.hello());
                        clients.push(c);
                    }
                    _ => unsafe {
                        libc::close(fd);
                    },
                }
            }
        }
        let mut dead = Vec::new();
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
                        handle(col, c, &v);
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
        for i in dead.into_iter().rev() {
            unsafe { libc::close(clients[i].fd) };
            clients.remove(i);
        }
        // A new ask (or a client gone with its ask) moves the next beat: sooner, never past the whole beat.
        let want = next_beat(mono_ms(), next_whole, effective_rate(o.beat_ms, &clients));
        if want < next {
            next = want;
        }
    }
    0
}

fn handle(col: &mut Collector, c: &mut Client, v: &Value) {
    match v["cmd"].as_str() {
        Some("watch") => {
            let want = v["procs"].as_bool().unwrap_or(false);
            if want && !c.procs {
                // Everybody gets every process as new on the next beat (upserts on the client side).
                col.procs.reset();
            }
            c.procs = want;
        }
        Some("history") => {
            let mut h = col.history.dump();
            h["t"] = json!("history");
            h["seq"] = json!(col.tick);
            send(c, &h);
        }
        Some("detail") => {
            let pid = v["pid"].as_u64().unwrap_or(0) as u32;
            let mut d = col.procs.detail(&col.roots, pid, crate::cpu::uptime(&col.roots));
            d["t"] = json!("detail");
            send(c, &d);
        }
        Some("signal") => {
            let ans = signal::request(&col.roots, c.uid, v);
            send(c, &ans);
        }
        Some("ping") => send(c, &json!({ "t": "pong", "seq": col.tick })),
        Some("rate") => c.rate = v["ms"].as_u64().unwrap_or(0),
        Some("open") => c.open = v["on"].as_bool().unwrap_or(false),
        Some("gpuWatch") => col.set_gpu_watch(crate::guard::WatchCfg::clamped(
            v["busyPct"].as_f64(),
            v["windowS"].as_f64(),
            v["resumeS"].as_f64(),
        )),
        _ => send(c, &json!({ "t": "error", "why": "unknown command" })),
    }
}

/// The beat while clients ask: the fastest ask, on the ladder 250 / 500 / the beat (an ask in between is rounded
/// up to the next step: a client never gets more beats than it asked for), never slower than the beat itself.
fn effective_rate(beat_ms: u64, clients: &[Client]) -> u64 {
    rate_of(beat_ms, clients.iter().map(|c| c.rate))
}

pub fn rate_of(beat_ms: u64, asks: impl Iterator<Item = u64>) -> u64 {
    let mut best = beat_ms;
    for a in asks {
        if a == 0 {
            continue;
        }
        let step = if a <= 250 { 250 } else if a <= 500 { 500 } else { beat_ms };
        best = best.min(step.max(1));
    }
    best
}

/// The next beat after `now`: the whole beat at `next_whole`, or a sub-beat `rate` apart counted back from it.
pub fn next_beat(now: u64, next_whole: u64, rate: u64) -> u64 {
    if next_whole <= now {
        return next_whole;
    }
    let rate = rate.max(1);
    let j = (next_whole - now - 1) / rate;
    next_whole - j * rate
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_fastest_ask_wins_on_the_ladder() {
        assert_eq!(rate_of(1000, [].into_iter()), 1000);
        assert_eq!(rate_of(1000, [0, 0].into_iter()), 1000);
        assert_eq!(rate_of(1000, [500, 0].into_iter()), 500);
        assert_eq!(rate_of(1000, [500, 250].into_iter()), 250);
        assert_eq!(rate_of(1000, [100].into_iter()), 250);
        assert_eq!(rate_of(1000, [300].into_iter()), 500);
        assert_eq!(rate_of(1000, [2000].into_iter()), 1000);
    }

    #[test]
    fn sub_beats_land_on_the_whole_grid() {
        // a whole beat at 1000, rate 250: 1250, 1500, 1750, then the whole beat at 2000
        let mut b = 1000;
        let mut seen = Vec::new();
        let mut nw = 2000;
        for _ in 0..5 {
            b = next_beat(b, nw, 250);
            seen.push(b);
            if b >= nw {
                nw += 1000;
            }
        }
        assert_eq!(seen, vec![1250, 1500, 1750, 2000, 2250]);
        // at the beat itself nothing changes
        assert_eq!(next_beat(1000, 2000, 1000), 2000);
        // an ask that arrives mid-second takes the next step on the grid
        assert_eq!(next_beat(1300, 2000, 250), 1500);
    }
}
