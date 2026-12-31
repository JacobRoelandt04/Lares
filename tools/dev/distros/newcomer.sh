#!/usr/bin/env bash
# newcomer.sh -- runs INSIDE a container of tools/dev/distros.sh, as root; everything of Lares runs as the user `newcomer`.
# PART=clone: the clone alone; PART=rest: all but the clone and the packages, which `distros.sh --readme` has had done by then.
# Writes /out: rows (one line a step: ok|FAIL <step> <detail>), a log per step, a PNG and a log per picture. tools/dev/distros/judge.py reads it.
set -u
. /fetch.sh
H=/home/newcomer
Q=$H/.config/quickshell
OUT=/out
L=$Q/tools/shell/lares
row() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" | tee -a $OUT/rows; }
# as_user <log> <command...>: a login of the newcomer; its output in the log, its exit status back
as_user() {
    local log=$1; shift
    setpriv --reuid 1000 --regid 1000 --clear-groups env -i HOME=$H USER=newcomer LOGNAME=newcomer SHELL=/bin/bash LANG=C.UTF-8 TERM=dumb \
        PATH="$H/.local/bin:$PATH" XDG_RUNTIME_DIR=/run/user/1000 LARES_HELPERS_URL="${LARES_HELPERS_URL:-}" ${NIX_ENV_VARS:-} "$@" > "$log" 2>&1
}

# ---- the clone ---------------------------------------------------------------------------------------------------------------------
if [ "${PART:-}" != rest ]; then
mkdir -p $Q $H/.local/bin $H/.config/hypr
tar -xf /lares.tar -C $Q
[ "${ARM:-}" != nofile ] || rm -f $Q/modules/shell/ShellFrame.qml
for f in /usr/share/hypr/hyprland.lua /usr/local/share/hypr/hyprland.lua; do [ ! -f $f ] || cp $f $H/.config/hypr/; done
[ -f $H/.config/hypr/hyprland.lua ] || echo '-- the image has no example config; Hyprland writes one at its first start' > $H/.config/hypr/hyprland.lua
if [ "${PART:-}" = clone ]; then rmdir -p $H/.local/bin 2> /dev/null; else ln -sfn $L $H/.local/bin/lares; fi       # (the README's own way makes that link itself)
chown -R 1000:1000 $H
as_user $OUT/clone.log bash -c "cd $Q && git init -q -b main && git add -A && git -c user.name=newcomer -c user.email=newcomer@example.org commit -qm clone" \
    && row ok clone "$(tar -tf /lares.tar | grep -vc '/$') files" || row FAIL clone "see clone.log"
fi
[ "${PART:-}" != clone ] || exit 0

# ---- the doctor first; what it prints is installed, and nothing else --------------------------------------------------------------------------------
if [ "${PART:-}" != rest ]; then
# A stand-in `sudo` for the printed lines: they run as printed, as root here, and the package managers are told not to ask.
mkdir -p /printed
cat > /printed/sudo <<'S'
#!/bin/sh
p=$1; shift
case $p in
    pacman) exec pacman --disable-download-timeout --noconfirm "$@" ;;
    apt|apt-get) DEBIAN_FRONTEND=noninteractive exec apt-get -y "$@" ;;
    dnf) exec dnf -y "$@" ;;
    zypper) exec zypper --non-interactive "$@" ;;
    *) exec "$p" "$@" ;;
esac
S
chmod 755 /printed/sudo
as_user $OUT/doctor-before.log lares doctor
bad=$(grep -aE 'command not found|: line [0-9]+:|Traceback' $OUT/doctor-before.log | head -2 | tr '\n' ' ')
if [ -n "$bad" ]; then row FAIL doctor-before "$bad"; else row ok doctor-before "$(grep -am1 '^  starts ' $OUT/doctor-before.log)"; fi
[ "${ARM:-}" != cut ] || kill -9 $$
sed -nE 's/^ +((sudo (pacman|apt|dnf|zypper)|git clone|environment\.|fonts\.) *.*)/\1/p; s/^ +to install all of it at once:$/-/p' $OUT/doctor-before.log > $OUT/install-lines
nix_line() {   # a line of a NixOS configuration, done with nix-env: its list of packages is installed, its variable is what the user has from then on
    case $1 in
        environment.systemPackages*|fonts.packages*)
            # one environment for the whole list, as NixOS makes it: package by package nix-env trips over ffmpeg.dev and wayland.dev ("bad 'meta.outputsToInstall'")
            printf 'with import <nixpkgs> {}; let pkgs = import <nixpkgs> {}; environment_ = { %s }; in lib.addMetaAttrs { priority = 10; } (buildEnv { name = "lares-%s"; paths = environment_.x; ignoreCollisions = true; })\n' "x ${1#* }" "${1%%.*}" > /printed/system.nix
            fetch nix-env -i -f /printed/system.nix || return 1
            # NixOS puts the packages of fonts.packages, and only those, where fontconfig looks
            case $1 in fonts.*) install -d -o 1000 -g 1000 "$H/.local" "$H/.local/share" && ln -sfn /nix/var/nix/profiles/default/share/fonts "$H/.local/share/fonts" ;; esac ;;
        environment.variables.*)
            NIX_ENV_VARS="$(printf '%s' "$1" | sed -E 's/^environment\.variables\.([A-Za-z0-9_]+) .*/\1/')=$(nix-instantiate --eval --raw -E "with import <nixpkgs> {}; let v = { x ${1#* } }; in v.x")" ;;
    esac
}
if [ -s $OUT/install-lines ]; then
    while IFS= read -r line; do
        [ "$line" != - ] || { [ "${BARE:-0}" = 0 ] || command -v nix-env > /dev/null || break; continue; }      # the line between the programs and what the modules use (NixOS: one list)
        case $line in
            "git clone"*) row ok install "left out, a build from the AUR: $line"; continue ;;
            environment.*|fonts.*) if nix_line "$line" >> $OUT/install.log 2>&1; then row ok install "$line"; else row FAIL install "$(tail -2 $OUT/install.log | tr '\n' ' '): $line"; fi; continue ;;
        esac
        t=$SECONDS
        if PATH=/printed:$PATH fetch bash -c "$line" >> $OUT/install.log 2>&1; then row ok install "$(( SECONDS - t )) s: $line"
        else row FAIL install "$(grep -iE 'error|unable|no match|not found|no provider' $OUT/install.log | tail -2 | tr '\n' ' '): $line"; fi
    done < $OUT/install-lines
else row FAIL install "lares doctor printed no install line"; fi
fi

# ---- the commands of the README, typed by somebody who starts from nothing -----------------------------------------------------------------
BROKEN='command not found|No such file or directory|Traceback|unbound variable|syntax error|bad interpreter|[Pp]ermission denied|not a git'
step() {   # step <name> <the exit statuses that are fine> <command...>
    local n=$1 fine=" $2 " rc bad; shift 2
    as_user "$OUT/$n.log" "$@"; rc=$?
    bad=$(grep -aE "$BROKEN" "$OUT/$n.log" | head -2 | tr '\n' ' ')
    if [[ $fine != *" $rc "* ]]; then row FAIL "$n" "exit $rc: ${bad:-$(tail -1 "$OUT/$n.log")}"
    elif [ -n "$bad" ]; then row FAIL "$n" "$bad"
    else row ok "$n" "$(grep -av '^ *$' "$OUT/$n.log" | tail -1 | cut -c1-150)"; fi
}
# the shell must start for the doctor, and without a complaint but the one that is the container's: it has no system bus to listen to
as_user $OUT/doctor.log lares doctor
grep -av 'SleepWatcher: the sleep monitor exited' $OUT/doctor.log > $OUT/doctor.said
bad=$({ sed -n '/^  starts/,/^$/p' $OUT/doctor.said | grep -aE ' no: | WARN | ERROR '; grep -aE "$BROKEN" $OUT/doctor.said; } | head -2 | tr '\n' ' ')
if [ -n "$bad" ] || ! grep -aq '^  starts  *yes, in' $OUT/doctor.said; then row FAIL doctor "${bad:-$(tail -1 $OUT/doctor.log)}"; else row ok doctor "$(grep -am1 '^  starts ' $OUT/doctor.said)"; fi
step setup "0 1" lares setup
if grep -aq '^  TO DO  programs' $OUT/setup.log; then row FAIL programs "$(grep -a '^  TO DO  programs' $OUT/setup.log)"; fi
step init "0" lares init
step config "0" lares config
step binds "0 1" lares binds
step deploy "0" lares deploy
step status "0 1 3" lares status
# what the chat asks of the system: this package manager, this time zone. What a NixOS has and the image of nix alone has not:
# the current system, and the daemon through which a user asks the store
if [ -d /nix ] && [ ! -e /run/current-system ]; then ln -s "$(readlink -f /nix/var/nix/profiles/default)" /run/current-system; nix-daemon > /dev/null 2>&1 & sleep 1; fi
# the module of NixOS, by its own rules: every package of needs.tsv exists there, and the lock has its password service (no download: nothing is built)
! command -v nix-instantiate > /dev/null || step module "0" sh -c "nix-instantiate --eval --strict --json $Q/tools/dev/nix_module.nix"
step facts "0" sh -c "python3 -I $Q/llm_tools/facts.py packages bash && TZ=US/Eastern $Q/tools/lib/system_place.sh | grep New_York"
# what is left (the one line in Hyprland's config, a notification daemon in the way): `lares setup --run`, with a yes to each
step setup-run "0" python3 $Q/tools/dev/pty_answers.py --default y --say 'See them one by one=n' -- lares setup --run
[ "$(grep -c '^pcall(dofile' $H/.config/hypr/hyprland.lua)" -eq 1 ] || row FAIL setup-run "the line is not in hyprland.lua once"
step setup-after "0" lares setup      # nothing is missing any more, whatever is not set up yet
step uninstall "0" lares uninstall
# the helpers, as GitHub builds them, with no Rust here. NixOS starts only what is linked statically, and has no place for a root helper's units
root="ltopd silicon_helper"; ! command -v nix-env > /dev/null || root=""
# shellcheck disable=SC2016
step helpers "0" bash -c 'q=$1; shift; ! command -v cargo || exit 9
    for h in "$@"; do "$q/helpers/get.sh" "$h" || exit; done
    "$q/helpers/screentimed/install.sh" && HOME=/tmp/st "$HOME/.local/bin/screentimed" --help; [ $? = 2 ] && echo "without cargo: $*"' _ $Q $root screentimed

# ---- the shell, drawn with stand-in data ------------------------------------------------------------------------------------------------
Xvfb :99 -screen 0 1920x1080x24 > $OUT/xvfb.log 2>&1 &
XV=$!
sleep 2
for size in $SIZES; do
    k=${size#*@}; [ "$k" != "$size" ] || k=1
    for state in $STATES; do
        n=${size%@*}@$k-${state#open:}
        rm -rf /tmp/w; mkdir -p /tmp/w/{run,config,state,cache}; chmod 700 /tmp/w/run; chown -R 1000:1000 /tmp/w
        # shellcheck disable=SC2016
        as_user "$OUT/$n.log" SANDBOX=/tmp/sbx bash $Q/tools/dev/sandbox.sh -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi \
            DISPLAY=:99 LIBGL_ALWAYS_SOFTWARE=1 XDG_RUNTIME_DIR=/tmp/w/run XDG_CONFIG_HOME=/tmp/w/config XDG_STATE_HOME=/tmp/w/state XDG_CACHE_HOME=/tmp/w/cache \
            OUT="${size%@*}" SCALE="auto@$k" ZOOM=1 STATE="$state" STAGE_GRAB="/tmp/w/shot.png" GRAB_MS=5000 timeout 90 quickshell -p mockups/shell.qml
        rc=$?
        sed -i 's/\x1b\[[0-9;]*m//g' "$OUT/$n.log"
        bad=$(grep -aE '^ *ERROR|caused by|is not installed|is not a type|Failed to load' "$OUT/$n.log" | head -2 | tr '\n' ' ')
        if [ -s /tmp/w/shot.png ]; then mv /tmp/w/shot.png "$OUT/$n.png"; else bad="no picture (exit $rc) $bad$(tail -1 "$OUT/$n.log")"; fi
        if [ -n "$bad" ]; then row FAIL "$n" "$bad"; else row ok "$n" "$(grep -ac ' WARN' "$OUT/$n.log") warnings"; fi
    done
done
kill $XV
chmod -R a+rX $OUT
