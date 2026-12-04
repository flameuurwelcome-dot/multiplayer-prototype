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
| `main.gd` | Main menu (one centered card; the Join box takes a room code or an IP), host/join, spawning players, notifications (top right), test modes |
| `world.gd`, `industrial_yard.gd` | The map: Terrain3D terrain, chunked trees, industrial buildings and lights, test grid and driving bowl, mountains, sky and sun |
| `assets/range/terrain.tscn`, `range_terrain.gd` | Editable Terrain3D Range terrain and native loading for older exports. Open the terrain scene in the editor to sculpt or paint it. |
| `meadow.gd`, `meadow_particles.gdshader`, `meadow.gdshader` | GPU-planted, curved blade meshes with wind and distance LODs. The Terrain3D paint layers and slopes control placement. |
| `market_world.gd`, `map_geometry.gd` | Wide Awake Market, with shared structure batching for the market and warehouses |
| `host_setup.gd`, `session_rules.gd`, `sandbox_console.gd` | Map and server setup, validated join rules, and the backtick console |
| `atmosphere.gd`, `atmosphere.gdshader`, `clouds.gdshader` | Sun and moon clock, analytic atmospheric scattering, stars, and an animated, depth-tested cloud layer |
| `forest.gd`, `tools/generate_trees.py` | Chunked Sapling firs with custom branch LODs, shadow meshes, and eight-view impostors baked by `tools/bake_tree_lods.gd` |
| `player.gd` | Movement, camera (F5 first/third person), animations, tools, VClip flight |
| `player_stride.gd` | Holds the walking toes in place during contact and adjusts knee and pelvis poses for reach |
| `inventory.gd` | Hotbar inventory (tools you own, keys 1–9 / scroll) and its HUD at the bottom center; local player only |
| `combat.gd`, `blasters.gd`, `sparring_bot.gd` | Host-owned health, recovery and blaster fire, CC0 blaster pickups, and bots that collapse into physics ragdolls |
| `avatar_import_menu.gd`, `avatar_converter.gd`, `avatar_model.gd`, `avatar_rig.gd` | Player model picker and preview, Blender/SourceIO conversion, and animation retargeting for shared GLBs |
| `avatar_workshop.gd`, `avatar_tools.gd` | Steam Workshop lookup, collections, required addons, and portable Blender/SteamCMD tools |
| `items.gd` | Tool list (names, slots, colors) and the tool pickup props you press E on |
| `car.gd` | Sedan, host-side four-wheel suspension and tire forces, guest wheel animation and self-righting |
| `props.gd` | Spawned physics props (ragdoll, crate, ball, car, bomb, tool pickups, OBJ imports), syncing, grab/push/freeze/remove, welds, car drivers, pickups, bomb blasts |
| `spawn_menu.gd` | Q spawn menu: slim panel on the left edge, sections fold up when you click their heading |
| `obj_import_menu.gd`, `obj_model.gd` | Import menu, spinning preview, bounded OBJ geometry, and rigid-body mesh/collision building |
| `grab_outline.gd`, `grab_outline.gdshader` | Outline drawn on props you can grab |
| `pause_menu.gd` | Esc menu (room code and players at the top), Settings, Graphics, Controls, a small Credits link (picture: `assets/credits_picture.webp`). Centered panels using `interface_theme.tres` |
| `graphics.gd` | Graphics presets (Low/Medium/High/Max) and options; the Graphics menu is built from its `OPTIONS` list and `apply()` hands the saved values (`settings.gd`) to the engine |
| `settings.gd` | Saved settings plus runtime flags `menu_open` / `spawn_menu_open` |
| `online.gd`, `mqtt_client.gd` | Room codes: STUN, MQTT signaling, UDP hole punching |
| `interface_theme.tres` | Shared UI theme (FlimLick's). Use its type variations for new UI |
| `assets/` | Mannequin model (Quaternius, CC0), Space Mono font (OFL), credits, the sky photo |
| `protogen.gd` | Secret player look: an original protogen-style robot (visor face, ears, tail) pinned to mannequin bones. Toggled by the faint switch at the very bottom of the Graphics menu (`settings.protogen`), sent to everyone in `_receive_state` |
| `donut.gd` | The very detailed donut prop (kind `donut`): mesh built once in code from a fixed seed |
| `sfx.gd` | Recorded positional sounds, including the bomb blast. The host plays prop impacts and tool effects for everyone. Sources are in `assets/audio/SOURCES.md`. |
| `tools/make_update.py` | Builds `dist/update-N.zip` + `dist/version.json` |
| `export_presets.cfg` | Windows and Linux export presets (output in `builds/`) |

Almost everything is built in code. The `.tscn` files are tiny.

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
- Cars are props too (kind `car`). The host keeps who drives which car (`_drivers`, sent to
  everyone with `_set_driver`); the driver sends throttle/steer/brake every physics frame
  (`send_drive_input`) and the host turns them into engine force, brake and steering on
  its rigid chassis (`Car.apply_drive`). Only the car body is synced; its steering angle and
  wheel heights ride along at the end of the pose (`Car.wheel_state`), and guests spin
  their wheels from how fast the copy moves (`Car.animate_copy`). The driver's player sits
  at `Car.SEAT` with its collision off on every computer.
- Bombs (kind `bomb`): the host sets one off when it hits something hard (contact plus a
  sudden velocity change; while held on the Gravity Gun only a sudden stop counts), not
  for 1 s after spawning or right after a Launcher/Hands push. `_explode_as_host` removes
  it, plays `_play_explosion` everywhere and sets the velocity of every prop within
  `BLAST_RADIUS` (each part of a prop the same, so ragdolls fly whole). Other bombs in
  range go off 0.12 s later. Players are not knocked back.
- Tool pickups are props of kind `pickup_<tool>`. E asks the host (`request_pickup`); the
  host deletes the pickup and sends the tool to that player (`tool_received`). The host
  spawns a car and two of each tool near the spawn box when a game starts (not with
  `--test-props`, so that test's prop names stay prop_1..3).
- The Range ships the same editable Terrain3D regions to every peer. Trees are seeded
  and use that terrain for placement. Commit terrain edits with the update ZIP so peer
  collisions match.
- Tested only with two copies on the same PC. Joining over the real internet is untested.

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
  with `--test-client` together.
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
  prop contacts, player defeat and respawn, and a sparring bot's attacks, health, and ragdoll.
- `--test-items` (guest; host with plain `--host` and a long `--quit-after`, e.g. 4000, or
  the host quits first and the guest's props vanish): picks up tools, drops one, uses the
  Launcher, then drives the starting car with real key presses and gets out with E.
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
Hotbar: you start with only Hands. E picks up a tool lying in the world (two of each lie in
front of the spawn box; the Q menu spawns more), G drops the one in your hand. 1–6 or
scroll switches. 1 Hands (click shoves), 2 Gravity Gun (hold click to drag, scroll for
distance, hold R to rotate, R + Ctrl snaps 45 degrees, right click freezes it in place;
grabbing again unfreezes), 3 Launcher (right click picks a prop up and holds it in front of
you, click fires it; click without holding punts what you aim at), 4 Remover (click
deletes a prop), 5 Cube Resizer, 6 Welder (click two props to link them; right click to
clear a selection or unlink the aimed prop).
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
Bomb (Q menu): smack it into something (drop it, slam it with the Gravity Gun, launch it at
a wall) and it blows everything nearby away.

Map: spawn box at the center of a grassy clearing; the grey test grid (150 x 150 m, with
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
- On-foot movement uses ground acceleration and friction, directional air acceleration,
  and a 0.28 m step height for static geometry.
- Fullscreen is a borderless window the size of the screen (`settings.apply_display`), not
  Godot's fullscreen modes. On the owner's PC both Godot fullscreen modes (even in an empty
  project) dropped to ~250 FPS with a 50 ms freeze every second while the window had focus.

## Status (keep this short and current)

- Update 46 constrains leg and grab IK at the joints and preserves authored specular
  strength on imported avatar materials. Update 45 added procedural starts and stops.
- Seen once, not reproduced: a player's mannequin frozen in one pose.
