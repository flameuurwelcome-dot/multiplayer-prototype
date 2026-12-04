"""Builds an update for the in-game updater (see boot.gd).

Run from the project folder:  python tools/make_update.py
It reads version.txt, zips the game files into dist/update-<version>.zip and
writes dist/version.json, which players' games check on launch. Bump version.txt
before running it for a new release.
"""
import hashlib
import json
import os
import sys
import zipfile

PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# Files that make up the game. Imported assets (images, sounds) also need their
# .import files and the .godot/imported cache, so those are included too.
GAME_EXTENSIONS = (".gd", ".uid", ".tscn", ".tres", ".gdshader", ".import", ".txt", ".json", ".cfg")
SKIP_DIRS = {"dist", "tools", ".git", "addons_disabled"}
SKIP_FILES = {"project.godot", "export_presets.cfg", "README.md"}
SKIP_EXTENSIONS = (".md5",)


def game_files():
    for root, dirs, files in os.walk(PROJECT):
        rel_root = os.path.relpath(root, PROJECT).replace("\\", "/")
        top = rel_root.split("/")[0]
        if top in SKIP_DIRS:
            dirs[:] = []
            continue
        if top == ".godot" and not rel_root.startswith(".godot/imported"):
            continue  # only imported assets from Godot's cache folder
        for name in sorted(files):
            rel = name if rel_root == "." else f"{rel_root}/{name}"
            if name in SKIP_FILES or name.endswith(SKIP_EXTENSIONS):
                continue
            if rel.startswith(".godot/imported/") or name.endswith(GAME_EXTENSIONS):
                yield rel


def main():
    with open(os.path.join(PROJECT, "version.txt")) as f:
        version = int(f.read().strip())
    dist = os.path.join(PROJECT, "dist")
    os.makedirs(dist, exist_ok=True)
    zip_name = f"update-{version}.zip"
    zip_path = os.path.join(dist, zip_name)
    files = list(game_files())
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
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
    # keep only the current update zip
    for name in os.listdir(dist):
        if name.startswith("update-") and name != zip_name:
            os.remove(os.path.join(dist, name))
    print(f"Version {version}: {len(files)} files, {len(data)} bytes -> dist/{zip_name}")
    for rel in files:
        print("  ", rel)


if __name__ == "__main__":
    sys.exit(main())
