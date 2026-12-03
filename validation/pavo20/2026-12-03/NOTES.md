# Pavo20 Pro II 4S, real flights, 2026-12-03

## Files
- `BTFL_cli_PAVO20_PRO_II_20261203_115410_BETAFPVG473_V3.txt`: `diff all` (Betaflight 2025.12.2, BETAFPVG473_V3)
- `BTFL_BLACKBOX_LOG_PAVO20_PRO_II_20261203_114756_BETAFPVG473_V3.BBL`: the whole 16 MB internal flash. **The flash was full**: 15 logs at about 1 kHz (P interval 4, I interval 128), and the last log is cut off. Decode it with `tools/fpvfit/bbl_decode.py`.

## Simon's notes
- Pack: 4S LiHV 650 mAh, 71.55 g, 9.88 Wh, 120C/240C
- All-up weight with battery: 188.55 g
- Flying: slow indoor cruising
- Real flight time: about **7:30 min** until the low-battery warning at 3.5 V/cell
- Current sensor (ibata_scale 280, offset 70) has **not been calibrated**. Simon suspects the OSD mAh drawn does not match the pack capacity.
- The logs were flown with **older throttle settings than the diff**. Log headers show throttle_limit 100 % / 60 % / 50 % and varying thr_mid/thr_expo; the diff has rateprofile "Indoor" with throttle_limit SCALE 60 %.

## Per-log summary (frames with rcCommand throttle > 1150)
| log | total | flying | mAh (flying) | avg I | throttle cmd | motor out (above idle) | DShot duty | avg RPM | Vbat start→end | Vbat min |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 0.4 s | 0 | – | – | – | – | – | – | 16.57→16.67 | – |
| 2 | 40.3 s | 35.0 s | 44.6 | 4.58 A | 36 % | 0.424 | 36.4 % | 25 876 | 16.68→16.01 | 14.99 |
| 3 | 0.2 s | 0 | – | – | – | – | – | – | 16.15→16.23 | – |
| 4 | 57.3 s | 51.7 s | 66.8 | 4.65 A | 37 % | 0.433 | 37.4 % | 25 991 | 16.10→15.52 | 14.57 |
| 5 | 109.2 s | 105.9 s | 125.1 | 4.25 A | 68 % | 0.465 | 40.9 % | 25 896 | 14.80→13.73 | 13.57 |
| 6 | 13.3 s | 11.0 s | 13.0 | 4.25 A | 65 % | 0.448 | 39.0 % | 24 110 | 14.44→13.07 | 12.90 |
| 7 | 5.5 s | 3.0 s | 2.0 | 2.41 A | 26 % | 0.275 | 19.9 % | 16 618 | 16.73→16.41 | 16.39 |
| 8 | 6.8 s | 6.2 s | 6.5 | 3.79 A | 53 % | 0.383 | 31.8 % | 23 664 | 16.39→16.36 | 15.19 |
| 9 | 40.6 s | 38.0 s | 38.9 | 3.69 A | 70 % | 0.413 | 35.1 % | 25 359 | 16.45→15.36 | 14.43 |
| 10 | 29.5 s | 27.4 s | 27.7 | 3.64 A | 71 % | 0.414 | 35.3 % | 25 176 | 16.18→15.63 | 15.59 |
| 11 | 17.5 s | 15.5 s | 16.3 | 3.78 A | 73 % | 0.424 | 36.3 % | 25 565 | 16.00→15.46 | 15.43 |
| 12 | 28.9 s | 22.6 s | 24.5 | 3.90 A | 73 % | 0.429 | 36.9 % | 25 636 | 15.80→15.28 | 13.22 |
| 13 | 0.8 s | 0 | – | – | – | – | – | – | 15.50→14.75 | – |
| 14 | 3.7 s | 0 | – | – | – | – | – | – | 15.65→15.63 | – |
| 15 | 17.4 s | 15.7 s | 16.8 | 3.87 A | 75 % | 0.433 | 37.3 % | 25 678 | 15.73→15.18 | 15.11 (cut off) |

How the columns are computed: motor out (above idle) = (motor − 238)/(2047 − 238), averaged over the four motors. **DShot duty = (motor − 48)/1999** is on the same scale as the sim's motor duty (which includes idle). Use DShot duty, not "motor out", when comparing with the sim. The first version of this table only had the above-idle column, and the PR #7 fit matched the sim's duty to it by mistake. RPM = eRPM × 100 / 6 (12 poles). mAh is the integral of amperageLatest, so it carries the uncalibrated sensor scale.

Log 5 in 10 s bins: after the first 10 s, current stays at 4.2–4.4 A, motor out at 41–43 % and RPM at 26.0–26.3k, while Vbat falls from 14.27 to 13.76 V. That is very steady cruising.

## Pack resistance (least-squares fit of V against I over the flying frames)
| log | mean I | mean V | pack R | per cell |
|---|---|---|---|---|
| 2 | 4.58 A | 16.11 V | 56 mΩ | 14 mΩ |
| 4 | 4.65 A | 15.71 V | 66 mΩ | 16 mΩ |
| 12 | 3.90 A | 15.37 V | 70 mΩ | 18 mΩ |
| 9 | 3.69 A | 15.99 V | 109 mΩ | 27 mΩ |
| 5 | 4.25 A | 14.14 V | 143 mΩ | 36 mΩ |
| 15 | 3.87 A | 15.26 V | 167 mΩ | 42 mΩ |
| 10 | 3.64 A | 15.78 V | 209 mΩ | 52 mΩ |
On a fresh pack this is about 14–18 mΩ/cell, the same as the model's 18 mΩ (11.7/650). It rises to about 36–52 mΩ/cell on a low or warm pack. The fit is noisy because the current changes only a little during cruising.

## Comparison with the sim (fpv-headless, Pavo20 file, steady hover)
Sim: motor duty 0.33, **3.3–3.4 A**, **27.3k RPM**, 16.85 V, 186.2 g.
Real cruise: **3.6–4.6 A** at about **25.2–26.3k RPM**, **DShot duty 0.41–0.43 on a full pack (0.465 at 14.1 V)**, 188.55 g. Duty × Vbat ≈ 6.6–6.8 V. The calibrated sim (PR #7) hovers at duty 0.336 at 16.8 V (≈ 5.6 V), so it needs about 18 % less motor voltage for the same RPM. With Simon's thr_expo 90 that moves his hover stick from about 50 % (real) to about 25 % (sim).
The real quad uses about 25–35 % more electrical power at about 1.5k lower RPM. So the model's motor and prop together are too efficient: the prop makes too much thrust per unit of torque, or the motor losses are too low. As a check: 650 mAh at 3.4 A gives about 11.5 min to empty, while the real quad gets 7:30 min to 3.5 V/cell at about 4.3 A. Real current could be higher still if the sensor reads low.
