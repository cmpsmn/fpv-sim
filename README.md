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

It prints lockstep slips, altitude and tilt error, hover throttle and battery state, then
asks the firmware over MSP what it sees (motor RPM from bidirectional DShot, battery
voltage and current) and checks that against the model. It ends with PASS or FAIL.

## Fly it in Godot (Phase 0, M0.4)

Needs Godot 4.5 or newer and a USB radio in joystick mode (tested target: DJI FPV Remote
Controller 3, which shows up as "DJI Virtual Joystick"). On macOS start it through
`scripts/run_game.sh`, or set `SDL_JOYSTICK_MFI=0` yourself: otherwise Godot sees no RC3.

```sh
scripts/build_sitl.sh
scripts/run_game.sh            # builds the extension (first time fetches godot-cpp) and starts
scripts/run_game.sh --smoke    # headless checks: builder, quick tune, App link, arm and climb
```

On first start a short wizard maps your sticks (F1 runs it again). With the DJI RC3 the
setup shows the controller in 3D (game/assets/rc3, CC0): its sticks move with yours and the
one to move glows. That is all the sim
needs: without an arm switch it arms by itself once the throttle has been down for half a
second (R disarms, and it arms again the same way). Switches are optional (F3): they go
to Betaflight as plain AUX channels, like a receiver; for each of AUX1 (channel 5), AUX2
and so on the wizard asks for the switch's low, high and middle position (Space for a
two-position switch), and Esc ends the list. It learns how the radio reports each
position: an axis, a push button that toggles, or a combination of held buttons (the DJI
RC3 reports each 3-position switch as two buttons), so Betaflight sees 1000, 1500 and
2000 like on the real quad. Which switch arms or selects a
mode is set in Betaflight (Modes tab, or the drone's `aux` lines); the Pavo20 preset has
Simon's real modes (AUX2 arms, AUX1 low/middle/high is angle/horizon/acro, so without
switches it flies angle). A drone without modes of its own arms on AUX1 and flies angle
with AUX2 high. Known radios need less or no setup (`game/scripts/radio_presets.gd`): an EdgeTX or
OpenTX radio (Radiomaster, Jumper, TBS...) in its default USB joystick mode sends its
channel outputs, CH1-8 as axes, so it flies with the same AETR order and AUX switches as
on its receiver, with no setup. The DJI FPV Remote Controller 3 gets its switches in the
order the O4 air unit uses (left 3-position switch AUX1, right AUX2, top-left button AUX3,
top-right button AUX4, C1 AUX5), so only the sticks need setting up. The setup screens show the channels Betaflight gets, like its Receiver
tab. Each radio keeps its own mapping in Godot's user folder
(`radios/<name>.cfg`), so the wizard runs once per radio; plugging a radio in or out while
the game runs switches to it (and disarms).

### Betaflight App

The sim runs the real Betaflight firmware, so the Betaflight App sets it up like a real
quad: receiver, modes, OSD layout, PIDs, rates, filters, motors, CLI. F2 (or A; on a MacBook
F2 may need fn) opens it inside the game, also during the radio setup, already connected
(`http://127.0.0.1:5771/?connect=ws://127.0.0.1:5770`); your radio shows in the
Receiver and Modes tabs, Betaflight doesn't arm while the App is connected (the drone
waits on the ground), and after "Save and reboot" the App reconnects.

Browsers don't let a public https page such as app.betaflight.com open a plain `ws://`
connection to your own computer (Chrome's Local Network Access, and WebKit), so the App
fails with "Connection failed" there. The game therefore serves the App itself from
`http://127.0.0.1:5771`: it passes app.betaflight.com's files through unchanged and keeps
a copy in `betaflight-app/` under Godot's user folder, so after the first load the App
also opens offline.

Showing it inside the game window needs the Godot WRY add-on (native web view, MIT,
github.com/doceazedo/godot_wry): extract its release zip so that
`game/addons/godot_wry/WRY.gdextension` exists (it is not in the repository). Without it,
F2 opens the same local address in the system browser.

Connecting by hand, with the game running:

- Browser: open `http://127.0.0.1:5771`, or in its Options turn on
  "Enable manual connection mode", pick "Manual connection", enter `ws://127.0.0.1:5770`
  and Connect. The game bridges that WebSocket to the flight controller's UART1.
- Desktop App: connect to `tcp://127.0.0.1:5761` the same way.

"Save and reboot" reboots the simulated flight controller in place; the App reconnects.
Each drone has its own flight controller (EEPROM in `sitl/<drone>/` under Godot's user
folder) and keeps what you save, like the real one: when the drone's file changes
(builder, quick tune), only the lines that changed are applied on top. "Reset flight
controller" in the builder starts it over from Betaflight's defaults plus the drone file.
The HUD shows the address and when the App is connected. `tools/applink/msp_ws_probe.py`
talks MSP through the bridge the same way (used by `game/tests/app_link_test.gd`).

Betaflight's own OSD menu works as on the real quad: disarmed, hold throttle middle, yaw
left and pitch up; the sticks move through it.

Keys: R reset the drone with a fresh pack (Betaflight starts again, as when you plug in a
pack, so its timer and mAh start at 0; about a second), C FPV or chase camera, M next map (sports
hall, living room, warehouse, park, race track), U auto flip-over on or off, H debug overlay, Up/Down camera uptilt, Left/Right camera FOV, L
video latency (0 to 60 ms), B drone builder, T quick tune, E map editor, F2 or A Betaflight App (F2 closes it again), F1 radio sticks, F3 radio switches, F11 window or full screen (the game starts full
screen), Esc quit. Camera settings, the
map and the drone are saved.

The living room is drawn in detail: rounded furniture, wood, fabric and plaster
textures, sunlight through a window and lamp light baked into a lightmap, so it looks
real but costs little to draw. Its collision boxes are the furniture's bounding boxes.
After changing its layout (game/scripts/living_room.gd), bake it again with
`scripts/bake_maps.sh` (opens the Godot editor for a minute, then closes it) and commit
game/maps/; until then the game draws it with real-time lights.

The park is about 90 by 70 m of lawn with trees, paths, a stream under a footbridge, a
pavilion, a playground, a hedge with a gap, a wall with a window and a football goal to
fly through. The race track has a timed lap: start through the checkered gate, then the
ladder, the dive gate off the scaffold, the hurdle, the flags and back through the start.
The HUD shows the next gate, the running time, the last and the best lap.

The FPV view shows Betaflight's own OSD, as HD goggles would: SITL runs the real OSD and
CMS code and sends them over MSP DisplayPort, so warnings (LOW BATTERY and friends),
post-flight stats and the stick menus work, and the Configurator's OSD tab changes it.
Each drone keeps its own Betaflight EEPROM, in `sitl/<drone>/` under Godot's user folder.

Every pack (each start and each R) writes a flight log, `sitl/<drone>/logs/flight-*.csv`
(on macOS under `~/Library/Application Support/Godot/app_userdata/fpv-sim/`): 250 rows a
second with battery voltage and current, motor outputs and rpm, attitude, gyro, position,
sticks and switches. The newest 10 are kept.

Crash flip (turtle mode) works as on the real quad: arm with the crash flip switch on and
the motors spin backwards (patch 0005 tells the sim). Without it, a drone lying upside
down and disarmed for 2 s turns itself over (U switches that off).

The drone collides with everything solid in the hall: floor, ceiling, walls, gates and
blocks. The HUD counts hits faster than 1 m/s and shows CONTACT while touching. There is
no video latency yet.

## Make your own maps

E opens the floor plan map editor. Load a floor plan picture (PNG or JPEG: an estate
agent's plan, a scan, a photo of a sketch), set its scale by clicking both ends of
something you know the length of (a door is often 0.9 to 1 m) and typing that length,
then trace the walls corner by corner (W; Shift for 15° steps, Alt turns snapping off).
Click a wall to cut a door (D) or a window (N) into it, pick furniture on the right and
click to place it (Q/E turn it, R by 90°), and click where the drone starts (S). Select
(V) moves things, drags wall corners and shows each piece's settings (sizes, heading,
wall height and surface). Ctrl+Z and Ctrl+Y undo and redo. "Fly it" saves and loads the
map; M cycles through the built-in maps and your own.

Maps are `.fpvmap` files (a zip with `map.json` and a thumbnail), saved in `maps/` in the
game's user folder (on macOS `~/Library/Application Support/Godot/app_userdata/fpv-sim/maps/`).
Export writes one to share; it leaves your floor plan picture out unless you tick the box.
Import, or drop a `.fpvmap` file on the game window, adds someone else's map. A map file
holds data only (walls, catalogue furniture by name, shapes, lights, start point); the
game never loads scenes or scripts from it, clamps every number and ignores any other
file in it (game/scripts/fpv_map.gd describes the format). The sports hall ships as
game/maps/hall.json in the same format; game/tools/convert_builtin_map.gd converts the
other box maps.

### Scan a real room with an iPhone

`ios/` holds FPV Scan, the iPhone companion app (LiDAR iPhone or iPad, iOS 17; install it
from Xcode with a free Apple ID, see ios/README.md). It scans a room in two passes, the
walls and furniture with Apple's RoomPlan, then the details close up, showing on a live
plan what has been scanned, and exports a zip with the room, the coloured LiDAR mesh and
the camera poses. Import the zip in the map editor: the importer builds the walls, doors
and windows, then fits a model to every piece of furniture (tables on legs, pedestals or
end panels, chairs with or without arms, sofas, beds, open shelves) and to the things
lying around (boxes, cylinders, balls, or a convex hull), refining each until it matches
the scan, coloured like the real thing (game/scripts/scan_refine.gd, scan_fit.gd). A
plain RoomPlan JSON still imports, with catalogue furniture at the scanned sizes.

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

In the game, B opens the drone builder: pick a drone or start a new one, fill in its parts,
and the same stats update as you type. Paste your Betaflight CLI `diff all` into the
settings box: the board, receiver, ports, LEDs and other hardware lines are left out
(`sitlCliLines`), the rest (modes, rates, PIDs, filters, throttle curve, OSD layout) goes
to SITL. Save writes `drone.json` and `betaflight.txt` to `drones/<name>/` in Godot's user
folder, the same layout as here, and "Fly this drone" restarts the sim with it. The built-in
Pavo20 is read only; saving it makes your own copy. Values fitted to logs show in the
builder, with a button to clear them after you change parts.

T opens the quick-tune panel: rates (Actual: centre, max, expo), throttle mid, hover, expo
and limit, the PID sliders and the angle limit, for the PID and rate profiles the drone
flies with. Changes are kept as a small CLI overlay in `tune/<drone>.txt` in Godot's user
folder, applied after the drone's own settings; "Reset to drone file" goes back. A changed
PID slider adds `simplified_tuning apply`, so Betaflight recomputes the PIDs as the
Configurator does. Applying restarts Betaflight, which takes a few seconds.

## Aerodynamics

`core/aero.hpp` adds what the axial prop table cannot see, per rotor and per step:
translational lift and torque relief in edgewise flow, ram drag of the air turned
through the disc (all of it for a duct), the duct lip moment that pitches a whoop up in
forward flight, ground, ceiling and wall effect from surface planes (the Godot hall
passes its ceiling and walls), and vortex ring state / propwash from a lagged per-rotor
wake with independent thrust fluctuations. Body drag comes from the frontal, side and top
areas. The HUD shows the propwash intensity. Coefficients marked as estimates in the code
are fitted from blackbox logs in M1.6.

## Sensors and telemetry

The flight controller does not read the true motion. `core/sensors.hpp` gives it what an
ICM-42688 class IMU on a whoop frame reads: white noise, turn-on bias and bias walk, the
motor vibration lines at 1x and the blade-pass rate (scaled with rpm squared, each motor
with its own phase, so they beat like in a real log), broadband shake, and a frame
resonance; readings clip at 2000 deg/s and 16 g. `vibration_scale` and
`frame_resonance_hz` under `advanced` tune it until M1.6 fits it to logs.

`0003-sitl-osd.patch` turns on the OSD and CMS in SITL; the sim routes them to UART2 (TCP
5762) as MSP DisplayPort on a 53 x 20 HD canvas and draws the grid (`bridge/osd.hpp`).

`0002-sitl-sensors.patch` gives SITL bidirectional DShot: the sim's motor RPM comes back
as eRPM telemetry, so Betaflight's RPM filter runs as on the real quad. It also feeds the
battery voltage and current to the ADC meters. The sim setup turns on DSHOT300 with
`dshot_bidir`.

## Collisions

`core/collision.hpp` uses Jolt Physics as a query library only. The drone is a compound of
duct rings (or prop discs and motors), the frame plate, the stack and the battery; the map
is one static compound of boxes. Each step every overlap becomes up to 4 contact points
(faces are clipped against each other, so a drone resting on its ducts is stable) and the
drone model turns them into a stiff spring-damper with set restitution plus Coulomb
friction. The rigid body stays in our integrator, so runs stay deterministic. The query is
free in the air and costs a few microseconds per step while touching. The Godot hall
passes its boxes through `FpvSim.set_collision_boxes`.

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

- `core/` - C++20 physics core, no engine dependency: battery, ESC and motor, prop, rigid body, aerodynamics, IMU, Jolt collisions
- `bridge/` - Betaflight SITL bridge: lockstep UDP link, process control, CLI and MSP over TCP
- `apps/headless/` - headless lockstep test (`fpv-headless`)
- `input/` - controller input (later)
- `gdext/` - Godot GDExtension: the `FpvSim` node (sim thread paced to real time)
- `game/` - Godot 4 front end: test hall, box drone, FPV and chase cameras, radio wizard
- `tools/` - utilities (later)
- `tests/` - unit tests (Catch2)
- `scripts/` - build and helper scripts
- `third_party/betaflight-patches/` - patches applied to Betaflight for SITL
