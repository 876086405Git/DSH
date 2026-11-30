#!/usr/bin/env python3
"""Writes the UI sounds of 声音与触感 (lib/feel/feel.dart) to assets/sounds/.

Every sound is synthesized here, so there is nothing to license: soft
marimba-like notes (a sine, a little second harmonic and a fast-dying partial
at 2.76x) with a short attack and an exponential tail. Quiet on purpose; the
phone's system volume does the rest.

    python3 app/tool/make_feel_sounds.py
"""

import math
import struct
import wave
from pathlib import Path

RATE = 44100
PEAK = 0.32  # about -10 dBFS
OUT = Path(__file__).resolve().parent.parent / "assets" / "sounds"


def note(freq, start, decay, *, glide=None, bright=1.0, level=1.0):
    """One note: (start s, render(t) -> sample) with t from the note's start."""

    def render(t):
        if t < 0:
            return 0.0
        attack = min(1.0, t / 0.004)
        env = attack * math.exp(-t / decay) * level
        if glide:
            to, over = glide
            # The phase of a linear glide from freq to `to` over `over` seconds.
            phase = 2 * math.pi * (freq * t + (to - freq) * (min(t, over) ** 2 / (2 * over) + max(0.0, t - over)))
        else:
            phase = 2 * math.pi * freq * t
        body = math.sin(phase) + 0.18 * bright * math.sin(2 * phase)
        shimmer = 0.22 * bright * math.sin(2.76 * phase) * math.exp(-t / (decay * 0.25))
        return env * (body + shimmer)

    return start, render


def render(notes, length):
    count = int(RATE * length)
    fade = int(RATE * 0.02)
    samples = []
    for i in range(count):
        t = i / RATE
        value = sum(r(t - s) for s, r in notes)
        if i > count - fade:
            value *= (count - i) / fade
        samples.append(value)
    top = max(abs(v) for v in samples) or 1.0
    return [v / top * PEAK for v in samples]


def write(name, samples):
    OUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT / f"{name}.wav"), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(b"".join(struct.pack("<h", round(v * 32767)) for v in samples))


SOUNDS = {
    # A quick upward blip as the message leaves.
    "send": ([note(560, 0, 0.045, glide=(940, 0.04), bright=0.6)], 0.14),
    # A finished turn: a rising fourth, G5 then C6.
    "done": ([note(784, 0, 0.16), note(1047, 0.09, 0.2, level=0.9)], 0.55),
    # Something waits on you: the same note twice, like a small bell.
    "notice": ([note(988, 0, 0.12), note(988, 0.13, 0.16, level=0.85)], 0.48),
    # A failure: a low falling minor third, duller.
    "error": ([note(659, 0, 0.1, bright=0.4), note(554, 0.1, 0.14, bright=0.4, level=0.9)], 0.4),
    # The microphone opens / closes: two quick notes up, or down.
    "mic_on": ([note(1047, 0, 0.05, bright=0.5), note(1568, 0.06, 0.07, bright=0.5)], 0.2),
    "mic_off": ([note(1568, 0, 0.05, bright=0.5), note(1047, 0.06, 0.07, bright=0.5)], 0.2),
}


def main():
    for name, (notes, length) in SOUNDS.items():
        write(name, render(notes, length))
        print(f"assets/sounds/{name}.wav")


if __name__ == "__main__":
    main()
