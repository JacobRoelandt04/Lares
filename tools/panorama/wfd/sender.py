"""The picture's way out: `wf-recorder` (one output's frames, raw) into `ffmpeg` (H.264 baseline and AAC in an MPEG transport stream over RTP).
ONE command line for the trial and for the TV, so what the trial proved is what is cast."""
import os
import re
import signal
import socket
import subprocess
import time
from collections import namedtuple

RECORDER = os.environ.get("LARES_CAST_RECORDER", "wf-recorder")
FFMPEG = os.environ.get("LARES_CAST_FFMPEG", "ffmpeg")
Target = namedtuple("Target", "ip port local_ip source_port")
SAID = 12                # lines of a dead sender kept for its reason


def kbits(text):
    m = re.fullmatch(r"(\d+(?:\.\d+)?)([kKmM]?)", str(text))
    return int(float(m.group(1)) * {"": 0.001, "k": 1, "m": 1000}[m.group(2).lower()]) if m else 8000


def sound_of(device):
    """The monitor of the sound output in force (or of the one named)."""
    if device:
        return device
    try:
        sink = subprocess.run(["pactl", "get-default-sink"], stdin=subprocess.DEVNULL, capture_output=True, timeout=3).stdout.decode().strip()
    except (OSError, subprocess.TimeoutExpired):
        sink = ""
    return (sink or "@DEFAULT_SINK@") + ".monitor"


def commands(output, mode, rate, sound, target, progress):
    size = "%d:%d" % (mode.width, mode.height)
    record = [RECORDER, "-y", "-D", "-r", str(mode.fps), "-o", output, "-c", "rawvideo", "-m", "nut", "-f", "/dev/stdout"]
    send = [FFMPEG, "-hide_banner", "-nostdin", "-y", "-loglevel", "warning"]
    send += ["-progress", progress] if progress else []
    send += ["-fflags", "+genpts", "-f", "nut", "-i", "pipe:0"]
    send += ["-f", "pulse", "-i", sound, "-map", "0:v:0", "-map", "1:a:0"] if sound else ["-map", "0:v:0"]
    send += ["-vf", "scale=%s:force_original_aspect_ratio=decrease,pad=%s:(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv420p" % (size, size),
             "-c:v", "libx264", "-preset", "veryfast", "-tune", "zerolatency", "-threads", str(min(4, os.cpu_count() or 4)),
             "-profile:v", "baseline", "-level:v", mode.level[0], "-r", str(mode.fps),
             # a key frame every second: what a sink that lost a packet waits for
             "-g", str(mode.fps), "-keyint_min", str(mode.fps), "-sc_threshold", "0",
             "-b:v", "%dk" % rate, "-maxrate", "%dk" % rate, "-bufsize", "%dk" % (rate // 2), "-x264-params", "repeat-headers=1:aud=1"]
    if sound:
        send += ["-af", "aresample=async=1", "-c:a", "aac", "-b:a", "128k", "-ac", "2", "-ar", "48000"]
    # the packet ids Wi-Fi Display names (PMT 0x1000, picture 0x1011, sound 0x1100); seven transport packets to a datagram, after RTP's 12 bytes
    send += ["-muxdelay", "0", "-muxpreload", "0", "-flush_packets", "1", "-mpegts_pmt_start_pid", "4096", "-streamid", "0:4113"]
    send += ["-streamid", "1:4352"] if sound else []
    send += ["-mpegts_flags", "resend_headers+pat_pmt_at_frames", "-pat_period", "0.1", "-pcr_period", "20", "-f", "rtp_mpegts",
             "rtp://%s:%d?localaddr=%s&local_rtpport=%d&local_rtcpport=%d&pkt_size=1328" % (
                 target.ip, target.port, target.local_ip, target.source_port, target.source_port + 1)]
    return record, send


class Sender:
    """One recorder and one encoder in a process group of their own, dead with this program."""

    def __init__(self, record, send, log):
        self.log, self.ears = log, []                     # the recorder's and the encoder's stderr: [fd, unfinished line, what it said]
        tied = ["setpriv", "--pdeathsig", "KILL", "--"]      # (a TERM is not heard by an ffmpeg that waits for its progress pipe's reader)
        self.rec = subprocess.Popen(tied + record, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, process_group=0)
        self.enc = subprocess.Popen(tied + send, stdin=self.rec.stdout, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, process_group=self.rec.pid)
        self.rec.stdout.close()
        for p in (self.rec, self.enc):
            os.set_blocking(p.stderr.fileno(), False)
            self.ears.append([p.stderr, b"", []])

    def listen(self):
        for ear in self.ears:
            try:
                while not ear[0].closed:
                    data = os.read(ear[0].fileno(), 65536)
                    if not data:
                        break
                    *lines, ear[1] = (ear[1] + data).split(b"\n")
                    for raw in lines:
                        text = raw.decode("utf-8", "replace").strip()
                        if text:
                            self.log("send  " + text)
                            ear[2] = (ear[2] + [text])[-SAID:]
            except OSError:
                pass

    def dead(self):
        self.listen()
        return self.enc.poll() is not None or self.rec.poll() is not None

    def why(self):
        """The line that names the fault. The recorder's first: without a picture the encoder complains too; but a broken pipe is the encoder's end."""
        self.listen()
        said = [x for ear in self.ears for x in ear[2] if not re.search(r"broken pipe", x, re.I)]
        bad = [x for x in said if re.search(r"error|cannot|could ?n[o']t|fail|invalid|unknown|no such|not found", x, re.I)]
        code = "encoder %s, recorder %s" % (self.enc.poll(), self.rec.poll())
        return (bad or said[-1:] or ["nothing said"])[0][:200] + " (%s)" % code

    def stop(self):
        for sig, wait in ((signal.SIGTERM, 1.5), (signal.SIGKILL, 1)):
            try:
                os.killpg(self.rec.pid, sig)
            except (ProcessLookupError, PermissionError):
                pass
            end = time.monotonic() + wait
            while time.monotonic() < end and (self.rec.poll() is None or self.enc.poll() is None):
                time.sleep(0.02)
            if self.rec.poll() is not None and self.enc.poll() is not None:
                break
        self.listen()
        for ear in self.ears:
            ear[0].close()


def trial(loop, output, mode, rate, sound, seconds, log):
    """The whole way once, to a port of this machine: "" when the picture comes out, else why not. The TV and the Wi-Fi are not touched."""
    ear = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    ear.bind(("127.0.0.1", 0))
    ear.setblocking(False)
    got = [0]
    free = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    free.bind(("127.0.0.1", 0))
    port = free.getsockname()[1] & ~1
    free.close()
    try:
        s = Sender(*commands(output, mode, rate, sound, Target("127.0.0.1", ear.getsockname()[1], "127.0.0.1", port), ""), log)
    except OSError as e:
        ear.close()
        return "%s: %s" % (e.filename or "a program", e.strerror)

    def done():
        try:
            while True:
                got[0] += len(ear.recv(2048))
        except OSError:
            pass
        return "yes" if got[0] > 20000 else "dead" if s.dead() else None
    try:
        end = loop.wait(done, seconds)
        return "" if end == "yes" else s.why() if end == "dead" else "no picture came out in %d s; %s" % (seconds, s.why())
    finally:
        s.stop()
        ear.close()
