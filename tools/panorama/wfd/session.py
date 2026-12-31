"""A cast from the click to its end: the steps to a picture, each with its own deadline and its own second try, and one way out.

  trial     the capture and the encoder make a picture into a port of this machine           TRIAL_S     no second try: nothing was touched yet
  card      the Wi-Fi card can take a pairing (link.py "THE CARD"), or is made to             BACK_S      by the root step, else the crash does it
            and the TV has closed the link before (link.py "THE TV")                           REST_S
  find      the TV is seen                                                                     FIND_S
  pair      the direct link                                                                    PAIR_S      ] PAIRINGS in all, together
  dialogue  the TV calls, says what it takes, and sets up                                      TALK_S      ]
  display   the output to show is named (`ask`: the shell makes it now, not before)            DISPLAY_S
  picture   the first frame leaves after the TV's PLAY                                         PICTURE_S   the encoder twice more, the link stands
  streaming the link, the TV's words and the encoder are watched                               the encoder in place, then one new pairing

The whole way to the first picture ends at FIRST_S whatever happens. `Fail.again`: another pairing may help."""
import json
import os
import re
import shutil
import socket
import tempfile
import time

from gi.repository import GLib

from . import rtp, rtsp, sender
from .figures import BEAT, Figures, fenv
from .link import LinkError, groups
from .loop import listen_to

TRIAL_S = fenv("LARES_CAST_TRIAL", 6)
FIND_S = fenv("LARES_CAST_FIND", 15)
PAIR_S = fenv("LARES_CAST_PAIR", 20)
TALK_S = fenv("LARES_CAST_TALK", 10)
DISPLAY_S = fenv("LARES_CAST_DISPLAY", 12)
PICTURE_S = fenv("LARES_CAST_PICTURE", 5)
FIRST_S = fenv("LARES_CAST_FIRST", 120)
BACK_S = fenv("LARES_CAST_WIFI_WAIT", 25)       # the laptop's own Wi-Fi, after the driver was attached anew
REST_S = fenv("LARES_CAST_REST", 10)            # from the end of a link to the next pairing
STALL_S = fenv("LARES_CAST_STALL", 20)          # nothing sent for this long: the encoder again; twice this: the link
GRACE_S = fenv("LARES_CAST_LINK_GRACE", 1)
REARM_S = fenv("LARES_CAST_REARM", 60)          # a stream that held this long has earned its second tries again
ALIVE_S = 20                                    # between two "are you there" (M16); the TV was told 30
PORT = int(fenv("LARES_CAST_PORT", 7236))
SOURCE_PORT = int(fenv("LARES_CAST_SOURCE_PORT", 19002))
PAIRINGS = 2                                    # a crash the card was known to be due for is none of them
ENCODERS = 3


class Fail(Exception):
    def __init__(self, reason, detail, again=False):
        super().__init__(detail)
        self.reason, self.detail, self.again = reason, detail, again


class Session:
    def __init__(self, loop, link, say, log, mac, quality, output="", stand_in="", sound=""):
        """`output`: what to show, "" to ask for it when the TV wants it; `stand_in`: an output there is now, for the trial."""
        self.loop, self.link, self.say, self.log = loop, link, say, log
        self.mac, self.quality, self.output, self.stand_in, self.sound = mac, dict(quality), output, stand_in, sound
        self.tmp = tempfile.mkdtemp(prefix="lares-cast-")
        self.fig = Figures(os.path.join(self.tmp, "progress"), log, time.monotonic)
        self.ear = self.tv = self.talk = self.sender = None
        self.sources = []
        self.heard = []                 # the dialogue's events not looked at yet
        self.gone = ""                  # why the TV's connection ended
        self.streaming = False
        self.first_end = time.monotonic() + FIRST_S
        self.changed = False            # another output or bitrate was sent: the encoder starts anew
        self.said_state = ""
        self.had_wifi = None            # the laptop was connected when the cast began: then it is to be before each pairing
        self.touched = False            # the TV was asked for a link: it needs its rest before the next one
        self.due = self.free = self.freed = False    # the card is known to crash at the next pairing; it did, and that one pairing is not counted

    # ---- words
    def state(self, name):
        if name != self.said_state:
            self.said_state = name
            self.say({"event": "state", "state": name})

    def step(self, name):
        self.log("step  " + name)
        self.say({"event": "step", "step": name})

    def order(self, words):
        """A line from the shell: {"output": NAME} (what to show from now on), {"bitrate": "8M"}."""
        out, rate = words.get("output"), words.get("bitrate")
        if isinstance(out, str) and re.fullmatch(r"[\w.:-]+", out) and out != self.output:
            self.output, self.changed = out, True
        if isinstance(rate, str) and re.fullmatch(r"\d+(\.\d+)?[kKmM]?", rate) and rate != self.quality["bitrate"]:
            self.quality["bitrate"], self.changed = rate, True

    def most(self, seconds):
        """These seconds, but never past the first picture's own end."""
        if self.fig.first is None:
            left = self.first_end - time.monotonic()
            if left <= 0:
                raise Fail("late", "no picture in %d s" % FIRST_S)
            seconds = min(seconds, left)
        return seconds

    def wait(self, pred, seconds):
        return self.loop.wait(pred, self.most(seconds))

    # ---- the way through
    def run(self):
        """Until the cast has ended: raises Fail (it did not hold) or Stop (it was asked to)."""
        self.state("scanning")
        self.trial()
        left, n = PAIRINGS, 0
        while True:
            left -= 1
            try:
                self.connect()
                self.stream()
            except Fail as f:
                held = self.fig.held(time.monotonic())
                self.log("fail  %s: %s" % (f.reason, f.detail))
                if held >= REARM_S or self.free:
                    left = PAIRINGS - 1 if held else left + 1
                self.free = False
                if not f.again or left <= 0:
                    raise
                if held:
                    self.say({"event": "lost"})
                self.hang_up()
                self.fig.begin()
                n += 1
                self.say({"event": "retry", "n": n})
                self.said_state = ""
                self.state("scanning")

    def trial(self):
        self.step("trial")
        self.capture = sender.recorder(self.tmp, self.log)
        if not self.capture:
            raise Fail("capture", "Could not build the Wayland recorder. Check the cast log.")
        w, h, fps = self.quality["width"], self.quality["height"], self.quality["fps"]
        mode = rtsp.choose(rtsp.MODES, w, h, fps)
        if mode.level == rtsp.L31:
            mode = mode._replace(level=rtsp.L32)
        why = sender.trial(self.loop, self.capture, self.output or self.stand_in, mode, sender.kbits(self.quality["bitrate"]), self.sound, TRIAL_S, self.log)
        if why:
            raise Fail("capture", why)

    def connect(self):
        self.step("card")
        if self.had_wifi is None:
            self.had_wifi = self.link.station_now() is not None
        had = self.had_wifi
        if had and self.wait(self.link.ready, BACK_S) is None:
            raise Fail("wifi", "the laptop's own Wi-Fi did not come back")
        self.due = had and self.link.clean() is False
        if self.due:
            why = self.link.renew(self.most(BACK_S))
            self.log("card  " + (why or "attached anew"))
            self.due = why != ""
        why = self.link.lock() if had else "no Wi-Fi connection"
        self.say({"event": "hold", "ok": why == "", "why": why})
        rest = self.link.rest(REST_S)
        if rest > 0:
            self.log("rest  %.1f s: the TV is closing the last link" % rest)
            self.loop.rest(self.most(rest))
        self.step("find")
        try:
            peer = self.link.find(self.mac, self.most(FIND_S))
        except LinkError as e:
            raise Fail("tool", str(e))
        if not peer:
            raise Fail("not-found", "the TV was not seen in %d s" % FIND_S)
        self.listen()
        self.step("pair")
        self.state("connecting")
        dev, was = self.link.p2p_device(), self.link.station_now()
        self.touched = True
        iface, why = self.link.pair(peer, PORT, self.most(PAIR_S))
        if not iface:
            now = self.link.station_now()
            fell = self.link.p2p_device() != dev or (was is not None and (now is None or now[1] < was[1]))
            if fell:
                self.touched = False
                self.free, self.freed = self.due and not self.freed, True    # it was due: the crash has cleaned the card, and this was no try of the TV's
                raise Fail("card", "the Wi-Fi card restarted while pairing", again=True)
            raise Fail("refused" if "dropped" in why else "activation", why, again="dropped" not in why)
        self.log("link  %s" % iface)
        self.state("negotiating")
        self.step("dialogue")
        self.converse()

    # ---- the TV's connection
    def listen(self):
        self.ear = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.ear.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            self.ear.bind(("", PORT))
            self.ear.listen(2)
        except OSError as e:
            raise Fail("tool", "port %d: %s" % (PORT, e.strerror))
        self.ear.setblocking(False)
        self.sources.append(listen_to(self.ear.fileno(), self._called))

    def _called(self, fd, _):
        try:
            conn, (ip, _port) = self.ear.accept()
        except OSError:
            return True
        # only over the direct link, and one TV: port 7236 is open to the home network for these seconds too
        local = conn.getsockname()[0]
        if self.tv or not self.link.on_group(local):
            self.log("tv    a call from elsewhere is not taken")
            conn.close()
            return True
        self.tv, self.gone, self.heard = conn, "", []
        conn.settimeout(3)
        q = self.quality
        self.talk = rtsp.Dialogue(q["width"], q["height"], q["fps"], bool(self.sound), local, PORT, SOURCE_PORT)
        self.tv_ip, self.local_ip = ip, local
        self.fig.tv = ip
        self.log("tv    connected")
        self.sources.append(listen_to(conn.fileno(), self._spoke))
        self.talk.start()
        self.flush()
        return True

    def _spoke(self, fd, _):
        if self.tv is None or fd != self.tv.fileno():
            return False
        try:
            data = self.tv.recv(65536)
        except OSError as e:
            data, self.gone = b"", "the TV's connection broke: %s" % e.strerror
        if not data:
            self.gone = self.gone or "the TV hung up"
            return False
        self.note("<-", data)
        self.talk.feed(data)
        self.heard += self.talk.events
        self.talk.events = []
        self.flush()
        return True

    def note(self, way, data):
        for line in data.decode("utf-8", "replace").splitlines():
            if line.strip():
                self.log("rtsp  %s %s" % (way, line[:240]))

    def flush(self):
        out, self.talk.out = self.talk.out, []
        for data in out:
            self.note("->", data)
            try:
                self.tv.sendall(data)
            except OSError as e:
                self.gone = self.gone or "the TV's connection broke: %s" % e

    def take(self, name):
        """The dialogue up to `name`: true once it was heard; what stands before it is handled."""
        for i, (what, arg) in enumerate(self.heard):
            if what == "mode":
                self.say({"event": "mode", "width": arg.width, "height": arg.height, "fps": arg.fps, "choices": rtsp.choices(self.talk.modes)})
            elif what == "error":
                raise Fail("dialogue", arg)
            elif what == "teardown":
                raise Fail("peer-gone", "the TV ended the session")
            if what == name:
                self.heard = self.heard[i + 1:]
                return True
        self.heard = []
        if self.gone or not groups():
            raise Fail("link", self.gone or "the direct link went down", again=True)
        return False

    def converse(self):
        if not self.wait(lambda: self.tv is not None or not groups(), TALK_S):
            raise Fail("silent", "the TV did not call in %d s" % TALK_S, again=True)
        if not self.wait(lambda: self.take("setup"), TALK_S):
            raise Fail("silent", "the TV stopped in the middle of the dialogue", again=True)
        if not self.output:
            self.step("display")
            self.say({"event": "want-output"})
            if not self.wait(lambda: self.output or (self.take("") and None), DISPLAY_S):
                raise Fail("display", "no display to show in %d s" % DISPLAY_S)
        self.step("picture")
        if not self.wait(lambda: self.take("play"), TALK_S + PICTURE_S):
            raise Fail("silent", "the TV did not ask for the picture", again=True)
        self.alive_at = time.monotonic()

    # ---- the picture
    def encode(self):
        """A sender under way: its first frame has left. It has ENCODERS tries, the link stands meanwhile."""
        for n in range(ENCODERS):
            self.stop_sender()
            self.changed = False
            self.fig.sender_ended(time.monotonic())
            at = time.monotonic()
            target = rtp.Target(self.tv_ip, self.talk.sink_port, self.local_ip, SOURCE_PORT, self.talk.sink_rtcp)
            record, send = sender.commands(self.capture, self.output, self.talk.mode, sender.kbits(self.quality["bitrate"]),
                                           self.sound if self.talk.audio else "", os.path.join(self.tmp, "progress"))
            self.log("run   %s | %s" % (" ".join(record), " ".join(send)))
            self.sender = sender.Sender(record, send, target, self.log)
            got = self.wait(lambda: "dead" if self.sender.dead() else "yes" if self.sender.rtp.packets and self.fig.at and self.fig.at > at and self.fig.run["frame"] > 0
                            else self.take("") and None, PICTURE_S)
            if got == "yes":
                return
            why = self.sender.why()
            self.log("the encoder made no picture: " + why)
        raise Fail("capture", why)

    def stream(self):
        self.encode()
        now = time.monotonic()
        self.fig.came_up(now)
        self.state("streaming")
        restarts, again_at, lone, sent, sent_at = 0, now, None, -1, now
        while True:
            self.loop.wait(lambda: self.heard or self.gone or self.sender and (self.changed or self.sender.dead()), self.fig.wait(time.monotonic(), BEAT))
            now = time.monotonic()
            if self.sender is None:                               # the TV had paused
                if self.heard and self.take("play"):
                    self.encode()
                sent_at = now
            elif self.heard and self.take("pause"):
                self.stop_sender()
            elif self.changed:
                self.log("the encoder starts anew: %s at %s" % (self.output, self.quality["bitrate"]))
                self.encode()
                sent_at = time.monotonic()
            elif self.sender.dead() or now - sent_at >= STALL_S:
                if self.fig.held(now) >= REARM_S and now - again_at >= REARM_S:
                    restarts = 0
                restarts += 1
                again_at = now
                why = self.sender.why()
                self.log("the encoder stopped: " + why)
                if restarts >= ENCODERS:
                    raise Fail("capture", why)
                self.encode()
                sent_at = time.monotonic()
            if groups():
                lone = None
            elif lone is None:
                lone = now
            if self.gone or (lone is not None and now - lone >= GRACE_S):
                raise Fail("link", self.gone or "the direct link went down", again=True)
            if now - self.alive_at >= ALIVE_S:
                self.alive_at = now
                self.talk.keepalive()
                self.flush()
            ev = self.fig.beat(now)
            if ev:
                tx = self.fig.total("frame")
                if tx != sent:
                    sent, sent_at = tx, now
                self.say(ev)

    # ---- the way out
    def stop_sender(self):
        s, self.sender = self.sender, None
        if s:
            s.stop()
            if s.rtp.packets > 1:
                self.log("RTP   longest send gap %.1f ms at %.3f s from first packet" %
                         (s.rtp.longest_gap_ns / 1e6, s.rtp.gap_start_ns / 1e9))

    def hang_up(self, politely=False):
        """The encoder, the TV's connection and the direct link go; what the shell gave (the output, the lock) stays for another pairing."""
        self.fig.went_down(time.monotonic())
        self.stop_sender()
        if self.tv is not None and politely and not self.gone:
            self.heard = []
            self.talk.end()
            self.flush()
            self.loop.wait(lambda: self.gone or any(w == "teardown" for w, _ in self.heard), 1)
        for s in self.sources:
            if GLib.MainContext.default().find_source_by_id(s):
                GLib.source_remove(s)
        self.sources = []
        for c in (self.tv, self.ear):
            if c is not None:
                c.close()
        self.tv = self.ear = self.talk = None
        self.gone, self.heard = "", []
        self.link.unpair()
        self.loop.wait(lambda: not groups(), 3)
        if self.touched:
            self.touched = False
            self.link.ended()

    def close(self):
        """Everything back, in the order that never pairs or connects beside a live link. Each step on its own: one that fails skips no other."""
        self.loop.shut()
        for step in (lambda: self.hang_up(politely=True), self.link.unpair, self.link.unlock, lambda: self.log(self.fig.summary() or "no picture was sent"),
                     self.fig.close, lambda: shutil.rmtree(self.tmp, ignore_errors=True)):
            try:
                step()
            except Exception as e:                # noqa: BLE001 -- a cleanup goes on
                self.log("cleanup: %r" % e)
