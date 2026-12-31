# shellcheck shell=bash disable=SC2154,SC2034   # sourced by `lares`, whose setup rows, root steps and paths it uses
# lares-setup-run.sh -- `lares setup --run`: the checks of `lares setup`, done with you. It asks the SAME rows (SETUP_VIEW=run keeps each row that is
# not ok, with the one thing that would change it: setup_act), shows one, asks, does it, and checks again, because one step often makes the next
# possible or needless. First what Lares needs, in order; then, only if you want to see them, the rows that can wait.
#
# WHAT A ROW CAN HAVE (setup_act <kind> <value>): run <command>; pkgs <packages>; step (a root step: its text is walked line by line, so what runs is
# what `lares setup R<n>` prints); add load|keys|line|hypridle|path (lines in a file of yours: a diff, then the question); theme; model. A row with nothing
# is yours: it is shown and left. NEVER RUN: a step's undo, and the end of R5, which deletes Timeshift's snapshots: that one asks for a real update and a rescue
# boot you have seen first.
# shellcheck source-path=SCRIPTDIR source=lares-ask.sh
. "$SELF_DIR/lares-ask.sh"

sr_pass() {   # the rows as they are now
    SR_KIND=() SR_WHAT=() SR_SAY=() SR_ACT=() SETUP_TODO=() SETUP_STEPS=() SETUP_LATER=0 MACHINE="" SR_REST=0 SR_RAN=0
    setup_rows || SR_REST=1
}
sr_next() {   # sr_next <kinds>: the first row of these kinds that was not asked yet, in SR_I
    local i
    for i in "${!SR_WHAT[@]}"; do
        [[ " $1 " == *" ${SR_KIND[i]} "* ]] && [ -z "${SR_ASKED["${SR_WHAT[i]}|${SR_ACT[i]}"]:-}" ] || continue
        SR_I=$i; return 0
    done
    return 1
}
sr_show() { printf '\n  %-6s %-22s %s\n' "$([ "${SR_KIND[$1]}" = todo ] && echo "TO DO" || echo -)" "${SR_WHAT[$1]}" "${SR_SAY[$1]}"; }
sr_cmd() {   # sr_cmd <command> [the text that was shown, which may hold it already]
    [[ ${2:-} == *"$1"* ]] || printf '      %s\n' "$1" | cmd_lines
    ask_run "$1" && SR_RAN=1
}
sr_install() {   # sr_install <package as needs.tsv writes it> ...
    local lines l
    [ "$#" -gt 0 ] || return 0
    mapfile -t lines < <(install_lines "$@")
    if [ "$OS_FAMILY" = nixos ]; then
        ask_say "in your configuration.nix, then sudo nixos-rebuild switch: imports = [ $REPO/nix ]; programs.lares.enable = true;"
        ask_say "That module has all of it, the lock's password service too. This part alone would be:"
        for l in "${lines[@]}"; do printf '      %s\n' "$l" | cmd_lines; done
        ask_left "that file is yours to write. Run lares setup --run again after it."; return
    fi
    ASK_ALL=0 ASK_SOLO=$([ "${#lines[@]}" -eq 1 ] && echo 1 || echo 0)
    echo
    for l in "${lines[@]}"; do sr_cmd "$l"; done
}
sr_step() {   # sr_step <R..>: the root step, as it is printed: its words, and each command asked
    local n=$1 l lines ran=0
    mapfile -t lines < <(CMD_ON="" CMD_OFF="" ; setup_steps "$n" | sed -nE '/^    (undo|Timeshift, LAST)/q; p')
    [ "$n" != R5 ] || ASK_SOLO=1
    for l in "${lines[@]}"; do
        case $l in
            "      (after "*) printf '%s\n' "$l"; ask_left; return 1 ;;
            "      proton-drive "*) if ! command -v proton-drive > /dev/null; then ask_say "    (Proton's program, proton-drive, is not here: skipped)"; return 0; fi ;;&
            *"# must print"*) ( ASK_ALL=1 ASK_SOLO=0; sr_cmd "${l#      }" ) || { ask_say "It did not print that: $n is not finished. lares setup --run $n does it again."; ASK_FAILED=$(( ASK_FAILED + 1 )); return 1; } ;;     # (it only reads)
            "      "*) if ! sr_cmd "${l#      }"; then [ "$ran" -eq 0 ] || ask_say "The rest of $n waits for it: lares setup --run $n"; return 1; fi; ran=1 ;;
            *) printf '%s\n' "$l" ;;
        esac
    done
}
sr_add() {   # sr_add load|keys|line|hypridle [value]: lines in a file of yours, as a diff first
    local tmp live out key file args
    tmp=$(mktemp) && live=$(mktemp) || return 1
    config_ctx "$tmp"; timeout 5 "$HYPRCTL" -j binds > "$live" 2> /dev/null || : > "$live"
    args=(add "$1" --ctx "$tmp" --live "$live" --text "${2:-}" --file "$HYPRIDLE_CONF")
    [ "$1" != path ] || args[-1]=$([ "${SHELL##*/}" = zsh ] && echo "${ZDOTDIR:-$HOME}/.zshrc" || echo "$HOME/.bashrc")
    if ! out=$(python3 -B "$SELF_DIR/lares-config.py" "${args[@]}" 2>&1); then ask_left "$out"; rm -f "$tmp" "$live"; return; fi
    read -r key file <<< "${out%%$'\n'*}"
    printf '%s\n' "${out#*$'\n'}" | sed 's/^/      /'
    if ask_yes "Write this to ${file/#"$HOME"/\~}?"; then
        if python3 -B "$SELF_DIR/lares-config.py" "${args[@]}" --write "$key"; then ask_done; SR_RAN=1; else ASK_FAILED=$(( ASK_FAILED + 1 )); fi
    else ask_left; fi
    rm -f "$tmp" "$live"
}
sr_model() {
    local m
    printf '    Which one? A name from ollama.com/library, or Enter for none: '
    read -r m || { echo; sr_end 1; }
    case $m in ""|-*|*[!A-Za-z0-9._:/-]*) ask_left; return ;; esac
    ASK_SOLO=0 ASK_ALL=1        # (you named it: that was the answer)
    sr_cmd "ollama pull $m"
}
sr_do() {   # sr_do <row>
    local i=$1 kind=${SR_ACT[$1]%%$'\t'*} v=${SR_ACT[$1]#*$'\t'} out
    SR_ASKED["${SR_WHAT[i]}|${SR_ACT[i]}"]=1 ASK_ALL=0 ASK_SOLO=1
    sr_show "$i"
    # shellcheck disable=SC2086   # one word per package
    case $kind in
        run) sr_cmd "$v" "${SR_SAY[i]}" ;;
        pkgs) sr_install $v ;;
        step) ASK_SOLO=0; sr_step "${SR_WHAT[i]%% *}" ;;
        add) sr_add "${v%%$'\t'*}" "$([[ $v != *$'\t'* ]] || echo "${v#*$'\t'}")" ;;
        theme) if out=$($v migrate --dry-run 2>&1); then printf '%s\n' "$out" | sed 's/^/      /'; sr_cmd "$v migrate"
               else printf '%s\n' "$out" | sed 's/^/      /'; ask_left "not possible yet: themectl would refuse it, for the reasons above"; fi ;;
        model) sr_model ;;
        *) ask_left "    (this one is yours)" ;;
    esac
}
sr_later() {   # the rows that can wait: first which packages, installed together; then the rest, one by one
    local i n=0 want=()
    for i in "${!SR_WHAT[@]}"; do [ "${SR_KIND[i]}" != later ] || n=$(( n + 1 )); done
    [ "$n" -gt 0 ] || return 0
    printf '\n%s\n' "Lares has what it needs. $n more thing(s) can be set up; without one, only what it gives is missing."
    ASK_ALL=0 ASK_SOLO=1
    ask_yes "See them one by one?" || return 0
    ASK_SOLO=0
    for i in "${!SR_WHAT[@]}"; do
        [[ ${SR_KIND[i]} == later && ${SR_ACT[i]} == pkgs$'\t'* ]] || continue
        SR_ASKED["${SR_WHAT[i]}|${SR_ACT[i]}"]=1
        sr_show "$i"
        # shellcheck disable=SC2206   # one word per package
        if ask_yes "Do you want it?"; then want+=(${SR_ACT[i]#*$'\t'}); else ask_left; fi
    done
    [ "${#want[@]}" -eq 0 ] || sr_install "${want[@]}"
    while :; do
        [ "$SR_RAN" -eq 0 ] || sr_pass
        sr_next "todo later" || return 0
        sr_do "$SR_I"
    done
}
sr_end() {   # sr_end <0 the end was reached|1 stopped before it>
    echo
    [ "$1" -eq 0 ] || echo "Stopped here."
    [ "$SR_RAN" -eq 0 ] || sr_pass
    echo "$ASK_DONE step(s) done, $ASK_LEFT left alone, $ASK_FAILED failed."
    if [ "${#SETUP_TODO[@]}" -gt 0 ]; then echo "Still to do: $(printf '%s, ' "${SETUP_TODO[@]}" | sed 's/, $//'). lares setup says what each is; lares setup --run goes on."; exit 1; fi
    [ "$SR_REST" -eq 0 ] || exit 1
    echo "Lares has everything it needs."
    [ -n "$SR_WAS" ] || echo "Log out and in: the shell starts with the session."
    exit 0
}
setup_run_cmd() {   # setup_run_cmd [R<n> ...]
    local a SR_I SR_WAS SR_REST=0 SR_RAN=0 SR_KIND=() SR_WHAT=() SR_SAY=() SR_ACT=()
    local -A SR_ASKED=()
    ask_ready "setup --run"
    for a in "$@"; do [[ $a =~ ^[Rr][0-9]+$ ]] || usage_error "setup [--run] [R<n> ...]"; done
    ASK_END=sr_end SETUP_VIEW=run SR_WAS=$(deployed_current_rev)
    # shellcheck disable=SC2317,SC2329   # the printed lines say `lares`: this one, also before it is on the PATH
    lares() { "$LARES_SELF" "$@"; }
    export LARES_SELF="$SELF_DIR/lares"; export -f lares
    if [ "$#" -gt 0 ]; then
        for a in "$@"; do ASK_ALL=0 ASK_SOLO=0; sr_step "${a^^}"; done
        printf '\n%s\n' "$ASK_DONE step(s) done, $ASK_LEFT left alone, $ASK_FAILED failed."
        [ "$ASK_LEFT" -eq 0 ] && [ "$ASK_FAILED" -eq 0 ]; return
    fi
    echo "lares setup --run -- sets Lares up on this machine, one step at a time. You see each step before it runs; Enter alone is no."
    sr_pass
    while sr_next todo; do
        sr_do "$SR_I"
        [ "$SR_RAN" -eq 0 ] || sr_pass
    done
    if [ "$SR_REST" -eq 1 ]; then printf '\n%s\n' "The rest of this needs jq, python3 and gdbus: install the programs first, then run it again."; sr_end 1; fi
    [ "${#SETUP_TODO[@]}" -gt 0 ] || sr_later
    sr_end 0
}
