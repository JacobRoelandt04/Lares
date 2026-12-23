// Where the daemon reads the machine from. Live: /proc, /sys, /dev, /etc. A test points every root at a
// fixture tree (`--root <dir>` -> <dir>/proc, <dir>/sys, ...), so every collector runs unprivileged on a
// captured or hand-made machine. Things that are not files (statvfs, getifaddrs, perf events, NVML) are only
// asked of the live machine; a fixture answers them from plain files under <dir>/fake/.
use std::path::{Path, PathBuf};

#[derive(Clone, Debug)]
pub struct Roots {
    pub proc_: PathBuf,
    pub sys: PathBuf,
    pub dev: PathBuf,
    pub etc: PathBuf,
    /// Fixture answers for what is not a file (None live).
    pub fake: Option<PathBuf>,
}

impl Roots {
    pub fn live() -> Self {
        Roots { proc_: "/proc".into(), sys: "/sys".into(), dev: "/dev".into(), etc: "/etc".into(), fake: None }
    }

    pub fn fixture(dir: &Path) -> Self {
        Roots {
            proc_: dir.join("proc"),
            sys: dir.join("sys"),
            dev: dir.join("dev"),
            etc: dir.join("etc"),
            fake: Some(dir.join("fake")),
        }
    }

    pub fn is_live(&self) -> bool {
        self.fake.is_none()
    }

    pub fn proc_path(&self, rel: &str) -> PathBuf {
        self.proc_.join(rel)
    }

    pub fn sys_path(&self, rel: &str) -> PathBuf {
        self.sys.join(rel)
    }

    /// A path the kernel hands out as an absolute one (a /dev node a process holds, a sysfs link target)
    /// mapped into these roots.
    pub fn map_abs(&self, abs: &str) -> PathBuf {
        if let Some(r) = abs.strip_prefix("/dev/") {
            self.dev.join(r)
        } else if let Some(r) = abs.strip_prefix("/sys/") {
            self.sys.join(r)
        } else if let Some(r) = abs.strip_prefix("/proc/") {
            self.proc_.join(r)
        } else {
            PathBuf::from(abs)
        }
    }

    /// A fixture's answer file (fake/<name>), None live or when it is not there.
    pub fn fake_file(&self, name: &str) -> Option<PathBuf> {
        self.fake.as_ref().map(|d| d.join(name)).filter(|p| p.exists())
    }
}
