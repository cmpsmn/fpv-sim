extends SceneTree
## Headless test of the game's menus with a stand-in RC3 (no radio plugged in): the game
## opens on the menu with the flight frozen, Fly starts it, Esc pauses it again, the radio's
## sticks move through the menu, and the radio screen and map picker lead back to it.
##
##   godot --headless --path game -s res://tests/menu_test.gd
## Needs build/sitl/betaflight_SITL. Exits 0 on PASS, 1 on FAIL.

var fails := []
var main: Node


func _initialize() -> void:
	OS.set_environment("FPV_FAKE_RADIO", "ready")
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _key(code: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	main._unhandled_input(ev)


func _run() -> void:
	await _frames(5)
	var rc: RcInput = main.rc
	rc.fake = {"a0": 0.0, "a1": 0.0, "a2": -1.0, "a3": 0.0}
	_check(main.menu.visible, "starts on the menu")
	_check(main.sim.is_paused(), "flight frozen while the menu shows")
	_check(main.menu._fly_btn.text == "FLY", "Fly, not Resume, before the first flight")

	# Waiting for Betaflight: the status card says so, then that it runs.
	var until := Time.get_ticks_msec() + 60000
	while main.sim.get_snapshot().get("phase", "") != "running" and Time.get_ticks_msec() < until:
		await create_timer(0.1).timeout
	main._refresh_menu()
	_check(main.menu.info.get("fc_state", "") == "ok", "flight controller card: %s" % main.menu.info)
	_check(main.menu.info.get("radio_state", "") == "ok", "radio card: set up")

	# The radio's sticks: pitch down moves to DRONES, roll right would pick it.
	main.menu._fly_btn.grab_focus()
	await _frames(2)
	rc.fake.a1 = -1.0
	await _frames(3)
	var f := main.get_viewport().gui_get_focus_owner()
	_check(f != null and f.text == "DRONES", "pitch down moves to Drones (focus: %s)" % (f.text if f else "none"))
	rc.fake.a1 = 0.0
	await _frames(2)
	# The radio can't quit: roll right on Quit only says how to.
	_check(not InputMap.action_get_events("ui_accept").any(func(e): return e is InputEventJoypadButton), "no gamepad buttons on ui_accept")
	main.menu._quit_btn.grab_focus()
	await _frames(2)
	for i in 2:
		rc.fake.a0 = 1.0
		await _frames(3)
		rc.fake.a0 = 0.0
		await _frames(3)
	_check(main.menu.visible and main.menu._quit_btn.text.begins_with("QUIT: Enter"), "roll right twice on Quit doesn't quit")

	# Fly: the flight goes on.
	main.menu.fly_requested.emit()
	await _frames(3)
	_check(not main.menu.visible and not main.sim.is_paused(), "Fly closes the menu and runs the flight")
	var t0: float = main.sim.get_snapshot().time
	await _frames(30)
	_check(main.sim.get_snapshot().time > t0, "sim time runs in flight")

	# Esc pauses: the menu is back, sim time stands still, Fly reads Resume.
	_key(KEY_ESCAPE)
	await _frames(5)
	_check(main.menu.visible and main.sim.is_paused(), "Esc pauses into the menu")
	_check(main.menu._fly_btn.text == "RESUME", "Resume after a flight")
	var tp: float = main.sim.get_snapshot().time
	await _frames(30)
	_check(absf(main.sim.get_snapshot().time - tp) < 0.01, "sim time stands still while paused")

	# Radio screen from the menu; Esc back to the menu.
	main.menu.radio_requested.emit()
	await _frames(3)
	_check(main.radio.visible and not main.menu.visible, "radio screen opens")
	rc.save_map()  # as after a real setup: Esc in a new setup goes back to the saved one
	_key(KEY_F1)
	_check(rc.wizard_active() and rc.wizard_key() == "rest", "F1 starts the stick setup")
	_key(KEY_ESCAPE)
	_check(not rc.wizard_active() and rc.is_complete() and main.radio.visible, "Esc cancels the setup, the sticks stay")
	_key(KEY_ESCAPE)
	await _frames(2)
	_check(main.menu.visible and not main.radio.visible, "Esc again: back to the menu")

	# Map picker.
	var other: String = World.MAPS[(World.MAPS.find(main.map_name) + 1) % World.MAPS.size()]
	main.menu.map_chosen.emit(other)
	await _frames(3)
	_check(main.map_name == other, "map picked from the menu")

	# Resume with a stick off centre: frozen until it centres.
	rc.fake.a0 = 0.9
	main.menu.fly_requested.emit()
	await _frames(3)
	_check(not main.menu.visible and main.sim.is_paused(), "resume waits for centred sticks")
	rc.fake.a0 = 0.0
	await _frames(3)
	_check(not main.sim.is_paused(), "sticks centred: flight goes on")

	DirAccess.remove_absolute(RcInput.profile_path(rc.device_name))
	if fails.is_empty():
		print("menu_test PASS")
		quit(0)
	else:
		for x in fails:
			printerr("FAIL: ", x)
		quit(1)


func _check(ok: bool, what: String) -> void:
	if not ok:
		fails.append(what)
