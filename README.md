# fpv-sim

An indoor FPV simulator that flies real Betaflight firmware (SITL, in lockstep) on a physics model built from part specs. Physics realism is the main goal.

## Build

```sh
cmake -S . -B build
cmake --build build -j 4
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

## Fly it in Godot (Phase 0, M0.4)

Needs Godot 4.5 or newer and a USB radio in joystick mode (tested target: DJI FPV Remote
Controller 3, which shows up as "DJI Virtual Joystick"). On macOS start it through
`scripts/run_game.sh`, or set `SDL_JOYSTICK_MFI=0` yourself: otherwise Godot sees no RC3.

```sh
scripts/build_sitl.sh
scripts/run_game.sh            # builds the extension (first time fetches godot-cpp) and starts
scripts/run_game.sh --smoke    # headless check: arm, climb, PASS/FAIL
```

On first start a short wizard maps your sticks and switches (F1 runs it again). The mapping
is saved in Godot's user folder (`rc_input.cfg`), Betaflight's EEPROM in `sitl/` next to it.
AUX1 arms and AUX2 switches to angle mode; without AUX2 you fly acro. Connect Betaflight
Configurator to TCP port 5761 to change rates or PIDs while the game runs.

Keys: R reset the drone, C FPV or chase camera, F1 radio setup, Esc quit.

Phase 0 limits: the drone collides with the floor only (walls, gates and the ceiling are
visual until Jolt arrives in Phase 1), and there is no prop wash, noise or video latency yet.

## Drones

A drone is a folder under `drones/`: `drone.json` (frame, motor, prop, battery, weights)
and `betaflight.txt` (its Betaflight settings, applied to SITL before flight). The model
builder derives every physics value from the file: prop coefficients by blade element
theory, motor resistance and no-load current from the stator size and KV, inertia and
centre of mass from the component layout. Values under `advanced` override the derived
ones (the log fit in M1.6 writes there).

```sh
build/apps/fpv-drone-info drones/pavo20-pro-ii-4s/drone.json
```

prints what was derived and the steady-state stats (thrust-to-weight, hover throttle
through the drone's Betaflight throttle curve, hover current, flight time).

## Aerodynamics

`core/aero.hpp` adds what the axial prop table cannot see, per rotor and per step:
translational lift and torque relief in edgewise flow, ram drag of the air turned
through the disc (all of it for a duct), the duct lip moment that pitches a whoop up in
forward flight, ground, ceiling and wall effect from surface planes (the Godot hall
passes its ceiling and walls), and vortex ring state / propwash from a lagged per-rotor
wake with independent thrust fluctuations. Body drag comes from the frontal, side and top
areas. The HUD shows the propwash intensity. Coefficients marked as estimates in the code
are fitted from blackbox logs in M1.6.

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
- `gdext/` - Godot GDExtension: the `FpvSim` node (sim thread paced to real time)
- `game/` - Godot 4 front end: test hall, box drone, FPV and chase cameras, radio wizard
- `tools/` - utilities (later)
- `tests/` - unit tests (Catch2)
- `scripts/` - build and helper scripts
- `third_party/betaflight-patches/` - patches applied to Betaflight for SITL
