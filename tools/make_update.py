"""Builds an update for the in-game updater (see boot.gd).

Run from the project folder:  python tools/make_update.py
It reads version.txt, zips the game files into dist/update-<version>.zip and
writes dist/version.json, which players' games check on launch. Bump version.txt
before running it for a new release.
"""
import hashlib
import json
import os
import re
import sys
import zipfile

PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# Files that make up the game. Imported assets (images, sounds) also need their
# .import files and the .godot/imported cache, so those are included too.
GAME_EXTENSIONS = (".gd", ".uid", ".tscn", ".scn", ".tres", ".gdshader", ".lmbake", ".import", ".txt", ".json", ".cfg")
SKIP_DIRS = {"dist", "tools", ".git", ".godot", "addons_disabled", "builds"}
SKIP_FILES = {"project.godot", "export_presets.cfg", "README.md"}
EDITOR_ONLY = {"scenes/maps/garage.scn", "scenes/maps/garage.lmbake", "scenes/maps/garage.exr.import"}
EXTRA_FILES = {
    "assets/importer/convert_source.py",
    "assets/player_motion.res",
    "scenes/maps/star_map.res",
    "addons/terrain_3d/LICENSE.txt",
    "addons/terrain_3d/bin/libterrain.linux.release.x86_64.so",
    "addons/terrain_3d/bin/libterrain.windows.release.x86_64.dll",
}
IMPORT_CACHE_PATH = re.compile(r'"res://(\.godot/imported/[^"]+)"')


def game_files():
    imported = set()
    for root, dirs, files in os.walk(PROJECT):
        rel_root = os.path.relpath(root, PROJECT).replace("\\", "/")
        if rel_root == ".":
            dirs[:] = sorted(set(dirs) - SKIP_DIRS)
        if rel_root == "addons" and "terrain_3d" in dirs:
            dirs.remove("terrain_3d")
        for name in sorted(files):
            rel = name if rel_root == "." else f"{rel_root}/{name}"
            if name in SKIP_FILES or rel in EDITOR_ONLY:
                continue
            if name.endswith(GAME_EXTENSIONS) or (rel_root == "assets/range/terrain" and name.endswith(".res")):
                yield rel
            if name.endswith(".import"):
                with open(os.path.join(root, name), encoding="utf-8") as config:
                    imported.update(IMPORT_CACHE_PATH.findall(config.read()))
    for rel in sorted(imported):
        if not os.path.isfile(os.path.join(PROJECT, rel)):
            raise FileNotFoundError(f"{rel} is missing. Import the project in Godot before packaging.")
        yield rel
    yield from sorted(EXTRA_FILES)


def main():
    with open(os.path.join(PROJECT, "version.txt")) as f:
        version = int(f.read().strip())
    dist = os.path.join(PROJECT, "dist")
    os.makedirs(dist, exist_ok=True)
    zip_name = f"update-{version}.zip"
    zip_path = os.path.join(dist, zip_name)
    files = list(game_files())
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for rel in files:
            z.write(os.path.join(PROJECT, rel), rel)
    with open(zip_path, "rb") as f:
        data = f.read()
    manifest = {
        "version": version,
        "file": zip_name,
        "sha256": hashlib.sha256(data).hexdigest(),
        "size": len(data),
    }
    with open(os.path.join(dist, "version.json"), "w") as f:
        json.dump(manifest, f, indent=2)
    print(f"Version {version}: {len(files)} files, {len(data)} bytes -> dist/{zip_name}")
    for rel in files:
        print("  ", rel)


if __name__ == "__main__":
    sys.exit(main())
