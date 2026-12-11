# Betaflight patches

Patches against the Betaflight tag used by `scripts/build_sitl.sh` go here.

- They are applied in sorted filename order (e.g. `0001-...patch`), using `git apply`.
- Keep them small and focused so they can be offered upstream to Betaflight.

Current patches:

- `0001-sitl-lockstep.patch`: sim-driven clock (`SIMULATOR_LOCKSTEP`), SITL RC fixes, and a
  lock around the dyad TCP library.
- `0002-sitl-sensors.patch`: bidirectional DShot on SITL (the sim's motor RPM comes back
  as eRPM telemetry, so the RPM filter works), and battery voltage and current from the
  sim through the ADC meter sources. Extends the FDM packet to 192 bytes; the old 144
  byte packet is still accepted.
- `0003-sitl-osd.patch`: OSD, CMS and MSP DisplayPort in SITL (the target removed them).
  CMS menus point `uint8_t` items at enum settings, which are one byte on flight
  controllers but int-sized on the host; that warning is kept from failing the build.
- `0004-sitl-localhost.patch`: SITL listens on 127.0.0.1 only (MSP TCP ports, RC and
  state UDP), so the flight controller can't be reached from other computers.
- `0005-sitl-crashflip-reversed.patch`: while crash flip is active, the motor values go to
  the sim negative, standing in for the DShot "spin direction reversed" command a real
  ESC gets, so the sim spins the props backwards.
- `0006-sitl-fast-boot.patch`: no 3 s DShot protocol detection wait in SITL (there is no
  ESC to detect). With `pwr_on_arm_grace 0` from the sim's setup, Betaflight can arm about
  1.5 s after it starts, so a fresh pack (R) takes about a second.
