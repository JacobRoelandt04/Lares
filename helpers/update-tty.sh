#!/bin/sh
# The terminal of a running update, from outside: what it waits for, how big it is, and how to end what runs on it.
#
#   helpers/update-tty.sh <run dir> waits               one word, what the run waits for:
#        keys    a program has the terminal to itself (raw mode: an editor, a pager, a menu) and wants key presses
#        line    a program is blocked reading a line of it (a question)
#        maybe   it cannot be seen: root's program is in front (sudo and pacman), or a blocked read may be a socket's.
#                Whoever asked decides by the last thing it printed
#        (none)  nobody reads: the run works
#   helpers/update-tty.sh <run dir> size <cols> <rows>  resize it (an editor redraws itself for the popup's terminal)
#   helpers/update-tty.sh <run dir> stop                end the run, unless packages are being changed already (then exit 3)
#   helpers/update-tty.sh <run dir> interrupt           end it whatever it does
#
# ENDING IT is Ctrl-C, a 0x03 byte into the fifo (update-run.sh, ABORTING). An editor reads that byte as a key, so a program of the
# user's own in raw mode is hung up on instead, as closing a terminal window does. sudo holds the terminal in raw mode too, for the
# pacman on a pty of its own, and passes the byte on: with root in front it is always the byte.
set -u
DIR="${1:?usage: update-tty.sh <run dir> waits|size <cols> <rows>|stop|interrupt}"
VERB="${2:?}"
TOP="$(sed -n 's/^ *"pid": *\([0-9][0-9]*\).*/\1/p' "$DIR/run.json" 2>/dev/null | head -1)"
[ -n "$TOP" ] || exit 1

# The terminal is the first one below the supervisor that is not its own; then who is in front on it, and is one of them root's.
set -- "$@" $(ps -e -o pid=,ppid=,pgid=,tpgid=,euid=,tty= | awk -v top="$TOP" '
    { pp[$1] = $2; pg[$1] = $3; tp[$1] = $4; uid[$1] = $5; tt[$1] = $6 }
    END {
        q[n = 1] = top
        for (i = 1; i <= n && tty == ""; i++)
            for (p in pp) if (pp[p] == q[i]) {
                q[++n] = p
                if (tt[p] != "?" && tt[p] != tt[top]) { tty = tt[p]; break }
            }
        if (tty == "") exit
        who = "user"
        for (p in tt) if (tt[p] == tty && pg[p] == tp[p]) { front = front " " p; if (uid[p] == 0) who = "root" }
        print "/dev/" tty, who front
    }')
case "$VERB" in
    size) COLS="${3:?}"; ROWS="${4:?}"; shift 4 ;;
    *)    shift 2 ;;
esac
TTY="${1:-}"; WHO="${2:-}"
[ $# -lt 2 ] || shift 2          # "$@": the processes in front

raw() { stty -F "$TTY" -a 2>/dev/null | grep -q -e '-icanon'; }

case "$VERB" in
waits)
    [ -n "$TTY" ] || exit 0
    [ "$WHO" = user ] || { echo maybe; exit 0; }
    if raw; then echo keys; exit 0; fi
    for p in "$@"; do
        # a blocked read of a terminal, by the kernel function it sleeps in: a socket's looks the same
        case "$(cat "/proc/$p"/task/*/wchan 2>/dev/null)" in
            *wait_woken*|*n_tty_read*)
                if ls -l "/proc/$p/fd" 2>/dev/null | grep -q 'socket:'; then echo maybe; else echo line; fi
                exit 0 ;;
        esac
    done ;;
size)
    [ -n "$TTY" ] && stty -F "$TTY" cols "$COLS" rows "$ROWS" ;;
stop|interrupt)
    # pacman's own words, English by update-run.sh. From the first hook on the initramfs may be gone.
    if [ "$VERB" = stop ] && grep -aqE 'Running pre-transaction hooks|Processing package changes|^Lares: updating ' "$DIR/transcript.log" 2>/dev/null; then
        exit 3
    fi
    if [ "$WHO" = user ] && raw; then kill -HUP "$@"; else printf '\003' > "$DIR/stdin.fifo"; fi ;;
*)  echo "update-tty.sh: unknown verb: $VERB" >&2; exit 2 ;;
esac
