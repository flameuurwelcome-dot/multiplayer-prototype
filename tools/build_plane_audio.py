"""Makes the aeroplane's sounds in assets/audio/plane/ (16-bit mono WAV, looping).

Needs numpy, which Blender bundles:
    blender -b --factory-startup --python tools/build_plane_audio.py

All of it is synthesized. The engine is a flat four that fires twice a turn of the
propeller, so the exhaust and the two blades beat at the same pitch: each firing is a pulse
ringing through a few fixed resonances, cylinders differ a little, and the blades' rush of
air rides on it, louder twice a turn. There are three loops at rising revs (LAYERS;
plane_audio.gd has the same numbers and plays them faster or slower to follow the rev
counter). Every loop is LOOP seconds long, holds a whole number of engine cycles and starts
on the same firing, so loops started together stay in step and can be mixed freely.
The wind over the airframe is shaped noise, and the stall warning is the reed horn a
Cessna has in its wing: a harsh note that wavers.
"""
import os
import wave

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "audio", "plane")
RATE = 44100
LOOP = 2.0
LAYERS = [600.0, 1500.0, 2400.0]
rng = np.random.default_rng(172)
IMPORT = """[remap]

importer="wav"
type="AudioStreamWAV"

[params]

force/8_bit=false
force/mono=false
force/max_rate=false
force/max_rate_hz=44100
edit/trim=false
edit/normalize=false
edit/loop_mode=2
edit/loop_begin=0
edit/loop_end=-1
compress/mode=2
"""


def save(name, data):
    os.makedirs(OUT, exist_ok=True)
    data = np.asarray(data, dtype=np.float64)
    path = os.path.join(OUT, name + ".wav")
    with wave.open(path, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes((np.clip(data, -1.0, 1.0) * 32767.0).astype("<i2").tobytes())
    with open(path + ".import", "w", newline="\n") as settings:
        settings.write(IMPORT)
    spectrum = np.abs(np.fft.rfft(data)) ** 2
    hertz = np.fft.rfftfreq(len(data), 1.0 / RATE)
    shares = [100.0 * spectrum[(hertz >= low) & (hertz < high)].sum() / spectrum.sum() for low, high in ((0, 150), (150, 600), (600, 2000), (2000, 22050))]
    print("AUDIO %-10s %.2f s  peak %.2f  rms %.3f  loudest at %4.0f Hz  below 150 Hz %2.0f%%  to 600 %2.0f%%  to 2000 %2.0f%%  above %2.0f%%  seam %.3f" % (
        name, len(data) / RATE, np.abs(data).max(), np.sqrt((data * data).mean()), hertz[spectrum.argmax()], *shares, abs(data[0] - data[-1])))


def level(data, rms):
    """Scales to a loudness, then rounds off any peaks that would clip."""
    data = data * (rms / max(np.sqrt((data * data).mean()), 1e-9))
    return np.tanh(data * 1.4) / 1.4 * 1.25 if np.abs(data).max() > 0.9 else data


def shaped_noise(count, shape):
    """Noise that repeats seamlessly, with `shape(hertz)` giving how loud each pitch is."""
    spectrum = np.fft.rfft(rng.normal(size=count))
    hertz = np.fft.rfftfreq(count, 1.0 / RATE)
    return np.fft.irfft(spectrum * shape(np.maximum(hertz, 1.0)), count)


def band(low, high, slope=2.0):
    return lambda hertz: 1.0 / (1.0 + (low / hertz) ** (2 * slope)) ** 0.5 / (1.0 + (hertz / high) ** (2 * slope)) ** 0.5


def wrap_filter(data, kernel):
    """Runs a sound through a filter so that what rings past the end comes back in at the start."""
    count = len(data)
    folded = np.zeros(count)
    for start in range(0, len(kernel), count):
        piece = kernel[start:start + count]
        folded[:len(piece)] += piece
    return np.fft.irfft(np.fft.rfft(data) * np.fft.rfft(folded), count)


def engine(revs):
    count = int(RATE * LOOP)
    time = np.arange(count) / RATE
    firings = int(round(revs / 60.0 * LOOP * 2.0))
    hard = revs / LAYERS[-1]
    pulses = np.zeros(count)
    for firing in range(firings):
        # Four cylinders, each a little different, and no two firings quite alike.
        strength = [1.0, 0.84, 0.93, 0.78][firing % 4] * (1.0 + 0.06 * rng.normal())
        at = (firing + 0.012 * rng.normal()) / firings * count
        whole = int(np.floor(at)) % count
        part = at - np.floor(at)
        pulses[whole] += strength * (1.0 - part)
        pulses[(whole + 1) % count] += strength * part
    ring = np.arange(int(RATE * 0.5)) / RATE
    kernel = np.zeros(len(ring))
    # The exhaust pipe, the cowling and the airframe: [hertz, how fast it dies away, how loud]
    for hertz, decay, loud in ((88.0, 45.0, 1.0), (176.0, 70.0, 0.7), (310.0, 110.0, 0.45), (540.0, 190.0, 0.3), (980.0, 320.0, 0.16 + 0.1 * hard)):
        kernel += loud * np.exp(-ring * decay) * np.sin(2.0 * np.pi * hertz * ring)
    exhaust = wrap_filter(pulses, kernel)
    # The blades: a rush of air twice a turn, more of it the faster they go.
    beat = 0.5 + 0.5 * np.cos(2.0 * np.pi * (revs / 30.0) * time)
    rush = shaped_noise(count, band(180.0, 2600.0, 1.0)) * (0.35 + 0.65 * beat ** 3)
    hiss = shaped_noise(count, band(900.0, 6000.0, 1.0))
    mixed = level(exhaust, 1.0) + level(rush, 1.0) * (0.25 + 0.75 * hard * hard) + level(hiss, 1.0) * 0.12 * hard
    return level(mixed, 0.2)


def wind():
    count = int(RATE * LOOP * 2)
    slow = 1.0 + 0.25 * np.sin(2.0 * np.pi * np.arange(count) / count * 3.0 + 1.0)
    return level(shaped_noise(count, lambda hertz: band(120.0, 1800.0, 1.0)(hertz) * (300.0 / (hertz + 300.0)) ** 0.5) * slow, 0.16)


def horn():
    count = int(RATE * 1.0)
    time = np.arange(count) / RATE
    # A reed: a buzz rich in overtones, wavering a few times a second (whole waves in the loop).
    pitch = 420.0
    waver = 1.0 + 0.012 * np.sin(2.0 * np.pi * 6.0 * time)
    phase = 2.0 * np.pi * pitch * np.cumsum(waver) / RATE
    phase *= round(pitch) * 2.0 * np.pi / phase[-1] * (count - 1) / count
    note = np.zeros(count)
    for overtone in range(1, 14):
        note += np.sin(phase * overtone + 0.7 * overtone) / overtone ** 0.8
    return level(note * (0.85 + 0.15 * np.sin(2.0 * np.pi * 6.0 * time)), 0.15)


if __name__ == "__main__": # (tools/build_jet_audio.py borrows the functions above)
    for index, revs in enumerate(LAYERS):
        save("engine_%d" % index, engine(revs))
    save("wind", wind())
    save("stall", horn())
