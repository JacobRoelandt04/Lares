#!/usr/bin/env bash
# ltopd_root_test.sh -- the part of ltopd that only root can run, in a virtual machine (root_vm.sh): helpers/ltopd/tests/bpf.rs, which holds
# what its eBPF program says of every process against what /proc says. It runs with the rights the installed daemon has (units/ltopd.service),
# not all of root's. A plain `cargo test` skips it.
#
#   tools/dev/ltopd_root_test.sh
#   ARM=threads|ended|rss|fds|net|eagain|excl|excllan|nodes|rights tools/dev/ltopd_root_test.sh   one fault in a copy of the crate: the test must see it
#   COST=1 [AGAINST=LTOPD] [SECS=15] tools/dev/ltopd_root_test.sh      instead: what it costs as root (perf/ltop_cost.py), beside a desktop's
#                                                                      worth of processes, and another build's beside it
set -eu
cd "$(dirname "$0")/../.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
crate=$PWD/helpers/ltopd
vgem=$(find "/usr/lib/modules/$(uname -r)" -name 'vgem.ko*' | head -1) # a GPU node with no GPU
veth=$(find "/usr/lib/modules/$(uname -r)" -name 'veth.ko*' | head -1) # a real non-loopback interface pair for traffic exclusion
if [ -n "${COST:-}" ]; then
    (cd "$crate" && cargo build --release -q)
    cp "${CARGO_TARGET_DIR:-$crate/target}/release/ltopd" "$d/ltopd-new"
    [ -z "${AGAINST:-}" ] || cp "$AGAINST" "$d/ltopd-old"
    cat > "$d/run.sh" <<E2
insmod ${vgem##*/}
# 580 processes and 2700 threads, of which 40 wake ten times a second
python3 -c 'import threading, time
threading.stack_size(65536)
for _ in range(2100): threading.Thread(target=time.sleep, args=(9999,)).start()' &
for i in \$(seq 540); do sleep 9999 & done
exec 3<> <(:)
for i in \$(seq 40); do bash -c 'while :; do read -r -t 0.1 -u 3; done' & done
sleep 1
mkdir -p a/b/c; cp ltop_cost.py a/b/c/
python3 a/b/c/ltop_cost.py ${SECS:-15} --profile --daemon /usr/bin/ltopd-new $([ -z "${AGAINST:-}" ] || echo --against /usr/bin/ltopd-old)
E2
    SECS=$((${SECS:-15} + 30)) PY=1 tools/dev/root_vm.sh "$d/run.sh" "$d"/ltopd-* tools/dev/perf/ltop_cost.py "$vgem"
    exit
fi
if [ -n "${ARM:-}" ]; then
    mkdir "$d/helpers"
    rsync -a --exclude target helpers/ltopd helpers/lares-pam "$d/helpers/"
    crate=$d/helpers/ltopd
    # (cargo gives a copy the same file names and goes by dates: in one build folder the next build of the real one would keep the fault)
    export CARGO_TARGET_DIR=$d/target
    fault() { # OLD NEW, what the test must say, FILE
        local f=$crate/${4:-bpf/ltop.bpf.c}
        [ "$(grep -c -F "$1" "$f")" = 1 ] || { echo "ARM $ARM: its line is not there once"; exit 1; }
        python3 - "$f" "$1" "$2" <<'P'
import sys
p, a, b = sys.argv[1:]
s = open(p).read()
open(p, "w").write(s.replace(a, b))
P
        NEEDLE=$3
    }
    case "$ARM" in
        threads) fault 'r->threads = sig->nr_threads;' 'r->threads = sig->nr_threads + 1;' "the look and /proc disagree" ;; # (it finds that itself)
        ended) fault 'r->ran_ns = sig->sum_sched_runtime;' 'r->ran_ns = 0;' "the ended thread's time is gone" ;;
        rss) fault '+ (shmem > 0 ? shmem : 0)' '' "  look  Raw" ;;
        fds) fault 'h = (h ^ w[i]) * 0x9E3779B97F4A7C15ull;' 'h ^= n;' "a file was opened" ;;
        net) fault 'BPF_KRETPROBE(udp_send, long ret) { add(ret, 1);' 'BPF_KRETPROBE(udp_send, long ret) {' "received" ;;
        eagain) fault 'int n = (int)ret;' 'long n = ret;' "EAGAIN polluted" ;;
        excl) fault 'if (flags & 0x8u) // IFF_LOOPBACK' 'if (1) // IFF_LOOPBACK' "excl tx out of range" ;;
        excllan) fault 'return ((h & 0xff000000u) == 0x0a000000u)' 'return 1 || ((h & 0xff000000u) == 0x0a000000u)' "wrongly excluded by dest=lan" ;;
        nodes) fault 'if (rdev >> 20 != 226' 'if (rdev >> 20 != 227' "left: []" ;;
        rights) fault ' CAP_PERFMON' '' "the programs load" units/ltopd.service ;;
        *) echo "unknown ARM=$ARM"; exit 2 ;;
    esac
fi
exe=$(cd "$crate" && cargo test --release --no-run --test bpf --message-format=json 2> "$d/build" | sed -n 's/.*"name":"bpf".*"executable":"\([^"]*\)".*/\1/p')
[ -n "$exe" ] || { cat "$d/build"; echo "LTOPD_ROOT RESULT FAIL (not built)"; exit 1; }
# (the last two are the test's own: it starts a child as somebody else)
rights=$(sed -n 's/^CapabilityBoundingSet=//p' "$crate/units/ltopd.service" | tr 'A-Z ' 'a-z,' | sed 's/cap_/+/g'),+setuid,+setgid
cat > "$d/run.sh" <<E2
insmod ${vgem##*/}
insmod ${veth##*/}
mkdir -p /var/run
ip netns add peer
ip link add veth-a type veth peer name veth-b
ip link set veth-b netns peer
ip addr add 192.168.99.1/24 dev veth-a
ip addr add 198.51.100.1/24 dev veth-a
ip -6 addr add fd00:99::1/64 nodad dev veth-a
ip link set veth-a up
ip -n peer addr add 192.168.99.2/24 dev veth-b
ip -n peer addr add 198.51.100.2/24 dev veth-b
ip -n peer -6 addr add fd00:99::2/64 nodad dev veth-b
ip -n peer link set lo up
ip -n peer link set veth-b up
ip netns exec peer python3 -c '
import socket, threading
def udp(fam, addr):
    s = socket.socket(fam, socket.SOCK_DGRAM)
    s.bind(addr)
    while True:
        d, p = s.recvfrom(65536)
        s.sendto(d, p)
def tcp(fam, addr):
    s = socket.socket(fam, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(addr); s.listen(8)
    while True:
        c, _ = s.accept()
        def h(conn):
            while True:
                d = conn.recv(65536)
                if not d: break
                conn.sendall(d)
            conn.close()
        threading.Thread(target=h, args=(c,), daemon=True).start()
for fn, fam, a in [
    (udp, socket.AF_INET, ("192.168.99.2", 18888)),
    (udp, socket.AF_INET, ("192.168.99.2", 19999)),
    (udp, socket.AF_INET, ("198.51.100.2", 18888)),
    (udp, socket.AF_INET6, ("fd00:99::2", 18888)),
    (tcp, socket.AF_INET, ("192.168.99.2", 18888)),
    (tcp, socket.AF_INET, ("198.51.100.2", 18888)),
]:
    threading.Thread(target=fn, args=(fam, a), daemon=True).start()
threading.Event().wait()
' &
sleep 0.3
export BPFTEST_NODE=\$(ls /dev/dri/renderD* | head -1)
export BPFTEST_IFACE=veth-a
setpriv --no-new-privs --bounding-set=-all,$rights ${exe##*/} --nocapture --test-threads=1
E2
rc=0
PY=1 tools/dev/root_vm.sh "$d/run.sh" "$exe" "$vgem" "$veth" > "$d/log" 2>&1 || rc=$?
if [ -n "${ARM:-}" ]; then
    if [ "$rc" != 0 ] && grep -a -q -F -- "$NEEDLE" "$d/log"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    tail -20 "$d/log"
    echo "ARM $ARM: DID NOT FAIL -- the test cannot see it"
    exit 1
fi
grep -a -v -E '^$|^running |filtered out' "$d/log"
[ "$rc" = 0 ] && ! grep -q "skipped: not root" "$d/log" && echo "LTOPD_ROOT RESULT PASS" || { echo "LTOPD_ROOT RESULT FAIL"; exit 1; }
