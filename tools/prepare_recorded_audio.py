"""Edit source recordings from assets/audio/SOURCES.md for in-game playback.

Run with Python, NumPy and FFmpeg. Pass the directory containing the source clips,
named as in the recipe below. The original WAVs or the linked public MP3s work.
"""

import argparse
from pathlib import Path
import subprocess
import wave

import numpy as np


RATE = 44100
OUTPUT = Path(__file__).resolve().parents[1] / "assets" / "audio"


def read(source, name, high, low):
    file = next((source / (name + ext) for ext in (".wav", ".mp3")
                 if (source / (name + ext)).is_file()), None)
    if file is None:
        raise FileNotFoundError(f"Missing source recording: {name}")
    decoded = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", str(file), "-af", f"highpass=f={high},lowpass=f={low}",
        "-ac", "1", "-ar", str(RATE), "-f", "f32le", "-",
    ])
    return np.frombuffer(decoded, dtype="<f4")


def clip(track, start, length):
    start_frame = round(start * RATE)
    return track[start_frame:start_frame + round(length * RATE)].copy()


def taper(data, seconds):
    edge = np.linspace(0, 1, min(round(seconds * RATE), len(data) // 2))
    data[:len(edge)] *= edge
    data[-len(edge):] *= edge[::-1]
    return data


def loop(data, seconds):
    count = round(seconds * RATE)
    ramp = np.linspace(0, 1, count)
    return np.concatenate((data[count:-count], data[-count:] * (1 - ramp) + data[:count] * ramp))


def wav(name, data, rms_db=None, peak_db=-2):
    data = data - data.mean()
    peak_gain = 10 ** (peak_db / 20) / np.max(np.abs(data))
    gain = peak_gain
    if rms_db is not None:
        gain = min(gain, 10 ** (rms_db / 20) / np.sqrt(np.mean(data ** 2)))
    with wave.open(str(OUTPUT / (name + ".wav")), "wb") as file:
        file.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        file.writeframes(np.rint(data * gain * 32767).astype("<i2").tobytes())
    print(f"{name}: {len(data) / RATE:.2f} s")


def main(source):
    # Filename stem, source stem, start, length, high-pass, low-pass and target RMS.
    loops = [
        ("cars/roll_road", "asphalt", 10.0, 4.6, 110, 5700, -25),
        ("cars/roll_dirt", "dirt", 5.5, 4.4, 130, 6800, -25),
        ("cars/roll_snow", "snow", 3.1, 3.6, 115, 6800, -27),
        ("cars/gear_whine", "reverse", 1.3, 1.9, 370, 6400, -28),
        ("plane/engine_0", "c172-engine-idle", 1.1, 5.4, 35, 9500, -21),
        ("plane/engine_1", "c172-engine", 0.7, 5.8, 35, 9500, -16),
        ("plane/roll", "c172-tires-rolling-asphalt", 0.65, 4.0, 75, 6000, -24),
        ("plane/stall", "c172-stall2", 0.25, 2.25, 160, 6500, -24),
        ("plane/wind", "wind", 14.0, 7.0, 105, 6200, -25),
        ("jet/whine", "taxi", 4.2, 4.1, 190, 7000, -24),
        ("jet/roar", "flyby", 13.7, 3.8, 55, 10000, -19),
        ("jet/burner", "flyby", 17.25, 2.8, 45, 11000, -17),
    ]
    for name, take, start, length, high, low, rms in loops:
        blend = 0.035 if name.startswith("plane/engine") or name == "plane/stall" else 0.20
        wav(name, loop(clip(read(source, take, high, low), start, length), blend), rms)

    effects = [
        ("cars/shift", "stunt-gear_shift4a", 0, 0.24, 95, 9000, -8),
        ("cars/blow_off", "turbo", 2.76, 1.18, 480, 11000, -10),
        ("cars/crash", "crash", 0.0, 2.4, 42, 11000, -3),
        ("cars/glass", "glass2", 0, 0.81, 210, 12500, -6),
        ("cars/tyre_burst", "puncture", 0.04, 1.65, 100, 10500, -5),
        ("jet/boom", "sonic", 0.24, 1.04, 35, 5300, -4),
        ("swish", "swish", 4.99, 0.47, 145, 10000, -9),
        ("guns/casing_1", "clink1_0", 0, 0.28, 600, 12000, -8),
        ("guns/casing_2", "clink2", 0, 0.25, 600, 12000, -8),
        ("guns/casing_3", "clink3", 0, 0.28, 600, 12000, -8),
        ("guns/bullet_hit", "thud2", 0, 0.32, 110, 7300, -5),
        ("guns/ricochet", "bing1", 0, 0.36, 520, 11000, -7),
    ]
    for name, take, start, length, high, low, peak in effects:
        wav(name, taper(clip(read(source, take, high, low), start, length), 0.010), peak_db=peak)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    main(parser.parse_args().source)
