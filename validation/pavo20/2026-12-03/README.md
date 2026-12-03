# Pavo20 Pro II 4S, real flights, 2026-12-03

- `BTFL_cli_...txt`: `diff all` (Betaflight 2025.12.2, BETAFPVG473_V3)
- `BTFL_BLACKBOX_LOG_...BBL`: full 16 MB internal flash, 15 logs at about 1 kHz. Recorded with older settings than the diff (log headers differ). The last log is cut off.

Simon's notes:
- Battery: 4S LiHV 650 mAh, 71.55 g, 9.88 Wh, 120C/240C. All-up weight with battery 188.55 g.
- Slow indoor cruising: about 7:30 min of flight time until the low-battery warning at 3.5 V/cell.
- Current sensor not calibrated. OSD mAh drawn does not seem to match the battery capacity.

First look (scratchpad decoder): cruise uses 3.6–4.6 A, 35–42 % motor output and about 25.2–26.3k RPM. The sim hover uses 3.3–3.4 A at about 27.3k RPM. Pack resistance is about 14–18 mOhm/cell when fresh and 36–52 mOhm/cell when low.
