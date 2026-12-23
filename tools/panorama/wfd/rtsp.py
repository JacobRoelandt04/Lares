"""The dialogue with the TV (Wi-Fi Display, a source's side), pure: bytes in by `feed`, bytes out in `out`, what happened in `events`. No socket, no
clock, so a case can play any TV.

  M1  ->  OPTIONS                       M2  <-  OPTIONS
  M3  ->  GET_PARAMETER (what it takes) M4  ->  SET_PARAMETER (what it gets)     M5  ->  trigger SETUP
  M6  <-  SETUP                         M7  <-  PLAY          M9 <- PAUSE        M8  <-  TEARDOWN  (ours to ask for by a trigger)
  M13 <-  SET_PARAMETER wfd_idr_request (a key frame comes every second anyway)  M16 ->  GET_PARAMETER with nothing in it: are you there

Events: ("mode", Mode) ("setup", None) ("play", None) ("pause", None) ("teardown", None) ("error", why).
"""
import random
import re
from collections import namedtuple

Mode = namedtuple("Mode", "bit width height fps level")
# The CEA modes of wfd_video_formats this side makes: progressive, 16:9. `level`: H.264's, as (ffmpeg's name, the bit of the message)
CEA = [Mode(5, 1280, 720, 30, ("3.1", 1)), Mode(6, 1280, 720, 60, ("3.2", 2)), Mode(7, 1920, 1080, 30, ("4.0", 4)), Mode(8, 1920, 1080, 60, ("4.2", 16)),
       Mode(10, 1280, 720, 25, ("3.1", 1)), Mode(11, 1280, 720, 50, ("3.2", 2)), Mode(12, 1920, 1080, 25, ("4.0", 4)), Mode(13, 1920, 1080, 50, ("4.2", 16)),
       Mode(15, 1280, 720, 24, ("3.1", 1)), Mode(16, 1920, 1080, 24, ("4.0", 4))]
PLAIN = 1                     # the constrained baseline profile: every sink has it
AAC = "AAC 00000001 00"       # 48 kHz, two channels
METHODS = "org.wfa.wfd1.0, SETUP, TEARDOWN, PLAY, PAUSE, GET_PARAMETER, SET_PARAMETER"
MOST = 65536                  # bytes of one message
TIMEOUT = 30                  # s, said in SETUP: M16 comes more often


def modes_of(text):
    """The modes a sink takes by its wfd_video_formats: `native preferred {profile level CEA VESA HH ...}, {...}`."""
    got = set()
    for i, entry in enumerate(text.split(",")):
        f = entry.split()[0 if i else 2:]
        try:
            if int(f[0], 16) & PLAIN:
                got.update(m.bit for m in CEA if int(f[2], 16) >> m.bit & 1)
        except (IndexError, ValueError):
            continue
    return [m for m in CEA if m.bit in got]


def choose(modes, width, height, fps):
    """The sink's mode nearest to what is wanted: the picture's size first, then the frame rate (rather one it reaches than one above)."""
    return min(modes, key=lambda m: (abs(m.height - height), m.fps > fps, abs(m.fps - fps)), default=None)


class Dialogue:
    def __init__(self, width, height, fps, audio, local_ip, port, source_port):
        self.want, self.audio = (width, height, fps), audio
        self.local_ip, self.port, self.source_port = local_ip, port, source_port
        self.session = str(random.randint(10 ** 6, 10 ** 7 - 1))
        self.buf, self.out, self.events = b"", [], []
        self.seq, self.asked = 0, {}
        self.mode, self.sink_port, self.sink_rtcp = None, 0, 0
        self.told = False             # M3 went out
        self.quiet = False            # the TV wants no M16

    # ---- out
    def _ask(self, name, method, uri, body="", headers=()):
        self.seq += 1
        self.asked = {k: v for k, v in self.asked.items() if self.seq - k < 16}
        self.asked[self.seq] = name
        lines = ["%s %s RTSP/1.0" % (method, uri), "CSeq: %d" % self.seq, *headers]
        self._send(lines, body)

    def _answer(self, req, headers=(), body="", status="200 OK"):
        self._send(["RTSP/1.0 " + status, "CSeq: " + req["cseq"], *headers], body)

    def _send(self, lines, body):
        if body:
            lines = lines + ["Content-Type: text/parameters", "Content-Length: %d" % len(body)]
        self.out.append(("\r\n".join(lines) + "\r\n\r\n" + body).encode())

    def start(self):
        self._ask("M1", "OPTIONS", "*", headers=["Require: org.wfa.wfd1.0"])

    def keepalive(self):
        if not self.quiet:
            self._ask("M16", "GET_PARAMETER", self._stream(), headers=["Session: " + self.session])

    def end(self):
        """Ask the TV to take the session down (it answers with TEARDOWN)."""
        self._ask("M5", "SET_PARAMETER", "rtsp://localhost/wfd1.0", "wfd_trigger_method: TEARDOWN\r\n")

    def _stream(self):
        return "rtsp://%s:%d/wfd1.0/streamid=0" % (self.local_ip, self.port)

    def formats(self):
        m = self.mode
        return "%02x 00 %02x %02x %08x 00000000 00000000 00 0000 0000 00 none none" % (m.bit << 3, PLAIN, m.level[1], 1 << m.bit)

    # ---- in
    def feed(self, data):
        self.buf += data
        while True:
            head, cut, rest = self.buf.partition(b"\r\n\r\n")
            if not cut:
                if len(self.buf) > MOST:
                    self._fail("a message with no end")
                return
            lines = head.decode("utf-8", "replace").lstrip("\r\n").split("\r\n")
            h = {k.strip().lower(): v.strip() for k, _, v in (x.partition(":") for x in lines[1:])}
            size = int(h["content-length"]) if h.get("content-length", "").isdigit() else 0
            if size > MOST:
                return self._fail("a message too long")
            if len(rest) < size:
                return
            self.buf = rest[size:]
            msg = {"start": lines[0], "cseq": h.get("cseq", "0"), "headers": h, "body": rest[:size].decode("utf-8", "replace")}
            if lines[0].startswith("RTSP/"):
                self._response(msg)
            elif lines[0]:
                self._request(msg)

    def _fail(self, why):
        self.events.append(("error", why))

    def _response(self, msg):
        name = self.asked.pop(int(msg["cseq"]) if msg["cseq"].isdigit() else -1, "")
        status = msg["start"].split(" ", 1)[-1]
        if not status.startswith("200"):
            if name == "M16":
                self.quiet = True
            elif name:
                self._fail("the TV answered %s to %s" % (status[:60], name))
        elif name == "M3":
            self._offered(msg["body"])
        elif name == "M4":
            self._ask("M5", "SET_PARAMETER", "rtsp://localhost/wfd1.0", "wfd_trigger_method: SETUP\r\n")

    def _offered(self, body):
        p = {k.strip().lower(): v.strip() for k, _, v in (x.partition(":") for x in body.splitlines())}
        ports = re.search(r"unicast\s+(\d+)\s+(\d+)", p.get("wfd_client_rtp_ports", ""))
        if not ports or not 0 < int(ports.group(1)) < 65536:
            return self._fail("the TV named no port for the picture")
        self.sink_port, self.sink_rtcp = int(ports.group(1)), int(ports.group(2))
        self.mode = choose(modes_of(p.get("wfd_video_formats", "")), *self.want)
        if self.mode is None:
            return self._fail("the TV takes no picture this side can make")
        self.audio = self.audio and "AAC" in p.get("wfd_audio_codecs", "").upper()
        self.events.append(("mode", self.mode))
        self._ask("M4", "SET_PARAMETER", "rtsp://localhost/wfd1.0", "".join(x + "\r\n" for x in (
            "wfd_video_formats: " + self.formats(),
            "wfd_audio_codecs: " + (AAC if self.audio else "none"),
            "wfd_content_protection: none",
            "wfd_presentation_URL: %s none" % self._stream(),
            "wfd_client_rtp_ports: RTP/AVP/UDP;unicast %d %d mode=play" % (self.sink_port, self.sink_rtcp))))

    def _request(self, msg):
        method = msg["start"].split(" ", 1)[0]
        session = ["Session: %s;timeout=%d" % (self.session, TIMEOUT)]
        if method == "OPTIONS":
            self._answer(msg, ["Public: " + METHODS])
            if not self.told:
                self.told = True
                self._ask("M3", "GET_PARAMETER", "rtsp://localhost/wfd1.0",
                          "wfd_video_formats\r\nwfd_audio_codecs\r\nwfd_content_protection\r\nwfd_client_rtp_ports\r\n")
        elif method == "SETUP":
            ports = re.search(r"client_port=(\d+)(?:-(\d+))?", msg["headers"].get("transport", ""))
            if ports:
                self.sink_port, self.sink_rtcp = int(ports.group(1)), int(ports.group(2) or 0)
            if self.mode is None or not self.sink_port:
                self._answer(msg, status="455 Method Not Valid in This State")
                return self._fail("the TV set up before it said what it takes")
            theirs = "%d-%d" % (self.sink_port, self.sink_rtcp) if self.sink_rtcp else str(self.sink_port)
            ours = "%d-%d" % (self.source_port, self.source_port + 1) if self.sink_rtcp else str(self.source_port)
            self._answer(msg, session + ["Transport: RTP/AVP/UDP;unicast;client_port=%s;server_port=%s" % (theirs, ours)])
            self.events.append(("setup", None))
        elif method in ("PLAY", "PAUSE", "TEARDOWN"):
            self._answer(msg, session + (["Range: npt=now-"] if method == "PLAY" else []))
            self.events.append((method.lower(), None))
        elif method in ("GET_PARAMETER", "SET_PARAMETER"):
            self._answer(msg, session)
        else:
            self._answer(msg, status="405 Method Not Allowed")
