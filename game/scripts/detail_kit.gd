class_name DetailKit
extends RefCounted
## Builds detailed map visuals: rounded furniture shapes, cylinders and spheres with
## physically based materials, plus the map's lights and environment. The same calls also
## record the collision boxes (each shape's bounding box), so what you see is what you hit.
##
## Three modes:
##  - collect: `parent` is null; only `boxes` is filled (World.get_map, headless tests).
##  - live:    nodes under `parent`, lights real time with shadows. Used when a map has no
##             baked scene yet.
##  - bake:    nodes for the lightmap bake (addons/map_baker): every mesh has lightmap UVs,
##             lights are static (baked, no real-time cost), textures come from files.

enum Mode { COLLECT, LIVE, BAKE }

var mode := Mode.COLLECT
var parent: Node3D
## Collision boxes in World's map format: [size, Transform3D, material key, solid].
var boxes: Array = []
var rng := RandomNumberGenerator.new()
var _mats := {}
var _meshes := {}

const TEXTURE_DIR := "res://maps/textures/"

## Material palette: [colour, texture key, metres per texture tile, roughness, emission].
## Texture keys name res://maps/textures/<key>.res (albedo) and <key>_n.res (normal map),
## made by the baker; without them a material is its plain colour.
const PALETTE := {
	"floor": [Color.WHITE, "planks", 1.28, 0.5, 0.0],
	"wall": [Color(0.88, 0.86, 0.82), "plaster", 2.5, 0.95, 0.0],
	"wall_accent": [Color(0.45, 0.52, 0.5), "plaster", 2.5, 0.95, 0.0],
	"ceiling": [Color(0.93, 0.93, 0.92), "", 1.0, 0.95, 0.0],
	"trim": [Color(0.94, 0.94, 0.92), "", 1.0, 0.4, 0.0],
	"sofa": [Color(0.42, 0.44, 0.46), "fabric", 0.08, 1.0, 0.0],
	"pillow": [Color(0.62, 0.28, 0.3), "fabric", 0.08, 1.0, 0.0],
	"pillow2": [Color(0.85, 0.8, 0.72), "fabric", 0.08, 1.0, 0.0],
	"oak": [Color(0.72, 0.54, 0.36), "grain", 0.6, 0.55, 0.0],
	"walnut": [Color(0.36, 0.24, 0.16), "grain", 0.6, 0.5, 0.0],
	"black": [Color(0.05, 0.05, 0.055), "", 1.0, 0.45, 0.0],
	"metal": [Color(0.6, 0.6, 0.62), "", 1.0, 0.3, 0.0],
	"screen": [Color(0.015, 0.018, 0.025), "", 1.0, 0.08, 0.0],
	"shade": [Color(0.95, 0.9, 0.8), "fabric", 0.08, 1.0, 0.8],
	"shade_metal": [Color(0.2, 0.35, 0.32), "", 1.0, 0.4, 0.0],
	"bulb": [Color(1.0, 0.9, 0.7), "", 1.0, 0.5, 6.0],
	"pot": [Color(0.68, 0.38, 0.28), "plaster", 0.3, 0.9, 0.0],
	"soil": [Color(0.18, 0.13, 0.1), "", 1.0, 1.0, 0.0],
	"leaf": [Color(0.18, 0.36, 0.16), "", 1.0, 0.7, 0.0],
	"leaf2": [Color(0.13, 0.28, 0.12), "", 1.0, 0.7, 0.0],
	"rug": [Color(0.78, 0.74, 0.66), "wool", 0.3, 1.0, 0.0],
	"rug_border": [Color(0.35, 0.3, 0.26), "wool", 0.3, 1.0, 0.0],
	"ceramic": [Color(0.92, 0.91, 0.88), "", 1.0, 0.2, 0.0],
	"curtain": [Color(0.88, 0.85, 0.78), "fabric", 0.08, 1.0, 0.0],
	"sky": [Color(0.75, 0.86, 1.0), "", 1.0, 1.0, 1.6],
	"tree": [Color(0.3, 0.45, 0.28), "", 1.0, 1.0, 0.9],
	"art1": [Color(0.75, 0.42, 0.3), "", 1.0, 0.9, 0.0],
	"art2": [Color(0.25, 0.35, 0.45), "", 1.0, 0.9, 0.0],
	"art3": [Color(0.85, 0.75, 0.55), "", 1.0, 0.9, 0.0],
	"fruit": [Color(0.85, 0.45, 0.12), "", 1.0, 0.5, 0.0],
	"fruit2": [Color(0.6, 0.1, 0.1), "", 1.0, 0.4, 0.0],
}


func _init(p_parent: Node3D = null, p_mode := Mode.COLLECT, seed_ := 7) -> void:
	parent = p_parent
	mode = p_mode if p_parent else Mode.COLLECT
	rng.seed = seed_


# ---------------------------------------------------------------- shapes

## A box with rounded edges (radius r). `solid` adds its bounding box to the collisions.
func rbox(size: Vector3, pos: Vector3, key: String, r := 0.02, rot := Vector3.ZERO, solid := true,
		col = null) -> MeshInstance3D:
	var xf := xform(pos, rot)
	_collide(size, xf, key, solid)
	if not parent:
		return null
	return _inst(rbox_mesh(size, r), xf, mat(key, col))


## A plain box (walls, floor slabs).
func box(size: Vector3, pos: Vector3, key: String, rot := Vector3.ZERO, solid := true) -> MeshInstance3D:
	var xf := xform(pos, rot)
	_collide(size, xf, key, solid)
	if not parent:
		return null
	var bm := BoxMesh.new()
	bm.size = size
	return _inst(bm, xf, mat(key))


## A cylinder or cone (rt top radius, rb bottom radius). Open ones (caps false) are
## lamp shades, drawn from both sides.
func cyl(rt: float, rb: float, h: float, pos: Vector3, key: String, rot := Vector3.ZERO,
		solid := true, caps := true) -> MeshInstance3D:
	var xf := xform(pos, rot)
	var r := maxf(rt, rb)
	_collide(Vector3(2 * r, h, 2 * r), xf, key, solid)
	if not parent:
		return null
	var c := CylinderMesh.new()
	c.top_radius = rt
	c.bottom_radius = rb
	c.height = h
	c.radial_segments = 32 if r > 0.03 else 12
	c.rings = 1
	c.cap_top = caps
	c.cap_bottom = caps
	return _inst(c, xf, mat(key, null, not caps))


## A sphere stretched by `scl` (leaves, cushions, fruit).
func ball(rad: float, pos: Vector3, key: String, scl := Vector3.ONE, rot := Vector3.ZERO,
		solid := false) -> MeshInstance3D:
	var xf := xform(pos, rot)
	xf.basis = xf.basis.scaled_local(scl)
	_collide(Vector3.ONE * 2.0 * rad * Vector3(scl), xform(pos, rot), key, solid)
	if not parent:
		return null
	var s := SphereMesh.new()
	s.radius = rad
	s.height = rad * 2
	s.radial_segments = 24 if rad > 0.05 else 12
	s.rings = 12 if rad > 0.05 else 6
	return _inst(s, xf, mat(key))


## Mesh with an explicit transform (chairs built in their own frame).
func shape_at(size: Vector3, xf: Transform3D, key: String, r := 0.02, solid := true) -> void:
	_collide(size, xf, key, solid)
	if parent:
		_inst(rbox_mesh(size, r), xf, mat(key))


func cyl_at(rt: float, rb: float, h: float, xf: Transform3D, key: String, solid := true) -> void:
	var r := maxf(rt, rb)
	_collide(Vector3(2 * r, h, 2 * r), xf, key, solid)
	if not parent:
		return
	var c := CylinderMesh.new()
	c.top_radius = rt
	c.bottom_radius = rb
	c.height = h
	c.radial_segments = 12
	c.rings = 1
	_inst(c, xf, mat(key))


## Only a collision box, nothing drawn (a whole shelf of books, say).
func solid_only(size: Vector3, pos: Vector3, rot := Vector3.ZERO) -> void:
	_collide(size, xform(pos, rot), "block", true)


static func xform(pos: Vector3, rot_deg: Vector3) -> Transform3D:
	return Transform3D(Basis.from_euler(rot_deg * (PI / 180.0)), pos)


func _collide(size: Vector3, xf: Transform3D, key: String, solid: bool) -> void:
	if solid:
		# Collision boxes are unscaled: take the scale out into the size.
		var s := xf.basis.get_scale()
		boxes.append([size * s, Transform3D(xf.basis.orthonormalized(), xf.origin), key, true])


func _inst(mesh: Mesh, xf: Transform3D, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	mi.transform = xf
	if mode == Mode.BAKE and mesh is PrimitiveMesh:
		(mesh as PrimitiveMesh).add_uv2 = true
	parent.add_child(mi)
	return mi


## Small things (books, fruit, leaves) skip the lightmap and take their light from the
## baked light probes instead: it keeps the bake small and fast.
func dynamic_gi(mi: MeshInstance3D) -> void:
	if mi:
		mi.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC


## A box with rounded edges and corners. Normals are smooth round the edges.
func rbox_mesh(size: Vector3, r: float, seg := 3) -> ArrayMesh:
	var key := "%s|%f" % [size, r]
	if _meshes.has(key):
		return _meshes[key]
	var h := size / 2.0
	r = minf(r, minf(h.x, minf(h.y, h.z)) * 0.999)
	if r < 0.004:
		seg = 1
	var e := h - Vector3(r, r, r)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var faces := [[Vector3.RIGHT, Vector3.UP, Vector3.BACK], [Vector3.LEFT, Vector3.UP, Vector3.BACK],
		[Vector3.UP, Vector3.RIGHT, Vector3.BACK], [Vector3.DOWN, Vector3.RIGHT, Vector3.BACK],
		[Vector3.BACK, Vector3.RIGHT, Vector3.UP], [Vector3.FORWARD, Vector3.RIGHT, Vector3.UP]]
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var us := _axis_samples(absf(e.dot(u)), r, seg)
		var vs := _axis_samples(absf(e.dot(v)), r, seg)
		var grid := []
		for a in us:
			var row := []
			for b in vs:
				var q: Vector3 = n * absf(h.dot(n)) + u * a + v * b
				var cl := q.clamp(-e, e)
				var d := (q - cl).normalized()
				row.append([cl + d * r, d])
			grid.append(row)
		for i in us.size() - 1:
			for j in vs.size() - 1:
				var quad := [grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1]]
				for tri in [[0, 1, 2], [0, 2, 3]]:
					var a0: Array = quad[tri[0]]
					var a1: Array = quad[tri[1]]
					var a2: Array = quad[tri[2]]
					var gn: Vector3 = (a1[0] - a0[0]).cross(a2[0] - a0[0])
					if gn.length_squared() < 1e-14:
						continue
					if gn.dot(n) > 0.0:  # Godot draws clockwise triangles as front faces
						var t := a1
						a1 = a2
						a2 = t
					for vv in [a0, a1, a2]:
						verts.append(vv[0])
						norms.append(vv[1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_meshes[key] = m
	return m


static func _axis_samples(e: float, r: float, seg: int) -> Array:
	var out := []
	for i in seg:
		out.append(-e - r * tan(deg_to_rad(45.0 * (1.0 - float(i) / seg))))
	out.append(-e)
	out.append(e)
	for i in range(seg - 1, -1, -1):
		out.append(e + r * tan(deg_to_rad(45.0 * (1.0 - float(i) / seg))))
	return out


# ---------------------------------------------------------------- materials

func mat(key: String, col = null, two_sided := false) -> Material:
	var ck := "%s|%s|%s" % [key, col, two_sided]
	if _mats.has(ck):
		return _mats[ck]
	var p: Array = PALETTE.get(key, [Color.MAGENTA, "", 1.0, 1.0, 0.0])
	var s := StandardMaterial3D.new()
	s.albedo_color = col if col != null else p[0]
	s.roughness = p[3]
	var tk: String = p[1]
	if tk != "" and mode != Mode.COLLECT:
		var alb := _texture(tk)
		if alb:
			s.albedo_texture = alb
			var nrm := _texture(tk + "_n")
			if nrm:
				s.normal_enabled = true
				s.normal_texture = nrm
				s.normal_scale = 0.2 if tk == "plaster" else 1.0
			var rough := _texture(tk + "_r")
			if rough:
				s.roughness_texture = rough
				s.roughness = 1.0
			s.uv1_triplanar = true
			s.uv1_world_triplanar = true
			s.uv1_scale = Vector3.ONE / float(p[2])
			s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if key == "metal":
		s.metallic = 0.9
	if p[4] > 0.0:
		s.emission_enabled = true
		s.emission = s.albedo_color
		s.emission_energy_multiplier = p[4]
	if two_sided:
		s.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats[ck] = s
	return s


func _texture(name: String) -> Texture2D:
	var path := TEXTURE_DIR + name + ".res"
	if ResourceLoader.exists(path):
		return load(path)
	return null


# ---------------------------------------------------------------- lights and air

## A warm lamp (omni light). In bake mode its light goes into the lightmap and costs
## nothing at run time.
func lamp(pos: Vector3, energy: float, range_m: float, color := Color(1.0, 0.78, 0.55)) -> void:
	if not parent:
		return
	var o := OmniLight3D.new()
	o.position = pos
	o.light_color = color
	o.light_energy = energy
	o.omni_range = range_m
	o.light_size = 0.15
	_light_mode(o)
	parent.add_child(o)


## Sunlight from `from` towards `to`.
func sun(from: Vector3, to: Vector3, energy: float) -> void:
	if not parent:
		return
	var d := DirectionalLight3D.new()
	parent.add_child(d)
	d.look_at_from_position(from, to, Vector3.UP)
	d.light_color = Color(1.0, 0.92, 0.8)
	d.light_energy = energy
	d.light_angular_distance = 0.8
	d.directional_shadow_max_distance = 15.0
	_light_mode(d)


func _light_mode(l: Light3D) -> void:
	if mode == Mode.BAKE:
		l.light_bake_mode = Light3D.BAKE_STATIC
		l.shadow_enabled = true  # the bake uses it; static lights add no real-time cost
	else:
		l.light_bake_mode = Light3D.BAKE_DYNAMIC
		l.shadow_enabled = true


## Indoor environment: filmic tone mapping, contact shadows (SSAO), a little glow.
func environment(ambient: float) -> void:
	if not parent:
		return
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.75, 0.86, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.9, 0.92, 1.0)
	# Baked: the lightmap carries the bounce light, so ambient stays low.
	env.ambient_light_energy = 0.05 if mode == Mode.BAKE else ambient
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.45
	env.ssao_enabled = true
	env.ssao_radius = 0.6
	env.ssao_intensity = 1.2
	env.glow_enabled = true
	env.glow_intensity = 0.4
	env.glow_bloom = 0.05
	var we := WorldEnvironment.new()
	we.name = "Environment"
	we.environment = env
	parent.add_child(we)
	var probe := ReflectionProbe.new()
	probe.name = "Reflections"
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.box_projection = true
	probe.interior = true
	parent.add_child(probe)
	reflection_probe = probe


var reflection_probe: ReflectionProbe
