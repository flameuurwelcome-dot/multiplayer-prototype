"""Derive the newer sounds from the recordings already in assets/audio (see SOURCES.md).

Needs numpy, which Blender bundles:
    blender -b --factory-startup --python tools/derive_audio.py

Writes 16-bit mono WAV files: the sniper's shot, bolt and reload, the Admin Gun's short
crack, a scope click, the nuke and the basketball net.
"""
import os
import wave

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AUDIO = os.path.join(ROOT, "assets", "audio")
RATE = 44100
rng = np.random.default_rng(11)


def load(name):
    with wave.open(os.path.join(AUDIO, name + ".wav")) as w:
        data = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float64) / 32768.0
        rate = w.getframerate()
    if rate != RATE:
        data = np.interp(np.arange(0, len(data), rate / RATE), np.arange(len(data)), data)
    return data


def speed(data, factor):
    """Play faster (factor > 1: shorter and higher) or slower."""
    return np.interp(np.arange(0, len(data) - 1, factor), np.arange(len(data)), data)


def lowpass(data, cutoff):
    a = 1.0 - np.exp(-2.0 * np.pi * cutoff / RATE)
    out = np.empty_like(data)
    level = 0.0
    for i, x in enumerate(data):
        level += a * (x - level)
        out[i] = level
    return out


def fade(data, fade_in=0.002, fade_out=0.05, curve=1.6):
    data = data.copy()
    n = min(int(fade_in * RATE), len(data))
    data[:n] *= np.linspace(0.0, 1.0, n)
    n = min(int(fade_out * RATE), len(data))
    data[-n:] *= np.linspace(1.0, 0.0, n) ** curve
    return data


def mix(*parts):
    """Each part is (samples, start in seconds, gain)."""
    length = max(int(start * RATE) + len(data) for data, start, _ in parts)
    out = np.zeros(length)
    for data, start, gain in parts:
        at = int(start * RATE)
        out[at:at + len(data)] += data * gain
    return out


def write(name, data, peak_db=-1.0, rate=RATE):
    data = data - data.mean()
    data = data * (10 ** (peak_db / 20.0) / max(np.abs(data).max(), 1e-6))
    if rate != RATE:
        data = np.interp(np.arange(0, len(data), RATE / rate), np.arange(len(data)), data)
    with wave.open(os.path.join(AUDIO, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes((np.clip(data, -1.0, 1.0) * 32767.0).astype(np.int16).tobytes())
    print("AUDIO", name, round(len(data) / rate, 2), "s")


def noise(seconds):
    return rng.standard_normal(int(seconds * RATE))


# Sniper: the rifle's crack played lower, the shotgun's body under it, and a long tail.
rifle = load("guns/rifle_shot")
shotgun = load("guns/shotgun_shot")
tail = lowpass(noise(1.9), 900.0) * np.exp(-np.linspace(0.0, 6.5, int(1.9 * RATE)))
shot = mix((speed(rifle, 0.74), 0.0, 1.0), (speed(shotgun, 0.82), 0.0, 0.7), (tail, 0.03, 0.5))
write("guns/sniper_shot", fade(np.tanh(shot * 2.2), 0.001, 0.6))

# Bolt: the pump's two clacks, tighter and brighter, spread over the bolt's stroke.
pump = load("guns/shotgun_pump")
half = len(pump) // 2
write("guns/sniper_bolt", mix((fade(speed(pump[:half], 1.45)), 0.10, 0.8), (fade(speed(pump[half:], 1.35)), 0.55, 1.0)), -4.0)

# Reload: magazine out, pause, magazine in (the bolt has its own sound).
reload_sound = load("guns/rifle_reload")
out_part = fade(reload_sound[:int(0.42 * RATE)], 0.002, 0.08)
in_part = fade(reload_sound[int(0.5 * RATE):int(0.92 * RATE)], 0.01, 0.1)
write("guns/sniper_reload", mix((speed(out_part, 0.92), 0.12, 1.0), (speed(in_part, 0.9), 1.08, 1.0)), -3.0)

# Admin Gun: a clipped, higher pistol crack that can repeat twenty times a second.
pistol = load("guns/pistol_shot")
write("guns/admin_shot", fade(speed(pistol, 1.32)[:int(0.16 * RATE)], 0.0005, 0.11, 2.2), -4.0)

# Scope: two small ticks.
tick = fade(speed(load("guns/dry_fire"), 1.7), 0.0005, 0.03)
write("guns/scope", mix((tick, 0.0, 0.7), (tick, 0.055, 1.0)), -9.0)

# Nuke: the bomb's crack, the same blast slowed into a roar, and a long rolling rumble.
blast = load("bomb-blast")
rumble = lowpass(lowpass(noise(8.0), 140.0), 140.0)
rumble *= np.exp(-np.linspace(0.0, 4.2, len(rumble))) * (1.0 + 0.35 * np.sin(np.linspace(0.0, 60.0, len(rumble))))
roar = lowpass(speed(blast, 0.36), 1800.0)
nuke = mix((speed(blast, 0.8), 0.0, 0.9), (roar, 0.05, 1.0), (rumble / np.abs(rumble).max(), 0.1, 1.1))
write("nuke", fade(np.tanh(nuke * 1.8), 0.001, 2.5), -0.5, 22050)

# Basketball net: a short airy swish.
swish = noise(0.34)
swish = (swish - lowpass(swish, 1800.0)) * np.sin(np.linspace(0.0, np.pi, len(swish))) ** 1.5
write("swish", lowpass(swish, 7000.0), -8.0, 22050)
