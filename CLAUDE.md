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
  No push has been made from this PC yet, so the first push will ask the owner to sign
  in to GitHub. Never delete `builds/` (it holds exported games and is gitignored).
- Godot editor: `%USERPROFILE%\Documents\Godot\Godot_v4.7.2-stable_win64.exe`
  (`..._win64_console.exe` next to it prints logs; use that for command-line runs).
- Export templates for Windows x86_64 and Linux x86_64 are installed.
- `Open in Godot editor.bat` opens the project. `Test multiplayer.bat` opens a host and a
  guest window side by side on this PC.
- Linux users can run `tools/open-godot.sh` (set `GODOT_BIN` if Godot isn't on PATH).

## Files

| File | What it is |
|------|------------|
| `boot.tscn` / `boot.gd` | Main scene. The auto-updater; changes to `main.tscn` when done |
| `main.tscn`, `scenes/ui/` | Editable title screen, HUD, pause and graphics panels, spawn catalog, import dialogs and consoles |
| `main.gd` | Session setup, hosting, joining and player lifecycles |
| `scenes/maps/range.scn`, `world.gd` | Editable Range scene with terrain, test grid, bowl, spawn platform and industrial yard |
| `assets/range/terrain.tscn`, `range_terrain.gd` | Terrain3D regions and native loading for older exports |
| `meadow.gd`, `meadow_particles.gdshader`, `meadow.gdshader` | GPU-planted curved grass. Terrain3D paint layers and slopes control placement |
| `scenes/maps/market_world.scn`, `scenes/maps/studio.tscn` | Editable Wide Awake Market and Studio, including their fixtures and environment |
| `scenes/maps/garage.scn`, `scenes/maps/garage_compiled.scn`, `garage.gd` | Editable garage source, compiled garage with baked lighting, and live shadows from moving objects |
| `scenes/player/`, `scenes/props/` | Editable player, bot, vehicle, ragdoll, furniture and pickup templates. Chair `Seat` markers set hip position and recline |
| `host_setup.gd`, `session_rules.gd`, `sandbox_console.gd` | Map and server setup, validated join rules, and the backtick console |
| `atmosphere.gd`, `atmosphere.gdshader`, `clouds.gdshader` | Sun and moon clock, analytic atmospheric scattering, stars, and an animated, depth-tested cloud layer |
| `forest.gd`, `tools/generate_trees.py` | Chunked Sapling firs with custom branch LODs, shadow meshes, and eight-view impostors baked by `tools/bake_tree_lods.gd` |
| `player.gd` | Movement, camera (F5 first/third person), animations, tools, VClip flight |
| `player_stride.gd` | Holds the walking toes in place during contact and adjusts knee and pelvis poses for reach |
| `inventory.gd` | Hotbar inventory (tools you own, keys 1–9 / scroll) and its HUD at the bottom center; local player only |
| `combat.gd`, `sparring_bot.gd` | Host-owned health, recovery and gun fire (hitscan, pellets, impacts), and bots that collapse into physics ragdolls |
| `guns.gd`, `gun_model.gd` | Gun data (pistol, pump shotgun, rifle, plus `TOOL_SPEC` for the held sandbox tool), tracers, smoke, holes, casings; the held model with slide/bolt/pump/magazine animation, reloads and where each hand grips |
| `player_weapon_pose.gd` | Poses both arms around the weapon's palm contacts using the visible rig's arm lengths and finger joints |
| `viewmodel.gd` | Draws first-person guns and arms with their own 52 degree FOV and in front of the world; `apparent()` moves effects to where the gun is drawn |
| `tools/build_guns.py`, `tools/prepare_gun_audio.py` | Blender scripts that model and bake the guns and tool (`assets/guns/`) and trim the gun sounds (`assets/audio/guns/`) |
| `avatar_import_menu.gd`, `avatar_converter.gd`, `avatar_model.gd`, `avatar_rig.gd` | Player model picker and preview, Blender/SourceIO conversion, and animation retargeting for shared GLBs |
| `avatar_workshop.gd`, `avatar_tools.gd` | Steam Workshop lookup, collections, required addons, and portable Blender/SteamCMD tools |
| `items.gd` | Tool list (names, slots, colors) and the tool pickup props you press E on |
| `car.gd` | Sedan, host-side four-wheel suspension and tire forces, guest wheel animation and self-righting |
| `props.gd` | Spawned physics props (ragdoll, crate, ball, car, bomb, tool pickups, OBJ imports), syncing, grab/push/freeze/remove, welds, car drivers, pickups, bomb blasts |
| `furniture_props.gd` | Furniture catalog entries, GLB models and compound collision shapes for each prop |
| `prop_models.gd`, `tools/build_props.py` | Scanned Poly Haven props (wooden crate, cardboard box, barrel, propane tank, trash can, tyre, football, road barrier, floor sign, table, sofa): weight, collision shape and which ones explode. The Blender script downloads and converts them into `assets/props/`. Also builds the framed plain crate. |
| `ragdoll_skin.gd`, `mannequin_look.gd` | Draws a ragdoll as the mannequin by moving its bones onto the eleven physics bodies each frame, and starts one in a character's current pose. The shell and joint materials shared by players, bots and ragdolls. |
| `spawn_menu.gd` | Q catalog with categories, global search and a scrolling thumbnail grid. Add furniture to `furniture_props.gd` and other built-in catalog entries to `CATALOG`. Append new thumbnail slots and run `tools/bake_spawn_thumbnails.gd` with a display. |
| `obj_import_menu.gd`, `obj_model.gd` | Import menu, spinning preview, bounded OBJ geometry, and rigid-body mesh/collision building |
| `grab_outline.gd`, `grab_outline.gdshader` | Outline drawn on props you can grab |
| `pause_menu.gd` | Esc menu (room code and players at the top), Settings, Graphics, Controls, a small Credits link (picture: `assets/credits_picture.webp`). Centered panels using `interface_theme.tres` |
| `graphics.gd` | Graphics presets (Low/Medium/High/Max) and options; the Graphics menu is built from its `OPTIONS` list and `apply()` hands the saved values (`settings.gd`) to the engine |
| `settings.gd` | Saved settings plus runtime flags `menu_open` / `spawn_menu_open` |
| `online.gd`, `mqtt_client.gd` | Room codes: STUN, MQTT signaling, UDP hole punching |
| `interface_theme.tres` | Shared UI theme (FlimLick's). Use its type variations for new UI |
| `assets/` | Mannequin model (Quaternius, CC0), Space Mono font (OFL), credits, the sky photo |
| `protogen.gd` | Secret player look: an original protogen-style robot (visor face, ears, tail) pinned to mannequin bones. Toggled by the faint switch at the very bottom of the Graphics menu (`settings.protogen`), sent to everyone in `_receive_state` |
| `scenes/props/donut.scn` | Donut mesh, sprinkle instances, and compound collision |
| `sfx.gd` | Recorded positional sounds, including the bomb blast. The host plays prop impacts and tool effects for everyone. Sources are in `assets/audio/SOURCES.md`. |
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
- Physics props: only the host simulates. Clients get frozen kinematic copies that
  follow positions synced at 20 Hz. Grabbing: the client sends a target point and the
  host pushes the prop there with impulses. Late joiners get `send_everything_to`.
  The other tools work the same way: guests ask the host (`request_push`,
  `request_remove`, `begin_grab`/`end_grab(freeze)` in `props.gd`) and the host does it for everyone.
- Chairs and cars share host-owned seat occupancy. Press E on a nearby seat to enter and E again to exit.
  The driver of a car sends throttle/steer/brake every physics frame
  (`send_drive_input`) and the host turns them into engine force, brake and steering on
  its rigid chassis (`Car.apply_drive`). Only the car body is synced; its steering angle and
  wheel heights ride along at the end of the pose (`Car.wheel_state`), and guests spin
  their wheels from how fast the copy moves (`Car.animate_copy`). The driver's player sits
  at `Car.SEAT` with its collision off on every computer.
- Ragdolls are eleven bodies in a fixed order, built to the mannequin's joint positions. A knocked-out player
  (not while seated) drops as the prop kind `corpse_<peer ID>` in their color, created by the host with creator 0
  so Undo leaves it alone, and removed when they respawn or leave. Defeated bots become `bot_ragdoll`. Both start
  in the pose the character was in (`RagdollSkin.capture`), and the knocked-out player's camera follows their body.
- Explosive props (`blast` in `prop_models.gd`: the red barrel and the propane tank) go off when the host sees a
  bullet hit them (`shot_as_host`) or a blast reaches them. They use the bomb's blast code with their own radius
  and speed, and do not go off from knocks.
- Bombs (kind `bomb`): the host sets one off when it hits something hard (contact plus a
  sudden velocity change; while held on the Gravity Gun only a sudden stop counts), not
  for 1 s after spawning or right after a Launcher/Hands push. `_explode_as_host` removes
  it, plays `_play_explosion` everywhere and sets the velocity of every prop within
  `BLAST_RADIUS` (each part of a prop the same, so ragdolls fly whole). Other bombs in
  range go off 0.12 s later. Players are not knocked back.
- The full hotbar is granted on spawn and respawn. G asks the host to drop the equipped
  item as a `pickup_<tool>` prop, and E asks the host to pick one up. The host tracks
  ownership and confirms both changes. The optional starter props are a car and a donut.
- The Range ships the same editable Terrain3D regions to every peer. Trees are seeded
  and use that terrain for placement. Commit terrain edits with the update ZIP so peer
  collisions match.
- Tested only with two copies on the same PC. Joining over the real internet is untested.

## Editing authored scenes

Open the map under `scenes/maps/`. Change its `PlayerSpawn` marker to move the two
player spawn positions and its `StarterProps` marker to move the optional car and donut.
In `garage.scn`, move a solid section by selecting its StaticBody3D so the mesh, collider,
and occluder stay aligned. A new garage fixture can join the nearest-light shadow selection
by adding it to the `garage_shadow_fixture` group. After saving edits, run
`godot --headless --script res://tools/compile_garage.gd` from the project folder.
Open `garage_compiled.scn`, select **LightmapGI**, click **Bake Lightmaps**, and save.
Host the map to preview gameplay.


## How updates reach players (read before publishing)

Players download a full build once. On every launch, `boot.gd` reads `dist/version.json`
from this repo's `main` branch on raw.githubusercontent.com. If the version is higher than
what they have, it downloads `update-N.zip`, checks its SHA-256 and loads it as a resource
pack. It skips this when run from the editor.

To publish an update:
1. Raise `version.txt` above both the current `version.txt` and the version in
   `dist/version.json` on GitHub (FlimLick may have published one too).
2. Open the project in the editor once so new assets are imported into `.godot/imported`.
   The update zip needs that cache, and `.godot/` itself is gitignored.
3. Run `python tools/make_update.py` from the project folder. Keep older update ZIPs available while GitHub caches their manifests.
4. Commit `version.txt` and `dist/`, then follow the push rule above.

Starting with v51 the update ships the pinned Terrain3D Windows and Linux x86-64 binaries.
Existing builds load the matching binary from the verified update. Full exports bundle it
via the addon.

The updater cannot change `boot.gd`, `project.godot`, export settings or the Godot
version. Changing any of those means exporting a new full build and sending it to
players (Windows: `builds/windows/MultiplayerPrototype.exe`, Linux:
`builds/linux/MultiplayerPrototype.x86_64`, zip the folder).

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
- `--test-car`: drives a car on the test grid with a pretend driver and prints springs
  settling, acceleration, speed, yaw, steering, braking distance, reverse and whether it
  rights itself after being flipped. `--test-bomb`: a bomb must survive lying still, a
  Launcher toss and being waved on the Gravity Gun, then go off when slammed down; prints
  how fast nearby props flew. Both play offline (no `--host` needed, so port 7777 can be
  in use by a copy of the game the owner is playing).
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
- `--test-guns` (not headless, same as `--test-world`): shoots, aims, fires and reloads each gun, then holds the
  Gravity Gun on a crate; prints rounds after each reload and saves `guns_test_*.png` (first and third person).
- `--test-world` (not headless, e.g. `--path . --resolution 1280x720 -- --test-world`)
  checks ground collision and saves screenshots of the map and the tool HUD as
  `world_test_*.png` in `%APPDATA%\Godot\app_userdata\Multiplayer Prototype\`.
- `--test-ui` (not headless, same as above) saves `ui_test_*.png` of every menu (main menu,
  settings, HUD, spawn menu, pause, controls). Doesn't open the network port. It changes the
  saved graphics settings in `settings.cfg`: back that file up and put it back afterwards.
- Read the output for `SCRIPT ERROR` / `ERROR` lines.
- Windows shows a firewall prompt the first time a new exe hosts. The owner has to click Allow.

## Controls

WASD move (Shift sprint, Ctrl crouch), Space jump, click to capture the mouse, Q spawn
menu, V VClip flight along your aim (Space up, Ctrl down, Shift doubles speed),
F5 camera, Esc pause menu.
Hotbar: you spawn with all tools and guns. E picks up a tool lying in the world, and
G drops the equipped item. 1–9 or scroll switches. 1 Hands (click shoves, with a strike animation others can see), 2 Gravity Gun (hold click to drag, scroll for
distance, hold R to rotate, R + Ctrl snaps 45 degrees, right click freezes it in place;
grabbing again unfreezes), 3 Launcher (right click picks a prop up and holds it in front of
you, click fires it; click without holding punts what you aim at), 4 Remover (click
deletes a prop), 5 Cube Resizer, 6 Welder (click two props to link them; right click to
clear a selection or unlink the aimed prop). Tools 2–6 are one modelled handheld tool, tinted per tool and held in
both hands; beams start at its emitter.
Guns (Q menu > Guns, slots 7–9): pistol, pump shotgun, rifle. Click shoots (hold for the rifle), right click aims
down the sights, R reloads (the shotgun loads shell by shell and pumps). Guns and tools are hidden while driving
or knocked out.
The Q menu opens Import OBJ. Choose a file, adjust dimensions and physics, then spawn
it for everyone. Drag to spin the preview and scroll to zoom. The lobby background also
orbits when dragged. Session models in the Q menu respawn imports with their saved physics.
The host shares up to 2 MiB of geometry once per model and sends the cache to late joiners.
The cache stays available after Clear All and resets when you leave the session.
Backtick opens the sandbox console. Anyone can inspect the session or respawn.
When host cheats were enabled in Game setup, the host can also set the time, toggle
the clock, give themselves tools, clear props, or spawn named props.

Car: E to get in or out. W/S throttle and reverse (S brakes first when rolling forward),
A/D steer (less at speed), Space brake. A car with nobody in it keeps its handbrake on. A
car stuck on its roof flips back onto its wheels after 2.5 s.
Explosive Barrel and Propane Tank (Q menu > Explosives): shoot one and it blows up; a blast sets off the others nearby.
Bomb (Q menu): smack it into something (drop it, slam it with the Gravity Gun, launch it at
a wall) and it blows everything nearby away.

Map: a concrete spawn platform (10 x 4 m, 2 m high, stairs at both ends, `spawn_pad.gd`) at the center of a grassy clearing; the grey test grid (150 x 150 m, with
ramps, stairs, cubes, a wall and a 20 m tower) is about 75 m east. Drive straight across
the grid to the 104 m wide, 16.5 m deep bowl; mountains ring the
edge and invisible walls stop walkers 330 m out. The industrial yard is northwest of spawn
and contains two warehouses, a workshop and a site office. The photo the owner sent (`assets/sky_face.png`)
hangs 500 m above the spawn at 4.5% opacity on purpose (`world.gd`); it is meant to be
barely visible. The host spawns one donut near the spawn box with the starting items.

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
  and a 0.28 m step height for static geometry.
- Fullscreen is a borderless window the size of the screen (`settings.apply_display`), not
  Godot's fullscreen modes. On the owner's PC both Godot fullscreen modes (even in an empty
  project) dropped to ~250 FPS with a 50 ms freeze every second while the window had focus.

## Status (keep this short and current)

- Each hand in a gun's `hands` (`guns.gd`) is [palm point, finger direction, back of the hand, thumb direction] in
  gun space; `HAND_CURLS` (picked by `right_curl` / `left_curl`) bends the fingers, and the thumb is swung along the
  weapon. First-person arms keep one shooter's stance at every look angle (`VIEW_SHOULDERS`, `VIEW_BLADE` in `player.gd`) and are drawn
  from the shoulders down.
- Guns and held tools use the mannequin's or imported model's own arm lengths, including in first person.
  Third-person carry and aim poses blend independently from locomotion. The weapon and support
  shoulder move together as the player aims up or down.
  Reloads move and turn the support hand through separate grip poses.
- Seen once, not reproduced: a player's mannequin frozen in one pose.
- A knocked-out player's ragdoll is always the mannequin, also when they wear an imported model.
- Hands shove in first person has no visible arms; the strike animation shows in third person and to others.
