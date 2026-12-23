//! Lares' central password check (docs/contracts/password_auth.md).
//!
//! Any root helper of Lares that must know "the person at the session typed their own password" -- and
//! nothing else: no face scan, no fingerprint, no token -- asks this crate, which runs the PAM service
//! `lares-password` (/etc/pam.d/lares-password: pam_unix for auth and account, nothing more; installed by
//! `lares setup`). pam_unix's own delay (~2 s) follows a wrong password; there is NO lockout (the user's rule:
//! never a timed lockout, only that delay).
//!
//! A machine without the service file falls to PAM's `other`, which denies: `check_password` answers false and
//! `service_installed` says why.
use std::ffi::{c_char, c_int, c_void, CString};

pub const SERVICE: &str = "lares-password";

#[repr(C)]
struct PamMessage {
    msg_style: c_int,
    msg: *const c_char,
}

#[repr(C)]
struct PamResponse {
    resp: *mut c_char,
    resp_retcode: c_int,
}

#[repr(C)]
struct PamConv {
    conv: Option<unsafe extern "C" fn(c_int, *mut *const PamMessage, *mut *mut PamResponse, *mut c_void) -> c_int>,
    appdata: *mut c_void,
}

#[link(name = "pam")]
extern "C" {
    fn pam_start(service: *const c_char, user: *const c_char, conv: *const PamConv, h: *mut *mut c_void) -> c_int;
    fn pam_authenticate(h: *mut c_void, flags: c_int) -> c_int;
    fn pam_acct_mgmt(h: *mut c_void, flags: c_int) -> c_int;
    fn pam_end(h: *mut c_void, status: c_int) -> c_int;
}

const PAM_SUCCESS: c_int = 0;
const PAM_BUF_ERR: c_int = 5;
const PAM_CONV_ERR: c_int = 19;
const PAM_PROMPT_ECHO_OFF: c_int = 1;
const PAM_PROMPT_ECHO_ON: c_int = 2;
const PAM_SILENT: c_int = 0x8000;

/// The conversation: the password for every hidden prompt, nothing for a visible one (pam_unix asks only for
/// the password: a second kind of question means a module the service must not hold).
unsafe extern "C" fn conv(n: c_int, msg: *mut *const PamMessage, resp: *mut *mut PamResponse, data: *mut c_void) -> c_int {
    if n <= 0 || n > 32 {
        return PAM_CONV_ERR;
    }
    let pw = data as *const c_char;
    let out = libc::calloc(n as usize, std::mem::size_of::<PamResponse>()) as *mut PamResponse;
    if out.is_null() {
        return PAM_BUF_ERR;
    }
    for i in 0..n as usize {
        let m = &**msg.add(i);
        match m.msg_style {
            PAM_PROMPT_ECHO_OFF => (*out.add(i)).resp = libc::strdup(pw),
            PAM_PROMPT_ECHO_ON => {
                for j in 0..i {
                    let r = (*out.add(j)).resp;
                    if !r.is_null() {
                        libc::explicit_bzero(r as *mut c_void, libc::strlen(r));
                        libc::free(r as *mut c_void);
                    }
                }
                libc::free(out as *mut c_void);
                return PAM_CONV_ERR;
            }
            _ => {}
        }
    }
    *resp = out;
    PAM_SUCCESS
}

/// Did `user` type their own password? (lares-password: auth then account.) Blocks for pam_unix's delay on a
/// wrong one.
pub fn check_password(user: &str, password: &str) -> bool {
    check_with(SERVICE, user, password)
}

/// The same with another service (a test runs it against a fixture service).
pub fn check_with(service: &str, user: &str, password: &str) -> bool {
    let (Ok(s), Ok(u), Ok(p)) = (CString::new(service), CString::new(user), CString::new(password)) else { return false };
    if user.is_empty() {
        return false;
    }
    let c = PamConv { conv: Some(conv), appdata: p.as_ptr() as *mut c_void };
    let mut h: *mut c_void = std::ptr::null_mut();
    unsafe {
        if pam_start(s.as_ptr(), u.as_ptr(), &c, &mut h) != PAM_SUCCESS {
            return false;
        }
        let mut rc = pam_authenticate(h, PAM_SILENT);
        if rc == PAM_SUCCESS {
            rc = pam_acct_mgmt(h, PAM_SILENT);
        }
        pam_end(h, rc);
        // Clear our copy of the password.
        let bytes = p.as_bytes().len();
        libc::explicit_bzero(p.as_ptr() as *mut c_void, bytes);
        rc == PAM_SUCCESS
    }
}

/// Is the service file there (and readable)? `Err(why)` names what is missing for the user's message.
pub fn service_installed() -> Result<(), String> {
    let p = format!("/etc/pam.d/{SERVICE}");
    if std::path::Path::new(&p).exists() {
        Ok(())
    } else {
        Err(format!("{p} is not installed (lares setup)"))
    }
}
