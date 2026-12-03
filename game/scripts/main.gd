extends Node3D
## Phase 0 front end: fly the box drone with a USB radio through Betaflight SITL.
##
## Keys: R reset drone, C switch camera, F1 radio setup, Esc quit.

const FPV_UPTILT_DEG := 20.0
const FPV_FOV_DEG := 118.0  # horizontal

var sim: FpvSim
var rc := RcInput.new()
var drone: Node3D
var fpv_cam: Camera3D
var chase_cam: Camera3D
var hud: Label
var banner: Label
var wizard_error := ""


func _ready() -> void:
	World.build(self)
	drone = World.build_drone()
	add_child(drone)

	fpv_cam = Camera3D.new()
	fpv_cam.keep_aspect = Camera3D.KEEP_WIDTH
	fpv_cam.fov = FPV_FOV_DEG
	fpv_cam.near = 0.01
	fpv_cam.cull_mask = 1  # not the drone's own body (layer 2)
	fpv_cam.position = Vector3(0, 0.008, -0.025)
	fpv_cam.rotation_degrees.x = FPV_UPTILT_DEG
	drone.add_child(fpv_cam)

	chase_cam = Camera3D.new()
	chase_cam.fov = 70.0
	chase_cam.near = 0.01
	add_child(chase_cam)
	fpv_cam.current = true

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(12, 8)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 4)
	layer.add_child(hud)
	banner = Label.new()
	banner.set_anchors_preset(Control.PRESET_CENTER)
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_theme_font_size_override("font_size", 22)
	banner.add_theme_color_override("font_outline_color", Color.BLACK)
	banner.add_theme_constant_override("outline_size", 6)
	layer.add_child(banner)

	Input.joy_connection_changed.connect(func(_d, _c): rc.pick_device())
	rc.pick_device()
	if not rc.load_map():
		rc.wizard_start()

	sim = FpvSim.new()
	add_child(sim)
	var sitl := OS.get_environment("FPV_SITL")
	if sitl.is_empty():
		sitl = ProjectSettings.globalize_path("res://").path_join("../build/sitl/betaflight_SITL").simplify_path()
	var workdir := OS.get_user_data_dir().path_join("sitl")
	if not sim.start(sitl, workdir):
		banner.text = "Betaflight SITL not found at\n%s\nRun scripts/build_sitl.sh first." % sitl
	else:
		var planes := World.aero_planes()
		sim.set_aero_planes(planes[0], planes[1])
		var boxes := World.collision_boxes()
		sim.set_collision_boxes(boxes[0], boxes[1], boxes[2])


	# FPV_SCREENSHOT=/path/prefix: save FPV and chase views once flying, then quit (for CI/docs).
	var shot := OS.get_environment("FPV_SCREENSHOT")
	if not shot.is_empty():
		_screenshots(shot)


func _screenshots(prefix: String) -> void:
	while sim.get_snapshot().get("phase", "") != "running":
		await get_tree().create_timer(0.2).timeout
	await get_tree().create_timer(1.0).timeout
	get_viewport().get_texture().get_image().save_png(prefix + "-fpv.png")
	chase_cam.current = true
	for i in 30:
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(prefix + "-chase.png")
	get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_ENTER, KEY_KP_ENTER:
			if rc.wizard_active():
				wizard_error = rc.wizard_confirm()
		KEY_ESCAPE:
			if not rc.wizard_skip():
				get_tree().quit()
		KEY_F1:
			rc.pick_device()
			rc.wizard_start()
			wizard_error = ""
		KEY_R:
			sim.reset_drone()
			rc.clear_toggles()
		KEY_C:
			chase_cam.current = fpv_cam.current
			fpv_cam.current = not chase_cam.current


func _process(_delta: float) -> void:
	if rc.wizard_active():
		rc.wizard_update()
		sim.set_channels(PackedInt32Array())  # neutral and disarmed while mapping
	else:
		sim.set_channels(rc.channels())

	var s: Dictionary = sim.get_snapshot()
	if s.has("position"):
		drone.position = s.position
		drone.quaternion = s.quaternion
	_update_chase_cam()
	_update_hud(s)


func _update_chase_cam() -> void:
	var fwd := -drone.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.1 else Vector3.FORWARD
	var target := drone.global_position - fwd * 0.9 + Vector3(0, 0.35, 0)
	chase_cam.global_position = chase_cam.global_position.lerp(target, 0.15)
	if chase_cam.global_position.distance_to(drone.global_position) > 0.05:
		chase_cam.look_at(drone.global_position, Vector3.UP)


func _update_hud(s: Dictionary) -> void:
	var phase: String = s.get("phase", "stopped")
	if rc.wizard_active():
		banner.text = rc.wizard_text() + ("\n\n" + wizard_error if wizard_error != "" else "")
	elif rc.device < 0:
		banner.text = "No radio found. Plug in the RC3 (USB joystick mode)."
	elif phase == "failed":
		banner.text = "Simulator error:\n" + str(s.get("message", ""))
	elif phase in ["configuring", "booting"]:
		banner.text = "Starting Betaflight (%s)..." % phase
	else:
		banner.text = ""
	banner.position = get_viewport().get_visible_rect().size / 2.0 - banner.size / 2.0

	if not s.has("position"):
		hud.text = "fpv-sim  |  %s" % phase
		return
	var ch := rc.channels()
	var pos: Vector3 = s.position
	var vel: Vector3 = s.velocity
	hud.text = "%s  %s  %s\nthrottle %3d%%   alt %.2f m   speed %4.1f km/h\nbattery %.2f V  %4.1f A  %3.0f mAh\nsim %.1f s   slips %d   lag %d   propwash %3d%%\n%s   hits %d (last %.1f m/s)%s\nR reset   C camera   F1 radio setup   Esc quit" % [
		"ARMED" if s.armed else "disarmed",
		"ANGLE" if ch[5] > 1500 else "ACRO",
		rc.device_name,
		int((ch[2] - 1000) / 10),
		pos.y,
		vel.length() * 3.6,
		s.battery_v, s.battery_a, s.used_mah,
		s.time, s.slips, s.lag_events, int(s.get("propwash", 0.0) * 100.0),
		"motors %.2f %.2f %.2f %.2f" % [s.motors[0], s.motors[1], s.motors[2], s.motors[3]],
		s.get("impacts", 0), s.get("last_impact_speed", 0.0), "   CONTACT" if s.get("contacts", 0) > 0 else "",
	]
