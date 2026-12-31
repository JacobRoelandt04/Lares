"""MPEG-TS over RTP (RFC 2250 §2). Send up to seven transport packets together, including a short datagram
as soon as ffmpeg flushes. Waiting for the seventh packet can hold the end of a picture until the next one."""
import os
import secrets
import socket
import struct
import threading
import time
from collections import namedtuple
from contextlib import ExitStack

Target = namedtuple("Target", "ip port local_ip source_port rtcp")
TS = 188
MASK = 0xffffffff


def report(ssrc, stamp, packets, octets):
    """RTCP sender report and a per-stream, anonymous CNAME (RFC 3550 §6)."""
    seconds, fraction = divmod(time.time_ns(), 10**9)
    sr = struct.pack("!BBHIIIIII", 0x80, 200, 6, ssrc, (seconds + 2208988800) & MASK, (fraction << 32) // 10**9,
                     stamp, packets & MASK, octets & MASK)
    return sr + struct.pack("!BBHIBB8sxx", 0x81, 202, 4, ssrc, 1, 8, b"%08x" % ssrc)


class Output(threading.Thread):
    """Drain only the compressed stream. A slow control call must never stall delivery. EOF follows encoder exit."""
    def __init__(self, source, target):
        super().__init__(daemon=True)
        self.source, self.target = source, target
        self.error = ""
        self.packets = 0
        self.longest_gap_ns = 0
        self.gap_start_ns = 0

    def run(self):
        try:
            with self.source, ExitStack() as stack:
                def bound(port):
                    sock = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
                    sock.bind((self.target.local_ip, port))
                    # A keyframe can fill the Wi-Fi send queue. Let this worker wait for space
                    # without losing a packet, but finish within Sender.stop's one-second join.
                    sock.settimeout(0.5)
                    return sock
                data = bound(self.target.source_port)
                control = bound(self.target.source_port + 1 if self.target.source_port else 0) if self.target.rtcp else None
                self._send(data, control)
        except OSError as e:
            self.error = "RTP: " + str(e)

    def _send(self, data, control):
        seq, ssrc, origin = secrets.randbits(16), secrets.randbits(32), secrets.randbits(32)
        tail, octets, next_report = b"", 0, 0
        first = previous = None
        while chunk := os.read(self.source.fileno(), 65536):
            buf = tail + chunk
            end = len(buf) // TS * TS
            tail = buf[end:]  # a pipe can split a TS packet at any byte
            for i in range(0, end, 7 * TS):
                payload = buf[i:min(i + 7 * TS, end)]
                now = time.monotonic_ns()
                stamp = (origin + now * 9 // 100000) & MASK  # transmission clock, 90 kHz
                header = struct.pack("!BBHII", 0x80, 33, seq, stamp, ssrc)
                data.sendto(header + payload, (self.target.ip, self.target.port))
                # Time successful writes, including local socket pressure. The radio and TV are downstream.
                sent = time.monotonic_ns()
                if previous is None:
                    first = sent
                elif sent - previous > self.longest_gap_ns:
                    self.longest_gap_ns = sent - previous
                    self.gap_start_ns = previous - first
                previous = sent
                seq = (seq + 1) & 0xffff
                self.packets += 1
                octets += len(payload)
                if control and now >= next_report:
                    control.sendto(report(ssrc, stamp, self.packets, octets), (self.target.ip, self.target.rtcp))
                    next_report = now + 5_000_000_000
