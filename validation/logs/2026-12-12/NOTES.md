# Sim flight logs, 2026-12-12 (main 1fd69fa, Pavo20, Simon on the RC3)

Simon reported that the OSD cell voltage shows **0 V**.

- `flight-20261212-123352.csv`: 4,071 rows, t 3.0–19.4 s, first armed at 7.50 s. vbat 17.36 → 15.15 V (min 13.97 V at 34.6 A, punch at t = 12.73 s), ibat −3.6 to 34.6 A.
- `flight-20261212-123410.csv`: 20,460 rows, t 20.90–104.95 s, **armed from the second row (t = 20.9065 s, 4 ms after the reset)**. vbat 17.36 → 15.27 V (min 12.00 V = 3.0 V/cell at 41.6 A, punch at t = 83.09 s), ibat −2.8 to 41.6 A.
- In the sim, vbat is never 0, NaN or ≤ 1 V in either file. The 0 V is Betaflight's **cell count = 0**: batteryUpdatePresence() only sets the cell count once voltageIsStable(), which needs about 11 × 100 ms with the filtered voltage moving less than the stable delta. After R (reboot plus 1.5 s boot fast-forward) the quad auto-arms immediately, and under load the voltage never counts as stable, so the cell count stays 0 for the whole flight and the OSD average cell reads 0.00 V.
- Notes: the sag is still large (3.0 V/cell at 41.6 A), and regeneration shows as up to −3.6 A, with vbat reaching 17.50 V above the open-circuit 17.4 V.
