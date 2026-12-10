# Multiplayer Prototype: notes for Claude

A small peer-to-peer multiplayer game in Godot 4.7.2 (GDScript) for Windows and Linux.
Two or more players join by room code, walk around as mannequins, spawn physics props
and grab them. Keep this file current: when something here stops being true, fix it.

## Who you're working with

- The owner (GitHub: flameuurwelcome-dot) is not a programmer. Do the work yourself,
  test it, and report back in plain language. Don't hand him code to paste.
- A friend (FlimLick) works on the same repo with Codex and pushes whenever he likes.
- The owner also works on this game with Claude in the claude.ai app, which pushes to
  the same repo. GitHub is the single source of truth for all three of you.

## Rules the owner set (always follow)

1. **Before starting any work:** fetch GitHub and bring this folder up to date with
   `origin/main`.
2. **Before every push:** fetch again. If `origin/main` moved while you worked, merge it
   in, keep both sides' features when resolving conflicts, test the merged result, then
   push.
3. Commit as `flameuurwelcome-dot`.

## Tools on this PC

- Git for Windows (`C:\Program Files\Git`) and Python 3.15 (all users) are installed.
  This folder is a clone of https://github.com/flameuurwelcome-dot/multiplayer-prototype
  tracking `origin/main`, with the repo-local git identity set to `flameuurwelcome-dot`.
  Pushing from this PC works: the GitHub sign-in is saved. Never delete the `builds` folder next to the project folder (`..\builds`): the
  export presets write the games there, and the owner plays from it.
- Godot editor: `%USERPROFILE%\Documents\Godot\Godot_v4.7.2-stable_win64.exe`
  (`..._win64_console.exe` next to it prints logs; use that for command-line runs).
- Export templates for Windows x86_64 and Linux x86_64 are installed.
- `Open in Godot editor.bat` opens the project. `Test multiplayer.bat` opens a host and a
  guest window side by side on this PC.
- Linux users can run `tools/open-godot.sh` (set `GODOT_BIN` if Godot isn't on PATH).

## Files

Runtime scripts and shaders are grouped by feature under `scripts/`. Editable scenes are in `scenes/`. The root `boot.tscn` and `main.tscn` are the launcher and game entry points used by standalone builds and updates.

| File | What it is |
|------|------------|
| `boot.tscn` / `scripts/app/boot.gd` | Main scene. The auto-updater; changes to `main.tscn` when done |
| `main.tscn`, `scenes/ui/` | Editable title screen, HUD, pause and graphics panels, spawn catalog, import dialogs and consoles |
| `scripts/app/main.gd` | Session setup, hosting, joining and player lifecycles |
| `scenes/maps/range.scn`, `scripts/world/range/world.gd` | Editable Range scene with terrain, test grid, bowl, spawn platform, industrial yard and basketball court. `WINTER` in `scripts/world/range/world.gd` switches the Christmas look on |
| `scripts/world/range/winter.gd`, `assets/winter/`, `scenes/maps/winter_decor.tscn`, `tools/build_winter.gd` | The Christmas Range: snow on the ground and trees, a light snowfall around the camera, and the decorations (tree, presents, snowmen, candy canes, bulbs). The builder script writes the decoration scene |
| `scenes/maps/basketball_court.tscn`, `tools/build_court.gd`, `scripts/world/range/basketball.gdshader`, `scripts/world/range/hoop_net.gdshader` | The court on the test grid, built by the script: two hoops (group `hoop`), ball spots (group `ball_spawn`) and score labels |
| `assets/range/terrain.tscn`, `scripts/world/range/range_terrain.gd` | Terrain3D regions and native loading for older exports |
| `scripts/world/meadow.gd`, `scripts/world/meadow_particles.gdshader`, `scripts/world/meadow.gdshader` | GPU-planted curved grass. Terrain3D paint layers and slopes control placement |
| `scenes/maps/market_world.scn`, `scenes/maps/studio.tscn` | Editable Wide Awake Market and Studio, including their fixtures and environment |
| `scenes/maps/flat.tscn`, `scripts/world/flat.gd`, `scripts/world/flat_ground.gdshader`, `tools/build_flat.gd` | The Flat Test Map: level ground with no edges under the Range's sky, written by the builder script (run it again after changing it; it copies the sky out of `range.scn`). The ground is a `WorldBoundaryShape3D`; the picture is one 60 km sheet that `scripts/world/flat.gd` keeps under the camera, with a grid the shader draws from each pixel's place in the world (a line every 1, 10 and 100 m, yellow every kilometre) |
| `scenes/maps/mega.tscn`, `scripts/world/mega/mega.gd`, `scripts/world/mega/mega_layout.gd`, `scripts/world/mega/mega_terrain.gd`, `scripts/world/mega/mega_forest.gd`, `scripts/world/mega/mega_city.gd`, `scripts/world/mega/mega_details.gd`, `scripts/world/mega/mega_paving.gdshader`, `scripts/world/mega/mega_building.gdshader`, `scripts/world/mega/mega_detail.gdshader`, `scripts/world/mega/mega_wire.gdshader`, `tools/build_mega.gd` | The Mega Map: 12.3 km of land that is built from a seed when the map loads; none of it is stored (the scene, written by the builder script, holds only the Range's sky). `scripts/world/mega/mega_layout.gd` says where everything is (`AIRPORT`, `CITY`, `TEST`, `ROADS`, and the `PLACES` that `tp` knows) and lays out the roads from the places they pass through; `scripts/world/mega/mega_terrain.gd` works out the land on threads (heights 4 m apart in 36 Terrain3D regions, the cuttings the roads lie in, the paint, where forest grows); `scripts/world/mega/mega.gd` turns that into what is seen and stood on (a Terrain3D that only draws, height fields of its own for collision, road strips and concrete slabs with their collision, the test area's ramps and signs, the meadow grass); `scripts/world/mega/mega_forest.gd` plants the Range's firs in blocks of 256 m (one batch of flat tree pictures per block from far away; full trees, shadows and solid trunks only near players); `scripts/world/mega/mega_city.gd` builds the city from the same seed (`plan()` works out every block and building: 8 avenues and 17 streets, 112 blocks, about 950 buildings that get taller towards the middle, parking lots and four landmarks) and draws it cheaply: scanned facade materials, one mesh for all the streets and one for all the sidewalks, and the buildings as one mesh for each district of 400 m, in full with shadows only within `NEAR` (520 m), a plainer one beyond, and a single mesh for the whole city from `SKYLINE` (2.6 km); what is solid is a box for each part of a building, and the big buildings are occluders; `scripts/world/mega/mega_paving.gdshader` paints the road markings, the runway's, the skid pad, the drag strip and the city's streets, crossings, sidewalks and parking places from each pixel's place; `scripts/world/mega/mega_building.gdshader` paints every wall and roof (windows, shop fronts, windows lit at night); `scripts/world/mega/mega_details.gd` stands everything else on it from the same seed (`plan()` says where: 869 street lamps and 78 masts in the parking lots, traffic lights on all 136 crossings, benches, bins, 3,800 parked cars along the kerbs and in the lots, stop, bend and parking signs, guardrails on the outside of tight bends and above drops, a power line along the Airport and City roads, a wire fence between the Perimeter road and the airfield, wooden fences along the Farm track, a green board at both ends of each main road, the gas station (`FUEL` in `scripts/world/mega/mega_layout.gd`), two hangars (`HANGARS`) and the airfield's lamps) from a kit of low-polygon parts it makes in code: one mesh of furniture for each of the city's districts, the parked cars as one mesh a block (in full within `CARS_NEAR`, 240 m; plain boxes to `CARS_SEEN`, 1.3 km), the roadside in cells of 300 m seen to `ROADSIDE_SEEN` (800 m); what is solid is a box each on five bodies (`CityFurniture`, `CityCars`, `Roadside`, `GasStation`, `Hangars`); `scripts/world/mega/mega_detail.gdshader` paints the kit (paint, glass, lamps that glow at night, traffic lights that change, the signs' faces) and `scripts/world/mega/mega_wire.gdshader` the wires, the fence's mesh and the lamps as points of light |
| `scenes/maps/garage.scn`, `scenes/maps/garage_compiled.scn`, `scripts/world/garage.gd` | Editable garage source, compiled garage with baked lighting, and live shadows from moving objects |
| `scenes/player/`, `scenes/props/` | Editable player, bot, vehicle, ragdoll, furniture and pickup templates. Chair `Seat` markers set hip position and recline |
| `scripts/ui/host_setup.gd`, `scripts/network/session_rules.gd`, `scripts/ui/sandbox_console.gd` | Map and server setup, validated join rules, and the backtick console |
| `scripts/world/atmosphere.gd`, `scripts/world/atmosphere.gdshader`, `scripts/world/clouds.gdshader` | Sun and moon clock, analytic atmospheric scattering, stars, and an animated, depth-tested cloud layer |
| `scripts/world/forest.gd`, `tools/generate_trees.py` | Chunked Sapling firs with custom branch LODs, shadow meshes, and eight-view impostors baked by `tools/bake_tree_lods.gd` |
| `scripts/player/player.gd` | Movement (stairs included), camera (F5 first/third person), animations, tools, guns, the sniper scope (`scripts/items/scope.gdshader`), throwing a basketball, VClip flight |
| `scripts/player/player_stride.gd` | Holds the walking toes in place during contact and adjusts knee and pelvis poses for reach |
| `scripts/items/inventory.gd` | Hotbar inventory (tools you own, keys 1–9 / scroll) and its HUD at the bottom center; local player only |
| `scripts/items/combat.gd`, `scripts/player/sparring_bot.gd` | Host-owned health, recovery and gun fire (hitscan from the muzzle, pellets, head and leg hits, the Admin Gun's volleys), and bots that collapse into physics ragdolls |
| `scripts/items/guns.gd`, `scripts/items/gun_model.gd` | Gun data (pistol, pump shotgun, rifle, bolt-action sniper, Admin Gun, plus `TOOL_SPEC` for the Multi-Tool), tracers, smoke, holes, casings; the held model with slide/bolt/pump/magazine animation, reloads, the Multi-Tool's screen and where each hand grips |
| `scripts/player/player_weapon_pose.gd` | Poses both arms around the weapon's palm contacts using the visible rig's arm lengths and finger joints |
| `scripts/items/viewmodel.gd` | Draws first-person guns and arms with their own 52 degree FOV and in front of the world; `apparent()` moves effects to where the gun is drawn |
| `tools/build_guns.py`, `tools/prepare_gun_audio.py`, `tools/derive_audio.py`, `tools/build_pickups.gd` | Blender scripts that model and bake the guns and tool (`assets/guns/`), trim the gun sounds (`assets/audio/guns/`) and derive the sniper, Admin Gun, nuke and net sounds from them; the last one rebuilds the `pickup_<item>` scenes after a gun is added |
| `scripts/ui/avatar_import_menu.gd`, `scripts/avatars/avatar_converter.gd`, `scripts/avatars/avatar_model.gd`, `scripts/avatars/avatar_rig.gd` | Player model picker and preview, Blender/SourceIO conversion, and animation retargeting for shared GLBs |
| `scripts/avatars/avatar_workshop.gd`, `scripts/avatars/avatar_tools.gd` | Steam Workshop lookup, collections, required addons, and portable Blender/SteamCMD tools |
| `scripts/items/items.gd` | Hotbar items (Hands, the Multi-Tool and its modes, the guns) and the pickup props you press E on |
| `scripts/vehicles/cars/car.gd` | Sports Car and Drift Car (`SPECS`, in the terms of Shift's tuning values). Each is a Godot `VehicleBody3D` whose four `VehicleWheel3D`s only find the ground under the tyres. The host drives it with the physics of Shift (`scripts/vehicles/cars/shift_physics.gd`), four of Shift's 240 Hz steps inside each tick (`SUBSTEPS`), and adds what Shift does not have: a driver who works Shift's manual gearbox and clutch (so the cars are automatics), an engine that idles, the handbrake, pedals that take a third of a second to go down (`PEDAL_DOWN`), and the steering keys. With the player's "Limit steering at speed" setting on (the default; it rides along in `send_drive_input`) a key turns the wheels at a hand's pace (`STEER_KEY`) and no further than a little past the way the front of the car is going (`_steer_reach`), so opposite lock is never held back; off, the keys go to full lock. That filter only shapes what the keys ask for: nothing brakes, lifts off or steers for the driver, and Shift's anti-lock brakes and traction control stay switched off (`abs`, `tc` in `Shift.Values`). Also the damage (bent suspension, burst tyres, lost wheels, the engine, the radiator, the glass), tyre smoke, the wheel and steering-wheel animation and self-righting |
| `scripts/vehicles/cars/shift_physics.gd` | The car physics of Shift 1.2.0 by Kakoii Hito (https://github.com/kakoiihito/Shift, MIT; the licence is in the file's header), ported function for function as static functions that take numbers and give forces back: brush tyres, ride-frequency springs with dampers and anti-roll bars, engine, clutch, manual gearbox, open, Torsen and clutch differentials with a fixed front-to-rear split, brakes, Ackermann steering, drag and downforce, and anti-lock brakes and traction control (both off). The header lists every change made to Shift's maths. Do not swap its tyre formulas for others: the owner asked for Shift's as they are |
| `scripts/vehicles/cars/car_structure.gd` | A car's body as a soft structure: a grid of points through the car (6 across, 4 up, 10 along) that are pushed in for good and swing about that. The host crushes it against what the car is about to hit, pushing back only as hard as that part of the body can bear (`SIDES`: nose, tail, sides, roof, floor), and dents it afterwards for what it did not see coming. The same grid bends the picture (the two car shaders), the two collision hulls, the wheels' places and the glass |
| `scripts/world/surfaces.gd` | What the ground under a tyre is (grip, which a car's tyre friction is multiplied by; rolling drag; loose or hard; which rolling noise; dust colour): from the Terrain3D paint, a `surface` meta on the object, or a word in its name such as "Ice" or "Gravel" |
| `scripts/vehicles/cars/car_audio.gd`, `assets/audio/cars/`, `tools/prepare_engine_loops.py` | The two recorded engines blend their eight load and coast loops by throttle and RPM. The rolling, gearbox, turbo, tyre and damage sounds use recordings and Foley documented in `assets/audio/SOURCES.md` |
| `scenes/props/car.scn`, `scenes/props/drift_car.scn`, `tools/build_cars.py`, `tools/build_cars.gd`, `assets/vehicles/`, `assets/vehicles/cars/` | The two car scenes, written by the builder scripts from two fan-made models with cabins that the open game Stunt Rally uses, wearing those models' own textures (`assets/vehicles/cars/`): a Lamborghini Veneno by hasapeta (CC BY) and a Subaru Impreza WRX STI by lubomircenovsky (CC BY-SA 3.0). The game only ever calls them Sports Car and Drift Car. Do not edit the scenes by hand; to rebuild, follow the three steps in the header of `build_cars.py` (download into a folder outside the project, Blender, then `build_cars.gd`). The scene has the steering wheel as a node of its own (`Steering`, turned by `Car.animate`) and each piece of glass knows its pane (windscreen, rear window, left, right, or a lamp cover that never breaks). The two shaders paint the body over the model's texture, light the lamps, bend the body and the glass with the structure's grid (that code is written out in both: keep them alike), wrinkle crumpled metal and crack the windows |
| `scripts/vehicles/aircraft/plane.gd` | The Cessna 172 (kind `plane`): a plain `RigidBody3D` that the host flies from forces every tick, with no flying mode. Wing, tailplane and fin are 21 strips of a lifting line (lift, induced drag, the wing's wash on the tail, the stall and the spin all come out of one sum); a blade-element propeller with its slipstream; an engine; the fuselage; three sprung legs whose tyres grip by `scripts/world/surfaces.gd`. The keys are a pilot who only moves the yoke, pedals, throttle, flaps, brakes and trim wheel. While `Flight.careful` is on (always, in the game) that pilot keeps the wings where they were left, steadies the nose, eases a pull off before the wing stalls and trims forward when it flies too slowly. Its header says which numbers are measured from the model and which are the real aeroplane's. `WRECK` is what `scripts/vehicles/aircraft/plane_damage.gd` breaks it by (what each part weighs and bears, where the fuel is, with the sources beside it) and `LEG_BEARS` what folds a leg; with parts gone it flies on the strips, the weight and the balance that are left |
| `scripts/vehicles/aircraft/plane_audio.gd`, `assets/audio/plane/` | Cessna audio blends recorded idle and running engine loops by RPM. The stall horn, rolling and wind also use recordings |
| `scenes/props/plane.scn`, `tools/build_plane.py`, `tools/build_plane.gd`, `assets/vehicles/plane/` | The plane's scene, written by the builder scripts from FlightGear's Cessna 172P (GNU GPL v2; the licence is beside the textures). The Python script also measures what `scripts/vehicles/aircraft/plane.gd` flies it with (wing and tail strips, propeller blades, fuselage, wheels, hinges; kept on the body as the meta `facts`). Do not edit the scene by hand |
| `scripts/vehicles/aircraft/jet.gd` | The F-16 (kind `jet`), flown by the host from forces every tick like the Cessna, with no flying mode: 29 strips of the same lifting line with the air's compressibility on top (more lift per degree towards Mach 1, less beyond it, the lift moving aft, wave drag), a slender-body fuselage, an F110 engine worked out from the air it swallows (ram pressure, the intake's shock, the afterburner, the nozzle), three sprung legs that fold away, and a flight computer: the stick asks for g, roll rate and no sideslip, and the computer moves the tailplanes, flaperons and rudder to get them, keeping the wing under 25 degrees to the air and the load under 9 g. It also works out where cloud forms (over the wings, in the tip vortices, the cone near Mach 1) from how far the air's pressure drops there. `scripts/vehicles/aircraft/plane.gd` hands a jet on to it (`Aircraft.Jet`), so the rest of the game treats it as a plane. It has a `WRECK` and `LEG_BEARS` of its own |
| `scripts/vehicles/aircraft/jet_effects.gd`, `scripts/vehicles/aircraft/jet_mist.gdshader`, `scripts/vehicles/aircraft/jet_flame.gdshader` | What that looks like on every computer: mist streaming back over the wings, the strakes' vortex ropes, lines from the wing tips that stay in the air behind it, the cloud cone, and the afterburner's flame with its shock diamonds and light |
| `scripts/vehicles/aircraft/jet_audio.gd`, `assets/audio/jet/` | Recorded jet sounds played at the point whose sound has just reached the listener, with Doppler. The history holds 14 seconds. The sonic boom plays when its shock passes |
| `scenes/props/jet.scn`, `tools/build_jet.py`, `tools/build_jet.gd`, `assets/vehicles/jet/` | The jet's scene, written by the builder scripts from FlightGear's F-16 (GNU GPL v2 or later; the licence and the authors are beside the textures). The Python script also measures what `scripts/vehicles/aircraft/jet.gd` flies it with and how each piece of the undercarriage folds away (kept on the body as the meta `facts`). Do not edit the scene by hand |
| `scripts/vehicles/aircraft/plane_damage.gd`, `scripts/vehicles/aircraft/plane_wreck.gdshader`, `scripts/vehicles/aircraft/plane_glass.gdshader` | Crash damage for both aeroplanes, decided by the host. Each is ten parts: the outer and the inner wing on each side, the two halves of the tailplane and the fin can come off; nose, cabin and rear are crushed. `ahead` sweeps the aeroplane's shapes along the coming step and works out a fast collision itself (a part that cannot bear the hit is torn off before it, anything else is stopped there and crushed); `knocked` dents it from the physics engine's slow contacts. Also folding legs, a bent propeller, broken glass, burst tanks, fires, the pilot's knock-out and the state that is sent (`pack`: 48 bytes and 11 for each fire). The header says how each is worked out. The two shaders draw a wreck from the model's own meshes: parts that are gone are left out, crushed ones squashed and wrinkled, bent ones swung about their hinge, and soot blackens what burns |
| `scripts/props/props.gd`, `scripts/props/prop_effects.gd` | Spawned physics props (ragdoll, crate, ball, basketball, cars and the wheels that come off them, the plane, the jet and the parts that come off those, bomb, nuke, pickups, OBJ imports), syncing, grab/push/freeze/remove, welds, car drivers, the plane's pilot, pickups, hoops and scores, bomb blasts and the nuke's shockwave; the explosion, mushroom cloud (`scripts/props/nuke_cloud.gdshader`, `scripts/props/nuke_wave.gdshader`) and smoke effects, and a fuel fireball and a fuel fire that burns down (`fireball`, `fire`) |
| `scripts/props/prop_catalog.gd`, `tools/build_props.py` | Chair and seat settings, plus scanned Poly Haven props (wooden crate, cardboard box, barrel, propane tank, trash can, tyre, football, road barrier, floor sign, table, sofa): weight, collision shape and which ones explode. The Blender script downloads and converts them into `assets/props/`. Also builds the framed plain crate. |
| `scripts/props/ragdoll_skin.gd`, `scripts/avatars/mannequin_look.gd` | Draws a ragdoll as the mannequin by moving its bones onto the eleven physics bodies each frame, and starts one in a character's current pose. The shell and joint materials shared by players, bots and ragdolls. |
| `scripts/ui/spawn_menu.gd` | Q catalog with categories, global search and a scrolling thumbnail grid. Add furniture to `scripts/props/prop_catalog.gd` and other built-in catalog entries to `CATALOG`. Append new thumbnail slots and run `tools/bake_spawn_thumbnails.gd` with a display. |
| `scripts/ui/obj_import_menu.gd`, `scripts/props/obj_model.gd` | Import menu, spinning preview, bounded OBJ geometry, and rigid-body mesh/collision building |
| `scripts/props/grab_outline.gd`, `scripts/props/grab_outline.gdshader` | Outline drawn on props you can grab |
| `scripts/ui/pause_menu.gd` | Esc menu (room code and players at the top), Settings (camera, mouse, field of view, "Limit steering at speed"), Graphics, Controls, a small Credits link (picture: `assets/credits_picture.webp`). Centered panels using `assets/ui/dark_theme.tres` |
| `scripts/ui/settings.gd` | Saved settings, runtime UI flags, graphics presets and the `OPTIONS` list for the Graphics menu. `apply_graphics()` applies the values to Godot. |
| `scripts/network/online.gd`, `scripts/network/mqtt_client.gd` | Room codes: STUN, MQTT signaling, UDP hole punching |
| `assets/ui/dark_theme.tres` | Shared UI theme (FlimLick's). Use its type variations for new UI |
| `assets/` | Mannequin model (Quaternius, CC0), Space Mono font (OFL), credits, the sky photo |
| `scripts/avatars/protogen.gd` | Secret player look: an original protogen-style robot (visor face, ears, tail) pinned to mannequin bones. Toggled by the faint switch at the very bottom of the Graphics menu (`settings.protogen`), sent to everyone in `_receive_state` |
| `scenes/props/donut.scn` | Donut mesh, sprinkle instances, and compound collision |
| `scripts/audio/sfx.gd`, `tools/prepare_recorded_audio.py` | Positional playback and offline edits of recordings and Foley. The host plays prop impacts and tool effects for everyone. Sources and input filenames are in `assets/audio/SOURCES.md` |
| `tools/make_update.py` | Builds `dist/update-N.zip` + `dist/version.json` |
| `export_presets.cfg` | Windows and Linux export presets (output in `builds/`) |

Static layouts live in scenes. Scripts handle session state, input, animation and gameplay.

## How the networking works

- ENet on UDP port 7777. The host is peer 1 and has authority over the world.
- Room codes: each side asks Google's STUN servers for its public address, then they
  swap addresses over a public MQTT broker (`broker.hivemq.com:1883`, topics under
  `flames-multiplayer-prototype/v1/<ROOM>/`) and punch a UDP hole. Joining by IP also works.
- RPCs depend on node paths `/root/Main/Players/<peer id>` and `/root/Main/Props`.
  Don't rename those nodes.
- The host sends the map, rules, and current clock in the version handshake. Guests
  build the chosen map before authentication completes. The clock runs locally
  between periodic host updates.
- The Mega Map is built from a seed (`SEED` in `scripts/world/mega/mega.gd`), which the host sends with the rules (`seed`), so
  every computer builds the same land, roads, trees, city, details and collision, in about 3 s. A guest answers nothing
  while it builds, so the host waits 30 s for its answer (`auth_timeout`) and 20 to 40 s before taking a
  silent peer for gone (ENet's own wait is 5 s).
- Players have numbers: the host is 1, the guests 2, 3... in the order they joined (`_player_numbers` in
  `scripts/app/main.gd`). The host gives a newcomer its number in the handshake (a third line, after the rules) and
  sends everyone the whole list whenever it changes (`_apply_player_numbers`). A number is not given out
  again when its player leaves. The number also picks where a player spawns (`_spawn_player`): a spot each.
- Physics props: only the host simulates. Clients get frozen kinematic copies that
  follow positions synced at 20 Hz. Grabbing: the client sends a target point and the
  host pushes the prop there with impulses. Late joiners get `send_everything_to`.
  The other tools work the same way: guests ask the host (`request_push`,
  `request_remove`, `begin_grab`/`end_grab(freeze)` in `scripts/props/props.gd`) and the host does it for everyone.
- Chairs and cars share host-owned seat occupancy. Press E on a nearby seat to enter and E again to exit.
  The driver of a car sends throttle/steer/handbrake and their "Limit steering at speed" setting every
  physics frame (`send_drive_input`) and the host runs the car's wheels, tyres, steering and powertrain on
  its body (`Car.apply_drive`).
  Only the car body is synced; fifteen numbers ride along at the end of the pose
  (`Car.wheel_state`: steering, wheel heights and speeds, revs, throttle, gear, how hard the
  tyres slide, the surface, brake lamps) and every computer turns the wheels, lights the lamps
  and plays the sounds from them (`Car.animate`). The driver sits the way a chair is sat in
  (`seat`, `floor`, `recline` in `Car.SPECS`; `eye` and `head` place the first-person camera) with collision
  off on every computer.
- Car damage is the host's. It crumples the body's structure (`scripts/vehicles/cars/car_structure.gd`), bends suspension, bursts
  tyres, breaks wheels off (each becomes a prop of its own, kind `wheel_<car>_<0-3>`), hurts the engine and
  the radiator and cracks the glass. Bullets burst tyres and break windows (`Car.shot`) and blasts dent the
  body (`Car.blasted`). While a car's damage changes the host sends all of it, at most ten times a second
  (`_car_damage` carrying `Car.damage_state`, 70 to 130 bytes), and late joiners get it with the props. The
  host also has everyone play the crash, glass and tyre sounds (`_tell_of_car`).
- Ragdolls are eleven bodies in a fixed order, built to the mannequin's joint positions. A knocked-out player
  (not while seated) drops as the prop kind `corpse_<peer ID>` in their color, created by the host with creator 0
  so Undo leaves it alone, and removed when they respawn or leave. Defeated bots become `bot_ragdoll`. Both start
  in the pose the character was in (`RagdollSkin.capture`), and the knocked-out player's camera follows their body.
- Explosive props (`blast` in `scripts/props/prop_catalog.gd`: the red barrel and the propane tank) go off when the host sees a
  bullet hit them (`shot_as_host`) or a blast reaches them. They use the bomb's blast code with their own radius
  and speed, and do not go off from knocks.
- The plane is entered like a car (E, from up to 7.5 m: a wing tip is 5.5 m out). Its pilot sends the yoke,
  pedals, throttle lever, flap notch and brakes every physics frame (`send_flight_input`) and the host flies it
  (`_fly_planes` calling `Aircraft.fly`); with nobody aboard the engine is off and the brakes are on. Only the
  body is synced; fourteen numbers ride along at the end of the pose (`Aircraft.state_of`) and every computer
  moves the control surfaces, turns the propeller, squashes the legs and plays the sounds from them
  (`Aircraft.animate`). A guest's copy of a plane keeps moving between the host's updates (`_update_prop_pose`
  and the loop in `_physics_process`): chasing each update, as other props do, stutters from a cockpit. The
  plane's body ignores the map's invisible edge walls (`MapEdge*`), so it can leave the valley.
- The jet (kind `jet`) uses the plane's seat and messages: `scripts/vehicles/aircraft/plane.gd` passes it on to `scripts/vehicles/aircraft/jet.gd`. In
  `send_flight_input` the flap notch is its undercarriage lever (1 down, 0 up) and the brake is the wheel
  brakes and the speed brakes together. Twenty-six numbers ride along at the end of the pose (`Jet.state_of`),
  among them how much mist, tip trail and cone there is, so every computer draws the same cloud. Each
  computer works out for itself when the jet's sound and its boom reach its own camera (`scripts/vehicles/aircraft/jet_audio.gd`).
- Aeroplane damage is the host's (`scripts/vehicles/aircraft/plane_damage.gd`). A part that comes off becomes a prop of its own, made by
  the host with creator 0 as a car's wheel is: `wingtip_<plane>_<l or r>`, `wingroot_...`, `wing_...` (a whole
  wing), `tailplane_...` and `fin_<plane>`, where `<plane>` is `plane` or `jet`. While an aeroplane's damage
  changes the host sends all of it, at most ten times a second (`_plane_damage` carrying `PlaneDamage.pack`,
  48 to 81 bytes; also for a torn-off wing that burns), and late joiners get it with the props. Each computer
  burns the fires down by its own clock. The host has everyone play the crash and glass sounds and each
  fireball (`_play_fireball`, as wide and as long as that much fuel burns), throws props and players back from
  a fireball of more than 100 kg of fuel as a bomb does (`_push_from_blast`), and knocks the pilot out
  (`_knock_out_pilot`: their health goes to 0 and their ragdoll drops beside the wreck). Nobody can get into a
  destroyed aeroplane.
- Bombs (kind `bomb`): the host sets one off when it hits something hard (contact plus a
  sudden velocity change; while held on the Gravity Gun only a sudden stop counts), not
  for 1 s after spawning or right after a Launcher/Hands push. `_explode_as_host` removes
  it, plays `_play_explosion` everywhere and sets the velocity of every prop within
  `BLAST_RADIUS` (each part of a prop the same, so ragdolls fly whole). Other bombs in
  range go off 0.12 s later. Players are not knocked back.
- Nuke (kind `nuke`): set off like a bomb. The host spreads a shockwave from it at
  `NUKE_WAVE_SPEED` out to `NUKE_RADIUS` (`_spread_shockwaves`): each prop, bot and player is
  thrown outward once as the front reaches it, and players inside `NUKE_LETHAL` are knocked out.
  Everyone plays the flash, mushroom cloud and dust ring (`PropEffects.nuke`).
- Guns: the shooter sends where the muzzle is and where the barrel points, so a gun kicked
  upward shoots higher. The host uses that muzzle if it is near the shooter's eye with nothing
  solid between (`_muzzle_as_host`), does the hitscan and tells everyone what to draw. The
  Admin Gun sends one volley of up to 8 rounds per tick instead of 200 messages a second, and
  its impacts are shown about twenty times a second.
- Ragdolls are kept in one piece by the host (`_steady_ragdolls`): limb speed and spin are
  capped, a joint pulled apart is put back, and a ragdoll whose physics blows up goes back to
  its last calm pose.
- Basketball (kind `basketball`): held and thrown like any grabbed prop; the host scores a
  ball that drops through a ring (2 points, 3 from beyond 6.75 m) and tells everyone the score.
- The loadout (Hands, Multi-Tool, pistol, shotgun, rifle, sniper) is granted on spawn and
  respawn; the Admin Gun comes from the Q menu. G asks the host to drop the equipped
  item as a `pickup_<item>` prop, and E asks the host to pick one up. The host tracks
  ownership and confirms both changes. The optional starter props are a car and a donut.
- The Range ships the same editable Terrain3D regions to every peer. Trees are seeded
  and use that terrain for placement. Commit terrain edits with the update ZIP so peer
  collisions match.
- Tested only with two copies on the same PC. Joining over the real internet is untested.

## Editing authored scenes

Open the map under `scenes/maps/`. Change its `PlayerSpawn` marker to move the two
player spawn positions and its `StarterProps` marker to move the optional car and donut.
In `garage.scn`, move a solid section by selecting its StaticBody3D so the mesh, collider,
and occluder stay aligned. After saving edits, run
`godot --headless --script res://tools/compile_garage.gd` from the project folder.
Open `garage_compiled.scn`, select **LightmapGI**, click **Bake Lightmaps**, and save.
Then run `godot --headless --script res://tools/compile_garage.gd -- --finalize`
to remove the bake inputs already stored in the lightmap. Host the map to preview
gameplay. Geometry and collision compile by section so Godot can cull hidden sections.

Studio and Wide Awake Market bake directly from `studio.tscn` and `market_world.scn`.
After changing their static geometry or fixtures, select **LightmapGI**, click **Bake
Lightmaps**, and save the scene. Keep each EXR atlas and `.lmbake` beside its scene.
Studio bakes the default rig's bounce light and uses live light after console edits.
Market bakes the permanent fixtures. Its sun and moon stay live while the clock runs.
Static fixtures can cast live shadows from players and props onto baked surfaces on visual
layer 19.

On Forward+, **Bake current lighting** under Graphics freezes lighting at the current
hour when Advance Time is off. Market adds the sun or moon to its authored lightmap,
Studio bakes the active rig into its atlas, and the garage uses its saved fixture bake.
The Range and Mega Terrain capture building and foliage shadows in a region that follows
the camera. Terrain3D relief keeps its native directional shadows.
Flat Grass calculates its ground lighting from the sky angle. Bakes stay in memory.
Changing the hour, resuming the clock, or editing the Studio rig restores live lighting.
Run `tools/test_daylight_bake.gd` with a Forward+ display to check all six maps.

All maps rank visible omni and spot fixtures by proximity and reserve two shadow slots
for fades. Map metadata can set `shadow_budget`, `shadow_fade_distance`,
`shadow_atlas_cap`, and `shadow_occlusion`. On a lamp, `shadow_priority` biases its
ranking by meters and `shadow_policy` can be `off` or `always`. A lamp with
`shadow_receiver_mask` can add moving shadows to surfaces with separately lit materials.

## Physical lighting

The standalone project enables Godot's physical light units. The sky uses a clear
sun reference of 100,000 lux and a full-moon reference of 0.12 lux at zenith. Direct
light falls with atmospheric air mass, and both elevation and surface angle affect
what reaches the ground. The camera's exposure leaves the existing field of view
and depth-of-field controls alone. Older launchers that receive this update as a
resource pack retain their relative light units until they use the new full download.
[Godot light units](https://docs.godotengine.org/en/stable/tutorials/3d/physical_light_and_camera_units.html),
[measured daylight illuminance](https://doi.org/10.21595/jme.2020.21667),
[measured moonlight](https://doi.org/10.1093/astrogeo/atx025),
[air mass model](https://doi.org/10.1364/ao.28.004735)

Garage fixtures use 4,200-lumen overhead lights and 1,200-lumen side lights.
Wide Awake Market uses 4,000-lumen interior fixtures and 10,000-lumen canopy fixtures.
The fixtures and dimmers use manufacturer output ranges, with 50 lux for indoor parking
and 300 lux for sales areas as design references. Add `fixture_lumens` or
`fixture_kelvin` metadata to tune an individual lamp. The atlases and the probes
used by moving objects use the same exposure scale. Outdoor sky brightness varies
in the sky shader, keeping the exposure of the probes stable over the day. The Market
adds diffuse skylight and ground bounce for both the baked geometry and live props.
[Parking structure field measurements](https://www.pnnl.gov/main/publications/external/technical_reports/pnnl-22388.pdf),
[indoor illumination design levels](https://help.iesve.com/ve2026/room_design_details_.htm),
[sales floor design levels](https://www.normsplash.com/Samples/DIN/152919279/DIN-EN-12464-1-2021-en-2.pdf#page=7),
[Luminaire specifications](https://www.acuitybrands.com/-/media/abl/acuitybrands/files/resources/industries/convenience-store-and-gas/convenience-store-brochure.pdf?forceBehavior=open#page=6),
[Canopy specifications](https://insights.acuitybrands.com/new-products-blog/light-up-your-canopy-all-new-lithonia-lighting-pcny-scny-2)

**Settings → Graphics → Picture → Auto exposure** uses Forward+ GPU luminance
metering. Each map has limits for the adaptation. With auto exposure off, the
camera uses its reference exposure for the map and clock. The title screen uses
a fixed exposure. Run `tools/test_photometry.gd` on Forward+ to check metering.

The court and the Christmas decorations are ordinary scenes written by builder scripts
(`tools/build_court.gd`, `tools/build_winter.gd`): edit them in the editor, or change the
script and run it again (that overwrites editor changes). Run `build_winter.gd` without
`--headless`: a headless run saves the bulbs and ornaments without their places.
To end Christmas, set `WINTER` to `false` in `scripts/world/range/world.gd`.


## How updates reach players (read before publishing)

Players download the Windows or Linux ZIP from GitHub Releases and extract it. The launcher
checks the latest release's `version.json`, downloads the tagged `update-N.zip`, verifies its
SHA-256, and loads it as a resource pack. It skips this when run from the editor.

1. Raise `version.txt` above the latest published release and write the player-facing
   notes in `RELEASE_NOTES.md`.
2. Follow the fetch and push rule above, then push a `vN` tag matching the version.
3. The release workflow exports both desktop builds and attaches them, `update-N.zip`, and
   `version.json` to the release. Check that all four assets are available. The ignored `dist/`
   and `builds/` folders hold local export output.

On a fresh checkout, run `python tools/fetch_terrain3d.py` before opening or exporting the
project. The launcher scripts and release workflow already do so. This fetches and verifies
the pinned Terrain3D libraries that are included in desktop exports and update packages.

Older launchers that checked the source repository's `dist/` folder need a fresh standalone
download from GitHub Releases. Changes to `scripts/app/boot.gd`, `project.godot`, export settings, or the
Godot version also require a fresh standalone download.

Don't change these or updates break: script export mode **Text** in the presets, and
`export/convert_text_resources_to_binary=false` in `project.godot`.

Before exporting, use Project > Reload Current Project. The editor exports the scripts it
has in memory, not what's on disk.

## Testing

- Headless with the console exe: `--headless --path . --quit-after 600 -- --host`, and a
  second process with `-- --join 127.0.0.1`. Other launch args: `--test-props` (host
  spawns props and grabs one), `--test-client` (client grabs a prop, then checks tool
  launch, freeze and remove). Run the host with `--test-props` and the guest
  with `--test-client` together, starting the guest within a second: the host's test quits on its own.
- `tools/test_car.gd` (headless; after `--` give `car` or `drift_car` and/or the parts to run: `drive`,
  `low`, `handling`, `slides`, `keys`, `crash`, `drops`, `cars`; nothing given runs everything for both cars
  (about ten minutes a car), and two copies can run side by side; the word `raw` switches the pretend
  driver's steering limit off): a pretend driver on the test grid. Prints the standing start and gear
  changes, braking, reverse, snow and self-righting; how much the tyres slip while the car only coasts
  (`low`: next to nothing at every speed, or the wheels are shaking); steady corners with the steering
  tapped and with the key held down, lane changes and braking in a corner; power slides, changes of direction
  and a handbrake turn with the keys held down, on a skid pad it builds 400 m up (in the Drift Car most of
  those end in a spin: nothing catches a slide but the driver); `keys` drives the way a player has to: flat
  out in a straight line, then a slide held with opposite lock and the throttle; walls at 30 to
  160 km/h, at an angle, backwards and sideways, and poles; drops onto the wheels, roof, nose and side, and
  kerbs; crashes into a parked car. Each crash prints what is left of the car, and a line starting `!!` says
  where a tyre burst or a wheel came off.
- `tools/test_plane.gd` (headless, with `--fixed-fps 60`; after `--` give the parts to run: `ground`, `takeoff`,
  `short`, `climb`, `cruise`, `stall`, `glide`, `roll`, `turn`, `keys`, `spin`, `landing`, `hands`, and the
  crashes `legs`, `pole`, `dive`, `belly`, `torn`; nothing given runs them all, about twelve minutes, and
  several copies can run side by side): a pretend pilot on a flat runway of its own, printing what happened
  next to a real Cessna 172's book figures. `stall` and `spin` switch the pilot's care off (`Flight.careful`)
  to reach the wing's real stall; `short` and `keys` fly it the way a player does, with S held. The crashes:
  landings sinking 1 to 9 m/s, a wing into a concrete pole at 10, 60 and 100 kt, into the ground nose first at
  45 to 140 kt, a landing on its belly, and a wing, half the tailplane or the fin taken off in flight. Each
  prints what is left, and a line starting `!!` says when a part came off, a fireball went up or the pilot was
  knocked out. The word `loads` adds the heaviest load each leg bore in every part (what `LEG_BEARS` was set
  from). The first thirteen parts must print the same numbers after any change to the damage: an aeroplane
  that has not been hit flies as it did before there was any.
- `tools/test_jet.gd` (headless, with `--fixed-fps 60`; parts: `polar`, `ground`, `engine`, `takeoff`, `climb`,
  `speed`, `high`, `turn`, `roll`, `slow`, `hang`, `loop`, `hands`, `gear`, `landing`, and the crashes `legs`,
  `scrape`, `pole`, `dive`, `wall`, `torn`; nothing given runs them all, and several copies can run side by
  side): a pretend pilot in the F-16 on a flat runway of its own, printing what happened next to the real
  aeroplane's figures and what one tick of its flight cost. `high` flies for six minutes to reach Mach 2. The
  crashes: landings sinking 1 to 14 m/s, a landing with the wheels up, a wing tip into a pole at 15 kt and
  along the runway at 250 kt, a wing into a pole at 150 and 400 kt, into the ground at 140 to 600 kt, into a
  building at 40 to 450 kt, and a wing, a tailplane or the fin taken off in flight. `loads` and the `!!` lines
  are as in the Cessna's test, and the first fifteen parts must print the same numbers after any change to
  the damage.
- `--test-bomb`: a bomb must survive lying still, a Launcher toss and being waved on the
  Gravity Gun, then go off when slammed down; prints how fast nearby props flew. Both play
  offline (no `--host` needed, so port 7777 can be in use by a copy of the game the owner is playing).
- `--protogen` (any run) turns the protogen look on without saving it; the client test
  prints whether it sees the host as a protogen. `--test-ui` also screenshots the secret
  switch and the protogen from the front, side and back.
- `--test-fps` (not headless): records frame timings and window focus for 30 s using the saved
  display settings. In a match, the console's `perf` records the same report and `perf copy` copies it.
- `tools/open-godot.sh --headless --script tools/test_combat.gd` checks landing, slow and fast
  prop contacts, player defeat (the ragdoll it leaves) and respawn, a sparring bot's attacks, health,
  and ragdoll, and a shot barrel setting off a propane tank. A failed assert leaves it running: use a timeout.
- `--test-items` (guest; host with plain `--host` and a long `--quit-after`, e.g. 4000, or
  the host quits first and the guest's props vanish): checks the loadout, drops and picks up a tool, uses the
  Launcher, then drives the starting car with real key presses and gets out with E.
- `--test-guns` (not headless, same as `--test-world`; plays offline): shoots, aims, fires and reloads each gun,
  steps the sniper's scope, sprays the Admin Gun both ways, then uses the Multi-Tool on a crate; prints rounds
  after each reload and saves `guns_test_*.png` (first and third person).
- `tools/test_court.gd` (headless): balls on the court, a ball dropped through a ring, and throws from the
  free-throw line and from beyond the arc. `tools/test_weapon_pose.gd` (headless): the hands stay on every grip.
  `tools/test_player_motion.gd` (headless): walking, stairs and the grab wrist.
- The tests that take pictures use the saved settings (camera, player model). Headless tests set what they need.
- Full builds can be exported from the command line with the editor closed using
  `--headless --path . --export-release "Windows Desktop"` or `"Linux"`.
- `--test-world` (not headless, e.g. `--path . --resolution 1280x720 -- --test-world`)
  checks ground collision and saves screenshots of the map and the tool HUD as
  `world_test_*.png` in `%APPDATA%\Godot\app_userdata\Multiplayer Prototype\`.
- `--test-ui` (not headless, same as above) saves `ui_test_*.png` of every menu (main menu,
  settings, HUD, spawn menu, pause, controls). Doesn't open the network port. It changes the
  saved graphics settings in `settings.cfg`: back that file up and put it back afterwards.
- `--map <id>` (for example `--map mega`) picks the map that `--host` and the offline tests start on.
  `--test-fps --at <place>` measures standing at one of the Mega Map's places.
- `tools/test_mega.gd` (headless, with `--fixed-fps 60`; after `--` give the parts to run: `land`, `roads`,
  `city`, `details`, `cars`, `jet`; nothing given runs those six, about a quarter of an hour, and several
  copies can run side by side): the same seed gives the same land twice and another seed another; every road
  and place has its own surface under it; the same seed gives the same city, nothing is built on a street or
  a sidewalk, no two buildings overlap, every avenue and street has its own surface at the city's level and
  lanes that are clear from end to end, the sidewalks stand a kerb above it, every solid part of a building
  is there to hit, the three roads arrive level, a player walks up a kerb, and each car is driven through
  town; the same seed gives the same details, every lamp, traffic light, bench, bin, parked car, sign, pole,
  guardrail and fence is there to hit, parked cars stand only in parking places and never two in one,
  nothing stands in a road's lanes, on the runway, the taxiway or the apron, the hangars' ways in are clear
  and their walls solid, and the gas station is level with its road with a way past the pumps; a pretend
  driver takes each car along two paved back roads and a dirt track with real key presses (`car` or
  `drift_car` keeps it to one car, a road's name to that road); the F-16 takes off from the runway, flies out
  through the gap in the mountains, comes back through it and lands. `fps` is run on its own and with a
  window (`--resolution 2560x1440 --position 6000,200 --script res://tools/test_mega.gd -- fps High`): it
  stands at each place, at three more in the city, by a parking lot, at the gas station and by the hangars
  and turns right round, then rides the F-16 round the map at Mach 0.9, low along the runway at Mach 1,
  across the city and round it, and prints the frame rates and any frame over 40 ms (with how many shader
  pipelines were made in it and the slowest tick, to tell a compile from a busy PC). The preset it names is
  used for the run, not saved. `night` sets the clock to ten in the evening, when the lamps are lit; `noocc`
  leaves the city's occluders off, `nocity` takes the city away and `nodetails` the details, to see what
  each is worth; `only` and the names of spots measures just those, and `only legs` just the F-16. (A spot
  called `city` is also the name of a part: give `only city` and the city's test runs after it.)
- When port 7777 is busy (the owner is playing), a host and a guest can still be tried: give each a small
  `--script` that adds `main.tscn`, makes its own `ENetMultiplayerPeer` on another port and sets it as
  `multiplayer.multiplayer_peer` (the host then calls `_apply_session(_host_draft)`, `_spawn_player(1)` and
  `_enter_game`). The update's plane was checked this way, the guest flying it with real key presses.
- Read the output for `SCRIPT ERROR` / `ERROR` lines.
- Windows shows a firewall prompt the first time a new exe hosts. The owner has to click Allow.

## Controls

WASD move (Shift sprint, Ctrl crouch), Space jump, click to capture the mouse, Q spawn
menu, V VClip flight along your aim (Space up, Ctrl down, Shift doubles speed),
F5 camera, Esc pause menu.
Hotbar: you spawn with Hands, the Multi-Tool and four guns. E picks up an item lying in the world, and
G drops the equipped item. 1–9 or scroll switches. 1 Hands (click shoves, with a strike animation others can see).
2 Multi-Tool: one handheld device with a small screen that lists its modes; hold Ctrl and scroll to pick one.
Gravity Gun (hold click to drag, scroll for distance, hold R to rotate, R + Ctrl snaps 45 degrees, right click
freezes it in place; grabbing again unfreezes), Launcher (right click picks a prop up and holds it in front of
you, click fires it; click without holding punts what you aim at), Remover (click deletes a prop), Cube Resizer,
Welder (click two props to link them; right click to clear a selection or unlink the aimed prop). Its lights
take the mode's color and beams start at its emitter.
Guns (also in Q menu > Guns): 3 pistol, 4 pump shotgun, 5 rifle, 6 sniper, 7 Admin Gun (Q menu only). Click
shoots (hold for the rifle), right click aims down the sights, R reloads (the shotgun loads shell by shell and
pumps). Bullets leave the barrel, so recoil that lifts the gun lifts the shots. Head shots do more damage.
Sniper: bolt action, five rounds; right click steps the scope in, to a closer zoom, and out again (a toggle,
not a hold). It is only accurate standing still and scoped, and a body shot knocks a player out.
Admin Gun: a red pistol with a dragon on it. Hold left click for 200 rounds a second; hold right click for the
same stream with a small explosion where it lands. It never runs dry.
Basketball: E picks a ball up, hold click to wind up (a dotted arc shows the throw), let go to throw.
Guns and tools are hidden while driving or knocked out.
The Q menu opens Import OBJ. Choose a file, adjust dimensions and physics, then spawn
it for everyone. Drag to spin the preview and scroll to zoom. The lobby background also
orbits when dragged. Session models in the Q menu respawn imports with their saved physics.
The host shares up to 2 MiB of geometry once per model and sends the cache to late joiners.
The cache stays available after Clear All and resets when you leave the session.
Backtick opens the sandbox console. Anyone can inspect the session or respawn.
`players` lists everyone with their number (the Esc menu shows the same line under the map's name: the host
is 1, guests 2, 3... in the order they joined, and a number stays with its player when others leave).
`tp <number>` puts you beside that player, and `tp <place>` at one of the map's places (the Mega Map's are
`airport`, `runway`, `city`, `test` and `roads`). Neither works from a seat.
When host cheats were enabled in Game setup, the host can also set the time, toggle
the clock, give themselves tools, clear props, or spawn named props.

Cars: E to get in or out. W accelerates, S brakes and then reverses, A/D steer, Space is the handbrake
on the rear wheels. W and S push their pedal to the floor in about a third of a second. With "Limit
steering at speed" on (Esc > Settings; it is on unless switched off) A or D turns the front wheels as far
as the tyres can use at that speed and no further: to full lock when slow, a few degrees on a fast road,
and when the tail is out, as far into the slide as the car is sliding, so holding the opposite key is the
right amount of opposite lock. Switched off, a key goes to full lock at any speed, which at speed ploughs
the car straight on or spins it. Nothing else helps: no anti-lock brakes, no traction or stability control,
and nothing lifts off, brakes or steers for the driver. S floored locks the wheels on anything slippery.
The gearbox is automatic; the bottom right shows the gear (N, R, 1-7), the revs and the speed. Grip depends
on what the tyres are on (road, grass, dirt, snow, ice). A sliding tyre keeps its grip (Shift's tyre loses
none past its limit), but a wheel that spins or is locked has little of it left for cornering. A car with
nobody in it stops its engine and keeps its handbrake on. A car stuck on its roof flips back onto its
wheels after 2.5 s. F5 switches to the driver's seat: both cars have a cabin with a dashboard and a
steering wheel that turns.
Cars break. The body crumples where it is hit and stays that way, hard landings burst tyres and bend the
suspension (the Sports Car's tyres from a 3 m drop, the Drift Car's from 6 m), wheels come off (into a wall
at 100 to 160 km/h, or dropped 6 m in the Sports Car and 12 m in the Drift Car), a crushed engine loses
power and dies, a holed radiator steams until the engine boils, and the windows crack and fall out.
Bullets burst tyres and break glass. A wreck stays a wreck: remove it and spawn another.
Sports Car (the starter car; Q menu > Vehicles): a low supercar with its engine behind the seats,
all-wheel drive (a fifth of the torque to the front wheels), seven gears and downforce; 100 km/h in 3 s.
It grips and stays straight: flat out with a steering key held it slides a little and comes back. Space
locks the rear wheels and swings the tail round.
Drift Car (Q menu > Vehicles): a turbocharged saloon with rear-wheel drive, a limited-slip differential
set as tight as Shift's goes, and a lot of lock (54 degrees). W floored spins the rear wheels through first
and second gear. Floor it with A or D held and the tail swings out, and it spins unless the driver catches
it: the opposite key and W worked on and off hold the slide. Space with a steering key starts a slide too.
The rear tyres smoke while they slide. (Shift has no turbocharger: the turbo is the shape of the torque
curve and the sound.)
Cessna 172 (Q menu > Vehicles): E by the cabin to get in or out. W pushes the nose down and S pulls it up,
A/D roll it (and steer it on the ground), Z/C are the rudder pedals, Shift/Ctrl move the throttle, F/R lower
and raise the flaps a notch (10, 20, 30 degrees), Space is the wheel brakes. The engine starts when you get
in and stops when you get out. The bottom right shows speed, height, climb, revs, throttle and flaps, and
STALL in red. F5 switches between the pilot's seat and a view from behind; the mouse looks around. The wings
stay banked the way you leave them, and the pilot will not pull it into a stall, so holding S is safe.
Taking off on the Range: spawn it at the east end of the grey test grid facing the spawn platform, F twice
(flaps 20), hold Shift to full throttle, hold S. It is off the ground in about 125 m; then turn inside the
valley as it climbs. The invisible walls at the map's edge do not stop a plane; the mountains do. Getting out
in the air leaves it gliding with the engine off.
F-16 (Q menu > Vehicles): E by the cockpit to get in or out. W pushes the nose down and S pulls it up: the
stick asks for g, the computer gives up to 9 g and will not let the wing stall, so holding S is safe. A/D
roll it (and steer the nose wheel on the ground), Z/C are the rudder pedals, Shift/Ctrl move the throttle,
and the last third of the lever is the afterburner. G raises and lowers the wheels (only in the air). Space
is the wheel brakes on the ground and the speed brakes in the air. The bottom right shows speed, Mach
number, height, climb, g, power or AFTERBURNER, and the wheels. With the stick let go it keeps its bank;
banked, its nose slowly drops, so keep a little S in a turn. F5 switches between the cockpit and a view
from behind.
It needs about 350 m to take off and the grey test grid is 150 m. From the east end facing the spawn
platform hold Shift and S: it runs off the end of the grid at about 115 kt and climbs away on its engine;
then ease off S and press G. Low down in afterburner it is through Mach 1 in seconds. A cloud cone forms
round it near Mach 1, mist streams back over the wings and lines trail from the tips when it pulls hard at
speed, a flame with shock diamonds comes out of the nozzle in afterburner, and whoever it passes faster
than sound hears nothing until the boom.
Aeroplanes break, the same for everyone. The Cessna is fragile. A wing that catches a pole, a tree or a
building at flying speed is torn off: the outer part, beyond the strut, from a lighter hit, and the whole
wing from a hard one or one inside the strut, with a ball of fire from its fuel tank and the wing left
burning. At a walking pace the wing tip is only bent and the plane swings round what it caught. Touching down
harder than about 3.5 m/s folds the nose leg and curls the propeller, which stops the engine; from 4.5 m/s
all three legs fold and it slides on its belly. Flown into the ground it crumples from the nose back and the
windows break; nose first from about 100 kt it is destroyed: wings and tail come off and the fuel goes up in a
fireball 15 to 20 m wide. The F-16 is built for 9 g: a wing tip dragged along the runway, a landing with the
wheels up and a slow knock leave it dented at most. Its legs fold from about 4.5 m/s of sink, a wing into a
pole at 150 kt comes off, and flown into the ground or a building at speed it is destroyed in a fireball 70 m
wide that throws props and players back as a bomb does, and the wreck burns for three minutes. An aeroplane
with part of a wing gone rolls and goes down (the F-16's computer can hold it level while it is fast), one
without its fin slews about. A hit that changes the cabin's speed by more than 12.8 m/s (46 km/h) knocks the
pilot out: their body drops beside the wreck and they respawn as usual. Fires die down over two to three
minutes and blacken what they burn. Nobody can get into a destroyed aeroplane: remove it and spawn another.
A new aeroplane cannot break in its first three seconds, so dropping in from where it was spawned does not
hurt it. Bullets and bombs do not damage aeroplanes.
Explosive Barrel and Propane Tank (Q menu > Explosives): shoot one and it blows up; a blast sets off the others nearby.
Bomb (Q menu): smack it into something (drop it, slam it with the Gravity Gun, launch it at
a wall) and it blows everything nearby away.
Nuke (Q menu > Explosives): goes off the same way, with a white flash, a mushroom cloud and a shockwave that
throws props, bots and players back out to 170 m. Players within 48 m do not survive.

Map: a concrete spawn platform (10 x 4 m, 2 m high, stairs at both ends, `spawn_pad.gd`) at the center of a grassy clearing; the grey test grid (150 x 150 m, with
ramps, stairs, cubes, a wall and a 20 m tower) is about 75 m east. Drive straight across
the grid to the 104 m wide, 16.5 m deep bowl; mountains ring the
edge and invisible walls stop walkers 330 m out. The industrial yard is northwest of spawn
and contains two warehouses, a workshop and a site office. The photo the owner sent (`assets/sky_face.png`)
hangs 500 m above the spawn at 4.5% opacity on purpose (`scripts/world/range/world.gd`); it is meant to be
barely visible. The host spawns one donut near the spawn box with the starting items.
A basketball court with two hoops and two balls is on the test grid (southwest part, at x 96, z 44).
While `WINTER` is on the Range is snowed in, with a decorated tree 20 m north of the spawn platform.

Flat Test Map (pick it where the map is chosen when hosting): nothing but level grey ground in every
direction, as grippy as a runway, with a yellow cross where you spawn. Made for the planes and for speed runs.
Things start to shake many tens of kilometres from the middle: the game's numbers get coarse out there.

Mega Map (pick it where the map is chosen when hosting): 12 km of hills, fields and forest with mountains
round the edge, the same on every computer. You spawn on the airport's apron in the south. The runway is 3 km
long and 45 m wide and runs east-west, with a taxiway beside it, and the mountains leave a gap in line with it
at both ends, so a jet can leave and come back low. The test area in the north-west is 1.7 km of level
asphalt with a 1 km drag strip (a line at 402 m), a skid pad (circles of 30, 60 and 100 m), ramps of 15, 30
and 45 degrees and three pairs of jumps. The city in the north-east is 1.4 by 1.6 km: eight
avenues of four lanes running north-south and seventeen two-lane streets with parking places along the
kerbs, with crossings, and sidewalks a kerb (14 cm) above the street. About 950 buildings stand on its 112
blocks, from sheds along the east side to glass towers of 180 m in the middle, and thirteen blocks are
parking lots. Its landmarks: a stepped tower with a spire (273 m) and a domed hall with columns facing each
other across the street that `tp city` puts you on, an observation tower (313 m) in the north-west and an
arena with a pitch in the south-east, which can be driven into. Windows are lit at night. Everything is
solid: buildings are walls to crash into, not places to go inside. The streets have lamps, traffic lights
that change (for show: nothing obeys them), benches, bins and cars parked along the kerbs and in the lots;
at night the lamps light the streets. A gas station stands on the road in from the west, and two open
hangars at the west end of the apron (a plane fits through the doorway: 26 m wide, 7 m high). The runway
and the taxiway have edge lights. Seven two-lane roads (30 km) join the
places, meeting at a junction in the middle (`tp roads`): the Pass road over the northern hills is the
twisty one and comes into the city from the north, the City road from the west and the East road from the
south, and the East and West roads run round to the airport. Tight bends have guardrails and arrow signs, a
power line follows the Airport and City roads, and a green board at each end of a road says where it goes
and how far. Three dirt tracks (10 km) branch off into the hills; the Farm track has wooden fences. Beyond
the mountains the ground is level and endless.

## Gotchas

- Godot strips `_Loop` from animation names on import. The mannequin's animations are
  Idle, Walk, Jog_Fwd, Sprint, Jump, Jump_Land, Jump_Start.
- The mannequin faces +Z, so the model is rotated by PI. Mesh surface 0 is the body
  (player color), surface 1 is the joints.
- Movement reads physical keys. Q, V and F5 accept keycodes too. Tool number keys are physical.
- Terrain3D uses full-map collision so props still have ground when the host camera is
  far away. Run `tools/test_range.gd` after terrain changes to check region seams, the
  bowl, and ragdoll pickup. `tools/bake_range.gd` regenerates the layout and paint
  from code, overwriting edits in the generated regions.
- The compiled garage bake includes hidden perimeter and ceiling lights. Keep its
  `garage_compiled.lmbake` and EXR atlas beside the compiled scene. Garage structure uses
  visual layer 19 so the local shadow lights can track moving casters separately.
- On-foot movement uses ground acceleration and friction, directional air acceleration,
  and a 0.28 m step height for static geometry. On stairs the body rides up over each edge
  (`_step_up`, which finds the next step with rays before the body touches it: bumping into
  it first stopped the player on every step of narrow stairs) and keeps walking down them
  (`_stepping_down`) instead of falling from tread to tread; `_stands()` is what the animation
  and the feet treat as standing.
- Fullscreen is a borderless window the size of the screen (`settings.apply_display`), not
  Godot's fullscreen modes. On the owner's PC both Godot fullscreen modes (even in an empty
  project) dropped to ~250 FPS with a 50 ms freeze every second while the window had focus.
- Cars: a `VehicleBody3D` never sleeps while its `VehicleWheel3D`s are in the tree, so a car at rest takes
  them out (`resting` in `scripts/vehicles/cars/car.gd`). `linear_velocity` read after `apply_impulse` in the same tick is the old
  one; `PhysicsServer3D.body_get_state` has the new one. The contact impulses Godot reports are a tick late,
  so `Car._knocked` goes by how the collision changed the body's velocity.
- Shift's own stepping of a wheel's speed (`STEADY_WHEELS` off in `scripts/vehicles/cars/shift_physics.gd`) shakes every wheel
  that rolls slower than about 60 to 90 km/h: its speed jumps past the road's and back each step with the
  tyre at the limit of its grip both ways (coasting at 20 km/h, all four tyres read as sliding, and the
  squeal and smoke followed). Leave it on. Shift's tyre also gives no force at all to a car moving slower
  than 1 mm/s, so a car standing perfectly still never pulled away (`_slip_calc` has the fix).
- Timing physics: `Performance.TIME_PHYSICS_PROCESS` is the slowest tick of the last second, not the last
  tick, and `Engine.time_scale` lengthens every physics step instead of running more of them. Time a tick
  from the `physics_frame` signal to the next `process_frame`.
- `tools/make_update.py` does not pack `.gdshaderinc` files, so shaders cannot share code through includes.
- A car's `seat` (`Car.SPECS`) is the top of the cushion: `scripts/player/player_stride.gd` puts the hips about 0.1 m above
  it and leans only the spine back, so the head ends up higher than the numbers suggest. Check a new cabin
  with a picture from outside. The player's node does not turn with the car it sits in, so the first-person
  camera's step back (`head`) is turned by the car's basis in `scripts/player/player.gd`.
- Car glass: `tools/build_cars.gd` gives every glass triangle its pane in the first number of its UV (0
  windscreen, 0.25 rear window, 0.5 left, 0.75 right, 1 a lamp cover) and `car_glass.gdshader` cracks by it.
- The plane's body has `can_sleep` off: Godot's own falling asleep fights the impulses of its legs. `scripts/vehicles/aircraft/plane.gd`
  puts it to sleep itself (nobody aboard, propeller stopped, still for 1.5 s) and wakes it when the ground
  under a wheel changes.
- The player's camera rig (`Yaw`) has physics interpolation off under an interpolated player. A camera placed
  each frame against another body (the cockpit view) must be set relative to
  `cam_pitch.get_global_transform_interpolated()`, or it sits a metre behind where it should while moving.
- A ray cast straight down at whole-number x and z misses Terrain3D's collision in places. Sample a little off
  the grid (x + 0.37).
- `scripts/props/props.gd` sends positions every fourth physics tick, 15 times a second, not the 20 that `SYNC_INTERVAL`
  says: its timer is a hair above zero on the third tick. Guests measure the real spacing (`_pose_period`).
- A player's body is kinematic: put somewhere else in one go, the physics engine has it travel there within
  that tick, and whatever it touched where it stood is flung at that speed (a chair left at 57 m/s when its
  sitter stood up, and a guest stepping out threw the car). Every such jump in `scripts/player/player.gd` (out of a seat, a
  respawn, a teleport) goes through `_arrive()`, which keeps the capsule off for two ticks. A copy of another
  player that is further than `REMOTE_SNAP` (5 m) from where it really is jumps there instead of gliding
  through whatever is in between, and a copy that leaves a seat is stepped out on every computer at once
  rather than waiting inside the car for its owner's new position. `_arrive()` also sets the body down as if
  it had always stood there (its mode goes to static and back): whoever stands on a kinematic body that jumps
  is carried along at that speed, capsule or no capsule, and a newcomer was thrown 9 km when the copy of
  another player under it jumped to its real place. A copy of another player is not solid until its first
  real position has arrived (`_placed`).
- Two players standing in the same spot lift each other into the air (each rides the other's copy). So
  everyone spawns on a spot of their own, by player number, and `tp` looks for a free spot around the one
  asked for.
- `ground.height_at()` is NaN beyond the Range's Terrain3D regions, 512 m from the centre. `_catch_tunneling`
  in `scripts/props/props.gd` takes NaN as "no ground here"; before that, every prop that got so far (the Cessna too) was
  pinned at the terrain's edge. Anything else that asks for the ground's height out there must check `is_nan`.
- The jet's effects and sounds are only made when there is a display, and `JetEffects.build` runs before the
  jet is in the tree, so nothing in it may use global transforms. The side of a `CylinderMesh` only uses the
  top half of its UVs (v from 0 to 0.5): the flame's shader goes by the vertex's height instead.
- The Flat Test Map's `scripts/world/flat.gd` raises the camera's `far` to 30 km every frame, over the view distance
  setting, so its ground reaches the horizon from the air (one sheet, so it costs nothing). `scripts/player/player.gd` sets
  `far` from the setting every frame, so `scripts/world/flat.gd` runs after it (`process_priority`).
- Terrain3D takes `change_region_size`, `set_vertex_spacing`, `set_mesh_lods`, `set_mesh_size` and
  `set_collision_mode` only once it is in the tree (`scripts/world/mega/mega.gd` sets them after `add_child`).
- Terrain3D draws its finest ground round the camera and moves it there on its physics tick. It switches
  that tick off for good if it finds no camera on its first one, and `set_camera` does not switch it back
  on. The Mega Map's land is built before the player is, so `scripts/world/mega/mega.gd` switches it on again
  (`set_physics_process(true)`). Without that the fine ground stays at the middle of the map and everywhere
  else is drawn in triangles 16 to 64 m across, which cover the roads' shoulders on a slope. To see it, call
  `RenderingServer.set_debug_generate_wireframes(true)` before the map is made and set the viewport's
  `debug_draw` to wireframe.
- The Mega Map's ground is solid through a body of its own (`GroundSolid`: one height field per region),
  not through Terrain3D's collision, which took 4.5 s to make for a map this size. The body carries the
  Terrain3D as its meta `terrain`, which is how `scripts/world/surfaces.gd` finds the paint under a tyre. Godot's physics
  cuts each square of a height field from (x+1, z) to (x, z+1), and `height_at()` in `scripts/world/mega/mega_terrain.gd` does
  the same, so it is the height a wheel finds. Terrain3D's own `data.get_height` blends the four corners and
  is up to 0.7 m off between heights on a slope.
- A ray cast straight down a triangle's edge can miss both triangles: `tools/test_mega.gd` samples a road a
  little off its stations.
- The land under a road lies 0.35 m below the road's surface (`ROAD_DROP`), level across the road and its
  shoulders and blending into the hills beyond. Where a road ends on another, the main road is made level
  across the junction (`profile()` in `scripts/world/mega/mega_layout.gd`); let the slope come back on gently after it, or cars
  leave the ground at the crest.
- The Mega Map shares the firs' meshes with the Range, whose winter look repaints them: `scripts/world/range/winter.gd` puts
  them back when the Range is left (`_exit_tree`). The Mega Map has no winter look.
- In a shader, a pixel's width (`fwidth`) is rubbish inside an `if` that the pixels beside it do not take: it
  drew dotted lines where one kind of street marking met the next. `scripts/world/mega/mega_paving.gdshader` works out every
  kind of marking for every pixel and then picks one. `length`, `sign` and `out` cannot be the names of
  variables in a shader.
- Two flat pieces of a mesh that meet with a corner of one part-way along the other's edge leave a line of
  open pixels between them: the city's streets are cut into crossings and stretches that share their corners.
- Under this sky a colour of 0.05 looks like dark asphalt, 0.18 like light concrete and 0.3 nearly white, and
  at night a glow of 0.4 is already bright: the city's colours (`TINTS` in `scripts/world/mega/mega_city.gd`) and its lit
  windows are smaller numbers than they look.
- The city's far-away versions hang on `visibility_parent`: a district's full mesh is shown only while its
  plain one is hidden for being nearer than `NEAR`, and the plain ones only while the whole-city mesh is
  hidden for being nearer than `SKYLINE`, so never two at once (counted from above: 15,647 triangles of city
  at every height from 700 to 4000 m). Occlusion culling is switched on for the viewport only while the
  camera is within 1.5 km of the city's middle (`_process` in `scripts/world/mega/mega_city.gd`).
- The city's streets and sidewalks are on visual layer 2 (`GROUND_LAYER` in `scripts/world/mega/mega_city.gd`). The street lamps'
  light on them is painted by `scripts/world/mega/mega_paving.gdshader` (`lamp_light`, which repeats where `scripts/world/mega/mega_details.gd`
  stands the lamps: change both together), and the fourteen real lights that `scripts/world/mega/mega_details.gd` moves to the
  lamps nearest the camera (for walls, cars and players; no shadows) leave that layer out, or the ground
  would be lit twice. Bullet-hole decals (`scripts/items/guns.gd`) name layer 2 for that reason.
- The details' solid parts are boxes handed straight to the physics server (`_solid` in `scripts/world/mega/mega_details.gd`:
  `body_add_shape` on a few static bodies, one shared `BoxShape3D` for each size, no nodes). 8,800 of them
  cost nothing on a physics tick (0.12 ms with them and without).
- Two meshes that take over from each other at a distance (`visibility_range_begin` and `_end`) are each
  measured from the middle of their own bounds: give the second the first's as its `custom_aabb`, or there is
  a band where both are drawn or neither (the parked cars in full and as boxes).
- `discard` in an opaque shader moves the whole material onto the slower alpha-tested path, so the stop sign
  is eight-sided geometry, not a square with its corners thrown away.
- A road that ends at the city has the last two points of its `via` in line, so that it arrives square to
  the edge: the City road used to arrive 24 degrees off, which left a wedge of open ground 0.35 m deep
  between its end and the street. The streets' floor also reaches a metre under each arriving road's end.
- A lambda in GDScript holds its own copy of a local variable: putting a new value in the variable afterwards
  does not reach it. Hand it a dictionary or an array and write into that (the F-16's legs in
  `tools/test_mega.gd`).
- Building the Mega Map's land: the engine's worker pool ran it three times slower than threads of its own
  (`_spread` in `scripts/world/mega/mega_terrain.gd`), and a thread that reads the object's variables in its inner loop slows
  all the others down (hold them in locals first).
- Godot's guard against tunnelling (`continuous_cd`) stops a fast body dead: when a shape moves more than
  about a third of its own length in a step and something is in the way, the engine takes away all of the
  body's speed, along the ground as well, just before it touches and without a contact to show for it. That is
  why the F-16 used to stop dead against whatever it hit. An aeroplane has it switched off once its damage is
  armed (`PlaneDamage.arm`) and `PlaneDamage.ahead` works fast collisions out itself.
- Shape queries: `cast_motion` does not see what the shape already overlaps where it starts (it answers that
  the way is clear), `get_rest_info` only answers for a shape that is really inside something (the sweep puts
  it 4 cm in), and neither honours `add_collision_exception_with`: list the bodies in `exclude`
  (`PlaneDamage.ignore`, `add_kin`).
- An aeroplane's collision shapes are the model's own until its first part comes off (`_split` in
  `scripts/vehicles/aircraft/plane_damage.gd`). Swapping them for a shape per part when it was spawned moved the Cessna's take-off
  figures by a metre: its tail brushes the ground when S is held, and the new shapes were not quite the old.
- The Q menu spawns a prop where the player aims, and with nothing within 15 m that is 4 m in front of the
  camera, often a few metres up: an aeroplane drops in. That is why nothing breaks in its first three
  seconds (`FRESH`).
- Two `RefCounted` objects that hold each other are never freed (an aeroplane's `Flight` and its `Wreck`: the
  wreck lets go when the body leaves the tree). The sign is `ObjectDB instances were leaked at exit` after a
  test, with `RID allocations of type 'P12GodotShape3D' were leaked` when they held shapes.
- A test that puts an aeroplane somewhere in one go must call `PlaneDamage.forget` on its wreck, or the jump
  in speed is taken for a crash (`send()` in the two tests; `scripts/props/props.gd` does it for pushes and blasts).

## Status (keep this short and current)

- Each hand in a gun's `hands` (`scripts/items/guns.gd`) is [palm point, finger direction, back of the hand, thumb direction] in
  gun space; `HAND_CURLS` (picked by `right_curl` / `left_curl`) bends the fingers, and the thumb is swung along the
  weapon. The hand directions and the first-person shoulders were fitted so both wrists stay close to straight;
  `scripts/player/player_weapon_pose.gd` also swings each elbow to where the wrist and forearm are least twisted.
  First-person arms keep one shooter's stance at every look angle and are drawn from the shoulders down: a long
  gun's butt sits in the right shoulder (`VIEW_STOCK`), other items hang off `VIEW_SHOULDERS`.
- Guns and held tools use the mannequin's or imported model's own arm lengths, including in first person.
  Third-person carry and aim poses blend independently from locomotion. The weapon and support
  shoulder move together as the player aims up or down.
  Reloads move and turn the support hand through separate grip poses.
- Seen once, not reproduced: a player's mannequin frozen in one pose.
- A knocked-out player's ragdoll is always the mannequin, also when they wear an imported model.
- Hands shove in first person has no visible arms; the strike animation shows in third person and to others.
- A model imported as your player has shorter first-person arms than the mannequin, so its arms reach
  further across the screen when aiming a long gun.
- The Admin Gun, the nuke and the cars have only been tried on one PC (host and guest side by side), not over the internet.
- The cars' engines are recordings (V8 for the Sports Car, inline six for the Drift Car; sources in
  `assets/audio/SOURCES.md`); their other sounds also use recordings and Foley. `ENGINE_DB` and its neighbours in
  `scripts/vehicles/cars/car_audio.gd` set the mix.
  The crash, glass and tyre-burst sounds were only measured for loudness and clipping.
- The plane has only been flown on one PC (host and guest side by side). It has no working gauges, fuel use
  or passenger seats, and its stall horn has not been heard in a test. The Range has no runway: the test
  grid is the only flat strip and the valley is about 700 m across. Its sounds were measured (loudness, pitch
  against the revs, no clipping), not judged by ear. Figures from `tools/test_plane.gd` with one pilot (817 kg;
  the book's are for 1089 kg): 123 kt flat out at 2750 rpm (book 123), climbs 5.5 m/s at 76 kt (book 3.7), the
  wing stalls at 47 kt clean and 44 with full flap (book, at this weight, about 44 and 40), glides 10.9 to 1
  with a dead engine (book 9), rolls 44 to 55 degrees a second, off the ground in 125 m with flaps 20 and S
  held, stops 155 m after touching down at 50 kt. With the pilot's care on it will not fly slower than about
  56 kt clean in the air, so a player cannot stall or spin it by holding keys.
- The cars drive on Shift's physics since update 94 (7 December 2026). The owner gave up on this game's own
  tyre models after two tries and asked for Shift's code, ported as it is; he has not driven the result yet.
  What he asked for that Shift does not have: Shift 1.2.0 (the MIT-licensed one) has a brush tyre, not
  Pacejka, with no load or camber sensitivity (its Pacejka tyre is only in version 0.3.0, which has no
  licence, so it was not taken); it steps 240 times a second, not 120; and it has no automatic gearbox, idle
  speed, handbrake, turbocharger, welded differential or coupling between the axles. Shift itself was never
  run here (running the downloaded project was not allowed), so the port was made by reading it and nothing
  was compared against the original. The changes to its maths are listed in `scripts/vehicles/cars/shift_physics.gd`'s header. If
  he finds a car wrong, the knobs are in `SPECS` (`grip`, `bite`, `split`, `diff`, `brake`, `launch`,
  `steer_speed`) and `STEER_BITE`, `STEER_KEY` and `PEDAL_DOWN`: tune Shift's values, do not write another
  tyre.
- Rough edges of Shift's model, left as they are: its springs have no bump stop (squeezed right up, a wheel
  lets the body down onto the ground, and on a hard landing the tyres sink a few centimetres into it); a
  kerb no longer hurts a tyre; a tyre loses no grip past its limit; a standing car's speed flickers by a few
  cm/s until it falls asleep (it does not creep, also on a 15 degree slope); braking while rolling backwards
  locks the wheels at once; and S held to a stop lets the brakes go at walking pace to take reverse. One
  tick of a driven car costs about 0.4 ms.
- A car's soft body is one grid that bends the whole car. Doors, bonnets and bumpers do not come off, and
  there is no fire or fuel. Figures from `tools/test_car.gd` with the steering limit on. Sports Car (1560
  kg): 100 km/h in 3.05 s, stops from 113 km/h in 50 m without locking a wheel, corners at 0.86 to 1.06 g,
  slides 8 degrees and comes back in a lane change at 100 km/h with the keys held far too long, will not
  hold a power slide (3 to 6 degrees with the throttle floored), and has its tail out 39 degrees after a
  handbrake turn from 80 km/h; against a wall it stops in 0.26 m from 30 km/h, 0.46 m from 56 (radiator
  holed), 0.80 m from 100 (a front wheel off) and 1.18 m from 160 (both front wheels off). Drift Car (1390
  kg): 100 km/h in 5.7 s with the rear wheels spinning through first and second gear, stops from 89 km/h in
  40 m, corners at 0.79 to 0.88 g, spins with W and a steering key held down, and the test's key driver
  holds its tail out 25 to 28 degrees from 50 up to 129 km/h with opposite lock and the throttle; against a
  wall 0.25 m from 30 km/h, 0.58 m from 56 (engine at half) and 0.81 m from 100 (front wheels off, engine
  dead). With the limit off the Sports Car ploughs at full lock (1.04 to 1.07 g) and the Drift Car spins
  when a key is held at speed. A guest drove the starter car with real key presses (`--test-items`).
- Both cars are recognisable real cars (fan-made models, credited in `assets/CREDITS.txt`). The Drift Car's
  model is CC BY-SA, so the changed copy in the game is too. In first person the driver's own body is not
  drawn, so the seat he sits on shows. A player wearing a tall imported model has its head through the
  roof; the mannequin fits.
- The F-16 has only been flown on one PC (host and guest side by side). It has no weapons, fuel use or
  working instruments, and its sounds were measured (the delay, the Doppler shift, when the boom arrives),
  not judged by ear. The Range is too small for it: the terrain ends
  512 m from the centre with only cloud beyond, and it gets there in seconds; there is no runway. The Flat
  Test Map has the room (it takes off there in about 390 m). Figures from
  `tools/test_jet.gd` (10.7 t with its pilot): in afterburner Mach 1.29 at 300 m (real 1.2) and 2.13 at 11 km
  (real 2.0); on dry power Mach 0.98 at 300 m and 1.17 at 11 km (real about 0.95, so a little generous);
  climbs 301 m/s (real about 250); pulls 9 g from about 440 kt and 7.4 g at 350 kt; turns 22 degrees a second
  for 12 s; rolls 230 to 245 degrees a second, a full roll in 2 s (`ROLL_MOST` is 240: the real computer asks
  for up to 324, which was too quick on keys); loops in 16 s; off the ground in 352 m at 171 kt; touches down
  at 140 kt and stops in 621 m; the wheels fold away in 4 s. One tick of its flight costs about 0.3 ms.
- Both aeroplanes break since update 98 (7 December 2026); the owner has not tried it yet. Before and after,
  every number the two flying tests print for an aeroplane that is not hit was the same (97 and 191 lines).
  What the parts bear is worked out, not measured: from the loads each aeroplane is certified or built for
  (the Cessna 3.8 g and a landing sinking 2.6 m/s under 14 CFR 23, the F-16 9 g with full internal fuel and a
  landing sinking 10 ft/s), typical weights of wings and tails, the fuel each really carries (the Cessna 43
  US gallons of petrol in its two wing tanks, of which the game puts 36 kg in each; the F-16 7,000 lb of
  kerosene in the fuselage and wings, of which the game puts 975 kg in each of two fuselage tanks) and how
  fuel fires burn (a fireball 5.8 m wide and 0.45 s long for each cube root of a kilogram; pools burning
  0.055 kg/m2 a second for petrol and 0.039 for kerosene). The sources are beside `WRECK` in `scripts/vehicles/aircraft/plane.gd` and
  `scripts/vehicles/aircraft/jet.gd`. If he finds one too weak or too tough, the knobs are `bears` for each part there, `LEG_BEARS`,
  and `SOAKS`, `HARD_HIT`, `KNOCK_OUT` and `MIST` in `scripts/vehicles/aircraft/plane_damage.gd`.
  Figures from the tests, a pilot aboard. Cessna: lands sinking 3.1 m/s with nothing broken, 3.6 folds the
  nose leg and bends the propeller, 4.5 folds all three, and at 9 the cabin is still at 92%; a wing tip into
  a pole at 10 kt is bent (81%) and swings it round 63 degrees, at 60 kt the outer wing comes off and it
  comes to rest 135 m on with its pilot all right, inside the strut at 60 kt or anywhere at 100 the whole
  wing comes off with a fireball of 10 to 15 kg of fuel (12 to 14 m wide); into the ground at 40 degrees:
  at 45 kt the nose is flat and the cabin at 81%, at 70 kt the windows break and the pilot is knocked out,
  at 100 kt it is destroyed (18 kg of fuel in a fireball 15 m wide for 1.2 s; at 140 kt and 60 degrees 44 kg
  and 21 m); a belly landing at 55 kt slides 238 m with the cabin at 98%; with the outer right wing gone at
  96 kt it rolls over and falls at 63 m/s, with half the tailplane gone it still flies level, without its
  fin it slews and sinks. F-16: lands sinking 3.7 m/s with nothing broken, all three legs fold at 4.5, and
  the pilot is knocked out from 9; a wheels-up landing at 150 kt slides 679 m and leaves the rear at 98%; a
  wing tip on the runway for 84 m at 250 kt leaves no mark and into a pole at 15 kt a dent (82%); a wing
  into a pole at 150 kt comes off whole and it rolls into the ground, at 400 kt it loses the wing and flies
  on; into the ground at 150 kt and 30 degrees it is a burning wreck with its nose flat (1115 kg of fuel in
  a fireball 60 m wide for 4.7 s), at 300 kt and at 600 kt destroyed (1755 kg, 70 m, 5.4 s); into a
  building at 40 kt the nose is flat and the pilot knocked out, at 200 kt and above destroyed; with a whole
  wing gone at 420 kt the computer holds it level, at 230 kt it rolls and falls. A tick of the F-16's flight
  costs 0.01 to 0.02 ms more than before, 0.22 to 0.37 ms while it crashes. A host, a guest in the Cessna's
  seat and a late joiner on this PC all saw the same parts come off both aeroplanes, the same fires and the
  same wrecks, and the guest was knocked out and left a body.
  Rough edges: nobody has looked at it over the internet. The crumpling is a squash and a wrinkle of the
  model's own mesh by part, not a grid as the cars have: a wreck's fuselage keeps its outline. Folded legs
  disappear into the belly rather than lie beside it, the Cessna's wing strut and the bottom of its rudder
  stay on the fuselage when the wing or the fin goes, and a control surface that is jammed may still be
  drawn moving. Fire is for show: it does not hurt players, spread or set off explosive props. The pilot's
  body appears beside the wreck, not in the seat. The first damage of a session makes the game stutter for
  a moment while its shader is made. Bullets and bomb blasts do not damage aeroplanes (a blast still throws
  them). A fast hit is stopped up to one tick's travel short of what it meets and finished by the engine's
  own contact. A wreck slides a long way on level ground (the F-16's 480 m after a 300 kt crash): nothing
  digs in. The Cessna's propeller only counts as striking the ground when its tip is 15 cm into it
  (`STRIKE_DEPTH`): at the true radius the hard braked turn of the old ground test, which dips the tip 7 cm
  into the runway, would have bent it and changed that test's numbers. The F-16 at 150 kt and 30 degrees is
  a burning wreck but does not count as destroyed, so it can still be entered.
- The Mega Map has all three of its phases since update 97 (7 December 2026): the land, the airport, the
  test area, the roads, the forest and the console's `tp` (update 95), the city (update 96), and the details
  with a performance pass (update 97). The owner has not said yet what he thinks of the details. He wants
  200+ fps on High at 1440p anywhere on it (Ryzen 7 7800X3D, RX 9070 XT).
  Figures from `tools/test_mega.gd`. Frame rates on High at 2560 x 1440 with everything in (average / slowest
  1% of frames): airport 521 / 348, runway 476 / 327, test area 509 / 343, the junction 457 / 316, top of the
  Pass road 458 / 315, in the forest 392 / 270; in the city on the street between the tower and the hall
  500 / 341, on an avenue among the towers 502 / 337, on a side street 483 / 303, on the road in from the
  west 479 / 313, by a parking lot 515 / 344, at the gas station 501 / 338; by the hangars 507 / 316; in the
  F-16 round the map at Mach 0.9 359 / 243, low along the runway at Mach 1 345 / 237, across the city
  374 / 255 and round it in a steep turn 353 / 230. At night, with the lamps lit, the same to within a few
  per cent. On Max: 180 to 210 standing anywhere, 135 to 153 in the F-16. On High the GPU takes 1.6 to 2.6 ms
  a frame, for 115 to 300 draw calls and 0.6 to 1.6 million triangles. The city is 43,000 triangles in full
  and 13,000 from afar; the details are 473,000 in all, two thirds of them the 3,800 parked cars, which are
  drawn in full only within 240 m, and 8,800 solid boxes. The map is built in about 3.0 s, 0.2 to 0.27 s of
  it the details. The details cost about 5% of the frame rate in the city and nothing on a physics tick.
  These runs were made with a browser open on the owner's PC. In one run of six (on Max, in the F-16) three
  frames of 0.25 to 0.65 s came within five seconds; the same legs flown twice more had none, and the test
  now says how many shader pipelines were made in such a frame, which that run could not yet. The cause is
  not known.
  The F-16 leaves the runway after 366 m with 2.6 km of it left, comes back through the gap in the mountains
  and stops with 1.8 km left. Both cars drive every road from end to end without leaving it (Sports Car: the
  5.5 km Pass road at 117 km/h on average; the dirt tracks at about 57; the Drift Car runs wide onto the
  Pass road's shoulder for 2 s) and a 2.5 km round through town (in from the west, up an avenue, past the
  hall, out to the south) at about 100 km/h on average without touching a kerb or a parked car, the pretend
  driver tapping W and lifting off when the tail steps out: with W simply held through the bends the Drift
  Car spins, as it does everywhere. A host and a guest built the same land, city and details from a seed of
  the host's own.
  Rough edges: the land's heights are 4 m apart, so the banks beside a road are in facets and nothing smaller
  than that is in the land; tree trunks are solid only within 85 m of a player or the camera
  (`SOLID_REACH`), so a prop thrown further than that goes through the trees; there is no water; beyond the
  mountains the land is level for ever; the map is green also while `WINTER` is on. The city's buildings are
  boxes with painted windows and shop fronts: no doors, nothing inside, and the fronts repeat; roofs are
  reached only by flying. The details are plain and part of the map: the parked cars are five simple shapes
  in nine colours, and nothing can be pushed or knocked over (a lamp post, a bin or a parked car stops a car
  dead, as a wall does). The traffic lights change but nothing obeys them, the pumps give no fuel and the
  hangars have no doors. The lamps' light on the streets is painted on, so it does not fall on props or
  players; only the fourteen lamps nearest the camera light those, without shadows. Guardrails stand only on
  the outside of tight bends and above drops (2.9 km of them along 30 km of road). There are no street trees
  and no people. A plane or jet that hits a building stops dead, as against anything. The numbers, `tp`, four
  players and the details on this map were only tried with copies of the game on this PC.
