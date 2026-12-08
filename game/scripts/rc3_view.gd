class_name Rc3View
extends SubViewportContainer
## The 3D RC3 (Rc3Model) in its own little world on the radio screen. Drag with the mouse
## to turn it; it settles back to the pilot's view after a few seconds.

var screen: RadioScreen
var model: Rc3Model
var _vp: SubViewport
var _cam: Camera3D
var _yaw := 0.0
var _pitch := 0.0
var _idle := 0.0
var _dragging := false

const VIEW_PITCH := -48.0   # looking down at the face, from behind the radio as you hold it
const DIST := 0.31


func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.msaa_3d = Viewport.MSAA_4X
	add_child(_vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.7)
	env.ambient_light_energy = 0.2
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	_vp.add_child(we)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-55, -30, 0)
	key.light_energy = 0.38
	key.shadow_enabled = true
	_vp.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20, 150, 0)
	rim.light_energy = 0.22
	rim.light_color = Color(0.7, 0.8, 1.0)
	_vp.add_child(rim)

	model = Rc3Model.new()
	_vp.add_child(model)
	_cam = Camera3D.new()
	_cam.fov = 32.0
	_cam.near = 0.01
	_vp.add_child(_cam)
	_place_camera()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
	elif event is InputEventMouseMotion and _dragging:
		_yaw = clampf(_yaw - event.relative.x * 0.4, -170.0, 170.0)
		_pitch = clampf(_pitch - event.relative.y * 0.3, -35.0, 45.0)
		_idle = 0.0


func _place_camera() -> void:
	var b := Basis.from_euler(Vector3(deg_to_rad(VIEW_PITCH + _pitch), deg_to_rad(_yaw), 0.0), EULER_ORDER_YXZ)
	_cam.position = Vector3(0, -0.01, 0.012) + b.z * DIST
	_cam.look_at(Vector3(0, -0.01, 0.012), Vector3.UP)


func _process(delta: float) -> void:
	if not is_visible_in_tree() or screen == null:
		return
	# FPV_RC3_VIEW=yaw,pitch: hold a view (screenshots).
	var v := OS.get_environment("FPV_RC3_VIEW")
	if v != "":
		_yaw = float(v.get_slice(",", 0))
		_pitch = float(v.get_slice(",", 1))
		_idle = -1e9
	_idle += delta
	if _idle > 4.0 and not _dragging:
		_yaw = lerpf(_yaw, 0.0, minf(1.0, delta * 2.0))
		_pitch = lerpf(_pitch, 0.0, minf(1.0, delta * 2.0))
	_place_camera()
	var rc := screen.rc
	var ch := rc.channels()
	var aux := {}
	for i in 2:
		var f: String = RcInput.SWITCHES[i]
		if rc.map.has(f):
			var m := screen._modes_text(4 + i)
			aux["left" if i == 0 else "right"] = "AUX%d  %d%s" % [i + 1, ch[4 + i], "\n" + m if m != "" else ""]
	model.update_state(rc.stick_values(), func(b: int) -> bool: return rc.button(b),
		screen.target(), aux, Time.get_ticks_msec() / 1000.0)
