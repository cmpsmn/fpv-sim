class_name World
extends RefCounted
## Indoor maps. Each map is data: an interior (floor, walls, ceiling), a list of boxes and
## its lights. The same boxes are drawn and handed to the simulator for collisions, and the
## room's ceiling and walls become aero surfaces (ceiling and wall effect), so what you see
## is what you hit.
##
## Godot axes: x right, y up, -z forward. The drone spawns at the origin, facing -z.

const MAPS := ["hall", "living_room", "warehouse"]
const TITLES := {"hall": "Sports hall", "living_room": "Living room", "warehouse": "Warehouse"}
const WALL := 1.0  # collision thickness of floor, walls and ceiling, outside the room


## The map definition: {room: Vector3, boxes: [[size, Transform3D, material, solid]],
## lights: [[kind, position, energy, range]], ambient: float, pad: bool, floor, wall, ceiling}.
static func get_map(map_name: String) -> Dictionary:
	match map_name:
		"living_room":
			return _living_room()
		"warehouse":
			return _warehouse()
		_:
			return _hall()


static func title(map_name: String) -> String:
	return TITLES.get(map_name, map_name)


# ---------------------------------------------------------------- maps

static func _at(pos: Vector3, yaw_deg: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(yaw_deg)), pos)


static func _hall() -> Dictionary:
	var boxes: Array = []
	# Gates: 1.2 m wide, 1 m tall openings in a loop. Two posts, top bar, bottom bar.
	var gates := [
		[Vector3(0, 0, -5), 0.0], [Vector3(7, 0, -3), 60.0], [Vector3(8, 0, 4), 120.0],
		[Vector3(0, 0, 5), 180.0], [Vector3(-8, 0, 4), 240.0], [Vector3(-7, 0, -3), 300.0],
	]
	for g in gates:
		var gx := _at(g[0], g[1])
		boxes.append([Vector3(0.08, 1.6, 0.08), gx * _at(Vector3(-0.64, 0.8, 0)), "gate", true])
		boxes.append([Vector3(0.08, 1.6, 0.08), gx * _at(Vector3(0.64, 0.8, 0)), "gate", true])
		boxes.append([Vector3(1.36, 0.08, 0.08), gx * _at(Vector3(0, 1.6, 0)), "gate", true])
		boxes.append([Vector3(1.36, 0.08, 0.08), gx * _at(Vector3(0, 0.6, 0)), "gate", true])
	for b in [Vector3(3, 0.5, 1), Vector3(-3, 0.5, -1.5), Vector3(-2, 0.5, 2.5)]:
		boxes.append([Vector3.ONE, _at(b), "block", true])
	return {
		"room": Vector3(24.0, 6.0, 16.0), "boxes": boxes, "pad": true,
		"floor": "hall_floor", "wall": "hall_wall", "ceiling": "hall_wall",
		"lights": [["sun", Vector3(-60, 30, 0), 0.8, 0.0],
			["omni", Vector3(-6, 5.5, 0), 1.2, 14.0], ["omni", Vector3(6, 5.5, 0), 1.2, 14.0]],
		"ambient": 0.6,
	}


static func _living_room() -> Dictionary:
	var b: Array = []
	# Sofa against the back wall (+z), facing the TV.
	b.append([Vector3(2.2, 0.42, 0.9), _at(Vector3(0, 0.21, 1.95)), "sofa", true])
	b.append([Vector3(2.2, 0.45, 0.2), _at(Vector3(0, 0.645, 2.3)), "sofa", true])
	b.append([Vector3(0.2, 0.62, 0.9), _at(Vector3(-1.2, 0.31, 1.95)), "sofa", true])
	b.append([Vector3(0.2, 0.62, 0.9), _at(Vector3(1.2, 0.31, 1.95)), "sofa", true])
	# Coffee table.
	b.append([Vector3(1.1, 0.04, 0.55), _at(Vector3(0, 0.42, 0.9)), "wood", true])
	for x in [-0.5, 0.5]:
		for z in [0.68, 1.12]:
			b.append([Vector3(0.04, 0.4, 0.04), _at(Vector3(x, 0.2, z)), "wood", true])
	# TV on a low stand at the front wall (-z).
	b.append([Vector3(1.8, 0.5, 0.4), _at(Vector3(0, 0.25, -2.3)), "wood", true])
	b.append([Vector3(1.4, 0.8, 0.05), _at(Vector3(0, 0.95, -2.45)), "screen", true])
	# Dining table with four chairs, front left.
	var dt := Vector3(-1.7, 0, -1.0)
	b.append([Vector3(1.4, 0.04, 0.8), _at(dt + Vector3(0, 0.74, 0)), "wood", true])
	for x in [-0.64, 0.64]:
		for z in [-0.34, 0.34]:
			b.append([Vector3(0.05, 0.72, 0.05), _at(dt + Vector3(x, 0.36, z)), "wood", true])
	for c in [[Vector3(-0.35, 0, -0.65), 0.0], [Vector3(0.35, 0, -0.65), 0.0],
			[Vector3(-0.35, 0, 0.65), 180.0], [Vector3(0.35, 0, 0.65), 180.0]]:
		var cx := _at(dt + c[0], c[1])
		b.append([Vector3(0.42, 0.04, 0.42), cx * _at(Vector3(0, 0.45, 0)), "chair", true])
		b.append([Vector3(0.42, 0.45, 0.04), cx * _at(Vector3(0, 0.7, -0.19)), "chair", true])
		for lx in [-0.18, 0.18]:
			for lz in [-0.18, 0.18]:
				b.append([Vector3(0.03, 0.43, 0.03), cx * _at(Vector3(lx, 0.215, lz)), "chair", true])
	# Pendant lamp over the table: a cord and a shade to dodge.
	b.append([Vector3(0.01, 0.6, 0.01), _at(dt + Vector3(0, 2.3, 0)), "dark", true])
	b.append([Vector3(0.4, 0.18, 0.4), _at(dt + Vector3(0, 1.91, 0)), "lampshade", true])
	# Bookshelf on the left wall, floor lamp and a plant on the right.
	b.append([Vector3(0.35, 1.9, 1.0), _at(Vector3(-2.82, 0.95, 1.3)), "wood_dark", true])
	b.append([Vector3(0.03, 1.55, 0.03), _at(Vector3(2.55, 0.775, 2.2)), "dark", true])
	b.append([Vector3(0.38, 0.28, 0.38), _at(Vector3(2.55, 1.66, 2.2)), "lampshade", true])
	b.append([Vector3(0.35, 0.4, 0.35), _at(Vector3(2.6, 0.2, -2.1)), "pot", true])
	b.append([Vector3(0.6, 0.7, 0.6), _at(Vector3(2.6, 0.75, -2.1)), "plant", true])
	# Rug and a window (visual only).
	b.append([Vector3(2.6, 0.006, 1.8), _at(Vector3(0, 0.003, 0.7)), "rug", false])
	b.append([Vector3(0.02, 1.2, 1.6), _at(Vector3(2.99, 1.45, 0.2)), "window", false])
	return {
		"room": Vector3(6.0, 2.6, 5.0), "boxes": b, "pad": false,
		"floor": "parquet", "wall": "plaster", "ceiling": "white",
		"lights": [["omni", Vector3(0, 2.45, 0.5), 0.55, 6.0], ["omni", Vector3(2.55, 1.5, 2.2), 0.35, 3.0],
			["omni", dt + Vector3(0, 1.75, 0), 0.4, 3.5]],
		"ambient": 0.3,
	}


static func _warehouse() -> Dictionary:
	var b: Array = []
	var hx := 7.0
	var hz := 11.0
	# Concrete pillars.
	for x in [-3.5, 3.5]:
		for z in [-7.0, 0.0, 7.0]:
			b.append([Vector3(0.4, 5.0, 0.4), _at(Vector3(x, 2.5, z)), "concrete", true])
	# Pallet racks along both side walls: uprights, two shelf levels, loads.
	for side in [-1.0, 1.0]:
		var x: float = side * (hx - 0.6)
		for i in 9:
			var z := -9.0 + i * 2.25
			for dx in [-0.45, 0.45]:
				b.append([Vector3(0.08, 3.4, 0.08), _at(Vector3(x + dx, 1.7, z)), "rack", true])
		for y in [1.4, 2.9]:
			b.append([Vector3(1.0, 0.06, 18.1), _at(Vector3(x, y, 0)), "rack", true])
		for i in 8:
			var z := -7.9 + i * 2.25
			if (i + int(side)) % 3 != 0:
				b.append([Vector3(0.9, 0.9, 1.0), _at(Vector3(x, 0.45, z)), "crate", true])
			if (i * 2 + int(side)) % 3 != 1:
				b.append([Vector3(0.9, 0.8, 1.0), _at(Vector3(x, 1.83, z)), "crate", true])
	# A parked van and stacks of pallets.
	b.append([Vector3(1.9, 1.0, 4.6), _at(Vector3(0.5, 0.7, -8.0)), "van", true])
	b.append([Vector3(1.9, 0.8, 3.0), _at(Vector3(0.5, 1.6, -8.6)), "van", true])
	for s in [[Vector3(-1.5, 0, 4.0), 6], [Vector3(1.8, 0, 6.5), 3], [Vector3(-0.8, 0, -3.5), 2]]:
		for k in s[1]:
			b.append([Vector3(1.2, 0.14, 1.0), _at(s[0] + Vector3(0, 0.07 + 0.15 * k, 0)), "pallet", true])
	# Two gates hanging from the roof beams, and the beams themselves.
	for z in [-5.0, 5.0]:
		b.append([Vector3(2 * hx, 0.3, 0.2), _at(Vector3(0, 4.6, z)), "rack", true])
		b.append([Vector3(0.05, 1.4, 0.05), _at(Vector3(-0.75, 3.75, z)), "dark", true])
		b.append([Vector3(0.05, 1.4, 0.05), _at(Vector3(0.75, 3.75, z)), "dark", true])
		b.append([Vector3(1.6, 0.1, 0.1), _at(Vector3(0, 3.0, z)), "gate", true])
	return {
		"room": Vector3(2 * hx, 5.0, 2 * hz), "boxes": b, "pad": false,
		"floor": "concrete_floor", "wall": "block_wall", "ceiling": "dark",
		"lights": [["omni", Vector3(-3, 4.6, -6), 1.1, 11.0], ["omni", Vector3(3, 4.6, -6), 1.1, 11.0],
			["omni", Vector3(-3, 4.6, 6), 1.1, 11.0], ["omni", Vector3(3, 4.6, 6), 1.1, 11.0]],
		"ambient": 0.35,
	}


# ---------------------------------------------------------------- simulator data

## Solid boxes for the simulator, in world space: [centers, half extents, rotations].
## Floor, walls and ceiling are WALL thick slabs outside the room, so a hard hit cannot
## push through them.
static func collision_boxes(map: Dictionary) -> Array:
	var centers := PackedVector3Array()
	var halves := PackedVector3Array()
	var rotations := []
	var room: Vector3 = map.room
	var hx := room.x / 2.0
	var hz := room.z / 2.0
	var t := WALL
	var shell := [
		[Vector3(room.x + 2 * t, t, room.z + 2 * t), Vector3(0, -t / 2, 0)],
		[Vector3(room.x + 2 * t, t, room.z + 2 * t), Vector3(0, room.y + t / 2, 0)],
		[Vector3(room.x, room.y, t), Vector3(0, room.y / 2, -hz - t / 2)],
		[Vector3(room.x, room.y, t), Vector3(0, room.y / 2, hz + t / 2)],
		[Vector3(t, room.y, room.z), Vector3(-hx - t / 2, room.y / 2, 0)],
		[Vector3(t, room.y, room.z), Vector3(hx + t / 2, room.y / 2, 0)],
	]
	for s in shell:
		centers.push_back(s[1])
		halves.push_back(s[0] / 2.0)
		rotations.push_back(Quaternion.IDENTITY)
	for box in map.boxes:
		if not box[3]:
			continue
		var xf: Transform3D = box[1]
		centers.push_back(xf.origin)
		halves.push_back(box[0] / 2.0)
		rotations.push_back(xf.basis.get_rotation_quaternion())
	return [centers, halves, rotations]


## Inner faces of the ceiling and walls for the aero surface effects (the floor is built
## in). Returns [points, normals].
static func aero_planes(map: Dictionary) -> Array:
	var room: Vector3 = map.room
	var hx := room.x / 2.0
	var hz := room.z / 2.0
	var points := PackedVector3Array([
		Vector3(0, room.y, 0), Vector3(0, 0, -hz), Vector3(0, 0, hz), Vector3(-hx, 0, 0), Vector3(hx, 0, 0)])
	var normals := PackedVector3Array([
		Vector3.DOWN, Vector3.BACK, Vector3.FORWARD, Vector3.RIGHT, Vector3.LEFT])
	return [points, normals]


# ---------------------------------------------------------------- visuals

static func _checker(a: Color, b: Color, cells: int = 8, size: int = 256) -> ImageTexture:
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	var c := size / cells
	for y in size:
		for x in size:
			img.set_pixel(x, y, a if ((x / c) + (y / c)) % 2 == 0 else b)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Parquet-like stripes: long boards in two alternating tones.
static func _boards(a: Color, b: Color, size: int = 256) -> ImageTexture:
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var board := (y / 32 + (x / 128) * 3) % 4
			var shade := [a, b, a.lerp(b, 0.5), b.lerp(Color.BLACK, 0.08)][board] as Color
			img.set_pixel(x, y, shade.darkened(0.25) if y % 32 == 0 or (x % 128 == 0) else shade)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _textured(tex: Texture2D, metres_per_tile: float, rough: float = 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE / metres_per_tile
	m.roughness = rough
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


static func _plain(c: Color, rough: float = 0.8, emission: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = emission
	return m


static func _material(key: String, cache: Dictionary) -> Material:
	if cache.has(key):
		return cache[key]
	var m: Material
	match key:
		"hall_floor": m = _textured(_checker(Color(0.55, 0.55, 0.58), Color(0.42, 0.42, 0.45)), 8.0)
		"hall_wall": m = _textured(_checker(Color(0.75, 0.73, 0.68), Color(0.68, 0.66, 0.61), 4), 4.0)
		"gate": m = _plain(Color(1.0, 0.45, 0.05), 0.6)
		"block": m = _textured(_checker(Color(0.2, 0.45, 0.8), Color(0.15, 0.35, 0.65), 2), 1.0)
		"pad": m = _plain(Color(0.1, 0.6, 0.2))
		"parquet": m = _textured(_boards(Color(0.62, 0.45, 0.3), Color(0.55, 0.38, 0.24)), 1.6, 0.6)
		"plaster": m = _plain(Color(0.86, 0.83, 0.78), 0.95)
		"white": m = _plain(Color(0.93, 0.93, 0.92), 0.95)
		"sofa": m = _plain(Color(0.25, 0.32, 0.42), 1.0)
		"wood": m = _plain(Color(0.55, 0.38, 0.22), 0.6)
		"wood_dark": m = _plain(Color(0.32, 0.22, 0.14), 0.6)
		"chair": m = _plain(Color(0.2, 0.2, 0.2), 0.7)
		"screen": m = _plain(Color(0.05, 0.05, 0.07), 0.2)
		"dark": m = _plain(Color(0.08, 0.08, 0.08), 0.7)
		"lampshade": m = _plain(Color(0.95, 0.88, 0.7), 0.9, 0.4)
		"pot": m = _plain(Color(0.7, 0.4, 0.3), 0.8)
		"plant": m = _plain(Color(0.2, 0.45, 0.2), 1.0)
		"rug": m = _textured(_checker(Color(0.6, 0.2, 0.2), Color(0.5, 0.15, 0.15), 4), 1.0)
		"window": m = _plain(Color(0.75, 0.85, 1.0), 0.3, 1.5)
		"concrete": m = _plain(Color(0.6, 0.6, 0.58), 0.95)
		"concrete_floor": m = _textured(_checker(Color(0.5, 0.5, 0.48), Color(0.46, 0.46, 0.44), 4), 4.0)
		"block_wall": m = _textured(_checker(Color(0.7, 0.7, 0.68), Color(0.64, 0.64, 0.62), 8), 3.2)
		"rack": m = _plain(Color(0.15, 0.3, 0.7), 0.5)
		"crate": m = _textured(_checker(Color(0.7, 0.55, 0.35), Color(0.62, 0.48, 0.3), 2), 0.9)
		"van": m = _plain(Color(0.85, 0.85, 0.88), 0.3)
		"pallet": m = _plain(Color(0.6, 0.48, 0.32), 0.9)
		_: m = _plain(Color.MAGENTA)
	cache[key] = m
	return m


static func _box(parent: Node3D, size: Vector3, xf: Transform3D, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = xf
	parent.add_child(mi)
	return mi


## Builds the map's room, furniture, lights and environment under `parent`.
static func build(parent: Node3D, map: Dictionary) -> void:
	var cache := {}
	var room: Vector3 = map.room
	var hx := room.x / 2.0
	var hz := room.z / 2.0
	var wall := _material(map.wall, cache)
	_box(parent, Vector3(room.x, 0.1, room.z), _at(Vector3(0, -0.05, 0)), _material(map.floor, cache))
	_box(parent, Vector3(room.x, 0.1, room.z), _at(Vector3(0, room.y + 0.05, 0)), _material(map.ceiling, cache))
	_box(parent, Vector3(room.x, room.y, 0.1), _at(Vector3(0, room.y / 2, -hz - 0.05)), wall)
	_box(parent, Vector3(room.x, room.y, 0.1), _at(Vector3(0, room.y / 2, hz + 0.05)), wall)
	_box(parent, Vector3(0.1, room.y, room.z), _at(Vector3(-hx - 0.05, room.y / 2, 0)), wall)
	_box(parent, Vector3(0.1, room.y, room.z), _at(Vector3(hx + 0.05, room.y / 2, 0)), wall)
	if map.get("pad", false):
		_box(parent, Vector3(0.6, 0.004, 0.6), _at(Vector3(0, 0.002, 0)), _material("pad", cache))
	for box in map.boxes:
		_box(parent, box[0], box[1], _material(box[2], cache))

	for l in map.lights:
		if l[0] == "sun":
			var sun := DirectionalLight3D.new()
			sun.rotation_degrees = l[1]
			sun.light_energy = l[2]
			sun.shadow_enabled = true
			parent.add_child(sun)
		else:
			var lamp := OmniLight3D.new()
			lamp.position = l[1]
			lamp.light_energy = l[2]
			lamp.omni_range = l[3]
			lamp.shadow_enabled = true
			parent.add_child(lamp)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.1, 0.1, 0.12)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.6, 0.65)
	env.ambient_light_energy = map.get("ambient", 0.5)
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	parent.add_child(we)


static func build_drone() -> Node3D:
	var d := Node3D.new()
	d.name = "Drone"
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.12, 0.12, 0.14)
	var duct_mat := StandardMaterial3D.new()
	duct_mat.albedo_color = Color(0.85, 0.85, 0.9)
	var nose_mat := StandardMaterial3D.new()
	nose_mat.albedo_color = Color(0.9, 0.1, 0.1)
	_box(d, Vector3(0.035, 0.022, 0.05), _at(Vector3.ZERO), body_mat)
	_box(d, Vector3(0.02, 0.012, 0.01), _at(Vector3(0, 0.004, -0.028)), nose_mat)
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
