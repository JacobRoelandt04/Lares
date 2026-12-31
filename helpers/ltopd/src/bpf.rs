// The kernel's side of ltopd (bpf/ltop.bpf.c, loaded with the system's libbpf): one look at every process with one system call,
// each process's network, and aerial's traffic exclusion counters. LOADED once at the start, which needs root (CAP_BPF + CAP_PERFMON)
// and costs nothing while nobody asks; the probes that count the network are ATTACHED only while its columns are shown, and the
// exclusion probes only while a client has active exclusion rules that can match. What a kernel does not take is not there: without the
// look ltopd reads /proc (tasks.rs), without the probes there is no per-process network and the hello says so (the column is "—",
// never 0).
use crate::tasks::{Ask, Raw};
use std::collections::HashMap;

pub const EXCL_MAX_RULES: usize = 64;
pub const EXCL_F_HAS_PID: u32 = 1;
pub const EXCL_F_HAS_DEST: u32 = 2;
pub const EXCL_F_DEST_LAN: u32 = 4;
pub const EXCL_F_DEST_V6: u32 = 8;
pub const EXCL_F_HAS_PORT: u32 = 16;

/// `struct excl_cfg` of bpf/ltop.bpf.c, member for member.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct ExclCfg {
    pub any_pid_mask: u64,
    pub pid_only_mask: u64,
    pub rule_count: u32,
    pub lo_ifindex: u32,
}

/// `struct excl_rule` of bpf/ltop.bpf.c, member for member.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct ExclRule {
    pub flags: u32,
    pub port_lo: u16,
    pub port_hi: u16,
    pub ip4: u32,
    pub ip4_mask: u32,
    pub ip6: [u32; 4],
    pub ip6_mask: [u32; 4],
}

#[cfg(has_bpf)]
pub use on::Bpf;

#[cfg(has_bpf)]
mod on {
    use super::*;
    use std::ffi::{c_char, c_int, c_long, c_void, CStr, CString};

    extern "C" {
        fn bpf_object__open_mem(buf: *const c_void, sz: usize, opts: *const c_void) -> *mut c_void;
        fn bpf_object__load(obj: *mut c_void) -> c_int;
        fn bpf_object__close(obj: *mut c_void);
        fn bpf_object__next_program(obj: *mut c_void, prev: *mut c_void) -> *mut c_void;
        fn bpf_object__find_program_by_name(obj: *mut c_void, name: *const c_char) -> *mut c_void;
        fn bpf_object__find_map_fd_by_name(obj: *mut c_void, name: *const c_char) -> c_int;
        fn bpf_program__set_autoload(prog: *mut c_void, on: bool) -> c_int;
        fn bpf_program__name(prog: *const c_void) -> *const c_char;
        fn bpf_program__type(prog: *const c_void) -> c_int;
        fn bpf_program__fd(prog: *const c_void) -> c_int;
        fn bpf_program__attach(prog: *const c_void) -> *mut c_void;
        fn bpf_link__destroy(link: *mut c_void) -> c_int;
        fn bpf_map_lookup_elem(fd: c_int, key: *const c_void, value: *mut c_void) -> c_int;
        fn bpf_map_update_elem(fd: c_int, key: *const c_void, value: *const c_void, flags: u64) -> c_int;
        fn bpf_map_delete_elem(fd: c_int, key: *const c_void) -> c_int;
        fn bpf_map_get_next_key(fd: c_int, key: *const c_void, next_key: *mut c_void) -> c_int;
        fn libbpf_get_error(ptr: *const c_void) -> c_long;
        fn libbpf_set_print(f: Option<unsafe extern "C" fn(c_int, *const c_char, *mut c_void) -> c_int>)
            -> *mut c_void;
    }

    static OBJECT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/ltop.bpf.o"));
    /// The maps' sizes (max_entries).
    const ROWS: usize = 8192;
    const HELD: usize = 1024;
    const PROBE: c_int = 2; // BPF_PROG_TYPE_KPROBE
    const EXCL_PROGS: [&str; 6] = [
        "excl_tcp_send",
        "excl_udp_send",
        "excl_udp6_send",
        "excl_tx",
        "excl_tcp_rx",
        "excl_udp_rx",
    ];

    pub struct Bpf {
        obj: *mut c_void,
        probes: Vec<*mut c_void>,
        excl_probes: Vec<*mut c_void>,
        bytes: c_int,
        excl: Option<ExclMaps>,
        look: Option<Look>,
    }

    struct ExclMaps {
        cfg: c_int,
        rules: c_int,
        pids: c_int,
        bytes: c_int,
    }

    /// The programs ltopd runs itself, and the maps they fill, mapped here.
    struct Look {
        scan: c_int,
        nodes: c_int,
        rows: *const Raw,
        held: *const [u32; 2],
    }

    /// `struct ask` and `struct whose` of the program.
    #[repr(C)]
    struct Scan {
        io: u32,
        net: u32,
        fds: u32,
        n: u32,
    }
    #[repr(C)]
    struct Whose {
        pid: u32,
        n: u32,
    }

    /// Run a program once (BPF_PROG_TEST_RUN: what the kernel calls running one by hand), its argument in and out.
    fn run<T>(prog: c_int, arg: &mut T) -> bool {
        #[repr(C)]
        #[derive(Default)]
        struct Attr {
            prog_fd: u32,
            retval: u32,
            data_size_in: u32,
            data_size_out: u32,
            data_in: u64,
            data_out: u64,
            repeat: u32,
            duration: u32,
            ctx_size_in: u32,
            ctx_size_out: u32,
            ctx_in: u64,
            ctx_out: u64,
            flags: u32,
            cpu: u32,
            batch_size: u32,
            pad: u32,
        }
        let mut a = Attr {
            prog_fd: prog as u32,
            ctx_size_in: size_of::<T>() as u32,
            ctx_in: arg as *mut T as u64,
            ..Attr::default()
        };
        unsafe { libc::syscall(libc::SYS_bpf, 10, &mut a, size_of::<Attr>()) == 0 }
    }

    fn name(s: &str) -> CString {
        CString::new(s).unwrap()
    }

    fn prog_is_excl(p: *const c_void) -> bool {
        let n = unsafe { bpf_program__name(p) };
        !n.is_null() && unsafe { CStr::from_ptr(n) }.to_bytes().starts_with(b"excl_")
    }

    impl Bpf {
        pub fn load() -> Result<Bpf, String> {
            unsafe { libbpf_set_print(None) };
            // Try full load (look + excl), then degrade gracefully on older kernels.
            Bpf::load_with(true, true)
                .or_else(|why| {
                    Bpf::load_with(true, false)
                        .inspect(|_| eprintln!("ltopd: traffic exclusion eBPF unavailable: {why}"))
                })
                .or_else(|why| {
                    Bpf::load_with(false, true)
                        .inspect(|_| eprintln!("ltopd: processes are read from /proc: {why}"))
                })
                .or_else(|why| {
                    Bpf::load_with(false, false)
                        .inspect(|_| eprintln!("ltopd: processes are read from /proc (no exclusion): {why}"))
                })
        }

        fn load_with(look: bool, excl: bool) -> Result<Bpf, String> {
            unsafe {
                let obj = bpf_object__open_mem(OBJECT.as_ptr() as *const _, OBJECT.len(), std::ptr::null());
                if obj.is_null() || libbpf_get_error(obj) != 0 {
                    return Err("the eBPF object did not open".into());
                }
                let mut b = Bpf {
                    obj,
                    probes: Vec::new(),
                    excl_probes: Vec::new(),
                    bytes: -1,
                    excl: None,
                    look: None,
                };
                for p in ["scan", "nodes"] {
                    bpf_program__set_autoload(bpf_object__find_program_by_name(obj, name(p).as_ptr()), look);
                }
                for p in EXCL_PROGS {
                    bpf_program__set_autoload(bpf_object__find_program_by_name(obj, name(p).as_ptr()), excl);
                }
                let rc = bpf_object__load(obj);
                if rc != 0 {
                    return Err(format!(
                        "the kernel refused the eBPF program ({})",
                        std::io::Error::from_raw_os_error(-rc)
                    ));
                }
                b.bytes = bpf_object__find_map_fd_by_name(obj, name("bytes").as_ptr());
                if excl {
                    let map = |m: &str| bpf_object__find_map_fd_by_name(obj, name(m).as_ptr());
                    let (cfg, rules, pids, bytes) =
                        (map("excl_cfg"), map("excl_rules"), map("excl_pids"), map("excl_bytes"));
                    if cfg >= 0 && rules >= 0 && pids >= 0 && bytes >= 0 {
                        b.excl = Some(ExclMaps { cfg, rules, pids, bytes });
                    }
                }
                if look {
                    let prog = |p: &str| bpf_program__fd(bpf_object__find_program_by_name(obj, name(p).as_ptr()));
                    b.look = Some(Look {
                        scan: prog("scan"),
                        nodes: prog("nodes"),
                        rows: b.mapped("rows", ROWS)?,
                        held: b.mapped("held", HELD)?,
                    });
                    // The members are found by name, whatever this kernel does with them: what the look says of ltopd itself must be what
                    // /proc says.
                    let me = crate::tasks::from_proc(&crate::roots::Roots::live(), std::process::id(), true)
                        .ok_or("no /proc/self")?;
                    let n = b.scan(&Ask { io: true, ..Ask::default() }).unwrap_or(0);
                    if !b.rows(n).iter().any(|r| r.same_as(&me)) {
                        return Err("the look and /proc disagree".into());
                    }
                }
                Ok(b)
            }
        }

        /// A map's entries, as memory.
        unsafe fn mapped<T>(&self, map: &str, entries: usize) -> Result<*const T, String> {
            let fd = bpf_object__find_map_fd_by_name(self.obj, name(map).as_ptr());
            let p =
                libc::mmap(std::ptr::null_mut(), entries * size_of::<T>(), libc::PROT_READ, libc::MAP_SHARED, fd, 0);
            if p == libc::MAP_FAILED {
                return Err(format!("no memory of the map {map}"));
            }
            Ok(p as *const T)
        }

        /// Whether this kernel takes the looks (`scan`, `nodes`).
        pub fn looks(&self) -> bool {
            self.look.is_some()
        }

        /// Whether traffic exclusion eBPF probes are loaded.
        pub fn excl_supported(&self) -> bool {
            self.excl.is_some()
        }

        /// Look at every process: how many there are. None: this kernel does not take the look, or there are more than it has room for.
        pub fn scan(&mut self, ask: &Ask) -> Option<usize> {
            let l = self.look.as_ref()?;
            let mut a = Scan { io: ask.io as u32, net: ask.net as u32, fds: ask.fds as u32, n: 0 };
            (run(l.scan, &mut a) && a.n as usize <= ROWS).then_some(a.n as usize)
        }

        /// The first `n` of the last look, in the order they were born.
        pub fn rows(&self, n: usize) -> &[Raw] {
            self.look.as_ref().map_or(&[], |l| unsafe { std::slice::from_raw_parts(l.rows, n.min(ROWS)) })
        }

        /// The GPU nodes a process has open: (descriptor, major, minor). None as in `scan`.
        pub fn nodes(&self, pid: u32) -> Option<impl Iterator<Item = (u32, u32, u32)> + '_> {
            let l = self.look.as_ref()?;
            let mut a = Whose { pid, n: 0 };
            let held = run(l.nodes, &mut a)
                .then(|| unsafe { std::slice::from_raw_parts(l.held, (a.n as usize).min(HELD)) })?;
            Some(held.iter().map(|[fd, rdev]| (*fd, rdev >> 20, rdev & 0xfffff)))
        }

        /// Whether ltop's per-process network is counted from now on.
        pub fn count_net(&mut self, on: bool) {
            if on != self.probes.is_empty() {
                return;
            }
            unsafe {
                for l in self.probes.drain(..) {
                    bpf_link__destroy(l);
                }
                let mut p = std::ptr::null_mut();
                while on {
                    p = bpf_object__next_program(self.obj, p);
                    if p.is_null() {
                        break;
                    }
                    if bpf_program__type(p) != PROBE || prog_is_excl(p) {
                        continue;
                    }
                    let l = bpf_program__attach(p);
                    if !l.is_null() && libbpf_get_error(l) == 0 {
                        self.probes.push(l);
                    }
                }
            }
        }

        /// Whether aerial's traffic exclusion probes are attached.
        pub fn count_excl(&mut self, on: bool) {
            if self.excl.is_none() || on != self.excl_probes.is_empty() {
                return;
            }
            unsafe {
                for l in self.excl_probes.drain(..) {
                    bpf_link__destroy(l);
                }
                let mut p = std::ptr::null_mut();
                while on {
                    p = bpf_object__next_program(self.obj, p);
                    if p.is_null() {
                        break;
                    }
                    if bpf_program__type(p) != PROBE || !prog_is_excl(p) {
                        continue;
                    }
                    let l = bpf_program__attach(p);
                    if !l.is_null() && libbpf_get_error(l) == 0 {
                        self.excl_probes.push(l);
                    }
                }
            }
        }

        pub fn set_excl_rules(&self, cfg: &ExclCfg, rules: &[ExclRule]) {
            let Some(m) = &self.excl else { return };
            unsafe {
                for (i, r) in rules.iter().take(EXCL_MAX_RULES).enumerate() {
                    let k = i as u32;
                    bpf_map_update_elem(m.rules, &k as *const u32 as *const _, r as *const ExclRule as *const _, 0);
                }
                let z = 0u32;
                bpf_map_update_elem(m.cfg, &z as *const u32 as *const _, cfg as *const ExclCfg as *const _, 0);
            }
        }

        pub fn sync_excl_pids(&self, want: &HashMap<u32, u64>, prev: &mut HashMap<u32, u64>) {
            let Some(m) = &self.excl else {
                prev.clear();
                return;
            };
            prev.retain(|pid, _| {
                if want.contains_key(pid) {
                    return true;
                }
                unsafe { bpf_map_delete_elem(m.pids, pid as *const u32 as *const _) };
                false
            });
            for (&pid, &mask) in want {
                if prev.get(&pid) != Some(&mask) {
                    unsafe {
                        bpf_map_update_elem(m.pids, &pid as *const u32 as *const _, &mask as *const u64 as *const _, 0);
                    }
                    prev.insert(pid, mask);
                }
            }
        }

        pub fn excl_bytes(&self) -> HashMap<u32, (u64, u64)> {
            let mut out = HashMap::new();
            let Some(m) = &self.excl else { return out };
            let mut key: u32;
            let mut next: u32 = 0;
            let mut cur_ptr: *const c_void = std::ptr::null();
            unsafe {
                while bpf_map_get_next_key(m.bytes, cur_ptr, &mut next as *mut u32 as *mut _) == 0 {
                    let mut v = [0u64; 2];
                    if bpf_map_lookup_elem(m.bytes, &next as *const u32 as *const _, v.as_mut_ptr() as *mut _) == 0 {
                        out.insert(next, (v[0], v[1]));
                    }
                    key = next;
                    cur_ptr = &key as *const u32 as *const _;
                }
            }
            out
        }

        /// The bytes a process has taken from and handed to the network while they were counted.
        pub fn net_of(&self, pid: u32) -> Option<(u64, u64)> {
            let mut v = [0u64; 2];
            let rc =
                unsafe { bpf_map_lookup_elem(self.bytes, &pid as *const u32 as *const _, v.as_mut_ptr() as *mut _) };
            (rc == 0).then_some((v[0], v[1]))
        }
    }

    impl Drop for Bpf {
        fn drop(&mut self) {
            unsafe {
                for l in self.probes.drain(..) {
                    bpf_link__destroy(l);
                }
                for l in self.excl_probes.drain(..) {
                    bpf_link__destroy(l);
                }
                if let Some(l) = &self.look {
                    libc::munmap(l.rows as *mut _, ROWS * size_of::<Raw>());
                    libc::munmap(l.held as *mut _, HELD * 8);
                }
                bpf_object__close(self.obj);
            }
        }
    }
}

/// Built without clang or libbpf's headers (build.rs).
#[cfg(not(has_bpf))]
pub struct Bpf;

#[cfg(not(has_bpf))]
impl Bpf {
    pub fn load() -> Result<Bpf, String> {
        Err("built without eBPF".into())
    }
    pub fn looks(&self) -> bool {
        false
    }
    pub fn excl_supported(&self) -> bool {
        false
    }
    pub fn scan(&mut self, _: &Ask) -> Option<usize> {
        None
    }
    pub fn rows(&self, _: usize) -> &[Raw] {
        &[]
    }
    pub fn nodes(&self, _: u32) -> Option<std::iter::Empty<(u32, u32, u32)>> {
        None
    }
    pub fn count_net(&mut self, _: bool) {}
    pub fn count_excl(&mut self, _: bool) {}
    pub fn set_excl_rules(&self, _: &ExclCfg, _: &[ExclRule]) {}
    pub fn sync_excl_pids(&self, _: &HashMap<u32, u64>, prev: &mut HashMap<u32, u64>) {
        prev.clear();
    }
    pub fn excl_bytes(&self) -> HashMap<u32, (u64, u64)> {
        HashMap::new()
    }
    pub fn net_of(&self, _: u32) -> Option<(u64, u64)> {
        None
    }
}
