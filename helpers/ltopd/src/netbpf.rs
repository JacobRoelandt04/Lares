// Per-process network through eBPF (bpf/ltop_net.bpf.c, loaded with the system's libbpf). The program is LOADED
// once at start and ATTACHED only while a client watches processes: with ltop closed no probe runs on any send or
// receive. Loading needs root (CAP_BPF + CAP_PERFMON); without it, or without a built object, there is no
// per-process network and the hello says so (the column is "—", never 0).
use std::collections::HashMap;

pub struct NetBpf {
    #[cfg(has_bpf)]
    obj: *mut std::ffi::c_void,
    #[cfg(has_bpf)]
    links: Vec<*mut std::ffi::c_void>,
    #[cfg(has_bpf)]
    map_fd: i32,
    old: HashMap<u32, (u64, u64)>,
    old_ms: u64,
}

#[cfg(has_bpf)]
mod ffi {
    use std::ffi::{c_char, c_int, c_void};
    extern "C" {
        pub fn bpf_object__open_mem(buf: *const c_void, sz: usize, opts: *const c_void) -> *mut c_void;
        pub fn bpf_object__load(obj: *mut c_void) -> c_int;
        pub fn bpf_object__close(obj: *mut c_void);
        pub fn bpf_object__next_program(obj: *const c_void, prev: *mut c_void) -> *mut c_void;
        pub fn bpf_object__find_map_fd_by_name(obj: *const c_void, name: *const c_char) -> c_int;
        pub fn bpf_program__attach(prog: *const c_void) -> *mut c_void;
        pub fn bpf_link__destroy(link: *mut c_void) -> c_int;
        pub fn libbpf_get_error(ptr: *const c_void) -> std::ffi::c_long;
        pub fn bpf_map_get_next_key(fd: c_int, key: *const c_void, next: *mut c_void) -> c_int;
        pub fn bpf_map_lookup_elem(fd: c_int, key: *const c_void, value: *mut c_void) -> c_int;
        pub fn bpf_map_delete_elem(fd: c_int, key: *const c_void) -> c_int;
        pub fn libbpf_set_print(f: Option<unsafe extern "C" fn(c_int, *const c_char, *mut c_void) -> c_int>) -> *mut c_void;
    }
}

#[cfg(has_bpf)]
static OBJECT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/ltop_net.bpf.o"));

impl NetBpf {
    /// Load the program (not attached). None: not built, not root, or the kernel refused it (`why`).
    pub fn load() -> Result<NetBpf, String> {
        #[cfg(not(has_bpf))]
        {
            Err("built without eBPF".into())
        }
        #[cfg(has_bpf)]
        unsafe {
            ffi::libbpf_set_print(None);
            let obj = ffi::bpf_object__open_mem(OBJECT.as_ptr() as *const _, OBJECT.len(), std::ptr::null());
            if obj.is_null() || ffi::libbpf_get_error(obj) != 0 {
                return Err("the eBPF object did not open".into());
            }
            let rc = ffi::bpf_object__load(obj);
            if rc != 0 {
                ffi::bpf_object__close(obj);
                return Err(format!("the kernel refused the eBPF program ({})", std::io::Error::from_raw_os_error(-rc)));
            }
            let name = std::ffi::CString::new("bytes").unwrap();
            let map_fd = ffi::bpf_object__find_map_fd_by_name(obj, name.as_ptr());
            if map_fd < 0 {
                ffi::bpf_object__close(obj);
                return Err("no map in the eBPF object".into());
            }
            Ok(NetBpf { obj, links: Vec::new(), map_fd, old: HashMap::new(), old_ms: 0 })
        }
    }

    pub fn attached(&self) -> bool {
        #[cfg(has_bpf)]
        {
            !self.links.is_empty()
        }
        #[cfg(not(has_bpf))]
        false
    }

    /// Attach (somebody watches) or detach (nobody does). An attach starts from an empty map.
    pub fn set_attached(&mut self, on: bool) {
        #[cfg(has_bpf)]
        unsafe {
            if on == self.attached() {
                return;
            }
            if !on {
                for l in self.links.drain(..) {
                    ffi::bpf_link__destroy(l);
                }
                return;
            }
            self.clear();
            let mut p = ffi::bpf_object__next_program(self.obj, std::ptr::null_mut());
            while !p.is_null() {
                let l = ffi::bpf_program__attach(p);
                if !l.is_null() && ffi::libbpf_get_error(l) == 0 {
                    self.links.push(l);
                }
                p = ffi::bpf_object__next_program(self.obj, p);
            }
        }
        #[cfg(not(has_bpf))]
        let _ = on;
        self.old.clear();
        self.old_ms = 0;
    }

    #[cfg(has_bpf)]
    fn entries(&self) -> Vec<(u32, (u64, u64))> {
        let mut out = Vec::new();
        unsafe {
            let mut cur: Option<u32> = None;
            let mut next: u32 = 0;
            loop {
                let prev: *const u32 = match &cur {
                    Some(k) => k,
                    None => std::ptr::null(),
                };
                if ffi::bpf_map_get_next_key(self.map_fd, prev as *const _, &mut next as *mut u32 as *mut _) != 0 {
                    break;
                }
                let mut v = [0u64; 2];
                if ffi::bpf_map_lookup_elem(self.map_fd, &next as *const u32 as *const _, v.as_mut_ptr() as *mut _) == 0 {
                    out.push((next, (v[0], v[1])));
                }
                cur = Some(next);
                if out.len() > 20000 {
                    break;
                }
            }
        }
        out
    }

    #[cfg(has_bpf)]
    fn clear(&mut self) {
        for (k, _) in self.entries() {
            unsafe { ffi::bpf_map_delete_elem(self.map_fd, &k as *const u32 as *const _) };
        }
    }

    /// pid -> (down B/s, up B/s) since the last call; a process whose count did not move reads 0 while known.
    pub fn rates(&mut self, now_ms: u64) -> HashMap<u32, (u64, u64)> {
        let mut out = HashMap::new();
        #[cfg(has_bpf)]
        {
            if !self.attached() {
                return out;
            }
            let dt = now_ms.saturating_sub(self.old_ms);
            let mut next = HashMap::new();
            for (pid, (rx, tx)) in self.entries() {
                if let Some((orx, otx)) = self.old.get(&pid) {
                    if dt > 0 && self.old_ms > 0 {
                        out.insert(pid, (crate::util::rate(rx, *orx, dt), crate::util::rate(tx, *otx, dt)));
                    }
                } else if self.old_ms > 0 {
                    // New this beat: everything it moved fell inside the last beat.
                    out.insert(pid, (crate::util::rate(rx, 0, dt), crate::util::rate(tx, 0, dt)));
                }
                next.insert(pid, (rx, tx));
            }
            self.old = next;
            self.old_ms = now_ms;
        }
        #[cfg(not(has_bpf))]
        let _ = now_ms;
        out
    }

    /// Drop the counts of processes that no longer exist (the LRU would, eventually).
    pub fn forget(&mut self, alive: &dyn Fn(u32) -> bool) {
        #[cfg(has_bpf)]
        for (pid, _) in self.entries() {
            if !alive(pid) {
                unsafe { ffi::bpf_map_delete_elem(self.map_fd, &pid as *const u32 as *const _) };
                self.old.remove(&pid);
            }
        }
        #[cfg(not(has_bpf))]
        let _ = alive;
    }
}

impl Drop for NetBpf {
    fn drop(&mut self) {
        #[cfg(has_bpf)]
        unsafe {
            for l in self.links.drain(..) {
                ffi::bpf_link__destroy(l);
            }
            ffi::bpf_object__close(self.obj);
        }
    }
}
