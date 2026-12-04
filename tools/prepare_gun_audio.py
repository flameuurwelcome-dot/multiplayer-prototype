"""Trim, mix down and level the gun sounds (sources in assets/audio/SOURCES.md).

Uses Blender's bundled audio library and numpy, so run it with Blender:
    blender -b --factory-startup --python tools/prepare_gun_audio.py -- <firearm library folder> <reload sounds folder>

The firearm library is "Prepared SFX Library" from The Free Firearm Sound Library
(OpenGameArt, CC0). The reload folder holds the CC0 OpenGameArt reload sounds.
Writes 16-bit mono WAV files to assets/audio/guns/. The shell casing clinks are
synthesised here.
"""
import os
import sys

import aud
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "audio", "guns")
LIBRARY, RELOADS = sys.argv[sys.argv.index("--") + 1:][:2]
RATE = 44100


def load(path):
    sound = aud.Sound(path).resample(RATE, False)
    data = sound.data()  # frames x channels, float
    return data.mean(axis=1) if data.ndim == 2 else data


def onset(data, threshold=0.25):
    peak = np.abs(data).max()
    return int(np.argmax(np.abs(data) > peak * threshold))


def shape(data, start, length, fade_in=0.002, fade_out=0.4, curve=2.0):
    clip = data[max(start, 0):max(start, 0) + int(length * RATE)].copy()
    n_in = int(fade_in * RATE)
    clip[:n_in] *= np.linspace(0.0, 1.0, n_in)
    n_out = min(int(fade_out * RATE), len(clip))
    clip[-n_out:] *= np.linspace(1.0, 0.0, n_out) ** curve
    return clip


def write(name, clip, peak_db=-1.0):
    clip = clip - clip.mean()
    clip *= 10 ** (peak_db / 20.0) / max(np.abs(clip).max(), 1e-6)
    buffer = aud.Sound.buffer(clip.astype(np.float32).reshape(-1, 1), RATE)
    path = os.path.join(OUT, name + ".wav")
    buffer.write(path, rate=RATE, channels=aud.CHANNELS_MONO, format=aud.FORMAT_S16, container=aud.CONTAINER_WAV)
    envelope = [round(float(np.abs(clip[i:i + RATE // 20]).max()), 2) for i in range(0, len(clip), RATE // 20)]
    print("AUDIO", name, round(len(clip) / RATE, 2), "s, peak every 50 ms:", envelope[:24])


def shot(source, name, length, fade_out):
    data = load(os.path.join(LIBRARY, source))
    start = onset(data) - int(0.004 * RATE)
    clip = shape(data, start, length, 0.001, fade_out, 1.6)
    clip /= np.abs(clip).max()
    write(name, np.tanh(clip * 3.2) / np.tanh(3.2))  # tame the crack so the boom carries


def mechanical(source, name, threshold=0.08, lead=0.03, length=None, fade_out=0.05):
    data = load(os.path.join(RELOADS, source))
    start = max(onset(data, threshold) - int(lead * RATE), 0)
    end = len(data) - int(np.argmax(np.abs(data[::-1]) > np.abs(data).max() * 0.02))
    length = length or (end - start) / RATE + 0.03
    write(name, shape(data, start, length, 0.003, fade_out, 1.0), -3.0)


def clink(name, seed, base):
    rng = np.random.default_rng(seed)
    t = np.arange(int(0.42 * RATE)) / RATE
    clip = np.zeros_like(t)
    for ratio, gain, decay in ((1.0, 1.0, 26.0), (2.76, 0.6, 38.0), (5.40, 0.35, 55.0), (8.93, 0.2, 80.0)):
        frequency = base * ratio * rng.uniform(0.98, 1.02)
        clip += gain * np.sin(2 * np.pi * frequency * t + rng.uniform(0, 6.28)) * np.exp(-decay * t)
    # A second, quieter bounce.
    bounce = int(rng.uniform(0.07, 0.12) * RATE)
    clip[bounce:] += 0.45 * clip[:len(clip) - bounce]
    click = rng.normal(0.0, 1.0, len(t)) * np.exp(-900.0 * t)
    write(name, clip + click * 0.6, -6.0)


def low_pass(signal, amount):
    out = np.empty_like(signal)
    acc = 0.0
    for i, value in enumerate(signal):
        acc += amount * (value - acc)
        out[i] = acc
    return out


def bullet_hit(name, seed):
    """A short crack and a dull thud: a bullet hitting dirt or wood."""
    rng = np.random.default_rng(seed)
    t = np.arange(int(0.3 * RATE)) / RATE
    thud = low_pass(rng.normal(0.0, 1.0, len(t)), 0.08) * np.exp(-t * 28.0) * 4.0
    crack = rng.normal(0.0, 1.0, len(t)) * np.exp(-t * 700.0)
    write(name, thud + crack * 0.7, -4.0)


def ricochet(name, seed):
    """A metallic tick with a falling whine."""
    rng = np.random.default_rng(seed)
    t = np.arange(int(0.5 * RATE)) / RATE
    pitch = 2300.0 * np.exp(-t * 2.6) + 900.0
    whine = np.sin(np.cumsum(2 * np.pi * pitch / RATE)) * np.exp(-t * 6.0) * (1.0 - np.exp(-t * 150.0))
    tick = rng.normal(0.0, 1.0, len(t)) * np.exp(-t * 500.0)
    write(name, whine * 0.5 + tick, -5.0)


def main():
    os.makedirs(OUT, exist_ok=True)
    shot("Walther PPQ/X_39P.wav", "pistol_shot", 1.5, 1.1)
    shot("AR-15/D_32P.wav", "rifle_shot", 1.3, 1.0)
    shot("Nova/O_21P.wav", "shotgun_shot", 1.9, 1.4)
    mechanical("reload.wav", "pistol_reload")
    mechanical("assaultriflereload1_0.wav", "rifle_reload")
    mechanical("sg/ShotgunSounds/Rack.mp3", "shotgun_pump")
    mechanical("sg/ShotgunSounds/Subsequent Shells.mp3", "shotgun_shell")
    mechanical("shotguncock_0.wav", "dry_fire", 0.2, 0.005, 0.09, 0.04)
    clink("casing_1", 1, 3150.0)
    clink("casing_2", 2, 3550.0)
    clink("casing_3", 3, 2900.0)
    bullet_hit("bullet_hit", 4)
    ricochet("ricochet", 5)


main()
