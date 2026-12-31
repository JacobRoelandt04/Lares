# shellcheck shell=bash disable=SC2154   # sourced by `lares`, whose paths, root steps and colours it uses
# lares-uninstall.sh -- `lares uninstall`: what to delete to remove Lares, in the order that leaves no step without what it needs, from what is
# on this machine at that moment. By itself it PRINTS: it deletes nothing, stops nothing and writes nothing. `lares uninstall --run` walks the
# SAME list with you: it shows a step, asks, and does it. One list for both: a command goes through un_cmd, which prints it or asks and runs it.
# Run again, either way, it shows what is left.
#
# THE ORDER, and why. (1) What runs as root, first: the boot lock and the package hooks call files of the snapshots, and most of it is taken
# out by its own installer, which is in the repository. (2) Your own files that name Lares. (3) What Lares put in your home for other
# programs. (4) The shell stops: it would write its files again. (5) What it kept. (6) The program.
#
# WITH --run nothing happens without an answer, and Enter alone is no. "All of this part" exists for what can be made again; the stop, your
# displays, your own data, an editor and the program are asked one at a time (ASK_SOLO). A step that needs the one before it is not offered when that one was not done.

# shellcheck source-path=SCRIPTDIR source=lares-ask.sh
. "$SELF_DIR/lares-ask.sh"

un_sect() { printf '\n%s\n' "$1"; UN_N=0 ASK_ALL=0 ASK_SOLO=0; }
un_say() { ask_say "$1"; }
un_end() {   # un_end <0 the end was reached|1 stopped before it>
    echo
    [ "$1" -eq 0 ] || echo "Stopped here."
    echo "$ASK_DONE step(s) done, $ASK_LEFT left alone, $ASK_FAILED failed. What is left: lares uninstall. To go on: lares uninstall --run"
    exit "$1"
}
un_cmd() {   # un_cmd <command>: print it; with --run also ask, and run it. 1 when it was not done
    printf '      %s\n' "$1" | cmd_lines; UN_N=$(( UN_N + 1 )); UN_ALL=$(( UN_ALL + 1 ))
    [ "$UN_RUN" -eq 0 ] || ask_run "$1"
}
un_none() { [ "$UN_N" -gt 0 ] || un_say "nothing here"; }
un_q() { printf '%q' "$1"; }                                      # a path as a shell reads it back
un_root() { [ -e "$ROOT_PREFIX$1" ] || [ -L "$ROOT_PREFIX$1" ]; }
un_rm() {   # un_rm <options> <path...>: one line with those of the paths that are there
    local how=$1 p out=""; shift
    for p in "$@"; do un_root "$p" && out+=" $p"; done
    [ -z "$out" ] || un_cmd "sudo rm${how:+ $how}$out"
}

un_root_part() {
    local f un helpers=0
    if f=$(root_autologin); then
        un_say "NOTE: $f logs you in without a password, and it is Lares that locks the screen at once. Without Lares nothing asks for the"
        un_say "password: take the autologin out of that file too (the login screen asks again), or start a lock of your own with the session."
    fi
    if un_root "$ROOT_SESSION" || un_root "$ROOT_BOOTLOCK" || un_root "$OLD_SESSION"; then
        un_say "the boot lock. The autologin goes back to the plain Hyprland session first, or the next boot has no session to start:"
        if [ -z "$f" ] || un_cmd "sudo sed -i 's/^Session=hyprland-\\(lares\\|qslock\\)\$/Session=hyprland/' $f"; then
            un_rm "" "$ROOT_SESSION" "$ROOT_BOOTLOCK" "$OLD_SESSION" /usr/local/bin/qs-boot-lock
        else ask_left "the boot lock's files stay then: the autologin still starts them."; fi
        if [ -n "$f" ]; then
            un_say "and no login without a password any more:"
            un_cmd "sudo sed -i 's/^[[:space:]]*User[[:space:]]*=/#&/' $f"
        fi
    fi
    if un_root "$SNAP_LIB" || un_root "$SNAP_HOOK_PRE" || un_root "$SNAP_HOOK_POST" || un_root "$SNAP_HOOK_POST_OLD"; then
        un_say "the system snapshots: the tool, its package hooks and the rescue entry (the snapshots themselves stay):"
        un=$(snap_installer uninstall.sh) || un=$REPO/tools/snapshot/root/uninstall.sh
        un_cmd "sudo $(un_q "$un")"
    fi
    if un_root "$ROOT_BOOST_UNIT"; then
        un_say "the interaction boost:"
        un_cmd "sudo systemctl disable --now lares-boost.service && sudo rm $ROOT_BOOST_UNIT && sudo systemctl daemon-reload"
    fi
    if un_root "$ROOT_LTOPD_BIN" || un_root "$ROOT_LTOPD_SOCKET"; then
        un_say "the system monitor's collector:"
        un_cmd "sudo $(un_q "$REPO/helpers/ltopd/install.sh") --uninstall"; helpers=1
    fi
    if un_root "$SILICON_HELPER" || un_root "$ROOT_POLICY"; then
        un_say "silicon's helper (power limits, the GPU's mode, Wi-Fi power save), its rule and its units:"
        un_cmd "sudo $(un_q "$REPO/helpers/silicon_helper/install.sh") --uninstall"; helpers=1
    fi
    if un_root "$OLD_POLICY"; then
        un_say "the same rule under the project's old name:"
        un_cmd "sudo rm -f $OLD_POLICY /etc/polkit-1/rules.d/50-quickshell-silicon-helper.rules"
    fi
    if un_root "$ROOT_CAST_DBUS" || un_root "$ROOT_CAST_RENEW" || un_root "$ROOT_CAST_UNIT"; then
        un_say "casting to a TV:"
        un_cmd "sudo rm -f $ROOT_CAST_DBUS $ROOT_CAST_RENEW $ROOT_CAST_UNIT $ROOT_CAST_RULE && sudo systemctl daemon-reload && sudo systemctl reload dbus"
    fi
    if un_root "$ROOT_DLDDC_RULE"; then
        un_say "the brightness of a dock's display:"
        un_cmd "sudo rm $ROOT_DLDDC_RULE && sudo udevadm control --reload"
    fi
    if un_root "$ROOT_RIG_UNIT" || un_root "${ROOT_RIG%/*}"; then
        un_say "the network module's test bed:"
        un_cmd "sudo $(un_q "$REPO/tools/aerial/rig/uninstall.sh")"
    fi
    if un_root "$ROOT_PAM" || un_root "$ROOT_PAM_FACE" || un_root "$OLD_PAM" || un_root "$OLD_PAM_FACE" || { [ "$helpers" -eq 0 ] && un_root "$ROOT_LARES_PASSWORD"; }; then
        un_say "the lock's password files (nothing else asks them):"
        if [ "$helpers" -eq 0 ]; then un_rm "" "$ROOT_PAM" "$ROOT_PAM_FACE" "$OLD_PAM" "$OLD_PAM_FACE" "$ROOT_LARES_PASSWORD"
        else un_rm "" "$ROOT_PAM" "$ROOT_PAM_FACE" "$OLD_PAM" "$OLD_PAM_FACE"; fi
    fi
}

un_panorama_ours() { [ -e "$UN_PANORAMA" ] && head -1 "$UN_PANORAMA" | grep -q 'Lares Panorama'; }   # (after --run it can be plain lines of yours)
un_lines() {   # your own files that name Lares: file, line, text; a comment says nothing to a program and is left out, also one after the code
    local f
    { find -L "$HYPR_CONF_DIR" -maxdepth 4 -type f \( -name '*.lua' -o -name '*.conf' -o -name '*.sh' \) ! -name 'panorama.lua' 2> /dev/null | sort
      printf '%s\n' "$HYPRIDLE_CONF" "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile" "$HOME/.bash_profile" "${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"
      find "$BIN_DIR" -maxdepth 1 -type f -size -64k 2> /dev/null | sort
    } | awk '!seen[$0]++' | while IFS= read -r f; do
        [ -f "$f" ] && [ "$f" != "$BIN_DIR/screentimed" ] || continue
        grep -InE '[Ll]ares|qs-(shell|lock)' "$f" 2> /dev/null | grep -vE '^[0-9]+:[[:space:]]*(--|#|//)' |
            awk -v lua="$([[ $f == *.lua ]] && echo 1)" '{ c = $0; if (lua) sub(/[ \t]+--[ \t].*$/, "", c) } c ~ /[Ll]ares|qs-(shell|lock)/' | cut -c1-170 | sed "s|^|$f:|"
    done
}
un_run_lines() {   # un_run_lines <the lines>: each file's own lines become comments, shown as a diff first; the rest is opened for you
    local f sha nums mine rest edit files; local -a n
    mapfile -t files < <(cut -d: -f1 <<< "$1" | awk '!seen[$0]++')
    for f in "${files[@]}"; do
        mapfile -t n < <(awk -v f="$f:" 'index($0, f) == 1 { split(substr($0, length(f) + 1), a, ":"); print a[1] }' <<< "$1")
        read -r sha nums < <(python3 "$SELF_DIR/lares-uninstall.py" check "$f" "${n[@]}") || continue
        if [ -n "$nums" ]; then
            python3 "$SELF_DIR/lares-uninstall.py" diff "$f" "${n[@]}" | sed 's/^/      /'
            if ! ask_yes "Make these comments in ${f/#"$HOME"/\~}?"; then ASK_LEFT=$(( ASK_LEFT + 1 )); continue; fi
            if python3 "$SELF_DIR/lares-uninstall.py" write "$f" "$sha" "${n[@]}"; then ask_done
            else ASK_FAILED=$(( ASK_FAILED + 1 )); continue; fi
        fi
        mine=$(printf '%s\n' "${n[@]}" | grep -vxF -f <(tr ' ' '\n' <<< "$nums" | grep .))
        [ -z "$mine" ] || rest+=$(printf '%s:%s' "$f" "$(tr '\n' ' ' <<< "$mine")")$'\n'
    done
    [ -n "${rest:-}" ] || return 0
    un_say "these lines are part of something bigger, or in a script: what they should say without Lares, only you know."
    ASK_SOLO=1        # an editor opens because you asked for that one
    edit=${VISUAL:-${EDITOR:-$(command -v nano vim vi | head -1)}}
    mapfile -t files <<< "${rest%$'\n'}"
    for f in "${files[@]}"; do
        nums=${f##*:}; f=${f%:*}
        while IFS= read -r mine; do printf '      %s\n' "$mine"; done < <(for sha in $nums; do grep -aF "$f:$sha:" <<< "$1"; done)
        if [ -n "$edit" ] && ask_yes "Open ${f/#"$HOME"/\~} there in ${edit##*/}?"; then $edit "+${nums%% *}" "$f"; ASK_DONE=$(( ASK_DONE + 1 )); else ASK_LEFT=$(( ASK_LEFT + 1 )); fi
    done
}
un_run_displays() {
    local new
    un_say "your displays are set by a file that Lares wrote. It becomes plain lines: the displays that are plugged in as they are now, any other with"
    un_say "Hyprland's own choice (its best mode, beside the rest):"
    if ! new=$(python3 "$SELF_DIR/lares-uninstall.py" displays 2>&1); then ask_left "$new. The file stays as it is, and works without Lares."; return; fi
    printf '%s\n' "$new" | sed 's/^/      /'
    if ask_yes "Write this to ${UN_PANORAMA/#"$HOME"/\~}?"; then
        printf '%s\n' "$new" > "$UN_PANORAMA.part" && mv "$UN_PANORAMA.part" "$(readlink -f "$UN_PANORAMA")" && { ask_done; }
    else ask_left "it stays as it is, and works without Lares."; fi
}

un_home_part() {
    local c=${XDG_CONFIG_HOME:-$HOME/.config} d=${XDG_DATA_HOME:-$HOME/.local/share} u drop=()
    if [ -s "$c/theme/backup/manifest.json" ] && [ "$(tr -d ' \n' < "$c/theme/backup/manifest.json")" != "{}" ]; then
        un_say "the theme: puts back every file and every setting of another program that themectl wrote (--dry-run lists them; $c/theme with your own themes stays):"
        un_cmd "$(un_q "$REPO/tools/theme/themectl") restore"
    fi
    if [ -e "$c/systemd/user/screentimed.service" ] || [ -e "$BIN_DIR/screentimed" ]; then
        un_say "the screen-time daemon:"
        un_cmd "systemctl --user disable --now screentimed.service; $(un_q "$REPO/helpers/screentimed/install.sh") --uninstall"
    fi
    if [ -e "$d/applications/$FOLDER_OPENER" ]; then
        un_say "folders open in yazi through it; choose another with xdg-mime default <its .desktop file> inode/directory:"
        un_cmd "rm $(un_q "$d/applications/$FOLDER_OPENER")"
    fi
    for u in $PORTAL_UNITS; do
        [ "$(cat "$c/systemd/user/$u.service.d/session.conf" 2> /dev/null)" != "$(printf '[Unit]\nRequisite=graphical-session.target')" ] || drop+=("$(un_q "$c/systemd/user/$u.service.d/session.conf")")
    done
    if [ "${#drop[@]}" -gt 0 ]; then
        un_say "the portals' drop-ins (harmless, and good to have without Lares too):"
        un_cmd "rm ${drop[*]} && systemctl --user daemon-reload"
    fi
    for u in "$c"/systemd/user/*.service; do
        if [ -L "$u" ] && [ "$(readlink "$u")" = /dev/null ]; then
            case ${u##*/} in mako.service|dunst.service|swaync.service|fnott.service)
                un_say "a notification daemon that was masked for Lares:"
                un_cmd "systemctl --user unmask ${u##*/}" ;;
            esac
        fi
    done
    if [ -d "$HOME/.local/lib/hyprland-plugins/hypr-group-tabs" ]; then
        un_say "the group tabs plugin (its line in your Hyprland config too, if you load it):"
        un_cmd "rm -r $(un_q "$HOME/.local/lib/hyprland-plugins/hypr-group-tabs")"
    fi
    if [ -d "$STATE_HOME/bridge" ]; then
        un_say "your phone's PIN, if you gave it one (it is in the login keyring):"
        un_cmd "secret-tool clear service lares-bridge"
    fi
}

un_dirs() {   # un_dirs <dir...>: one rm line for each that is there, with its size (-f: a read-only file in a cache would be asked for one by one)
    local p
    for p in "$@"; do
        [ -e "$p" ] || continue
        un_cmd "$(printf '%-60s # %s' "rm -rf $(un_q "$p")" "$(timeout 10 du -sh "$p" 2> /dev/null | cut -f1)")"
    done
}

un_keep() {   # un_keep <path...>: one archive of what is yours, before any of it is asked for. 1 when it was wanted and could not be made
    local p f what="" failed=$ASK_FAILED
    f=$HOME/lares-kept-$(date +%Y%m%d-%H%M%S).tar.gz
    for p in "$@"; do [ ! -e "$p" ] || what+=" $(un_q "${p#/}")"; done
    [ -n "$what" ] || return 0
    un_say "a copy of it to keep, readable by you alone (the big files that can be made again are left out):"
    un_cmd "(umask 077; tar -czf $(un_q "$f") -C / --exclude=$(un_q "${STATE_HOME#/}/shell") --exclude=$(un_q "${STATE_HOME#/}/lock") --exclude=$(un_q "${UN_DATA#/}/stt")$what)"
    UN_ALL=$(( UN_ALL - 1 ))
    [ "$ASK_FAILED" -eq "$failed" ] || { rm -f "$f"; return 1; }
}

un_unsaved() {   # work of yours in the repository that exists nowhere else
    local a b
    a=$(timeout 10 git -C "$REPO" status --porcelain 2> /dev/null | grep -c .); b=$(timeout 10 git -C "$REPO" log --oneline --branches --not --remotes 2> /dev/null | grep -c .)
    [ "$a" -eq 0 ] || un_say "NOTE: $a file(s) in it are changed or new and not committed."
    [ "$b" -eq 0 ] || un_say "NOTE: $b commit(s) in it are in no copy elsewhere (not pushed)."
}

uninstall_cmd() {
    local lines c=${XDG_CACHE_HOME:-$HOME/.cache} s notes kept=0 UN_RUN=0 UN_N=0 UN_ALL=0
    local STATE_HOME=${XDG_STATE_HOME:-$HOME/.local/state}/lares UN_DATA=$HOME/.local/share/lares UN_PANORAMA=$HYPR_CONF_DIR/config/panorama.lua
    case "$*" in "") ;; --run) UN_RUN=1 ;; *) usage_error "uninstall [--run]" ;; esac
    cmd_colour_init
    if [ "$UN_RUN" -eq 1 ]; then
        ask_ready "uninstall --run"; ASK_END=un_end
        command -v python3 > /dev/null || die "uninstall --run needs python3; 'lares uninstall' prints the steps without it"
        cd "$HOME" || die "cannot go to $HOME"       # (not in a folder that goes)
        echo "lares uninstall --run -- removes Lares from this machine, one step at a time. You see each command before it runs; Enter alone is no."
    else
        echo "lares uninstall -- what to delete to remove Lares from this machine, in this order. Nothing is deleted here."
        printf '%s\n' "$(cmdc lares uninstall --run) does it with you: it shows each step, asks, and runs it."
    fi

    un_sect "1. what runs as root"
    un_root_part; un_none

    un_sect "2. your own files that name Lares (without it there is no launcher, no lock and no notification daemon: put there what you use instead)"
    lines=$(un_lines)
    if [ -n "$lines" ]; then
        UN_N=1; UN_ALL=$(( UN_ALL + 1 ))
        if [ "$UN_RUN" -eq 1 ]; then un_run_lines "$lines"; else printf '%s\n' "$lines" | sed 's/^/      /'; fi
    fi
    if un_panorama_ours; then
        UN_N=1
        if [ "$UN_RUN" -eq 1 ]; then un_say "your displays are set by $UN_PANORAMA, which Lares wrote: that comes after the shell has stopped, or it writes it again."
        else
            un_say "your displays are set by this file. --run turns it into plain lines. By hand: write hl.monitor lines of your own first (hyprctl monitors shows"
            un_say "what is on now), take the line that loads it out, then:"
            un_cmd "rm $(un_q "$UN_PANORAMA")"
        fi
        s=$(find "$STATE_HOME/panorama" -maxdepth 1 -type d -name 'import-*' 2> /dev/null | sort | head -1)
        [ -z "$s" ] || un_say "(the display lines you had before Lares are in $s)"
    fi
    un_none

    un_sect "3. what it set up for other programs"
    un_home_part; un_none

    if [ "$UN_RUN" -eq 1 ]; then
        un_sect "4. the shell stops"; ASK_SOLO=1
        if supervisor_alive; then
            un_say "It still runs, and would write its files again. The bars go; your windows stay open."
            if ! un_cmd "kill $(supervisor_pid)"; then
                un_say "The rest waits for that. Log out and in, or answer yes the next time."
                un_end 1
            fi
            wait_until 15 un_stopped || { un_say "it does not stop: log out and in, then go on"; un_end 1; }
        else un_say "it does not run"; fi
        ! un_panorama_ours || un_run_displays
    else
        un_sect "4. log out and in"
        un_say "The shell and its lock stop with the session. Until then they keep running, also while their files go."
    fi

    un_sect "5. what it kept"
    un_say "copies and caches, made again if you ever come back:"
    un_dirs "$STATE_HOME/shell" "$STATE_HOME/lock" "$c/lares" "$c/lares-lock" "$c/lares-stt" "$c/lares-dev" "$UN_DATA/stt"
    ASK_SOLO=1
    un_say "yours: chats, timers, the clipboard's history, screen time, the displays' setups, saved sessions."
    if [ -d "$STATE_HOME" ] || [ -d "$UN_DATA" ]; then un_keep "$STATE_HOME" "$UN_DATA" "$LARES_CONFIG_DIR/config" && kept=1 || kept=2; fi
    if [ "$kept" -eq 2 ]; then un_say "the copy could not be made, so nothing of yours is deleted: make room, then go on"; un_end 1; fi
    un_dirs "$STATE_HOME" "$UN_DATA"
    [ ! -d "$ROOT_PREFIX$SNAP_STATE" ] || un_cmd "sudo rm -r $SNAP_STATE          # your system snapshots (restic)"
    [ ! -d "$ROOT_PREFIX$SNAP_OFFSITE" ] || un_cmd "sudo rm -r $SNAP_OFFSITE          # the keys of the copy on Proton Drive"
    notes=$(jsonc_get "$LARES_CONFIG_DIR/config/notes.jsonc" root 2> /dev/null | tr -d '"')
    un_say "Your notes are ordinary files in ${notes:-~/Documents/Notes}: they stay."

    un_sect "6. Lares itself, last: the installers of part 1 and this command are in it"
    ASK_SOLO=1
    if [ "$(readlink -f "$LARES_CONFIG_DIR")" = "$REPO" ]; then un_say "Your settings are in it too (config/)."
    elif [ -d "$LARES_CONFIG_DIR/config" ]; then un_say "Your settings:"; fi
    if [ "$kept" -eq 0 ]; then un_keep "$LARES_CONFIG_DIR/config" || { un_say "the copy could not be made, so nothing of yours is deleted"; un_end 1; }; fi
    [ "$(readlink -f "$LARES_CONFIG_DIR")" = "$REPO" ] || [ ! -d "$LARES_CONFIG_DIR/config" ] || un_cmd "rm -r $(un_q "$LARES_CONFIG_DIR/config")"
    un_unsaved
    [ "$ASK_LEFT" -eq 0 ] && [ "$ASK_FAILED" -eq 0 ] || un_say "NOTE: $(( ASK_LEFT + ASK_FAILED )) step(s) above were not done. Once this is gone, \`lares uninstall\` cannot help with them."
    s="rm -rf $(un_q "$REPO")"          # (git keeps its objects read-only: -f, or rm asks for each)
    if [ "$UN_RUN" -eq 1 ]; then
        [ ! -L "$BIN_DIR/lares" ] || s="rm $(un_q "$BIN_DIR/lares") && $s"      # one step: the command without its program is no use, nor the other way round
        if un_cmd "$s"; then
            echo; echo "Lares is gone. Log out and in: your session then starts without it."
            for s in "$HOME"/lares-kept-*.tar.gz; do [ ! -e "$s" ] || echo "What was yours is in $s"; done
            echo "The packages stay: other programs use them."
            exit 0
        fi
        un_end 0
    fi
    [ ! -L "$BIN_DIR/lares" ] || un_cmd "rm $(un_q "$BIN_DIR/lares")"
    un_cmd "$s"

    echo
    echo "The packages stay: other programs use them. tools/shell/needs.tsv lists the ones Lares asked for."
    [ "$UN_ALL" -gt 2 ] || echo "Only Lares itself is left."
}
un_stopped() { ! supervisor_alive; }
