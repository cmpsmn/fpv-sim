# Pavo20 Pro II 4S, outdoor flights, 2026-12-29

## Files
- `BTFL_BLACKBOX_LOG_..._20261229_135847_...BBL`: the whole 16 MB flash, about 1 kHz. **The flash was full**: log 3 is cut off in flight. Log 1 is 0.2 s; log 2 is 4:40; log 3 is 1:30.
- `BTFL_cli_..._20261221_171655_...txt`: `diff all` of 21 December, the latest one available.

## Conditions
- Wengen / La Val (BZ), about 1,350 m (Wikipedia gives 1,320 to 1,400 m), 4 °C, no noticeable wind, camera 25° (Simon).
- Rate profile Freestyl, no throttle limit, linear throttle; PID profile O4 Pro with feedforward 60 (log header).
- Assumed: first pack at 20 °C at take-off, second at 4 °C. The second one sags as if it were colder.
- Current sensor not calibrated: values taken as read (scale 1). Simon will send charger mAh. Rerun `fpv-fit-flight --current-scale K --steps motors` and the battery fit then.

## What the logs show
- **Nose-up moment in forward flight.** Level in hover, but at 8 to 10 m/s the rear motors carry about 17 points more duty than the front ones. The moment grows quickly up to 5 m/s, then levels off, and depends little on rpm. Sideways it is about a third as strong. The old model had a seventh of it at low speed.
- **Less drag.** The sim's ram drag (all of the disc flow's sideways momentum) is far more than the accelerometer shows.
- **The accelerometer fails above about 45k rpm.** It reads 0 to 0.3 g during a 20 m/s climb. Don't fit thrust to it there.
- **Pitch inertia** is about twice the estimate from the parts, roll about 1.5 times (torque against gyro in flips; uncertain by about 25 %).

## Sim against log, sticks replayed through Betaflight
Fitted on log 2 only, except the battery (log 2 and the indoor flights of 2026-12-03, which weighed in the choice of the pack values; log 3's voltage helped pick between candidate fits). Log 3 was otherwise not fitted, but the shape of the model and the final choice between candidates were made looking at both flights, so it is not a fully blind test.

| | log 2 real | old | new | log 3 real | old | new |
|---|---|---|---|---|---|---|
| cruise current, A | 4.78 | 5.32 | 4.71 | 4.73 | 5.37 | 4.84 |
| full-throttle current, A | 16.9 | 20.5 | 15.9 | 15.7 | 19.7 | 14.9 |
| full-throttle voltage, V | 13.82 | 12.99 | 13.60 | 13.76 | 13.29 | 13.57 |
| current error, rms A | | 1.35 | 0.48 | | 1.11 | 0.31 |
| voltage error, rms V | | 0.28 | 0.13 | | 0.23 | 0.13 |
| rpm error, rms % | | 2.8 | 3.3 | | 1.7 | 2.0 |
| full-throttle rpm error, % | | -5.5 | -5.7 | | -2.5 | -5.2 |
| height of hard punches, m | 17.8 (16) | 21.7 | 16.8 | 18.8 (2) | 23.5 | 19.6 |
| height of gentle climbs, m | 8.3 (9) | 12.5 | 6.5 | 13.1 (3) | 27.4 | 16.1 |
| rear minus front, duty points | 16.8 | 0.8 | 14.2 | 17.5 | 1.1 | 17.8 |

Not better: rpm is slightly worse, and the sim's full-throttle rpm stays about 5 % low. Roll rate error on log 3 grew from 3.5 to 5.2 deg/s rms (log 2: 7.2 to 7.5), pitch and yaw stayed about the same.

Hover time in the builder's stats reads 8.9 min; the real drone took 7:30 to 3.5 V per cell. It read 7.5 min until the stats were changed to use the full motor model. Look at it again with the charger mAh.

## Still open
- Current scale (charger mAh), horizontal speed (GPS in the log), propwash and vibration were not fitted.
