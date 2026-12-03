extends SceneTree
## Headless test of the radio setup without a radio: an older setup with arm/angle
## switches loads as sticks only, the arm channel comes from the drone's aux lines, and
## the sim arms by itself once the throttle is down (unless a switch is on that channel).
##
##   godot --headless --path game -s res://tests/radio_test.gd
## Exits 0 on PASS, 1 on FAIL.

var fails := []


func _initialize() -> void:
	var rc := RcInput.new()
	rc.device = 0
	rc.device_name = "Radio Test Joystick"
	var path := RcInput.profile_path(rc.device_name)
	DirAccess.remove_absolute(path)

	# An older setup: sticks plus "arm" and "angle" switches, no AUX channels.
	var old := ConfigFile.new()
	for f in ["roll", "pitch", "throttle", "yaw", "arm", "angle"]:
		old.set_value(f, "kind", "button" if f in ["arm", "angle"] else "axis")
		old.set_value(f, "index", ["roll", "pitch", "throttle", "yaw", "arm", "angle"].find(f))
		old.set_value(f, "rest", -1.0 if f == "throttle" else 0.0)
		old.set_value(f, "full", 1.0)
	DirAccess.make_dir_recursive_absolute(RcInput.PROFILE_DIR)
	old.save(path)
	_check(rc.load_map(), "an older setup with sticks loads")
	_check(not rc.map.has("arm") and not rc.map.has("angle"), "old arm/angle switches dropped")
	_check(rc.is_complete(), "sticks only is a complete setup")

	# Arm channel from the drone file: the Pavo20 preset arms on AUX2 (1700-2100).
	var preset: Dictionary = FpvDroneLab.presets()[0]
	rc.set_arm_from_cli(preset.cli)
	_check(rc.arm_aux == 1 and rc.arm_us == 1900, "Pavo20 arms on AUX2 at 1900 (got AUX%d %d)" % [rc.arm_aux + 1, rc.arm_us])
	rc.set_arm_from_cli("")
	_check(rc.arm_aux == 0, "default arm channel is AUX1")
	rc.set_arm_from_cli(preset.cli)

	# Automatic arming.
	_check(rc.auto_arm_active(), "no AUX2 switch: auto arm")
	_check(rc.channels()[5] == 1000, "starts disarmed")
	rc.auto_arm_update(false, 1500, 1.0)
	_check(rc.channels()[5] == 1000, "throttle up: stays disarmed")
	for i in 3:
		rc.auto_arm_update(false, 1000, 0.1)
	_check(rc.channels()[5] == 1000, "throttle down 0.3 s: not yet")
	for i in 3:
		rc.auto_arm_update(false, 1000, 0.1)
	_check(rc.channels()[5] == 1900, "throttle down 0.6 s: arm channel high")
	rc.auto_arm_update(true, 1600, 5.0)
	_check(rc.channels()[5] == 1900, "armed: stays high while flying")
	rc.auto_arm_update(false, 1600, 1.2)
	_check(rc.channels()[5] == 1000, "Betaflight disarmed: channel low again")
	rc.auto_arm_update(false, 1600, 3.0)
	_check(rc.channels()[5] == 1000, "re-arms only with the throttle down")
	for i in 6:
		rc.auto_arm_update(false, 1000, 0.1)
	_check(rc.channels()[5] == 1900, "throttle down again: arm channel high")
	rc.clear_toggles()
	_check(rc.channels()[5] == 1000, "reset disarms")

	# A switch on the arm channel turns automatic arming off.
	rc.map["aux2"] = {"kind": "button", "index": 7, "rest": 0.0, "full": 1.0, "toggle": false}
	_check(not rc.auto_arm_active(), "AUX2 switch mapped: no auto arm")
	for i in 10:
		rc.auto_arm_update(false, 1000, 0.1)
	_check(rc.channels()[5] == 1000, "switch off: disarmed")

	# Esc in the switch setup keeps the old switches; in the stick setup it goes back.
	rc.save_map()
	rc.wizard_start(true)
	_check(rc.wizard_active() and rc.wizard_skip() and not rc.wizard_active(), "Esc leaves the switch setup")
	_check(rc.map.has("aux2"), "switches kept")
	rc.wizard_start()
	_check(rc.wizard_skip() and rc.is_complete(), "Esc in the stick setup restores the saved sticks")
	DirAccess.remove_absolute(path)
	rc.wizard_start()
	_check(not rc.wizard_skip() and rc.wizard_active(), "Esc without a saved setup keeps the setup open")

	if fails.is_empty():
		print("radio_test PASS")
		quit(0)
	else:
		for f in fails:
			printerr("FAIL: ", f)
		quit(1)


func _check(ok: bool, what: String) -> void:
	if not ok:
		fails.append(what)
