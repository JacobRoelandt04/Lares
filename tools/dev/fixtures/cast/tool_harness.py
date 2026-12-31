#!/usr/bin/env python3
"""The checks of tools/dev/cast_tool_probe.sh: the REAL lares-cast (with the real ffmpeg) in worlds of its own: a private bus with fake_air.py's Wi-Fi
and TV, stub iw / ip / journalctl / systemctl / pactl and a synthetic recorder. Never the machine's NetworkManager, sound server, outputs or TV.

  tool_harness.py            every case, side by side: `CT ok|FAIL <case>: <check>`, then `CT RESULT PASS|FAIL`
  tool_harness.py ARM...     each fault (ARMS) in a copy of tools/panorama: the case it names must fail on the check it names ("all": every one)
  CASE=<name>                one case, its worlds kept and named"""
import concurrent.futures as cf
import json
import os
import random
import re
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.realpath(__file__))
REPO = os.path.realpath(HERE + "/../../../..")
KEEP = bool(os.environ.get("CASE"))


def ports():
    """Four ports of this machine that no other world has, in this run or another: (the first, what holds them until it is closed)."""
    while True:
        port, hold = random.randrange(20000, 32700, 4), socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
        try:
            hold.bind("\0lares-cast-probe-%d" % port)
            with socket.socket() as t, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as u:
                t.bind(("", port))
                u.bind(("127.0.0.1", port + 2))
            return port, hold
        except OSError:
            hold.close()


class World:
    def __init__(self, tooldir, **files):
        self.w = tempfile.mkdtemp(prefix="lrc.")
        for d in ("run", "state", "tmp", "net/wlan0/device", "drv/iwlwifi", "drv/ath11k"):
            os.makedirs(self.w + "/" + d)
        card = files.pop("card", "iwlwifi")
        os.symlink("%s/drv/%s" % (self.w, card), self.w + "/net/wlan0/device/driver")
        connects = files.pop("connects", 1)
        self.write("klog", "iwlwifi 0000:2f:00.0: Detected Intel(R) Wi-Fi 6E AX210 160MHz\n" + "wlan0: associated\n" * connects)
        self.write("sta", "02:ae:00:00:0a:02 %f" % (time.time() - 5))
        for k, v in files.items():
            self.write(k.replace("__", "."), v)
        port, self.hold = ports()
        self.env = {"PATH": HERE + ":/usr/bin:/bin", "HOME": self.w, "TMPDIR": self.w + "/tmp", "CAST_WORLD": self.w, "LANG": "C", "XDG_RUNTIME_DIR": self.w + "/run",
                    "XDG_STATE_HOME": self.w + "/state", "LARES_CAST_SYSNET": self.w + "/net", "LARES_CAST_PORT": str(port), "LARES_CAST_SOURCE_PORT": str(port + 2),
                    "LARES_CAST_FIND": "2", "LARES_CAST_PAIR": "2", "LARES_CAST_TALK": "2.5", "LARES_CAST_DISPLAY": "2", "LARES_CAST_PICTURE": "3", "LARES_CAST_BEAT": "0.3",
                    "LARES_CAST_LINK_GRACE": "0.4", "LARES_CAST_STALL": "2.5", "LARES_CAST_REARM": "60", "LARES_CAST_REST": "1.2"}
        self.env["LARES_CAST_RECORDER"] = HERE + "/cast-capture"
        self.tool = tooldir + "/lares-cast"
        self.p, self.evs, self.buf, self.t0 = None, [], b"", time.monotonic()
        self.air = subprocess.Popen(["setpriv", "--pdeathsig", "TERM", sys.executable, HERE + "/fake_air.py", self.w], env=self.env, stderr=open(self.w + "/air.err", "w"))
        end = time.monotonic() + 6
        while not os.path.exists(self.w + "/bus"):
            if time.monotonic() > end or self.air.poll() is not None:
                raise RuntimeError("the fake air did not come up: " + self.read("air.err")[-300:])
            time.sleep(0.02)
        self.env["DBUS_SYSTEM_BUS_ADDRESS"] = self.read("bus")

    def write(self, name, text):
        with open(self.w + "/" + name, "w") as f:
            f.write(text)

    def read(self, name):
        try:
            return open(self.w + "/" + name, errors="replace").read()
        except OSError:
            return ""

    def start(self, *args, late=False, **env):
        where = ["--stand-in", "eDP-1"] if late else ["--monitor", "eDP-1"]
        size = [] if "--res" in args else ["--res", "1280x720", "--fps", "24"]          # a case that is not about the picture has a light one
        return self.run(["start", "--device", "wfd:02:AE:00:00:0A:01"] + where + size + (list(args) or ["--no-audio"]), **env)

    def run(self, args, shared=False, **env):
        e = dict(self.env)
        e.update({"LARES_CAST_" + k: str(v) for k, v in env.items()})
        self.t0 = time.monotonic()
        if shared and args[0] == "start":
            args = ["start", self.tool, "Test TV", *args[1:]]
        self.p = subprocess.Popen([sys.executable, self.tool + ("-session" if shared else "")] + args, env=e, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open(self.w + "/tool.err", "w"), bufsize=0)
        return self

    def until(self, pred, seconds=15):
        """Read events until pred(self) holds; False when it never did."""
        end = time.monotonic() + seconds
        while True:
            if pred(self):
                return True
            left = end - time.monotonic()
            if left <= 0:
                return False
            if select.select([self.p.stdout], [], [], min(0.1, left))[0]:
                d = os.read(self.p.stdout.fileno(), 65536)
                if not d:
                    return bool(pred(self))
                *lines, self.buf = (self.buf + d).split(b"\n")
                self.evs += [json.loads(x) for x in lines if x.strip()]

    def order(self, **words):
        try:
            self.p.stdin.write((json.dumps(words) + "\n").encode())
        except BrokenPipeError:                      # it has ended: what the case looks at next says so
            pass

    def stop(self, sig=signal.SIGTERM):
        self.p.send_signal(sig)
        return self.done()

    def done(self, seconds=25):
        """To the tool's end: its exit status, None when it hangs."""
        self.until(lambda w: False if w.p.poll() is None else not select.select([w.p.stdout], [], [], 0)[0] or w.last("ended"), seconds)
        try:
            rc = self.p.wait(3)
        except subprocess.TimeoutExpired:
            self.p.kill()
            rc = None
        self.took = time.monotonic() - self.t0
        return rc

    # ---- what came
    def of(self, event):
        return [e for e in self.evs if e["event"] == event]

    def last(self, event):
        got = self.of(event)
        return got[-1] if got else {}

    def states(self):
        return [e["state"] for e in self.of("state")]

    def steps(self):
        return [e["step"] for e in self.of("step")]

    def streams(self, n=1):
        return self.states().count("streaming") >= n and len(self.of("stats")) >= 2

    def pairings(self):
        return re.findall(r" pair (\d+) (\w+) (.*)", self.read("air.log"))

    def shown(self):
        return [x.split()[1] for x in self.read("rec.log").splitlines()]

    def running(self):
        """{pid: name} of this world's programs that still run, the fake air's own aside."""
        out = {}
        for pid in filter(str.isdigit, os.listdir("/proc")):
            try:
                if int(pid) not in (self.air.pid, os.getpid()) and ("CAST_WORLD=" + self.w).encode() in open("/proc/%s/environ" % pid, "rb").read():
                    name = open("/proc/%s/cmdline" % pid, "rb").read().replace(b"\0", b" ").decode()
                    if name and "dbus-daemon" not in name and "fake_air" not in name:
                        out[int(pid)] = name[:60]
            except (OSError, ValueError):
                pass
        return out

    def left(self):
        """What a cast may leave behind."""
        return list(self.running().values()) + os.listdir(self.w + "/tmp") + [n for n in os.listdir(self.w + "/net") if n.startswith("p2p")]

    def clean(self):
        """Nothing left, the lock off, the group intent as it was."""
        end = time.monotonic() + 2
        while self.left() and time.monotonic() < end:
            time.sleep(0.05)
        intent = re.findall(r"config \{'GOIntent': (\d+)", self.read("air.log"))
        return self.left() or (["the lock is on"] if self.read("lock") else []) or (["the intent is " + intent[-1]] if intent and intent[-1] != "7" else [])

    def close(self):
        for p in (self.p, self.air):
            if p is not None and p.poll() is None:
                p.kill()
                p.wait()
        self.hold.close()
        for pid in self.running():                       # an armed copy's
            os.kill(pid, signal.SIGKILL)
        if KEEP:
            print("    world " + self.w)
        else:
            shutil.rmtree(self.w, ignore_errors=True)


CASES = {}


def case(f):
    CASES[f.__name__] = f
    return f


def failed(c, w, reason, most, pairs, words=""):
    """The common end: this reason, in this time, after so many pairings, nothing left."""
    rc, f = w.done(), w.last("failed")
    c("ends as %s" % reason, rc == 1 and f.get("reason") == reason and words in f.get("detail", "") and w.evs[-1] == {"event": "ended", "code": 1}, (rc, f, w.evs[-3:]))
    c("in time", w.took < most, w.took)
    c("after %d pairings" % pairs, len(w.pairings()) == pairs, w.pairings())
    c("nothing is left", not w.clean(), w.clean())


# ---------------------------------------------------------------------------------------------------------------- the cases
@case
def whole(c, new):
    """A cast from the click to Stop, its display made late."""
    w = new().start("--no-audio", "--res", "1920x1080", "--fps", "30", "--bitrate", "4M", late=True)
    c("the display is asked for once the TV has set up, not before", w.until(lambda w: w.of("want-output")) and w.steps() == ["trial", "card", "find", "pair", "dialogue", "display"], w.evs)
    c("until then only the stand-in was looked at", w.shown() == ["eDP-1"], w.shown())
    w.order(output="LARES-CAST-1")
    c("the picture comes", w.until(lambda w: len(w.of("stats")) >= 12), w.evs[-5:])
    c("the states run in order, none twice", w.states() == ["scanning", "connecting", "negotiating", "streaming"], w.states())
    c("the mode is the TV's", w.last("mode") == {"event": "mode", "width": 1920, "height": 1080, "fps": 30,
      "choices": {"1920x1080": {"24": 20, "25": 20, "30": 20}, "1600x900": {"30": 20}, "1366x768": {"30": 20, "60": 20},
                  "1280x720": {"24": 20, "25": 20, "30": 20, "60": 20}, "960x540": {"30": 20}}}, w.last("mode"))
    c("the display that was named is shown", w.shown() == ["eDP-1", "LARES-CAST-1"], w.shown())
    # (a machine with other suites on it encodes slower for a while, and the figures say so)
    true = lambda s: (27 <= (s.get("fps") or 0) <= 33 and (s.get("kbps") or 0) > 100 and s.get("signalDbm") == -52 and s.get("rttMs") is not None)
    c("the figures are true", w.until(lambda w: any(true(s) for s in w.of("stats")), 20), w.last("stats"))
    p = w.pairings()
    c("one pairing, locked, bound to the program, the TV the owner", len(p) == 1 and "intent=0" in p[0][2] and "bind=dbus-client" in p[0][2] and "locked=02:ae:00:00:0a:02" in p[0][2], p)
    rc = w.stop()
    c("Stop is a clean end", rc == 0 and w.states()[-2:] == ["stopping", "ended"] and w.evs[-1] == {"event": "ended", "code": 0} and not w.of("failed"), (rc, w.evs[-4:]))
    c("the TV was told", "TEARDOWN" in w.read("air.log"), w.read("air.log")[-300:])
    c("nothing is left", not w.clean(), w.clean())
    x = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name,profile,width,height,r_frame_rate,id", "-of", "json", w.w + "/rtp.ts"], capture_output=True, text=True).stdout
    v = (json.loads(x or "{}").get("streams") or [{}])[0]
    c("what the TV got is H.264 baseline 1080p30 on the picture's packet id", (v.get("codec_name"), v.get("width"), v.get("height"), v.get("r_frame_rate"), v.get("id")) == ("h264", 1920, 1080, "30/1", "0x1011")
      and "Baseline" in v.get("profile", ""), v)
    c("the transcript has the cast", all(x in w.read("state/lares/cast/cast.log") for x in ("rtsp  -> SET_PARAMETER", "run   ", "average held", "lock on", "longest send gap")), w.read("state/lares/cast/cast.log")[-300:])
    return w


@case
def sound(c, new):
    w = new().start("--res", "1280x720", "--fps", "60")
    c("the picture comes", w.until(lambda w: len(w.of("stats")) >= 6), w.evs[-5:])
    w.stop()
    x = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name,height,sample_rate,channels,id", "-of", "json", w.w + "/rtp.ts"], capture_output=True, text=True).stdout
    s = {v.get("codec_name"): v for v in json.loads(x or "{}").get("streams") or []}
    c("the sound goes along: AAC, 48 kHz, two channels, on its packet id", (s.get("aac", {}).get("sample_rate"), s.get("aac", {}).get("channels"), s.get("aac", {}).get("id")) == ("48000", 2, "0x1100"), s)
    c("from the output's monitor", "-f pulse -i fake_sink.monitor" in w.read("ffmpeg.argv"), "")
    c("720p60 was agreed", w.last("mode").get("height") == 720 and w.last("mode").get("fps") == 60, w.last("mode"))


@case
def wide(c, new):
    w = new().start("--no-audio", "--res", "1366x768", "--fps", "60", "--bitrate", "20M")
    c("the fast VESA stream starts", w.until(lambda w: len(w.of("stats")) >= 5), w.evs[-5:])
    w.stop()
    x = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=width,height,r_frame_rate,level", "-of", "json", w.w + "/rtp.ts"], capture_output=True, text=True)
    v = (json.loads(x.stdout or "{}").get("streams") or [{}])[0]
    c("VESA 1366x768 at 60 fps on the wire and in the dialogue", v == {"width": 1366, "height": 768, "level": 42, "r_frame_rate": "60/1"}
      and "69 00 01 10 00000000 00002000 00000000" in w.read("state/lares/cast/cast.log") and "-maxrate 20000k" in w.read("ffmpeg.argv"), v)


@case
def notrial(c, new):
    w = new(rec__die="dead").start()
    failed(c, w, "capture", 4, 0)
    c("the Wi-Fi was not touched", "network" not in w.read("air.log") and w.steps() == ["trial"], w.read("air.log"))


@case
def deadatplay(c, new):
    """What broke on 2026-12-23: the encoder dies as the TV asks for the picture."""
    w = new(rec__die="ok,dead,ok").start()
    c("the encoder is started again on the same link", w.until(lambda w: w.streams()) and len(w.pairings()) == 1 and not w.of("retry"), (w.evs[-4:], w.pairings()))
    w.stop()
    w = new(rec__die="ok,dead").start()
    failed(c, w, "capture", 10, 1, "output eDP-1")


@case
def diesinstream(c, new):
    w = new(rec__die="ok,short,ok").start()
    c("an encoder that dies in the stream is started again on the same link", w.until(lambda w: len(w.shown()) == 3) and w.until(lambda w: w.last("stats").get("fps") and w.last("stats")["age"] >= 4)
      and len(w.pairings()) == 1 and w.last("stats").get("reconnects") == 0, (w.shown(), w.evs[-3:]))
    w.stop()


@case
def diesagain(c, new):
    w = new(rec__die="ok,short").start()
    failed(c, w, "capture", 16, 1)


@case
def dry(c, new):
    w = new(rec__die="ok,dry,ok").start(PICTURE=2)
    c("a recorder that gives nothing is started again", w.until(lambda w: w.streams()) and len(w.pairings()) == 1, w.evs[-4:])
    w.stop()


@case
def renews(c, new):
    w = new(connects=3, unit="1").start()
    c("a card that would crash is attached anew first: one pairing, no crash", w.until(lambda w: w.streams()) and [p[1] for p in w.pairings()] == ["ok"] and "renew" in w.read("air.log") and not w.of("retry"),
      (w.pairings(), w.evs[-4:]))
    w.stop()
    c("nothing is left", not w.clean(), w.clean())
    w = new(connects=1, unit="1").start()
    c("a clean card is left alone", w.until(lambda w: w.streams()) and "renew" not in w.read("air.log"), w.evs[-3:])
    w.stop()


@case
def crashcleans(c, new):
    w = new(connects=3).start()
    c("without the root step the crash cleans the card and the next pairing holds", w.until(lambda w: w.streams()) and [p[1] for p in w.pairings()] == ["crash", "ok"] and len(w.of("retry")) == 1, (w.pairings(), w.evs[-4:]))
    c("it goes on as soon as the Wi-Fi is back", time.monotonic() - w.t0 < 9, time.monotonic() - w.t0)
    w.stop()
    w = new(connects=3, unit="refuse", script="ok,noanswer,ok").start()
    c("a crash that was due is not counted as a try", w.until(lambda w: w.streams(), 20) and [p[1] for p in w.pairings()] == ["crash", "noanswer", "ok"], (w.pairings(), w.evs[-4:]))
    w.stop()


@case
def othercard(c, new):
    w = new(connects=5, card="ath11k", unit="1").start()
    c("another maker's card is never attached anew", w.until(lambda w: w.streams()) and "renew" not in w.read("air.log"), w.evs[-3:])
    w.stop()


@case
def crashes(c, new):
    failed(c, new(script="crash").start(), "card", 12, 2, "restarted")


@case
def refuses(c, new):
    failed(c, new(script="refuse").start(), "refused", 5, 1)


@case
def noanswer(c, new):
    failed(c, new(script="noanswer").start(), "activation", 10, 2, "did not answer")


@case
def silent(c, new):
    failed(c, new(script="silent").start(), "silent", 12, 2, "did not call")


@case
def mute(c, new):
    failed(c, new(script="mute").start(), "silent", 12, 2, "middle of the dialogue")


@case
def odd(c, new):
    failed(c, new(script="odd").start(), "dialogue", 6, 1, "406")


@case
def noplay(c, new):
    failed(c, new(script="noplay").start(TALK=1.5, PICTURE=0.5), "silent", 12, 2, "ask for the picture")


@case
def elsewhere(c, new):
    w = new(elsewhere="1").start()
    failed(c, w, "silent", 12, 2)
    c("a caller that is not on the direct link is not talked to", "heard" not in w.read("air.log"), w.read("air.log"))


@case
def notv(c, new):
    failed(c, new(peers="none").start(), "not-found", 6, 0)


@case
def nodisplay(c, new):
    failed(c, new().start(late=True), "display", 7, 1)


@case
def cap(c, new):
    w = new(script="noanswer").start(FIRST=2.5, PAIR=60)
    rc = w.done()
    c("the way to the picture ends whatever happens", rc == 1 and w.last("failed") and w.took < 6, (rc, w.took, w.evs[-3:]))


@case
def tvends(c, new):
    failed(c, new(script="teardown").start(), "peer-gone", 9, 1)


def lost(word):
    def f(c, new):
        w = new(script=word + ",ok", closing="2.5").start(REST=2.6)
        c("said lost, then paired again once", w.until(lambda w: w.streams(2) and len(w.pairings()) == 2, 18) and [e["event"] for e in w.evs if e["event"] in ("lost", "retry")] == ["lost", "retry"], (w.pairings(), w.evs[-4:]))
        w.until(lambda w: w.last("stats").get("reconnects") == 1, 4)
        c("the figures run over it", w.last("stats").get("reconnects") == 1, w.last("stats"))
        w.stop()
        c("nothing is left", not w.clean(), w.clean())
    return f


@case
def again(c, new):
    """What broke on 2026-12-23: another resolution is a new run right after the last one's link, and the TV was still closing that."""
    w = new(closing="4").start()
    w.until(lambda w: w.streams())
    c("the first cast waits for nothing", "rest  " not in w.read("state/lares/cast/cast.log"), "")
    w.stop()
    w.evs = []
    w.start("--no-audio", "--res", "1920x1080", "--fps", "30", REST=4.5)
    c("a cast right after another waits for the TV and pairs once", w.until(lambda w: w.streams()) and [p[1] for p in w.pairings()] == ["ok", "ok"] and w.last("mode").get("height") == 1080, (w.pairings(), w.evs[-3:]))
    w.stop()
    w.evs = []
    w.start(REST=4.5)
    w.until(lambda w: "card" in w.steps())
    at = time.monotonic()
    c("Stop is heard in the wait", w.stop() == 0 and time.monotonic() - at < 1 and len(w.pairings()) == 2, w.evs[-3:])


CASES["linkdies"], CASES["hangup"] = lost("linkdies"), lost("hangup")


@case
def linkdiestwice(c, new):
    failed(c, new(script="linkdies").start(), "link", 16, 2)


@case
def pauses(c, new):
    w = new(script="pause").start()
    c("the TV's pause stops the encoder and its play starts it again", w.until(lambda w: len(w.shown()) == 3) and w.until(lambda w: w.last("stats").get("age", 0) >= 4 and w.last("stats").get("fps")) and len(w.pairings()) == 1
      and "in the pause 0" in w.read("air.log"), (w.shown(), w.evs[-3:], re.findall("in the pause.*", w.read("air.log"))))
    w.stop()


@case
def orders(c, new):
    w = new().start("--no-audio", "--bitrate", "4M")
    w.until(lambda w: w.streams())
    w.order(output="LARES-CAST-1")
    c("another display is shown without another pairing", w.until(lambda w: w.shown()[-1:] == ["LARES-CAST-1"]), w.shown())
    w.order(bitrate="2M")
    c("another bitrate too", w.until(lambda w: "-b:v 2000k" in w.read("ffmpeg.argv")), "")
    n = len(w.of("stats"))
    c("the stream goes on", w.until(lambda w: len(w.of("stats")) > n + 3 and w.last("stats").get("fps")) and len(w.pairings()) == 1 and w.states().count("streaming") == 1, (w.evs[-3:], w.pairings()))
    c("one encoder's last frames are not the next one's too", max(s.get("fps") or 0 for s in w.of("stats")) < 36, [s.get("fps") for s in w.of("stats")])
    w.order(output="x; rm -rf y")
    w.p.stdin.write(b"not json\n[1]\n")
    w.p.stdin.close()
    n = len(w.of("stats"))
    c("nonsense and the end of stdin are no orders", w.until(lambda w: len(w.of("stats")) > n + 2) and w.shown()[-1] == "LARES-CAST-1", w.evs[-3:])
    c("and Stop still is", w.stop() == 0, "")


def stopat(step, **files):
    def f(c, new):
        w = new(**files).start(late=step == "display")
        there = (lambda w: w.streams()) if step == "stream" else (lambda w: step in w.steps())
        got = w.until(there)
        at = time.monotonic()
        rc = w.stop(signal.SIGINT if step == "find" else signal.SIGTERM)
        c("Stop is heard at once, a clean end", got and rc == 0 and time.monotonic() - at < 6 and w.evs[-1] == {"event": "ended", "code": 0} and not w.of("failed"), (got, rc, time.monotonic() - at, w.evs[-3:]))
        c("nothing is left", not w.clean(), w.clean())
    return f


for _s, _f in (("trial", {"rec__die": "dry"}), ("card", {"sta": ""}), ("find", {"peers": "none"}), ("pair", {"script": "noanswer"}), ("dialogue", {"script": "mute"}), ("display", {}), ("picture", {"script": "noplay"})):
    CASES["stop_" + _s] = stopat(_s, **_f)


@case
def handoff(c, new):
    w = new().start("--res", "1280x720", "--fps", "60", "--bitrate", "4M", "--no-audio", shared=True, HANDOFF=3)
    c("a managed stream comes up", w.until(lambda w: w.streams()), w.evs)
    w.order(output="LARES-CAST-1")
    c("the new output is on the wire", w.until(lambda w: w.shown()[-1:] == ["LARES-CAST-1"]), w.shown())
    sender = w.read("rec.log")
    w.p.kill()
    w.p.wait()
    w.evs, w.buf = [], b""
    w.run(["attach"], shared=True)
    c("a new shell gets the same stream and its figures", w.until(lambda w: w.streams(), 4) and
      w.last("resume").get("monitor") == "LARES-CAST-1" and w.last("resume").get("name") == "Test TV" and
      w.last("mode").get("fps") == 60 and len(w.pairings()) == 1 and w.read("rec.log") == sender, w.evs[:4])
    w.order(bitrate="6M")
    c("the new shell can change the bitrate", w.until(lambda w: "-maxrate 6000k" in w.read("ffmpeg.argv"), 5), w.shown())
    w.order(stop=True)
    c("an explicit Stop ends the session and leaves no cast", w.done() == 0 and w.last("ended").get("code") == 0 and not w.clean(), w.evs[-3:])


@case
def abandoned(c, new):
    w = new().start(shared=True, HANDOFF=0.5)
    c("a managed mirror comes up", w.until(lambda w: w.streams()), w.evs)
    w.p.kill()
    w.p.wait()
    c("a cast without a shell releases the link after grace", not w.clean(), w.left())


@case
def orphaned(c, new):
    w = new()
    w.write("hyprctl", '#!/bin/sh\necho "$@" > "$CAST_WORLD/sweep"\n')
    os.chmod(w.w + "/hyprctl", 0o700)
    w.env.update(PATH=w.w + ":" + w.env["PATH"], HYPRLAND_INSTANCE_SIGNATURE="fake-cast")
    assert shutil.which("hyprctl", path=w.env["PATH"]) == w.w + "/hyprctl"
    w.start(shared=True, HANDOFF=0.5)
    w.until(lambda w: w.streams())
    w.order(output="LARES-CAST-1")
    c("a virtual display is streaming", w.until(lambda w: w.shown()[-1:] == ["LARES-CAST-1"]), w.shown())
    w.p.kill()
    w.p.wait()
    c("an orphaned display goes back to the engine for removal", not w.clean() and
      w.read("sweep").strip() == 'eval panorama.cast_keep("[]")', w.read("sweep"))


@case
def killed(c, new):
    # A moving picture can quit on the broken pipe alone. Stall the real run after a good trial so
    # neither process is writing and only the death signal can release them.
    w = new(rec__die="ok,dry").start(PICTURE=30)
    c("the stalled recorder is up", w.until(lambda w: len(w.shown()) == 2), w.shown())
    w.p.kill()
    w.p.wait()
    end = time.monotonic() + 4
    mine = [1]
    while mine and time.monotonic() < end:
        mine = [x for x in w.left() if "ffmpeg" in x or "cast-capture" in x]
        time.sleep(0.1)
    c("a tool that is killed takes its recorder and encoder along", not mine, mine)


@case
def scans(c, new):
    w = new().run(["scan", "--seconds", "1"])
    w.p.wait(10)
    d = json.loads(w.p.stdout.read())
    c("the TV is told with its id, name and that it takes a picture", d == {"devices": [{"id": "wfd:02:AE:00:00:0A:01", "name": "[TV] Living Room OLED 65", "protocol": "wfd", "capable": True, "note": ""}]}, d)


@case
def packets(c, new):
    """Write one full and one short datagram, then a TS packet split across writes. No next frame to flush them."""
    code = """
import os, socket, struct, sys
sys.path.insert(0, sys.argv[1])
from wfd import rtp
def ear():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("127.0.0.1", 0))
    sock.settimeout(1)
    return sock
data, control = ear(), ear()
r, w = os.pipe()
tx = rtp.Output(os.fdopen(r, "rb"), rtp.Target(*data.getsockname(), "127.0.0.1", 0, control.getsockname()[1]))
tx.start()
buf = b"".join(bytes([n]) * 188 for n in range(10))
os.write(w, buf[:-100])
a, b = data.recv(2048), data.recv(2048)
os.write(w, buf[-100:])
d = data.recv(2048)
os.close(w)
tx.join(1)
assert not tx.is_alive() and not tx.error and tx.packets == 3
assert len(a) == 1328 and len(b) == 388 and len(d) == 200 and a[12:] + b[12:] + d[12:] == buf
first, second, last = [struct.unpack("!BBHII", p[:12]) for p in (a, b, d)]
assert first[:2] == (128, 33) and first[4] == second[4] == last[4]
assert (last[2] - first[2]) % 65536 == 2 and (last[3] - first[3]) % 2**32 < 90000
sr = control.recv(2048)
assert struct.unpack("!BBHI", sr[:8]) == (128, 200, 6, first[4])
assert struct.unpack("!III", sr[16:28]) == (first[3], 1, 1316)
assert len(sr) == 48 and sr[29] == 202
"""
    x = subprocess.run([sys.executable, "-B", "-c", code, os.path.dirname(new.tool)], capture_output=True, text=True, timeout=5)
    c("a short RTP datagram leaves now, even with a partial TS packet pending", x.returncode == 0, x.stderr[-400:])


@case
def pressure(c, new):
    """A keyframe fills a real datagram queue. Withhold reads briefly, then permanently."""
    code = """
import socket, sys, tempfile, time
from unittest.mock import patch
sys.path.insert(0, sys.argv[1])
from wfd import rtp
class Local(socket.socket):
    def bind(self, addr):
        self.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4096)
    def sendto(self, packet, addr):
        return super().sendto(packet, rx.getsockname())
burst = [bytes([i]) * (7 * rtp.TS) for i in range(32)]
for drain in (True, False):
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as rx, tempfile.TemporaryFile() as frames:
        rx.bind("")  # anonymous local destination, no network
        rx.settimeout(1)
        frames.write(b"".join(burst))
        frames.seek(0)
        tx = rtp.Output(frames, rtp.Target("127.0.0.1", 1, "127.0.0.1", 0, 0))
        with patch.object(socket, "socket", return_value=Local(socket.AF_UNIX, socket.SOCK_DGRAM)):
            tx.start()
            deadline = time.monotonic() + 1
            while not tx.packets and time.monotonic() < deadline:
                time.sleep(0.005)
            tx.join(0.05)
            assert 0 < tx.packets < len(burst) and tx.is_alive(), (tx.packets, tx.error)
            if drain:
                assert [rx.recv(2048)[12:] for _ in burst] == burst
            tx.join(1)
            assert not tx.is_alive() and bool(tx.error) == (not drain), (tx.packets, tx.error)
            if drain:
                assert tx.longest_gap_ns >= 45_000_000 and tx.gap_start_ns >= 0
"""
    x = subprocess.run([sys.executable, "-B", "-c", code, os.path.dirname(new.tool)], capture_output=True, text=True, timeout=5)
    c("a full send queue drains in order or times out", x.returncode == 0, x.stderr[-400:])


@case
def talk(c, new):
    """The dialogue alone: what each kind of sink is given."""
    code = """
import sys; sys.path.insert(0, sys.argv[1])
from wfd import rtsp as r
lg = r.modes_of("40 00 01 10 000194FF 155575DF 00000555 00 0000 0000 1F none none, 02 10 000194FF 155575DF 00000555 00 0000 0000 1F none none")
print(8 not in [m.bit for m in lg if m.family == 0], r.choose(lg, 1920, 1080, 60)[1:4], r.choose(lg, 1920, 1080, 30)[1:4], r.choose(lg, 1280, 720, 60)[1:4], r.choose(lg, 3840, 2160, 24)[1:4], r.choose([], 1, 1, 1))
print(r.modes_of(""), r.modes_of("00 00 02 10 00000080"), [m.bit for m in r.modes_of("00 00 03 10 00000080 x, 02 10 00000100")])
assert r.choices(r.modes_of("00 00 01 01 000001E0 0 0")) == {"1280x720": {"30": 14}}
assert r.choose(r.modes_of("00 00 01 10 00000180"), 1920, 1080, 60).fps == 60
for mode in lg:
    t = r.Dialogue(mode.width, mode.height, mode.fps, False, "", 0, 0)
    t.mode = mode
    assert r.modes_of(t.formats()) == [mode]
    if mode.family == 2:
        assert t.formats().startswith("42 00 01 02 00000000 00000000 00000100")
d = r.Dialogue(1920, 1080, 30, True, "10.0.0.1", 7236, 19002); d.start()
d.feed(b"RTSP/1.0 200 OK\\r\\nCSeq: 1\\r\\n\\r\\nOPTIONS * RTSP/1.0\\r\\nCSeq: 0\\r\\n\\r\\n")
b = b"wfd_audio_codecs: LPCM 00000003 00\\r\\nwfd_video_formats: 40 00 01 10 000194FF 0 0 00 0000 0000 1F none none\\r\\nwfd_client_rtp_ports: RTP/AVP/UDP;unicast 53000 0 mode=play\\r\\n"
d.feed(b"RTSP/1.0 200 OK\\r\\nCSeq: 2\\r\\nContent-Length: %d\\r\\n\\r\\n" % len(b) + b)
m4 = d.out[-1].decode(); print("38 00 01 04 00000080 00000000 00000000 00 0000 0000 00 none none" in m4, "wfd_audio_codecs: none" in m4)
d.keepalive(); n = len(d.out); s = d.out[-1].decode(); print("timeout" not in s, "Session: " in s)
d.feed(b"RTSP/1.0 454 Session Not Found\\r\\nCSeq: %d\\r\\n\\r\\n" % d.seq); d.keepalive(); print(len(d.out) == n, [e for e in d.events if e[0] == "error"])
d.feed(b"x" * 70000); print(d.events[-1])
"""
    x = subprocess.run([sys.executable, "-B", "-c", code, os.path.dirname(new.tool)], capture_output=True, text=True)
    want = ["True (1920, 1080, 30) (1920, 1080, 30) (1280, 720, 60) (1920, 1080, 24) None", "[] [] [7]", "True True", "True True", "True []", "('error', 'a message with no end')"]
    c("each sink gets a mode it takes, no sound it cannot play, and a refused M16 is not sent again", x.stdout.splitlines() == want, x.stdout + x.stderr[-400:])


@case
def figures(c, new):
    """The figures alone, on a clock of the case's own: two links of one cast, an encoder that cannot keep up, a TV with and one without an echo."""
    w = new()
    os.makedirs(w.w + "/net/p2p-wlan0-0/statistics")
    code = """
import os, sys, time; sys.path.insert(0, sys.argv[1])
from gi.repository import GLib
from wfd import figures as F
w, now, log = os.environ["CAST_WORLD"], [100.0], []
def pump(f):                    # until the radio's look and the echo of this beat are in
    end = time.monotonic() + 3
    while (f.iw or f.out) and f.tv != "192.0.2.1" and time.monotonic() < end: GLib.MainContext.default().iteration(False); time.sleep(0.005)
def beats(f, n, tx):
    out = []
    for i in range(1, n + 1):
        now[0] += 1; tx += 1000000
        open(w + "/net/p2p-wlan0-0/statistics/tx_bytes", "w").write(str(tx))
        f.on_block({"frame": str(30 * i), "drop_frames": str(i), "dup_frames": str(2 * i), "out_time_us": str(900000 * i)}, now[0])
        out.append(f.beat(now[0]))
        pump(f)
    return out
f = F.Figures("", log.append, lambda: now[0]); f.beat(now[0]) is None or print("early")
f.came_up(now[0]); a = beats(f, 12, 0); l = a[-1]
print("signalDbm" not in a[0], a[1]["signalDbm"], l["fps"], l["kbps"], l["behindMs"], l["dropped"], l["repeated"], l["age"], l["reconnects"])
print(len(open(w + "/iw.log").read().splitlines()), sum(x.startswith("stats {") for x in log))
f.went_down(now[0]); f.begin(); now[0] += 5; f.came_up(now[0]); f.tv = "127.0.0.1"; b = beats(f, 3, 0)
print(b[0]["fps"], b[0]["kbps"], b[0]["dropped"], b[-1]["dropped"], b[-1]["reconnects"], b[1]["rttMs"])
f.went_down(now[0]); print(f.summary()[:55])
class Deaf:
    sends = 0
    def send(self, d): Deaf.sends += 1
    def fileno(self): return -5
    def close(self): pass
g = F.Figures("", log.append, lambda: now[0]); g.came_up(now[0]); g.tv, g.sock = "192.0.2.1", Deaf(); e = beats(g, 14, 0)
print(Deaf.sends, g.deaf, "rttMs" in e[-1])
h = F.Figures(w + "/progress", log.append, lambda: now[0])
h.on_block({"frame": "29"}, now[0])
os.write(h.fd, b"frame=30\\nprogress=end\\n")
h.sender_ended(now[0])
h.read_progress(now[0])
h.on_block({"frame": "1"}, now[0])
print(h.total("frame"))
"""
    x = subprocess.run([sys.executable, "-B", "-c", code, os.path.dirname(new.tool)], capture_output=True, text=True, env={k: v for k, v in w.env.items() if k != "LARES_CAST_BEAT"})
    want = ["True -52 30.0 8000 1100 12 24 12 0", "3 1", "None None 13 15 1 0.0", "average held 15 s, reconnects 1, 30.0 fps, dropped 15, ", "10 True False"]
    c("the rates, the totals over a reconnect, how far behind, the radio now and then, a TV without an echo left alone", x.stdout.splitlines()[:-1] == want, x.stdout + x.stderr[-500:])
    c("the last progress block belongs to the old sender", x.stdout.splitlines()[-1:] == ["31"], x.stdout + x.stderr[-500:])
    os.unlink(w.w + "/net/p2p-wlan0-0/statistics/tx_bytes")


# ---------------------------------------------------------------------------------------------------------------- the faults
#        name           file                 what stands there                                       what stands there instead        case, its check
ARMS = {
    "nohandoff": ("lares-cast-session", "time.monotonic() - disconnected >= GRACE", "True", "handoff", "a new shell gets"),
    "abandoned": ("lares-cast-session", "time.monotonic() - disconnected >= GRACE", "False", "abandoned", "a cast without"),
    "nosweep": ("lares-cast-session", 'resume["monitor"].startswith("LARES-CAST-")', "False", "orphaned", "an orphaned display"),
    "wrongmask": ("wfd/rtsp.py", "masks[m.family] = 1 << m.bit", "masks[0] = 1 << m.bit", "talk", "each sink gets"),
    "rtpwait": ("wfd/rtp.py", "len(buf) // TS * TS", "len(buf) // (7 * TS) * (7 * TS)", "packets", "a short RTP datagram"),
    "rtpfull": ("wfd/rtp.py", "sock.settimeout(0.5)", "sock.setblocking(False)", "pressure", "a full send queue"),
    "rtpgap": ("wfd/rtp.py", "self.longest_gap_ns = sent - previous", "self.longest_gap_ns = 0", "pressure", "a full send queue"),
    "early": ("wfd/session.py", '        self.step("find")\n', '        self.say({"event": "want-output"})\n        self.step("find")\n', "whole", "the display is asked for once"),
    "nolock": ("wfd/session.py", "why = self.link.lock() if had else", 'why = "off" if had else', "whole", "one pairing, locked"),
    "lockstays": ("wfd/session.py", "self.link.unpair, self.link.unlock,", "self.link.unpair,", "whole", "nothing is left"),
    "rude": ("wfd/session.py", "            self.talk.end()\n", "            pass\n", "whole", "the TV was told"),
    "unbound": ("wfd/link.py", ', "bind-activation": GLib.Variant("s", "dbus-client")', "", "whole", "one pairing, locked"),
    "intent": ("wfd/link.py", "            if before is not None and self.intent is None:\n", "            if False:\n", "whole", "nothing is left"),
    "tmpstays": ("wfd/session.py", "lambda: shutil.rmtree(self.tmp, ignore_errors=True)", "lambda: None", "whole", "nothing is left"),
    "nosound": ("wfd/session.py", 'self.sound if self.talk.audio else ""', '""', "sound", "the sound goes along"),
    "blindtrial": ("wfd/session.py", '        if why:\n            raise Fail("capture", why)\n\n    def connect', "\n    def connect", "notrial", "after 0 pairings"),
    "oneencoder": ("wfd/session.py", "ENCODERS = 3", "ENCODERS = 1", "deadatplay", "the encoder is started again"),
    "nowatch": ("wfd/session.py", "elif self.sender.dead() or now - sent_at >= STALL_S:", "elif False:", "diesinstream", "an encoder that dies"),
    "forever": ("wfd/session.py", "                if restarts >= ENCODERS:", "                if False:", "diesagain", "ends as capture"),
    "nopicturewait": ("wfd/session.py", "else self.take(\"\") and None, PICTURE_S)", "else self.take(\"\") and None, 99)", "dry", "a recorder that gives nothing"),
    "norenew": ("wfd/session.py", "why = self.link.renew(self.most(BACK_S))", 'why = "off"', "renews", "a card that would crash"),
    "alwaysrenew": ("wfd/session.py", "self.due = had and self.link.clean() is False", "self.due = had", "renews", "a clean card is left alone"),
    "counted": ("wfd/session.py", "                self.free, self.freed = self.due and not self.freed, True ", "                self.free, self.freed = False, True ", "crashcleans", "a crash that was due"),
    "anycard": ("wfd/link.py", '!= "iwlwifi":', '== "none":', "othercard", "another maker's card"),
    "loops": ("wfd/session.py", "if not f.again or left <= 0:", "if not f.again:", "noanswer", "after 2 pairings"),
    "again": ("wfd/session.py", 'why, again="dropped" not in why)', "why, again=True)", "refuses", "after 1 pairings"),
    "patient": ("wfd/session.py", "        if not self.wait(lambda: self.take(\"setup\"), TALK_S):", "        if not self.wait(lambda: self.take(\"setup\"), 99):", "mute", "in time"),
    "anyone": ("wfd/session.py", "if self.tv or not self.link.on_group(local):", "if self.tv:", "elsewhere", "a caller that is not"),
    "waitdisplay": ("wfd/session.py", "(self.take(\"\") and None), DISPLAY_S):", "(self.take(\"\") and None), 99):", "nodisplay", "in time"),
    "nocap": ("wfd/session.py", "            seconds = min(seconds, left)\n", "", "cap", "the way to the picture"),
    "relink": ("wfd/session.py", 'raise Fail("peer-gone", "the TV ended the session")', 'raise Fail("peer-gone", "the TV ended the session", again=True)', "tvends", "after 1 pairings"),
    "nolost": ("wfd/session.py", '                    self.say({"event": "lost"})\n', "                    pass\n", "linkdies", "said lost"),
    "nolinkwatch": ("wfd/session.py", "if self.gone or (lone is not None and now - lone >= GRACE_S):", "if self.gone:", "linkdies", "said lost"),
    "deafpause": ("wfd/session.py", 'elif self.heard and self.take("pause"):', "elif False:", "pauses", "the TV's pause"),
    "deaforder": ("wfd/session.py", "self.output, self.changed = out, True", "self.output = out", "orders", "another display"),
    "deafstop": ("wfd/loop.py", "if self.stopping and not self.deaf:", "if False:", "stop_pair", "Stop is heard"),
    "untied": ("wfd/sender.py", 'tied = ["setpriv", "--pdeathsig", "KILL", "--"]', "tied = []", "killed", "a tool that is killed"),
    "loosesession": ("wfd/rtsp.py", 'headers=["Session: " + self.session])', 'headers=["Session: %s;timeout=30" % self.session])', "talk", "each sink gets"),
    "twice": ("wfd/figures.py", "while self.read_progress(now):", "while False:", "figures", "the last progress block"),
    "zerototals": ("wfd/figures.py", "            self.done[k] += self.run[k]\n", "", "figures", "the rates"),
    "nobehind": ("wfd/figures.py", "self.off = off if self.off is None else min(self.off, off)", "self.off = off", "figures", "the rates"),
    "allkeys": ("wfd/figures.py", "            if k in self.known:\n", "            if True:\n", "figures", "the rates"),
    "everybeat": ("wfd/figures.py", "IW_EVERY = 5 ", "IW_EVERY = 1 ", "figures", "the rates"),
    "echoforever": ("wfd/figures.py", 'if self.sum["asked"] >= ECHO_TRIES and self.sum["rtt_n"] == 0:', "if False:", "figures", "the rates"),
    "everyline": ("wfd/figures.py", "if self.beats % LOG_EVERY == 0:", "if True:", "figures", "the rates"),
    "norest": ("wfd/session.py", "rest = self.link.rest(REST_S)", "rest = 0", "again", "a cast right after another"),
    # Force the rounded timestamp into the future even when a busy test machine delays the retry.
    "rounded": ("wfd/link.py", "f.write(repr(time.time()))", 'f.write("%.0f" % (time.time() + 5))', "linkdies", "said lost"),
    "norestlost": ("wfd/session.py", "        if self.touched:\n", "        if self.touched and politely:\n", "linkdies", "said lost"),
    "m16again": ("wfd/rtsp.py", "                self.quiet = True\n", "                pass\n", "talk", "each sink gets"),
}


TOOK = {}


def play(name, tooldir):
    """One case: its lines."""
    out, worlds, t0 = [], [], time.monotonic()

    def c(what, ok, detail=""):
        out.append("CT %s %s: %s%s" % ("ok  " if ok else "FAIL", name, what, "" if ok else "  -- " + str(detail)[:400]))

    def new(**files):
        worlds.append(World(tooldir, **files))
        return worlds[-1]
    new.tool = tooldir + "/lares-cast"
    try:
        CASES[name](c, new)
    except Exception as e:                       # noqa: BLE001
        c("the case ran", False, repr(e))
    for w in worlds:
        if w.read("tool.err").strip() or w.read("air.err").strip() or "FAULT" in w.read("air.log"):
            c("no word on stderr", False, w.read("tool.err")[-300:] + w.read("air.err")[-300:] + " ".join(re.findall("FAULT.*", w.read("air.log"))))
        if os.environ.get("CT_SEAM") and name == "whole":
            with open(os.environ["CT_SEAM"], "w") as f:
                f.write("".join(json.dumps(e) + "\n" for e in w.evs))
        w.close()
    TOOK[name] = time.monotonic() - t0
    return out


def arm(name, root):
    path, a, b, on, needle = ARMS[name]
    d = "%s/%s" % (root, name)
    shutil.copytree(REPO + "/tools/panorama", d, ignore=shutil.ignore_patterns("__pycache__"))
    s = open(d + "/" + path).read()
    if s.count(a) != 1:
        return "ARM %s: anchor gone" % name
    open(d + "/" + path, "w").write(s.replace(a, b))
    out = play(on, d)
    if any(x.startswith("CT FAIL %s: %s" % (on, needle)) for x in out):
        return "ARM %s: failed as it must" % name
    return "ARM %s: DID NOT BITE\n%s" % (name, "\n".join(x for x in out if "FAIL" in x))


def main():
    names = sys.argv[1:]
    wide = min(18, (os.cpu_count() or 4))
    if names:
        root = tempfile.mkdtemp(prefix="lrc-arms.")
        try:
            with cf.ThreadPoolExecutor(wide) as pool:
                got = list(pool.map(lambda n: arm(n, root), ARMS if names == ["all"] else names))
        finally:
            shutil.rmtree(root, ignore_errors=True)
        print("\n".join(got))
        bad = [x for x in got if "failed as it must" not in x]
        print("CT ARMS RESULT " + ("FAIL" if bad else "PASS"))
        sys.exit(bool(bad))
    pick = [os.environ["CASE"]] if os.environ.get("CASE") else list(CASES)
    with cf.ThreadPoolExecutor(wide) as pool:
        got = list(pool.map(lambda n: play(n, REPO + "/tools/panorama"), pick))
    lines = [x for g in got for x in g]
    print("\n".join(lines))
    bad = [x for x in lines if x.startswith("CT FAIL")]
    print("CT slowest: " + ", ".join("%s %.0f s" % (n, TOOK[n]) for n in sorted(TOOK, key=TOOK.get, reverse=True)[:6]))
    print("CT RESULT " + ("FAIL (%d)" % len(bad) if bad else "PASS"))
    sys.exit(bool(bad))


main()
