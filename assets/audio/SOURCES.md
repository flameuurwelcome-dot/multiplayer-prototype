# Sound credits

- GboxMikeFozzy, [Footsteps](https://opengameart.org/content/footsteps-0), CC0. Recording 03 converted to mono WAV.
- Ogrebane, [Wood and Metal Sound Effects: Volume 2](https://opengameart.org/content/wood-and-metal-sound-effects-volume-2), CC0. Wood 2 converted to mono WAV for the ball impact. A trimmed and filtered copy is used for other prop impacts.
- artisticdude, [Swishes Sound Pack](https://opengameart.org/content/swishes-sound-pack), CC0. Swish 4 converted to mono WAV.
- Kenney, [51 UI sound effects](https://opengameart.org/content/51-ui-sound-effects-buttons-switches-and-clicks), CC0. A switch and a click converted to mono WAV.
- Superex1110, [Sharp Explosion, Lots of Debris.wav](https://freesound.org/people/Superex1110/sounds/77535/), [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/). Trimmed, equalized, faded, and peak-limited for the in-game bomb.
- qubodup (Iwan Gabovitch), [Blow Up Sound](https://freesound.org/people/qubodup/sounds/855896/), CC0. A low-passed excerpt of Seaman Kelly Meyer’s AFN Okinawa recording adds a short bass body.
- SamsterBirdies, [Large explosion](https://freesound.org/people/SamsterBirdies/sounds/592000/), CC0. A low-passed excerpt adds the longer boom tail.
- Ben Jaszczak, Brian Nelson, Kevin Heras and Matthew Nanney, [The Free Firearm Sound Library](https://opengameart.org/content/the-free-firearm-sound-library), CC0. From the Prepared SFX Library: Walther PPQ X_39P (pistol), AR-15 D_32P (rifle) and Nova O_21P (shotgun), trimmed, faded and soft-clipped by `tools/prepare_gun_audio.py`.
- SpringySpringo, [Gun reload sounds](https://opengameart.org/content/gun-reload-sounds), CC0. The assault rifle reload and the shotgun cock (trimmed for the dry fire click).
- zer0_sol, [Handgun Reload Sound Effect](https://opengameart.org/content/handgun-reload-sound-effect) and [Shotgun Reload Sound effects](https://opengameart.org/content/shotgun-reload-sound-effects), CC0. The pistol reload, the pump rack and loading a shell.
- The sniper's shot, bolt and reload, the Admin Gun's shot, the scope click and the nuke are made by layering and editing the recordings above with `tools/derive_audio.py`.
- audible-edge (Tom Haigh), [Car tire squeal skid loop](https://opengameart.org/content/car-tire-squeal-skid-loop) ([original](https://freesound.org/people/audible-edge/sounds/71739/)), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). Resampled to 44.1 kHz and crossfaded into a seamless loop.
- Sports Car V8 recordings: myeclecticself, [Maserati GranTurismo Switch to Sport Mode and Launch](https://freesound.org/people/myeclecticself/sounds/585215/) (CC0); kyles, [Corvette idle, rev, and pull away](https://freesound.org/people/kyles/sounds/637181/) (CC0); lmartins, [Maserati GranTurismo S](https://freesound.org/people/lmartins/sounds/465453/) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)).
- Drift Car inline-six recordings: Dan_AudioFile, [E-type Jaguar, car engine, rev, idle](https://freesound.org/people/Dan_AudioFile/sounds/614700/) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)); editboy23, [Import car revs on Chassis Dyno with Turbo](https://freesound.org/people/editboy23/sounds/496171/) (CC0, Toyota Supra). The engine recordings were trimmed, filtered, pitch-matched, and crossfaded into mono WAV loops by `tools/prepare_engine_loops.py`.

## Additional recordings and Foley

`tools/prepare_recorded_audio.py` cuts, filters and levels these sources, and crossfades the loop edges. The last column gives the source filename stem expected by the script. For Freesound clips, the public high-quality preview and the original are both supported. The shipped clips were cut from the WAVs or public previews.

| In-game use | Author and source | License | Source filename stem |
| --- | --- | --- | --- |
| Road tyre loop | jc144940, [Car Interior Driving Down Road](https://freesound.org/people/jc144940/sounds/179121/) | CC0 | `asphalt` |
| Gravel tyre loop | Félix Blume, [Car driving on a gravel dirt road](https://freesound.org/people/felix.blume/sounds/685231/) | CC0 | `dirt` |
| Snow tyre loop | dunebuggy, [tires_snow_ice_slow.wav](https://freesound.org/people/dunebuggy/sounds/71099/) | CC0 | `snow` |
| Reverse whine | jessepash, [Car_ReverseWhine_2.wav](https://freesound.org/people/jessepash/sounds/275804/) | [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) | `reverse` |
| Gear change | CryHam, [Stunt Rally gearbox Foley](https://github.com/stuntrally/stuntrally3/blob/450e92f397bb531a5fb0e2a7b52b7223817a6d7b/data/sounds/engines/gear_shift4a.wav), cut from one of the [crash Foley mixes based on Halleck's recordings](https://github.com/stuntrally/stuntrally3/blob/450e92f397bb531a5fb0e2a7b52b7223817a6d7b/data/sounds/_crash.txt) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | `stunt-gear_shift4a` |
| Turbo blow-off | EwanPenman11, [Turbo Spooling and Blow Off](https://freesound.org/people/EwanPenman11/sounds/659544/) | CC0 | `turbo` |
| Car crash | magnuswaker, [Car Crash (with Glass)](https://freesound.org/people/magnuswaker/sounds/592388/) | CC0 | `crash` |
| Breaking glass | Agaxly, [Breaking Glass #1.wav](https://freesound.org/people/Agaxly/sounds/233607/) | CC0 | `glass2` |
| Tyre burst hiss | SamuelGremaud, [PUNCTURE](https://freesound.org/people/SamuelGremaud/sounds/457442/) | CC0 | `puncture` |
| Cessna idle, running engine, stall warning and aircraft wheels | Cessna 172P team, [FlightGear 172P sounds](https://github.com/c172p-team/c172p/tree/66ae50bd092ab2487caea3f53fbee7640920cdb9/Sounds) | GPL v2, see `assets/vehicles/plane/LICENSE.txt` | `c172-engine-idle`, `c172-engine`, `c172-stall2`, `c172-tires-rolling-asphalt` |
| Wind | bassimat, [Wind - Low Frequency, Warm and Strong](https://freesound.org/people/bassimat/sounds/861757/) | CC0 | `wind` |
| F-16 low and high power | Sandermotions, [F16 taxi](https://freesound.org/people/Sandermotions/sounds/276295/) and [F16 takeoff 1](https://freesound.org/people/Sandermotions/sounds/275990/) recorded at Leeuwarden | CC0 | `taxi`, `flyby` |
| Sonic boom | Craig Smith and the USC Optical Sound Effects Library, [G08-18-Aircraft-Sonic Boom](https://freesound.org/people/craigsmith/sounds/437881/) | CC0 | `sonic` |
| Casing clinks, projectile impacts and ricochets | Brian MacIntosh, [Metal Impact Sounds](https://opengameart.org/content/metal-impact-sounds) | CC0 | `clink1_0`, `clink2`, `clink3`, `thud2`, `bing1` |
| Basketball net | Hann90, [Basketball Net Swish Sound](https://freesound.org/people/Hann90/sounds/518048/) | CC0 | `swish` |
