"""What a cast's stream does, as one set of figures a beat (class Figures: where each comes from)."""
import json
import os
import re
import shutil
import socket
import struct
import subprocess

from gi.repository import GLib

from .link import SYSNET, groups
from .loop import listen_to


def fenv(name, default):
    try:
        return float(os.environ.get(name, default))
    except ValueError:
        return float(default)


BEAT = fenv("LARES_CAST_BEAT", 1)
WINDOW = 3            # beats a rate is taken over: at 30 fps a frame more or less in 1 s is 29..31, in 3 s it is 30
IW_EVERY = 5          # beats between two looks at the radio (a slow figure changes ON a beat)
IW_WAIT = 2.0         # s: a look that takes longer is given up
ECHO_TRIES = 10       # a TV that answered none of the first ten echoes is not asked again
LOG_EVERY = 10        # every tenth set goes into the transcript
BLOCK_STALE = 2.5     # s: the sender says something twice a second; older than this it has nothing to say


def fnum(v):
    """ffmpeg's progress values: a number, or None for N/A."""
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


class Figures:
    """What a cast's stream does, as ONE set of figures a beat (`stats`), from what is there already:

      fps, dropped, repeated, behindMs   the sender's own progress (ffmpeg `-progress` into a fifo): frames encoded and sent,
                              frames its rate control left out, frames it sent twice because none came in time; `behindMs` is how much later the
                              stream's newest moment comes out than at the best instant of this run: it grows when the encoder cannot keep up
      kbps                    the group interface's tx_bytes: what was handed to the Wi-Fi card (headers in, retransmissions out)
      rttMs                   one ICMP echo a second to the address the stream goes to, on a ping socket (no root; a TV that never answers is
                              left alone after ECHO_TRIES): the network's round trip and nothing else
      signalDbm, linkMbps     `iw dev <group> station dump`, every IW_EVERY beats: a read of the driver's figures (NL80211_CMD_GET_STATION), never a scan
      age, reconnects         since the stream first came up, and how often it was made again

    A key is there once its figure has been had; a live figure not known right now is null. NOT here, because the figure would be untrue: the picture's
    way to the glass (the TV's buffer tells nobody), the TV's own losses (RTCP reports go to a port the encoder holds and never reads), the Wi-Fi's
    retries and losses (`tx retries` / `tx failed`: iwlwifi counts every frame of an aggregate it reclaims as delivered).
    Totals run over the whole cast (a reconnect is the same cast); `dropped` and `repeated` never go back.
    """

    def __init__(self, fifo, log, clock):
        self.log, self.clock = log, clock
        self.watches = {}            # fd -> the loop's source: a figure is read the moment it is there (an echo's time is its worth)
        self.fd = -1
        if fifo:
            try:
                os.mkfifo(fifo)
                self.fd = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)     # both ends: the encoder's open never waits, and no end of file comes
                self.watch(self.fd)
            except OSError:
                self.fd = -1
        self.known = set()
        self.first = None            # the stream first came up (monotonic)
        self.links = 0
        self.done = {"frame": 0, "drop": 0, "dup": 0}      # what earlier senders of this cast counted
        self.run = {"frame": 0, "drop": 0, "dup": 0}       # the sender that runs now
        self.sock, self.seq, self.out, self.answered, self.deaf = None, 0, {}, [], False
        self.sum = {"held": 0.0, "frames": 0, "frames_s": 0.0, "behind": 0, "sent": 0, "sent_s": 0.0, "rtt": 0.0, "rtt_n": 0, "rtt_max": 0.0, "asked": 0,
                    "signal": 0, "signal_n": 0, "signal_min": 0}
        self.iw = None
        self.begin()

    # ---- a link (one pairing)
    def begin(self):
        """A new attempt: nothing of the last link's live figures is true any more."""
        self.up = None
        self.tv = ""
        self.net, self.tx0 = "", None
        self.samples = []
        self.next_sender()
        self.at, self.from_at, self.behind = None, None, None
        self.buf, self.block = b"", {}
        if self.fd >= 0:                                   # what the last sender left unread
            try:
                while os.read(self.fd, 65536):
                    pass
            except OSError:
                pass
        self.radio = (None, None)
        self.beats, self.iw_beat = 0, 1
        self.close_echo()
        self.close_iw()

    def came_up(self, now):
        self.up = now
        self.links += 1
        if self.first is None:
            self.first = now

    def went_down(self, now):
        """The link's end: what it held goes into the cast's totals."""
        if self.up is None:
            return
        self.sum["held"] += now - self.up
        if self.from_at is not None:
            self.sum["frames"] += self.total("frame") - self.from_at[1]
            self.sum["frames_s"] += self.at - self.from_at[0]
        self.up = None

    def held(self, now):
        """Seconds of picture on the link there is (0: none)."""
        return now - self.up if self.up is not None else 0

    def wait(self, now, most):
        """Seconds until the next beat is due, `most` at the longest."""
        return most if self.up is None else max(0.0, min(most, self.up + (self.beats + 1) * BEAT - now))

    # ---- the loop
    def watch(self, fd):
        self.watches[fd] = listen_to(fd, self._heard)

    def unwatch(self, fd):
        source = self.watches.pop(fd, None)
        if source:
            GLib.source_remove(source)

    def _heard(self, fd, _):
        self.ready(fd, self.clock())
        return fd in self.watches

    def ready(self, fd, now):
        if fd == self.fd:
            self.read_progress(now)
        elif self.sock and fd == self.sock.fileno():
            self.read_echo(now)
        elif self.iw and fd == self.iw[1].stdout.fileno():
            self.read_iw()

    # ---- the sender
    def sender_ended(self, now):
        """The sender is gone: its last words, still in the pipe, are its own and not the next one's."""
        while self.read_progress(now):
            pass
        self.buf, self.block = b"", {}
        self.next_sender()

    def read_progress(self, now):
        try:
            self.buf += os.read(self.fd, 65536)
        except OSError:
            return False
        lines = self.buf.split(b"\n")
        self.buf = lines.pop()
        for raw in lines:
            k, _, v = raw.decode("ascii", "replace").partition("=")
            self.block[k.strip()] = v.strip()
            if k == "progress":
                self.on_block(self.block, now)
                self.block = {}
        return True

    def on_block(self, b, now):
        frame = fnum(b.get("frame"))
        if frame is None:
            return
        got = {"frame": int(frame), "drop": int(fnum(b.get("drop_frames")) or 0), "dup": int(fnum(b.get("dup_frames")) or 0)}
        if got["frame"] < self.run["frame"]:               # another sender under the same link (the TV paused and played again)
            self.next_sender()
        self.run = got
        self.at = now
        if self.up is not None and self.from_at is None:
            self.from_at = (now, self.total("frame"))
        us = fnum(b.get("out_time_us"))
        if us is not None:
            off = now - us / 1e6
            self.off = off if self.off is None else min(self.off, off)
            self.behind = max(0, int(round((off - self.off) * 1000)))
            self.sum["behind"] = max(self.sum["behind"], self.behind)

    def next_sender(self):
        """Its counts start again: what the last one counted stays in the cast's totals."""
        for k in self.done:
            self.done[k] += self.run[k]
            self.run[k] = 0
        self.off = None

    def total(self, k):
        return self.done[k] + self.run[k]

    # ---- the interface
    def tx_bytes(self):
        if not self.net:
            return None
        try:
            with open(os.path.join(SYSNET, self.net, "statistics", "tx_bytes")) as f:
                return int(f.read())
        except (OSError, ValueError):
            return None

    # ---- the round trip
    def ask_echo(self, now):
        if self.deaf or not self.tv:
            return
        if self.sock is None:
            try:
                self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_ICMP)
                self.sock.setblocking(False)
                self.sock.connect((self.tv, 0))
                self.watch(self.sock.fileno())
            except OSError as e:                           # ping sockets are not allowed here (net.ipv4.ping_group_range)
                self.log("figures: no echo: %s" % e)
                self.deaf = True
                return self.close_echo()
        if self.sum["asked"] >= ECHO_TRIES and self.sum["rtt_n"] == 0:
            self.log("figures: the TV answers no echo")
            self.deaf = True
            return self.close_echo()
        self.seq = (self.seq + 1) & 0xffff
        self.out[self.seq] = now
        self.sum["asked"] += 1
        try:
            self.sock.send(struct.pack("!BBHHH", 8, 0, 0, 0, self.seq) + b"lares-cast")     # the kernel fills in the id and the checksum
        except OSError:
            pass

    def read_echo(self, now):
        while True:
            try:
                d = self.sock.recv(512)
            except OSError:
                return
            if len(d) < 8 or d[0] != 0:
                continue
            t = self.out.pop(struct.unpack("!H", d[6:8])[0], None)
            if t is not None:
                ms = (now - t) * 1000
                self.answered.append((now, ms))
                self.sum["rtt"] += ms
                self.sum["rtt_n"] += 1
                self.sum["rtt_max"] = max(self.sum["rtt_max"], ms)

    def close_echo(self):
        if self.sock:
            self.unwatch(self.sock.fileno())
            self.sock.close()
        self.sock, self.out, self.answered = None, {}, []

    # ---- the radio
    def ask_iw(self, now):
        if self.iw and now - self.iw[0] > IW_WAIT:
            self.close_iw()
        if self.iw or not self.net or not shutil.which("iw"):
            return
        try:
            p = subprocess.Popen(["iw", "dev", self.net, "station", "dump"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            os.set_blocking(p.stdout.fileno(), False)
            self.iw = [now, p, b""]
            self.watch(p.stdout.fileno())
        except OSError:
            self.iw = None

    def read_iw(self):
        try:
            d = os.read(self.iw[1].stdout.fileno(), 65536)
        except BlockingIOError:
            return
        except OSError:
            d = b""
        if d:
            self.iw[2] += d
            return
        text = self.iw[2].decode("utf-8", "replace")
        self.close_iw()
        m, r = re.search(r"^\s*signal:\s*(-?\d+)", text, re.M), re.search(r"^\s*tx bitrate:\s*([\d.]+) MBit/s", text, re.M)
        self.radio = (int(m.group(1)) if m else None, float(r.group(1)) if r else None)
        if m:
            self.sum["signal"] += self.radio[0]
            self.sum["signal_n"] += 1
            self.sum["signal_min"] = min(self.sum["signal_min"], self.radio[0])

    def close_iw(self):
        if not self.iw:
            return
        p, self.iw = self.iw[1], None
        self.unwatch(p.stdout.fileno())
        p.stdout.close()
        if p.poll() is None:                               # never waited for: a look the driver holds may not die at once
            p.kill()

    # ---- the beat
    def beat(self, now):
        """The set of figures when the next beat is due, else None."""
        if self.up is None or now < self.up + (self.beats + 1) * BEAT:
            return None
        self.beats = int((now - self.up) / BEAT + 1e-6)
        g = groups()
        net = g[0] if g else ""
        if net != self.net:
            self.net, self.samples, self.tx0 = net, [], None
        tx = self.tx_bytes()
        live = self.at is not None and now - self.at <= BLOCK_STALE
        self.samples = [x for x in self.samples if now - x[0] <= (WINDOW + 0.5) * BEAT] + [(now, tx, self.at if live else None, self.total("frame"))]
        a, b = self.samples[0], self.samples[-1]
        ev = {"event": "stats", "age": int(now - self.first + 1e-6), "reconnects": self.links - 1}

        def put(k, v):
            if v is not None:
                self.known.add(k)
            if k in self.known:
                ev[k] = v

        fps = None
        if live and a[2] is not None and b[2] > a[2]:
            fps = round((b[3] - a[3]) / (b[2] - a[2]), 1)
        seen = self.at is not None or "dropped" in self.known
        put("fps", fps)
        put("dropped", self.total("drop") if seen else None)
        put("repeated", self.total("dup") if seen else None)
        put("behindMs", self.behind if live else None)
        kbps = None
        if tx is not None and a[1] is not None and b[0] > a[0] and tx >= a[1]:
            kbps = int(round((tx - a[1]) * 8 / 1000 / (b[0] - a[0])))
        if tx is not None:
            if self.tx0 is not None and tx >= self.tx0[1]:
                self.sum["sent"] += tx - self.tx0[1]
                self.sum["sent_s"] += now - self.tx0[0]
            self.tx0 = (now, tx)
        put("kbps", kbps)
        self.answered = [x for x in self.answered if now - x[0] <= WINDOW * BEAT]
        put("rttMs", round(sum(x[1] for x in self.answered) / len(self.answered), 1) if self.answered else None)
        put("signalDbm", self.radio[0])
        put("linkMbps", self.radio[1])
        # what the next beats read
        self.out = {k: t for k, t in self.out.items() if now - t < 5}
        self.ask_echo(now)
        if self.beats >= self.iw_beat:
            self.iw_beat = self.beats + IW_EVERY
            self.ask_iw(now)
        if self.beats % LOG_EVERY == 0:
            self.log("stats " + json.dumps({k: v for k, v in ev.items() if k != "event"}, separators=(",", ":")))
        return ev

    def summary(self):
        """The cast in one line of the transcript: the averages over all of it."""
        t = self.sum
        if t["held"] <= 0:
            return ""
        out = ["held %d s" % round(t["held"]), "reconnects %d" % max(0, self.links - 1)]
        if t["frames_s"] > 0:
            out += ["%.1f fps" % (t["frames"] / t["frames_s"]), "dropped %d" % self.total("drop"), "repeated %d" % self.total("dup"), "behind at most %d ms" % t["behind"]]
        if t["sent_s"] > 0:
            out.append("sent %.1f MB (%.1f Mbit/s)" % (t["sent"] / 1e6, t["sent"] * 8 / 1e6 / t["sent_s"]))
        if t["rtt_n"]:
            out.append("round trip %.1f ms (at most %.1f, %d of %d unanswered)" % (t["rtt"] / t["rtt_n"], t["rtt_max"], t["asked"] - t["rtt_n"], t["asked"]))
        if t["signal_n"]:
            out.append("signal %d dBm (worst %d)" % (round(t["signal"] / t["signal_n"]), t["signal_min"]))
        return "average " + ", ".join(out)

    def close(self):
        self.close_echo()
        self.close_iw()
        if self.fd >= 0:
            self.unwatch(self.fd)
            os.close(self.fd)
            self.fd = -1
