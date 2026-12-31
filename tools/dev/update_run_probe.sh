#!/usr/bin/env bash
# An update that cannot hang (docs/system_update.md): the real service, popup and helpers/update-run.sh, with a stand-in for yay that asks,
# downloads, installs, opens an editor or asks what no parser knows. Keys and clicks go to the popup's window, offscreen.
#
#   tools/dev/update_run_probe.sh                 last line: UPDATE_RUN RESULT PASS|FAIL
#   ONLY="editor stop" tools/dev/update_run_probe.sh     some of the runs: stop install question editor hangup menu build mixed portable appfail appquick
#   UR_GRAB=<dir> tools/dev/update_run_probe.sh   saves the popup at the moments worth looking at (PNG)
#   ARM=<name> | ARM=all                          a fault in the copy; the named check must go red
#
#     apps         a non-Arch machine runs yay              -> portable.sources
#     oldstar      a favourite saved by Flatpak ID is lost  -> appquick.oldStar
#     translated   the run keeps the shell's language        -> stop.asked
#     norefuse     Stop still ends a run that installs       -> install.finished
#     byteonly     an editor is sent Ctrl-C                  -> hangup.ended
#     nolook       nobody looks at the terminal              -> question.shown
#     nofit        an editor keeps 200 columns               -> editor.fits
#     stays        the popup stays in its terminal           -> question.back
#     open         a menu's answer leaves the question up    -> menu.closed
#     news         a stopped run is told as a failed one     -> stop.notice
#     guess        a blocked line is taken for a question    -> build.quiet
#
# Nothing of the machine's: no yay, no pacman, no sudo; systemd-inhibit is a stand-in too; private XDG dirs.
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
RUNS="${ONLY:-stop install question editor hangup menu build mixed portable appfail appquick}"
if [ "${ARM:-}" = all ]; then
    bad=0; T=$(mktemp -d "${SCRATCH:-/tmp}/ura.XXXXXX")
    # Each fault takes a full sandbox copy. Keep the runs within /tmp's quota.
    for a in apps translated norefuse byteonly nolook nofit stays open news guess oldstar; do
        while [ "$(jobs -rp | wc -l)" -ge 3 ]; do wait -n; done
        ARM=$a "$0" > "$T/$a" 2>&1 &
    done
    wait
    for a in "$T"/*; do tail -1 "$a"; tail -1 "$a" | grep -q 'as it must' || bad=1; done
    rm -rf "$T"
    [ "$bad" = 0 ] && echo "UPDATE_RUN ARMS PASS" || echo "UPDATE_RUN ARMS FAIL"
    exit "$bad"
fi
W=$(mktemp -d "${SCRATCH:-/tmp}/urp.XXXXXX")
trap '[ -n "${KEEP:-}" ] || rm -rf "$W"' EXIT
SB="$W/lares-sandbox"
SANDBOX="$SB" tools/dev/sandbox.sh true || exit 1
mkdir -p "$SB/helpers" "$W/bin"
cp helpers/*.sh helpers/sudo-askpass "$SB/helpers/"
arm() { python3 - "$SB/$1" "$2" "$3" <<'PY' || { echo "ARM $ARM: its anchor is not in $1 once: it proves nothing"; exit 1; }
import sys
p, a, b = sys.argv[1:]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1: sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
}
C=modules/bar/system_update/components
NEEDLE=""
case "${ARM:-}" in
    "") ;;
    apps)       RUNS=portable; NEEDLE=portable.sources; arm tools/lib/update_sources.py 'if arch and shutil.which("pacman")' 'if shutil.which("pacman")' ;;
    oldstar)    RUNS=appquick; NEEDLE=appquick.oldStar; arm $C/AvailableUpdatesService.qml ' || (id !== "" && _fav.isFavorite(id))' '' ;;
    translated) RUNS=stop;     NEEDLE=stop.asked;       arm helpers/update-run.sh 'export LC_ALL=C.UTF-8 TERM' 'export TERM' ;;
    norefuse)   RUNS=install;  NEEDLE=install.finished; arm helpers/update-tty.sh '[ "$VERB" = stop ] &&' 'false &&' ;;
    byteonly)   RUNS=hangup;   NEEDLE=hangup.ended;     arm helpers/update-tty.sh 'if [ "$WHO" = user ] && raw; then kill' 'if false; then kill' ;;
    nolook)     RUNS=question; NEEDLE=question.shown;   arm $C/TerminalBackend.qml '                _look.running = true;' '                root._silentBeats = n;' ;;
    nofit)      RUNS=editor;   NEEDLE=editor.fits;      arm $C/TerminalBackend.qml '        if (root.attached) root.waitsFor = "keys";
        _fit.restart();' '        if (root.attached) root.waitsFor = "keys";' ; arm $C/TerminalBackend.qml 'if (root.fullScreen) _fit.restart()' '{}' ;;
    stays)      RUNS=question; NEEDLE=question.back;    arm $C/SystemUpdatePopup.qml 'root.verbosityMode = root._viewBefore;' '{}' ;;
    open)       RUNS=menu;     NEEDLE=menu.closed;      arm $C/PackageUpdateParser.qml 'if (root.phase.indexOf("PROMPT_") !== 0) return;' 'return;' ;;
    news)       RUNS=stop;     NEEDLE=stop.notice;      arm modules/notifications/sources/UpdateNotifier.qml ' || p.phase === "STOPPED"' '' ;;
    guess)      RUNS=build;    NEEDLE=build.quiet;      arm $C/TerminalBackend.qml 'seen !== "maybe" ? seen' 'false ? seen' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac

# Keeps Ctrl-C alive, as the real one does (update-run.sh)
printf '#!/bin/sh\nwhile case "$1" in --*) true;; *) false;; esac; do shift; done\nexec env --default-signal=INT,HUP "$@"\n' > "$W/bin/systemd-inhibit"
cat > "$W/bin/yay" <<'Y'
#!/bin/bash
# yay's and pacman's own words, for one run of update_run_probe.sh
yn='[Y/n]'; go='Proceed with installation?'
case "${LC_ALL:-}" in C*) ;; *) yn='[J/n]'; go='Doorgaan met de installatie?' ;; esac
begin() {
    printf ':: Synchronizing package databases...\n core is up to date\n extra is up to date\n:: Searching AUR for updates...\n:: 2 packages to upgrade/install.\n'
    printf '2  extra/alpha   1.0-1 -> 1.1-1\n1  extra/beta    2.0-1 -> 2.1-1\n'
}
official() {
    printf ':: Starting full system upgrade...\nresolving dependencies...\nlooking for conflicting packages...\n\n'
    printf 'Package (2)  Old Version  New Version  Net Change  Download Size\n\nextra/alpha  1.0-1        1.1-1          0.01 MiB       1.00 MiB\nextra/beta   2.0-1        2.1-1          0.02 MiB       2.00 MiB\n\n'
    printf 'Total Download Size:   3.00 MiB\nTotal Installed Size:  9.00 MiB\nNet Upgrade Size:      0.03 MiB\n\n:: %s %s ' "$go" "$yn"
    read -r a; [ "$a" != n ] || exit 1
    printf ':: Retrieving packages...\n'
}
install() {
    printf '(2/2) checking keys in keyring       [######] 100%%\n:: Running pre-transaction hooks...\n(1/1) Removing linux initcpios...\n'
    sleep "${1:-1}"
    printf ':: Processing package changes...\n(1/2) upgrading alpha  [######] 100%%\n(2/2) upgrading beta  [######] 100%%\n:: Running post-transaction hooks...\n(1/1) Arming ConditionNeedsUpdate...\n'
}
if [ "$1" = -Qua ]; then exit 0; fi
begin
case "$UR_RUN" in
    mixed) official; install 2 ;;
    stop)     official
              for i in 1 2 3 4 5 6; do printf ' alpha-1.1-1-x86_64     512.0 KiB  1024 KiB/s 00:01 [###---]  50%%\r\n Total (0/2)            %d.0 KiB  1024 KiB/s 00:02 [#-----]  %d%%\r\033[A' $((i * 256)) $((i * 8)); sleep 0.2; done
              sleep 30 ;;
    install)  official; install 4 ;;
    question) printf '==> Edit PKGBUILD with?\n==> '; read -r a; printf 'got %s\n' "$a"; sleep 3 ;;
    editor)   timeout --foreground 30 nano "$UR_DOC"; sleep 1; printf 'after %s\n' "$(stty size)"; sleep 3 ;;
    hangup)   timeout --foreground 12 nano "$UR_DOC"; sleep 5 ;;      # a fault may leave it behind: it ends by itself
    menu)     printf ' 1 alpha   (Build Files Exist)\n==> PKGBUILDs to edit?\n==> [N]one [A]ll [Ab]ort [I]nstalled [No]tInstalled or (1 2 3, 1-3, ^4)\n==> '; read -r a
              printf '==> Edit PKGBUILD with?\n==> '; read -r a; sleep 2 ;;
    build)    printf '==> Making package: alpha 1.1-1\n  Compiling serde (features):'; sleep 7; printf '\n' ;;
esac
Y
cat > "$W/bin/flatpak" <<'F'
#!/bin/sh
if [ "$1" = list ]; then
    printf 'org.example.Paint/x86_64/stable\t111111111111\n'
    exit 0
fi
if [ "$1" = remote-ls ]; then
    if [ -f "$HOME/refreshed" ]; then echo "error: offline" >&2; exit 1; fi
    case "$2" in
        --user) printf 'app/org.example.Paint/x86_64/stable\taaaaaaaabbbb\napp/org.example.Paint/x86_64/beta\tccccccccdddd\n' ;;
        --system) printf 'app/org.example.Paint/x86_64/stable\teeeeeeeeffff\nruntime/org.example.Base/x86_64/24.08\t0123456789ab\n' ;;
        *) exit 2 ;;
    esac
    exit 0
fi
[ "$*" = update ] || exit 3
case "$UR_RUN" in
    appfail) echo "error: remote failed"; exit 7 ;;
    appquick) touch "$HOME/refreshed"; exit 0 ;;
    mixed)
        printf 'Proceed with these changes to the system installation? [Y/n]: '
        read -r answer
        [ "$answer" = y ] || exit 4
        echo "System installation finished"
        ;;
esac
printf 'New permissions for org.example.Paint\n   1. network\nProceed with these changes to the user installation? [Y/n]: '
read -r answer
[ "$answer" = y ] || exit 4
echo "Flatpak finished"
F
cat > "$W/bin/snap" <<'S'
#!/bin/sh
case "$*" in
    "refresh --list") printf 'Name  Version  Rev  Size  Publisher  Notes\npaint 2.0 123 12MB example -\n' ;;
    refresh) echo "Snap finished" ;;
    *) exit 5 ;;
esac
S
cat > "$W/bin/npm" <<'N'
#!/bin/sh
case "$*" in
    "root --global") if [ "$UR_RUN" = appquick ]; then echo /usr/lib; else echo "$HOME/node_modules"; fi ;;
    "outdated --global --json") echo '{"@team/paint":{"current":"1","wanted":"2","latest":"3"}}'; exit 1 ;;
    "update --global") [ "$PWD" = "$HOME" ] || exit 6; echo "npm finished" ;;
    *) exit 7 ;;
esac
N
printf '#!/bin/sh\necho "extra alpha 1"\n' > "$W/bin/pacman"
# Extra first appears in yay's live table, after the check listed Flatpak.
printf '#!/bin/sh\n[ "$UR_RUN" != mixed ] || exit 2\necho "alpha 1 -> 2"\n' > "$W/bin/checkupdates"
chmod +x "$W/bin/"*

one() {
    local r=$1 d="$W/$1" rt; rt=$(mktemp -d /tmp/urrt.XXXXXX)      # short: a socket's path has 108 characters
    mkdir -p "$d/state" "$d/config" "$d/cache" "$d/data"
    mkdir -p "$d/node_modules" "$d/config/quickshell"
    if [ "$r" = portable ] || [ "$r" = appquick ]; then echo '{"check":{"npm":true}}' > "$d/config/quickshell/system_update.jsonc"; fi
    if [ "$r" = appquick ]; then
        mkdir -p "$d/state/lares/system-update"
        echo '{"favorites":["org.example.Paint"]}' > "$d/state/lares/system-update/favorites.json"
    fi
    printf 'pkgname=alpha\npkgver=1.1\nbuild() {\n    make\n}\n' > "$d/PKGBUILD"
    (cd "$SB" && env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE HOME="$d" PATH="$W/bin:$PATH" LANG=C.UTF-8 LANGUAGE=nl LC_ALL= XDG_RUNTIME_DIR="$rt" UR_RUN="$r" UR_DOC="$d/PKGBUILD" \
        ${UR_GRAB:+QT_QUICK_BACKEND=rhi} UR_GRAB="${UR_GRAB:-}" UR_ROOT="$SB" XDG_STATE_HOME="$d/state" XDG_CONFIG_HOME="$d/config" XDG_CACHE_HOME="$d/cache" XDG_DATA_HOME="$d/data" \
        SANDBOX="$SB" QT_QPA_PLATFORM=offscreen timeout 60 quickshell -p tools/dev/qml/update_run_probe.qml) > "$d/log" 2>&1
    rm -rf "$rt"
}
command -v nano > /dev/null || RUNS=$(printf '%s\n' $RUNS | grep -v 'editor\|hangup')
[ -z "${UR_GRAB:-}" ] || mkdir -p "$UR_GRAB"
for r in $RUNS; do one "$r" & done; wait
bad=0; n=0; lost=""
for r in $RUNS; do
    rl_clean "$W/$r/log" | grep -a -o 'UR \(PASS\|FAIL\) .*' | sed 's/^UR /    /'
    n=$((n + $(grep -a -c 'UR \(PASS\|FAIL\) ' "$W/$r/log")))
    if ! grep -a -q "UR DONE $r" "$W/$r/log"; then echo "    FAIL $r did not get to its end"; bad=1; KEEP=1; lost="$W/$r/log"; fi
    grep -a -q 'UR FAIL ' "$W/$r/log" && bad=1
    [ "$r" != editor ] || head -1 "$W/$r/PKGBUILD" | grep -q '^# minepkgname=alpha$' || { echo "    FAIL editor.file: $(head -1 "$W/$r/PKGBUILD")"; bad=1; }
    w=$(rl_clean "$W/$r/log" | grep -a 'WARN\|ERROR' | head -3)
    [ -z "$w" ] || { echo "    FAIL $r.warnings $w"; bad=1; }
done
if [ -n "$NEEDLE" ]; then
    if [ -n "$lost" ] && ! grep -a -q 'UR \(PASS\|FAIL\) ' "$lost"; then echo "ARM $ARM: the armed copy did not load -- it proves nothing"; exit 1; fi
    if grep -a -q "UR FAIL $NEEDLE" "$W/$RUNS/log"; then echo "ARM $ARM: failed as it must ($NEEDLE)"; exit 0; fi
    echo "ARM $ARM: did NOT fail on $NEEDLE"; exit 1
fi
[ -z "$lost" ] || { rl_noresult UPDATE_RUN "$lost"; exit 1; }
[ "$bad" = 0 ] && echo "UPDATE_RUN RESULT PASS ($n checks)" || { echo "UPDATE_RUN RESULT FAIL"; exit 1; }
