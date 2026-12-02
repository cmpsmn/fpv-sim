# fpv-sim

An indoor FPV simulator that flies real Betaflight firmware (SITL, in lockstep) on a physics model built from part specs. Physics realism is the main goal.

## Build

```sh
cmake -S . -B build
cmake --build build -j
ctest --test-dir build --output-on-failure
```

Build the Betaflight SITL binary (output: `build/sitl/betaflight_SITL`):

```sh
scripts/build_sitl.sh
```

## Layout

- `core/` - C++20 physics core, no engine dependency
- `bridge/` - Betaflight SITL UDP bridge
- `input/` - controller input (later)
- `gdext/` - Godot GDExtension (later)
- `game/` - Godot 4 front end (later)
- `tools/` - utilities (later)
- `tests/` - unit tests (Catch2)
- `scripts/` - build and helper scripts
- `third_party/betaflight-patches/` - patches applied to Betaflight for SITL
