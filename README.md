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

## Fly the Phase 0 headless test

Runs Betaflight SITL in lockstep with the physics core, arms it, and holds a 1 m hover
with an altitude-hold bot on the throttle stick:

```sh
scripts/build_sitl.sh
build/apps/fpv-headless build/sitl/betaflight_SITL 300
```

It prints lockstep slips, altitude and tilt error, hover throttle and battery state, and
ends with PASS or FAIL.

## How lockstep works

`third_party/betaflight-patches/0001-sitl-lockstep.patch` (build flag `SIMULATOR_LOCKSTEP`)
makes SITL take its clock from the timestamps in the FDM packets the sim sends, instead of
the wall clock. For each packet SITL runs every task due at that time, then replies with
the motor outputs once its scheduler is idle. The sim waits for that reply before it steps
physics, so the firmware and the physics never drift apart, whatever the host speed. The
patch also fixes two SITL RC issues (RC handlers lost if a packet arrives before `rxInit`,
and a frame reported on every loop instead of per packet), and a thread race in SITL's TCP
UARTs: the main thread and the TCP thread both used the non-thread-safe dyad library, which
crashed SITL at boot in about 1 run in 3 on macOS. We intend to offer it upstream.

## Layout

- `core/` - C++20 physics core, no engine dependency: battery, ESC and motor, prop, rigid body, ground effect, floor contact
- `bridge/` - Betaflight SITL bridge: lockstep UDP link, process control, CLI over TCP
- `apps/headless/` - headless lockstep test (`fpv-headless`)
- `input/` - controller input (later)
- `gdext/` - Godot GDExtension (later)
- `game/` - Godot 4 front end (later)
- `tools/` - utilities (later)
- `tests/` - unit tests (Catch2)
- `scripts/` - build and helper scripts
- `third_party/betaflight-patches/` - patches applied to Betaflight for SITL
