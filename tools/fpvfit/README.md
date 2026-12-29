# fpvfit: fit a drone model to blackbox logs

1. Export the logs. This needs only Python 3, no packages:

       python3 tools/fpvfit/bbl_decode.py LOG.BBL --csv /tmp/logs

   It prints a summary per log and writes `logNN.csv`, one row per logged frame. Units are seconds, deg/s and g. The DShot duty is (motor − 48)/1999 in Betaflight motor order. Rpm comes from eRPM and motor_poles; voltage and current are as the flight controller read them.

2. Fit:

       build/apps/fpv-fit drones/<drone>/drone.json /tmp/logs/log*.csv [--current-scale K] [--temp-c C] [--elevation-m M]

   `--temp-c` and `--elevation-m` give the air the logs were flown in (default 21 °C at sea level, the game's default). They set the air density and the starting temperature of motors and battery.

   Logs with fewer than 1000 flying frames are skipped. A flying frame is armed, has throttle above 1150 µs and rpm on all motors. The fitter replays the logs through the same code the flight uses (`core/include/fpv/replay.hpp`), in four steps:

   | step | model input | compared with | fits |
   |---|---|---|---|
   | thrust | logged rpm | accelerometer z × mass | `prop_ct_scale` |
   | powertrain | logged duty and voltage | logged rpm and current | `esc_dead_duty`, `prop_cp_scale`, `motor_no_load_current_a` |
   | battery | logged current | logged voltage | `battery_r_cell_ohm`, `battery_rc_r_ohm_per_cell`, `battery_r_low_soc_gain` |
   | attitude | logged rpm → torques | gyro angular acceleration | `inertia_kgm2` (only when R² > 0.5 on every axis) |

   It prints the match before and after the fit, plus the values to paste into the drone's `"advanced"` block.

Which flights to record for the rest of the model: `validation/pavo20/LOGS_TO_RECORD.md`.

Slow cruising pins down thrust, power and the battery. Inertia, drag and the top end need a log with hover, full-throttle punches and sharp flips. If the current sensor is miscalibrated, `--current-scale` corrects it: use the charger's mAh divided by the OSD's mAh.

## Whole flights with punch-outs and fast flying

`fpv-fit` assumes still air at the props, so it needs slow flights. For outdoor flights use the flight replay, which works out the airspeed from the logged attitude and rpm:

    build/apps/fpv-fit-flight drones/<drone>/drone.json --train logs/log02.csv --test logs/log03.csv \
        --temp-c 4 --elevation-m 1350 [--current-scale K] [--steps air,balance,motors]

It prints the match before and after on the fitted (`train`) and on the untouched (`test`) flights. Things to know:

- The accelerometer is only used below 40,000 rpm. Above that the Pavo20's reads near 0 g in a steady climb (vibration). The barometer covers the punch-outs, with a fitted airspeed error.
- Top drag (`drag_quadratic` z) trades off against that barometer error. Check it against the height gained from the start of a punch to the top, where the quad is slow and the barometer right.
- Horizontal speed is not measured by anything in the log. Drag comes from the accelerometer alone until a log has GPS.
- Battery: fit with `fpv-fit`, `--pack-temp-c` for a pack that was warmer than the air. Inertia: from rolls and flips, torque against gyro.

To fly a log again through Betaflight, sticks and all, and compare:

    build/apps/fpv-replay build/sitl/betaflight_SITL drones/<drone>/drone.json logs/log03.csv /tmp/sim.csv \
        --temp-c 4 --elevation-m 1350 --pack-temp-c 4 --cli "rateprofile 1"
    python3 tools/fpvfit/compare.py logs/log03.csv /tmp/sim.csv      # needs numpy and scipy

Set rates and PIDs with `--cli` to those in the log's header.
