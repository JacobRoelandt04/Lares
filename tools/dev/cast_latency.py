#!/usr/bin/env python3
"""Compare the old FFmpeg RTP muxer and Panorama on the same timed NUT frames (loopback only, no screen, sound or TV).
Run alone. Measures delivery of the last video TS packet per frame, excluding capture, radio and playback.
Temporary space up to 1.25 GB for the 1080p BGR recording. --arm puts the old muxer back in the second run."""
import socket
import statistics
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "panorama"))
sys.dont_write_bytecode = True
from wfd import rtp, rtsp, sender


def prepare(video, fps):
    # Keep the original full-size BGR input for both muxers. This isolates packet delivery from capture changes.
    subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", f"testsrc2=size=1920x1080:rate={fps}", "-t", "2.5",
                    "-pix_fmt", "bgr0", "-c", "rawvideo", "-f", "nut", "pipe:1"], stdout=video, check=True)
    video.seek(0)
    rows = subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "packet=pos,size", "-of", "csv=p=0", "pipe:0"],
                                   stdin=video, text=True)
    return [sum(map(int, row.split(","))) for row in rows.splitlines()]


def receive(sock, done, frames, errors):
    seq = None
    while True:
        try:
            packet = sock.recv(2048)
        except TimeoutError:
            if done.is_set():
                return
            continue
        at = time.monotonic()
        n = int.from_bytes(packet[2:4], "big")
        if seq is not None and n != (seq + 1) % 65536:
            errors.append("packet loss")
        seq = n
        for i in range(12, len(packet), 188):
            ts = packet[i:i+188]
            if len(ts) != 188 or ts[0] != 0x47:
                errors.append("bad transport packet")
                return
            if int.from_bytes(ts[1:3], "big") & 8191 == 0x1011:
                if ts[1] & 0x40:
                    frames.append(at)
                if frames:
                    frames[-1] = at


def measure(video, ends, mode, old):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        sock.settimeout(0.2)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 * 1024 * 1024)
        target = rtp.Target(*sock.getsockname(), "127.0.0.1", 0, 0)
        _, args = sender.commands("", "synthetic", mode, 4000, "", "")
        if old:
            args[args.index("-omit_video_pes_length"):] = ["-f", "rtp_mpegts", f"rtp://127.0.0.1:{target.port}?pkt_size=1328"]
        frames, sent, errors, done = [], [], [], threading.Event()
        reader = threading.Thread(target=receive, args=(sock, done, frames, errors))
        with subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL if old else subprocess.PIPE) as enc:
            if not old:
                stream = rtp.Output(enc.stdout, target)
                stream.start()
            reader.start()
            try:
                video.seek(0)
                start = time.monotonic()
                for i, end in enumerate(ends):
                    data = video.read(end - video.tell())
                    time.sleep(max(0, start + i / mode.fps - time.monotonic()))
                    sent.append(time.monotonic())
                    enc.stdin.write(data)
                    enc.stdin.flush()
                enc.stdin.close()
                if enc.wait(timeout=10):
                    raise RuntimeError("ffmpeg failed")
                if not old:
                    stream.join()
                    if stream.error:
                        errors.append(stream.error)
            finally:
                if enc.poll() is None:
                    enc.kill()
                done.set()
                reader.join()
        # One PES per frame, in order (baseline, no B frames). Ignore warm-up and the old muxer's incomplete last group.
        if errors or len(frames) != len(sent):
            raise RuntimeError(f"{len(frames)} of {len(sent)} frames, {errors[:1]}")
        ms = [1000 * (out - given) for out, given in list(zip(frames, sent))[mode.fps:-3]]
        return statistics.median(ms), statistics.quantiles(ms, n=20, method="inclusive")[-1]


def main():
    ok = True
    for height, fps in [(1080, 30), (720, 30), (720, 60)]:
        mode = rtsp.choose(rtsp.MODES, 1920 if height == 1080 else 1280, height, fps)
        with tempfile.TemporaryFile() as video:
            ends = prepare(video, fps)
            before = measure(video, ends, mode, True)
            after = measure(video, ends, mode, "--arm" in sys.argv)
        gain = before[0] - after[0]
        print(f"{height}p{fps} median / p95 ms  {before[0]:.1f} / {before[1]:.1f} -> {after[0]:.1f} / {after[1]:.1f}   saved {gain:.1f} ms", flush=True)
        if gain < 500 / fps:
            print("  FAIL: less than half a frame saved")
            ok = False
    return ok


if __name__ == "__main__":
    try:
        passed = main()
    except (RuntimeError, OSError, subprocess.SubprocessError) as e:
        print(e)
        passed = False
    print("CAST_LATENCY RESULT " + ("PASS" if passed else "FAIL"))
    sys.exit(not passed)
