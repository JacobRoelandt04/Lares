// Signals from ltop (btop's signal dialog). The daemon is root, so it enforces kill(2)'s own rule itself: the
// asker's uid must be the target's real or saved uid. Anything else -- another user's process, root's -- needs
// the asker's password, checked through the central password-only PAM service (lares-password: pam_unix, no face,
// no lockout; docs/contracts/password_auth.md), and the asker must be an administrator (wheel). A target that is
// pid 1, the kernel's thread daemon or a kernel thread is refused outright.
use crate::roots::Roots;
use crate::util::read_trim;
use serde_json::{json, Value};

const ALLOWED: &[i32] = &[
    libc::SIGHUP,
    libc::SIGINT,
    libc::SIGQUIT,
    libc::SIGKILL,
    libc::SIGUSR1,
    libc::SIGUSR2,
    libc::SIGTERM,
    libc::SIGCONT,
    libc::SIGSTOP,
    libc::SIGTSTP,
    libc::SIGALRM,
    libc::SIGWINCH,
    libc::SIGABRT,
    libc::SIGTRAP,
    libc::SIGPIPE,
    libc::SIGXCPU,
    libc::SIGXFSZ,
    libc::SIGVTALRM,
    libc::SIGPROF,
    libc::SIGIO,
    libc::SIGPWR,
    libc::SIGSYS,
    libc::SIGTTIN,
    libc::SIGTTOU,
    libc::SIGURG,
    libc::SIGBUS,
    libc::SIGFPE,
    libc::SIGILL,
    libc::SIGSEGV,
    libc::SIGCHLD,
];

/// (real, saved) uid and ppid of a process.
fn owner(r: &Roots, pid: u32) -> Option<(u32, u32, u64)> {
    let st = read_trim(&r.proc_path(&format!("{pid}/status")))?;
    let mut uids = None;
    let mut ppid = 0;
    for l in st.lines() {
        if let Some(v) = l.strip_prefix("Uid:") {
            let f: Vec<u32> = v.split_ascii_whitespace().filter_map(|x| x.parse().ok()).collect();
            if f.len() >= 3 {
                uids = Some((f[0], f[2]));
            }
        } else if let Some(v) = l.strip_prefix("PPid:") {
            ppid = v.trim().parse().unwrap_or(0);
        }
    }
    uids.map(|(a, b)| (a, b, ppid))
}

pub fn user_name(r: &Roots, uid: u32) -> Option<String> {
    for l in read_trim(&r.etc.join("passwd"))?.lines() {
        let f: Vec<&str> = l.split(':').collect();
        if f.len() > 2 && f[2].parse::<u32>().ok() == Some(uid) {
            return Some(f[0].to_string());
        }
    }
    None
}

pub fn is_admin(r: &Roots, name: &str) -> bool {
    read_trim(&r.etc.join("group")).is_some_and(|t| {
        t.lines().any(|l| {
            let f: Vec<&str> = l.split(':').collect();
            f.len() > 3 && f[0] == "wheel" && f[3].split(',').any(|m| m == name)
        })
    })
}

/// The decision, separate from the act (tested on fixtures): Ok(()) to send, Err(answer) otherwise.
pub fn decide(r: &Roots, asker: u32, pid: u32, sig: i32, password_ok: Option<bool>) -> Result<(), Value> {
    if !ALLOWED.contains(&sig) && sig != 0 {
        return Err(json!({ "ok": false, "why": "not a signal ltop sends" }));
    }
    if pid <= 2 {
        return Err(json!({ "ok": false, "why": "the system's own process" }));
    }
    let Some((ruid, suid, ppid)) = owner(r, pid) else {
        return Err(json!({ "ok": false, "why": "the process is gone" }));
    };
    if ppid == 2 {
        return Err(json!({ "ok": false, "why": "a kernel thread" }));
    }
    if asker == 0 || asker == ruid || asker == suid {
        return Ok(());
    }
    let name = user_name(r, asker).unwrap_or_default();
    if !is_admin(r, &name) {
        return Err(json!({ "ok": false, "why": "another user's process, and you are not an administrator" }));
    }
    match password_ok {
        None => Err(json!({ "ok": false, "needs": "password", "owner": user_name(r, ruid) })),
        Some(false) => {
            Err(json!({ "ok": false, "needs": "password", "why": "wrong password", "owner": user_name(r, ruid) }))
        }
        Some(true) => Ok(()),
    }
}

pub fn request(r: &Roots, asker: u32, v: &Value) -> Value {
    let pid = v["pid"].as_u64().unwrap_or(0) as u32;
    let sig = v["sig"].as_i64().unwrap_or(libc::SIGTERM as i64) as i32;
    let id = v["id"].clone();
    // The password is checked only when it is needed (never for one's own process).
    let first = decide(r, asker, pid, sig, None);
    let verdict = match first {
        Err(ref a) if a["needs"] == "password" => match v["password"].as_str() {
            Some(pw) => {
                let name = user_name(r, asker).unwrap_or_default();
                let ok = crate::pam::check_password(&name, pw);
                decide(r, asker, pid, sig, Some(ok))
            }
            None => first,
        },
        other => other,
    };
    let mut ans = match verdict {
        Ok(()) => {
            if !r.is_live() {
                json!({ "ok": true, "dry": true })
            } else if unsafe { libc::kill(pid as i32, sig) } == 0 {
                json!({ "ok": true })
            } else {
                json!({ "ok": false, "why": std::io::Error::last_os_error().to_string() })
            }
        }
        Err(a) => a,
    };
    ans["t"] = json!("signal");
    ans["pid"] = json!(pid);
    ans["sig"] = json!(sig);
    ans["id"] = id;
    ans
}
