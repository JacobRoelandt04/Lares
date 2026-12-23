#!/usr/bin/env bash
# (first: tools/dev/snapshot_vm/prepare.sh)  The snapshots' KVM VM tests:
#   - ext4/GRUB/restic rescue guest (`run_tests.py`: a b c hib cut resc hibdisk sameboot badesp lock)
#   - flat-btrfs/snapper/systemd-boot-UKI rollback guest (`run_btrfs.py`: btrfs)
# Nothing is installed on the host; all files live under ~/.cache/claude-orch/snapshots/vm. See tools/dev/snapshot_vm/.
#   tools/dev/snapshot_vm.sh                      every test (restic rescue suite + btrfs rollback guest)
#   TESTS=btrfs tools/dev/snapshot_vm.sh          only the btrfs rollback guest (also: --btrfs)
#   TESTS=a,hib tools/dev/snapshot_vm.sh          some of the restic rescue tests
#   ARMS=noexclude,... tools/dev/snapshot_vm.sh   each arm: a patched copy of the rescue, its named check must fail
#   tools/dev/snapshot_vm.sh --build-base         only the cached ext4 base image
#   tools/dev/snapshot_vm.sh --build-btrfs-base   only the cached btrfs base image
# One `SNAPSHOT_VM <name> RESULT PASS|FAIL` line per test and a final `SNAPSHOT_VM RESULT PASS|FAIL`.
set -u
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
vm=$here/snapshot_vm
bash "$vm/prepare.sh" || { echo "SNAPSHOT_VM RESULT FAIL (prepare.sh)"; exit 1; }
[ "${1:-}" = --build-base ] && exec python3 -B "$vm/build_base.py"
[ "${1:-}" = --build-btrfs-base ] && exec python3 -B "$vm/build_btrfs_base.py"
if [ "${1:-}" = --btrfs ]; then
    keep=()
    [ -n "${KEEP:-}" ] && keep+=(--keep)
    python3 -B "$vm/run_btrfs.py" "${keep[@]}"; rc=$?
    [ "$rc" -eq 0 ] && echo "SNAPSHOT_VM RESULT PASS" || echo "SNAPSHOT_VM RESULT FAIL"
    exit "$rc"
fi

if [ -n "${ARMS:-}" ]; then
    args=(--arm "$ARMS")
    [ -n "${KEEP:-}" ] && args+=(--keep)
    exec python3 -B "$vm/run_tests.py" "${args[@]}"
fi

run_restic=1
run_btrfs=1
restic_tests=""
if [ -n "${TESTS:-}" ]; then
    run_restic=0
    run_btrfs=0
    rt_list=()
    IFS=',' read -r -a parts <<< "$TESTS"
    for p in "${parts[@]}"; do
        if [ "$p" = btrfs ]; then
            run_btrfs=1
        elif [ -n "$p" ]; then
            run_restic=1
            rt_list+=("$p")
        fi
    done
    restic_tests=$(IFS=','; echo "${rt_list[*]}")
fi

bad=0
if [ "$run_restic" = 1 ]; then
    rargs=()
    [ -n "$restic_tests" ] && rargs+=(--tests "$restic_tests")
    [ -n "${KEEP:-}" ] && rargs+=(--keep)
    python3 -B "$vm/run_tests.py" "${rargs[@]}" | grep -v '^SNAPSHOT_VM RESULT '
    [ "${PIPESTATUS[0]}" -eq 0 ] || bad=1
fi
if [ "$run_btrfs" = 1 ]; then
    bargs=()
    [ -n "${KEEP:-}" ] && bargs+=(--keep)
    python3 -B "$vm/run_btrfs.py" "${bargs[@]}" || bad=1
fi

if [ "$bad" -eq 0 ]; then
    echo "SNAPSHOT_VM RESULT PASS"
    exit 0
fi
echo "SNAPSHOT_VM RESULT FAIL"
exit 1
