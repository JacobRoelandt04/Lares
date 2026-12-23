# Contract: Lares' central password check

One way for any root helper of Lares to know "the person at the session typed their own password" -- and nothing
else. Not tied to a module: ltopd (ltop's signals) is the first user; any later root helper uses the same three parts.

## Why its own service

Polkit and the lock's stacks may hold a face scan (howdy): a camera that unlocks a signal to root's processes is the
kind of power the user does not want behind a face (the user, 2026-12-15). This service holds pam_unix only.

## The three parts

1. **The PAM service** `/etc/pam.d/lares-password` (source `tools/shell/root/lares-password.pam`, installed by a root
   step of `lares setup`; never written by lares itself): `auth required pam_unix.so`, `account required pam_unix.so`.
   pam_unix's own ~2 s delay after a wrong password is the cooldown; there is NO lockout (no pam_faillock: the user's
   rule). A machine without the file falls to PAM's `other` (deny): helpers say so through `service_installed()`.
2. **The crate** `helpers/lares-pam` (Rust, links libpam): `check_password(user, password) -> bool` (service
   `lares-password`, auth then account, the password cleared after), `check_with(service, ...)` for tests,
   `service_installed() -> Result<(), why>`. Its conversation answers every hidden prompt with the password and FAILS
   on a visible one (a module that asks something else does not belong in this service).
3. **The asking side** in the shell: `modules/auth/data/PasswordAsk.qml` (on the shell's one `AuthBroker`, through
   `AuthBus`): `ask({ title, body, detail, iconName, user, source }, check) -> id`, where `check(secret, reply)` sends the
   secret to the module's helper and calls `reply(true)` (ok), `reply(false, why)` (wrong: the same card asks again)
   or `reply(null, why)` (refused for another reason: the card shows it and goes); `cancel(id)`, `cancelled(id)`. The
   record has `face: "none"` and its prompt open from the start, so the auth toast draws no face line and an Enter on
   an empty field answers nothing. The helper answers `needs: "password"` (ltopd); the module asks, then repeats the
   request with the password. Gate: `tools/dev/password_ask_probe.sh` (ARMs noreopen, face).

## Rules for a helper that uses it

- Check the password of the ASKER (the peer's uid, `SO_PEERCRED`), never a user named in the request.
- Ask for it only when the action needs it (an action on one's own things never does), and decide authorization
  separately (ltopd: group `wheel`).
- Never log it, never keep it past the one check; a socket that carries it is the user's own (0600, peer-checked).
- A test runs a fixture answer (ltopd: `LTOPD_FAKE_PAM=<dir>` with `<dir>/password`), never the machine's PAM.
