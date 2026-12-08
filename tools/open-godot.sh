#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
godot_bin=${GODOT_BIN:-"$HOME/Desktop/Godot_v4.7.2-stable_linux.x86_64"}

if ! command -v "$godot_bin" >/dev/null 2>&1; then
    printf 'Godot was not found at %s. Set GODOT_BIN to your Godot executable.\n' "$godot_bin" >&2
    exit 1
fi

python3 "$project_dir/tools/fetch_terrain3d.py"

if [ "$#" -eq 0 ]; then
    set -- --editor
fi

# Running the game directly skips Godot's editor import after a Git pull.
for arg in "$@"; do
    case "$arg" in
        --editor|-e|--project-manager|-p|--import|--export-*|--help|-h|--version)
            exec "$godot_bin" --path "$project_dir" "$@"
            ;;
        --) break ;;
    esac
done
"$godot_bin" --path "$project_dir" --headless --import

exec "$godot_bin" --path "$project_dir" "$@"
