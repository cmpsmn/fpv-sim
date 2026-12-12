# Sim flight logs, 2026-12-12 (main 1fd69fa, Pavo20, Simon on the RC3)

Simon reported that the OSD cell voltage shows **0 V**.

- `flight-20261212-123352.csv`: 4,071 rows, t 3.0–19.4 s, first armed at 7.50 s. vbat 17.36 → 15.15 V (min 13.97 V at 34.6 A, punch at t = 12.73 s), ibat −3.6 to 34.6 A.
- `flight-20261212-123410.csv`: 20,460 rows, t 20.90–104.95 s, **armed from the second row (t = 20.9065 s, 4 ms after the reset)**. vbat 17.36 → 15.27 V (min 12.00 V = 3.0 V/cell at 41.6 A, punch at t = 83.09 s), ibat −2.8 to 41.6 A.
- In the sim, vbat is never 0, NaN or ≤ 1 V in either file. The 0 V is Betaflight's **cell count = 0**: batteryUpdatePresence() only sets the cell count once voltageIsStable(), which needs about 11 × 100 ms with the filtered voltage moving less than the stable delta. After R (reboot plus 1.5 s boot fast-forward) the quad auto-arms immediately, and under load the voltage never counts as stable, so the cell count stays 0 for the whole flight and the OSD average cell reads 0.00 V.
- Notes: the sag is still large (3.0 V/cell at 41.6 A), and regeneration shows as up to −3.6 A, with vbat reaching 17.50 V above the open-circuit 17.4 V.

## Afternoon flights (main 089fe8f with battery detection, Simon on the RC3)
| file | rows | duration | armed | notes |
|---|---|---|---|---|
| flight-20261212-130913.csv | 45,725 | 183 s | 176 s | acro (AUX1 2000), fast: speed p50 6.8 / max 17 m/s, 40 impacts |
| flight-20261212-131217.csv | 40,110 | 160 s | 148 s | acro, speed p50 7.3 m/s, 13 impacts |
| flight-20261212-134750.csv | 5,159 | – | never | |
| flight-20261212-134815.csv | 4,924 | – | never | |
| flight-20261212-135103.csv | 21,470 | 88 s | 83 s | angle/horizon, pitch at full stick 29 % of the time |
| flight-20261212-135234.csv | 121,038 | 489 s | 424 s | slow indoor, speed p50 0.7 m/s, vbat 17.34 → 14.45 V, 30 impacts |
Also here: `betaflight.txt` (the drone's settings in the repo) and `sitl-applied-config.txt` (the full command list the sim applied to SITL, including the sim's own aux/OSD setup).
