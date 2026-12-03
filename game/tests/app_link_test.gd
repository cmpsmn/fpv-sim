extends SceneTree
## Headless test of the Betaflight App link: boots Betaflight through FpvSim, talks MSP to
## it through the WebSocket bridge like the App (tools/applink/msp_ws_probe.py), saves and
## reboots it, and checks the sim comes back running.
##
##   godot --headless --path game -s res://tests/app_link_test.gd
## Exits 0 on PASS, 1 on FAIL.

var sim: FpvSim
var probed := false


func _initialize() -> void:
	sim = FpvSim.new()
	root.add_child(sim)
	var sitl := OS.get_environment("FPV_SITL")
	if sitl.is_empty():
		sitl = ProjectSettings.globalize_path("res://").path_join("../build/sitl/betaflight_SITL").simplify_path()
	if not sim.start(sitl, OS.get_user_data_dir().path_join("sitl-app-test")):
		_finish(false, "SITL not found at " + sitl)


func _process(_delta: float) -> bool:
	var s: Dictionary = sim.get_snapshot()
	if s.get("phase", "") == "failed":
		return _finish(false, "sim failed: " + str(s.get("message", "")))
	if Time.get_ticks_msec() > 120000:
		return _finish(false, "timed out in phase " + str(s.get("phase", "")))
	if s.get("phase", "") != "running":
		return false
	if not probed:
		probed = true
		# The sim runs on its own thread, so blocking here is fine.
		var probe := ProjectSettings.globalize_path("res://").path_join("../tools/applink/msp_ws_probe.py").simplify_path()
		var out := []
		var code := OS.execute("python3", [probe, "--reboot"], out, true)
		print("".join(out).strip_edges())
		if code != 0:
			return _finish(false, "MSP over WebSocket failed; sim: %s" % [sim.get_snapshot()])
		return false
	if int(s.get("reboots", 0)) < 1:
		return _finish(false, "the sim did not see the reboot")
	return _finish(true, "reboots %d, time %.1f s" % [s.reboots, s.time])


func _finish(ok: bool, msg: String) -> bool:
	print(msg)
	print("PASS" if ok else "FAIL")
	sim.stop()
	quit(0 if ok else 1)
	return true
