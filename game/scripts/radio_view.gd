class_name RadioView
extends SubViewportContainer
## The DJI RC3 in 3D (game/assets/rc3), shown during the radio setup. Its sticks follow
## the radio live, and the setup step's stick glows, with a faint copy where it should go.
##
## The model is one mesh (no separate parts), so its own sticks are cut out when it loads
## and simple sticks are drawn at their gimbals instead.

const MODEL := "res://assets/rc3/dji_rc3.glb"
## Gimbal centres in the model (metres, Y up, -Z towards the top edge), measured from the
## stick stems of the mesh. The left stick in the mesh sits pulled down, so both use the
## right stick's Z.
const GIMBALS := [Vector3(-0.045, 0.012, -0.0185), Vector3(0.045, 0.012, -0.0185)]
const STEM_FROM := 0.0195     # above this height (near a gimbal) the mesh is stick
const CUT_RADIUS := 0.009
const TILT_DEG := 22.0        # full stick deflection

const STICK_COLOR := Color(0.75, 0.75, 0.78)
const GLOW := Color(1.0, 0.55, 0.1)

var _viewport: SubViewport
var _sticks: Array[Node3D] = []   # pivots, left then right
var _ghost: Node3D
var _stick_mat: Array[StandardMaterial3D] = []
var _ghost_mat: StandardMaterial3D
var _model: Node3D
var _pivot: Node3D


func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_viewport = SubViewport.new()
	_viewport.transparent_bg = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.own_world_3d = true
	add_child(_viewport)
	_pivot = Node3D.new()
	_viewport.add_child(_pivot)
	_model = build_model()
	if _model != null:
		_pivot.add_child(_model)
	for i in 2:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = STICK_COLOR
		_stick_mat.append(mat)
		var p := _stick(mat)
		p.position = GIMBALS[i]
		_pivot.add_child(p)
		_sticks.append(p)
	_ghost_mat = StandardMaterial3D.new()
	_ghost_mat.albedo_color = Color(GLOW, 0.3)
	_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost = _stick(_ghost_mat)
	_ghost.visible = false
	_pivot.add_child(_ghost)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-55, -25, 0)
	key.light_energy = 1.2
	_viewport.add_child(key)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_CLEAR_COLOR
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.55, 0.6)
	_viewport.add_child(env)
	var cam := Camera3D.new()
	cam.fov = 30.0
	_viewport.add_child(cam)
	# Held in front of you, tipped towards you: the sticks and the top edge both show.
	cam.look_at_from_position(Vector3(0, 0.27, 0.22), Vector3(0, -0.005, -0.005), Vector3.UP)
	cam.current = true


## The controller body: the model with its own sticks cut out. Null without the model.
static func build_model() -> Node3D:
	if not ResourceLoader.exists(MODEL):
		return null
	var scene: Node3D = (load(MODEL) as PackedScene).instantiate()
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		var m: MeshInstance3D = mi
		m.mesh = cut_sticks(m.mesh)
	return scene


## The mesh without the triangles of its two sticks.
static func cut_sticks(mesh: Mesh) -> Mesh:
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			idx.resize(verts.size())
			for i in verts.size():
				idx[i] = i
		var keep := PackedInt32Array()
		for t in range(0, idx.size(), 3):
			var stick := true
			for k in 3:
				if not is_stick(verts[idx[t + k]]):
					stick = false
					break
			if not stick:
				keep.append_array([idx[t], idx[t + 1], idx[t + 2]])
		arrays[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(s, mesh.surface_get_material(s))
	return out


static func is_stick(v: Vector3) -> bool:
	if v.y < STEM_FROM:
		return false
	# The mesh's sticks: the right one stands at its gimbal, the left one pulled down.
	for c in [Vector2(-0.0458, -0.0075), Vector2(0.045, -0.0185)]:
		if Vector2(v.x, v.z).distance_to(c) < CUT_RADIUS:
			return true
	return false


## A stick: stem and cap, pivoting at its gimbal.
func _stick(mat: Material) -> Node3D:
	var p := Node3D.new()
	var stem := MeshInstance3D.new()
	var sm := CylinderMesh.new()
	sm.top_radius = 0.0022
	sm.bottom_radius = 0.0026
	sm.height = 0.02
	stem.mesh = sm
	stem.position.y = 0.01
	stem.material_override = mat
	p.add_child(stem)
	var cap := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.0045
	cm.bottom_radius = 0.0045
	cm.height = 0.008
	cap.mesh = cm
	cap.position.y = 0.022
	cap.material_override = mat
	p.add_child(cap)
	return p


## Stick positions, each -1..1: x right, y up (forward). Throttle -1 is fully down.
static func tilt(stick: Vector2) -> Basis:
	var b := Basis(Vector3.RIGHT, deg_to_rad(-TILT_DEG * clampf(stick.y, -1.0, 1.0)))
	return Basis(Vector3.BACK, deg_to_rad(-TILT_DEG * clampf(stick.x, -1.0, 1.0))) * b


## Shows the sticks (left = yaw, throttle; right = roll, pitch, as Mode 2) and which one
## the setup step wants moved: "throttle", "yaw", "roll", "pitch", or "" for none.
func show_sticks(left: Vector2, right: Vector2, step: String) -> void:
	if _sticks.is_empty():
		return
	_sticks[0].basis = tilt(left)
	_sticks[1].basis = tilt(right)
	var target: Array = {"throttle": [0, Vector2(0, 1)], "yaw": [0, Vector2(1, 0)],
		"roll": [1, Vector2(1, 0)], "pitch": [1, Vector2(0, 1)]}.get(step, [])
	for i in 2:
		var on: bool = not target.is_empty() and target[0] == i
		_stick_mat[i].albedo_color = GLOW if on else STICK_COLOR
		_stick_mat[i].emission_enabled = on
		_stick_mat[i].emission = GLOW * 0.6
	_ghost.visible = not target.is_empty()
	if _ghost.visible:
		_ghost.position = GIMBALS[target[0]]
		_ghost.basis = tilt(target[1])
	# A slow sway so it reads as 3D.
	_pivot.rotation.y = 0.18 * sin(Time.get_ticks_msec() / 1400.0)
