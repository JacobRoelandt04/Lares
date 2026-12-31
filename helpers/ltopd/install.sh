#!/usr/bin/env bash
# install.sh -- install (or remove) ltop's collector, ltopd, and Lares' central password service. The user runs it
# with sudo; `lares setup` prints the line.
#
#   ../get.sh ltopd                  (as yourself: GitHub's build of these sources, else cargo's)
#   sudo ./install.sh                install (for SUDO_USER)
#   sudo ./install.sh --uninstall    remove exactly what install put there, and nothing else
#   ./install.sh --dry-run           say what would happen; changes nothing, needs no root
#
# What it installs (the whole list):
#   /usr/local/libexec/ltopd                  the binary, root:root 0755
#   /etc/systemd/system/ltopd.socket          /run/lares/ltop.sock, connectable by SUDO_USER only (0600)
#   /etc/systemd/system/ltopd.service         the daemon (root, capability-bounded); started at boot too, so
#                                             ltop opens with 30 minutes of history (docs/ltop.md "What it costs")
#   /etc/pam.d/lares-password                 Lares' password-only PAM service (pam_unix: no face, no lockout),
#                                             shared by any root helper (docs/contracts/password_auth.md);
#                                             left in place by --uninstall when another helper still names it
# A root in a test (lares_deploy_probe's fake root) is given as LTOPD_ROOT=<dir>: every path above is under it and
# systemctl is not called; only then may LTOPD_BIN name the binary to install (a stand-in: the probe builds nothing).
set -euo pipefail
set -f
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C
umask 022

ROOT=${LTOPD_ROOT:-}
BIN_DST=$ROOT/usr/local/libexec/ltopd
UNIT_DIR=$ROOT/etc/systemd/system
PAM_DST=$ROOT/etc/pam.d/lares-password
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REPO="$(cd -- "$HERE/../.." && pwd -P)"
BIN_SRC="$HERE/target/release/ltopd"
[[ -n $ROOT && -n ${LTOPD_BIN:-} ]] && BIN_SRC=$LTOPD_BIN
PAM_SRC="$REPO/tools/shell/root/lares-password.pam"

DRY=0
UNINSTALL=0
for a in "$@"; do
    case $a in
        --dry-run) DRY=1 ;;
        --uninstall) UNINSTALL=1 ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "install.sh: unknown argument $a" >&2; exit 2 ;;
    esac
done

say() { printf '%s\n' "$*"; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }
run() { if [[ $DRY == 1 ]]; then say "would: $*"; else "$@"; fi; }
sysd() { if [[ -n $ROOT ]]; then say "(fake root: systemctl $*)"; else run systemctl "$@"; fi; }

if [[ $DRY == 0 && -z $ROOT && $(id -u) != 0 ]]; then die "run it with sudo (or --dry-run)"; fi
USER_NAME=${SUDO_USER:-${LTOPD_USER:-}}
[[ -n $USER_NAME && $USER_NAME != root ]] || die "no user: run it with sudo from your own account"
USER_ID=$(id -u -- "$USER_NAME") || die "no such user: $USER_NAME"

if [[ $UNINSTALL == 1 ]]; then
    sysd disable --now ltopd.service ltopd.socket || true
    run rm -f -- "$UNIT_DIR/ltopd.service" "$UNIT_DIR/ltopd.socket" "$BIN_DST"
    if grep -rlsq -- "lares-password\|lares_pam" "$ROOT/usr/local/libexec" 2>/dev/null; then
        say "kept $PAM_DST: another helper still uses it"
    else
        run rm -f -- "$PAM_DST"
    fi
    sysd daemon-reload
    say "ltopd removed"
    exit 0
fi

[[ -x $BIN_SRC ]] || die "get it first, as yourself: $REPO/helpers/get.sh ltopd"
[[ -f $PAM_SRC ]] || die "missing $PAM_SRC"
run install -D -o root -g root -m 0755 -- "$BIN_SRC" "$BIN_DST" 2>/dev/null || run install -D -m 0755 -- "$BIN_SRC" "$BIN_DST"
run install -D -m 0644 -- "$PAM_SRC" "$PAM_DST"
for u in ltopd.socket ltopd.service; do
    if [[ $DRY == 1 ]]; then
        say "would write $UNIT_DIR/$u (user $USER_NAME, uid $USER_ID)"
    else
        mkdir -p -- "$UNIT_DIR"
        sed -e "s|@USER@|$USER_NAME|g" -e "s|@UID@|$USER_ID|g" -e "s|@REPO@|$REPO|g" "$HERE/units/$u" > "$UNIT_DIR/$u"
        chmod 0644 -- "$UNIT_DIR/$u"
    fi
done
sysd daemon-reload
sysd enable --now ltopd.socket ltopd.service
# A re-install (a rebuild) must not leave the old binary running: `enable --now` starts nothing that already runs.
sysd try-restart ltopd.service
say "ltopd installed: /run/lares/ltop.sock for $USER_NAME"
