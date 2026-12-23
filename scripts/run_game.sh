#!/usr/bin/env bash
# Build the Godot extension and start the game (or run its smoke test with --smoke).
#   scripts/run_game.sh           build, then fly
#   scripts/run_game.sh --smoke   build, then the headless builder, tune and arm-and-climb tests
# Needs build/sitl/betaflight_SITL (scripts/build_sitl.sh). Set GODOT to pick a Godot binary.
# Windows: run it from Git Bash, with Visual Studio 2022 (C++) installed and the SITL built
# in Cygwin first (build/sitl/betaflight_SITL.exe).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

find_godot() {
    if [ -n "${GODOT:-}" ]; then echo "$GODOT"; return; fi
    if command -v godot >/dev/null 2>&1; then command -v godot; return; fi
    if [ -x /Applications/Godot.app/Contents/MacOS/Godot ]; then
        echo /Applications/Godot.app/Contents/MacOS/Godot; return
    fi
    echo "Godot not found: install Godot 4.5+ or set GODOT=/path/to/godot" >&2
    exit 1
}
GODOT_BIN="$(find_godot)"

case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) SITL_BIN=build/sitl/betaflight_SITL.exe ;;
    *) SITL_BIN=build/sitl/betaflight_SITL ;;
esac
if [ ! -f "$SITL_BIN" ]; then
    echo "$SITL_BIN missing: run scripts/build_sitl.sh first" >&2
    exit 1
fi

cmake -S . -B build -DFPV_BUILD_GDEXT=ON -DCMAKE_BUILD_TYPE=Release
# Bounded parallelism: a bare "-j" means unlimited jobs with Makefiles, and godot-cpp has
# about a thousand generated sources, which exhausts memory and can hang the machine.
NCPU="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
JOBS=$(( NCPU > 3 ? NCPU - 2 : 1 ))
# --config: Visual Studio builds Debug by default (other generators ignore it).
cmake --build build --config Release -j "$JOBS"

# Register script classes, extensions and resources. Every time: new scripts declare new
# classes (and a new add-on new extensions), and the game cannot load them otherwise.
"$GODOT_BIN" --headless --path game --import >/dev/null 2>&1 || true

# macOS: SDL (inside Godot) hands some radios, like the DJI RC3 ("DJI Virtual Joystick"),
# to Apple's GameController framework, which never reports them. Read them through IOKit.
if [ "$(uname -s)" = "Darwin" ]; then
    export SDL_JOYSTICK_MFI=0
fi

if [ "${1:-}" = "--smoke" ]; then
    "$GODOT_BIN" --headless --path game -s res://tests/radio_test.gd
    "$GODOT_BIN" --headless --path game -s res://tests/builder_test.gd
    "$GODOT_BIN" --headless --path game -s res://tests/tune_test.gd
    "$GODOT_BIN" --headless --path game -s res://tests/maps_test.gd
    "$GODOT_BIN" --headless --path game -s res://tests/app_proxy_test.gd
    "$GODOT_BIN" --headless --path game -s res://tests/app_link_test.gd
    "$GODOT_BIN" --headless --path game -s res://tests/menu_test.gd
    exec "$GODOT_BIN" --headless --path game -s res://tests/smoke_test.gd
fi
exec "$GODOT_BIN" --path game
