// The eBPF look at every process (bpf/ltop.bpf.c) against /proc, on the machine it runs on: root only, skipped for anybody else (the
// cargo test of a normal run). As root nothing is changed: it reads, and starts a few children of its own. Run it in a small virtual
// machine rather than on a desktop: docs/ltop.md "Checks".
//
// BPFTEST_NODE=/dev/dri/renderD128: that node exists and may be opened (a machine with vgem loaded); without it the GPU nodes are not looked at.
use ltopd::bpf::{Bpf, ExclCfg, ExclRule};
use ltopd::exclude::{parse_rules, Rule};
use ltopd::gpu::Pmu;
use ltopd::roots::Roots;
use ltopd::tasks::{from_proc, Ask, Raw, Tasks};
use serde_json::json;
use std::collections::HashMap;
use std::fs::File;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::os::fd::AsRawFd;
use std::os::unix::process::CommandExt;
use std::process::{Child, Command};
use std::time::{Duration, Instant};

struct Killed(Child);

impl Drop for Killed {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn root() -> bool {
    let yes = unsafe { libc::geteuid() } == 0;
    if !yes {
        eprintln!("skipped: not root");
    }
    yes
}

fn sleep(ms: u64) {
    std::thread::sleep(Duration::from_millis(ms));
}

fn of(rows: &[Raw], pid: u32) -> Raw {
    *rows.iter().find(|r| r.pid == pid).unwrap_or_else(|| panic!("no {pid} in the look"))
}

const EVERY: Ask = Ask { io: true, net: true, fds: true };

/// One test: the programs are loaded once, and what one part starts another sees.
#[test]
fn the_look_says_what_proc_says() {
    if !root() {
        return;
    }
    let mut b = Bpf::load().expect("the programs load");
    let me = std::process::id();
    let n = b.scan(&EVERY).expect("this kernel takes the look");
    assert!(n > 0);

    // children in every state there is a letter for
    let sleeper = Killed(Command::new("sleep").arg("60").uid(1000).spawn().unwrap());
    let nice = Killed(
        unsafe {
            Command::new("sleep")
                .arg("60")
                .pre_exec(
                    || if libc::setpriority(0, 0, 7) == 0 { Ok(()) } else { Err(std::io::Error::last_os_error()) },
                )
                .spawn()
        }
        .unwrap(),
    );
    let stopped = Killed(Command::new("sleep").arg("60").spawn().unwrap());
    unsafe { libc::kill(stopped.0.id() as i32, libc::SIGSTOP) };
    let zombie = Killed(Command::new("true").spawn().unwrap());
    let busy = Killed(Command::new("sh").args(["-c", "while :; do :; done"]).spawn().unwrap());
    let written = std::env::temp_dir().join(format!("ltopd-bpf-{me}"));
    let writes = Killed(
        Command::new("sh")
            .args([
                "-c",
                &format!("dd if=/dev/zero of={} bs=64k count=16 conv=fsync 2>/dev/null; sleep 60", written.display()),
            ])
            .spawn()
            .unwrap(),
    );
    // threads of this one, of which one has ended: its time counts still
    std::thread::spawn(|| {
        let t = Instant::now();
        while t.elapsed() < Duration::from_millis(300) {}
    })
    .join()
    .unwrap();
    for _ in 0..3 {
        std::thread::spawn(|| sleep(60_000));
    }
    // shared memory of its own: 32 MB, twice what two looks may differ by
    let shared = unsafe {
        libc::mmap(
            std::ptr::null_mut(),
            32 << 20,
            libc::PROT_READ | libc::PROT_WRITE,
            libc::MAP_SHARED | libc::MAP_ANONYMOUS,
            -1,
            0,
        )
    };
    assert_ne!(shared, libc::MAP_FAILED);
    unsafe { std::ptr::write_bytes(shared as *mut u8, 7, 32 << 20) };
    sleep(300);

    let r = Roots::live();
    let n = b.scan(&EVERY).unwrap();
    let rows = b.rows(n).to_vec();
    let mut pids: Vec<u32> = ltopd::util::list_dir(&r.proc_).iter().filter_map(|n| n.parse().ok()).collect();
    pids.sort_unstable();
    let mut seen: Vec<u32> = rows.iter().map(|r| r.pid).collect();
    seen.sort_unstable();
    assert_eq!(seen, pids, "a process too many or too few");
    let mut compared = 0;
    for raw in &rows {
        let Some(p) = from_proc(&r, raw.pid, true) else { continue };
        assert!(raw.same_as(&p), "\n  look  {raw:?}\n  /proc {p:?}");
        assert!(raw.state == p.state || raw.pid == me || raw.kernel, "state: {raw:?} {p:?}");
        assert_eq!((raw.read, raw.written), (p.read, p.written), "disks: {raw:?} {p:?}");
        let status = std::fs::read_to_string(format!("/proc/{}/status", raw.pid)).unwrap_or_default();
        let uid = status
            .lines()
            .find(|l| l.starts_with("Uid:"))
            .and_then(|l| l.split_ascii_whitespace().nth(1))
            .map(String::from);
        assert_eq!(uid, Some(raw.uid.to_string()), "{raw:?}");
        compared += 1;
    }
    println!("{compared} processes the same, {} threads", rows.iter().map(|r| r.threads).sum::<u32>());
    assert_eq!((of(&rows, sleeper.0.id()).uid, of(&rows, sleeper.0.id()).state), (1000, b'S'));
    assert_eq!(of(&rows, nice.0.id()).nice, 7);
    assert_eq!(of(&rows, stopped.0.id()).state, b'T');
    assert_eq!(of(&rows, zombie.0.id()).state, b'Z');
    assert_eq!(of(&rows, busy.0.id()).state, b'R');
    assert!(of(&rows, busy.0.id()).ran_ns > 200_000_000, "{:?}", of(&rows, busy.0.id()));
    let mine = of(&rows, me);
    assert!(mine.threads >= 4 && mine.ran_ns > 290_000_000, "the ended thread's time is gone: {mine:?}");
    assert!(rows.iter().any(|r| r.kernel && r.ppid == 2), "kernel threads");
    let _ = (std::fs::remove_file(&written), &writes);

    // which descriptors are open, as one number
    let fds = |b: &mut Bpf| {
        let n = b.scan(&EVERY).unwrap();
        of(b.rows(n), me).fds
    };
    let before = fds(&mut b);
    let f = File::open("/proc/self/stat").unwrap();
    assert_ne!(fds(&mut b), before, "a file was opened");
    drop(f);
    assert_eq!(fds(&mut b), before, "and closed");
    let n = b.scan(&Ask::default()).unwrap();
    assert_eq!((of(b.rows(n), me).fds, of(b.rows(n), me).io), (0, false), "not asked for, not told");

    // the network: only while it is counted
    let net = |b: &mut Bpf| {
        let n = b.scan(&EVERY).unwrap();
        let r = of(b.rows(n), me);
        r.net.then_some((r.rx, r.tx))
    };
    let talk = |bytes: usize| {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let mut a = TcpStream::connect(l.local_addr().unwrap()).unwrap();
        let mut c = l.accept().unwrap().0;
        a.write_all(&vec![7; bytes]).unwrap();
        c.read_exact(&mut vec![0; bytes]).unwrap();
        let u = UdpSocket::bind("127.0.0.1:0").unwrap();
        u.send_to(&[1; 500], u.local_addr().unwrap()).unwrap();
        u.recv(&mut [0; 1000]).unwrap();
    };
    talk(10_000);
    assert_eq!(net(&mut b), None, "nobody counts yet");
    b.count_net(true);
    talk(20_000);
    let (rx, tx) = net(&mut b).expect("counted");
    assert!((20_500..21_000).contains(&rx) && (20_500..21_000).contains(&tx), "received {rx}, sent {tx}");
    assert_eq!(b.net_of(me), Some((rx, tx)));
    // Non-blocking recv returning -EAGAIN must NOT inflate rx by +4 GiB (signed int return value on x86_64).
    let nb = UdpSocket::bind("127.0.0.1:0").unwrap();
    nb.set_nonblocking(true).unwrap();
    let _ = nb.recv(&mut [0u8; 64]);
    let _ = nb.recv(&mut [0u8; 64]);
    let (rx_nb, tx_nb) = b.net_of(me).unwrap();
    assert_eq!((rx_nb, tx_nb), (rx, tx), "non-blocking EAGAIN polluted net counts: before=({rx},{tx}) after=({rx_nb},{tx_nb})");
    b.count_net(false);
    talk(30_000);
    assert_eq!(net(&mut b), Some((rx, tx)), "the count stands still once nobody asks");

    // the /proc side of the same, with the counts the kernel has
    let mut t = Tasks::default();
    let from = |b: &mut Bpf| {
        let n = b.scan(&EVERY).unwrap();
        b.rows(n).to_vec()
    };
    let look = from(&mut b);
    let read = t.scan(&r, None, &EVERY, 1000);
    for p in read {
        if let Some(l) = look.iter().find(|l| l.pid == p.pid) {
            assert!(l.same_as(p), "\n  look  {l:?}\n  /proc {p:?}");
        }
    }

    // the GPU's nodes
    assert_eq!(b.nodes(me).unwrap().count(), 0, "none open");
    assert_eq!(b.nodes(u32::MAX >> 1).unwrap().count(), 0, "no such process");
    if let Ok(node) = std::env::var("BPFTEST_NODE") {
        let open: Vec<File> = (0..3).map(|_| File::open(&node).unwrap()).collect();
        let got: Vec<(u32, u32, u32)> = b.nodes(me).unwrap().collect();
        let minor: u32 = node.trim_start_matches(|c: char| !c.is_ascii_digit()).parse().unwrap();
        let want: Vec<(u32, u32, u32)> = open.iter().map(|f| (f.as_raw_fd() as u32, 226, minor)).collect();
        assert_eq!(got, want);
        println!("GPU nodes found: {got:?}");
    }

    // what it costs here
    let ns = |b: &mut Bpf, ask: &Ask| {
        let t = Instant::now();
        for _ in 0..200 {
            b.scan(ask).unwrap();
        }
        t.elapsed().as_nanos() / 200
    };
    println!("a look at {n} processes: {} ns, with everything {} ns", ns(&mut b, &Ask::default()), ns(&mut b, &EVERY));

    // ---- traffic exclusion (real veth interface, LAN vs public IP, IPv4 & IPv6, TCP & UDP, port filter, loopback ignored) ----
    assert!(b.excl_supported(), "exclusion eBPF probes did not load");
    if let Ok(iface) = std::env::var("BPFTEST_IFACE") {
        let ifidx: u32 = std::fs::read_to_string(format!("/sys/class/net/{iface}/ifindex"))
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        let lo_idx: u32 = std::fs::read_to_string("/sys/class/net/lo/ifindex")
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        let netdev = || -> (u64, u64) {
            let txt = std::fs::read_to_string("/proc/net/dev").unwrap();
            for line in txt.lines() {
                if let Some((n, rest)) = line.split_once(':') {
                    if n.trim() == iface {
                        let cols: Vec<u64> = rest.split_whitespace().filter_map(|s| s.parse().ok()).collect();
                        return (cols[0], cols[8]);
                    }
                }
            }
            panic!("iface {iface} not in /proc/net/dev");
        };
        let excl_of = |b: &Bpf| -> (u64, u64) { b.excl_bytes().get(&ifidx).copied().unwrap_or((0, 0)) };
        let apply = |b: &mut Bpf, rules: &[Rule], pids: &[(u32, u64)], prev: &mut HashMap<u32, u64>| {
            let mut any_pid_mask = 0u64;
            let mut pid_only_mask = 0u64;
            for (i, r) in rules.iter().enumerate() {
                let bit = 1u64 << i;
                if !r.has_pid_filter() {
                    any_pid_mask |= bit;
                }
                if r.is_pid_only() {
                    pid_only_mask |= bit;
                }
            }
            let cfg = ExclCfg {
                any_pid_mask,
                pid_only_mask,
                rule_count: rules.len() as u32,
                lo_ifindex: lo_idx,
            };
            let br: Vec<ExclRule> = rules.iter().map(Rule::to_bpf).collect();
            b.set_excl_rules(&cfg, &br);
            let want: HashMap<u32, u64> = pids.iter().copied().collect();
            b.sync_excl_pids(&want, prev);
            b.count_excl(any_pid_mask != 0 || !prev.is_empty());
        };
        let udp_echo = |bind_addr: &str, dest: &str, pkts: usize, sz: usize| {
            let u = UdpSocket::bind(bind_addr).unwrap();
            u.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
            let dst: SocketAddr = dest.parse().unwrap();
            let send = vec![0x42u8; sz];
            let mut recv = vec![0u8; sz + 64];
            for _ in 0..pkts {
                u.send_to(&send, dst).unwrap();
                let n = u.recv(&mut recv).unwrap();
                assert_eq!(n, sz);
            }
        };
        let tcp_echo = |dest: &str, total: usize| {
            let mut s = TcpStream::connect(dest).unwrap();
            s.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
            let payload = vec![0x55u8; total];
            s.write_all(&payload).unwrap();
            s.shutdown(std::net::Shutdown::Write).unwrap();
            let mut got = Vec::with_capacity(total);
            s.read_to_end(&mut got).unwrap();
            assert_eq!(got.len(), total);
        };

        let mut prev_pids = HashMap::new();
        // 1) Process-only rule matching our PID: wire bytes on veth-a must track /proc/net/dev closely for UDP + TCP, and ignore loopback.
        let r_proc = parse_rules(&json!(["me"]));
        apply(&mut b, &r_proc, &[(me, 1)], &mut prev_pids);
        let (nd_rx0, nd_tx0) = netdev();
        let (ex_rx0, ex_tx0) = excl_of(&b);
        udp_echo("192.168.99.1:0", "192.168.99.2:18888", 40, 1000);
        tcp_echo("192.168.99.2:18888", 40_000);
        sleep(50);
        let (nd_rx1, nd_tx1) = netdev();
        let (ex_rx1, ex_tx1) = excl_of(&b);
        let (d_nd_rx, d_nd_tx) = (nd_rx1 - nd_rx0, nd_tx1 - nd_tx0);
        let (d_ex_rx, d_ex_tx) = (ex_rx1 - ex_rx0, ex_tx1 - ex_tx0);
        println!("excl proc-only: netdev=({d_nd_rx}, {d_nd_tx}) excl=({d_ex_rx}, {d_ex_tx})");
        assert!(
            d_ex_tx * 100 >= d_nd_tx * 85 && d_ex_tx * 100 <= d_nd_tx * 108,
            "excl tx out of range: netdev={d_nd_tx} excl={d_ex_tx}"
        );
        assert!(
            d_ex_rx * 100 >= d_nd_rx * 85 && d_ex_rx * 100 <= d_nd_rx * 108,
            "excl rx out of range: netdev={d_nd_rx} excl={d_ex_rx}"
        );
        // Loopback traffic must never be counted on lo or veth-a.
        let (ex_rx_lo0, ex_tx_lo0) = excl_of(&b);
        talk(25_000);
        sleep(30);
        assert_eq!(excl_of(&b), (ex_rx_lo0, ex_tx_lo0), "loopback polluted veth excl");
        assert!(!b.excl_bytes().contains_key(&lo_idx), "loopback appeared in excl_bytes");

        // 2) Process + dest: "lan": excludes 192.168.99.2 and fd00:99::2, does NOT exclude 198.51.100.2 (public).
        let r_lan = parse_rules(&json!([{ "process": "me", "dest": "lan" }]));
        apply(&mut b, &r_lan, &[(me, 1)], &mut prev_pids);
        let (rx0, tx0) = excl_of(&b);
        udp_echo("192.168.99.1:0", "192.168.99.2:18888", 25, 1000);
        tcp_echo("192.168.99.2:18888", 20_000);
        sleep(30);
        let (rx1, tx1) = excl_of(&b);
        assert!(rx1 - rx0 >= 42_000 && tx1 - tx0 >= 42_000, "LAN v4 not excluded: ({}, {})", rx1 - rx0, tx1 - tx0);
        // Public IPv4 on the SAME interface must NOT be excluded!
        udp_echo("198.51.100.1:0", "198.51.100.2:18888", 25, 1000);
        tcp_echo("198.51.100.2:18888", 20_000);
        sleep(30);
        let (rx2, tx2) = excl_of(&b);
        assert_eq!((rx2 - rx1, tx2 - tx1), (0, 0), "public IPv4 was wrongly excluded by dest=lan");
        // IPv6 ULA (LAN) MUST be excluded!
        udp_echo("[fd00:99::1]:0", "[fd00:99::2]:18888", 20, 1000);
        sleep(30);
        let (rx3, tx3) = excl_of(&b);
        assert!(rx3 - rx2 >= 19_000 && tx3 - tx2 >= 19_000, "LAN v6 not excluded: ({}, {})", rx3 - rx2, tx3 - tx2);

        // 3) Any-PID port range rule: port 19999 excluded, port 18888 NOT excluded.
        let r_port = parse_rules(&json!([{ "port": "19998-20000" }]));
        apply(&mut b, &r_port, &[], &mut prev_pids);
        let (rx0, tx0) = excl_of(&b);
        udp_echo("192.168.99.1:0", "192.168.99.2:19999", 20, 1000);
        sleep(30);
        let (rx1, tx1) = excl_of(&b);
        assert!(rx1 - rx0 >= 19_000 && tx1 - tx0 >= 19_000, "port rule did not exclude 19999");
        udp_echo("192.168.99.1:0", "192.168.99.2:18888", 20, 1000);
        sleep(30);
        let (rx2, tx2) = excl_of(&b);
        assert_eq!((rx2 - rx1, tx2 - tx1), (0, 0), "port rule wrongly excluded 18888");

        // 4) Non-matching PID (empty pids, no any_pid rule -> probes detached): nothing excluded.
        apply(&mut b, &r_proc, &[], &mut prev_pids);
        let (rx0, tx0) = excl_of(&b);
        udp_echo("192.168.99.1:0", "192.168.99.2:18888", 20, 1000);
        sleep(30);
        assert_eq!(excl_of(&b), (rx0, tx0), "detached excl probes still counted");
    }
}

#[test]
fn a_group_of_counters_is_one_read() {
    if !root() {
        return;
    }
    // PERF_TYPE_SOFTWARE: the CPU's clock, page faults, context switches, on CPU 0 (i915's engines are opened the same way)
    let p = Pmu::open(1, &[0, 2, 3], 0).expect("the counters open");
    let a = p.counts().expect("one read");
    let t = Instant::now();
    sleep(200);
    let b = p.counts().unwrap();
    let ms = t.elapsed().as_millis() as u64;
    assert_eq!((a.len(), b.len()), (3, 3));
    let clock = (b[0] - a[0]) / 1_000_000;
    assert!(clock.abs_diff(ms) < 50, "{clock} ms of clock in {ms} ms");
}
