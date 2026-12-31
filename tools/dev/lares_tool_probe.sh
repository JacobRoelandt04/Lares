#!/usr/bin/env bash
# lares (tools/shell/) against a FAKE WORLD, the commands that need no deployed shell -- never the desktop.
# (deploy / start / restart / binds / setup / cleanup-marks run in tools/dev/lares_deploy_probe.sh's world: a fake home.)
#
#   tools/dev/lares_tool_probe.sh                  ends in LARES_TOOL RESULT PASS|FAIL
#   ONLY="pacman preview" tools/dev/lares_tool_probe.sh   just those scenarios (a development aid)
#   ARM=<name> tools/dev/lares_tool_probe.sh       a fault in a SANDBOX copy of tools/shell; must FAIL on its needle
#   ARM=all                                       every ARM; LARES_TOOL ARMS PASS when each failed as it must
#     nopmguard     the restart guard lets everything through         -> "preview is refused while db.lck exists"
#     nopmargs      any pacman / yay process is a transaction         -> "checkupdates (pacman -Sy --dbpath <a copy>) is none"
#     nopmbox       a container's pacman counts as this machine's     -> "pacman -Syu in a container is none"
#     norecover     no command gives a stranded .qmlls.ini back       -> "the next command puts the .qmlls.ini back"
#     nopreviewlive a running preview's link is not left alone        -> "leaves a running preview's .qmlls.ini alone"
#     nolayerrow    the auth pill's layer rule is left out of lares.lua -> "the namespaces the code opens"
#     noglobal      a global of the modules is no action of lares.lua   -> "every GlobalShortcut the modules declare"
#     docqmlls      the unseen shell starts beside the .qmlls.ini     -> "without the .qmlls.ini"
#     doclive       the unseen shell is given the session's compositor -> "nothing of the session reaches it"
#     docleaves     the unseen shell and its folder stay behind        -> "leaves no shell and no folder behind"
#     docfirst      a failed start says the first line of the error     -> "the file with the mistake in it"
#     docforgets    what it found of the machine is kept nowhere        -> "the machine file"
#     docnames      the report for an issue is not cleaned              -> "nobody's home is in it"
#
# THE WORLD. A temp dir holds a HOME, an XDG_RUNTIME_DIR, a git repo (the fixture "repo" the tool is pointed at), a private
# session bus (tools/dev/notifications_bus.sh: no activatable service) and the stubs of tools/dev/fixtures/lares/bin first on
# PATH: hyprctl, systemctl, quickshell (owns org.freedesktop.Notifications, prints the ready line, answers list and ipc), and
# pmstub / yaystub / waybar as sleeping processes whose comm is their name. Everything runs under `env -i`: the desktop's
# WAYLAND_DISPLAY, Hyprland signature and runtime dir never reach a process here.
#
# THE SCENARIOS:
#   guard      stubs first on PATH; the bus, HOME, runtime dir and signature are the world's
#   pacman     the restart guard: db.lck, or a pacman / yay process whose command line is a transaction (-Syu, -S, -U, -R; not
#              checkupdates' `-Sy --dbpath`, not -Ss / -Si / -Qua), or a write lock on dpkg's or rpm's database, refuses preview (exit 4, the reason, --force); a dry run
#              says WOULD REFUSE; a refusal with no terminal is said through `hyprctl notify`
#   preview    the whole `preview` command against a stand-in for tools/dev/lock_env.sh (no window anywhere): the .qmlls.ini is
#              set aside for its life and back after, the session goes down on TERM, a second one is refused
#   stranded   a preview that died without giving its .qmlls.ini back (a reboot): the next command puts it back, from the
#              record or, with the saved link gone, from HEAD; a dry run only says; a running preview's is left alone
#   apply      apply --commit with nothing deployed: exactly the named files, a staged stranger stays staged, "committed
#              only"; no-change and refusals
#   tables     tools/shell/lares.lua: the OSD's actions against modules/osd/OsdShortcuts.qml's header, the layer rules against the
#              namespaces the modules open, the actions against every GlobalShortcut name the modules declare
#   update     update-running: the pid of a run its marker says runs and whose pid lives; nothing otherwise
#   distros    setup's install lines in the words of each distribution, and what it says of an old or a forked Quickshell
#   doctor     `lares doctor`: what it says of a shell that starts, complains, does not load, stops or says nothing, what that shell is given and
#              what is left of it; its last question against the rows of `lares setup`. (The shell itself: tools/dev/lares_unseen_probe.sh)
#   misc       help, usage errors, the commands that are gone, oled with nothing deployed, shellcheck
#
# A run that printed no LARES_TOOL RESULT (the inner half died) ends on
# `LARES_TOOL RESULT FAIL (no result: <log>)` (tools/dev/result_lib.sh).
# shellcheck disable=SC2016   # the bodies of the `bash -c '...'` checks are literal scripts that read their own positional parameters
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
FIX=$ROOT/tools/dev/fixtures/lares
NAME=LARES_TOOL
# shellcheck source=tools/dev/result_lib.sh
. tools/dev/result_lib.sh

# =====================================================================================================
# THE OUTER HALF: build the world's directory, run the inner half in it under `env -i`, judge the log
# =====================================================================================================
outer() {
    local W LOG rc arm=${1:-}
    W=$(mktemp -d /tmp/lrshp.XXXXXX) || exit 1
    chmod 700 "$W"
    LOG=$W/probe.log
    # shellcheck disable=SC2064
    trap "reap_world '$W'" EXIT
    env -i HOME="$W/home" PATH="$FIX/bin:/usr/local/bin:/usr/bin:/bin" LANG=C.UTF-8 USER="${USER:-probe}" TERM=dumb \
        XDG_RUNTIME_DIR="$W/rt" XDG_CONFIG_HOME="$W/home/.config" XDG_STATE_HOME="$W/home/.local/state" \
        XDG_CACHE_HOME="$W/home/.cache" XDG_DATA_HOME="$W/home/.local/share" \
        WAYLAND_DISPLAY=wayland-fake HYPRLAND_INSTANCE_SIGNATURE=fakesig LARES_FAKE="$W/fake" \
        LARES_PROBE_INNER=1 W="$W" ARM="$arm" ONLY="${ONLY:-}" KEEP="${KEEP:-}" \
        "$ROOT/tools/dev/notifications_bus.sh" bash "$ROOT/tools/dev/lares_tool_probe.sh" > "$LOG" 2>&1
    rc=$?
    grep -a -v "^$NAME RESULT" "$LOG"
    echo "(inner half exited $rc)"
    if [ -n "$arm" ]; then
        judge_arm "$arm" "$LOG"
        return $?
    fi
    rl_result "$NAME" "$LOG"
}

# reap_world <dir>: end every process that carries this world's marker in its environment (found through
# /proc/<pid>/environ, never by name), then remove the dir. KEEP=1 keeps the dir for a look.
reap_world() {
    local w=$1 p pids left
    for _ in 1 2 3; do
        pids=""
        for p in /proc/[0-9]*; do
            [ -O "$p" ] || continue
            { tr '\0' '\n' < "$p/environ"; } 2> /dev/null | grep -qx "LARES_FAKE=$w/fake" && pids="$pids ${p#/proc/}"
        done
        [ -z "$pids" ] && break
        # shellcheck disable=SC2086
        kill -TERM $pids 2> /dev/null
        sleep 0.4
        left=""
        for p in $pids; do [ -d "/proc/$p" ] && left="$left $p"; done
        # shellcheck disable=SC2086
        [ -n "$left" ] && kill -KILL $left 2> /dev/null
    done
    rm -rf /tmp/lrlk-f6pv
    if [ -n "${KEEP:-}" ]; then echo "(kept: $w)"; else rm -rf "$w"; fi
}

# ARM verdicts: the armed copy must fail, and the failure must be the one the ARM aims at.
arm_needle() {
    case $1 in
        nopmguard)     echo "preview is refused while db.lck exists" ;;
        nopmargs)      echo "checkupdates (pacman -Sy --dbpath <a copy>) is none" ;;
        nopmbox)       echo "pacman -Syu in a container is none" ;;
        norecover)     echo "the next command puts the .qmlls.ini back" ;;
        nopreviewlive) echo "leaves a running preview's .qmlls.ini alone" ;;
        nolayerrow)    echo "the namespaces the code opens" ;;
        docqmlls)      echo "without the .qmlls.ini" ;;
        doclive)       echo "nothing of the session reaches it" ;;
        docleaves)     echo "leaves no shell and no folder behind" ;;
        docfirst)      echo "the file with the mistake in it" ;;
        docforgets)    echo "the machine file" ;;
        docnames)      echo "nobody's home is in it" ;;
        noglobal)      echo "every GlobalShortcut the modules declare" ;;
    esac
}
arm_scenarios() {
    case $1 in
        nopmguard|nopmargs|nopmbox) echo "pacman" ;;
        norecover) echo "stranded" ;;
        nopreviewlive) echo "preview" ;;
        nolayerrow|noglobal) echo "tables" ;;
        doc*) echo "doctor" ;;
    esac
}
judge_arm() {
    local arm=$1 log=$2 needle
    needle=$(arm_needle "$arm")
    if rl_clean "$log" | grep -a -q "^$NAME RESULT FAIL (no result" || ! rl_clean "$log" | grep -a -q "^$NAME RESULT "; then
        echo "$NAME ARM $arm BAD (the armed copy printed no RESULT: it did not run to its end: $log)"; return 1
    fi
    if grep -aq "^ARM anchor FAIL" "$log"; then echo "$NAME ARM $arm BAD (its anchor is gone: $(grep -a '^ARM anchor FAIL' "$log" | head -1))"; return 1; fi
    if ! rl_clean "$log" | grep -a -q "^$NAME RESULT FAIL"; then echo "$NAME ARM $arm BAD (it PASSED: the fault is not caught)"; return 1; fi
    if ! rl_clean "$log" | grep -a "^  FAIL" | grep -aqF -- "$needle"; then
        echo "$NAME ARM $arm BAD (failed, but not on '$needle'):"; rl_clean "$log" | grep -a "^  FAIL" | head -5; return 1
    fi
    echo "$NAME ARM $arm FAILED AS IT MUST ('$needle')"
}

arm_patch() {   # arm_patch <tools/shell copy> <arm>: each step ok, or the run stops on a lost anchor
    python3 - "$1" "$2" << 'PY'
import sys
d, arm = sys.argv[1:3]
def patch(fname, old, new):
    p = d + "/" + fname
    s = open(p).read()
    n = s.count(old)
    if n != 1:
        print("ARM anchor FAIL (%d matches) in %s: %r" % (n, fname, old[:80]))
        sys.exit(3)
    open(p, "w").write(s.replace(old, new))
    print("ARM step ok: %s" % old[:60].replace("\n", "\\n"))
if arm == "nopmguard":
    patch("lares", "    why=$(pacman_busy) || return 0\n    if [ \"$2\" -eq 1 ]; then warn", "    return 0\n    if [ \"$2\" -eq 1 ]; then warn")
elif arm == "nopmargs":
    patch("lares", "        if pm_args_transact \"${argv[@]:i+1}\"; then", "        if true; then")
elif arm == "nopmbox":
    patch("lares", "        ! pid_inside \"$p\" || continue       # the package manager of a container changes nothing here\n", "")
elif arm == "norecover":
    patch("lares", "    [ -e \"$QMLLS_DIR/record\" ] || [ -L \"$saved\" ] || [ -e \"$saved\" ] || return 0\n", "    return 0\n")
elif arm == "nopreviewlive":
    patch("lares", "        if pid_alive \"$pid\" && argv_runs_lares \"$pid\"; then return 0; fi\n", "")
elif arm == "nolayerrow":
    patch("lares.lua", 'hl.layer_rule({ name = "lares_auth_pill_noanim", match = { namespace = "^auth-pill$" }, no_anim = true })\n', "")
elif arm == "noglobal":
    patch("lares.lua", '    { name = "lock", key = "SUPER + L", basic = true, does = "Lock the session" },\n', "")
elif arm == "docqmlls":
    patch("lares-doctor.sh", ".git|.qmlls.ini|config) ;;", ".git|config) ;;")
elif arm == "doclive":
    patch("lares-doctor.sh", " -u HYPRLAND_INSTANCE_SIGNATURE", "")
elif arm == "docleaves":
    patch("lares-doctor.sh", "    trap gone EXIT\n", "")
elif arm == "docfirst":
    patch("lares-doctor.sh", "| grep -a . | tail -1)", "| grep -a . | head -1)")
elif arm == "docforgets":
    patch("lares-doctor.sh", "        machine_ask keep\n", "        machine_ask\n")
elif arm == "docnames":
    patch("lares-doctor.sh", 'python3 -B "$SELF_DIR/lares-doctor.py" clean', "cat")
else:
    print("no such ARM: " + arm); sys.exit(3)
PY
}

if [ "${LARES_PROBE_INNER:-}" != 1 ]; then
    case ${ARM:-} in
        all)
            bad=0
            for a in nopmguard nopmargs nopmbox norecover nopreviewlive nolayerrow noglobal docqmlls doclive docleaves docfirst docforgets; do
                ARM=$a "$0" || bad=1
                echo
            done
            [ $bad -eq 0 ] && { echo "$NAME ARMS PASS"; exit 0; }
            echo "$NAME ARMS FAIL"; exit 1 ;;
        "") outer ""; exit $? ;;
        *) outer "$ARM"; exit $? ;;
    esac
fi

# =====================================================================================================
# THE INNER HALF: inside the private bus, under `env -i`, in the world
# =====================================================================================================
TOOLDIR=$ROOT/tools/shell
REPO=$W/repo
OUT=$W/out
LOGF=$LARES_FAKE/stub.log
PASSES=0 FAILS=0
FAILED=()
# shellcheck disable=SC2034   # read by the shared lib
SESSION_SIG=fakesig
# shellcheck source=tools/dev/fixtures/lares/probe_lib.sh
. "$FIX/probe_lib.sh"

export LARES_REPO=$REPO
# The restart guard reads the machine's pacman: the lock file and the processes. The world has a lock file of its own and looks
# for stand-ins named pmstub / yaystub, so a real transaction on the machine cannot refuse the probe's commands.
export LARES_PACMAN_LOCK=$W/fake/pacman/db.lck LARES_PM_COMMS="pmstub yaystub" LARES_PM_LOCKS="$W/fake/pacman/not-here $W/fake/pacman/dpkg"
PERSIST=$HOME/.local/state/lares/tool
QMLLS_STORE=$PERSIST/qmlls   # where the tool keeps a .qmlls.ini a preview set aside: persistent, the runtime dir is a tmpfs
QMLLS_TARGET0=$XDG_RUNTIME_DIR/quickshell/vfs/fakeid/.qmlls.ini
RC=0
T() {   # T <args...>: run lares; its output is $OUT/last.out, its status $RC
    timeout 120 "$TOOLDIR/lares" "$@" > "$OUT/last.out" 2>&1 < /dev/null
    RC=$?
}
rc_is() { [ "$RC" -eq "$1" ]; }
repo() { git -C "$REPO" "$@"; }
qmlls_absent() { [ ! -L "$REPO/.qmlls.ini" ] && [ ! -e "$REPO/.qmlls.ini" ]; }
qmlls_not_aside() { [ ! -e "$QMLLS_STORE/record" ] && ! compgen -G "$QMLLS_STORE/qmlls.ini.saved*" > /dev/null; }
c_qmlls_back() { [ -L "$REPO/.qmlls.ini" ] && [ "$(readlink "$REPO/.qmlls.ini")" = "$QMLLS_TARGET0" ]; }

world_up() {
    mkdir -p "$LARES_FAKE"/{ctl,qs,pacman} "$OUT" "$HOME"
    if [ -d "$XDG_RUNTIME_DIR" ]; then chmod 700 "$XDG_RUNTIME_DIR"; else mkdir -p "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"; fi
    : > "$LOGF"
    make_repo
}

# =====================================================================================================
# THE SCENARIOS
# =====================================================================================================
guard_abort() { echo "  FAIL guard: $*"; echo "$NAME RESULT FAIL (guard aborted the run before anything was changed: $*)"; exit 2; }
sc_guard() {
    note "guard: nothing here may be the real desktop"
    local c
    for c in hyprctl systemctl quickshell waybar; do
        case $(command -v "$c") in "$FIX"/bin/*) ;; *) guard_abort "$c resolves to $(command -v "$c"), not a stub" ;; esac
    done
    case ${DBUS_SESSION_BUS_ADDRESS:-} in ""|*/run/user/*) guard_abort "the session bus is not the private one" ;; esac
    case $HOME in "$W"/*) ;; *) guard_abort "HOME is not the world's" ;; esac
    case $XDG_RUNTIME_DIR in "$W"/*) ;; *) guard_abort "XDG_RUNTIME_DIR is not the world's" ;; esac
    [ "$HYPRLAND_INSTANCE_SIGNATURE" = fakesig ] || guard_abort "the signature is not fakesig"
    ok "guard: the programs that act are stubs; the bus, HOME, runtime dir and signature are the world's"
}

# ---- the restart guard -------------------------------------------------------------------------------
pm_case() {   # pm_case <busy|free> <label> <stub> <args...>: a process with that command line; what `preview --dry-run` says of it
    local want=$1 label=$2 stub=$3 p
    shift 3
    spawn_fake "$stub" "$@"
    p=$(fake_pid "$stub")
    T preview --dry-run
    if [ "$want" = busy ]; then
        check "pacman: $label is a transaction (preview --dry-run: WOULD REFUSE, exit 4)" bash -c '[ "$1" -eq 4 ] && grep -aq "WOULD REFUSE preview" "$2"' _ "$RC" "$OUT/last.out"
    else
        check "pacman: $label is none (preview --dry-run goes on, exit 0)" bash -c '[ "$1" -eq 0 ] && ! grep -aq "WOULD REFUSE" "$2"' _ "$RC" "$OUT/last.out"
    fi
    [ -n "$p" ] && kill "$p" 2> /dev/null
    waitfor 3 bash -c '[ -z "$1" ]' _ "$(fake_pid "$stub")" > /dev/null
}
db_case() {   # db_case <busy|free> <label> [EX|SH]: a program that has that lock on the database's file; what `preview --dry-run` says of it
    local p=""
    if [ -n "${3:-}" ]; then
        python3 -c 'import fcntl, sys, time
f = open(sys.argv[1], "r+")
fcntl.lockf(f, getattr(fcntl, "LOCK_" + sys.argv[2]))
open(sys.argv[1] + ".held", "w").close()
time.sleep(30)' "$LARES_FAKE/pacman/dpkg" "$3" & p=$!
        waitfor 5 test -e "$LARES_FAKE/pacman/dpkg.held" > /dev/null
    fi
    T preview --dry-run
    if [ "$1" = busy ]; then
        check "pacman: $2 is a transaction (preview --dry-run: WOULD REFUSE, exit 4, who holds what)" bash -c '[ "$1" -eq 4 ] && grep -aq "WOULD REFUSE preview: a package transaction runs (python.* holds .*/dpkg)" "$2"' _ "$RC" "$OUT/last.out"
    else
        check "pacman: $2 is none (preview --dry-run goes on, exit 0)" bash -c '[ "$1" -eq 0 ] && ! grep -aq "WOULD REFUSE" "$2"' _ "$RC" "$OUT/last.out"
    fi
    if [ -n "$p" ]; then kill "$p" 2> /dev/null; wait "$p" 2> /dev/null; fi
    rm -f "$LARES_FAKE/pacman/dpkg.held"
}
sc_pacman() {
    note "pacman: the restart guard (a shell started mid-update would load a half-replaced Qt)"
    : > "$LARES_FAKE/pacman/db.lck"
    mark pm
    T preview
    check "pacman: preview is refused while db.lck exists (exit 4, the reason), before the nested session is made" bash -c '
        [ "$1" -eq 4 ] && grep -aq "preview refused: a package transaction runs" "$2" && grep -aq "db.lck exists" "$2"' _ "$RC" "$OUT/last.out"
    check "pacman: ... nothing of the preview was started" no_since pm "LOCKENV up"
    check "pacman: ... and, with no terminal to read it, the refusal is said through hyprctl notify" has_since pm "HYPRCTL notify 0 15000 0 lares preview refused"
    T preview --dry-run
    check "pacman: preview --dry-run says WOULD REFUSE (exit 4) and runs nothing" bash -c '[ "$1" -eq 4 ] && grep -aq "WOULD REFUSE preview" "$2"' _ "$RC" "$OUT/last.out"
    T preview --dry-run --force
    check "pacman: --force goes on (the dry run says so, exit 0)" bash -c '[ "$1" -eq 0 ] && grep -aq "force: it goes on" "$2"' _ "$RC" "$OUT/last.out"
    rm -f "$LARES_FAKE/pacman/db.lck"
    pm_case busy "pacman -Syu" pmstub -Syu
    pm_case busy "pacman -S foo" pmstub -S foo
    pm_case busy "pacman -U x.pkg.tar.zst" pmstub -U x.pkg.tar.zst
    pm_case busy "pacman -Rns foo" pmstub -Rns foo
    pm_case busy "yay (no argument = -Syu)" yaystub -Syu --noconfirm
    pm_case free "checkupdates (pacman -Sy --dbpath <a copy>)" pmstub -Sy --dbpath /tmp/checkup-db-x --logfile /dev/null
    pm_case free "pacman -Ss foo" pmstub -Ss foo
    pm_case free "pacman -Si foo" pmstub -Si foo
    pm_case free "yay -Qua" yaystub -Qua
    if command -v bwrap > /dev/null; then SPAWN_IN="bwrap --dev-bind / / --unshare-pid --proc /proc" pm_case free "pacman -Syu in a container" pmstub -Syu; fi
    : > "$LARES_FAKE/pacman/dpkg"       # apt, dnf, zypper: this file is always there
    db_case free "dpkg's lock file with nobody's lock on it"
    db_case free "a program that only reads the package database" SH
    db_case busy "a write lock on the package database" EX
}

# ---- preview, for real, against a stand-in for tools/dev/lock_env.sh ---------------------------------------------
preview_shell_up() { has_since pv "QUICKSHELL ready"; }
last_shell_started_without_qmlls() { grep -a "QUICKSHELL start" "$LOGF" | tail -1 | grep -aq "qmlls=absent"; }
sc_preview() {
    note "preview: the whole command against a stand-in lock_env: the .qmlls.ini is set aside for its life"
    rm -rf /tmp/lrlk-f6pv
    mark pv
    ( LARES_PREVIEW_ENV=f6pv "$TOOLDIR/lares" preview > "$OUT/pv.out" 2>&1 < /dev/null & echo $! > "$OUT/pv.pid" )
    waitfor 15 preview_shell_up
    check "preview: nested session up with HOST=window, the gaps set, the shell started with mock services" \
        ordered pv "LOCKENV up [LOCK_ENV=f6pv HOST=window]" "LOCKENV hyprctl eval" "LOCKENV run env SHELL_SERVICES=mock" "QUICKSHELL start"
    check "preview: the repo's .qmlls.ini is set aside while it runs, and the shell started without one" bash -c 'qmlls(){ [ ! -L "$1/.qmlls.ini" ] && [ ! -e "$1/.qmlls.ini" ]; }; qmlls "$1"' _ "$REPO"
    check "preview: the shell started in a root with no .qmlls.ini" last_shell_started_without_qmlls
    check "preview: the link is kept in the persistent state dir, recorded as the preview's (its pid)" bash -c 'grep -qx "owner=preview:$(cat "$1/pv.pid")" "$2/record"' _ "$OUT" "$QMLLS_STORE"
    T apply --commit clock modules/clock/ClockStyle.qml   # any command that is not a pure query looks for a stranded link first
    check "preview: another lares command leaves a running preview's .qmlls.ini alone" qmlls_absent
    LARES_PREVIEW_ENV=f6pv T preview
    check "preview: a second preview is refused while the environment is up (exit 1)" bash -c '[ "$1" -eq 1 ] && grep -aq "is up already" "$2"' _ "$RC" "$OUT/last.out"
    kill -TERM "$(cat "$OUT/pv.pid")"
    check "preview: ended (TERM, like Ctrl-C): the nested session goes down" waitfor 10 bash -c 'grep -aq "LOCKENV down" <(sed -n "/^MARK pv\$/,\$p" "$1")' _ "$LOGF"
    check "preview: ... and the .qmlls.ini is back, the same link" waitfor 5 c_qmlls_back
    check "preview: ... and nothing is left aside" qmlls_not_aside
    check "preview: ... and the environment is gone" waitfor 5 bash -c '[ ! -e /tmp/lrlk-f6pv ]'
    local q; for q in $(fake_pids quickshell); do kill "$q" 2> /dev/null; done
}

# ---- a preview that died without giving its link back ---------------------------------------------
strand() {   # strand <owner pid>: the root's link set aside as a preview with that pid would have left it
    mkdir -p "$QMLLS_STORE"
    printf 'root=%s\nowner=preview:%s\n' "$REPO" "$1" > "$QMLLS_STORE/record"
    mv -T "$REPO/.qmlls.ini" "$QMLLS_STORE/qmlls.ini.saved"
}
sc_stranded() {
    note "stranded: a preview that ended without giving its .qmlls.ini back (a reboot, a kill -9)"
    strand 999999
    T preview --dry-run
    check "stranded: a dry run says it WOULD PUT BACK the link, and does not" bash -c 'grep -aq "WOULD PUT BACK the .qmlls.ini a preview set aside" "$1" && [ ! -L "$2/.qmlls.ini" ]' _ "$OUT/last.out" "$REPO"
    T apply --commit clock modules/clock/ClockStyle.qml
    check "stranded: the next command puts the .qmlls.ini back (the same link) and says so" bash -c '
        [ "$(readlink "$1/.qmlls.ini")" = "$2" ] && grep -aq "qmlls.ini   put back" "$3"' _ "$REPO" "$QMLLS_TARGET0" "$OUT/last.out"
    check "stranded: ... and keeps nothing aside" qmlls_not_aside
    strand 999999
    rm -f "$QMLLS_STORE/qmlls.ini.saved"
    T apply --commit clock modules/clock/ClockStyle.qml
    check "stranded: with the saved link gone too, the link HEAD tracks comes back" bash -c '[ "$(readlink "$1/.qmlls.ini")" = "$2" ]' _ "$REPO" "$QMLLS_TARGET0"
    check "stranded: ... and the record is dropped" qmlls_not_aside
    spawn_fake waybar   # a live pid whose command line is no lares: not a preview any more
    strand "$(fake_pid waybar)"
    T apply --commit clock modules/clock/ClockStyle.qml
    check "stranded: a pid that lives but is no lares (a reused pid) does not hold the link: it is put back" c_qmlls_back
    kill "$(fake_pid waybar)" 2> /dev/null
}

# ---- apply ------------------------------------------------------------------------------------------
c_head_is() { [ "$(repo rev-parse HEAD)" = "$1" ]; }
c_commit_files() { [ "$(repo show --name-only --format= HEAD | sort | paste -sd,)" = "$1" ]; }
c_staged_is() { [ "$(repo diff --cached --name-only | paste -sd,)" = "$1" ]; }
c_subject_is() { [ "$(repo log -1 --format=%s)" = "$1" ]; }
c_no_trailer() { ! repo log -1 --format=%B | grep -qi "co-authored"; }
sc_apply() {
    note "apply --commit with nothing deployed: exactly the named files"
    local head0 count0
    printf 'Item { property int value: 2 }\n' > "$REPO/modules/clock/ClockStyle.qml"
    printf 'Item { property int value: 2 }\n' > "$REPO/modules/stocks/StocksStyle.qml"
    printf 'Item { property int value: 3 }\n' > "$REPO/modules/clock/Other.qml"
    repo add modules/clock/Other.qml                               # a stranger, staged (somebody else's work)
    printf 'untracked\n' > "$REPO/modules/clock/Stray.qml"          # a stranger, untracked
    count0=$(repo rev-list --count HEAD)
    T apply --commit clock modules/clock/ClockStyle.qml "$REPO/modules/stocks/StocksStyle.qml"
    check "apply: exit 0, committed; nothing is deployed, so committed only" bash -c '[ "$1" -eq 0 ] && grep -aq "committed" "$2" && grep -aq "nothing is deployed: committed only" "$2"' _ "$RC" "$OUT/last.out"
    check "apply: the title is 'PROBE - tuning: clock' (the repo's user.name, Probe)" c_subject_is "PROBE - tuning: clock"
    check "apply: no Co-Authored-By trailer (the commit is the user's)" c_no_trailer
    check "apply: the commit holds exactly the two named files (one named relative, one absolute)" c_commit_files "modules/clock/ClockStyle.qml,modules/stocks/StocksStyle.qml"
    check "apply: exactly one commit was added" test "$(repo rev-list --count HEAD)" -eq $(( count0 + 1 ))
    check "apply: the staged stranger (Other.qml) is still staged and uncommitted" c_staged_is "modules/clock/Other.qml"
    check "apply: the untracked stranger (Stray.qml) is still untracked" bash -c 'git -C "$1" status --porcelain | grep -qx "?? modules/clock/Stray.qml"' _ "$REPO"
    head0=$(repo rev-parse HEAD)
    T apply --commit clock modules/clock/ClockStyle.qml
    check "apply: files with no change are not committed" bash -c '[ "$1" -eq 0 ] && grep -aq "nothing changed" "$2"' _ "$RC" "$OUT/last.out"
    check "apply: HEAD did not move" c_head_is "$head0"
    T apply --commit clock modules/clock/Stray.qml
    check "apply: a new (untracked) file is committed when named" c_commit_files "modules/clock/Stray.qml"
    check "apply: the staged stranger is still staged after the second commit" c_staged_is "modules/clock/Other.qml"
    head0=$(repo rev-parse HEAD)
    mv -T "$REPO/.qmlls.ini" "$OUT/qmlls.keep"; printf 'x\n' > "$REPO/.qmlls.ini"
    T apply --commit clock /etc/hostname
    check "apply: a file outside the repo is refused (exit 1)" rc_is 1
    T apply --commit clock .qmlls.ini
    check "apply: .qmlls.ini is refused (exit 1)" rc_is 1
    T apply --commit clock modules/clock
    check "apply: a directory is refused (exit 1)" rc_is 1
    T apply --commit clock modules/clock/Nope.qml
    check "apply: a file that is neither on disk nor tracked is refused (exit 1)" rc_is 1
    T apply --commit clock
    check "apply: no files is a usage error (exit 2)" rc_is 2
    T apply modules/clock/ClockStyle.qml
    check "apply: without --commit is a usage error (exit 2)" rc_is 2
    check "apply: none of the refusals committed anything" c_head_is "$head0"
    rm -f "$REPO/.qmlls.ini"; mv -T "$OUT/qmlls.keep" "$REPO/.qmlls.ini"
    repo reset -q -- modules/clock/Other.qml
}

# ---- the tables against the modules -----------------------------------------------------------------
lua_actions() { sed -nE 's/^    \{ name = "([^"]+)", key = "([^"]*)".*/\1|\2|&/p' "$TOOLDIR/lares.lua"; }   # name|key|the line, one per action
c_osd_actions_match() {   # what a key of the OSD's does: every key and name of modules/osd/OsdShortcuts.qml's header is an action's, with its option (the media
    local header ours     # toggle and the lock keys have two keys, of which lares.lua proposes one)
    header=$(sed -nE 's|^// *hl\.bind\("([^"]+)", *osd\("([^"]+)"\), *K\).*|\2 locked|p; s|^// *hl\.bind\("([^"]+)", *osd\("([^"]+)"\), *\{ non_consuming = true \}\).*|\2 nonconsuming|p' "$ROOT/modules/osd/OsdShortcuts.qml" | sort -u)
    ours=$(lua_actions | sed -nE 's/^(osd-[a-z-]+)\|.* opt = "([a-z]+)".*/\1 \2/p' | sort -u)
    [ -n "$header" ] && [ "$header" = "$ours" ] || { diff <(echo "$header") <(echo "$ours") >&2; return 1; }
}
c_osd_keys_match() { local n k; while IFS='|' read -r n k _; do case $n in osd-*) grep -qE "^// *hl\.bind\(\"${k//+/\\+}\", *osd\(\"$n\"\)" "$ROOT/modules/osd/OsdShortcuts.qml" || { echo "$n: $k" >&2; return 1; } ;; esac; done < <(lua_actions); }
c_keys_apart() { [ -z "$(lua_actions | cut -d'|' -f2 | grep . | sort | uniq -d)" ] && [ -z "$(lua_actions | cut -d'|' -f1 | sort | uniq -d)" ]; }
c_layer_namespaces_match_code() {   # every layer surface the shell opens has a rule, and no rule names a surface that is gone
    local code ours
    code=$(grep -rhoE 'WlrLayershell\.namespace: *"[^"]+"' "$ROOT/modules" "$ROOT/shell.qml" | sed -E 's/.*"([^"]+)"/\1/' | sort -u)
    ours=$(sed -nE 's/^hl\.layer_rule\(.* namespace = "\^([^$]+)\$".*/\1/p' "$TOOLDIR/lares.lua" | sort -u)
    [ -n "$code" ] && [ "$code" = "$ours" ] || { diff <(echo "$code") <(echo "$ours") >&2; return 1; }
}
c_globals_match_code() {   # every GlobalShortcut name the modules declare is an action of lares.lua or one of OWN_GLOBALS, and back
    local code ours own
    code=$( { grep -rh -A3 'GlobalShortcut {' "$ROOT/modules" --include=*.qml | sed -nE 's/^ *name: *"([^"]+)".*/\1/p'
              sed -nE '/property var keys: \[/,/^ *\]/s/^ *\{ name: "([^"]+)".*/\1/p' "$ROOT/modules/shell/ShortcutRouter.qml"
              sed -nE 's|^// *hl\.bind\("[^"]+", *osd\("([^"]+)"\).*|\1|p' "$ROOT/modules/osd/OsdShortcuts.qml"; } | sort -u)
    own=$(sed -nE "s/^OWN_GLOBALS='([^']*)'.*/\1/p" "$TOOLDIR/lares")
    # shellcheck disable=SC2086
    ours=$( { lua_actions | grep -v ' run = ' | cut -d'|' -f1; printf '%s\n' $own; } | sort -u)
    [ -n "$code" ] && [ "$code" = "$ours" ] || { diff <(echo "$code") <(echo "$ours") >&2; return 1; }
}
sc_tables() {
    note "tables: lares.lua against the modules"
    check "tables: the OSD's actions of lares.lua are OsdShortcuts.qml's header, option for option" c_osd_actions_match
    check "tables: ... and the key each proposes is one of the header's" c_osd_keys_match
    check "tables: no two actions of lares.lua share a name or propose one key" c_keys_apart
    check "tables: the layer rules name exactly the namespaces the code opens (WlrLayershell.namespace in modules/)" c_layer_namespaces_match_code
    check "tables: the globals are every GlobalShortcut the modules declare (actions of lares.lua + OWN_GLOBALS), no more" c_globals_match_code
}

# ---- setup on another distribution ----------------------------------------------------------------------
# The machine's own programs stay in sight; Qt's modules are looked for in an empty place, so every distribution has something to install.
# tools/dev/distros.sh is the whole of it, on the distributions themselves.
setup_on() {   # setup_on <ID> [quickshell]: `lares setup` as that distribution would have it
    printf 'ID=%s\nNAME="%s"\n' "$1" "$1" > "$OUT/os-release"
    LARES_OS_RELEASE=$OUT/os-release LARES_QML_DIRS=/nowhere LARES_QUICKSHELL=${2:-quickshell} timeout 60 "$TOOLDIR/lares" setup > "$OUT/setup-$1.out" 2>&1 < /dev/null
}
sc_distros() {
    note "distros: the install lines of setup, per distribution"
    local id line v
    check "distros: every row of needs.tsv has its eight columns, none empty" awk -F'\t' '!/^#/ && NF { if (NF != 8) exit 1; for (i = 1; i <= 8; i++) if ($i == "") exit 1 }' "$TOOLDIR/needs.tsv"
    while IFS='|' read -r id line; do
        setup_on "$id"
        check "distros: $id: $line" grep -aqE "^ +$line( |$)" "$OUT/setup-$id.out"
    done <<'LINES'
arch|sudo pacman -S --needed .*qt6-multimedia
debian|sudo apt install .*qml6-module-qtmultimedia
ubuntu|sudo apt install .*qml6-module-qtquick-effects
fedora|sudo dnf install .*qt6-qtmultimedia
opensuse-tumbleweed|sudo zypper install .*qt6-multimedia-imports
nixos|environment\.systemPackages = .*qt6\.qtmultimedia
LINES
    setup_on gentoo
    check "distros: one it does not know gets no install line, and is told where the names are" bash -c '! grep -aqE "^ +sudo (pacman|apt|dnf|zypper)" "$1" && grep -aq "needs.tsv has the package names" "$1"' _ "$OUT/setup-gentoo.out"
    for v in "Quickshell 0.3.1 (revision x)" "noctalia-qs 0.0.12 (revision , distributed by openSUSE)" "Quickshell 0.10.0 (revision x)"; do
        printf '#!/bin/sh\necho "%s"\n' "$v" > "$OUT/qs-stub"; chmod +x "$OUT/qs-stub"
        setup_on arch "$OUT/qs-stub"
        case $v in
            *0.3.1*) check "distros: an older Quickshell is a thing to do" grep -aqE "^  TO DO +quickshell +0\.3\.1 is older than" "$OUT/setup-arch.out" ;;
            noct*) check "distros: a fork of Quickshell is named as one" grep -aqE "^  - +quickshell +this is noctalia-qs 0\.0\.12, a fork" "$OUT/setup-arch.out" ;;
            *) check "distros: 0.10.0 is newer than 0.3.2" grep -aqE "^  ok +quickshell +0\.10\.0" "$OUT/setup-arch.out" ;;
        esac
    done
}

# ---- doctor ---------------------------------------------------------------------------------------------
# A stand-in quickshell that says what $OUT/says holds, notes what it was given, and stays until it is stopped -- or ends with the status in $OUT/ends.
doc() {   # doc <what it says> [<args of lares doctor>]: the answer is $OUT/doc.out, its status $RC
    printf '%b' "$1" > "$OUT/says"; shift
    LARES_QUICKSHELL=$OUT/qs-unseen LARES_UNSEEN_TIMEOUT=${LIMIT:-10} timeout 60 "$TOOLDIR/lares" doctor "$@" > "$OUT/doc.out" 2>&1 < /dev/null
    RC=$?
}
doc_says() { grep -aqE -- "$1" "$OUT/doc.out" || { sed -n 3,9p "$OUT/doc.out" | sed 's/^/      /'; return 1; }; }
saw() { grep -qE -- "$1" "$OUT/saw"; }
no_trace() { [ -z "$(ls -A "$OUT/tmp")" ] && gone "$(sed -n 's/^PID //p' "$OUT/saw")"; }
rows_of() { sed -nE "s/^  ($1) +(.{22}) .*/\\2/p" "$2" | sed 's/ *$//' | sort; }      # the names of the rows with that mark
sc_doctor() {
    local -x LARES_REPO=$OUT/tree TMPDIR=$OUT/tmp LARES_ROOT_PREFIX=$OUT/root
    note "doctor: four questions, asked of stand-ins"
    local up='\e[34m DEBUG\e[0m qml: LARES scale FAKE-1 1.25\n DEBUG qml: LARES ready screens=1\n DEBUG qml: LARES settled screens=1\n' before pid a b
    mkdir -p "$OUT/tree/modules/shell" "$OUT/tree/config" "$OUT/tmp" "$OUT/root" "$HOME/.config/quickshell/config"
    touch "$OUT/tree/shell.qml" "$OUT/tree/modules/shell/ShellUnseen.qml" "$OUT/tree/.qmlls.ini"; mkdir -p "$OUT/tree/.git" "$OUT/tree/.examples"
    cp "$ROOT/.examples/lares.jsonc" "$OUT/tree/.examples/"
    echo '{ "modules": { "wiki": false } }' > "$HOME/.config/quickshell/config/lares.jsonc"
    cat > "$OUT/qs-unseen" <<S
#!/bin/bash
[ "\$1" != --version ] || { echo "\${FAKE_NAME:-Quickshell 0.3.2} (revision stand-in)"; exit; }
{ echo "PID \$\$"; env; echo "ARGV \$*"; ls -A "\$(dirname "\${@: -1}")" | sed 's/^/TREE /'; ls "\$XDG_STATE_HOME/lares-shell-mock/config" | sed 's/^/CONFIG /'; } > "$OUT/saw"
cat "$OUT/says"
[ ! -e "$OUT/ends" ] || exit "\$(cat "$OUT/ends")"
exec sleep 100
S
    chmod +x "$OUT/qs-unseen"
    before=$(cd "$HOME" && find . -type f -printf '%p %T@\n' | sort)
    doc "$up"
    check "doctor: a shell that starts: yes, and how long it took" doc_says '^  starts +yes, in [0-9]+\.[0-9] s\. Loaded unseen: this folder, nothing is deployed yet$'
    check "doctor: ... leaves no shell and no folder behind" no_trace
    check "doctor: ... its size on each screen, as it worked it out" doc_says '^  screens +FAKE-1 [0-9]+ x [0-9]+ at [0-9.]+, the shell at 1\.25$'
    check "doctor: ... and that a module is switched off" doc_says '^  off +wiki \(lares\.jsonc'
    check "doctor: the shell it loads is told to be unseen, on stand-in data" bash -c 'grep -qx "LARES_UNSEEN=\[{.name.:.FAKE-1.*" "$1" && grep -qx "SHELL_SERVICES=mock" "$1" && grep -qx "QT_QPA_PLATFORM=offscreen" "$1"' _ "$OUT/saw"
    check "doctor: ... nothing of the session reaches it: no display, no compositor, no bus, no folder of yours" bash -c '
        ! grep -qE "^(DISPLAY|WAYLAND_DISPLAY|HYPRLAND_INSTANCE_SIGNATURE)=" "$1" && ! grep -qF "DBUS_SESSION_BUS_ADDRESS=$3" "$1" &&
        ! grep -E "^(HOME|XDG_[A-Z]+_(HOME|DIR))=" "$1" | grep -qvF "=$2/"' _ "$OUT/saw" "$OUT/tmp" "$DBUS_SESSION_BUS_ADDRESS"
    check "doctor: ... it starts beside every file of the tree, without the .qmlls.ini, git's folder and your config" bash -c '
        [ "$(sed -n "s/^TREE //p" "$1" | sort | paste -sd" ")" = ".examples modules shell.qml" ]' _ "$OUT/saw"
    check "doctor: ... and has your lares.jsonc, for what is off and how big it is" saw '^CONFIG lares\.jsonc$'
    check "doctor: there are things to do here: exit 1" rc_is 1
    check "doctor: the one file of the home it writes is its own, the machine file" bash -c '
        [ "$(comm -3 <(echo "$2") <(cd "$1" && find . -type f -printf "%p %T@\n" | sort) | sed "s/^\t//; s/ .*//" | sort -u)" = ./.local/state/lares/machine.json ]' _ "$HOME" "$before"
    check "doctor: ... and it says where that is" doc_says '^  kept in +~/\.local/state/lares/machine\.json$'

    # what could still be set, against the rows of setup
    rm -f "$HOME/.local/state/lares/machine.json"
    LARES_QUICKSHELL=$OUT/qs-unseen timeout 60 "$TOOLDIR/lares" setup > "$OUT/setup.out" 2>&1 < /dev/null
    check "doctor: setup looks at the machine too, and writes nothing" test ! -e "$HOME/.local/state/lares/machine.json"
    sed -n '/^what could still/,$p' "$OUT/doc.out" > "$OUT/still.out"
    a=$(rows_of 'TO DO' "$OUT/setup.out") b=$(rows_of 'TO DO' "$OUT/still.out")
    check "doctor: everything setup has TO DO, and nothing else, is TO DO here" bash -c '[ -n "$1" ] && [ "$1" = "$2" ]' _ "$a" "$b"
    a=$(comm -13 <(rows_of - "$OUT/setup.out") <(rows_of - "$OUT/still.out")) b=$(rows_of - "$OUT/still.out" | grep -c .)
    check "doctor: every row it says can wait is one of setup's ($b of them)" bash -c '[ -z "$1" ] && [ "$2" -gt 3 ]' _ "$a" "$b"
    check "doctor: what is in place is no row here" bash -c '! grep -q "^  ok " "$1"' _ "$OUT/still.out"
    check "doctor: what Lares needs comes before what can wait" bash -c '[ "$(grep -nE "^  TO DO" "$1" | tail -1 | cut -d: -f1)" -lt "$(grep -nE "^  - " "$1" | head -1 | cut -d: -f1)" ]' _ "$OUT/still.out"
    check "doctor: no step of root is printed here, only the command that prints it" bash -c 'grep -qE "lares setup R[0-9] prints how" "$1" && ! grep -qE "^R[0-9]  |: below$" "$1"' _ "$OUT/still.out"

    # the ways a start goes wrong
    doc ' WARN qml: LARES root file: ShellUnseen did not load: file:///x/modules/shell/ShellFrame.qml:9:1: Type Outer unavailable\nfile:///x/modules/Outer.qml:3:1: module "QtMultimedia" is not installed\n\n  INFO: Configuration Loaded\n DEBUG qml: more\n'
    check "doctor: a shell that does not load: no, and why, from the file with the mistake in it" doc_says '^  starts +no: .*Outer\.qml:3:1: module "QtMultimedia" is not installed$'
    check "doctor: ... leaves no shell and no folder behind (2)" no_trace
    FAKE_NAME="noctalia-qs 0.0.12" doc "$up WARN scene: modules/x.qml[3:1]: TypeError: made up\\n"
    check "doctor: a warning of the shell's is shown under its yes" bash -c 'grep -aqE "^  starts +yes, .*and it complains" "$1" && grep -aqE "^ +WARN scene: modules/x\.qml" "$1"' _ "$OUT/doc.out"
    check "doctor: a fork of Quickshell goes by its own name" doc_says '^  system .*, noctalia-qs 0\.0\.12$'
    echo 139 > "$OUT/ends"; doc 'some last words\n'; rm "$OUT/ends"
    check "doctor: a shell that crashes: no, its status and its last words" bash -c 'grep -aqE "^  starts +no: quickshell stopped by itself \(status 139\)" "$1" && grep -aqE "^ +some last words" "$1"' _ "$OUT/doc.out"
    LIMIT=1 doc ''
    check "doctor: a shell that says nothing: no, after the time it is given" doc_says '^  starts +no: it says nothing after 1 s'
    check "doctor: ... leaves no shell and no folder behind (3)" no_trace
    : > "$LARES_FAKE/pacman/db.lck"; doc "$up"; rm "$LARES_FAKE/pacman/db.lck"
    check "doctor: in the middle of a package transaction no shell is started" doc_says '^  starts +not asked: a package transaction runs'
    LARES_QUICKSHELL=$OUT/none timeout 60 "$TOOLDIR/lares" doctor > "$OUT/doc.out" 2>&1 < /dev/null
    check "doctor: without quickshell: no, and why" doc_says '^  starts +no: quickshell is not installed'

    echo systemd-networkd.service > "$LARES_FAKE/units"; doc "$up"; rm "$LARES_FAKE/units"
    check "doctor: a network that is not NetworkManager's: who has it, and what the popup can do then" doc_says '^  - +the network popup +NetworkManager does not run here \(systemd-networkd has the network\)'
    doc "$up"
    check "doctor: ... and with NetworkManager no word of it" bash -c '! grep -q "the network popup" "$1"' _ "$OUT/doc.out"

    # Ctrl-C while it loads
    : > "$OUT/says"; rm -f "$OUT/saw"
    LARES_QUICKSHELL=$OUT/qs-unseen setsid "$TOOLDIR/lares" doctor > /dev/null 2>&1 < /dev/null &
    waitfor 10 test -s "$OUT/saw"
    pid=$(sed -n 's/^PID //p' "$OUT/saw"); kill -TERM -- "-$(ps -o sid= -p "$pid" | tr -d ' ')"
    check "doctor: ended while the shell loads, it leaves nothing" waitfor 5 no_trace

    # the first command on a machine that has nothing yet: a /usr/bin without python3 and jq (links to the real one, which stands aside)
    if command -v bwrap > /dev/null; then
        mkdir -p "$OUT/real" "$OUT/few"
        for a in /usr/bin/*; do case ${a##*/} in python*|jq) ;; *) printf '%s\0' "$OUT/real/${a##*/}" ;; esac; done | xargs -0 ln -s -t "$OUT/few"
        LARES_QUICKSHELL=$OUT/none PATH=/usr/bin timeout 60 bwrap --dev-bind / / --ro-bind /usr/bin "$OUT/real" --ro-bind "$OUT/few" /usr/bin \
            /usr/bin/bash "$TOOLDIR/lares" doctor > "$OUT/doc.out" 2>&1 < /dev/null; RC=$?
        check "doctor: without python3 and jq it says what to install first, and nothing goes wrong on the way" bash -c '
            [ "$1" -eq 1 ] && grep -aq "not asked: that needs python3 and jq" "$2" && grep -aqE "^  TO DO +programs +missing: .*python3" "$2" && ! grep -aqE "not found|line [0-9]+:|denied" "$2"' _ "$RC" "$OUT/doc.out"
    else echo "  (bubblewrap is not installed: the machine without python3 is skipped)"; fi

    doc "${up} WARN scene: $HOME/x.qml: from aa:bb:cc:dd:ee:ff\n" --report
    check "doctor: --report is one block to paste, and which Lares it is about (exit 0)" bash -c '
        [ "$1" -eq 0 ] && [ "$(head -1 "$2")" = "\`\`\`text" ] && [ "$(tail -1 "$2")" = "\`\`\`" ] && [ "$(grep -c "\`\`\`" "$2")" -eq 2 ] && sed -n 2p "$2" | grep -qE "^Lares .* in the folder, .* deployed$"' _ "$RC" "$OUT/doc.out"
    check "doctor: ... the four answers are in it" bash -c 'for w in "does the shell start" "this machine" "what each module can do with it" "what could still be set"; do grep -qx "$w" "$1" || exit 1; done' _ "$OUT/doc.out"
    check "doctor: ... nobody's home is in it, and no address" bash -c 'grep -q "WARN scene: ~/x.qml: from <address>" "$1" && ! grep -qF -- "$2" "$1"' _ "$OUT/doc.out" "$HOME"

    T doctor --json
    check "doctor: --json is the machine and what cannot work on it (exit 0)" bash -c '[ "$1" -eq 0 ] && jq -e ".version == 1 and (.cannot | type == \"object\") and (.names | has(\"cpu\"))" "$2" > /dev/null' _ "$RC" "$OUT/last.out"
    T doctor --nonsense
    check "doctor: an unknown argument is a usage error (exit 2)" rc_is 2
    rm -f "$HOME/.config/quickshell/config/lares.jsonc"
}

# ---- update-running -------------------------------------------------------------------------------------
sc_update() {
    note "update: update-running"
    local marker=$HOME/.local/state/lares/system-update/last-run.json p
    mkdir -p "${marker%/*}"
    spawn_fake pmstub -Q
    p=$(fake_pid pmstub)
    printf '{"state": "running", "pid": %s}\n' "$p" > "$marker"
    T update-running
    check "update: a run the marker says runs, whose pid lives: its pid (exit 0)" bash -c '[ "$1" -eq 0 ] && [ "$(cat "$2")" = "$3" ]' _ "$RC" "$OUT/last.out" "$p"
    printf '{"state": "done", "pid": %s}\n' "$p" > "$marker"
    T update-running
    check "update: a finished run is none (exit 1, nothing printed)" bash -c '[ "$1" -eq 1 ] && [ ! -s "$2" ]' _ "$RC" "$OUT/last.out"
    kill "$p"; waitfor 3 gone "$p"
    printf '{"state": "running", "pid": %s}\n' "$p" > "$marker"
    T update-running
    check "update: a run whose pid is gone is none (exit 1)" rc_is 1
    rm -f "$marker"
}

# ---- misc -------------------------------------------------------------------------------------------
sc_misc() {
    note "misc"
    T preview --dry-run
    check "preview: --dry-run prints the nested-Hyprland commands (HOST=window, mock services) and runs none" bash -c '
        [ "$1" -eq 0 ] && grep -aq "HOST=window" "$2" && grep -aq "SHELL_SERVICES=mock" "$2" && grep -aq "quickshell -n -p" "$2" && [ ! -e /tmp/lrlk-shellpv ]' _ "$RC" "$OUT/last.out"
    T help
    check "help: prints the commands (exit 0) and stops at the divider" bash -c '
        [ "$1" -eq 0 ] && grep -aq "lares deploy" "$2" && grep -aq "lares binds" "$2" && grep -aq "lares setup" "$2" && grep -aq "lares cleanup-marks" "$2" &&
        ! grep -aq "THE SNAPSHOTS" "$2"' _ "$RC" "$OUT/last.out"
    T nonsense
    check "an unknown command is a usage error (exit 2)" rc_is 2
    T trial on
    check "'trial' is gone: exit 2 and it says so" bash -c '[ "$1" -eq 2 ] && grep -aq "is gone" "$2"' _ "$RC" "$OUT/last.out"
    T revert
    check "'revert' is gone: exit 2" rc_is 2
    T root-steps
    check "'root-steps' is gone: exit 2, and it names setup" bash -c '[ "$1" -eq 2 ] && grep -aq "lares setup" "$2"' _ "$RC" "$OUT/last.out"
    T binds apply
    check "'binds apply' is gone (exit 1, it says so)" bash -c '[ "$1" -eq 1 ] && grep -aq "is gone" "$2"' _ "$RC" "$OUT/last.out"
    T oled status
    check "oled with nothing deployed: exit 3" rc_is 3
    T oled on
    check "'oled on' is gone (the switch is shell.jsonc's oled.enabled): exit 2" rc_is 2
    T oled off
    check "'oled off' is gone: exit 2" rc_is 2
    T status
    check "status with nothing deployed: exit 3, it says so" bash -c '[ "$1" -eq 3 ] && grep -aq "nothing is deployed" "$2"' _ "$RC" "$OUT/last.out"
    check "no command of this run wrote a config file of the home (there is none: the home holds the tool's own state only)" bash -c '
        [ -z "$(find "$1" -path "$1/.local/state" -prune -o -type f -print | head -1)" ]' _ "$HOME"
    if command -v shellcheck > /dev/null; then
        check "shellcheck: lares, lares-supervise, lares-lib.sh and the two probes are clean" \
            shellcheck -x "$ROOT/tools/shell/lares" "$ROOT/tools/shell/lares-supervise" "$ROOT/tools/shell/lares-lib.sh" "$ROOT/tools/shell/lares-uninstall.sh" "$ROOT/tools/shell/lares-ask.sh" "$ROOT/tools/shell/lares-setup-run.sh" "$ROOT/tools/shell/lares-doctor.sh" \
            "$ROOT/tools/dev/lares_tool_probe.sh" "$ROOT/tools/dev/lares_deploy_probe.sh"
    else
        echo "  (shellcheck is not installed: skipped; bash -n is the quick tier's)"
    fi
}

sc_final() {
    check "final: no .qmlls.ini is left aside in the state dir" qmlls_not_aside
}

# ---- the run ------------------------------------------------------------------------------------------
world_up
if [ -n "${ARM:-}" ]; then
    rm -rf "$W/armed"; mkdir -p "$W/armed"; cp -R "$ROOT/tools/shell" "$ROOT/tools/lib" "$W/armed/"
    arm_patch "$W/armed/shell" "$ARM" || { echo "$NAME RESULT FAIL (the ARM could not be applied)"; exit 3; }
    TOOLDIR=$W/armed/shell
fi
sc_guard   # always first, whatever ONLY says: nothing below may run before the world is proven to be the world
SCENARIOS=${ONLY:-}
if [ -z "$SCENARIOS" ]; then
    if [ -n "${ARM:-}" ]; then SCENARIOS=$(arm_scenarios "$ARM"); else SCENARIOS="pacman preview stranded apply tables update distros doctor misc final"; fi
fi
for s in $SCENARIOS; do   # a name that is no scenario is a failure, not a pass of fewer checks
    [ "$s" = guard ] && continue
    if declare -F "sc_$s" > /dev/null; then "sc_$s"; else bad "no such scenario: $s"; fi
done
if [ "$FAILS" -eq 0 ]; then
    echo "$NAME RESULT PASS ($PASSES checks)"
else
    echo "$NAME RESULT FAIL ($FAILS of $(( PASSES + FAILS )) failed: $(IFS=';'; echo "${FAILED[*]}"))"
fi
