#!/usr/bin/env python3
"""The inside of tools/dev/aerial_vpn_real.sh (never by hand: it starts a NetworkManager on whatever machine it runs on)."""
import json
import os
import subprocess
import sys
import threading
import time

if not os.path.exists("/.dockerenv"):
    sys.exit("aerial_vpn_real.py runs in its container only")
FAILS = []


def check(name, ok, why=""):
    FAILS.extend([] if ok else [name])
    print("  %s %s%s" % ("ok" if ok else "FAIL", name, "" if ok else ": %s" % (why,)), flush=True)


def sh(cmd, **kw):
    return subprocess.run(["bash", "-c", cmd], text=True, capture_output=True, **kw)


WORLD = r"""
mkdir -p /run/dbus /etc/o; dbus-uuidgen --ensure; dbus-daemon --system --fork
printf '[main]\nplugins=keyfile\nno-auto-default=*\nauth-polkit=false\ndns=none\n[keyfile]\nunmanaged-devices=none\n[device]\nmanaged=1\n' > /etc/NetworkManager/NetworkManager.conf
ip link set lo up; ip link add eth0 type veth peer name peer0; ip link set peer0 up; ip addr add 192.0.2.1/24 dev peer0
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout /etc/o/k.pem -out /etc/o/c.pem -days 30 -subj /CN=t 2> /dev/null
printf '#!/bin/bash\nmapfile -t a < "$1"; [ "${a[0]}" = u ] && [ "${a[1]}" = "right word" ]\n' > /etc/o/v.sh; chmod +x /etc/o/v.sh
openvpn --dev tunS --dev-type tun --server 10.77.0.0 255.255.255.0 --topology subnet --port 1194 --local 192.0.2.1 --ca /etc/o/c.pem --cert /etc/o/c.pem --key /etc/o/k.pem --dh none \
    --verify-client-cert none --username-as-common-name --auth-user-pass-verify /etc/o/v.sh via-file --script-security 2 --tmp-dir /tmp --keepalive 1 5 --daemon --log /tmp/ovpn.log
NetworkManager
for i in $(seq 50); do nmcli -t general status > /dev/null 2>&1 && break; sleep .1; done
nmcli con add type ethernet ifname eth0 con-name base ip4 192.0.2.2/24 gw4 192.0.2.1 ipv6.method disabled
nmcli con up base
add() { nmcli con add type vpn con-name "$1" vpn-type openvpn vpn.data "connection-type=password, remote=192.0.2.1:$3, username=u, ca=/etc/o/c.pem, password-flags=$2, dev-type=tun" vpn.timeout 3 "${@:4}"; }
add Saved 0 1194 vpn.secrets "password=right word"; add Wrong 0 1194 vpn.secrets password=bad; add Kept 1 1194; add Asks 2 1194 ipv4.never-default yes; add Silent 0 9 vpn.secrets password=x
printf 'pw' | gnome-keyring-daemon --unlock --components=secrets > /dev/null
if [ "$WG" = 1 ]; then
    k=$(wg genkey); printf '[Interface]\nPrivateKey = %s\nAddress = 10.78.0.2/32\n[Peer]\nPublicKey = %s\nAllowedIPs = 0.0.0.0/0\nEndpoint = 192.0.2.1:51820\n' "$k" "$(wg genkey | wg pubkey)" > /tmp/wgt.conf
    nmcli con import type wireguard file /tmp/wgt.conf; nmcli con down wgt; nmcli con mod wgt autoconnect no
fi
"""


class Helper:
    def __init__(self):
        self.lines, self.nid = [], 0
        self.p = subprocess.Popen([sys.executable, "-B", "-I", "/lares/tools/aerial/aerial-helper"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        threading.Thread(target=lambda: [self.lines.append(json.loads(x)) for x in self.p.stdout], daemon=True).start()

    def wait(self, pred, since=0, timeout=8.0):
        end = time.time() + timeout
        while time.time() < end:
            hit = next((o for o in self.lines[since:] if pred(o)), None)
            if hit:
                return hit
            time.sleep(0.02)
        return None

    def call(self, cmd, **a):
        self.nid += 1
        i, m = self.nid, len(self.lines)
        self.p.stdin.write(json.dumps(dict(a, id=i, cmd=cmd)) + "\n")
        self.p.stdin.flush()
        return self.wait(lambda o: o["t"] == "reply" and o["id"] == i, m) or {}


print(sh(WORLD).stderr[-600:], flush=True)
h = Helper()
pr = h.wait(lambda o: o["t"] == "profiles" and o["complete"] and sum(1 for p in o["v"] if p["vpn"]) >= 5) or {"v": []}
P = {p["id"]: p for p in pr["v"]}
check("the saved VPNs are read: their kind, and whether all traffic is meant", {n: P.get(n, {}).get("vpn") for n in ("Saved", "Asks", "base")} ==
      {"Saved": {"kind": "openvpn", "full": True}, "Asks": {"kind": "openvpn", "full": False}, "base": None}, P)


def up(name, answer=None):
    """Raise it, answer its question, and give back (its connection as it came up or None, the questions, how it ended)."""
    m, u = len(h.lines), P[name]["uuid"]
    r = h.call("vpn_up", uuid=u)
    done = lambda o: (o["t"] == "active" and any(a["uuid"] == u and a["state"] == "activated" for a in o["v"])) or (o["t"] == "vpn_end" and o["uuid"] == u) or \
        (o["t"] == "vpn_ask" and o["rid"])
    asks, end, i = [], None, m
    while r.get("ok"):
        e = h.wait(done, i, 15)
        i = h.lines.index(e) + 1 if e else i
        if e is None or e["t"] == "active":
            time.sleep(0.4)
            act = [o for o in h.lines if o["t"] == "active"][-1]["v"]
            return next((a for a in act if a["uuid"] == u and a["state"] == "activated"), None), asks, end
        if e["t"] == "vpn_end":
            return None, asks, e
        asks.append(e)
        h.call("vpn_answer", rid=e["rid"], secrets=answer.pop(0) if answer else None)
    return None, asks, r


def down(name):
    m = len(h.lines)
    h.call("deactivate", uuid=P[name]["uuid"])
    h.wait(lambda o: o["t"] == "active" and not any(a["uuid"] == P[name]["uuid"] for a in o["v"]), m)


def kept(name):
    return sh("secret-tool lookup connection-uuid %s setting-key password" % P[name]["uuid"]).stdout


a, q, e = up("Saved")
check("a password NetworkManager holds: up, nothing asked, the default route its own", a and a["vpn"] and a["default4"] and not q, (a, q, e))
down("Saved")
a, q, e = up("Asks", [{"password": "right word"}])
check("a password asked every time: asked once, then up, only its own networks", a and not a["default4"] and [x["keys"] for x in q] == [["password"]], (a, q, e))
check("and it is not kept", kept("Asks") == "", kept("Asks"))
down("Asks")
a, q, e = up("Kept", [{"password": "bad"}])
check("a wrong password: it ends, and says one was given", a is None and e and e.get("gave") and e["reason"] != "user", (a, q, e))
check("a wrong password is not kept", kept("Kept") == "", kept("Kept"))
a, q, e = up("Kept", [{"password": "right word"}])
check("the right one: up", a is not None and len(q) == 1, (a, q, e))
time.sleep(0.6)
check("and it is in the keyring, as nm-applet stores it", kept("Kept") == "right word" and "org.freedesktop.NetworkManager.Connection" in
      sh("secret-tool search --all connection-uuid %s 2>&1" % P["Kept"]["uuid"]).stdout, sh("secret-tool search --all connection-uuid %s 2>&1" % P["Kept"]["uuid"]).stdout.replace("right word", "***"))
down("Kept")
a, q, e = up("Kept")
check("the next time nothing is asked", a is not None and not q, (a, q, e))
down("Kept")
a, q, e = up("Wrong")
check("a wrong password NetworkManager holds: it ends, with no reason to tell", a is None and not q and e and e.get("reason") in ("unknown", "no-secrets"), (a, q, e))
a, q, e = up("Asks", [None])
check("put away: it ends as the user's own doing", a is None and e and e["reason"] == "user", (a, q, e))
a, q, e = up("Silent")
check("a server that is not there: a reason, and no password blamed", a is None and e and not e.get("gave") and e["reason"] == "timeout", (a, q, e))
if "wgt" in P:
    a, q, e = up("wgt")
    check("WireGuard: up, on a device of its own, all traffic", a and a["type"] == "wireguard" and a["devices"] == ["wgt"] and P["wgt"]["vpn"] == {"kind": "wireguard", "full": True}, (a, q, e, P["wgt"]))
    print("  info WireGuard's default route flag: %s" % (a or {}).get("default4"), flush=True)
    down("wgt")
else:
    print("  info WireGuard not tried: the kernel has not loaded it", flush=True)
# from one that carries all traffic to another, as the shell asks it: down and up in one breath
a, q, e = up("Saved")
h.call("deactivate", uuid=P["Saved"]["uuid"])
a, q, e = up("Kept")
act = [o for o in h.lines if o["t"] == "active"][-1]["v"]
check("from one straight to another: the new one is up with the default route, the old one gone", a and a["default4"] and not any(x["uuid"] == P["Saved"]["uuid"] for x in act), (a, q, e))
down("Kept")
sh("nmcli con down base")
time.sleep(0.5)
a, q, e = up("Saved")
check("without a network under it: refused with NetworkManager's words", a is None and e and (e.get("error") or e.get("reason")), (a, q, e))
print("  info %s" % (e,), flush=True)
check("no line but a question's answer ever held a password", not any("right word" in json.dumps(o) for o in h.lines), "")
bad = [o for o in h.lines if o["t"] == "log"]
check("the helper logged nothing", not bad, bad)
print("AERIAL_VPN_REAL RESULT %s" % ("PASS" if not FAILS else "FAIL (%s)" % "; ".join(FAILS)), flush=True)
