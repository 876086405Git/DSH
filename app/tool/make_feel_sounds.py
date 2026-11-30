#!/usr/bin/env python3
"""Writes the sounds of 声音与触感 (lib/feel/feel.dart) to assets/sounds/.

Every sound is synthesized here, so there is nothing to license, and every one
is in D major (D E F# A B), so they read as one family:

  instruments  glass (a handbell's inharmonic partials), wood (a marimba bar's),
               felt (a damped piano-ish note for what went wrong), a breath of
               filtered noise and a soft pad for the swells
  space        one small synthetic room (decaying, darkening stereo noise) on
               everything, a little wetter on the long sounds
  rhythm       each sound keeps the beats of its haptic (lib/feel/feel_patterns.dart):
               what you hear and what you feel land together

Quiet on purpose; the phone's own volume does the rest. Needs numpy.

    python3 app/tool/make_feel_sounds.py
"""

import struct
import wave
from pathlib import Path

import numpy as np

RATE = 44100
OUT = Path(__file__).resolve().parent.parent / "assets" / "sounds"
RNG = np.random.default_rng(20261130)

# D major, by name: D5 = 587.33 Hz.
NOTE = {
    "A3": 220.00, "D4": 293.66, "F#4": 369.99, "A4": 440.00, "B4": 493.88,
    "C#5": 554.37, "D5": 587.33, "E5": 659.26, "F#5": 739.99, "A5": 880.00, "B5": 987.77,
    "C#6": 1108.73, "D6": 1174.66, "E6": 1318.51, "F#6": 1479.98, "A6": 1760.00, "B6": 1975.53,
    "D7": 2349.32,
}


def silence(length):
    return np.zeros((2, int(RATE * length)))


def times(length):
    return np.arange(int(RATE * length)) / RATE


def pan(mono, position):
    """Constant-power pan: -1 left, 0 centre, 1 right."""
    angle = (position + 1) * np.pi / 4
    return np.stack([mono * np.cos(angle), mono * np.sin(angle)])


def place(mix, sound, at):
    start = int(RATE * at)
    end = min(mix.shape[1], start + sound.shape[1])
    mix[:, start:end] += sound[:, : end - start]


def attack(t, seconds):
    """A soft-cornered rise: no click at the start."""
    x = np.clip(t / seconds, 0, 1)
    return np.sin(x * np.pi / 2) ** 2


def partials(freq, length, ratios, *, decay, strike=0.004, glide=None):
    """A struck note: (ratio, level, decay factor) per partial; higher ones die sooner."""
    t = times(length)
    if glide:
        to, over = glide
        # The phase of an eased glide from freq to `to` over `over` seconds.
        x = np.clip(t / over, 0, 1)
        ease = x * x * (3 - 2 * x)
        f = freq + (to - freq) * ease
        phase = 2 * np.pi * np.cumsum(f) / RATE
    else:
        phase = 2 * np.pi * freq * t
    out = np.zeros_like(t)
    for ratio, level, speed in ratios:
        out += level * np.sin(ratio * phase + RNG.uniform(0, 2 * np.pi)) * np.exp(-t / (decay * speed))
    # The last 40 ms fade, so a note cut short doesn't click.
    end = np.clip((length - t) / 0.04, 0, 1)
    return out * attack(t, strike) * end


def glass(freq, length=1.2, decay=0.45, **kw):
    # A handbell: the hum below, the strike tone, and bright inharmonic partials that go first.
    return partials(freq, length, [(1, 1.0, 1.0), (2.0, 0.28, 0.6), (2.76, 0.16, 0.35), (5.4, 0.06, 0.15),
                                   (0.5, 0.05, 1.3)], decay=decay, **kw)


def wood(freq, length=0.6, decay=0.16, **kw):
    # A marimba bar: the fundamental, then 3.93x and 9.2x that are gone almost at once.
    return partials(freq, length, [(1, 1.0, 1.0), (3.93, 0.32, 0.22), (9.2, 0.08, 0.08)], decay=decay,
                    strike=0.002, **kw)


def felt(freq, length=0.7, decay=0.18, **kw):
    # Something went wrong: round, no bright partials, a little lower in the mix.
    return partials(freq, length, [(1, 1.0, 1.0), (2.0, 0.12, 0.5), (3.0, 0.04, 0.3)], decay=decay,
                    strike=0.008, **kw)


def pad(freqs, length, rise, fall):
    """A slow chord: a little detuned, swelling over `rise`, gone by `fall`."""
    t = times(length)
    out = np.zeros_like(t)
    for f in freqs:
        for detune in (-0.6, 0.6):
            out += np.sin(2 * np.pi * (f + detune) * t + RNG.uniform(0, 2 * np.pi))
    env = attack(t, rise) * np.clip((fall - t) / max(fall - rise, 1e-3), 0, 1) ** 1.5
    return out / (2 * len(freqs)) * env


def breath(length, rise, low, high):
    """Air: noise shaped to a band, swelling over `rise` and stopping."""
    n = int(RATE * length)
    spectrum = np.fft.rfft(RNG.standard_normal(n))
    f = np.fft.rfftfreq(n, 1 / RATE)
    spectrum *= np.exp(-(((np.log(np.maximum(f, 1)) - np.log((low * high) ** 0.5)) / np.log(high / low)) ** 2) * 3)
    out = np.fft.irfft(spectrum, n)
    out /= np.max(np.abs(out)) or 1
    t = times(length)
    env = attack(t, rise) * np.exp(-np.maximum(t - rise, 0) / 0.05)
    return out * env


def drop(f0, f1, length=0.3, decay=0.035, glide=0.025):
    """A bubble's pop: a pure tone sweeping from f0 to f1 over `glide`, gone within a few `decay`s."""
    t = times(length)
    x = np.clip(t / glide, 0, 1)
    f = f0 * (f1 / f0) ** (1 - (1 - x) ** 2)
    return np.sin(2 * np.pi * np.cumsum(f) / RATE) * attack(t, 0.002) * np.exp(-t / decay)


def fit(mono, length):
    """`mono` cut or padded with silence to `length` seconds, to add to a note of that length."""
    n = int(RATE * length)
    out = np.zeros(n)
    out[: min(n, len(mono))] = mono[:n]
    return out


def room(mix, wet, size):
    """A small synthetic room: decaying noise whose highs fade first, different per side."""
    n = int(RATE * size)
    t = np.arange(n) / RATE
    out = np.zeros((2, mix.shape[1] + n))
    for side in range(2):
        noise = RNG.standard_normal(n) * np.exp(-t / (size / 6.5))
        # Darken as it decays: a one-pole low-pass whose corner falls with time.
        spec = np.fft.rfft(noise)
        f = np.fft.rfftfreq(n, 1 / RATE)
        spec /= 1 + (f / 5500) ** 2
        ir = np.fft.irfft(spec, n)
        ir[: int(RATE * 0.012)] *= np.linspace(0, 1, int(RATE * 0.012))  # a little pre-delay
        ir /= np.sqrt(np.sum(ir**2)) or 1
        size_fft = 1 << (mix.shape[1] + n).bit_length()
        conv = np.fft.irfft(np.fft.rfft(mix[side], size_fft) * np.fft.rfft(ir, size_fft), size_fft)
        out[side] = conv[: mix.shape[1] + n]
    dry = np.zeros_like(out)
    dry[:, : mix.shape[1]] = mix
    return dry + out * wet


def finish(mix, peak_db, tail):
    """Below 140 Hz out (a phone speaker only rattles there), the tail cut at `tail` s, then the level."""
    n = mix.shape[1]
    f = np.fft.rfftfreq(n, 1 / RATE)
    shape = 1 / (1 + (140 / np.maximum(f, 1)) ** 4)
    mix = np.stack([np.fft.irfft(np.fft.rfft(side) * shape, n) for side in mix])
    end = min(n, int(RATE * tail))
    mix = mix[:, :end]
    fade = int(RATE * 0.06)
    mix[:, -fade:] *= np.linspace(1, 0, fade) ** 2
    mix[:, : int(RATE * 0.002)] *= np.linspace(0, 1, int(RATE * 0.002))
    return mix / (np.max(np.abs(mix)) or 1) * 10 ** (peak_db / 20)


def write(name, mix):
    OUT.mkdir(parents=True, exist_ok=True)
    data = np.round(np.clip(mix.T, -1, 1) * 32767).astype("<i2")
    with wave.open(str(OUT / f"{name}.wav"), "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(data.tobytes())


# ── The sounds. Times are the beats of the matching haptic. ──────────────────


def send():
    # The message lifts off: a quick glide up a fourth, A5 to D6, soft at the top.
    mix = silence(0.5)
    place(mix, pan(glass(NOTE["A5"], 0.5, 0.07, glide=(NOTE["D6"], 0.05)), 0.05), 0.0)
    place(mix, pan(breath(0.12, 0.04, 2500, 9000) * 0.05, 0.1), 0.0)
    return finish(room(mix, 0.12, 0.5), -19, 0.42)


def done():
    # A long turn finished: D6, then A6 a fifth above as the second beat lands (110 ms).
    mix = silence(1.4)
    place(mix, pan(glass(NOTE["D6"], 1.2, 0.32) * 0.75, -0.15), 0.0)
    place(mix, pan(glass(NOTE["A6"], 1.2, 0.42), 0.15), 0.11)
    return finish(room(mix, 0.22, 1.0), -15, 1.25)


def approval():
    # Waiting for your OK: two even knocks on F#6 (0, 150 ms), like a knuckle on glass.
    mix = silence(0.9)
    for at in (0.0, 0.15):
        place(mix, pan(wood(NOTE["F#5"], 0.4, 0.08) * 0.55 + glass(NOTE["F#6"], 0.4, 0.09) * 0.6, 0.0), at)
    return finish(room(mix, 0.18, 0.7), -15, 0.8)


def question():
    # She asks you something: the second knock rises (D6, then F#6), as a question does.
    mix = silence(1.0)
    place(mix, pan(glass(NOTE["D6"], 0.5, 0.1) * 0.7, -0.1), 0.0)
    place(mix, pan(glass(NOTE["F#6"], 0.9, 0.24), 0.1), 0.15)
    return finish(room(mix, 0.2, 0.8), -15, 0.95)


def error():
    # It failed: three falling felt notes (0, 85, 170 ms), E5 C#5 A4, the last one held.
    mix = silence(1.0)
    for at, name, level, decay in ((0.0, "E5", 1.0, 0.09), (0.085, "C#5", 0.85, 0.09), (0.17, "A4", 0.8, 0.22)):
        place(mix, pan(felt(NOTE[name], 0.8, decay) * level, 0.0), at)
    return finish(room(mix, 0.15, 0.7), -15, 0.85)


def mic(up):
    # The microphone opens (B5 to E6) or closes (E6 to B5): two quick glass taps.
    first, second = ("B5", "E6") if up else ("E6", "B5")
    mix = silence(0.5)
    place(mix, pan(glass(NOTE[first], 0.3, 0.05) * 0.8, 0.0), 0.0)
    place(mix, pan(glass(NOTE[second], 0.4, 0.08), 0.0), 0.065)
    return finish(room(mix, 0.1, 0.4), -18, 0.42)


def launch():
    # The launch screen (lib/launch/launch_motion.dart): a breath while the icon settles,
    # a warm D chord as it lands (620 ms), then the light crossing it left to right
    # (600–1600 ms) is a little run of glass, F#6 A6 D7, moving across the stereo field with it.
    mix = silence(2.8)
    place(mix, pan(pad([NOTE["D4"], NOTE["A4"], NOTE["D5"]], 1.6, 0.6, 1.5) * 0.22, 0.0), 0.0)
    place(mix, pan(breath(0.7, 0.58, 400, 3000) * 0.05, 0.0), 0.0)
    place(mix, pan(glass(NOTE["D5"], 1.8, 0.7) * 0.55 + glass(NOTE["A5"], 1.8, 0.6) * 0.4, 0.0), 0.62)
    for at, name, position, level in ((0.80, "F#6", -0.6, 0.22), (1.10, "A6", 0.0, 0.2), (1.40, "D7", 0.6, 0.18)):
        place(mix, pan(glass(NOTE[name], 1.2, 0.5), position) * level, at)
    return finish(room(mix, 0.3, 1.8), -13, 2.7)


def mode_work():
    # Back to work: air drawn in over the wave's wind-up, then a crisp A6 + D7 as it goes (480 ms).
    mix = silence(1.4)
    place(mix, pan(breath(0.5, 0.46, 1500, 7000) * 0.07, 0.0), 0.0)
    place(mix, pan(glass(NOTE["A6"], 0.9, 0.16) * 0.7 + glass(NOTE["D7"], 0.9, 0.12) * 0.45, 0.0), 0.48)
    return finish(room(mix, 0.2, 0.9), -14, 1.2)


def mode_companion():
    # Into 伙伴小屋: a warm breath, then a heartbeat — D5 (480 ms), A4 softer (630 ms) —
    # with a faint F#6 above it.
    mix = silence(1.8)
    place(mix, pan(pad([NOTE["D4"], NOTE["F#4"], NOTE["A4"]], 1.0, 0.45, 0.9) * 0.18, 0.0), 0.0)
    place(mix, pan(breath(0.5, 0.45, 300, 1800) * 0.05, 0.0), 0.0)
    place(mix, pan(glass(NOTE["D5"], 1.4, 0.45) * 0.8, -0.1), 0.48)
    place(mix, pan(glass(NOTE["A4"], 1.4, 0.5) * 0.55, 0.1), 0.63)
    place(mix, pan(glass(NOTE["F#6"], 1.2, 0.5) * 0.12, 0.3), 0.66)
    return finish(room(mix, 0.28, 1.4), -14, 1.7)


def mode_tavern():
    # Into the tavern: a lower breath, then a mug set on a wooden table — a low A3 + E4
    # bar (480 ms) and its little rattle, E5 twice (570, 650 ms).
    mix = silence(1.3)
    place(mix, pan(breath(0.5, 0.45, 200, 1200) * 0.06, 0.0), 0.0)
    place(mix, pan(wood(NOTE["A3"], 0.8, 0.22) + wood(NOTE["E5"] / 2, 0.8, 0.18) * 0.6, 0.0), 0.48)
    place(mix, pan(wood(NOTE["E5"], 0.4, 0.06) * 0.3, 0.2), 0.57)
    place(mix, pan(wood(NOTE["E5"], 0.4, 0.05) * 0.16, 0.25), 0.65)
    return finish(room(mix, 0.2, 0.9), -13, 1.2)


def switch(on):
    # A switch on: a small bright tick that lifts, E6 wood then A6 glass 30 ms on, one beat to the
    # hand. Off: the same tick lower and duller, A5 wood then E5 felt.
    mix = silence(0.4)
    if on:
        place(mix, pan(wood(NOTE["E6"], 0.2, 0.03) * 0.5, 0), 0.0)
        place(mix, pan(glass(NOTE["A6"], 0.3, 0.05) * 0.7, 0), 0.03)
    else:
        place(mix, pan(wood(NOTE["A5"], 0.2, 0.03) * 0.6, 0), 0.0)
        place(mix, pan(felt(NOTE["E5"], 0.3, 0.05) * 0.6, 0), 0.03)
    return finish(room(mix, 0.08, 0.3), -23 if on else -25, 0.32)


def press():
    # A long press opening a menu, or picking something up: a soft bubble pop with a touch of D6.
    mix = silence(0.45)
    place(mix, pan(fit(drop(420, 880, 0.3, 0.05), 0.4) * 0.6 + glass(NOTE["D6"], 0.4, 0.06) * 0.25, 0), 0.0)
    return finish(room(mix, 0.1, 0.35), -22, 0.38)


def thud():
    # Something deleted, a hold that went all the way: a low knock on wood, A3 with D4 felt.
    mix = silence(0.55)
    place(mix, pan(wood(NOTE["A3"], 0.5, 0.09) + felt(NOTE["D4"], 0.5, 0.08) * 0.5, 0), 0.0)
    return finish(room(mix, 0.1, 0.4), -20, 0.48)


def stopped():
    # You stopped a reply: two soft felt notes stepping down, A5 then F#5 (90 ms).
    mix = silence(0.6)
    place(mix, pan(felt(NOTE["A5"], 0.4, 0.07) * 0.8, 0), 0.0)
    place(mix, pan(felt(NOTE["F#5"], 0.5, 0.12), 0), 0.09)
    return finish(room(mix, 0.12, 0.45), -22, 0.55)


def settle():
    # A short reply ended while you watched: one quiet glass note, D6 with a little A6, much softer
    # than "done".
    mix = silence(0.8)
    place(mix, pan(glass(NOTE["D6"], 0.7, 0.22) * 0.8 + glass(NOTE["A6"], 0.7, 0.18) * 0.15, 0), 0.0)
    return finish(room(mix, 0.18, 0.6), -25, 0.75)


# One random generator runs through them in this order: a new sound goes at the end, so the others
# come out byte for byte the same.
SOUNDS = {
    "send": send,
    "done": done,
    "approval": approval,
    "question": question,
    "error": error,
    "mic_on": lambda: mic(True),
    "mic_off": lambda: mic(False),
    "launch": launch,
    "mode_work": mode_work,
    "mode_companion": mode_companion,
    "mode_tavern": mode_tavern,
    "switch_on": lambda: switch(True),
    "switch_off": lambda: switch(False),
    "press": press,
    "thud": thud,
    "stopped": stopped,
    "settle": settle,
}

if __name__ == "__main__":
    for old in OUT.glob("*.wav"):
        if old.stem not in SOUNDS:
            old.unlink()
    for name, make in SOUNDS.items():
        write(name, make())
        print(name)
