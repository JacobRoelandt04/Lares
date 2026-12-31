// NVIDIA through NVML, loaded at run time (dlopen libnvidia-ml.so.1, as btop does): no build dependency, nothing
// on a machine without the driver. NVML's init opens EVERY NVIDIA card, so the GPU collector opens it only while
// every NVIDIA card is to be read (guard.rs: the guard and the watch rule), and lets go the beat that stops being true.
//
// NVML LIVES IN A CHILD PROCESS (`ltopd --nvml-child`, the `Child` below): letting go of the card is ending that
// process, and the kernel closes every fd it held on the card's nodes -- whatever nvmlShutdown leaves open, and
// whatever a dlclose that does not unload (libnvidia-ml stays mapped) keeps in its statics. The user saw ltopd as
// the dGPU's only holder long after a job had ended (feedback/ltop.md "Dgpu being held awake"); a dead process
// holds nothing. A reading is one line each way; a child that does not answer within its deadline is killed (the
// daemon's beat never waits on a card that hangs). The child's comm is the daemon's (`ltopd`), so the guard's
// holder rule ignores it like the daemon itself.
// Ported in part from btop 1.4.8 src/linux/btop_collect.cpp (Gpu::Nvml). Apache-2.0, see NOTICE.
use crate::util::r1;
use serde_json::{json, Value};
use std::ffi::{c_char, c_int, c_uint, c_void, CStr, CString};
use std::io::{BufRead, Write};
use std::os::fd::AsRawFd;

type Dev = *mut c_void;

#[repr(C)]
#[derive(Default)]
struct Util {
    gpu: c_uint,
    memory: c_uint,
}

#[repr(C)]
#[derive(Default)]
struct MemInfo {
    total: u64,
    free: u64,
    used: u64,
}

/// nvmlProcessInfo_t as the _v3 calls fill it (NVML 11.5+).
#[repr(C)]
#[derive(Default, Clone, Copy)]
struct ProcInfo {
    pid: c_uint,
    used: u64,
    gi: c_uint,
    ci: c_uint,
}

#[repr(C)]
#[derive(Default, Clone, Copy)]
struct ProcUtil {
    pid: c_uint,
    ts: u64,
    sm: c_uint,
    mem: c_uint,
    enc: c_uint,
    dec: c_uint,
}

struct Fns {
    init: unsafe extern "C" fn() -> c_int,
    shutdown: unsafe extern "C" fn() -> c_int,
    by_pci: unsafe extern "C" fn(*const c_char, *mut Dev) -> c_int,
    name: unsafe extern "C" fn(Dev, *mut c_char, c_uint) -> c_int,
    util: unsafe extern "C" fn(Dev, *mut Util) -> c_int,
    mem: unsafe extern "C" fn(Dev, *mut MemInfo) -> c_int,
    temp: unsafe extern "C" fn(Dev, c_int, *mut c_uint) -> c_int,
    power: unsafe extern "C" fn(Dev, *mut c_uint) -> c_int,
    limit: unsafe extern "C" fn(Dev, *mut c_uint) -> c_int,
    clock: unsafe extern "C" fn(Dev, c_int, *mut c_uint) -> c_int,
    pstate: unsafe extern "C" fn(Dev, *mut c_int) -> c_int,
    enc: unsafe extern "C" fn(Dev, *mut c_uint, *mut c_uint) -> c_int,
    dec: unsafe extern "C" fn(Dev, *mut c_uint, *mut c_uint) -> c_int,
    fan: Option<unsafe extern "C" fn(Dev, *mut c_uint) -> c_int>,
    procs_g: Option<unsafe extern "C" fn(Dev, *mut c_uint, *mut ProcInfo) -> c_int>,
    procs_c: Option<unsafe extern "C" fn(Dev, *mut c_uint, *mut ProcInfo) -> c_int>,
    putil: Option<unsafe extern "C" fn(Dev, *mut ProcUtil, *mut c_uint, u64) -> c_int>,
}

pub struct Nvml {
    lib: *mut c_void,
    f: Fns,
    last_seen: u64,
}

/// What a card said (of any maker: gpu.rs), by the tick's names. None: it has no such figure.
#[derive(Default, Debug, Clone)]
pub struct Reading {
    pub name: Option<String>,
    pub util: Option<f64>,
    pub mem_util: Option<u32>,
    pub vram_used: Option<u64>,
    pub vram_total: Option<u64>,
    pub temp: Option<u32>,
    pub watts: Option<f64>,
    pub watts_max: Option<f64>,
    pub clock: Option<u32>,
    pub mem_clock: Option<u32>,
    pub pstate: Option<i32>,
    pub enc: Option<u32>,
    pub dec: Option<u32>,
    pub fan: Option<u32>,
    /// pid -> (sm %, vram bytes)
    pub procs: Vec<(u32, Option<u32>, Option<u64>)>,
}

impl Reading {
    /// The figures there are, as the tick has them.
    pub fn figures(&self) -> impl Iterator<Item = (String, Value)> {
        let all = [
            ("util", json!(self.util.map(r1))),
            ("memUtil", json!(self.mem_util)),
            ("vramUsed", json!(self.vram_used)),
            ("vramTotal", json!(self.vram_total)),
            ("tempC", json!(self.temp)),
            ("watts", json!(self.watts.map(r1))),
            ("wattsMax", json!(self.watts_max.map(r1))),
            ("clockMHz", json!(self.clock)),
            ("memClockMHz", json!(self.mem_clock)),
            ("pstate", json!(self.pstate)),
            ("enc", json!(self.enc)),
            ("dec", json!(self.dec)),
            ("fan", json!(self.fan)),
        ];
        all.into_iter().filter(|(_, v)| !v.is_null()).map(|(k, v)| (k.into(), v))
    }

    /// The line the child sends (and a fixture's fake/nvml-<pci>.json): the figures, the card's name and its processes.
    fn to_json(&self) -> Value {
        let rest = [("name".into(), json!(self.name)), ("procs".into(), json!(self.procs))];
        Value::Object(self.figures().chain(rest).collect())
    }

    pub fn from_json(v: &Value) -> Option<Reading> {
        if !v.is_object() {
            return None;
        }
        let u = |k: &str| v.get(k).and_then(|x| x.as_u64());
        Some(Reading {
            name: v.get("name").and_then(|x| x.as_str()).map(String::from),
            util: v.get("util").and_then(|x| x.as_f64()),
            mem_util: u("memUtil").map(|x| x as u32),
            vram_used: u("vramUsed"),
            vram_total: u("vramTotal"),
            temp: u("tempC").map(|x| x as u32),
            watts: v.get("watts").and_then(|x| x.as_f64()),
            watts_max: v.get("wattsMax").and_then(|x| x.as_f64()),
            clock: u("clockMHz").map(|x| x as u32),
            mem_clock: u("memClockMHz").map(|x| x as u32),
            pstate: v.get("pstate").and_then(|x| x.as_i64()).map(|x| x as i32),
            enc: u("enc").map(|x| x as u32),
            dec: u("dec").map(|x| x as u32),
            fan: u("fan").map(|x| x as u32),
            procs: v
                .get("procs")
                .and_then(|x| x.as_array())
                .map(|a| {
                    a.iter()
                        .filter_map(|p| {
                            Some((
                                p.get(0)?.as_u64()? as u32,
                                p.get(1).and_then(|x| x.as_u64()).map(|x| x as u32),
                                p.get(2).and_then(|x| x.as_u64()),
                            ))
                        })
                        .collect()
                })
                .unwrap_or_default(),
        })
    }
}

/// The NVML process, seen from the daemon. Dropping it ends the process (see the file's head).
pub struct Child {
    proc_: std::process::Child,
    stdin: Option<std::process::ChildStdin>,
    out: std::io::BufReader<std::process::ChildStdout>,
    /// Its init answered "ready" (`poll_ready`); until then nothing is asked.
    ready: bool,
    started: u64,
}

/// One line from `r` within `ms`, or None (a timeout, EOF or an error).
fn line_within(r: &mut std::io::BufReader<std::process::ChildStdout>, ms: u64) -> Option<String> {
    let deadline = crate::util::mono_ms() + ms;
    let mut acc = Vec::new();
    loop {
        // What is already buffered first; poll only for more.
        if r.buffer().is_empty() {
            let left = deadline.saturating_sub(crate::util::mono_ms());
            let mut p = libc::pollfd { fd: r.get_ref().as_raw_fd(), events: libc::POLLIN, revents: 0 };
            let n = unsafe { libc::poll(&mut p, 1, left.min(i32::MAX as u64) as i32) };
            if n <= 0 {
                return None;
            }
        }
        let buf = r.fill_buf().ok()?;
        if buf.is_empty() {
            return None;
        }
        if let Some(i) = buf.iter().position(|b| *b == b'\n') {
            acc.extend_from_slice(&buf[..i]);
            r.consume(i + 1);
            return String::from_utf8(acc).ok();
        }
        let n = buf.len();
        acc.extend_from_slice(buf);
        r.consume(n);
        if acc.len() > 1 << 20 {
            return None;
        }
    }
}

impl Child {
    /// Start `ltopd --nvml-child`. It is not waited for: nvmlInit takes 15 ms warm and seconds cold (the library's
    /// first load, a card attaching), and the daemon's beat must not stand still meanwhile. `poll_ready` says when
    /// it can be asked.
    pub fn spawn() -> Option<Child> {
        Child::spawn_with(&std::env::current_exe().ok()?)
    }

    /// The same with the daemon's binary named (a test runs the real `ltopd`).
    pub fn spawn_with(exe: &std::path::Path) -> Option<Child> {
        let mut proc_ = std::process::Command::new(exe)
            .arg("--nvml-child")
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::inherit())
            .spawn()
            .ok()?;
        let stdin = proc_.stdin.take();
        let out = std::io::BufReader::new(proc_.stdout.take()?);
        Some(Child { proc_, stdin, out, ready: false, started: crate::util::mono_ms() })
    }

    /// Whether its init has answered "ready", without waiting (`wait_ms` 0) or within `wait_ms`. A "fail", an EOF
    /// or 10 s without an answer ends it (`alive()` false).
    pub fn poll_ready(&mut self, wait_ms: u64) -> bool {
        if self.ready || !self.alive() {
            return self.ready;
        }
        let mut p = libc::pollfd { fd: self.out.get_ref().as_raw_fd(), events: libc::POLLIN, revents: 0 };
        let n = unsafe { libc::poll(&mut p, 1, wait_ms.min(i32::MAX as u64) as i32) };
        if n > 0 {
            match line_within(&mut self.out, 1000).as_deref() {
                Some("ready") => self.ready = true,
                _ => self.end(),
            }
        } else if crate::util::mono_ms() > self.started + 10_000 {
            self.end();
        }
        self.ready
    }

    /// One card by its PCI address, None when NVML has no answer: what the history keeps; with `more` everything; with `procs` its
    /// processes too. A child that does not answer in 2 s is ended (`alive()` then says so and the collector drops it).
    pub fn read(&mut self, pci: &str, more: bool, procs: bool) -> Option<Reading> {
        if !self.poll_ready(0) {
            return None;
        }
        let w = self.stdin.as_mut()?;
        if writeln!(w, "{pci} {}", more as u8 + 2 * procs as u8).and_then(|_| w.flush()).is_err() {
            self.end();
            return None;
        }
        let Some(l) = line_within(&mut self.out, 2000) else {
            self.end();
            return None;
        };
        Reading::from_json(&serde_json::from_str(&l).ok()?)
    }

    pub fn alive(&self) -> bool {
        self.stdin.is_some()
    }

    /// Ask it to shut NVML down (EOF on its stdin) and wait 300 ms; then kill it. Reaped either way.
    fn end(&mut self) {
        if self.stdin.take().is_some() {
            let deadline = crate::util::mono_ms() + 300;
            while crate::util::mono_ms() < deadline {
                if let Ok(Some(_)) = self.proc_.try_wait() {
                    return;
                }
                std::thread::sleep(std::time::Duration::from_millis(5));
            }
        }
        let _ = self.proc_.kill();
        let _ = self.proc_.wait();
    }

    /// The child process's pid (tests and the log).
    pub fn pid(&self) -> u32 {
        self.proc_.id()
    }
}

impl Drop for Child {
    fn drop(&mut self) {
        self.end();
    }
}

/// `ltopd --nvml-child`: NVML's side. Dies with the daemon (PDEATHSIG), holds no fd of the daemon's but its pipes,
/// answers one JSON line per "<pci> <more: 1 + procs: 2>" line, and shuts NVML down at EOF.
pub fn child_main() -> i32 {
    unsafe {
        libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL as libc::c_ulong, 0, 0, 0);
        if libc::getppid() == 1 {
            return 1;
        }
        // The daemon's listening socket (systemd's fd 3) and anything else not close-on-exec: not ours.
        libc::syscall(libc::SYS_close_range, 3u32, u32::MAX, 0u32);
    }
    let out = std::io::stdout();
    let mut out = out.lock();
    let Some(mut n) = Nvml::open() else {
        let _ = writeln!(out, "fail");
        return 1;
    };
    let _ = writeln!(out, "ready");
    let _ = out.flush();
    let stdin = std::io::stdin();
    for line in stdin.lock().lines() {
        let Ok(line) = line else { break };
        let mut it = line.split_ascii_whitespace();
        let (Some(pci), Some(ask)) = (it.next(), it.next().and_then(|a| a.parse::<u8>().ok())) else { continue };
        let v = n.read(pci, ask & 1 != 0, ask & 2 != 0).map(|r| r.to_json()).unwrap_or(Value::Null);
        if writeln!(out, "{v}").and_then(|_| out.flush()).is_err() {
            break;
        }
    }
    drop(n); // nvmlShutdown, then the process ends
    0
}

unsafe fn sym<T>(lib: *mut c_void, name: &str) -> Option<T> {
    let c = CString::new(name).ok()?;
    let p = libc::dlsym(lib, c.as_ptr());
    if p.is_null() {
        None
    } else {
        Some(std::mem::transmute_copy(&p))
    }
}

impl Nvml {
    /// dlopen + nvmlInit; None when there is no driver or init fails.
    pub fn open() -> Option<Nvml> {
        unsafe {
            let mut lib = std::ptr::null_mut();
            for n in ["libnvidia-ml.so.1", "libnvidia-ml.so"] {
                let c = CString::new(n).unwrap();
                lib = libc::dlopen(c.as_ptr(), libc::RTLD_LAZY);
                if !lib.is_null() {
                    break;
                }
            }
            if lib.is_null() {
                return None;
            }
            let f = Fns {
                init: sym(lib, "nvmlInit_v2")?,
                shutdown: sym(lib, "nvmlShutdown")?,
                by_pci: sym(lib, "nvmlDeviceGetHandleByPciBusId_v2")?,
                name: sym(lib, "nvmlDeviceGetName")?,
                util: sym(lib, "nvmlDeviceGetUtilizationRates")?,
                mem: sym(lib, "nvmlDeviceGetMemoryInfo")?,
                temp: sym(lib, "nvmlDeviceGetTemperature")?,
                power: sym(lib, "nvmlDeviceGetPowerUsage")?,
                limit: sym(lib, "nvmlDeviceGetEnforcedPowerLimit")?,
                clock: sym(lib, "nvmlDeviceGetClockInfo")?,
                pstate: sym(lib, "nvmlDeviceGetPerformanceState")?,
                enc: sym(lib, "nvmlDeviceGetEncoderUtilization")?,
                dec: sym(lib, "nvmlDeviceGetDecoderUtilization")?,
                fan: sym(lib, "nvmlDeviceGetFanSpeed"),
                procs_g: sym(lib, "nvmlDeviceGetGraphicsRunningProcesses_v3"),
                procs_c: sym(lib, "nvmlDeviceGetComputeRunningProcesses_v3"),
                putil: sym(lib, "nvmlDeviceGetProcessUtilization"),
            };
            if (f.init)() != 0 {
                libc::dlclose(lib);
                return None;
            }
            Some(Nvml { lib, f, last_seen: 0 })
        }
    }

    /// One card by its PCI address ("0000:01:00.0").
    pub fn read(&mut self, pci: &str, more: bool, procs: bool) -> Option<Reading> {
        unsafe {
            let c = CString::new(pci).ok()?;
            let mut d: Dev = std::ptr::null_mut();
            if (self.f.by_pci)(c.as_ptr(), &mut d) != 0 {
                return None;
            }
            let mut r = Reading::default();
            let mut buf = [0 as c_char; 96];
            if (self.f.name)(d, buf.as_mut_ptr(), buf.len() as c_uint) == 0 {
                let n = CStr::from_ptr(buf.as_ptr()).to_string_lossy().into_owned();
                r.name = Some(n.replace("NVIDIA", "").replace("(R)", "").replace("(TM)", "").trim().to_string());
            }
            let mut u = Util::default();
            if (self.f.util)(d, &mut u) == 0 {
                r.util = Some(u.gpu as f64);
                r.mem_util = Some(u.memory);
            }
            let mut m = MemInfo::default();
            if (self.f.mem)(d, &mut m) == 0 {
                r.vram_used = Some(m.used);
                r.vram_total = Some(m.total);
            }
            let mut v: c_uint = 0;
            if (self.f.temp)(d, 0, &mut v) == 0 {
                r.temp = Some(v);
            }
            if procs {
                r.procs = self.procs(d);
            }
            if !more {
                return Some(r);
            }
            if (self.f.power)(d, &mut v) == 0 {
                r.watts = Some(v as f64 / 1000.0);
            }
            if (self.f.limit)(d, &mut v) == 0 {
                r.watts_max = Some(v as f64 / 1000.0);
            }
            if (self.f.clock)(d, 0, &mut v) == 0 {
                r.clock = Some(v);
            }
            if (self.f.clock)(d, 2, &mut v) == 0 {
                r.mem_clock = Some(v);
            }
            let mut ps: c_int = 0;
            if (self.f.pstate)(d, &mut ps) == 0 {
                r.pstate = Some(ps);
            }
            let mut per: c_uint = 0;
            if (self.f.enc)(d, &mut v, &mut per) == 0 {
                r.enc = Some(v);
            }
            if (self.f.dec)(d, &mut v, &mut per) == 0 {
                r.dec = Some(v);
            }
            if let Some(fan) = self.f.fan {
                if fan(d, &mut v) == 0 {
                    r.fan = Some(v);
                }
            }
            Some(r)
        }
    }

    unsafe fn procs(&mut self, d: Dev) -> Vec<(u32, Option<u32>, Option<u64>)> {
        let mut out: Vec<(u32, Option<u32>, Option<u64>)> = Vec::new();
        for f in [self.f.procs_g, self.f.procs_c].into_iter().flatten() {
            let mut n: c_uint = 64;
            let mut v = vec![ProcInfo::default(); 64];
            if f(d, &mut n, v.as_mut_ptr()) == 0 {
                for p in v.iter().take(n as usize) {
                    // usedGpuMemory is NVML_VALUE_NOT_AVAILABLE (u64::MAX) without the right to see it.
                    let mem = if p.used == u64::MAX { None } else { Some(p.used) };
                    match out.iter_mut().find(|o| o.0 == p.pid) {
                        Some(o) => o.2 = Some(o.2.unwrap_or(0) + mem.unwrap_or(0)),
                        None => out.push((p.pid, None, mem)),
                    }
                }
            }
        }
        if let Some(pu) = self.f.putil {
            let mut n: c_uint = 128;
            let mut v = vec![ProcUtil::default(); 128];
            if pu(d, v.as_mut_ptr(), &mut n, self.last_seen) == 0 {
                for s in v.iter().take(n as usize) {
                    self.last_seen = self.last_seen.max(s.ts);
                    match out.iter_mut().find(|o| o.0 == s.pid) {
                        Some(o) => o.1 = Some(o.1.unwrap_or(0).max(s.sm)),
                        None => out.push((s.pid, Some(s.sm), None)),
                    }
                }
            }
        }
        out
    }
}

impl Drop for Nvml {
    fn drop(&mut self) {
        unsafe {
            (self.f.shutdown)();
            libc::dlclose(self.lib);
        }
    }
}
