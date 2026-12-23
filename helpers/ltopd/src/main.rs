// ltopd [--socket PATH | (systemd socket activation)] [--allow-uid N]... [--beat-ms N] [--history-min N]
//       [--root DIR] [--no-bpf] [--beats N [--procs]]
//
// --root DIR    read a fixture tree (DIR/proc, DIR/sys, DIR/etc, DIR/dev, DIR/fake) instead of the machine
// --beats N     no socket: print N ticks as JSON lines on stdout (tests, the cost probe), --procs with the
//               per-process scan, --rate-ms R beats every R ms (a client's `rate`: whole beats every --beat-ms),
//               --closed as with ltop closed (the GPU watch rule; open otherwise), --attended as with a client
//               connected but not watching processes (the shell with ltop closed: its history connection)
// --nvml-child  NVML's own process, started by the daemon (nvml.rs): never by hand
use ltopd::collect::Collector;
use ltopd::netbpf::NetBpf;
use ltopd::roots::Roots;
use ltopd::server;
use std::io::Write;

fn usage() -> ! {
    eprintln!("usage: ltopd [--socket PATH] [--allow-uid N]... [--beat-ms N] [--history-min N] [--root DIR] [--no-bpf] [--beats N [--procs] [--rate-ms R] [--closed] [--attended]]");
    std::process::exit(2)
}

fn main() {
    if std::env::args().nth(1).as_deref() == Some("--nvml-child") {
        std::process::exit(ltopd::nvml::child_main());
    }
    let mut args = std::env::args().skip(1);
    let mut socket: Option<String> = None;
    let mut allow: Vec<u32> = Vec::new();
    let mut beat_ms = 1000u64;
    let mut hist_min = 30u64;
    let mut root: Option<String> = None;
    let mut bpf = true;
    let mut beats: Option<u64> = None;
    let mut procs = false;
    let mut rate_ms = 0u64;
    let mut closed = false;
    let mut attended = false;
    while let Some(a) = args.next() {
        let mut val = || args.next().unwrap_or_else(|| usage());
        match a.as_str() {
            "--socket" => socket = Some(val()),
            "--allow-uid" => allow.push(val().parse().unwrap_or_else(|_| usage())),
            "--beat-ms" => beat_ms = val().parse().unwrap_or_else(|_| usage()),
            "--history-min" => hist_min = val().parse().unwrap_or_else(|_| usage()),
            "--root" => root = Some(val()),
            "--no-bpf" => bpf = false,
            "--beats" => beats = Some(val().parse().unwrap_or_else(|_| usage())),
            "--procs" => procs = true,
            "--rate-ms" => rate_ms = val().parse().unwrap_or_else(|_| usage()),
            "--closed" => closed = true,
            "--attended" => attended = true,
            "-h" | "--help" => usage(),
            _ => usage(),
        }
    }
    let beat_ms = beat_ms.clamp(250, 10_000);
    let roots = match &root {
        Some(d) => Roots::fixture(std::path::Path::new(d)),
        None => Roots::live(),
    };
    let hist = (hist_min * 60_000 / beat_ms) as usize;
    let mut col = Collector::new(roots, beat_ms, hist);
    if bpf && root.is_none() && unsafe { libc::geteuid() } == 0 {
        match NetBpf::load() {
            Ok(b) => col.bpf = Some(b),
            Err(why) => eprintln!("ltopd: no per-process network: {why}"),
        }
    }
    // Every watched process keeps its stat and io open (procs.rs), beside the system files' cache (util.rs): lift
    // the soft fd limit to the hard one (systemd's default soft limit is 1024).
    unsafe {
        let mut l = libc::rlimit { rlim_cur: 0, rlim_max: 0 };
        if libc::getrlimit(libc::RLIMIT_NOFILE, &mut l) == 0 && l.rlim_cur < l.rlim_max {
            l.rlim_cur = l.rlim_max.min(65536);
            libc::setrlimit(libc::RLIMIT_NOFILE, &l);
        }
    }
    if let Some(n) = beats {
        let out = std::io::stdout();
        let mut out = out.lock();
        let _ = writeln!(out, "{}", col.hello());
        if let Some(b) = col.bpf.as_mut() {
            b.set_attached(procs);
        }
        col.set_open(!closed);
        if std::env::var_os("LTOPD_PROFILE").is_some() {
            col.prof = Some(Default::default());
        }
        let step = if rate_ms > 0 { server::rate_of(beat_ms, [rate_ms].into_iter()) } else { beat_ms };
        let per_whole = (beat_ms / step).max(1);
        for i in 0..n {
            if i > 0 && root.is_none() {
                std::thread::sleep(std::time::Duration::from_millis(step));
            }
            // A fixture's clock steps by the beat, so rates are reproducible.
            let now = if root.is_some() { (i + 1) * step } else { ltopd::util::mono_ms() };
            let t = col.beat_at(now, procs, procs || attended, i % per_whole == 0);
            let _ = writeln!(out, "{t}");
        }
        if let Some(p) = &col.prof {
            for (k, v) in p {
                eprintln!("LTOPD_PROFILE {k} {:.3}", *v as f64 / 1e6 / n as f64);
            }
        }
        return;
    }
    let fd = match (server::activated(), &socket) {
        (Some(fd), _) => fd,
        (None, Some(p)) => server::bind(p).unwrap_or_else(|e| {
            eprintln!("ltopd: cannot listen on {p}: {e}");
            std::process::exit(1)
        }),
        (None, None) => {
            eprintln!("ltopd: no socket (give --socket, or start it from ltopd.socket)");
            std::process::exit(2)
        }
    };
    std::process::exit(server::run(&mut col, server::Opts { listen_fd: fd, allow, beat_ms }));
}
