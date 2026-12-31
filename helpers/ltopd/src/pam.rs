// The password check for signals: Lares' central service (helpers/lares-pam, /etc/pam.d/lares-password).
// A fixture run has no PAM: its answer is the fixture's fake/password file (the one password it accepts).
pub fn check_password(user: &str, password: &str) -> bool {
    if let Ok(dir) = std::env::var("LTOPD_FAKE_PAM") {
        return std::fs::read_to_string(format!("{dir}/password"))
            .map(|p| p.trim_end() == password && !user.is_empty())
            .unwrap_or(false);
    }
    lares_pam::check_password(user, password)
}
