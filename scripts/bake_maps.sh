#!/usr/bin/env bash
# Bake the detailed maps: textures, lightmaps (game/maps/). Run after changing a detailed
# map's layout (e.g. game/scripts/living_room.gd), then commit game/maps/.
#   scripts/bake_maps.sh
# Opens the Godot editor for the bake and closes it when done. Needs a GPU with Vulkan or
# Metal (Forward+). On a Linux box without one: xvfb-run and Mesa's lavapipe, e.g.
#   VK_ICD_FILENAMES=/path/to/lvp_icd.json xvfb-run -a scripts/bake_maps.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ -n "${GODOT:-}" ]; then GODOT_BIN="$GODOT"
elif command -v godot >/dev/null 2>&1; then GODOT_BIN="$(command -v godot)"
elif [ -x /Applications/Godot.app/Contents/MacOS/Godot ]; then GODOT_BIN=/Applications/Godot.app/Contents/MacOS/Godot
else echo "Godot not found: install Godot 4.5+ or set GODOT=/path/to/godot" >&2; exit 1
fi

# Register new script classes first (the baker uses them).
"$GODOT_BIN" --headless --path game --import >/dev/null 2>&1 || true
FPV_BAKE_MAPS=1 "$GODOT_BIN" --editor --path game 2>&1 \
    | grep --line-buffered -E "map_baker|SCRIPT ERROR|Parse Error" || true
ls -la game/maps/
