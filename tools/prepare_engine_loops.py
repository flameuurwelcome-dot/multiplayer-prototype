"""Rebuild the car engine WAVs from the Freesound originals in a download folder.

    python3 tools/prepare_engine_loops.py ~/Downloads

Requires FFmpeg, NumPy and SciPy. The recordings and their credits are in
assets/audio/SOURCES.md. Each range identifies a clean take and the harmonic
used to measure its RPM. The four output RPMs match car_audio.gd.
"""
import argparse
from functools import lru_cache
from pathlib import Path
import subprocess
import wave

import numpy as np
from scipy import signal

RATE = 44100
LAYERS = (950, 1800, 3300, 5600)
OUT = Path(__file__).resolve().parents[1] / "assets" / "audio" / "cars"
# Pairs are coast and load. Each take is (Freesound ID, start, end, Hz, harmonic).
TAKES = {
    "v8": (
        ((585215, 1.50, 3.20, 56, 8), (585215, 5.70, 7.30, 56, 8)),
        ((637181, 36.45, 37.45, 115, 8), (637181, 34.50, 35.15, 118, 8)),
        ((465453, 33.33, 34.01, 242, 8), (465453, 41.00, 41.80, 215, 8)),
        ((465453, 50.31, 50.86, 375, 8), (585215, 8.95, 9.46, 186, 4)),
    ),
    "i6": (
        ((614700, 7.00, 10.00, 32.5, 4), (614700, 20.00, 22.20, 35.2, 4)),
        ((496171, 28.85, 29.68, 98, 6), (614700, 16.00, 17.25, 94, 6)),
        ((496171, 27.65, 28.35, 172, 6), (496171, 11.80, 13.40, 161, 6)),
        ((496171, 26.15, 27.00, 302, 6), (496171, 22.45, 23.75, 316, 6)),
    ),
}


@lru_cache(maxsize=None)
def recording(folder, sound_id):
    path = next((item for item in folder.glob(f"{sound_id}__*") if item.suffix != ".part"), None)
    if path is None:
        raise FileNotFoundError(f"Download Freesound {sound_id} to {folder}.")
    filters = "highpass=f=26"
    if sound_id == 496171:
        filters += ",lowpass=f=3900"  # Tame high-frequency dyno hiss while retaining the engine note.
    raw = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", str(path), "-ac", "1", "-ar", str(RATE),
        "-af", filters, "-f", "f32le", "-",
    ])
    return np.frombuffer(raw, dtype="<f4")


def cut_loop(samples, start, end, tone_hz, harmonic, rpm):
    padding = round(0.12 * RATE)
    first = round(start * RATE)
    last = round(end * RATE)
    samples = samples[first - padding:last + padding]
    # Track the engine harmonic and remove the RPM sweep from the recorded waveform.
    band = signal.butter(2, [tone_hz * 0.80, tone_hz * 1.28], "bandpass", fs=RATE, output="sos")
    phase = np.unwrap(np.angle(signal.hilbert(signal.sosfiltfilt(band, samples)))) / (2 * np.pi)
    points = np.arange(padding, samples.size - padding)
    smooth = np.polynomial.Polynomial.fit(points, phase[points], 2)(points)
    turns = smooth / harmonic
    source_rpm = np.diff(turns) * RATE * 120
    assert np.all(source_rpm > 0) and 0.65 < rpm / np.median(source_rpm) < 1.5, (start, end, source_rpm)

    start_turn = np.ceil(turns[0])
    fade_turns = max(1, round(rpm * 0.07 / 120))
    length_turns = int(np.floor(turns[-1] - start_turn)) - fade_turns
    assert length_turns >= 4, (start, end, length_turns)
    length = round(length_turns * RATE * 120 / rpm)
    fade = round(fade_turns * RATE * 120 / rpm)
    output_turns = start_turn + np.arange(length + fade) * length_turns / length
    positions = np.interp(output_turns, turns, points)
    aligned = np.interp(positions, np.arange(samples.size), samples)
    # Crossfade the wrap using whole four-stroke cycles to keep the exhaust note in phase.
    blend = 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, fade))
    aligned[:fade] = aligned[length:] * (1 - blend) + aligned[:fade] * blend
    return aligned[:length] - aligned[:length].mean()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("downloads", type=Path)
    folder = parser.parse_args().downloads
    prepared = {}
    for engine, layers in TAKES.items():
        for index, (rpm, takes) in enumerate(zip(LAYERS, layers, strict=True)):
            for load, (source, *take) in zip(("off", "on"), takes, strict=True):
                name = f"{engine}_{index}_{load}.wav"
                samples = cut_loop(recording(folder, source), *take, rpm)
                rms = np.sqrt(np.mean(samples ** 2))
                assert rms > 0.001
                target = 0.10 if load == "off" else 0.13
                samples *= min(target / rms, 0.67 / np.max(np.abs(samples)))
                wrap_step = abs(samples[0] - samples[-1])
                assert wrap_step <= max(0.025, np.percentile(np.abs(np.diff(samples)), 99.5)), name
                prepared[name] = samples
    for name, samples in prepared.items():
        with wave.open(str(OUT / name), "wb") as wav:
            wav.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
            wav.writeframes(np.round(samples * 32767).astype("<i2").tobytes())
        print(f"{name}: {len(samples) / RATE:.2f} s, peak {np.max(np.abs(samples)):.3f}")


if __name__ == "__main__":
    main()
