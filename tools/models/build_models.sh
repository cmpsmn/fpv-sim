#!/usr/bin/env bash
# Builds game/assets/models/*.res from the downloaded Poly Haven models (see
# fetch_polyhaven.py). Needs Godot 4.5 on PATH (or GODOT=/path/to/godot).
# FPV_MODEL_ONLY=sofa,bed builds only those pieces.
set -euo pipefail
cd "$(dirname "$0")/../.."
GODOT="${GODOT:-$(command -v godot || echo /Applications/Godot.app/Contents/MacOS/Godot)}"
exec "$GODOT" --headless --path game -s "$(pwd)/tools/models/build_models.gd"
