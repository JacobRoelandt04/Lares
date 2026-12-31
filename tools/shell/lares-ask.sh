# shellcheck shell=bash disable=SC2154   # sourced by `lares`, whose colours and helpers it uses
# lares-ask.sh -- the questions of `lares setup --run` and `lares uninstall --run`: a step is shown, asked, and run. Nothing happens without an
# answer, and Enter alone is no. "All of this part" (ASK_ALL) answers yes for the caller's part; a step that is asked by itself whatever was said
# before has ASK_SOLO=1. The caller names its last words in ASK_END: that function is called with 1 at q and at a closed terminal.
ASK_ALL=0 ASK_SOLO=0 ASK_DONE=0 ASK_LEFT=0 ASK_FAILED=0 ASK_END=exit

ask_ready() {   # ask_ready <command>: only in a terminal, and as yourself
    [ "$(id -u)" -ne 0 ] || die "$1: run it as yourself; it calls sudo where that is needed"
    [ -t 0 ] && [ -t 1 ] || die "$1 asks you at every step: it needs a terminal"
}
ask_say() { printf '  %s\n' "$1"; }
# shellcheck disable=SC2120
ask_left() { ASK_LEFT=$(( ASK_LEFT + 1 )); [ -z "${1:-}" ] || ask_say "$1"; }     # ask_left [why]: a step that was not done
ask_done() { ASK_DONE=$(( ASK_DONE + 1 )); ask_say "  done"; }
ask_yes() {   # ask_yes <question>: 0 yes, 1 no
    local a
    [ "$ASK_ALL" -eq 0 ] || [ "$ASK_SOLO" -eq 1 ] || return 0
    while :; do
        if [ "$ASK_SOLO" -eq 1 ]; then printf '    %s [y]es, [n]o, [q]uit: ' "$1"; else printf '    %s [y]es, [n]o, [a]ll of this part, [q]uit: ' "$1"; fi
        read -r a || { echo; "$ASK_END" 1; }
        case ${a,,} in
            y|yes) return 0 ;;
            ""|n|no) return 1 ;;
            a|all) if [ "$ASK_SOLO" -eq 0 ]; then ASK_ALL=1; return 0; fi ;;
            q|quit) "$ASK_END" 1 ;;
        esac
    done
}
ask_run() {   # ask_run <command>: asks, and runs it. 1 when it was not done
    local rc
    ask_yes "Run it?" || { ask_left ""; return 1; }
    bash -c "$1"; rc=$?
    if [ "$rc" -eq 0 ]; then ask_done; return 0; fi
    ASK_FAILED=$(( ASK_FAILED + 1 )); ASK_ALL=0; ask_say "  that failed (exit $rc)"; return 1
}
