#!/usr/bin/env python3
"""The REAL tools/aerial/lares-netwatch in a FAKE WORLD. Run by tools/dev/netwatch_tool_probe.sh (never by hand). Env: W, TREE, ROOT.

The world: tools/aerial/fake_nm.py (a private bus with a fake NetworkManager whose gateway is 127.0.0.1 and whose DNS is 127.0.0.2), a UDP DNS
stub for the router (127.0.0.2) and two public resolvers (127.0.0.3 / .4) that answer, time out or SERVFAIL by script, TCP listeners on the
public ones, an HTTP stub for the connectivity page, stub `ping` and `iw`. Periods are scaled (NETWATCH_TEST_SCALE 0.1). Prints `  ok <check>` /
`  FAIL <check>: <why>` and, last, `NETWATCH_TOOL RESULT PASS|FAIL`."""
import os, sys, json, time, threading, subprocess, socket, struct, http.server, signal, collections

W, TREE, ROOT = os.environ["W"], os.environ["TREE"], os.environ["ROOT"]
TOOL = os.path.join(TREE, "tools", "aerial", "lares-netwatch")
FAKE = os.path.join(ROOT, "tools", "aerial", "fake_nm.py")
STUB = os.environ["NETWATCH_STUB_DIR"]
FAILS = []
RUNS = os.path.join(W, "home", "state", "lares", "aerial", "netwatch")
RT = os.path.join(W, "lares")
SCALE = "0.1"
LAST = {}


def check(name, ok, why=""):
    if ok:
        print("  ok " + name, flush=True)
    else:
        FAILS.append(name)
        print("  FAIL %s%s" % (name, (": " + str(why)) if why else ""), flush=True)
    return ok


# ---- the stubs ----------------------------------------------------------------------------------------------------------------------
class Dns:
    """One UDP server per address; mode[ip] = ok | timeout | servfail. Every query name is logged."""
    FIXED = "www.wikipedia.org"

    def __init__(self, ips, port):
        self.mode = {ip: "ok" for ip in ips}
        self.names = collections.defaultdict(list)
        self.socks = []
        for ip in ips:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.bind((ip, port))
            self.socks.append((ip, s))
            threading.Thread(target=self.serve, args=(ip, s), daemon=True).start()

    def serve(self, ip, s):
        while True:
            try:
                data, addr = s.recvfrom(512)
            except OSError:
                return
            qid = data[:2]
            i, parts = 12, []
            while data[i]:
                parts.append(data[i + 1:i + 1 + data[i]].decode())
                i += 1 + data[i]
            name = ".".join(parts)
            self.names[ip].append(name)
            m = self.mode[ip]
            if m == "timeout":
                continue
            q = data[12:i + 5]
            if m == "servfail":
                s.sendto(qid + struct.pack(">HHHHH", 0x8182, 1, 0, 0, 0) + q, addr)
            elif name == self.FIXED:
                s.sendto(qid + struct.pack(">HHHHH", 0x8180, 1, 1, 0, 0) + q + b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + bytes([192, 0, 2, 7]), addr)
            else:
                s.sendto(qid + struct.pack(">HHHHH", 0x8183, 1, 0, 0, 0) + q, addr)    # NXDOMAIN: an answer


class Tcp:
    """Listeners on the public addresses; up(False) closes them (connection refused, at once)."""
    def __init__(self, ips, port):
        self.ips, self.port, self.socks = ips, port, {}
        self.up(True)

    def up(self, on):
        for ip in self.ips:
            if on and ip not in self.socks:
                s = socket.socket()
                s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                s.bind((ip, self.port))
                s.listen(8)
                self.socks[ip] = s
                threading.Thread(target=self.acc, args=(s,), daemon=True).start()
            elif not on and ip in self.socks:
                self.socks.pop(ip).close()

    def acc(self, s):
        while True:
            try:
                c, _ = s.accept()
                c.close()
            except OSError:
                return


class Http(http.server.BaseHTTPRequestHandler):
    mode = {"check": "online"}

    def log_message(self, *a):
        pass

    def do_GET(self):
        ok = Http.mode["check"] == "online"
        body = b"NetworkManager is online\n" if ok else b"nope"
        self.send_response(200 if ok else 500)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class Fake:
    def __init__(self):
        scen = json.load(open(os.path.join(ROOT, "modules", "aerial", "data", "fixtures", "scenario.json")))
        scen["ip"] = {"address": "192.0.2.30", "prefix": 24, "gateway": "127.0.0.1", "dns": ["127.0.0.2"]}
        sp = os.path.join(W, "scen.json")
        json.dump(scen, open(sp, "w"))
        self.dir = os.path.join(W, "fk")
        self.proc = subprocess.Popen([sys.executable, "-I", FAKE, "serve", "--dir", self.dir, "--scenario", sp], stdout=subprocess.PIPE,
                                     stderr=open(os.path.join(W, "fake.err"), "w"), text=True, start_new_session=True, env=dict(os.environ, FAKE_NM_PROBE=W))
        line = self.proc.stdout.readline()
        if not line.startswith("READY "):
            raise SystemExit("the fake NetworkManager did not start: %r" % line)
        self.addr = line.split(" ", 1)[1].strip()

    def ctl(self, **msg):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(30)
        s.connect(os.path.join(self.dir, "ctl.sock"))
        s.sendall(json.dumps(msg).encode() + b"\n")
        buf = b""
        while b"\n" not in buf:
            x = s.recv(65536)
            if not x:
                break
            buf += x
        s.close()
        return json.loads(buf.decode())

    def stop(self):
        try:
            self.ctl(op="quit")
            self.proc.wait(5)
        except Exception:
            os.killpg(self.proc.pid, signal.SIGKILL)


# ---- driving the tool ---------------------------------------------------------------------------------------------------------------
def env(**kw):
    e = dict(os.environ, NETWATCH_TEST_SCALE=SCALE, NETWATCH_TEST_BUS=ENV["bus"], NETWATCH_TEST_PORTS="dns=%d,tcp=%d" % (ENV["dns"], ENV["tcp"]),
             NETWATCH_TEST_SYSDNS="127.0.0.2", NETWATCH_TEST_WIRELESS=os.path.join(W, "wireless"), HYPRLAND_INSTANCE_SIGNATURE="probe-sig")
    e.update(kw)
    return e


def tool(*args, **kw):
    return subprocess.run([sys.executable, "-I", TOOL] + list(args), capture_output=True, text=True, env=env(**kw), timeout=60)


def wireless(sig):
    open(os.path.join(W, "wireless"), "w").write(
        "Inter-| sta-|   Quality        |   Discarded packets               | Missing\n face | tus | link level noise |  nwid  crypt   frag  retry   misc | beacon\n"
        "wlp47s0: 0000   70.  %d.  -256        0      0      0      0      0        0\n" % sig)


def records(path):
    return [json.loads(l) for l in open(path)]


def wait_idle(timeout=30):
    end = time.time() + timeout
    while time.time() < end:
        if json.loads(tool("status").stdout)["state"] != "running":
            return True
        time.sleep(0.1)
    return False


def reset():
    open(os.path.join(STUB, "ping.log"), "w").close()
    for n in ("ping.mode", "ping.lose", "ping.slow"):
        try:
            os.unlink(os.path.join(STUB, n))
        except OSError:
            pass
    for ip in DNS.mode:
        DNS.mode[ip] = "ok"
    TCP.up(True)
    Http.mode["check"] = "online"
    wireless(-58)
    DNS.names.clear()


def run_scenario(name, secs, script, **kw):
    """start --for <secs>s, play script [(t, fn)], wait for the end; returns (records, summary)."""
    reset()
    r = tool("start", "--for", "%ds" % secs, **kw)
    if not check("%s: the watch starts" % name, r.returncode == 0, (r.stdout, r.stderr)):
        return [], None
    out = json.loads(r.stdout)
    LAST["path"] = out["runFile"]
    t0 = time.time()
    for t, fn in script:
        time.sleep(max(0, t0 + t - time.time()))
        fn()
    check("%s: the watch ends by itself" % name, wait_idle(secs + 20))
    recs = records(out["runFile"])
    summ = next((x for x in recs if x["t"] == "summary"), None)
    check("%s: the run ends with a summary" % name, summ is not None, recs[-1] if recs else "empty")
    return recs, summ


def faults(recs, layer=None):
    return [x for x in recs if x["t"] == "fault" and not x.get("open") and (layer is None or x["l"] == layer)]


def set_dns(ip, mode):
    return lambda: DNS.mode.__setitem__(ip, mode)


def set_file(n, v):
    def f():
        open(os.path.join(STUB, n), "w").write(v)
    return f


def both(*fns):
    return lambda: [f() for f in fns]


def world_pings():
    """Pids of this world's processes (found through /proc/<pid>/environ) whose command line is a ping."""
    out = []
    for p in os.listdir("/proc"):
        try:
            if p.isdigit() and ("NETWATCH_PROBE=" + W).encode() in open("/proc/%s/environ" % p, "rb").read() and any(a.endswith(b"ping") or a.endswith(b"/ping") for a in open("/proc/%s/cmdline" % p, "rb").read().split(b"\0")[:4]):
                out.append(p)
        except OSError:
            pass
    return out


def main():
    global ENV, DNS, TCP
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Http)
    srv.daemon_threads = True
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    s = socket.socket()
    s.bind(("127.0.0.2", 0))
    port = s.getsockname()[1]
    s.close()
    fake = Fake()
    ENV = {"bus": fake.addr, "dns": port, "tcp": port}
    DNS = Dns(["127.0.0.2", "127.0.0.3", "127.0.0.4"], port)
    TCP = Tcp(["127.0.0.3", "127.0.0.4"], port)
    cfgdir = os.path.join(W, "home", "config", "quickshell", "config")
    os.makedirs(cfgdir)
    open(os.path.join(cfgdir, "aerial.jsonc"), "w").write(
        '// test\n{ "portalCheckUrl": "http://127.0.0.1:%d/nm-check.txt",\n  "watch": { "publicResolvers": ["127.0.0.3", "127.0.0.4"], "thresholds": { "gatewayMs": 100, "dnsMs": 150, "tcpMs": 150 } } }\n' % srv.server_address[1])
    try:
        scenarios()
    finally:
        fake.stop()
        srv.shutdown()
    print("NETWATCH_TOOL RESULT %s" % ("PASS" if not FAILS else "FAIL (%d: %s)" % (len(FAILS), "; ".join(FAILS[:4]))), flush=True)
    return 0 if not FAILS else 1


def scenarios():
    # 1. clean
    recs, summ = run_scenario("clean", 8, [])
    if summ:
        h = recs[0]
        check("clean: the verdict is clean", summ["verdict"]["verdict"] == "clean", summ["verdict"])
        check("clean: no fault line", not [x for x in recs if x["t"] == "fault"], [x for x in recs if x["t"] == "fault"][:2])
        check("clean: every layer was sampled", all(summ["layers"][l]["n"] > 3 for l in ("link", "gateway", "rdns", "pdns", "net")), summ["layers"])
        check("clean: the header names the world", h["t"] == "header" and h["iface"] == "wlp47s0" and h["gateway"] == "127.0.0.1" and h["routerDns"] == ["127.0.0.2"]
              and h["publicDns"] == ["127.0.0.3", "127.0.0.4"] and h["vpn"] is False, h)
        check("clean: the run file is private (0600)", oct(os.stat(LAST["path"]).st_mode & 0o777) == "0o600", LAST)
        pings = open(os.path.join(STUB, "ping.log")).read().splitlines()
        check("gateway: ONE long-lived ping child, no fork per look", len(pings) == 1, "%d ping starts in 8 s: %s" % (len(pings), pings[:3]))
        names = [n for ns in DNS.names.values() for n in ns if n.endswith(".example.com")]
        check("dns: every probe's label is new (the system path busts caches)", len(names) > 10 and len(set(names)) == len(names),
              "%d names, %d distinct" % (len(names), len(set(names))))
        check("dns: the fixed popular name is asked too", any(n == Dns.FIXED for ns in DNS.names.values() for n in ns))
        check("dns: the system path and the router's own resolver are asked", len(DNS.names["127.0.0.2"]) > 2 * len(DNS.names["127.0.0.3"]) * 0.9)
        check("link: the signal is in the link samples", any(x.get("l") == "link" and x.get("v") == -58 for x in recs))
        check("link: iw's retries and bitrate ride on a link sample", any(x.get("l") == "link" and x.get("p", {}).get("tx") for x in recs))
        check("no address of the world in a sample line", not any("127.0.0" in json.dumps(x) for x in recs if x["t"] == "s"))
    # 2. router DNS dies
    recs, summ = run_scenario("routerdns", 11, [(2, set_dns("127.0.0.2", "timeout")), (6.5, set_dns("127.0.0.2", "ok"))])
    if summ:
        check("routerdns: the verdict is routerdns", summ["verdict"]["verdict"] == "routerdns", summ["verdict"])
        f = faults(recs, "rdns")
        check("routerdns: one rdns fault, about the outage", len(f) == 1 and 2500 < f[0]["durMs"] < 8000, f)
        check("routerdns: no fault on the layers that were fine", not faults(recs, "pdns") and not faults(recs, "gateway") and not faults(recs, "net"), faults(recs))
    # 3. servfail counts as a failure
    recs, summ = run_scenario("servfail", 10, [(1.5, set_dns("127.0.0.2", "servfail")), (6, set_dns("127.0.0.2", "ok"))])
    if summ:
        check("servfail: a SERVFAIL is a fault", len(faults(recs, "rdns")) == 1 and summ["verdict"]["verdict"] == "routerdns", summ["verdict"])
    # 4. gateway loss
    recs, summ = run_scenario("router", 9, [(1.5, set_file("ping.mode", "loss")), (5, set_file("ping.mode", "ok"))])
    if summ:
        check("router: the verdict is router", summ["verdict"]["verdict"] == "router", summ["verdict"])
        check("router: a gateway fault", len(faults(recs, "gateway")) == 1, faults(recs))
    # 5. everything beyond the router dead
    dead = both(set_dns("127.0.0.2", "timeout"), set_dns("127.0.0.3", "timeout"), set_dns("127.0.0.4", "timeout"), lambda: TCP.up(False),
                lambda: Http.mode.__setitem__("check", "down"))
    heal = both(set_dns("127.0.0.2", "ok"), set_dns("127.0.0.3", "ok"), set_dns("127.0.0.4", "ok"), lambda: TCP.up(True),
                lambda: Http.mode.__setitem__("check", "online"))
    recs, summ = run_scenario("isp", 13, [(1.5, dead), (7, heal)])
    if summ:
        check("isp: the verdict is isp", summ["verdict"]["verdict"] == "isp", summ["verdict"])
        check("isp: dns and net faults, the gateway fine", faults(recs, "net") and faults(recs, "rdns") and not faults(recs, "gateway"), faults(recs))
    # 6. weak signal
    recs, summ = run_scenario("wifi", 9, [(1.5, lambda: wireless(-82)), (5, lambda: wireless(-60))])
    if summ:
        check("wifi: a weak signal is a link fault and the verdict wifi", summ["verdict"]["verdict"] == "wifi" and faults(recs, "link"), summ["verdict"])
    # 7. one bad sample opens nothing; three in a row do
    recs, summ = run_scenario("hysteresis", 8, [(1.5, set_file("ping.lose", "1")), (4, set_file("ping.lose", "4"))])
    if summ:
        f = faults(recs, "gateway")
        check("one bad sample opens no fault", len(f) == 1, "%d gateway faults (one lost echo, then four)" % len(f))
    # 8. stop mid-run
    reset()
    r = tool("start", "--for", "1h")
    ok = r.returncode == 0
    out = json.loads(r.stdout) if ok else {}
    time.sleep(2.5)
    st = json.loads(tool("status").stdout)
    check("status: running, with the record's fields", st["state"] == "running" and st["pid"] == out.get("pid") and st["startMs"] > 0 and st["runFile"] == out.get("runFile")
          and st["endMs"] > st["startMs"] and st["session"] == "probe-sig", st)
    r2 = tool("start", "--for", "15m")
    check("a second start is refused, with a clear message", r2.returncode != 0 and "already running" in r2.stderr, (r2.returncode, r2.stderr))
    r3 = tool("stop")
    check("stop ends the watch", r3.returncode == 0 and json.loads(r3.stdout)["state"] == "done", (r3.stdout, r3.stderr))
    if ok:
        recs = records(out["runFile"])
        summ = next((x for x in recs if x["t"] == "summary"), None)
        check("stop mid-run writes a summary (reason stopped)", summ is not None and summ["reason"] == "stopped" and summ["durationMs"] < 20000, summ and summ["reason"])
        rep = tool("report")
        check("report prints the verdict", rep.returncode == 0 and "Verdict:" in rep.stdout, (rep.stdout, rep.stderr))
        check("no ping child outlives the watch", not world_pings(), world_pings())
    check("stop with nothing running says so and exits nonzero", tool("stop").returncode != 0)
    # 9. the 24 h cap (shortened)
    reset()
    r = tool("start", "--for", "48h", NETWATCH_TEST_CAP_S="3")
    check("the cap: a longer ask is clipped and says so", r.returncode == 0 and "capped" in r.stdout, r.stdout)
    check("the cap: the watch ends by itself", wait_idle(15))
    if r.returncode == 0:
        summ = next((x for x in records(json.loads(r.stdout)["runFile"]) if x["t"] == "summary"), None)
        check("the cap: ends within the cap, reason done", summ is not None and 2500 < summ["durationMs"] < 8000, summ and summ["durationMs"])
    reset()
    r = tool("start", "--for", "0", NETWATCH_TEST_CAP_S="3")
    check("until stopped (0) has no end shown and still ends at the cap", r.returncode == 0 and json.loads(r.stdout)["endMs"] == 0 and wait_idle(15), r.stdout)
    if r.returncode == 0:
        summ = next((x for x in records(json.loads(r.stdout)["runFile"]) if x["t"] == "summary"), None)
        check("until stopped: the cap's reason is cap", summ is not None and summ["reason"] == "cap", summ and summ["reason"])
    # 10. a record whose pid is dead
    p = subprocess.Popen(["true"])
    p.wait()
    os.makedirs(RT, exist_ok=True)
    json.dump({"pid": p.pid, "startMs": 1000, "endMs": 0, "runFile": os.path.join(W, "nope.jsonl"), "done": False, "session": "old"}, open(os.path.join(RT, "netwatch.json"), "w"))
    st = json.loads(tool("status").stdout)
    check("a record with a dead pid is read as stale (a watch that died), never running", st["state"] == "done" and st.get("crashed"), st)
    json.dump({"pid": os.getpid(), "startMs": 1000, "endMs": 0, "runFile": "x", "done": False, "session": "old"}, open(os.path.join(RT, "netwatch.json"), "w"))
    check("a live pid that is not a watch is not running either (pid reuse)", json.loads(tool("status").stdout)["state"] == "done")
    old = os.path.join(RUNS, "20200101T000000Z.jsonl")
    open(old, "w").write("{}\n")
    os.utime(old, (time.time() - 40 * 86400,) * 2)
    r = tool("start", "--for", "3s")
    check("a stale record does not stop a new start", r.returncode == 0, r.stderr)
    wait_idle(15)
    check("runs older than keepDays are swept at a start", not os.path.exists(old))


if __name__ == "__main__":
    sys.exit(main())
