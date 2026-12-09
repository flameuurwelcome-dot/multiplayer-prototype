# Multiplayer Prototype

A physics sandbox with multiplayer and offline play, made with Godot 4.7.2.

## Download and play

Download the Windows or Linux ZIP from [GitHub Releases](https://github.com/flameuurwelcome-dot/multiplayer-prototype/releases/latest). Extract the whole ZIP, then run `MultiplayerPrototype.exe` on Windows or `MultiplayerPrototype.x86_64` on Linux.

## Run from source

1. Run `python tools/fetch_terrain3d.py` (`python3` on Linux) to install the pinned Terrain3D libraries.
2. Open Godot, click **Import**, and pick this folder's `project.godot`.
3. Press **F5** (or the play button).

On Linux, run `./tools/open-godot.sh` from the repository to open it in the editor. It looks for Godot 4.7.2 on your Desktop. Set `GODOT_BIN` to use an executable at a different path. To play straight from the terminal, run `./tools/open-godot.sh main.tscn`. It imports new assets before starting the game.

## Test multiplayer on one PC
1. In Godot: **Debug > Customize Run Instances**, tick **Enable Multiple Instances**, set it to 2.
2. Press F5. Two windows open.
3. Window 1: **Host game**. Window 2: leave the IP as `127.0.0.1`, **Join game**.

## Play with a friend
- **Room code (any network, no port forwarding):** host clicks Host and shares the 6-character room code
  shown in a notification and under **Esc > Match Info**. The friend types it under "Room code" and clicks Join with code.
  Behind the scenes (see `scripts/network/online.gd`): both games find their public address with a STUN server, swap
  addresses through a public MQTT broker (broker.hivemq.com), then punch a direct UDP path through
  both routers. Doesn't work on every network (phone hotspots, some school/work Wi-Fi).
- **Same Wi-Fi:** the friend can also join by the host's IP under **Esc > Match Info**.
- **Backup for tough networks:** the host forwards port **7777 UDP** on their router and the friend
  joins by the host's public IP.

## Controls
WASD moves, Space jumps, and clicking captures the mouse. Q opens the spawn menu. Z undoes your most recent prop. V toggles VClip flight, with Space to ascend, Ctrl to descend, and Shift to fly twice as fast. Hold Ctrl to crouch. While grabbing a prop, hold R and move the mouse to rotate it. Add Ctrl to snap to 45° steps. Right-click to freeze a held prop in place, and grab it again to unfreeze it. F5 switches camera view. Open **Esc > Match Info** for all controls, or choose **Respawn** from the pause menu to return to spawn.

You spawn with every tool and gun. Use **1–9** or the mouse wheel to switch, **G** to drop what you're holding, and **E** to pick up a dropped item. Equip the **Cube Resizer** with **5** and drag a highlighted face edge on a **Resize Cube** with the left mouse button. Drag up or down when facing a side head-on. The opposite face stays in place.

Switch to the pistol, pump shotgun or rifle with **7–9**.
Left click shoots (hold it for the rifle), right click aims down the sights and **R** reloads.
Spawn a **Sparring Bot** from the Things section to practise on. Fast props can cause damage,
and falls leave health alone. When knocked out, your body drops as a ragdoll and you press **E** or **Space** to respawn. The host
can turn off gun damage between players and prop impact damage on the game setup screen.

The spawn menu also has scanned props such as crates, a sofa, a tyre and a football. Shoot an **Explosive Barrel** or a **Propane Tank** to set it off; one blast sets off the others nearby.

## Player models

Open **Esc → Player Model** in a match, or **Settings → Player Model** from the title screen.
Paste a Garry’s Mod Workshop link and select **Load Workshop**. For a collection,
choose an addon first. Choose a player model, adjust any skins or bodygroups it offers,
then select **Preview model** and **Use this model**.
Models over 10 MB show a download warning before you equip them. Select **Do it anyway**
to equip and share the model at its original texture resolution.

The game fetches public addons and their required Workshop items from Steam. It uses
[Valve SteamCMD](https://developer.valvesoftware.com/wiki/SteamCMD) when an item has
no direct download, and reads installed Source game materials when available.
[SourceIO](https://github.com/REDxEYE/SourceIO/releases/tag/5.5.4) converts the model,
rig, and materials into a GLB. On 64-bit Windows and Linux, the first conversion
downloads portable Blender if Blender is missing. App-specific Source shaders are
converted to glTF materials.

**Open file…** also accepts a Garry’s Mod addon `.gma`, a Source `.mdl` with its
`.vvd` and `.vtx` files, or a rigged, self-contained `.glb`. **Save GLB…** exports
the previewed model. The selected model persists across matches and other players
receive its GLB automatically.

## Character animation

Walking, jogging, and crouch movement blend between directional motion-capture
clips on a shared step cycle. The movement controller drives that cycle by
distance traveled. Foot placement adapts planted feet to steps and slopes.
Animation sources and licenses are recorded in [the motion credits](assets/player_motion_credits.txt).

## Settings
In the pause menu (or Settings on the main menu): camera mode, mouse sensitivity, invert Y, field of view,
fullscreen, VSync, max FPS and an FPS counter. They're saved automatically and remembered next time.

If FPS drops when the window has focus, press the backtick key in a match and run `perf`. For the
next 30 seconds, keep the camera still for a few seconds, move the mouse, then Alt+Tab out and back.
Run `perf copy` after the report is ready to copy the results. A copy is saved as `focus-performance.txt`
in the game's user data folder.

## Updates

The launcher checks the latest GitHub Release at startup, then downloads and verifies the update package for that version. Launchers from before v99 need one fresh standalone download. If a later update changes the launcher, project settings, or Godot version, its release notes will call for a new standalone download.

To publish, update `version.txt` and `RELEASE_NOTES.md`, commit them, then push the matching `vN` tag. GitHub Actions builds and publishes the standalone ZIPs and update files as release assets.

## Project layout

| Folder | What's inside |
| --- | --- |
| `scenes/maps/` | Editable maps and their compiled versions |
| `scenes/player/`, `scenes/props/`, `scenes/ui/` | Player, spawnable objects, and interface scenes |
| `scripts/app/` | Launcher, lobby, and session lifecycle |
| `scripts/world/` | Map behavior, terrain, vegetation, and map shaders |
| `scripts/player/`, `scripts/avatars/` | Movement, animation, and player models |
| `scripts/items/`, `scripts/props/`, `scripts/vehicles/` | Inventory, physics props, and vehicle behavior |
| `scripts/ui/`, `scripts/network/`, `scripts/audio/` | Menus and settings, online sessions, and shared sound effects |
| `assets/`, `addons/`, `tools/` | Game assets, Godot plugins, and build and test tools |

Open `boot.tscn` to work on the launcher or `main.tscn` to edit the lobby. The shared theme lives at `assets/ui/interface_theme.tres`. Add built-in chairs and scanned objects in `scripts/props/prop_catalog.gd`.

`version.txt` is the release version. `Test multiplayer.bat` opens a local host and guest. `Open in Godot editor.bat` opens the project.
