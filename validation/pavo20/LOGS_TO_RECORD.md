# Pavo20 logs to record for the realism model

These flights let `fpv-fit` separate effects the cruise logs of 2026-12-03 cannot: prop
power vs motor losses, the top end, yaw, the ground and table cushion, propwash and heat.

## Before each session

- Blackbox: internal flash, 2 kHz if it fits (1 kHz is fine), erase the flash first.
- Bidirectional DShot on (it already is), so rpm is in the log.
- Write down: room size (m), room temperature (°C), your town's elevation (m), and the pack
  number. Feel or measure motor and pack temperature right after landing.
- After every pack: recharge it and write down the **charger's mAh** next to the OSD's mAh.
- One flight per log; land and disarm between the numbered flights.

## Flights

| # | Flight | How | Length | Pins down |
|---|---|---|---|---|
| 1 | Current sensor check | One normal pack, then recharge; note charger mAh and OSD mAh | 1 pack | `--current-scale`, then prop power and motor losses |
| 2 | Throttle staircase | In a big room: hover, then climb slowly in 3 to 4 throttle steps to near full, hold each 1 s, come back down the same way. Repeat 3 times | 45 s | prop data over rpm, speed-dependent motor loss |
| 3 | Punches and flips | 5 full-throttle punches of 1 s with recoveries; 5 rolls and 5 flips each way; 3 hard stops from fast forward flight | 60 s | inertia, top-end current (inductance), ESC limit, drag |
| 4 | Yaw spins | Hover, then flat yaw spins left and right at slow, medium and full rate, 3 s each; then your usual sideways orbit with yaw | 60 s | prop torque and rotor inertia (yaw authority) |
| 5 | Floor skims | Hover at about 3 cm, 6 cm and 12 cm above the floor, 5 s each, with as little throttle movement as you can | 30 s | multirotor ground effect (Kb) |
| 6 | Table edge | Hover about 5 cm over a table top, then slide slowly across its edge and back 5 times. Note the table's height and size | 40 s | ray-cast partial ground effect |
| 7 | Ceiling and wall | Rise slowly to about 10 cm under the ceiling and hold; then fly slowly along a wall at about 5 cm and again at 30 cm | 40 s | ceiling coefficient, wall pull and turbulence |
| 8 | Propwash | Climb about 2 m, cut throttle, fall back and catch it; 5 times. Then 3 split-S turns if the room allows | 40 s | vortex ring state and wake puffs |
| 9 | Still hover | Hover in the middle of the room without touching the sticks more than needed, 60 s, in the living room and in the biggest room you have | 2 x 60 s | room recirculation gusts |
| 10 | Late-pack punches | One full pack: 3 punches at the start, normal flying, 3 identical punches at 3.6 V per cell | 1 pack | motor and battery heat |

Optional bench test: quad strapped upside down on a kitchen scale, props on, in the
Betaflight Motors tab at 20, 40, 60 and 80 % with rpm shown; note grams and rpm. Gives
static thrust over rpm directly. Keep fingers clear.

## Done so far

2026-12-29 (`2026-12-29/NOTES.md`): punches, rolls, flips and fast flight outdoors. They fitted thrust, drag, the
forward-flight moment, motors and inertia. Flights 5 to 7 and 9 (indoor surfaces and gusts) are still to record.

## Then

Today `fpv-fit` fits thrust, prop power, motor losses, ESC, battery and inertia. Fit steps for
the ground and table cushion, yaw torque, propwash, room gusts and heat are added once these
logs exist.

    python3 tools/fpvfit/bbl_decode.py LOG.BBL --csv logs/
    build/apps/fpv-fit drones/pavo20-pro-ii-4s/drone.json logs/log*.csv \
        --current-scale <charger mAh / OSD mAh> --temp-c <room °C> --elevation-m <m>
