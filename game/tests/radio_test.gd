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

	_switch_tests()
	_preset_tests()
	_hold_tests()
	_view_tests()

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


## Raw inputs with the given buttons held and every axis at rest.
func _sample(held: Array, axis4 := 0.0) -> Dictionary:
	var s := {}
	for i in RcInput.AXES:
		s["a%d" % i] = 0.0
	s["a4"] = axis4
	for i in RcInput.BUTTONS:
		s["b%d" % i] = 1.0 if i in held else 0.0
	return s


func _step_of(rc: RcInput, key: String) -> int:
	var steps: Array = rc._steps()
	for i in steps.size():
		if steps[i][0] == key:
			return i
	return -1


## The switch setup with recorded positions, like Simon's DJI RC3: its right switch is
## none / b5 / b6 (up, middle, down), its left one b7 / none / b8.
func _switch_tests() -> void:
	var rc := RcInput.new()
	rc.device = 0
	rc.device_name = "Radio Test Switches"
	for f in RcInput.REQUIRED:
		rc.map[f] = {"kind": "axis", "index": RcInput.REQUIRED.find(f), "rest": 0.0, "full": 1.0, "toggle": false}
	rc.wizard_start(true)
	rc._baseline = _sample([])
	# AUX1 = right switch: low none, high b6, middle b5.
	rc.wizard_step = _step_of(rc, "aux1:low")
	_check(rc._switch_confirm("aux1:low", _sample([])) == "", "aux1 low")
	_check(rc._switch_confirm("aux1:high", _sample([6])) == "", "aux1 high")
	_check(rc._switch_confirm("aux1:mid", _sample([5])) == "", "aux1 mid")
	_check(rc.wizard_step == _step_of(rc, "aux2:low"), "on to AUX2 after the middle")
	# AUX2 = left switch: low b7, high b8, middle none.
	rc._switch_confirm("aux2:low", _sample([7]))
	rc._switch_confirm("aux2:high", _sample([8]))
	rc._switch_confirm("aux2:mid", _sample([]))
	# AUX3 = a two-position switch on an axis.
	rc._switch_confirm("aux3:low", _sample([], -1.0))
	rc._switch_confirm("aux3:high", _sample([], 1.0))
	_check(rc.wizard_no_middle() == "", "Space: two positions")
	# AUX4 = a push button pressed and released during the HIGH step.
	rc._switch_confirm("aux4:low", _sample([]))
	rc._switch_peak["b11"] = 1.0
	_check(rc._switch_confirm("aux4:high", _sample([])) == "", "push button accepted")
	_check(rc.wizard_step == _step_of(rc, "aux5:low"), "a push button skips the middle step")
	# AUX5 = a two-position switch on buttons: Enter on the middle step without moving it.
	rc._switch_confirm("aux5:low", _sample([]))
	rc._switch_confirm("aux5:high", _sample([12]))
	_check(rc._switch_confirm("aux5:mid", _sample([12])) == "", "unmoved middle: two positions")
	_check(rc.wizard_skip() and not rc.wizard_active(), "Esc ends the switch setup")
	var m := rc.map
	_check(m.aux1.kind == "buttons" and m.aux1.table == {"": 1000, "6": 2000, "5": 1500}, "right switch: %s" % [m.get("aux1")])
	_check(m.aux2.kind == "buttons" and m.aux2.table == {"7": 1000, "8": 2000, "": 1500}, "left switch: %s" % [m.get("aux2")])
	_check(m.aux3.kind == "axis" and m.aux3.index == 4, "axis switch: %s" % [m.get("aux3")])
	_check(m.aux4.kind == "button" and not m.aux4.toggle and m.aux4.index == 11, "push button: %s" % [m.get("aux4")])
	_check(m.aux5.kind == "buttons" and m.aux5.table == {"": 1000, "12": 2000}, "two-position buttons: %s" % [m.get("aux5")])
	_check(RcInput.held_key(m.aux1.buttons, _sample([5])) == "5", "held key")
	# Saved and loaded again.
	var path := RcInput.profile_path(rc.device_name)
	var rc2 := RcInput.new()
	rc2.device = 0
	rc2.device_name = rc.device_name
	_check(rc2.load_map() and rc2.map.aux1.table == m.aux1.table, "switch table saved and loaded")
	_check(rc2.aux_us("aux2") == 1500, "left switch with nothing held reads middle (no radio here)")
	DirAccess.remove_absolute(path)


## Known radios: an EdgeTX radio needs no setup; the RC3 gets its switches as on the O4.
## The RC3 model for the setup screen: its own sticks are cut out, the rest stays.
func _view_tests() -> void:
	var model := RadioView.build_model()
	_check(model != null, "RC3 model loads")
	if model == null:
		return
	var mesh: Mesh = null
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		mesh = (mi as MeshInstance3D).mesh
	var src_scene: Node = (load(RadioView.MODEL) as PackedScene).instantiate()
	var src: Mesh = (src_scene.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
	src_scene.free()
	var before: int = src.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size() / 3
	var after: int = mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size() / 3
	_check(after < before and after > before * 0.97, "sticks cut out: %d of %d triangles kept" % [after, before])
	var up := RadioView.tilt(Vector2(0, 1)) * Vector3.UP
	_check(up.z < -0.3, "stick forward tilts towards the top edge")
	_check((RadioView.tilt(Vector2(1, 0)) * Vector3.UP).x > 0.3, "stick right tilts right")
	model.free()


func _preset_tests() -> void:
	_check(RadioPresets.identify("DJI Virtual Joystick") == RadioPresets.DJI_RC3, "RC3 by name")
	_check(RadioPresets.identify("x", {"vendor_id": 0x1209, "product_id": 0x4f54}) == RadioPresets.EDGETX, "EdgeTX by USB id")
	_check(RadioPresets.identify("Xbox Wireless Controller") == "", "unknown pad")

	var tx := RcInput.new()
	tx.device = 0
	tx.device_name = "EdgeTX RadioMaster TX16S Joystick"
	tx.preset = RadioPresets.identify(tx.device_name)
	DirAccess.remove_absolute(RcInput.profile_path(tx.device_name))
	_check(tx.load_map(), "EdgeTX radio flies without any setup")
	_check(tx.map.aux2.index == 5 and tx.map.throttle.rest == -1.0, "EdgeTX: CH6 is AUX2, throttle low at -1")
	_check(not FileAccess.file_exists(RcInput.profile_path(tx.device_name)), "a preset alone saves nothing")

	var rc := RcInput.new()
	rc.device = 0
	rc.device_name = "DJI Virtual Joystick"
	rc.preset = RadioPresets.identify(rc.device_name)
	var path := RcInput.profile_path(rc.device_name)
	var backup := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	DirAccess.remove_absolute(path)
	_check(not rc.load_map(), "RC3 without a stick setup asks for the sticks")
	_check(rc.map.aux1.kind == "buttons" and rc.map.aux2.table.has("4"), "RC3 switches come from the preset")
	_check(rc.map.aux3.index == 2 and rc.map.aux4.index == 3 and rc.map.aux5.index == 0 and not rc.map.aux5.toggle, "RC3 buttons: top-left, top-right, C1")
	for f in RcInput.REQUIRED:
		rc.map[f] = {"kind": "axis", "index": RcInput.REQUIRED.find(f), "rest": 0.0, "full": 1.0, "toggle": false}
	rc.map.erase("aux1")
	rc.map.erase("aux2")
	rc.save_map()
	_check(rc.load_map() and rc.map.has("aux1"), "RC3: saved sticks plus preset switches")
	DirAccess.remove_absolute(path)
	if not backup.is_empty():
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_buffer(backup)


## The stick setup with both hands on the sticks: holding each stick at full deflection
## for a moment moves the setup on, with no key pressed (radio screen).
func _hold_tests() -> void:
	var rc := RcInput.new()
	rc.device = 0
	rc.device_name = "Radio Test Hold"
	DirAccess.remove_absolute(RcInput.profile_path(rc.device_name))
	var pose := {"a0": 0.0, "a1": 0.0, "a2": -1.0, "a3": 0.0}
	rc.fake = pose.duplicate()
	rc.wizard_start()
	_check(rc.wizard_key() == "rest" and not rc.wizard_hold(rc.sample_all(), 2.0), "rest step needs Enter")
	rc.wizard_confirm()
	# Throttle on its way up doesn't count; held at the top it does.
	rc.fake.a2 = -0.2
	rc.wizard_update()
	_check(not rc.wizard_hold(rc.sample_all(), 0.1), "moving stick: no hold yet")
	rc.fake.a2 = 1.0
	rc.wizard_update()
	var done := false
	for i in 12:
		done = done or rc.wizard_hold(rc.sample_all(), 0.1)
		if done:
			break
	_check(done and rc.hold_progress == 0.0, "throttle held at the top confirms")
	_check(rc.wizard_confirm() == "" and rc.wizard_key() == "roll", "on to roll")
	# A stick stopped halfway (well short of where it went) doesn't count.
	rc.fake.a0 = 1.0
	rc.wizard_update()
	rc.fake.a0 = 0.6
	rc.wizard_update()
	var early := false
	for i in 12:
		early = early or rc.wizard_hold(rc.sample_all(), 0.1)
	_check(not early, "stick backed off from full: no confirm")
	for f in [["a0", "roll"], ["a1", "pitch"], ["a3", "yaw"]]:
		rc.fake = pose.duplicate()
		rc.fake.a2 = 1.0
		rc.fake[f[0]] = 1.0
		rc.wizard_update()
		var ok := false
		for i in 12:
			ok = ok or rc.wizard_hold(rc.sample_all(), 0.1)
			if ok:
				break
		_check(ok and rc.wizard_key() == f[1], "%s held confirms" % f[1])
		rc.wizard_confirm()
	_check(not rc.wizard_active() and rc.is_complete(), "sticks set up by holding them")
	_check(rc.map.throttle.index == 2 and rc.map.roll.index == 0 and rc.map.yaw.index == 3, "right axes: %s" % rc.describe())
	rc.fake = {"a0": 1.0, "a1": -1.0, "a2": 1.0, "a3": 0.0}
	var v := rc.stick_values()
	_check(is_equal_approx(v.roll, 1.0) and is_equal_approx(v.pitch, -1.0) and is_equal_approx(v.throttle, 1.0), "stick values for drawing: %s" % v)
	DirAccess.remove_absolute(RcInput.profile_path(rc.device_name))
