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
- Shell casing clinks, bullet hits and ricochets are synthesized by `tools/prepare_gun_audio.py`.
- The sniper's shot, bolt and reload, the Admin Gun's shot, the scope click and the nuke are made from the recordings above by `tools/derive_audio.py`, which also synthesizes the basketball net swish.
- audible-edge (Tom Haigh), [Car tire squeal skid loop](https://opengameart.org/content/car-tire-squeal-skid-loop) ([original](https://freesound.org/people/audible-edge/sounds/71739/)), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). Resampled to 44.1 kHz and its ends blended into a seamless loop by `tools/build_car_audio.py`.
- The cars' engines (three loops each at rising revs, on and off the throttle), the rolling noise on road, dirt and snow, the reverse gear's whine, the gear change, the turbo's blow-off, the crash, the breaking glass and the tyre burst are synthesized by `tools/build_car_audio.py`.
- The plane's engine (three loops at rising revs), the wind over it and the stall horn are synthesized by `tools/build_plane_audio.py`. Its wheels use the cars' road rumble.
