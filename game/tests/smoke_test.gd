extends SceneTree
## Headless smoke test for the Godot extension: boots Betaflight through FpvSim, arms in
## angle mode, climbs, and checks the drone leaves the floor and stays level. Then a reset
## (R, a fresh pack) restarts Betaflight, and the drone has to arm and climb again.
##
##   godot --headless --path game -s res://tests/smoke_test.gd
##   FPV_SMOKE_DRONE=$PWD/drones/<name> godot ...   (fly a drone folder instead of the preset)
## Exits 0 on PASS, 1 on FAIL.

var sim: FpvSim
var t0 := 0.0
var max_alt := 0.0
var max_tilt := 0.0
var done := false
var pavo_modes := true  # the drone uses the Pavo20 preset's mode layout
var flight := 1  # 2 after the reset


func _initialize() -> void:
	sim = FpvSim.new()
	root.add_child(sim)
	var sitl := OS.get_environment("FPV_SITL")
	if sitl.is_empty():
		sitl = ProjectSettings.globalize_path("res://").path_join("../build/sitl/betaflight_SITL").simplify_path()
	var workdir := OS.get_user_data_dir().path_join("sitl-smoke")
	# FPV_SMOKE_DRONE=<drone folder>: fly that drone.json and betaflight.txt instead of the
	# built-in preset, the way the builder hands a drone to the sim.
	var folder := OS.get_environment("FPV_SMOKE_DRONE")
	var json := ""
	var cli := ""
	if folder != "":
		json = FileAccess.get_file_as_string(folder.path_join("drone.json"))
		cli = FileAccess.get_file_as_string(folder.path_join("betaflight.txt"))
		print("flying ", folder)
		pavo_modes = cli.contains("aux 0 0 1 ")
	if not sim.start(sitl, workdir, json, cli):
		_finish(false, "SITL not found at " + sitl)


func _channels(throttle: int, arm: bool) -> PackedInt32Array:
	var ch := PackedInt32Array()
	ch.resize(16)
	ch.fill(1000)
	ch[0] = 1500
	ch[1] = 1500
	ch[3] = 1500
	ch[2] = throttle
	# The Pavo20 preset arms on AUX2 and flies ANGLE with AUX1 low (Simon's modes); a drone
	# without its own modes gets ARM on AUX1 and ANGLE on AUX2.
	if pavo_modes:
		ch[4] = 1000
		ch[5] = 2000 if arm else 1000
	else:
		ch[4] = 2000 if arm else 1000
		ch[5] = 2000
	return ch


func _process(_delta: float) -> bool:
	if done:
		return true
	var s: Dictionary = sim.get_snapshot()
	var phase: String = s.get("phase", "stopped")
	if phase == "failed":
		_finish(false, "sim failed: " + str(s.get("message", "")))
		return true
	if flight == 2 and int(s.get("reboots", 0)) < 1:
		if Time.get_ticks_msec() > 90000:
			_finish(false, "the reset did not restart Betaflight")
		return false
	if phase != "running":
		if Time.get_ticks_msec() > 90000:
			_finish(false, "timed out in phase " + phase)
		return false
	var t: float = s.time
	if t0 == 0.0:
		t0 = t
		print("running at sim t=%.2f s" % t)
	var e := t - t0
	if e < 0.5:
		sim.set_channels(_channels(1000, false))
	elif e < 1.0:
		sim.set_channels(_channels(1000, true))
	elif e < 3.0:
		sim.set_channels(_channels(1600, true))
	else:
		sim.set_channels(_channels(1000, false))
	var pos: Vector3 = s.position
	var q: Quaternion = s.quaternion
	var up := q * Vector3.UP
	max_alt = maxf(max_alt, pos.y)
	if e > 1.0 and e < 3.0:
		max_tilt = maxf(max_tilt, rad_to_deg(up.angle_to(Vector3.UP)))
	if e >= 3.0:
		print("flight %d: armed=%s max_alt=%.2f m max_tilt=%.2f deg slips=%d lag=%d" % [flight, s.armed, max_alt, max_tilt, s.slips, s.lag_events])
		# Betaflight must have detected the pack before the pilot arms, or the OSD shows
		# 0.00 V per cell the whole flight.
		var cell := _osd_cell_voltage(s)
		print("flight %d: OSD cell voltage %.2f V" % [flight, cell])
		var ok := max_alt > 0.3 and max_tilt < 10.0 and int(s.slips) == 0 and cell > 3.0
		if not ok or flight == 2:
			_finish(ok, "")
			return true
		# A fresh pack: Betaflight restarts, then the same flight again.
		flight = 2
		t0 = 0.0
		max_alt = 0.0
		max_tilt = 0.0
		sim.set_channels(_channels(1000, false))
		sim.reset_drone()
	return false


func _osd_cell_voltage(s: Dictionary) -> float:
	var re := RegEx.new()
	re.compile("(\\d+\\.\\d\\d)V")
	for row in s.get("osd", []):
		var m := re.search(str(row))
		if m:
			return float(m.get_string(1))
	return 0.0


func _finish(ok: bool, why: String) -> void:
	done = true
	if why != "":
		printerr(why)
	print("PASS" if ok else "FAIL")
	sim.stop()
	quit(0 if ok else 1)
