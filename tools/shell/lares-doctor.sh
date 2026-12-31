# shellcheck shell=bash disable=SC2154   # sourced by `lares`, whose paths, rows and colours it uses
# lares-doctor.sh -- `lares doctor`: four questions about this machine. It changes nothing of yours and asks nothing of the shell that runs; the shell it
# loads to see whether it starts shows nothing, touches nothing and is gone after a few seconds. The one file it writes is Lares' own, the machine file:
# what it found, for whoever needs to know (lares-doctor.py has the rules).
#
#   does the shell start               unseen_start, here
#   what is this machine               tools/lib/machine.py measures it, lares-doctor.py tells it
#   what can each module do with it    the same two: what can never work here, and why
#   what could still be set            setup_rows: the checks of `lares setup`, of which only what is not done is shown
#
# `lares doctor --report`: the four answers as a block to paste into an issue, without what is somebody's own (lares-doctor.py `clean`).
# `lares doctor --json`: what the machine is and what cannot work on it, for a program. No start, no check. The shell runs it at each of its starts.
#
# THE UNSEEN START. shell.qml with another body (LARES_UNSEEN: modules/shell/ShellUnseen.qml): the shell's own frame on its mock services, on Qt's
# offscreen platform with the renderer that draws nothing. So it opens no window, asks no compositor and no graphics card, and takes no name on a
# bus. Home, settings, state, cache and runtime folder are one temporary folder, gone afterwards; lares.jsonc is copied into it, for what you
# switched off and the size you set. The tree it starts from is a folder of LINKS: quickshell writes a .qmlls.ini into the folder it is started
# from when there is one, and a shell that runs from a working tree reloads on that.
#   It proves that every file, type and module the shell imports is there and fits this Qt and this Quickshell, that its frame can be laid out, and
# that the popups a start builds ahead can be made. It cannot prove what only a session has: the layer windows and the graphics driver.

UNSEEN_LIMIT=${LARES_UNSEEN_TIMEOUT:-60}      # seconds after which a start that says nothing has failed

unseen_tree() {   # the tree the next start runs, and its name: "<dir> TAB <for the eye>"
    local cur
    cur=$(deployed_current_rev)
    if [ -z "$cur" ]; then printf '%s\t%s' "$REPO" "this folder, nothing is deployed yet"
    elif [ -f "$DEPLOY_DIR/$cur/modules/shell/ShellUnseen.qml" ]; then printf '%s\t%s' "$DEPLOY_DIR/$cur" "the deployed ${cur:0:9}"
    else printf '%s\t%s' "$REPO" "this folder; the deployed ${cur:0:9} is older than this check"; fi
}
unseen_screens() {   # the monitors as Hyprland has them, [] outside it
    "$HYPRCTL" -j monitors 2> /dev/null \
        | jq -c '[.[] | ((.transform // 0) % 2 == 1) as $turned | { name, width: (if $turned then .height else .width end), height: (if $turned then .width else .height end), scale }]' 2> /dev/null \
        || echo "[]"
}
unseen_start() (   # unseen_start <tree> <screens as JSON>: lines `verdict yes|no TAB <why or seconds>`, `more TAB <a line of the log>`, `qt TAB 6.x`, `scale TAB <name>=<k>`
    w=$(mktemp -d "${TMPDIR:-/tmp}/lares-doctor.XXXXXX") || { printf 'verdict\tno\tno temporary folder can be made\n'; exit; }
    pid=""
    # shellcheck disable=SC2329   # the trap's
    gone() { [ -z "$pid" ] || { kill "$pid" 2> /dev/null; wait "$pid" 2> /dev/null; }; rm -rf "$w"; }
    trap gone EXIT
    trap 'exit 130' INT TERM HUP
    mkdir -m 700 "$w"/{tree,home,config,data,cache,state,run} && mkdir -p "$w/state/lares-shell-mock/config"
    for f in "$1"/* "$1"/.[!.]*; do
        case ${f##*/} in .git|.qmlls.ini|config) ;; *) [ ! -e "$f" ] || ln -s "$f" "$w/tree/" ;; esac
    done
    [ ! -r "$SHELL_JSON" ] || cp "$SHELL_JSON" "$w/state/lares-shell-mock/config/"
    ulimit -c 0
    # `timeout` too: should this script be killed, the unseen shell does not stay behind it
    env -u DISPLAY -u WAYLAND_DISPLAY -u WAYLAND_SOCKET -u HYPRLAND_INSTANCE_SIGNATURE LARES_UNSEEN="${2:-[]}" SHELL_SERVICES=mock QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=null \
        QML_DISABLE_DISK_CACHE=1 QS_DISABLE_FILE_WATCHER=1 QS_DISABLE_CRASH_HANDLER=1 QT_LOGGING_RULES=qt.qpa.services.warning=false DBUS_SESSION_BUS_ADDRESS="unix:path=$w/no-bus" \
        HOME="$w/home" XDG_CONFIG_HOME="$w/config" XDG_DATA_HOME="$w/data" XDG_CACHE_HOME="$w/cache" XDG_STATE_HOME="$w/state" XDG_RUNTIME_DIR="$w/run" \
        timeout -k 5 $(( UNSEEN_LIMIT + 10 )) "$QUICKSHELL" -n -p "$w/tree/shell.qml" > "$w/log" 2>&1 < /dev/null &
    pid=$!
    t0=${EPOCHREALTIME//[!0-9]/} ready="" qt=""
    ms() { echo $(( (${EPOCHREALTIME//[!0-9]/} - t0) / 1000 )); }
    until grep -aqE 'LARES settled|ShellUnseen (did not load|was not created)' "$w/log" || [ "$(ms)" -gt $(( UNSEEN_LIMIT * 1000 )) ]; do
        [ -n "$ready" ] || ! grep -aq 'LARES ready' "$w/log" || ready=$(ms)
        [ -n "$qt" ] || qt=$(cat /proc/"$pid"/maps /proc/"$(cut -d' ' -f1 "/proc/$pid/task/$pid/children" 2> /dev/null)"/maps 2> /dev/null | sed -n 's/.*libQt6Core\.so\.\([0-9.]*\).*/\1/p' | head -1)
        kill -0 "$pid" 2> /dev/null || break
        sleep 0.1
    done
    [ -n "$ready" ] || ! grep -aq 'LARES ready' "$w/log" || ready=$(ms)
    rc=0
    kill -0 "$pid" 2> /dev/null || { wait "$pid"; rc=$?; pid=""; }
    # the log as somebody can read it: no colours, no temporary folder
    log=$(sed -e 's/\x1b\[[0-9;]*m//g' -e "s|\(file://\)\{0,1\}$w/tree/||g" "$w/log")
    # (a distribution that renews Qt without its quickshell: the first thing to know of a crash)
    built=$(sed -n 's/.*Quickshell was built against Qt \([0-9.]*[0-9]\) but .*/\1/p' <<< "$log" | head -1)
    [ -z "$qt" ] || printf 'qt\t%s%s\n' "$qt" "${built:+ (quickshell was built for $built)}"
    sed -n 's/.*LARES scale \(.*\) \([0-9.]*\)$/scale\t\1=\2/p' <<< "$log"
    # what failed: the text under "did not load" goes from the outermost file to the one with the mistake in it, so its last line is the answer
    cause=$(sed -n '/ShellUnseen \(did not load\|was not created\): /,$p' <<< "$log" | sed '1s/.*: *//; 2,$ { /^ *\(DEBUG\|INFO\|WARN\|ERROR\|FATAL\)\b/,$d }' | grep -a . | tail -1)
    [ -n "$cause" ] || [ -n "$pid$ready" ] || cause=$(sed -n 's/.*caused by @\{0,1\}//p' <<< "$log" | tail -1)       # (shell.qml itself: Quickshell's own words)
    warnings=$(grep -aE '^ *(WARN (qml|scene)|ERROR)\b' <<< "$log" | grep -av 'ShellUnseen' | sed 's/^ *//')
    if [ -n "$cause" ]; then printf 'verdict\tno\t%s\n' "$cause"
    elif [ -n "$ready" ]; then
        printf 'verdict\tyes\t%s.%s s\n' $(( ready / 1000 )) $(( ready % 1000 / 100 ))
        [ -z "$pid" ] || grep -aq 'LARES settled' <<< "$log" || printf 'more\tits popups were not all made after %s s\n' "$UNSEEN_LIMIT"
    elif [ -n "$pid" ]; then printf 'verdict\tno\tit says nothing after %s s\n' "$UNSEEN_LIMIT"
    else printf 'verdict\tno\tquickshell stopped by itself (status %s)\n' "$rc"; [ -n "$warnings" ] || warnings=$(tail -4 <<< "$log" | sed 's/^ *//'); fi
    [ -z "$warnings" ] || head -4 <<< "$warnings" | sed 's/^/more\t/'
)

doctor_version() {   # which Lares this is: the folder's commit, and the deployed one
    local head cur
    head=$(git -C "$REPO" rev-parse -q --verify --short=9 HEAD 2> /dev/null); cur=$(deployed_current_rev)
    [ -z "$head" ] || git -C "$REPO" --no-optional-locks diff --quiet HEAD -- . ':!feedback' 2> /dev/null || head+=" with changes"
    printf 'Lares %s in the folder, %s deployed\n' "${head:-without git}" "${cur:-nothing}" | sed -E 's/([0-9a-f]{9})[0-9a-f]{31}/\1/'
}
doctor_report() {
    command -v python3 > /dev/null || die "python3 is not installed, and 'lares doctor --report' needs it to take out what is yours alone"
    printf '```text\n'
    { doctor_version; doctor_cmd; } | sed '/^lares doctor -- /d' | python3 -B "$SELF_DIR/lares-doctor.py" clean || die "the report could not be cleaned"
    printf '```\n'
    [ ! -t 1 ] || printf '\n%s\n' "To copy it: lares doctor --report | wl-copy. Your names, addresses and serial numbers are taken out; read it once before you paste it." >&2
}
doctor_cmd() {
    local why tree name screens said verdict rest scales="" qt="" ok=0 rows v soft=()
    case ${1:-} in
        "") ;;
        --report) doctor_report; return ;;
        --json)
            for v in python3 jq; do command -v "$v" > /dev/null || die "$v is not installed, and 'lares doctor --json' needs it"; done
            machine_ask keep; [ -n "$MACHINE" ] || die "the machine could not be read"
            printf '%s\n' "$MACHINE"; return ;;
        *) usage_error "doctor [--report | --json]" ;;
    esac
    cmd_colour_init
    # shellcheck disable=SC2034   # setup_rows reads it (lares)
    SETUP_VIEW=doctor
    os_read
    echo "lares doctor -- it changes nothing of yours, so it can run as often as you like"
    echo
    echo "does the shell start"
    printf '  %-12s ' "starts"
    IFS=$'\t' read -r tree name < <(unseen_tree)
    screens=$(unseen_screens)
    if why=$(pacman_busy); then echo "not asked: a package transaction runs ($why). A shell started in the middle of it can load a half-replaced Qt"
    elif ! command -v "$QUICKSHELL" > /dev/null; then echo "no: quickshell is not installed"; ok=1
    elif [ ! -f "$tree/modules/shell/ShellUnseen.qml" ]; then echo "not asked: $tree has no modules/shell/ShellUnseen.qml"
    else
        said=$(unseen_start "$tree" "$screens")
        verdict=$(sed -n 's/^verdict\t//p' <<< "$said"); rest=$(sed -n 's/^more\t/               /p' <<< "$said")
        qt=$(sed -n 's/^qt\t//p' <<< "$said"); scales=$(sed -n 's/^scale\t//p' <<< "$said" | paste -sd' ' -)
        if [ "${verdict%%$'\t'*}" = yes ]; then echo "yes, in ${verdict#*$'\t'}$([ -z "$rest" ] || echo ", and it complains"). Loaded unseen: $name"
        else echo "no: ${verdict#*$'\t'}"; rest+="${rest:+$'\n'}               loaded unseen: $name"; ok=1; fi
        [ -z "$rest" ] || printf '%s\n' "$rest"
    fi
    echo
    v=$(Hyprland --version 2> /dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -1); [ -z "$v" ] || soft+=("Hyprland $v")
    v=$(timeout 5 "$QUICKSHELL" --version 2> /dev/null | head -1); [ -z "$v" ] || soft+=("${v%% (*}")      # by the name it gives itself: openSUSE's is a fork
    [ -z "$qt" ] || soft+=("Qt $qt")
    if command -v python3 > /dev/null && command -v jq > /dev/null; then
        machine_ask keep
        v=$(IFS=,; printf '%s' "${soft[*]}")
        python3 -B "$SELF_DIR/lares-doctor.py" tell "${v//,/, }" "$screens" "$scales" "$(update_sources)" <<< "$MACHINE"
    else printf '%s\n' "this machine, and what each module can do with it" "  not asked: that needs python3 and jq"; fi
    echo
    echo "what could still be set"
    rows=0; setup_rows || rows=1
    printf '%s' "$KEPT_TODO$KEPT_LATER"
    [ -n "$KEPT_TODO$KEPT_LATER" ] || echo "  nothing: everything is in place"
    if [ "$rows" -ne 0 ]; then printf '\n%s\n' "install the programs first: the rest of these questions needs jq, python3 and gdbus. Then run lares doctor again"
    elif [ -n "$KEPT_TODO" ]; then printf '\n%s\n' "TO DO: Lares needs it, in this order.$([ -z "$KEPT_LATER" ] || echo "  -: yours to want, or to leave.")  $(cmdc lares setup --run) does it with you, one step at a time; $(cmdc lares setup) has the whole list"
    elif [ -n "$KEPT_LATER" ]; then printf '\n%s\n' "Lares has everything it needs.  -: yours to want, or to leave.  $(cmdc lares setup --run) does it with you, one step at a time; $(cmdc lares setup) has the whole list"; fi
    [ "$ok" -eq 0 ] && [ -z "$KEPT_TODO" ]
}
