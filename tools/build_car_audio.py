"""Makes the cars' sounds in assets/audio/cars/ (16-bit mono WAV, with looping import settings).

Needs numpy, which Blender bundles:
    python tools/build_car_audio.py --fetch SOURCE_DIR          downloads the tyre squeal recording
    blender -b --factory-startup --python tools/build_car_audio.py -- SOURCE_DIR
    blender -b --factory-startup --python tools/build_car_audio.py -- SOURCE_DIR --only crash

Engines are synthesized. Each cylinder's firing is a pulse, heard as it is and ringing
through a few fixed resonances (the exhaust and intake); cylinders and firings differ a
little, and noise rides on the pulses. Every engine gets three loops at rising revs, each on and off the
throttle; car_audio.gd plays them faster or slower to follow the rev counter. Every loop
is LOOP seconds long, holds a whole number of engine cycles and starts on the same firing,
so loops started together stay in step however the revs change and can be mixed freely.
The rolling noises, the reverse gear's whine, the gear change and the turbo's blow-off are
synthesized too, and so are the crash, the breaking glass and the tyre burst. The tyre
squeal is a recording (see assets/audio/SOURCES.md).
"""
import os
import sys
import urllib.request
import wave

SQUEAL = ("https://opengameart.org/sites/default/files/tires_squal_loop.wav", "tires_squal_loop.wav")

if "--fetch" in sys.argv:
    folder = sys.argv[sys.argv.index("--fetch") + 1]
    os.makedirs(folder, exist_ok=True)
    with urllib.request.urlopen(urllib.request.Request(SQUEAL[0], headers={"User-Agent": "asset-fetch/1.0"})) as reply:
        open(os.path.join(folder, SQUEAL[1]), "wb").write(reply.read())
    sys.exit(0)

import numpy as np  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "audio", "cars")
SOURCE = sys.argv[sys.argv.index("--") + 1]
RATE = 44100
rng = np.random.default_rng(1977)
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
edit/loop_mode=%d
edit/loop_begin=0
edit/loop_end=-1
compress/mode=2
"""

# revs each engine loop is made at; car_audio.gd has the same numbers. Multiples of 100,
# so that LOOP seconds hold a whole number of cycles.
LAYERS = [1100.0, 2600.0, 5600.0]
LOOP = 2.4
ENGINES = {
    # A flat-crank V8: evenly spaced firings, a hard-edged, high note.
    "v8": {
        "fire": [0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875],
        "cylinders": [1.0, 0.84, 0.95, 0.78, 1.0, 0.9, 0.82, 0.96],
        # resonance Hz, weight off the throttle, weight on it, ring time in seconds
        "rings": [(95, 1.0, 1.0, 0.022), (210, 0.8, 0.9, 0.012), (480, 0.45, 0.75, 0.006), (1050, 0.18, 0.5, 0.0035),
                  (2300, 0.05, 0.26, 0.002), (3900, 0.01, 0.1, 0.0012)],
        "hiss": 0.3, "whistle": 0.0,
    },
    # A turbocharged straight six: smoother and lower, with the turbo's whistle under load.
    "i6": {
        "fire": [0.0, 1 / 6, 2 / 6, 3 / 6, 4 / 6, 5 / 6],
        "cylinders": [1.0, 0.9, 0.8, 0.97, 0.85, 0.92],
        "rings": [(80, 1.0, 1.0, 0.03), (170, 0.85, 0.95, 0.016), (360, 0.45, 0.7, 0.008), (800, 0.16, 0.4, 0.004),
                  (1700, 0.04, 0.2, 0.0025), (3000, 0.01, 0.06, 0.0015)],
        "hiss": 0.45, "whistle": 0.05,
    },
}


def save(name, data, loop):
    os.makedirs(OUT, exist_ok=True)
    data = np.asarray(data, dtype=np.float64)
    path = os.path.join(OUT, name + ".wav")
    with wave.open(path, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes((np.clip(data, -1.0, 1.0) * 32767.0).astype("<i2").tobytes())
    with open(path + ".import", "w", newline="\n") as settings:
        settings.write(IMPORT % (2 if loop else 1))
    spectrum = np.abs(np.fft.rfft(data)) ** 2
    hertz = np.fft.rfftfreq(len(data), 1.0 / RATE)
    middle = float((spectrum * hertz).sum() / max(spectrum.sum(), 1e-12))
    shares = [100.0 * spectrum[(hertz >= low) & (hertz < high)].sum() / spectrum.sum() for low, high in ((0, 150), (150, 600), (600, 2000), (2000, 22050))]
    print("AUDIO %-12s %.2f s  peak %.2f  rms %.3f  loudest at %4.0f Hz  centre %5.0f Hz  below 150 Hz %2.0f%%  to 600 %2.0f%%  to 2000 %2.0f%%  above %2.0f%%  seam %.3f" % (
        name, len(data) / RATE, np.abs(data).max(), np.sqrt((data * data).mean()), hertz[spectrum.argmax()], middle, *shares, abs(data[0] - data[-1])))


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


def engine(spec, revs):
    """One engine at steady revs: returns its loop off the throttle and on it."""
    count = int(round(LOOP * RATE))
    cycles = int(round(revs * LOOP / 120.0))  # in one cycle (two turns) every cylinder fires once
    cycle = LOOP / cycles
    firing_hertz = len(spec["fire"]) / cycle
    firings = np.zeros(count)
    for turn in range(cycles):
        for cylinder, part in enumerate(spec["fire"]):
            strength = spec["cylinders"][cylinder] * (1.0 + rng.normal(0.0, 0.05))
            at = ((turn + part) * cycle * (1.0 + rng.normal(0.0, 0.0015))) * RATE % count
            first = int(at)
            firings[first % count] += strength * (1.0 - (at - first))
            firings[(first + 1) % count] += strength * (at - first)
    time = np.arange(int(0.2 * RATE)) / RATE
    hertz = np.maximum(np.fft.rfftfreq(count, 1.0 / RATE), 1.0)
    # What lies well below the firing rate is the cylinders' unevenness: keep it as a burble, not a hum.
    lumps = 1.0 / np.sqrt(1.0 + (0.6 * firing_hertz / hertz) ** 4)
    noise = shaped_noise(count, band(500.0, 4200.0))
    hiss = shaped_noise(count, band(900.0, 6500.0))
    hiss = hiss / np.sqrt((hiss * hiss).mean())
    loops = []
    for load in (0.0, 1.0):
        ring = np.zeros(len(time))
        for at, idle, loaded, seconds in spec["rings"]:
            ring += (idle + (loaded - idle) * load) * np.exp(-time / seconds) * np.sin(2.0 * np.pi * at * time)
        note = np.fft.irfft(np.fft.rfft(wrap_filter(firings, ring)) * lumps, count)
        # The firings themselves give the engine its pitch: a soft bump off the throttle, a sharper crack on it.
        width = max(int((0.7 - 0.35 * load) / firing_hertz * RATE), 4)
        crack = wrap_filter(firings, 0.5 - 0.5 * np.cos(2.0 * np.pi * np.arange(width) / width))
        crack = crack - crack.mean()
        # The rush of gas with each firing, and a steadier hiss from the intake.
        rush = noise * wrap_filter(firings, np.exp(-time / (0.004 + 0.006 * (1.0 - load))))
        note = note / np.sqrt((note * note).mean()) * 0.7 + crack / np.sqrt((crack * crack).mean()) * (0.4 + 0.5 * load) * min(1.0, revs / 3000.0)
        rush = rush / np.sqrt((rush * rush).mean())
        sound = note + rush * (0.1 + 0.3 * load) + hiss * spec["hiss"] * (0.04 + 0.1 * load) * (revs / LAYERS[-1])
        if spec["whistle"] > 0.0 and load > 0.5:
            turns = round(3400.0 * (revs / LAYERS[-1]) ** 0.5 * LOOP)  # a whole number of waves, so it loops
            sound = sound + spec["whistle"] * (revs / LAYERS[-1]) * np.sin(2.0 * np.pi * turns * np.arange(count) / count)
        # Under load the exhaust note is driven harder and its edges square off.
        drive = 0.55 + 1.3 * load
        sound = np.tanh(sound * drive)
        loops.append(level(sound - sound.mean(), 0.2))
    return loops


def rolling(kind):
    count = RATE * 2
    time = np.arange(count) / RATE
    if kind == "road":
        # A tyre on a hard road: a low roar with a little higher hiss.
        sound = shaped_noise(count, lambda hertz: band(60.0, 700.0)(hertz) * (120.0 / hertz) ** 0.35 + 0.12 * band(900.0, 3000.0)(hertz))
        swell = 1.0 + 0.12 * np.sin(2.0 * np.pi * 1.5 * time) + 0.08 * np.sin(2.0 * np.pi * 3.5 * time + 1.0)
        return level(sound * swell, 0.16)
    if kind == "dirt":
        # Loose ground: a rougher rumble and stones thrown against the car.
        sound = shaped_noise(count, band(50.0, 450.0)) * 1.3 + shaped_noise(count, band(300.0, 2600.0, 1.5)) * 0.6
        stones = np.zeros(count)
        for at in rng.integers(0, count, 150):
            stones[at] += rng.uniform(0.3, 1.0)
        tick = np.arange(int(0.03 * RATE)) / RATE
        ping = np.exp(-tick / 0.004) * np.sin(2.0 * np.pi * 1900.0 * tick) + 0.6 * np.exp(-tick / 0.008) * np.sin(2.0 * np.pi * 700.0 * tick)
        grain = 0.75 + 0.25 * np.abs(shaped_noise(count, band(6.0, 30.0)))
        return level(sound / np.sqrt((sound * sound).mean()) * grain + wrap_filter(stones, ping) * 1.4, 0.16)
    # Snow: a soft, squeaking crunch.
    crunch = np.abs(shaped_noise(count, band(8.0, 26.0)))
    crunch = crunch / crunch.max()
    sound = shaped_noise(count, band(140.0, 1100.0, 1.5)) * (0.35 + 0.65 * crunch) + 0.12 * shaped_noise(count, band(1800.0, 4200.0)) * crunch ** 2
    return level(sound, 0.14)


def whine():
    """Straight-cut gears: a clear tone with the faint beat of the teeth meshing."""
    count = RATE
    time = np.arange(count) / RATE
    beat = 1.0 + 0.16 * np.sin(2.0 * np.pi * 23.0 * time) + 0.06 * np.sin(2.0 * np.pi * 46.0 * time)
    sound = np.zeros(count)
    for harmonic, weight in ((1, 1.0), (2, 0.5), (3, 0.28), (4, 0.1)):
        sound += weight * np.sin(2.0 * np.pi * 460.0 * harmonic * time + 0.25 * harmonic * np.sin(2.0 * np.pi * 23.0 * time))
    return level(sound * beat + 0.15 * shaped_noise(count, band(700.0, 2500.0)), 0.18)


def shift():
    """A gear going in: a thump in the driveline and the click of the lever."""
    time = np.arange(int(0.16 * RATE)) / RATE
    thump = np.exp(-time / 0.022) * np.sin(2.0 * np.pi * 105.0 * time) + 0.5 * np.exp(-time / 0.012) * np.sin(2.0 * np.pi * 240.0 * time)
    click = rng.normal(size=len(time)) * np.exp(-time / 0.0025)
    late = np.roll(rng.normal(size=len(time)) * np.exp(-time / 0.002), int(0.045 * RATE)) * (time > 0.045)
    sound = thump + 0.35 * click + 0.25 * late
    return sound / np.abs(sound).max() * 0.8 * np.minimum(1.0, (time[-1] - time) / 0.02)


def blow_off():
    """The turbo letting its pressure go when the driver lifts off."""
    count = int(0.55 * RATE)
    time = np.arange(count) / RATE
    hiss = shaped_noise(count, band(1500.0, 7000.0, 1.5))
    lower = shaped_noise(count, band(600.0, 2200.0, 1.5))
    fade = np.clip(time / 0.012, 0.0, 1.0) * np.exp(-time / 0.16)
    flutter = 1.0 - 0.45 * (0.5 + 0.5 * np.sin(2.0 * np.pi * 34.0 * time)) * np.clip((time - 0.08) / 0.1, 0.0, 1.0)
    sound = (hiss * np.exp(-time / 0.12) + lower * (1.0 - np.exp(-time / 0.1))) * fade * flutter
    return sound / np.abs(sound).max() * 0.7 * np.minimum(1.0, (time[-1] - time) / 0.03)


def squeal():
    """The recorded tyre squeal, at the game's sample rate and with its ends joined smoothly."""
    with open(os.path.join(SOURCE, SQUEAL[1]), "rb") as file:
        raw = file.read()
    start = raw.index(b"data") + 8
    bytes_ = np.frombuffer(raw[start:start + (len(raw) - start) // 3 * 3], dtype=np.uint8).reshape(-1, 3).astype(np.int32)
    samples = bytes_[:, 0] | (bytes_[:, 1] << 8) | (bytes_[:, 2] << 16)
    samples = np.where(samples >= 1 << 23, samples - (1 << 24), samples) / float(1 << 23)
    sound = np.interp(np.arange(0, len(samples) - 1, 96000.0 / RATE), np.arange(len(samples)), samples)
    blend = int(0.08 * RATE)
    ramp = np.linspace(0.0, 1.0, blend)
    sound[:blend] = sound[:blend] * ramp + sound[-blend:] * (1.0 - ramp)
    return level(sound[:-blend], 0.2)


def one_shot(seconds, seed):
    """A time axis and a random source of its own, so that one sound can be remade alone."""
    return np.arange(int(seconds * RATE)) / RATE, np.random.default_rng(seed)


def filtered(noise, shape):
    hertz = np.fft.rfftfreq(len(noise), 1.0 / RATE)
    return np.fft.irfft(np.fft.rfft(noise) * shape(np.maximum(hertz, 1.0)), len(noise))


def crash():
    """Bodywork giving way: a thump, sheet metal crunching in bursts, panels ringing."""
    time, random = one_shot(1.0, 31)
    thump = np.sin(2.0 * np.pi * (48.0 * time + 26.0 * 0.07 * (1.0 - np.exp(-time / 0.07)))) * np.exp(-time / 0.085)
    grains = np.zeros(len(time))
    for start in np.sort(random.uniform(0.0, 0.42, 22)):
        after = np.clip(time - start, 0.0, None)
        grains += (time >= start) * random.uniform(0.4, 1.0) * np.exp(-start / 0.2) * np.exp(-after / random.uniform(0.012, 0.05))
    crunch = filtered(random.normal(size=len(time)), band(350.0, 5200.0, 1.5)) * grains
    ring = np.zeros(len(time))
    for start, pitch, life in ((0.0, 212.0, 0.16), (0.0, 387.0, 0.12), (0.03, 655.0, 0.09), (0.08, 934.0, 0.07), (0.13, 1410.0, 0.05), (0.2, 520.0, 0.1)):
        after = np.clip(time - start, 0.0, None)
        ring += (time >= start) * np.exp(-after / life) * np.sin(2.0 * np.pi * pitch * after + random.uniform(0.0, 6.28))
    rattle = filtered(random.normal(size=len(time)), band(1800.0, 9000.0, 1.5)) * np.exp(-time / 0.3) * (0.5 + 0.5 * np.sin(2.0 * np.pi * 23.0 * time)) ** 4
    sound = 0.9 * thump + 1.5 * crunch / np.abs(crunch).max() + 0.22 * ring + 0.25 * rattle / np.abs(rattle).max()
    return np.tanh(sound / np.abs(sound).max() * 1.6) / np.tanh(1.6) * 0.92 * np.minimum(1.0, (time[-1] - time) / 0.12)


def glass():
    """A window going: the crack, then pieces ringing as they scatter."""
    time, random = one_shot(0.9, 32)
    crack = filtered(random.normal(size=len(time)), band(2200.0, 12000.0, 1.5)) * (np.exp(-time / 0.012) + 0.35 * np.exp(-time / 0.09))
    pieces = np.zeros(len(time))
    for start in np.sort(random.uniform(0.0, 0.5, 46) ** 1.6 * 1.3):
        after = np.clip(time - start, 0.0, None)
        pitch = random.uniform(2300.0, 9500.0)
        pieces += (time >= start) * random.uniform(0.3, 1.0) * np.exp(-start / 0.25) * np.exp(-after / random.uniform(0.008, 0.045)) * np.sin(2.0 * np.pi * pitch * after)
    sound = crack / np.abs(crack).max() + 0.8 * pieces / np.abs(pieces).max()
    return sound / np.abs(sound).max() * 0.85 * np.minimum(1.0, (time[-1] - time) / 0.1)


def burst():
    """A tyre letting go: a bang, then the air rushing out."""
    time, random = one_shot(0.6, 33)
    bang = np.sin(2.0 * np.pi * (95.0 * time + 60.0 * 0.03 * (1.0 - np.exp(-time / 0.03)))) * np.exp(-time / 0.045)
    snap = filtered(random.normal(size=len(time)), band(500.0, 6000.0, 1.5)) * np.exp(-time / 0.02)
    hiss = filtered(random.normal(size=len(time)), band(1500.0, 8000.0, 1.5)) * np.exp(-time / 0.14) * np.clip(time / 0.02, 0.0, 1.0)
    sound = bang + 0.9 * snap / np.abs(snap).max() + 0.4 * hiss / np.abs(hiss).max()
    return np.tanh(sound / np.abs(sound).max() * 1.5) / np.tanh(1.5) * 0.9 * np.minimum(1.0, (time[-1] - time) / 0.08)


# "--only crash" (after the source folder) makes just the three crash sounds again.
if "--only" not in sys.argv:
    for name, spec in ENGINES.items():
        for index, revs in enumerate(LAYERS):
            off, on = engine(spec, revs)
            save("%s_%d_off" % (name, index), off, True)
            save("%s_%d_on" % (name, index), on, True)
    for kind in ("road", "dirt", "snow"):
        save("roll_" + kind, rolling(kind), True)
    save("gear_whine", whine(), True)
    save("shift", shift(), False)
    save("blow_off", blow_off(), False)
    save("squeal", squeal(), True)
save("crash", crash(), False)
save("glass", glass(), False)
save("tyre_burst", burst(), False)
