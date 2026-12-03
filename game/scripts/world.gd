class_name World
extends RefCounted
## The test room: a sports-hall sized box with gates and blocks to fly around. Everything
## solid is also handed to the simulator as collision boxes (see collision_boxes()).

const ROOM := Vector3(24.0, 6.0, 16.0)  # width (x), height, depth (z), metres
# Gates: 1.2 m wide, 1 m tall openings, in a loop around the hall. [position, yaw degrees]
const GATES := [
	[Vector3(0, 0, -5), 0.0], [Vector3(7, 0, -3), 60.0], [Vector3(8, 0, 4), 120.0],
	[Vector3(0, 0, 5), 180.0], [Vector3(-8, 0, 4), 240.0], [Vector3(-7, 0, -3), 300.0],
]
# Gate parts in the gate's frame: [size, position]. Two posts, top bar, bottom bar.
const GATE_PARTS := [
	[Vector3(0.08, 1.6, 0.08), Vector3(-0.64, 0.8, 0)], [Vector3(0.08, 1.6, 0.08), Vector3(0.64, 0.8, 0)],
	[Vector3(1.36, 0.08, 0.08), Vector3(0, 1.6, 0)], [Vector3(1.36, 0.08, 0.08), Vector3(0, 0.6, 0)],
]
const BLOCKS := [Vector3(3, 0.5, 1), Vector3(-3, 0.5, -1.5), Vector3(-2, 0.5, 2.5)]


static func _checker(a: Color, b: Color, cells: int = 8, size: int = 256) -> ImageTexture:
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	var c := size / cells
	for y in size:
		for x in size:
			img.set_pixel(x, y, a if ((x / c) + (y / c)) % 2 == 0 else b)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _material(tex: Texture2D, metres_per_tile: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE / metres_per_tile
	m.roughness = 0.9
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


static func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


## Inner faces of the ceiling and walls for the simulator's aero surface effects
## (ceiling and wall effect; the floor is built in). Returns [points, normals].
static func aero_planes() -> Array:
	var hx := ROOM.x / 2.0 - 0.05
	var hz := ROOM.z / 2.0 - 0.05
	var points := PackedVector3Array([
		Vector3(0, ROOM.y, 0), Vector3(0, 0, -hz), Vector3(0, 0, hz), Vector3(-hx, 0, 0), Vector3(hx, 0, 0)])
	var normals := PackedVector3Array([
		Vector3.DOWN, Vector3.BACK, Vector3.FORWARD, Vector3.RIGHT, Vector3.LEFT])
	return [points, normals]


## Solid boxes for the simulator's collisions, in world space: [centers, half extents,
## rotations]. The floor, ceiling and walls are 1 m thick slabs outside the room, so a
## hard hit cannot push through them.
static func collision_boxes() -> Array:
	var centers := PackedVector3Array()
	var halves := PackedVector3Array()
	var rotations := []
	var add := func(size: Vector3, xf: Transform3D) -> void:
		centers.push_back(xf.origin)
		halves.push_back(size / 2.0)
		rotations.push_back(xf.basis.get_rotation_quaternion())
	var hx := ROOM.x / 2.0
	var hz := ROOM.z / 2.0
	var t := 1.0
	add.call(Vector3(ROOM.x + 2 * t, t, ROOM.z + 2 * t), Transform3D(Basis(), Vector3(0, -t / 2, 0)))
	add.call(Vector3(ROOM.x + 2 * t, t, ROOM.z + 2 * t), Transform3D(Basis(), Vector3(0, ROOM.y + t / 2, 0)))
	add.call(Vector3(ROOM.x, ROOM.y, t), Transform3D(Basis(), Vector3(0, ROOM.y / 2, -hz - t / 2)))
	add.call(Vector3(ROOM.x, ROOM.y, t), Transform3D(Basis(), Vector3(0, ROOM.y / 2, hz + t / 2)))
	add.call(Vector3(t, ROOM.y, ROOM.z), Transform3D(Basis(), Vector3(-hx - t / 2, ROOM.y / 2, 0)))
	add.call(Vector3(t, ROOM.y, ROOM.z), Transform3D(Basis(), Vector3(hx + t / 2, ROOM.y / 2, 0)))
	for g in GATES:
		var gate_xf := Transform3D(Basis(Vector3.UP, deg_to_rad(g[1])), g[0])
		for part in GATE_PARTS:
			add.call(part[0], gate_xf * Transform3D(Basis(), part[1]))
	for b in BLOCKS:
		add.call(Vector3.ONE, Transform3D(Basis(), b))
	return [centers, halves, rotations]


static func build(parent: Node3D) -> void:
	var floor_mat := _material(_checker(Color(0.55, 0.55, 0.58), Color(0.42, 0.42, 0.45)), 8.0)
	var wall_mat := _material(_checker(Color(0.75, 0.73, 0.68), Color(0.68, 0.66, 0.61), 4), 4.0)
	var gate_mat := StandardMaterial3D.new()
	gate_mat.albedo_color = Color(1.0, 0.45, 0.05)
	var block_mat := _material(_checker(Color(0.2, 0.45, 0.8), Color(0.15, 0.35, 0.65), 2), 1.0)

	var hx := ROOM.x / 2.0
	var hz := ROOM.z / 2.0
	_box(parent, Vector3(ROOM.x, 0.1, ROOM.z), Vector3(0, -0.05, 0), floor_mat)
	_box(parent, Vector3(ROOM.x, 0.1, ROOM.z), Vector3(0, ROOM.y + 0.05, 0), wall_mat)
	_box(parent, Vector3(ROOM.x, ROOM.y, 0.1), Vector3(0, ROOM.y / 2, -hz), wall_mat)
	_box(parent, Vector3(ROOM.x, ROOM.y, 0.1), Vector3(0, ROOM.y / 2, hz), wall_mat)
	_box(parent, Vector3(0.1, ROOM.y, ROOM.z), Vector3(-hx, ROOM.y / 2, 0), wall_mat)
	_box(parent, Vector3(0.1, ROOM.y, ROOM.z), Vector3(hx, ROOM.y / 2, 0), wall_mat)

	# Start pad under the drone.
	var pad_mat := StandardMaterial3D.new()
	pad_mat.albedo_color = Color(0.1, 0.6, 0.2)
	_box(parent, Vector3(0.6, 0.004, 0.6), Vector3(0, 0.002, 0), pad_mat)

	for g in GATES:
		var gate := Node3D.new()
		gate.position = g[0]
		gate.rotation_degrees.y = g[1]
		parent.add_child(gate)
		for part in GATE_PARTS:
			_box(gate, part[0], part[1], gate_mat)

	for b in BLOCKS:
		_box(parent, Vector3(1, 1, 1), b, block_mat)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60, 30, 0)
	sun.light_energy = 0.8
	sun.shadow_enabled = true
	parent.add_child(sun)
	for p in [Vector3(-6, 5.5, 0), Vector3(6, 5.5, 0)]:
		var lamp := OmniLight3D.new()
		lamp.position = p
		lamp.omni_range = 14.0
		lamp.light_energy = 1.2
		parent.add_child(lamp)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.1, 0.1, 0.12)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.6, 0.65)
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	parent.add_child(we)


## A 90 mm whoop-sized box drone. Local axes: forward -Z, right +X, up +Y.
static func build_drone() -> Node3D:
	var d := Node3D.new()
	d.name = "Drone"
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.12, 0.12, 0.14)
	var duct_mat := StandardMaterial3D.new()
	duct_mat.albedo_color = Color(0.85, 0.85, 0.9)
	var nose_mat := StandardMaterial3D.new()
	nose_mat.albedo_color = Color(0.9, 0.1, 0.1)
	_box(d, Vector3(0.035, 0.022, 0.05), Vector3.ZERO, body_mat)
	_box(d, Vector3(0.02, 0.012, 0.01), Vector3(0, 0.004, -0.028), nose_mat)
	for p in [Vector3(0.032, 0, 0.032), Vector3(0.032, 0, -0.032), Vector3(-0.032, 0, 0.032), Vector3(-0.032, 0, -0.032)]:
		var duct := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.026
		cyl.bottom_radius = 0.026
		cyl.height = 0.018
		duct.mesh = cyl
		duct.material_override = duct_mat
		duct.position = p
		d.add_child(duct)
	# Render layer 2: seen by the chase camera, hidden from the drone's own FPV camera.
	for c in d.get_children():
		(c as VisualInstance3D).layers = 2
	return d
