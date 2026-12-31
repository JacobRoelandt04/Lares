#!/usr/bin/env bash
# The REAL aerial-helper on a REAL NetworkManager with a REAL OpenVPN server that wants a password: what the fake one (tools/aerial/fake_nm.py) is modelled on.
#
#   tools/dev/aerial_vpn_real.sh          20 seconds, after the image is made once (docker, the network, 400 MB); ends in AERIAL_VPN_REAL RESULT PASS|FAIL
#
# Everything runs in ONE container without a network: its own bus, NetworkManager, keyring and server, on a pair of virtual cables. Nothing of this machine's is
# reachable, and the helper is the only file of the tree it can read. In no tier: it needs docker.
# WireGuard is tried only where the kernel already has the module (`lsmod`): a container that asks for the interface makes the computer load it.
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
NAME=AERIAL_VPN_REAL
IMG=lares-dev:aerial-vpn
[ -c /dev/net/tun ] || { echo "$NAME RESULT FAIL (no /dev/net/tun)"; exit 1; }
if ! docker image inspect "$IMG" > /dev/null 2>&1; then
    docker build -q -t "$IMG" - > /dev/null << 'D' || { echo "$NAME RESULT FAIL (the image could not be made)"; exit 1; }
FROM archlinux:latest
RUN pacman -Syu --noconfirm --needed networkmanager networkmanager-openvpn openvpn wireguard-tools python-dbus python-gobject iproute2 openssl libsecret gnome-keyring \
    && rm -rf /var/cache/pacman/pkg/*
D
fi
WG=0; [ -d /sys/module/wireguard ] && WG=1
LOG=$(mktemp) || exit 1
trap 'rm -f "$LOG"' EXIT
timeout 90 docker run --rm --network none --cap-add NET_ADMIN --cap-add IPC_LOCK --device /dev/net/tun -e WG=$WG -v "$PWD/tools/aerial:/lares/tools/aerial:ro" \
    -v "$PWD/tools/dev/aerial_vpn_real.py:/lares/probe.py:ro" "$IMG" dbus-run-session -- python3 -B /lares/probe.py > "$LOG" 2>&1
grep -a -v "^$NAME RESULT" "$LOG"
rl_result "$NAME" "$LOG"
