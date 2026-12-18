#!/usr/bin/env bash
# Build Betaflight SITL (lockstep) and copy it to build/sitl/betaflight_SITL.
# On Windows run it from a Cygwin shell (gcc-core, make, git, python3): the output is then
# build/sitl/betaflight_SITL.exe with cygwin1.dll beside it, which the game starts as a
# normal Windows program. Betaflight's own makefiles and linker script support Cygwin.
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

case "$(uname -s)" in
    Darwin) NCPU="$(sysctl -n hw.ncpu)"; WINDOWS=0 ;;
    CYGWIN*) NCPU="$(nproc)"; WINDOWS=1 ;;
    *) NCPU="$(nproc)"; WINDOWS=0 ;;
esac

# Leave two cores free so a laptop stays responsive (an unbounded build crashed one).
JOBS=$(( NCPU > 3 ? NCPU - 2 : 1 ))
MAKE_ARGS=()
if [ "$WINDOWS" = 1 ]; then
    MAKE_ARGS+=(PYTHON=python3)  # Betaflight's windows.mk expects "python"; Cygwin has python3
    # Cygwin's gcc 14 crashes in link-time optimisation (lto1 internal compiler error), so
    # build without -flto; the other optimisation flags stay as Betaflight sets them.
    # Without LTO the Windows linker needs stubs for code SITL never reaches (cygwin_support.c).
    MAKE_ARGS+=("OPTIMISATION_BASE=-ffast-math -fmerge-all-constants")
    # Windows-only patches and support code (third_party/betaflight-windows).
    for p in "$ROOT"/third_party/betaflight-windows/*.patch; do
        echo "Applying $p"
        git apply "$p"
    done
    cp "$ROOT/third_party/betaflight-windows/cygwin_support.c" src/platform/SIMULATOR/cygwin_support.c
    echo 'MCU_COMMON_SRC += SIMULATOR/cygwin_support.c' >> src/platform/SIMULATOR/mk/SITL.mk
fi
make TARGET=SITL ARM_SDK_DIR="$FAKE_SDK" EXTRA_FLAGS="-DSIMULATOR_LOCKSTEP" ${MAKE_ARGS[@]+"${MAKE_ARGS[@]}"} -j"$JOBS"

mkdir -p "$OUT_DIR"
if [ "$WINDOWS" = 1 ]; then
    # gcc keeps the .elf name it was given; Windows needs .exe to run it.
    cp obj/main/betaflight_SITL.elf "$OUT_DIR/betaflight_SITL.exe"
    # Its Cygwin DLLs (cygwin1.dll, maybe libgcc's) go beside it, so it runs without Cygwin.
    cygcheck "$OUT_DIR/betaflight_SITL.exe" | tr -d '\r' | sed 's/^ *//' | grep -i '\\cyg[^\\]*\.dll$' |
        while IFS= read -r dll; do cp "$(cygpath -u "$dll")" "$OUT_DIR/"; done
    test -f "$OUT_DIR/cygwin1.dll"
    echo "$OUT_DIR/betaflight_SITL.exe"
else
    cp obj/main/betaflight_SITL.elf "$OUT_DIR/betaflight_SITL"
    echo "$OUT_DIR/betaflight_SITL"
fi
