#!/usr/bin/env bash
# Build Betaflight SITL (lockstep) and copy it to build/sitl/betaflight_SITL.
set -euo pipefail

BF_TAG="${BF_TAG:-2025.12.2}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BF_DIR="$ROOT/build/betaflight"
FAKE_SDK="$ROOT/build/fake-arm-sdk"
OUT_DIR="$ROOT/build/sitl"
PATCH_DIR="$ROOT/third_party/betaflight-patches"

if [ ! -d "$BF_DIR/.git" ]; then
    mkdir -p "$ROOT/build"
    git clone --depth 1 --branch "$BF_TAG" https://github.com/betaflight/betaflight.git "$BF_DIR"
fi

cd "$BF_DIR"
git checkout -- .

shopt -s nullglob
patches=("$PATCH_DIR"/*.patch)
shopt -u nullglob
if [ "${#patches[@]}" -gt 0 ]; then
    while IFS= read -r p; do
        echo "Applying $p"
        git apply "$p"
    done < <(printf '%s\n' "${patches[@]}" | sort)
fi

# Betaflight's Makefile requires an ARM toolchain path even for SITL.
mkdir -p "$FAKE_SDK/bin"
mkdir -p src/config/configs

if [ "$(uname -s)" = "Darwin" ]; then
    NCPU="$(sysctl -n hw.ncpu)"
else
    NCPU="$(nproc)"
fi

# Leave two cores free so a laptop stays responsive (an unbounded build crashed one).
JOBS=$(( NCPU > 3 ? NCPU - 2 : 1 ))
make TARGET=SITL ARM_SDK_DIR="$FAKE_SDK" EXTRA_FLAGS="-DSIMULATOR_LOCKSTEP" -j"$JOBS"

mkdir -p "$OUT_DIR"
cp obj/main/betaflight_SITL.elf "$OUT_DIR/betaflight_SITL"
echo "$OUT_DIR/betaflight_SITL"
