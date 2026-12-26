#!/usr/bin/env python3
"""Synthesises every sound of the golf game into godot/games/golf/assets/sounds.

    python3 tools/make_golf_sounds.py

Standard library only; the same seed always gives the same files. To change a
sound, edit its recipe here and run this again.
"""

import array
import math
import random
import sys
import wave
from pathlib import Path

RATE = 22050
OUT = Path(__file__).resolve().parent.parent / "godot/games/golf/assets/sounds"
rnd = random.Random(7)


def silence(seconds):
    return [0.0] * int(seconds * RATE)


def noise(seconds, low=0.0, high=1.0):
    """Noise through one-pole filters; low and high are 0..1 (1 lets everything through)."""
    out, a, b = [], 0.0, 0.0
    for _ in range(int(seconds * RATE)):
        a += high * (rnd.uniform(-1, 1) - a)
        b += low * (a - b)
        out.append(a - b)
    return out


def tone(seconds, freq, decay, vibrato=0.0):
    phase, out = 0.0, []
    for i in range(int(seconds * RATE)):
        t = i / RATE
        f = freq(t) if callable(freq) else freq
        phase += math.tau * f * (1 + vibrato * math.sin(math.tau * 5 * t)) / RATE
        out.append(math.sin(phase) * math.exp(-t * decay))
    return out


def shape(samples, envelope):
    return [s * envelope(i / RATE) for i, s in enumerate(samples)]


def mix(*layers):
    """Each layer is (samples, volume, start in seconds)."""
    out = [0.0] * max(int(at * RATE) + len(s) for s, _, at in layers)
    for s, volume, at in layers:
        k = int(at * RATE)
        for i, v in enumerate(s):
            out[k + i] += v * volume
    return out


def save(name, samples, peak=0.8, loop=False):
    if loop:  # fold the tail over the start, so the end runs into the beginning
        n = int(0.8 * RATE)
        for i in range(n):
            w = i / n
            samples[i] = samples[i] * math.sqrt(w) + samples[len(samples) - n + i] * math.sqrt(1 - w)
        samples = samples[: len(samples) - n]
    top = max(abs(s) for s in samples) or 1.0
    data = array.array("h", (int(s / top * peak * 32767) for s in samples))
    if sys.byteorder == "big":
        data.byteswap()
    with wave.open(str(OUT / f"{name}.wav"), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(data.tobytes())


def fade(decay):
    return lambda t: math.exp(-t * decay)


def swell(length):
    return lambda t: math.sin(math.pi * min(1.0, t / length)) ** 2


def chirp(start, end, seconds):
    return shape(tone(seconds, lambda t: start + (end - start) * t / seconds, 0), swell(seconds))


def bird():
    base = rnd.uniform(2400, 4200)
    parts, at = [], 0.0
    for _ in range(rnd.randint(2, 6)):
        length = rnd.uniform(0.05, 0.13)
        parts.append((chirp(base * rnd.uniform(0.9, 1.15), base * rnd.uniform(0.8, 1.3), length), 1.0, at))
        at += length + rnd.uniform(0.02, 0.08)
    return mix(*parts)


def clap():
    return shape(noise(0.05, 0.15, rnd.uniform(0.45, 0.75)), fade(90))


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    save("whoosh", shape(noise(0.42, 0.03, 0.22), swell(0.42)), 0.5)
    save("hit_driver", mix((tone(0.25, 1450, 26), 0.7, 0), (tone(0.2, 2900, 40), 0.35, 0), (shape(noise(0.06, 0.1, 0.9), fade(80)), 1.0, 0)), 0.9)
    save("hit_iron", mix((tone(0.12, 900, 45), 0.5, 0), (shape(noise(0.05, 0.1, 0.8), fade(100)), 1.0, 0), (shape(noise(0.16, 0.02, 0.2), fade(28)), 0.9, 0.01)), 0.8)
    save("hit_putter", mix((tone(0.09, 1150, 65), 0.8, 0), (shape(noise(0.02, 0.1, 0.6), fade(200)), 0.5, 0)), 0.45)
    save("land_grass", mix((tone(0.14, lambda t: 130 - 300 * t, 32), 1.0, 0), (shape(noise(0.1, 0.02, 0.15), fade(45)), 0.7, 0)), 0.6)
    save("land_sand", shape(noise(0.3, 0.05, 0.4), fade(18)), 0.6)
    save("land_hard", mix((tone(0.1, 1900, 50), 0.8, 0), (tone(0.08, 2650, 60), 0.4, 0)), 0.5)
    save("land_rubber", tone(0.4, lambda t: 170 + 240 * math.exp(-t * 14), 9, 0.05), 0.7)
    save("knock", mix((tone(0.12, 320, 40), 1.0, 0), (tone(0.1, 760, 60), 0.4, 0), (shape(noise(0.03, 0.05, 0.5), fade(120)), 0.5, 0)), 0.8)
    drops = [(tone(0.08, lambda t, f=rnd.uniform(500, 1300): f + 3000 * t, 38), rnd.uniform(0.1, 0.35), rnd.uniform(0.12, 0.7)) for _ in range(12)]
    save("splash", mix((shape(noise(0.8, 0.03, 0.35), fade(6)), 1.0, 0), (tone(0.2, lambda t: 210 - 500 * t, 16), 0.9, 0), *drops), 0.8)
    rattle = [(tone(0.07, 680 + 90 * (i % 3), 55), 0.8 * 0.75**i, 0.05 + 0.055 * i * (1 - 0.05 * i)) for i in range(7)]
    save("cup", mix((tone(0.1, 420, 40), 1.0, 0), *rattle), 0.85)
    for i in range(3):
        save(f"step_{i + 1}", mix((shape(noise(0.13, 0.03, 0.16 + 0.04 * i), swell(0.13)), 1.0, 0), (tone(0.06, 85 + 9 * i, 60), 0.35, 0.02)), 0.3)
    save("applause", mix(*[(clap(), rnd.uniform(0.3, 1.0) * (1 - 0.8 * at / 2.4), at) for at in (2.4 * rnd.random() ** 1.3 for _ in range(130))]), 0.55)
    # The World speaks up: a low bell with a rising fifth, over a rumble.
    bell = [(tone(3.0, f, d), v, at) for f, d, v, at in ((98, 1.3, 1.0, 0), (147, 1.5, 0.6, 0.25), (196, 1.8, 0.45, 0.5), (294, 2.4, 0.25, 0.75), (393, 3.0, 0.12, 0.8))]
    save("world", mix(*bell, (shape(noise(2.4, 0.002, 0.02), swell(2.4)), 1.6, 0)), 0.7)
    save("turn", mix((tone(0.5, 660, 9), 0.7, 0), (tone(0.6, 880, 8), 0.7, 0.13)), 0.35)
    length = 14.8
    gust = [rnd.uniform(0, math.tau) for _ in range(3)]
    wind = shape(noise(length, 0.004, 0.06), lambda t: 0.55 + 0.2 * math.sin(t * 0.9 + gust[0]) + 0.15 * math.sin(t * 2.1 + gust[1]))
    save("wind", wind, 0.5, loop=True)
    birds = [(bird(), rnd.uniform(0.15, 1.0), rnd.uniform(0.9, 18.0)) for _ in range(13)]
    save("birds", mix((silence(20.0), 0, 0), *birds), 0.4, loop=True)
    # For what the World lets loose.
    growl = [(tone(1.5, lambda t, f=f: f * (1.25 - 0.45 * t) * (1 + 0.06 * math.sin(t * 160)), 1.4), v, 0) for f, v in ((62, 1.0), (93, 0.8), (124, 0.7), (187, 0.4), (251, 0.25))]
    save("roar", shape(mix(*growl, (noise(1.5, 0.01, 0.12), 2.2, 0)), swell(1.5)), 0.9)
    save("fire", shape(mix((noise(1.3, 0.01, 0.10), 1.6, 0), (noise(1.3, 0.1, 0.6), 0.25, 0)), lambda t: min(1.0, t * 9) * math.exp(-max(0.0, t - 0.6) * 4)), 0.85)
    save("boing", tone(0.7, lambda t: 210 + 150 * math.exp(-t * 5) * math.cos(t * 42), 5), 0.7)
    save("thud", mix((tone(0.3, lambda t: 92 - 120 * t, 14), 1.0, 0), (shape(noise(0.2, 0.01, 0.12), fade(22)), 1.0, 0)), 0.8)


if __name__ == "__main__":
    main()
