#!/usr/bin/env python3
"""Read the two six-digit Panorama stopwatches in a phone video. TV left, laptop right.
Use a landscape recording with both clocks fullscreen. Needs OpenCV, NumPy, Pillow and DejaVu Sans Mono Bold.
No camera access. The only output is timing data. --csv writes every frame including rejected ones.
"""
import argparse
import csv
from pathlib import Path

import cv2 as cv
import numpy as np
from PIL import Image, ImageDraw, ImageFont


def glyph(mask):
    x, y, w, h = cv.boundingRect(mask)
    if w < 2 or h < 2:
        return np.zeros((48, 32), dtype=np.float32)
    return cv.resize(mask[y:y+h, x:x+w], (32, 48), interpolation=cv.INTER_AREA).astype(np.float32) / 255


def templates():
    font = ImageFont.truetype("DejaVuSansMono-Bold.ttf", 104)
    for n in range(10):
        image = Image.new("L", (90, 140))
        ImageDraw.Draw(image).text((8, 0), str(n), 255, font=font)
        yield glyph(np.asarray(image))


def cells(strip):
    # Perspective moves the gaps a few pixels. Cut through the darkest column near each expected gap.
    ink = np.count_nonzero(strip, axis=0)
    pitch = strip.shape[1] / 6
    edges = []
    for i in range(1, 6):
        start, end = round((i - .21) * pitch), round((i + .21) * pitch)
        area = ink[start:end]
        edges.append(start + int(np.median(np.flatnonzero(area == area.min()))))
    return np.split(strip, edges, axis=1)


def read_digits(strip, reference):
    digits = np.array([glyph(cell) for cell in cells(strip)])
    errors = np.mean((digits[:, None] - reference[None]) ** 2, axis=(2, 3))
    best, second = np.sort(errors, axis=1)[:, :2].T
    if best.max() > 0.20 or (second - best).min() < 0.03:
        return None
    return int("".join(map(str, errors.argmin(axis=1))))


def read_pair(frame, reference, reverse=False):
    # Join the bright digits into two horizontal strips. Locate them again on every frame for handheld video.
    height, width = frame.shape[:2]
    frame = cv.resize(frame, (960, round(960 * height / width)), interpolation=cv.INTER_AREA)
    blue, green, red = cv.split(frame)
    # A bright bezel beside the TV can join the last digit to the whole laptop. Keep cyan ink.
    brightness = cv.min(blue, green)
    mask = ((brightness >= 166) & (cv.subtract(green, red) >= 33)).astype("uint8") * 255
    mask = cv.morphologyEx(mask, cv.MORPH_OPEN, np.ones((3, 3), np.uint8))
    strips = cv.morphologyEx(mask, cv.MORPH_CLOSE, np.ones((1, 33), np.uint8))
    boxes = [(x, y, w, h) for x, y, w, h, area in cv.connectedComponentsWithStats(strips)[2][1:]
             if h > 20 and 3.25*h < w < 4.6*h and area > 0.3*w*h]
    if len(boxes) != 2:
        return None
    clocks = []
    for x, y, w, h in sorted(boxes, reverse=reverse):
        # A camera exposure can cover two updates. A blended digit may resemble a third number
        # at just one threshold. Require agreement without looking at the measured delay.
        ink = mask[y:y+h, x:x+w]
        light = brightness[y:y+h, x:x+w]
        peak = np.percentile(light, 95)
        def read_at(fraction):
            return read_digits(np.where(light > peak * fraction, ink, 0), reference)
        reading = read_at(0.7)
        if reading is None or reading != read_at(0.8):
            return None
        clocks.append(reading)
    tv, laptop = clocks
    return laptop, tv, laptop - tv


def moving(pairs):
    # A phone can stretch only the middle of a clip. Use the source clock, not the player
    # timeline. Once the source is paused the TV catches up and zero is no longer a delay.
    end = len(pairs)
    if end >= 5 and all(p[0] == pairs[-1][0] for p in pairs[-5:]):
        while end and pairs[end-1][0] == pairs[-1][0]:
            end -= 1
    return pairs[:end]


def measure(path, reference, reverse, writer):
    if not path.is_file():
        raise ValueError("expected a local video file")
    video = cv.VideoCapture(str(path), cv.CAP_FFMPEG)
    pairs, count = [], 0
    try:
        while True:
            ok, frame = video.read()
            if not ok:
                break
            ms = video.get(cv.CAP_PROP_POS_MSEC)
            result = read_pair(frame, reference, reverse)
            if result:
                pairs.append((result[0], count, result[2]))
            if writer:
                writer.writerow([count, round(ms, 2), *(result or ("", "", ""))])
            count += 1
    finally:
        video.release()
    print(f"Read {len(pairs)} of {count} frames, skipped {count - len(pairs)}")
    active = moving(pairs)
    if len(active) != len(pairs):
        print(f"Excluded {len(pairs) - len(active)} readings at the paused source clock")
    if len(active) < 10 or len(active) < count / 2:
        raise ValueError("too few clear clock pairs to summarize")
    values = [d for _, _, d in active]
    if np.median(values) < 0:
        raise ValueError("negative median, check which display is on the left")
    def summary(label, delays):
        q = np.percentile(delays, [0, 5, 50, 95, 100])
        print(label + " in ms    min %g    p05 %g    median %g    p95 %g    max %g" % tuple(q)
              + f"    below 100 ms {sum(d < 100 for d in delays)}/{len(delays)}")

    summary("Delay", values)
    settled = [p for p in active if p[0] >= active[0][0] + 5000]
    if len(settled) >= 10 and 2 * len(settled) >= settled[-1][1] - settled[0][1] + 1:
        summary("After 5 s on laptop", [d for _, _, d in settled])


def self_test(reference, arm):
    # Different sizes, a moving camera, compression and a true stall. No photographs in the test.
    for i, delay in enumerate([98, 117, 133, 167, 574, 1115]):
        scene = Image.new("RGB", (960, 540), (4, 28, 38))
        draw = ImageDraw.Draw(scene)
        laptop = 12345 + i * 987
        for x, size, reading in [(90, 72, laptop - delay), (455, 133, laptop)]:
            font = ImageFont.truetype("DejaVuSansMono-Bold.ttf", size)
            for k, digit in enumerate(f"{reading:06d}"):
                draw.text((x + i*2 + round(k*size*0.55), 170 + i), digit, (124, 255, 247), font=font)
        draw.rectangle((351, 80, 356, 420), fill=(240, 240, 240))
        rgb = cv.cvtColor(np.asarray(scene), cv.COLOR_RGB2BGR)
        frame = cv.imdecode(cv.imencode(".jpg", rgb, [cv.IMWRITE_JPEG_QUALITY, 78])[1], cv.IMREAD_COLOR)
        result = read_pair(frame, reference, arm)
        if result != (laptop, laptop-delay, delay):
            raise ValueError(f"expected {delay} ms, read {result}")
    if read_pair(np.zeros_like(frame), reference):
        raise ValueError("read clocks on a blank frame")
    run = [(100, 0, 0), (200, 1, 100), (300, 2, 200)]
    if moving(run + [(400, i, 0) for i in range(3, 10)]) != run:
        raise ValueError("wrong pause boundary")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", type=Path, nargs="?")
    parser.add_argument("--tv-right", action="store_true")
    parser.add_argument("--csv", type=Path, help="new file for per-frame readings")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--arm", action="store_true", help="reverse the synthetic displays, must fail")
    opt = parser.parse_args()
    cv.setNumThreads(1)
    reference = np.array(list(templates()))
    if opt.self_test or opt.arm:
        self_test(reference, opt.arm)
    elif not opt.video:
        parser.error("provide a video or --self-test")
    elif opt.csv:
        with opt.csv.open("x", newline="") as out:
            writer = csv.writer(out)
            writer.writerow(["frame", "video_ms", "laptop_ms", "tv_ms", "delay_ms"])
            measure(opt.video, reference, opt.tv_right, writer)
    else:
        measure(opt.video, reference, opt.tv_right, None)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, cv.error) as error:
        print(f"CAST_CLOCK RESULT FAIL {error}")
        raise SystemExit(1)
    print("CAST_CLOCK RESULT PASS")
