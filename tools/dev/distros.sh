#!/usr/bin/env bash
# distros.sh -- Lares on six clean distributions: what a newcomer does, in throwaway containers.
#
#   tools/dev/distros.sh <outdir> [distro ...]      arch debian ubuntu fedora tumbleweed nixos (default: all six)
#   tools/dev/distros.sh clean                      removes the prepared images and the base images this tool pulled
#     --tree                the working tree as it is now (default: HEAD)
#     --sizes "<w>x<h>[@scale] ..."    the screens to draw (default 1920x1080@1)
#     --states "<state> ..."           a popup's name, or another STATE of mockups/shell.qml (default: rest and a few popups; `all`: every popup)
#     --bare                install only what `lares doctor` puts under TO DO, not what the modules use: a minute, and the shell must start all the same
#     --readme              the README's own way in: the commands under its "Installation", typed as they stand on a machine that has only Hyprland, git and
#                           sudo, with a yes to every question but the last (what can wait). Not on NixOS, where the packages are lines of its configuration
#     --keep                leave the containers up, to look around: docker exec -it <name> bash
#     --fresh               prepare the images again (they are kept a week)
#     --jobs <n>            how many at once (default 3)
#   HELPERS=released tools/dev/distros.sh ...         the helpers as GitHub has them; else helpers/release.sh builds this tree's here first (kept in the cache)
#   ARM=nofile tools/dev/distros.sh <outdir> arch     a fault in the copy (a component is gone): the run must FAIL and name it
#   ARM=cut tools/dev/distros.sh <outdir> arch        the run ends half-way: it must FAIL, though every row it has is ok (seconds, no download)
#
# WHAT IT DOES in each: takes the distribution with Hyprland on it (tools/dev/distros/bases.sh), lays the public copy of the tree in a
# user's ~/.config/quickshell, runs `lares doctor`, installs what that prints and nothing else, types the commands of the README, and draws the
# shell with stand-in data (mockups/shell.qml). Pictures, logs and one row per step are in <outdir>/<distro>/; sheet.png holds them all.
# Ends in one DISTROS RESULT PASS|FAIL line.
#
# A weak network is not a fault of Lares: what fails on it alone is tried again and goes on where it broke off (distros/fetch.sh), ten minutes at least.
#
# WHAT IT DOES NOT PROVE: a Hyprland session, a login, the lock, sleep, a kernel or a graphics card. That takes a virtual machine.
#
# YOUR DOCKER. Containers and images made here carry the label lares-distros, and only those are ever removed. A base image is removed by
# `clean` only when this tool pulled it (~/.cache/lares-dev/distros/pulled). Nothing of the machine is mounted into a container: the tree
# goes in and the results come out with `docker cp`.
set -u
{
cd "$(dirname "$0")/../.." || exit 2
ROOT=$(pwd)
. tools/dev/distros/bases.sh
. tools/dev/distros/pack.sh
LABEL=lares-distros
CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/lares-dev/distros
ALL=(arch debian ubuntu fedora tumbleweed nixos)
POPUPS="power idle notes windowtray weather clock wiki stocks player audio aerial bridge panorama silicon update notifications llm launcher clipboard picker ltop"
STATES="rest open:weather open:aerial open:bridge open:panorama"
SIZES="1920x1080@1"
TREE=0 BARE=0 README=0 KEEP=0 FRESH=0 JOBS=3 OUT="" WANT=()

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//'; }

clean() {
    local ids img
    ids=$(docker ps -aq --filter "label=$LABEL"); [ -z "$ids" ] || docker rm -f $ids > /dev/null
    ids=$(docker images -q --filter "label=$LABEL" | sort -u); [ -z "$ids" ] || docker rmi -f $ids > /dev/null
    if [ -f "$CACHE/pulled" ]; then
        while read -r img; do docker rmi "$img" > /dev/null 2>&1 && echo "removed $img"; done < "$CACHE/pulled"
        rm -f "$CACHE/pulled"
    fi
    echo "distros: clean"
}

while [ "$#" -gt 0 ]; do
    case $1 in
        clean) clean; exit 0 ;;
        --tree) TREE=1 ;;
        --bare) BARE=1 ;;
        --readme) README=1 ;;
        --keep) KEEP=1 ;;
        --fresh) FRESH=1 ;;
        --sizes) SIZES=$2; shift ;;
        --states) STATES=$2; shift ;;
        --jobs) JOBS=$2; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) usage >&2; exit 2 ;;
        *) if [ -z "$OUT" ]; then OUT=$1; else WANT+=("$1"); fi ;;
    esac
    shift
done
[ -n "$OUT" ] || { usage >&2; exit 2; }
[ "$README" = 0 ] || ALL=(arch debian ubuntu fedora tumbleweed)
[ "${#WANT[@]}" -gt 0 ] || WANT=("${ALL[@]}")
for d in "${WANT[@]}"; do [[ " ${ALL[*]} " == *" $d "* ]] || { echo "distros: no such distribution: $d" >&2; exit 2; }; done
[ "$STATES" != all ] || STATES="rest $POPUPS"
states=""
for s in $STATES; do   # a popup's own name is enough; a state the shell does not know would draw the bare desktop and look fine
    case " $POPUPS toasts osd hidden continuous volume rest " in *" ${s#open:} "*) ;; *) echo "distros: no such state: $s (one of: rest toasts osd hidden continuous volume $POPUPS)" >&2; exit 2 ;; esac
    case " $POPUPS " in *" $s "*) s=open:$s ;; esac
    states="$states $s"
done
STATES=${states# }
docker info > /dev/null 2>&1 || { echo "DISTROS RESULT FAIL (docker does not answer)"; exit 1; }
mkdir -p "$OUT" "$CACHE" || exit 2
OUT=$(cd "$OUT" && pwd)
RUN=$$

prepare() {   # prepare <distro>: the image lares-distros:<distro>, a week old at most
    local d=$1 from=${BASE_IMAGE[$1]} tag=$LABEL:$1 made c
    if [ "$FRESH" = 0 ] && made=$(docker image inspect -f '{{index .Config.Labels "lares-distros-made"}}' "$tag" 2> /dev/null) \
        && [ $(( $(date +%s) - ${made:-0} )) -lt 604800 ]; then return 0; fi
    docker image inspect "$from" > /dev/null 2>&1 || echo "$from" >> "$CACHE/pulled"
    docker pull -q "$from" || docker image inspect "$from" > /dev/null || return 1       # no network: the one that is here will do
    c=$(docker run -d --init --label "$LABEL=$RUN" --entrypoint "" "$from" sleep infinity) || return 1
    if { cat tools/dev/distros/fetch.sh; declare -f "base_$d" base_user; echo "set -ex; base_$d; base_user"; } | docker exec -i "$c" "${BASE_SHELL[$d]:-bash}" -s; then
        docker commit -c "LABEL $LABEL=image" -c "LABEL lares-distros-made=$(date +%s)" "$c" "$tag" > /dev/null; made=$?
    else made=1; fi
    docker rm -f "$c" > /dev/null
    return "$made"
}

readme() {   # readme <distro> <container>: the first block of commands under "Installation", from out here, because a new machine has no python to answer with
    local o=$OUT/$1 c=$2 line n=0 ok=1
    docker exec -i "$c" bash -s > "$o/sudo.log" 2>&1 <<'S' || { printf 'FAIL\treadme\tno sudo in the container: sudo.log\n' >> "$o/rows"; return; }
command -v sudo || { command -v pacman && pacman -S --noconfirm sudo; } || { command -v apt-get && apt-get install -y sudo; } || zypper --non-interactive install sudo
echo 'newcomer ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/newcomer && chmod 440 /etc/sudoers.d/newcomer
S
    while IFS= read -r line; do
        case $line in "git clone "*" ~/.config/quickshell") continue ;; esac       # (the tree that is tried lies there already)
        n=$(( n + 1 ))
        python3 -B tools/dev/pty_answers.py --timeout 3000 --default y --say 'See them one by one=n' --say '(?i)enter a (number|selection)=' \
            --ask '\[q\]uit: $|(?i:\[y/n\]:? ?$|\(y\): ?$|enter a (number|selection)[^\n]*: ?$)' \
            -- docker exec -it -u newcomer -e HOME=/home/newcomer -e USER=newcomer -e SHELL=/bin/bash -e LANG=C.UTF-8 -e TERM=dumb -e XDG_RUNTIME_DIR=/run/user/1000 "$c" bash -c "$line" \
            > "$o/readme-$n.log" 2>&1 || ok=0
    done < <(awk '/^## Installation/ { on = 1 } on && /^```bash/ { in_ = 1; next } in_ && /^```/ { exit } in_' README.md)
    if [ "$ok" = 1 ] && [ "$n" -gt 0 ] && grep -aq 'Lares has everything it needs' "$o/readme-$n.log"; then printf 'ok\treadme\t%s\n' "$(grep -a 'step(s) done' "$o/readme-$n.log" | tail -1)" >> "$o/rows"
    else printf 'FAIL\treadme\t%s command(s): %s\n' "$n" "$(grep -av '^ *$' "$o/readme-$n.log" | tail -1)" >> "$o/rows"; fi
}

one() {   # one <distro>: its rows in <outdir>/<distro>/rows
    local d=$1 o=$OUT/$1 c rc
    rm -rf "$o"; mkdir -p "$o"
    if ! prepare "$d" > "$o/prepare.log" 2>&1; then echo "FAIL prepare  no image: $o/prepare.log" > "$o/rows"; return; fi
    c=lares-distros-$d-$RUN
    docker run -d --init --label "$LABEL=$RUN" --name "$c" --shm-size 1g --entrypoint "" "$LABEL:$d" sleep infinity > /dev/null \
        || { echo "FAIL start    no container" > "$o/rows"; return; }
    docker cp -q "$OUT/lares.tar" "$c:/lares.tar"
    docker cp -q tools/dev/distros/newcomer.sh "$c:/newcomer.sh"
    docker cp -q tools/dev/distros/fetch.sh "$c:/fetch.sh"
    [ -n "$HELPERS_URL" ] || docker cp -q "$CACHE/helpers" "$c:/helpers"
    if [ "$README" = 1 ]; then
        docker exec -e PART=clone -e ARM="${ARM:-}" "$c" bash /newcomer.sh > "$o/clone-run.log" 2>&1
        readme "$d" "$c"
    fi
    docker exec -e PART="$([ "$README" = 0 ] || echo rest)" -e SIZES="$SIZES" -e STATES="$STATES" -e ARM="${ARM:-}" -e BARE="$BARE" -e LARES_HELPERS_URL="${HELPERS_URL:-file:///helpers}" "$c" bash /newcomer.sh > "$o/run.log" 2>&1; rc=$?
    [ ! -s "$o/rows" ] || mv "$o/rows" "$o/rows.readme"
    docker cp -q "$c:/out/." "$o/" 2>> "$o/run.log"
    [ ! -s "$o/rows.readme" ] || { cat "$o/rows" >> "$o/rows.readme" 2> /dev/null; mv "$o/rows.readme" "$o/rows"; }
    [ -s "$o/rows" ] || echo "FAIL run      nothing came back: $o/run.log" > "$o/rows"
    [ "$rc" = 0 ] || printf 'FAIL\trun\tcut off before its end (exit %s): the rows above are all it did\n' "$rc" >> "$o/rows"
    [ "$KEEP" = 1 ] || docker rm -f "$c" > /dev/null
}

stop() { local ids; ids=$(docker ps -aq --filter "label=$LABEL=$RUN"); [ -z "$ids" ] || docker rm -f $ids > /dev/null; }
trap 'stop; exit 130' INT TERM

pack "$OUT/lares.tar" "$([ "$TREE" = 0 ] || echo tree)" || { echo "DISTROS RESULT FAIL (the tree could not be packed)"; exit 1; }
HELPERS_URL=""
if [ "${HELPERS:-}" = released ]; then HELPERS_URL=$(sed -n 's/^URL=.*:-\(.*\)}$/\1/p' helpers/get.sh)
else
    t=$(mktemp -d); tar -xf "$OUT/lares.tar" -C "$t" helpers
    "$t/helpers/release.sh" "$CACHE/helpers" > "$OUT/helpers.log" 2>&1; rc=$?
    rm -rf "$t"
    [ "$rc" = 0 ] || { echo "DISTROS RESULT FAIL (the helpers could not be built: $OUT/helpers.log)"; exit 1; }
fi
for d in "${WANT[@]}"; do
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
    one "$d" &
done
wait
rm -f "$OUT/lares.tar"

python3 -B tools/dev/distros/judge.py "$OUT" "${WANT[@]}"
exit $?
}
