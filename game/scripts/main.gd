extends Node3D
## Front end: fly the drone with a USB radio through Betaflight SITL, with Betaflight's own
## OSD over the FPV view.
##
## Keys: R reset (fresh battery), C FPV or chase camera, M next map, H debug overlay,
## Up/Down camera uptilt, Left/Right camera FOV, L video latency, B drone builder,
## T quick tune, E map editor, F2 or A Betaflight App, F1 radio sticks, F3 radio switches, F11 window/full screen, Esc quit.
## Without an arm switch the drone arms by itself once the throttle is down.
## Only letters, arrows and function keys, so it works the same on German and US layouts.

const SETTINGS_PATH := "user://settings.cfg"
const LATENCIES_MS := [0, 20, 28, 40, 60]

var sim: FpvSim
var rc := RcInput.new()
var settings := ConfigFile.new()
var map_name := "hall"
var map_root: Node3D
var drone: Node3D
var fpv_cam: Camera3D
var chase_cam: Camera3D
var osd: OsdOverlay
var hud: Label
var banner: Label
var radio_view: RadioView  # the RC3 in 3D during the radio setup
var toast: Label
var toast_until := 0.0
var show_debug := true
var wizard_error := ""
var builder: DroneBuilder
var tune: QuickTune
var app: BetaflightAppPanel
var editor: MapEditor
var _seen_reboots := 0
var _quit_until := 0.0  # Esc pressed once during the radio setup: a second Esc quits
var laps := LapTimer.new()  # timed laps on maps with gates
var drone_key := ""  # DroneStore key of the drone flying
var drone_entry := {}
var sitl := ""
var workdir := ""

# Camera settings (saved).
var uptilt_deg := 25.0
var fov_deg := 120.0  # horizontal
var latency_ms := 28

# Snapshots kept for the video latency: [sim time, position, quaternion, osd rows].
var history: Array = []
## Indoor parts of an outdoor map (inside a house the air is still): [AABB...], and which
## one the drone is in (-1: outside).
var indoor_zones: Array = []
var current_map: Dictionary = {}
var _indoor_zone := -2
var _bad_pose_logged := false


func _ready() -> void:
	settings.load(SETTINGS_PATH)
	map_name = settings.get_value("game", "map", "hall")
	if not map_name in World.all_maps():
		map_name = "hall"
	uptilt_deg = settings.get_value("camera", "uptilt_deg", uptilt_deg)
	fov_deg = settings.get_value("camera", "fov_deg", fov_deg)
	latency_ms = settings.get_value("camera", "latency_ms", latency_ms)
	show_debug = settings.get_value("game", "debug_overlay", show_debug)
	var env_map := OS.get_environment("FPV_MAP")
	if env_map in World.all_maps():
		map_name = env_map

	drone = World.build_drone()
	add_child(drone)
	fpv_cam = Camera3D.new()
	fpv_cam.keep_aspect = Camera3D.KEEP_WIDTH
	fpv_cam.near = 0.01
	fpv_cam.cull_mask = 1  # not the drone's own body (layer 2)
	fpv_cam.position = Vector3(0, 0.008, -0.025)
	drone.add_child(fpv_cam)
	_apply_camera()

	chase_cam = Camera3D.new()
	chase_cam.fov = 70.0
	chase_cam.near = 0.01
	add_child(chase_cam)
	fpv_cam.current = true

	var layer := CanvasLayer.new()
	add_child(layer)
	osd = OsdOverlay.new()
	layer.add_child(osd)
	hud = _label(layer, 14, 4)
	hud.position = Vector2(12, 8)
	banner = _label(layer, 22, 6)
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast = _label(layer, 20, 5)
	radio_view = RadioView.new()
	radio_view.visible = false
	layer.add_child(radio_view)
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	builder = DroneBuilder.new()
	builder.visible = false
	layer.add_child(builder)
	builder.fly_requested.connect(_on_fly_requested)
	builder.reset_fc_requested.connect(_on_reset_fc)
	tune = QuickTune.new()
	tune.visible = false
	layer.add_child(tune)
	app = BetaflightAppPanel.new()
	layer.add_child(app)
	editor = MapEditor.new()
	editor.visible = false
	layer.add_child(editor)
	editor.fly_requested.connect(func(id: String):
		_load_map(id)
		_toast("Flying %s" % current_map.get("title", id)))
	# A map file dropped on the window: check it, add it to the player's maps and fly it.
	get_window().files_dropped.connect(_on_files_dropped)
	tune.apply_requested.connect(func():
		_fly(drone_entry)
		_toast("Restarting Betaflight with the new tune"))

	Input.joy_connection_changed.connect(_on_joy_changed)
	rc.pick_device()
	if not rc.load_map():
		rc.wizard_start()

	sim = FpvSim.new()
	add_child(sim)
	sim.set_auto_upright(settings.get_value("game", "auto_upright", true))
	sitl = OS.get_environment("FPV_SITL")
	if sitl.is_empty():
		sitl = ProjectSettings.globalize_path("res://").path_join("../build/sitl/betaflight_SITL").simplify_path()
	# Each drone gets its own folder (and Betaflight EEPROM) under this one.
	workdir = OS.get_user_data_dir().path_join("sitl")
	var key: String = settings.get_value("game", "drone", "")
	var entry := DroneStore.find(OS.get_environment("FPV_DRONE") if OS.get_environment("FPV_DRONE") != "" else key)
	_fly(entry if not entry.is_empty() else DroneStore.list()[0])

	# FPV_BUILDER=1 / FPV_TUNE=1: open the builder or the tune panel on start (screenshots).
	if OS.get_environment("FPV_BUILDER") != "":
		builder.open(drone_key)
	elif OS.get_environment("FPV_EDITOR") != "":
		editor.open(OS.get_environment("FPV_EDITOR") if OS.get_environment("FPV_EDITOR").begins_with("user/") else "")
	elif OS.get_environment("FPV_TUNE") != "":
		tune.open(drone_key, drone_entry.get("cli", ""))

	# FPV_SCREENSHOT=/path/prefix: save FPV and chase views once flying, then quit (for CI/docs).
	var shot := OS.get_environment("FPV_SCREENSHOT")
	if not shot.is_empty():
		_screenshots(shot)


## (Re)starts the sim with a DroneStore entry and loads the map around it.
## `use_camera`: take the camera uptilt from the drone file (when switching drones).
func _fly(entry: Dictionary, use_camera := false) -> void:
	drone_key = entry.key
	drone_entry = entry
	# The built-in preset flies from the copy compiled into the extension, unless tuned.
	var extra := QuickTune.overlay(entry.key)
	var own: bool = entry.builtin and extra == ""
	var ok := sim.start(sitl, workdir, "" if own else entry.json, "" if own else entry.cli + "\n" + extra)
	if not ok:
		if not FileAccess.file_exists(sitl):
			banner.text = "Betaflight SITL not found at\n%s\nRun scripts/build_sitl.sh first." % sitl
		else:
			_toast("Could not fly %s (see the log)" % entry.name)
	var data = JSON.parse_string(entry.json)
	if use_camera and data is Dictionary and data.has("camera"):
		uptilt_deg = float(data.camera.get("uptilt_deg", uptilt_deg))
		_apply_camera()
	settings.set_value("game", "drone", drone_key)
	settings.save(SETTINGS_PATH)
	rc.set_arm_from_cli(entry.get("cli", "") + "\n" + extra)
	rc.clear_toggles()
	history.clear()
	_load_map(map_name)


## Deletes a drone's Betaflight EEPROM, so it starts over from defaults plus its drone file.
func _on_reset_fc(entry: Dictionary) -> void:
	var data = JSON.parse_string(entry.json)
	var folder := FpvDroneLab.folder_name(data.get("name", "") if data is Dictionary else "")
	var dir := workdir.path_join(folder)
	if entry.key == drone_key:
		sim.stop()  # SITL must not write the EEPROM while it goes
	for f in ["eeprom.bin", "fpv-config.txt"]:
		DirAccess.remove_absolute(dir.path_join(f))
	if entry.key == drone_key:
		_fly(drone_entry)


func _menu_open() -> bool:
	return builder.visible or tune.visible or app.visible or editor.visible


func _on_files_dropped(files: PackedStringArray) -> void:
	for f in files:
		if f.get_extension().to_lower() != FpvMap.EXT:
			_toast("Only .fpvmap map files can be dropped here")
			continue
		var r := FpvMap.import_file(f)
		if not r.ok:
			_toast("Map not imported: %s" % r.error)
			continue
		if editor.visible:
			editor.load_map(r.id)
		else:
			_load_map(r.id)
		_toast("Imported %s" % current_map.get("title", r.id) if not editor.visible else "Imported %s" % r.id)


func _on_fly_requested(entry: Dictionary) -> void:
	builder.visible = false
	_fly(entry, entry.key != drone_key)
	_toast("Flying %s" % entry.name)


## A radio plugged in or out: use the one with a saved setup, or run the setup for a new one.
func _on_joy_changed(_device: int, connected: bool) -> void:
	var before := rc.device_name
	rc.pick_device()
	rc.clear_toggles()  # never come back armed
	if rc.device < 0:
		_toast("Radio disconnected: %s" % before)
		return
	if rc.device_name != before or connected:
		if rc.load_map():
			_toast("Radio: %s" % (RadioPresets.title(rc.preset) if rc.preset != "" else rc.device_name))
		else:
			rc.wizard_start()
			wizard_error = ""


func _label(parent: Node, font_size: int, outline: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", outline)
	parent.add_child(l)
	return l


func _load_map(new_map: String) -> void:
	map_name = new_map
	if map_root:
		map_root.queue_free()
	map_root = Node3D.new()
	map_root.name = "Map"
	add_child(map_root)
	var map := World.get_map(map_name)
	World.build(map_root, map)
	laps.set_gates(map.get("gates", []))
	var planes := World.aero_planes(map)
	sim.set_aero_planes(planes[0], planes[1])
	var boxes := World.collision_boxes(map)
	sim.set_collision_boxes(boxes[0], boxes[1], boxes[2], boxes[3], boxes[4], boxes[5])
	current_map = map
	indoor_zones = map.get("indoor", [])
	_indoor_zone = -2
	_apply_air(map, -1)
	sim.set_spawn(map.get("spawn", Vector3.ZERO), map.get("spawn_yaw", 0.0))
	sim.reset_drone()
	rc.clear_toggles()
	history.clear()
	settings.set_value("game", "map", map_name)
	settings.save(SETTINGS_PATH)
	_toast(current_map.get("title", World.title(map_name)))


## Sets the air for the zone the drone is in: still room air inside a house on an outdoor
## map, the map's own air everywhere else.
func _apply_air(map: Dictionary, zone: int) -> void:
	if zone == _indoor_zone:
		return
	_indoor_zone = zone
	sim.set_atmosphere(World.atmosphere(map, settings.get_value("air", "temperature_c", 21.0),
			settings.get_value("air", "elevation_m", 0.0), indoor_zones[zone] if zone >= 0 else null))


func _zone_at(p: Vector3) -> int:
	for i in indoor_zones.size():
		if (indoor_zones[i] as AABB).has_point(p):
			return i
	return -1


func _apply_camera() -> void:
	fpv_cam.fov = fov_deg
	fpv_cam.rotation_degrees.x = uptilt_deg
	settings.set_value("camera", "uptilt_deg", uptilt_deg)
	settings.set_value("camera", "fov_deg", fov_deg)
	settings.set_value("camera", "latency_ms", latency_ms)
	settings.save(SETTINGS_PATH)


func _toast(text: String) -> void:
	toast.text = text
	toast_until = Time.get_ticks_msec() / 1000.0 + 1.5


func _screenshots(prefix: String) -> void:
	while sim.get_snapshot().get("phase", "") != "running":
		await get_tree().create_timer(0.2).timeout
	await get_tree().create_timer(1.5).timeout
	get_viewport().get_texture().get_image().save_png(prefix + "-fpv.png")
	chase_cam.current = true
	for i in 30:
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(prefix + "-chase.png")
	get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed):
		return
	var key: int = event.keycode
	if event.echo and not key in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT]:
		return
	if editor.visible:
		return  # the editor takes its own keys
	if _menu_open():
		if key == KEY_ESCAPE or (key in [KEY_F2, KEY_A] and app.visible):
			builder.visible = false
			tune.visible = false
			if app.visible:
				app.close()
		return
	match key:
		KEY_ENTER, KEY_KP_ENTER:
			if rc.wizard_active():
				wizard_error = rc.wizard_confirm()
		KEY_SPACE:
			if rc.wizard_active():
				wizard_error = rc.wizard_no_middle()
		KEY_ESCAPE:
			if not rc.wizard_active():
				get_tree().quit()
				return
			var now := Time.get_ticks_msec() / 1000.0
			if rc.wizard_skip():
				wizard_error = ""
			elif now <= _quit_until:
				get_tree().quit()
			else:
				_quit_until = now + 2.0
				wizard_error = "The sticks need setting up before you can fly. Press Esc again to quit."
		KEY_B:
			if not rc.wizard_active():
				builder.open(drone_key)
		KEY_T:
			if not rc.wizard_active():
				tune.open(drone_key, drone_entry.get("cli", ""))
		KEY_E:
			if not rc.wizard_active():
				# The map flying now, when it is one of the player's own; else a new map.
				editor.open(map_name if map_name.begins_with("user/") else "")
		KEY_F2, KEY_A:
			# Works during the radio setup too; the setup carries on after the App closes.
			if not app.open():
				_toast("Betaflight App opened in your browser; it connects to the sim by itself")
		KEY_F11:
			var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
		KEY_F1, KEY_F3:
			rc.pick_device()
			if key == KEY_F3 and not rc.is_complete():
				_toast("Set up the sticks first (F1)")
				return
			rc.wizard_start(key == KEY_F3)
			wizard_error = ""
		KEY_R:
			laps.reset()
			sim.reset_drone()
			rc.clear_toggles()  # disarms; with auto arm it arms again once the throttle is down
			history.clear()
		KEY_C:
			chase_cam.current = fpv_cam.current
			fpv_cam.current = not chase_cam.current
		KEY_M:
			var maps := World.all_maps()
			var i := maps.find(map_name)
			_load_map(maps[(i + 1) % maps.size()])
		KEY_U:
			# Turn over by itself after resting upside down, disarmed (crash flip still works).
			var on: bool = not settings.get_value("game", "auto_upright", true)
			settings.set_value("game", "auto_upright", on)
			settings.save(SETTINGS_PATH)
			sim.set_auto_upright(on)
			_toast("Auto flip-over %s" % ("on: upside down and disarmed for 2 s, it turns over" if on else "off: use crash flip"))
		KEY_H:
			show_debug = not show_debug
			settings.set_value("game", "debug_overlay", show_debug)
			settings.save(SETTINGS_PATH)
		KEY_UP, KEY_DOWN:
			uptilt_deg = clampf(uptilt_deg + (5.0 if key == KEY_UP else -5.0), 0.0, 60.0)
			_apply_camera()
			_toast("Camera uptilt %d°" % int(uptilt_deg))
		KEY_LEFT, KEY_RIGHT:
			fov_deg = clampf(fov_deg + (5.0 if key == KEY_RIGHT else -5.0), 70.0, 150.0)
			_apply_camera()
			_toast("Camera FOV %d° (horizontal)" % int(fov_deg))
		KEY_L:
			var i := LATENCIES_MS.find(latency_ms)
			latency_ms = LATENCIES_MS[(i + 1) % LATENCIES_MS.size()]
			_apply_camera()
			_toast("Video latency %d ms" % latency_ms)


func _process(delta: float) -> void:
	if app.visible and not rc.wizard_active():
		# The App's Receiver and Modes tabs show the radio, as on a real quad. Automatic
		# arming stays off; Betaflight itself refuses to arm while the App is connected.
		rc.auto_arm_reset()
		sim.set_channels(rc.channels())
	elif rc.wizard_active() or _menu_open():
		if rc.wizard_active():
			rc.wizard_update()
		sim.set_channels(PackedInt32Array())  # neutral and disarmed while mapping or building
	else:
		var s0: Dictionary = sim.get_snapshot()
		var ch0 := rc.channels()
		rc.auto_arm_update(bool(s0.get("armed", false)) and s0.get("phase", "") == "running", ch0[2], delta)
		sim.set_channels(rc.channels())

	var s: Dictionary = sim.get_snapshot()
	# After "Save and reboot" the App would wait for a click on Connect; reconnect it.
	if int(s.get("reboots", 0)) != _seen_reboots and s.get("phase", "") == "running":
		_seen_reboots = int(s.get("reboots", 0))
		if app.visible:
			app.reconnect()
	if s.has("position"):
		if not indoor_zones.is_empty():
			var zone := _zone_at(s.position)
			if zone != _indoor_zone:
				_apply_air(current_map, zone)
		var lap := laps.update(s.position, s.time)
		if lap > 0.0:
			_toast("Lap %.2f s%s" % [lap, "  BEST" if lap == laps.best_lap else ""])
		var frame := _delayed(s)
		var pos: Vector3 = frame[1]
		var rot: Quaternion = frame[2]
		if pos.is_finite() and rot.is_finite() and rot.is_normalized():
			drone.position = pos
			drone.quaternion = rot
		elif not _bad_pose_logged:
			# Before the first physics step the snapshot pose can be empty; say so once.
			_bad_pose_logged = true
			print("Drone pose not valid yet (phase %s, map %s, time %.3f): %s %s" % [s.get("phase", "?"), map_name, s.time, pos, rot])
		osd.set_rows(frame[3])
	osd.visible = fpv_cam.current and not _menu_open()
	_update_chase_cam()
	_update_hud(s)


## The pose and OSD the goggles show now: the newest snapshot at least `latency_ms` old.
func _delayed(s: Dictionary) -> Array:
	var t: float = s.time
	if history.is_empty() or t > history[-1][0]:
		history.append([t, s.position, s.quaternion, s.get("osd", PackedStringArray())])
	elif t < history[-1][0]:
		history = [[t, s.position, s.quaternion, s.get("osd", PackedStringArray())]]  # reset
	var shown_until := t - latency_ms / 1000.0
	while history.size() > 1 and history[1][0] <= shown_until:
		history.pop_front()
	return history[0]


func _update_chase_cam() -> void:
	var fwd := -drone.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.1 else Vector3.FORWARD
	var target := drone.global_position - fwd * 0.9 + Vector3(0, 0.35, 0)
	chase_cam.global_position = chase_cam.global_position.lerp(target, 0.15)
	if chase_cam.global_position.distance_to(drone.global_position) > 0.05:
		chase_cam.look_at(drone.global_position, Vector3.UP)


func _update_hud(s: Dictionary) -> void:
	var view := get_viewport().get_visible_rect().size
	var phase: String = s.get("phase", "stopped")
	if _menu_open():
		banner.text = ""
	elif rc.wizard_active():
		banner.text = rc.wizard_text() + ("\n\n" + wizard_error if wizard_error != "" else "")
	elif rc.device < 0:
		banner.text = "No radio found. Plug in the RC3 (USB joystick mode)."
	elif phase == "failed":
		banner.text = "Simulator error:\n" + str(s.get("message", ""))
	elif phase in ["configuring", "booting"]:
		banner.text = str(s.get("message", "")) if str(s.get("message", "")) != "" \
			else "Starting Betaflight (%s)..." % phase
	else:
		banner.text = ""
	banner.position = view / 2.0 - banner.size / 2.0
	radio_view.visible = rc.wizard_active() and rc.preset == RadioPresets.DJI_RC3 and not _menu_open()
	if radio_view.visible:
		var h := view.y * 0.34
		radio_view.size = Vector2(h * 1.5, h)
		radio_view.position = Vector2(view.x - radio_view.size.x - 16.0, view.y - h - 16.0)
		var sv := rc.stick_view()
		radio_view.show_sticks(sv[0], sv[1], rc.wizard_stick())
	toast.visible = Time.get_ticks_msec() / 1000.0 < toast_until
	toast.position = Vector2(view.x / 2.0 - toast.size.x / 2.0, view.y * 0.22)

	hud.visible = (show_debug or not s.has("position")) and not _menu_open()
	if not s.has("position"):
		hud.text = "fpv-sim  |  %s" % phase
		return
	var arm_hint := ""
	if not s.armed and rc.is_complete():
		arm_hint = "  (throttle down to arm" if rc.auto_arm_active() else "  ("
		arm_hint += "; Betaflight menu: throttle middle, yaw left, pitch up)" if rc.auto_arm_active() \
			else "Betaflight menu: throttle middle, yaw left, pitch up)"
	var ch := rc.channels()
	var aux := []
	for i in RcInput.AUX_COUNT:
		if rc.map.has(RcInput.SWITCHES[i]):
			aux.append("%d:%s" % [i + 1, "hi" if ch[4 + i] > 1700 else ("mid" if ch[4 + i] > 1300 else "lo")])
	var app_state := "F2 or A opens the Betaflight App (or connect it to ws://127.0.0.1:5770)"
	if s.get("app_clients", 0) > 0:
		app_state = "Betaflight App connected"
	var pos: Vector3 = s.position
	var vel: Vector3 = s.velocity
	var lap_line := ""
	if not laps.gates.is_empty():
		lap_line = "\n" + laps.text(float(s.time))
	hud.text = "%s%s  AUX %s  %s  %s  %s\n%s\nalt %.2f m   speed %4.1f km/h   battery %.2f V %4.1f A %3.0f mAh\nsim %.1f s   slips %d   lag %d   propwash %3d%%   hits %d (last %.1f m/s)%s%s\nair %.2f m/s   motors %d °C   pack %d °C   prop damage %d%%\ncamera %d° up, %d° FOV, %d ms\nR reset  C camera  M map  B builder  T tune  F2/A Betaflight  U auto flip-over  H hide  Up/Down tilt  Left/Right FOV  L latency  F1 sticks  F3 switches  F11 window  Esc quit" % [
		"ARMED" if s.armed else "disarmed", arm_hint,
		" ".join(aux),
		s.get("drone", ""),
		current_map.get("title", World.title(map_name)),
		rc.device_name,
		app_state,
		pos.y,
		vel.length() * 3.6,
		s.battery_v, s.battery_a, s.used_mah,
		s.time, s.slips, s.lag_events, int(s.get("propwash", 0.0) * 100.0),
		s.get("impacts", 0), s.get("last_impact_speed", 0.0), "   CONTACT" if s.get("contacts", 0) > 0 else "",
		lap_line,
		s.get("gust", 0.0), int(s.get("motor_temp_c", 0.0)), int(s.get("battery_temp_c", 0.0)),
		int(s.get("prop_damage", 0.0) * 100.0),
		int(uptilt_deg), int(fov_deg), latency_ms,
	]
