"""Makes the jet's sounds in assets/audio/jet/ (16-bit mono WAV).

Needs numpy, which Blender bundles:
    blender -b --factory-startup --python tools/build_jet_audio.py

All of it is synthesized (with the helpers of tools/build_plane_audio.py):
- whine: the fan and compressor, a few steady notes with their overtones and a hiss.
  jet_audio.gd raises its pitch with the engine's speed.
- roar: the exhaust tearing at the still air, a deep rushing noise that swells and sinks.
- burner: the afterburner, deeper and rougher, with the crackle of the shocks in its flame.
- boom: what arrives when the jet's shock waves pass, one from its nose and one from its
  tail a tenth of a second later (the pressure jumps up, falls steadily to as far below and
  jumps back: an N), then the rumble of it rolling away over the ground.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_plane_audio as base

base.OUT = os.path.join(base.ROOT, "assets", "audio", "jet")
RATE = base.RATE
rng = np.random.default_rng(16)
base.rng = rng


def whine():
    count = int(RATE * 2.0)
    time = np.arange(count) / RATE
    note = np.zeros(count)
    # [hertz (whole numbers of waves in the loop), how loud, how much it wavers]
    for hertz, loud, waver in ((1180.0, 0.5, 0.004), (2360.0, 1.0, 0.003), (3115.0, 0.7, 0.005), (4720.0, 0.45, 0.002), (6230.0, 0.3, 0.004)):
        phase = 2.0 * np.pi * hertz * time + waver * hertz * np.sin(2.0 * np.pi * 1.5 * time + hertz)
        note += loud * np.sin(phase) * (1.0 + 0.2 * np.sin(2.0 * np.pi * 2.5 * time + hertz * 0.01))
    hiss = base.shaped_noise(count, base.band(1500.0, 9000.0, 1.0))
    return base.level(base.level(note, 1.0) + base.level(hiss, 1.0) * 0.8, 0.11)


def swell(count, slowest, fastest):
    """How loud a rushing noise is from moment to moment: never the same twice, never still."""
    wander = base.shaped_noise(count, base.band(slowest, fastest, 1.0))
    return 1.0 + 0.45 * wander / np.abs(wander).max()


def roar():
    count = int(RATE * 3.0)
    rush = base.shaped_noise(count, lambda hertz: base.band(55.0, 1100.0, 1.0)(hertz) * (220.0 / (hertz + 220.0)) ** 0.5)
    tear = base.shaped_noise(count, base.band(700.0, 4500.0, 1.0)) * swell(count, 5.0, 40.0)
    return base.level((base.level(rush, 1.0) + base.level(tear, 1.0) * 0.3) * swell(count, 0.6, 6.0), 0.2)


def burner():
    count = int(RATE * 3.0)
    deep = base.shaped_noise(count, lambda hertz: base.band(32.0, 420.0, 1.0)(hertz) * (120.0 / (hertz + 120.0)) ** 0.5)
    # Crackle: sudden sharp bursts, a few dozen a second, each a few thousandths of a second.
    bursts = np.zeros(count)
    for at in rng.integers(0, count, 110):
        bursts[at] += rng.uniform(0.4, 1.0)
    span = np.arange(int(RATE * 0.012)) / RATE
    shape = np.zeros(count)
    shape[:len(span)] = np.exp(-span * 380.0)
    crackle = np.fft.irfft(np.fft.rfft(bursts) * np.fft.rfft(shape), count) * base.shaped_noise(count, base.band(500.0, 5000.0, 1.0))
    return base.level((base.level(deep, 1.0) + base.level(crackle, 1.0) * 0.55) * swell(count, 0.8, 22.0), 0.23)


def boom():
    count = int(RATE * 2.4)
    time = np.arange(count) / RATE
    long = 0.095
    wave = np.where(time < long, 1.0 - 2.0 * time / long, 0.0)
    wave[0] = 0.0
    # (The jumps take a thousandth of a second or so: the air smears them.)
    smear = np.exp(-0.5 * (np.arange(-60, 61) / 14.0) ** 2)
    wave = np.convolve(np.concatenate([np.zeros(200), wave])[:count], smear / smear.sum(), "same")
    rumble = base.shaped_noise(count, base.band(25.0, 180.0, 1.0))
    rumble = rumble / np.abs(rumble).max() * np.exp(-np.maximum(time - 0.1, 0.0) * 2.6) * np.clip((time - 0.02) / 0.1, 0.0, 1.0)
    echo = np.zeros(count)
    for delay, loud in ((0.31, 0.3), (0.58, 0.18), (0.97, 0.1)):
        shift = int(RATE * delay)
        echo[shift:] += wave[:count - shift] * loud
    mixed = wave + rumble * 0.5 + np.convolve(echo, np.ones(40) / 40.0, "same")
    mixed *= np.clip((time[-1] - time) / 0.3, 0.0, 1.0)
    return mixed / np.abs(mixed).max() * 0.97


base.save("whine", whine())
base.save("roar", roar())
base.save("burner", burner())
base.IMPORT = base.IMPORT.replace("edit/loop_mode=2", "edit/loop_mode=0")
base.save("boom", boom())
