// ltopd [--socket PATH | (systemd socket activation)] [--allow-uid N]... [--beat-ms N] [--history-min N] [--root DIR] [--no-bpf]
//
// --root DIR       read a fixture tree (DIR/proc, DIR/sys, DIR/etc, DIR/dev, DIR/fake) instead of the machine
// --no-bpf         without the kernel's own look at the processes (bpf.rs): /proc is read, no network of theirs is counted
// --nvml-child     NVML's own process, started by the daemon (nvml.rs): never by hand
// LTOPD_PROFILE=1  at its end, the CPU time of each part of a beat (tools/dev/perf/ltop_cost.py --profile)
use ltopd::bpf::Bpf;
use ltopd::collect::Collector;
use ltopd::roots::Roots;
use ltopd::server;

fn usage() -> ! {
    eprintln!(
        "usage: ltopd [--socket PATH] [--allow-uid N]... [--beat-ms N] [--history-min N] [--root DIR] [--no-bpf]"
    );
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
    while let Some(a) = args.next() {
        let mut val = || args.next().unwrap_or_else(|| usage());
        match a.as_str() {
            "--socket" => socket = Some(val()),
            "--allow-uid" => allow.push(val().parse().unwrap_or_else(|_| usage())),
            "--beat-ms" => beat_ms = val().parse().unwrap_or_else(|_| usage()),
            "--history-min" => hist_min = val().parse().unwrap_or_else(|_| usage()),
            "--root" => root = Some(val()),
            "--no-bpf" => bpf = false,
            _ => usage(),
        }
    }
    let beat_ms = beat_ms.clamp(250, 10_000);
    let roots = match &root {
        Some(d) => Roots::fixture(std::path::Path::new(d)),
        None => Roots::live(),
    };
    let mut col = Collector::new(roots, beat_ms, (hist_min * 60_000 / beat_ms) as usize);
    if std::env::var_os("LTOPD_PROFILE").is_some() {
        col.prof = Some(Default::default());
    }
    if bpf && root.is_none() && unsafe { libc::geteuid() } == 0 {
        match Bpf::load() {
            Ok(b) => col.bpf = Some(b),
            Err(why) => eprintln!("ltopd: no per-process network, and the processes are read from /proc: {why}"),
        }
    }
    // Processes read from /proc keep their files open (tasks.rs): lift the soft fd limit to the hard one (systemd's default soft limit is
    // 1024).
    unsafe {
        let mut l = libc::rlimit { rlim_cur: 0, rlim_max: 0 };
        if libc::getrlimit(libc::RLIMIT_NOFILE, &mut l) == 0 && l.rlim_cur < l.rlim_max {
            l.rlim_cur = l.rlim_max.min(65536);
            libc::setrlimit(libc::RLIMIT_NOFILE, &l);
        }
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
    let code = server::run(&mut col, server::Opts { listen_fd: fd, allow, beat_ms });
    for (part, us) in col.profile() {
        eprintln!("LTOPD_PROFILE {part} {us:.1}");
    }
    std::process::exit(code);
}
