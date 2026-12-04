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
| `main.gd` | World, lobby UI, host/join, spawning players, notifications, test modes |
| `player.gd` | Movement, camera (F5 first/third person), animations, grab, VClip flight |
| `props.gd` | Spawned physics props (ragdoll, crate, ball), syncing and grabbing |
| `spawn_menu.gd` | Q spawn menu |
| `grab_outline.gd`, `grab_outline.gdshader` | Outline drawn on props you can grab |
| `pause_menu.gd` | Esc menu: settings, Match Info (room code, players, controls) |
| `settings.gd` | Saved settings plus runtime flags `menu_open` / `spawn_menu_open` |
| `online.gd`, `mqtt_client.gd` | Room codes: STUN, MQTT signaling, UDP hole punching |
| `interface_theme.tres` | Shared UI theme (FlimLick's). Use its type variations for new UI |
| `assets/` | Mannequin model (Quaternius, CC0), Space Mono font (OFL), credits |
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
- Physics props: only the host simulates. Clients get frozen kinematic copies that
  follow positions synced at 20 Hz. Grabbing: the client sends a target point and the
  host pushes the prop there with impulses. Late joiners get `send_everything_to`.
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
3. Run `python tools/make_update.py` from the project folder. It deletes the old zip.
4. Commit `version.txt` and `dist/`, then follow the push rule above.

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
  spawns props and grabs one), `--test-client` (client grabs a prop).
- Read the output for `SCRIPT ERROR` / `ERROR` lines.
- Windows shows a firewall prompt the first time a new exe hosts. The owner has to click Allow.

## Controls

WASD move (Shift sprint, Ctrl walk), Space jump, click to capture the mouse, hold left
mouse to grab (scroll changes distance), Q spawn menu, V VClip flight (Space up, Ctrl
down), F5 camera, Esc pause menu.

## Gotchas

- Godot strips `_Loop` from animation names on import. The mannequin's animations are
  Idle, Walk, Jog_Fwd, Sprint, Jump, Jump_Land, Jump_Start.
- The mannequin faces +Z, so the model is rotated by PI. Mesh surface 0 is the body
  (player color), surface 1 is the joints.
- Movement reads physical keys. Q, V and F5 accept keycodes too.

## Status (keep this short and current)

- Published update: version 4 (mannequins, props, spawn menu, grab, merged with
  FlimLick's first UI refresh).
- On GitHub but not published as an update yet: FlimLick's graphite UI, VClip flight,
  the lobby rebuilt around the live arena, docked menus, stacked notifications, grab
  feedback with prop outlines (`grab_outline.gd` / `.gdshader`), and a smoother camera.
- Seen once, not reproduced: a player's mannequin frozen in one pose.
