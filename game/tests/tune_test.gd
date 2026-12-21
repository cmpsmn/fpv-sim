extends SceneTree
## Headless test of the quick-tune panel: reads the Pavo20's active profiles, makes a few
## changes, checks the overlay, and boots Betaflight with it (the CLI must accept it).
##
##   godot --headless --path game -s res://tests/tune_test.gd
## Exits 0 on PASS, 1 on FAIL.

var t: QuickTune
var sim: FpvSim
var frames := 0
var fails := []


func _initialize() -> void:
	t = QuickTune.new()
	root.add_child(t)


func _process(_d: float) -> bool:
	frames += 1
	if frames == 2:
		_check_panel()
	if sim == null:
		return false
	var s: Dictionary = sim.get_snapshot()
	if s.get("phase", "") == "running":
		return _done("")
	if s.get("phase", "") == "failed":
		return _done("Betaflight did not take the tune: " + str(s.get("message", "")))
	if Time.get_ticks_msec() > 90000:
		return _done("timed out in phase " + str(s.get("phase", "")))
	return false


func _check_panel() -> void:
	var preset: Dictionary = FpvDroneLab.presets()[0]
	var key := "builtin:test-tune"
	DirAccess.remove_absolute(QuickTune.overlay_path(key))
	t.open(key, preset.cli)
	var v := {}
	for k in t._inputs:
		v[k] = int(t._inputs[k].value)
	# Simon's setup: rate profile 0 "Indoor" (real-estate rates), PID profile 0 "O4 Pro",
	# which sets no angle limit (Betaflight's default 60).
	var want := {"roll_rc_rate": 6, "roll_srate": 20, "yaw_srate": 30, "thr_hover": 63, "thr_expo": 90,
		"simplified_master_multiplier": 105, "simplified_feedforward_gain": 20, "angle_limit": 60}
	for k in want:
		if v[k] != want[k]:
			fails.append("%s reads %d, want %d" % [k, v[k], want[k]])
	if t.build_overlay() != "":
		fails.append("an untouched panel should change nothing")
	t._inputs["angle_limit"].value = 30
	t._inputs["roll_srate"].value = 40
	t._inputs["simplified_master_multiplier"].value = 100
	var extra := t.build_overlay()
	print(extra)
	var after := QuickTune.effective(preset.cli + "\n" + extra)
	if int(after.angle_limit) != 30 or int(after.roll_srate) != 40 or int(after.simplified_master_multiplier) != 100:
		fails.append("overlay does not take effect: %s" % after)
	if after._pid_profile != 0 or after._rate_profile != 0:
		fails.append("overlay changed the active profiles")
	var a := FpvDroneLab.analyze(preset.json, preset.cli + "\n" + extra)
	if not "simplified_tuning apply" in a.cli_used:
		fails.append("the slider apply line was filtered out")
	sim = FpvSim.new()
	root.add_child(sim)
	var sitl := OS.get_environment("FPV_SITL")
	if sitl.is_empty():
		sitl = ProjectSettings.globalize_path("res://").path_join("../build/sitl/betaflight_SITL").simplify_path()
	if not sim.start(sitl, OS.get_user_data_dir().path_join("sitl-tune-test"), preset.json, preset.cli + "\n" + extra):
		_done("SITL not found at " + sitl)


func _done(err: String) -> bool:
	if err != "":
		fails.append(err)
	print("FAIL: " + "; ".join(fails) if fails else "PASS")
	if sim:
		sim.stop()
	quit(1 if fails else 0)
	return true
