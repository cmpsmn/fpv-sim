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
## Local frame: every shape and light below is placed relative to it (furniture pieces
## set it to their own position and heading).
var frame := Transform3D.IDENTITY
## Collision boxes in World's map format: [size, Transform3D, material key, solid, kind,
## radii, hull points]. Kind 0 box, 1 cylinder or cone, 2 sphere, 3 convex hull (points
## relative to the box centre, world axes).
var boxes: Array = []
var rng := RandomNumberGenerator.new()
## Furniture pieces use the CC0 models (tools/models) where they're built. Maps switch it
## on one by one, as their layouts are checked against the models' sizes.
var models := false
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
	# Kitchen, bath, bedroom, office.
	"lacquer": [Color(0.93, 0.93, 0.91), "", 1.0, 0.25, 0.0],
	"lacquer_dark": [Color(0.16, 0.2, 0.22), "", 1.0, 0.3, 0.0],
	"steel": [Color(0.75, 0.75, 0.76), "", 1.0, 0.25, 0.0],
	"marble": [Color(0.95, 0.94, 0.92), "marble", 1.2, 0.15, 0.0],
	"marble_dark": [Color(0.22, 0.22, 0.23), "marble", 1.2, 0.15, 0.0],
	"tile": [Color(0.95, 0.95, 0.94), "tiles", 0.6, 0.2, 0.0],
	"tile_floor": [Color(0.62, 0.62, 0.6), "tiles", 1.2, 0.35, 0.0],
	"bedding": [Color(0.95, 0.94, 0.92), "fabric", 0.08, 1.0, 0.0],
	"blanket": [Color(0.55, 0.6, 0.52), "fabric", 0.08, 1.0, 0.0],
	"leather": [Color(0.55, 0.3, 0.16), "", 1.0, 0.45, 0.0],
	"velvet": [Color(0.18, 0.32, 0.28), "fabric", 0.08, 1.0, 0.0],
	"gold": [Color(0.85, 0.68, 0.35), "", 1.0, 0.3, 0.0],
	"glass": [Color(0.75, 0.85, 0.9), "", 1.0, 0.05, 0.0],
	"mirror": [Color(0.9, 0.92, 0.94), "", 1.0, 0.02, 0.0],
	"water_clear": [Color(0.2, 0.55, 0.7), "", 1.0, 0.05, 0.0],
	# Outdoors.
	"grass": [Color(0.42, 0.6, 0.3), "grass", 3.0, 1.0, 0.0],
	"gravel": [Color(0.78, 0.72, 0.62), "wool", 1.0, 1.0, 0.0],
	"stone": [Color(0.72, 0.7, 0.66), "plaster", 1.5, 0.9, 0.0],
	"paving": [Color(0.75, 0.73, 0.7), "tiles", 1.6, 0.85, 0.0],
	"deck": [Color(0.85, 0.75, 0.68), "planks", 1.6, 0.7, 0.0],
	"pool_tile": [Color(0.45, 0.75, 0.85), "tiles", 0.5, 0.3, 0.0],
	"water": [Color(0.12, 0.3, 0.36), "", 1.0, 0.05, 0.0],
	"bark": [Color(0.3, 0.22, 0.16), "grain", 0.5, 1.0, 0.0],
	"foliage": [Color(0.2, 0.38, 0.16), "leafy", 1.2, 0.9, 0.0],
	"foliage_light": [Color(0.3, 0.48, 0.2), "leafy", 1.2, 0.9, 0.0],
	"hedge": [Color(0.16, 0.32, 0.13), "leafy", 0.8, 1.0, 0.0],
	"asphalt": [Color(0.28, 0.28, 0.29), "asphalt", 3.0, 0.9, 0.0],
	"cobble": [Color(0.55, 0.53, 0.5), "cobble", 1.0, 0.85, 0.0],
	"concrete": [Color(0.66, 0.65, 0.62), "plaster", 2.0, 0.9, 0.0],
	"facade_cream": [Color(0.93, 0.87, 0.74), "plaster", 3.0, 0.9, 0.0],
	"facade_ochre": [Color(0.93, 0.76, 0.42), "plaster", 3.0, 0.9, 0.0],
	"facade_grey": [Color(0.78, 0.77, 0.74), "plaster", 3.0, 0.9, 0.0],
	"facade_rose": [Color(0.9, 0.74, 0.68), "plaster", 3.0, 0.9, 0.0],
	"facade_trim": [Color(0.96, 0.94, 0.88), "plaster", 3.0, 0.8, 0.0],
	"roof_tile": [Color(0.55, 0.28, 0.2), "tiles", 0.5, 0.8, 0.0],
	"roof_copper": [Color(0.4, 0.62, 0.55), "plaster", 2.0, 0.6, 0.0],
	"roof_grey": [Color(0.32, 0.33, 0.35), "plaster", 2.0, 0.7, 0.0],
	"window_dark": [Color(0.12, 0.15, 0.18), "", 1.0, 0.1, 0.0],
	"paint_red": [Color(0.7, 0.12, 0.1), "", 1.0, 0.3, 0.0],
	"paint_blue": [Color(0.15, 0.3, 0.6), "", 1.0, 0.3, 0.0],
	"paint_white": [Color(0.92, 0.92, 0.9), "", 1.0, 0.3, 0.0],
	"lamp_glow": [Color(1.0, 0.9, 0.7), "", 1.0, 0.5, 3.0],
	"canvas": [Color(0.92, 0.9, 0.85), "fabric", 0.08, 1.0, 0.0],
	# Old-money interiors and facades.
	"shutter": [Color(0.18, 0.3, 0.22), "grain", 0.6, 0.6, 0.0],
	"wall_green": [Color(0.7, 0.76, 0.66), "plaster", 2.5, 0.9, 0.0],
	"wall_blue": [Color(0.68, 0.74, 0.8), "plaster", 2.5, 0.9, 0.0],
	"wall_red": [Color(0.55, 0.22, 0.2), "plaster", 2.5, 0.9, 0.0],
	"wall_cream": [Color(0.93, 0.89, 0.8), "plaster", 2.5, 0.9, 0.0],
	"panel": [Color(0.42, 0.28, 0.18), "grain", 0.6, 0.45, 0.0],
	"limestone": [Color(0.86, 0.83, 0.76), "plaster", 1.5, 0.85, 0.0],
	"slate": [Color(0.3, 0.32, 0.36), "tiles", 0.4, 0.6, 0.0],
	"checker": [Color(0.95, 0.94, 0.92), "checker", 1.2, 0.2, 0.0],
	"bronze": [Color(0.4, 0.32, 0.22), "", 1.0, 0.4, 0.0],
	"crystal": [Color(1.0, 0.95, 0.85), "", 1.0, 0.1, 1.5],
}

## Only shapes inside this box go into the lightmap (outdoor maps bake just the house).
var bake_area := AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))


## Places the following shapes at `pos`, turned `yaw` degrees about the vertical.
func place(pos: Vector3, yaw := 0.0) -> void:
	frame = Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), pos)


func unplace() -> void:
	frame = Transform3D.IDENTITY


## A straight wall from `a` to `b` (floor plan points, x and z), `h` high, standing on
## `y0`. Openings: [from, to, bottom, top] in metres along the wall from `a`; a window
## (bottom > 0) gets a glass pane and a frame. `solid` makes it a collision box.
func wall(a: Vector2, b: Vector2, h: float, key: String, openings: Array = [], solid := true,
		thick := 0.12, y0 := 0.0, glass_solid := true) -> void:
	var d := b - a
	var length := d.length()
	var yaw := rad_to_deg(atan2(-d.y, d.x))
	var saved := frame
	frame = saved * Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), Vector3(a.x, y0, a.y))
	var cuts := openings.duplicate()
	cuts.sort_custom(func(p, q): return p[0] < q[0])
	var x := 0.0
	for o in cuts:
		if o[0] > x:
			box(Vector3(o[0] - x, h, thick), Vector3((x + o[0]) / 2, h / 2, 0), key, Vector3.ZERO, solid)
		var w: float = o[1] - o[0]
		var cx: float = (o[0] + o[1]) / 2
		if o[2] > 0.0:
			box(Vector3(w, o[2], thick), Vector3(cx, o[2] / 2, 0), key, Vector3.ZERO, solid)
			box(Vector3(w, 0.02, thick + 0.06), Vector3(cx, o[2] + 0.01, 0), "trim", Vector3.ZERO, false)
			box(Vector3(w, o[3] - o[2], 0.02), Vector3(cx, (o[2] + o[3]) / 2, 0), "glass", Vector3.ZERO, glass_solid and solid)
			for fx in [o[0] + 0.025, o[1] - 0.025]:
				box(Vector3(0.05, o[3] - o[2], 0.06), Vector3(fx, (o[2] + o[3]) / 2, 0), "trim", Vector3.ZERO, false)
			if w > 1.2:
				box(Vector3(0.05, o[3] - o[2], 0.05), Vector3(cx, (o[2] + o[3]) / 2, 0), "trim", Vector3.ZERO, false)
			box(Vector3(w, 0.05, 0.06), Vector3(cx, o[3] - 0.025, 0), "trim", Vector3.ZERO, false)
		if o[3] < h:
			box(Vector3(w, h - o[3], thick), Vector3(cx, (h + o[3]) / 2, 0), key, Vector3.ZERO, solid)
		x = o[1]
	if x < length:
		box(Vector3(length - x, h, thick), Vector3((x + length) / 2, h / 2, 0), key, Vector3.ZERO, solid)
	frame = saved


func _init(p_parent: Node3D = null, p_mode := Mode.COLLECT, seed_ := 7) -> void:
	parent = p_parent
	mode = p_mode if p_parent else Mode.COLLECT
	rng.seed = seed_


# ---------------------------------------------------------------- shapes

## A box with rounded edges (radius r). `solid` adds its bounding box to the collisions.
func rbox(size: Vector3, pos: Vector3, key: String, r := 0.02, rot := Vector3.ZERO, solid := true,
		col = null) -> MeshInstance3D:
	var xf := frame * xform(pos, rot)
	_collide(size, xf, key, solid)
	if not parent:
		return null
	if r <= 0.0:  # a plain box (books: thousands of them, 12 triangles each)
		var bm := BoxMesh.new()
		bm.size = size
		return _inst(bm, xf, mat(key, col))
	return _inst(rbox_mesh(size, r), xf, mat(key, col))


## A plain box (walls, floor slabs).
func box(size: Vector3, pos: Vector3, key: String, rot := Vector3.ZERO, solid := true) -> MeshInstance3D:
	var xf := frame * xform(pos, rot)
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
	var xf := frame * xform(pos, rot)
	var r := maxf(rt, rb)
	_collide(Vector3(2 * r, h, 2 * r), xf, key, solid, 1, Vector2(rt, rb))
	if not parent:
		return null
	var c := CylinderMesh.new()
	c.top_radius = rt
	c.bottom_radius = rb
	c.height = h
	c.radial_segments = 32 if r > 0.3 else (16 if r > 0.03 else 8)
	c.rings = 1
	c.cap_top = caps
	c.cap_bottom = caps
	return _inst(c, xf, mat(key, null, not caps))


## A triangular prism (gables, pediments): `size` x wide, y high (apex on top), z deep.
func prism(size: Vector3, pos: Vector3, key: String, rot := Vector3.ZERO, solid := false) -> MeshInstance3D:
	var xf := frame * xform(pos, rot)
	_collide(size, xf, key, solid)
	if not parent:
		return null
	var pm := PrismMesh.new()
	pm.size = size
	return _inst(pm, xf, mat(key))


## A sphere stretched by `scl` (leaves, cushions, fruit).
func ball(rad: float, pos: Vector3, key: String, scl := Vector3.ONE, rot := Vector3.ZERO,
		solid := false) -> MeshInstance3D:
	var xf := frame * xform(pos, rot)
	var s := Vector3(scl)
	if s.x == s.y and s.y == s.z:
		_collide(Vector3.ONE * 2.0 * rad * s, xf, key, solid, 2, Vector2(rad * s.x, 0))
	elif solid and minf(s.x, minf(s.y, s.z)) / maxf(s.x, maxf(s.y, s.z)) > 0.75:
		# A nearly round ball (a tree's leaf clump): a sphere that fits inside it.
		var rr := rad * minf(s.x, minf(s.y, s.z))
		_collide(Vector3.ONE * 2.0 * rr, xf, key, solid, 2, Vector2(rr, 0))
	else:
		_collide(Vector3.ONE * 2.0 * rad * s, xf, key, solid)
	xf.basis = xf.basis.scaled_local(scl)
	if not parent:
		return null
	var sm := SphereMesh.new()
	sm.radius = rad
	sm.height = rad * 2
	sm.radial_segments = 20 if rad > 1.0 else (14 if rad > 0.05 else 10)
	sm.rings = 10 if rad > 1.0 else (7 if rad > 0.05 else 5)
	return _inst(sm, xf, mat(key))


## An upright prism over a convex floor plan polygon (`pts`, x and z), from `bottom` up to
## `tops` (one height per corner, so the top can slope: a roof face, a ramp). Real map
## buildings are made of these. Collision is the exact convex hull of its corners.
## `top_key`: the top face's material ("" for the sides' one).
func column(pts: PackedVector2Array, bottom: float, tops: PackedFloat32Array, key: String, col = null,
		top_key := "", top_col = null, solid := true) -> void:
	var n := pts.size()
	if n < 3 or tops.size() != n:
		return
	var corners := PackedVector3Array()
	for i in n:
		corners.append(frame * Vector3(pts[i].x, bottom, pts[i].y))
	for i in n:
		corners.append(frame * Vector3(pts[i].x, maxf(tops[i], bottom + 0.01), pts[i].y))
	if solid:
		_hull(corners, key)
	if not parent:
		return
	var inside := Vector3.ZERO
	for c in corners:
		inside += c / corners.size()
	var sides := SurfaceTool.new()
	sides.begin(Mesh.PRIMITIVE_TRIANGLES)
	var caps := SurfaceTool.new() if top_key != "" else sides
	if caps != sides:
		caps.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in n:
		var j := (i + 1) % n
		_tri(sides, corners[i], corners[j], corners[n + j], inside)
		_tri(sides, corners[i], corners[n + j], corners[n + i], inside)
	for i in range(1, n - 1):
		_tri(caps, corners[n], corners[n + i], corners[n + i + 1], inside)
		_tri(sides, corners[0], corners[i], corners[i + 1], inside)
	_inst(sides.commit(), Transform3D.IDENTITY, mat(key, col))
	if caps != sides:
		_inst(caps.commit(), Transform3D.IDENTITY, mat(top_key, top_col))


## Ground that follows the real terrain: a height grid of (nx + 1) x (nz + 1) corners,
## `cell` metres apart from `origin` (x, z: the north-west corner), row by row from north.
## Drawn as one mesh (with `image` draped over it from above, when given) and collided as
## two triangular prisms per cell, so the drone meets the same slope it sees.
func terrain(origin: Vector2, cell: float, nx: int, nz: int, heights: PackedFloat32Array, key: String,
		image: Image = null) -> void:
	if heights.size() != (nx + 1) * (nz + 1):
		return
	var at := func(i: int, j: int) -> Vector3:
		return frame * Vector3(origin.x + i * cell, heights[j * (nx + 1) + i], origin.y + j * cell)
	for j in nz:
		for i in nx:
			var a: Vector3 = at.call(i, j)
			var b: Vector3 = at.call(i + 1, j)
			var c: Vector3 = at.call(i + 1, j + 1)
			var d: Vector3 = at.call(i, j + 1)
			for t in [[a, b, c], [a, c, d]]:
				var low := minf(t[0].y, minf(t[1].y, t[2].y)) - 1.0
				var pts := PackedVector3Array(t)
				for p in t:
					pts.append(Vector3(p.x, low, p.z))
				_hull(pts, key)
	if not parent:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in nz + 1:
		for i in nx + 1:
			st.set_uv(Vector2(float(i) / nx, float(j) / nz))
			st.add_vertex(at.call(i, j))
	for j in nz:
		for i in nx:
			var a := j * (nx + 1) + i
			# Clockwise seen from above (Godot's front faces).
			st.add_index(a)
			st.add_index(a + 1)
			st.add_index(a + nx + 2)
			st.add_index(a)
			st.add_index(a + nx + 2)
			st.add_index(a + nx + 1)
	st.generate_normals()
	var m: Material = mat(key)
	if image:
		var s := StandardMaterial3D.new()
		var img := image.duplicate() as Image
		img.generate_mipmaps()
		s.albedo_texture = ImageTexture.create_from_image(img)
		s.roughness = 1.0
		s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		m = s
	var mi := _inst(st.commit(), Transform3D.IDENTITY, m)
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED


## One triangle of a closed solid, wound so it faces away from `inside`.
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, inside: Vector3) -> void:
	var nrm := (b - a).cross(c - a)
	if nrm.length_squared() < 1e-12:
		return
	if nrm.dot((a + b + c) / 3.0 - inside) > 0.0:
		var t := b  # Godot draws clockwise faces: the cross product points away from the viewer
		b = c
		c = t
		nrm = -nrm
	st.set_normal(-nrm.normalized())
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)


## A convex hull collision shape through world points.
func _hull(world_pts: PackedVector3Array, key: String) -> void:
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for p in world_pts:
		lo = lo.min(p)
		hi = hi.max(p)
	var c := (lo + hi) / 2.0
	var rel := PackedVector3Array()
	for p in world_pts:
		rel.append(p - c)
	boxes.append([hi - lo, Transform3D(Basis(), c), key, true, 3, Vector2.ZERO, rel])


## Mesh with an explicit transform (chairs built in their own frame).
func shape_at(size: Vector3, xf: Transform3D, key: String, r := 0.02, solid := true) -> void:
	xf = frame * xf
	_collide(size, xf, key, solid)
	if parent:
		_inst(rbox_mesh(size, r), xf, mat(key))


func cyl_at(rt: float, rb: float, h: float, xf: Transform3D, key: String, solid := true) -> void:
	xf = frame * xf
	var r := maxf(rt, rb)
	_collide(Vector3(2 * r, h, 2 * r), xf, key, solid, 1, Vector2(rt, rb))
	if not parent:
		return
	var c := CylinderMesh.new()
	c.top_radius = rt
	c.bottom_radius = rb
	c.height = h
	c.radial_segments = 12
	c.rings = 1
	_inst(c, xf, mat(key))


const MODEL_DIR := "res://assets/models/"
static var _models := {}


## A furniture model (tools/models: a CC0 Poly Haven model as flat-colour mesh plus convex
## collision parts) at `pos`, turned `yaw` degrees. `fit`: target size per axis in metres
## (0 keeps the model's own size on that axis; `uniform` scales every axis alike, by the
## mean of the axes given). False if the map doesn't use models (`models`) or the model
## isn't built; callers then build the piece from shapes.
func model(piece: String, pos := Vector3.ZERO, yaw := 0.0, fit := Vector3.ZERO, uniform := false) -> bool:
	if not models:
		return false
	var mesh := model_mesh(piece)
	if mesh == null:
		return false
	var sz := mesh.get_aabb().size
	var scl := Vector3.ONE
	var sum := 0.0
	var n := 0
	for i in 3:
		if fit[i] > 0.0 and sz[i] > 1e-3:
			scl[i] = fit[i] / sz[i]
			sum += scl[i]
			n += 1
	if uniform and n > 0:
		scl = Vector3.ONE * (sum / n)
	var xf := frame * Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)).scaled_local(scl), pos)
	if parent:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.transform = xf
		if not bake_area.has_point(xf.origin):
			mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		parent.add_child(mi)
	for h in mesh.get_meta("hulls", []):
		var pts := PackedVector3Array()
		var lo := Vector3.INF
		var hi := -Vector3.INF
		for q in h:
			var w: Vector3 = xf * q
			pts.append(w)
			lo = lo.min(w)
			hi = hi.max(w)
		var c := (lo + hi) / 2.0
		for j in pts.size():
			pts[j] -= c
		boxes.append([hi - lo, Transform3D(Basis(), c), piece, true, 3, Vector2.ZERO, pts])
	return true


## The model's mesh (cached), or null when tools/models hasn't built it.
static func model_mesh(piece: String) -> ArrayMesh:
	if not _models.has(piece):
		var path := MODEL_DIR + piece + ".res"
		_models[piece] = load(path) as ArrayMesh if ResourceLoader.exists(path) else null
	return _models[piece]


## Only a collision box, nothing drawn (a whole shelf of books, say).
func solid_only(size: Vector3, pos: Vector3, rot := Vector3.ZERO) -> void:
	_collide(size, frame * xform(pos, rot), "block", true)


static func xform(pos: Vector3, rot_deg: Vector3) -> Transform3D:
	return Transform3D(Basis.from_euler(rot_deg * (PI / 180.0)), pos)


## Records a collision shape: kind 0 box (`size`), 1 cylinder or cone (radii top and
## bottom, height size.y), 2 sphere (radius radii.x). Same layout as the simulator takes.
func _collide(size: Vector3, xf: Transform3D, key: String, solid: bool, kind := 0, radii := Vector2.ZERO) -> void:
	if solid:
		# Collision shapes are unscaled: take the scale out into the size.
		var s := xf.basis.get_scale()
		boxes.append([size * s, Transform3D(xf.basis.orthonormalized(), xf.origin), key, true, kind, radii * s.x])


func _inst(mesh: Mesh, xf: Transform3D, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	mi.transform = xf
	if mode == Mode.BAKE and mesh is PrimitiveMesh:
		(mesh as PrimitiveMesh).add_uv2 = true
	if m is BaseMaterial3D and (m as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	elif not bake_area.has_point(xf.origin):
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED  # outside the baked part: lit live
	parent.add_child(mi)
	return mi


## Static batching for the live (unbaked) look: joins the shapes under `parent` that share
## a material, shadow and GI setting and lie in the same `cell` metre grid square into one
## mesh, so thousands of shapes cost a few hundred draw calls. Collisions are unaffected.
func merge(cell := 8.0) -> int:
	if not parent:
		return 0
	var groups := {}
	for n in parent.get_children():
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or mi.material_override == null:
			continue
		var o := mi.transform.origin
		# Only meshes with the same vertex format can be joined (boxes carry tangents,
		# rounded boxes do not).
		var fmt := 1 if mi.mesh is ArrayMesh else 0
		var key := [mi.material_override.get_instance_id(), mi.cast_shadow, mi.gi_mode, fmt,
			floori(o.x / cell), floori(o.y / cell), floori(o.z / cell)]
		if not groups.has(key):
			groups[key] = []
		groups[key].append(mi)
	var made := 0
	for key in groups:
		var list: Array = groups[key]
		if list.size() < 2:
			continue
		var st := SurfaceTool.new()
		for mi in list:
			for surf in (mi as MeshInstance3D).mesh.get_surface_count():
				st.append_from(mi.mesh, surf, mi.transform)
		var first: MeshInstance3D = list[0]
		var joined := MeshInstance3D.new()
		joined.mesh = st.commit()
		joined.material_override = first.material_override
		joined.cast_shadow = first.cast_shadow
		joined.gi_mode = first.gi_mode
		parent.add_child(joined)
		for mi in list:
			parent.remove_child(mi)
			mi.free()
		made += 1
	return made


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
	# Fewer segments where the rounding is too small to see: it keeps the triangle count
	# (and the frame time) down.
	if r < 0.012:
		seg = 1
	elif r < 0.04 or maxf(size.x, maxf(size.y, size.z)) < 0.6:
		seg = 2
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
	if key in ["steel", "gold", "bronze"]:
		s.metallic = 1.0
	if key == "mirror":
		s.metallic = 0.5
	if key in ["glass", "water_clear"]:
		s.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		s.albedo_color.a = 0.18 if key == "glass" else 0.6
		s.metallic_specular = 1.0
	if key == "water":
		s.metallic = 0.3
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
	o.position = frame * pos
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
		# Live (unbaked) maps light every lamp in real time: omni shadows cost six shadow
		# renders each, so only the sun casts shadows; SSAO grounds the furniture.
		l.shadow_enabled = l is DirectionalLight3D


## Outdoor sky, sun-lit, a little haze.
func outdoor_environment(sun_energy := 1.6, shadow_m := 60.0) -> void:
	if not parent:
		return
	var d := DirectionalLight3D.new()
	parent.add_child(d)
	d.rotation_degrees = Vector3(-48, -35, 0)
	d.light_color = Color(1.0, 0.95, 0.86)
	d.light_energy = sun_energy
	d.light_angular_distance = 0.5
	d.shadow_enabled = true
	d.directional_shadow_max_distance = shadow_m
	d.light_bake_mode = Light3D.BAKE_DYNAMIC
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.3, 0.5, 0.82)
	sky_mat.sky_horizon_color = Color(0.72, 0.8, 0.88)
	sky_mat.ground_horizon_color = Color(0.6, 0.62, 0.6)
	sky_mat.ground_bottom_color = Color(0.3, 0.3, 0.28)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	env.ambient_light_sky_contribution = 0.6
	env.ambient_light_color = Color(0.75, 0.7, 0.62)
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.25
	env.ssao_enabled = true
	env.ssao_radius = 1.0
	env.ssao_intensity = 1.0
	env.glow_enabled = true
	env.glow_intensity = 0.3
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.8, 0.88)
	env.fog_density = 0.0015
	env.fog_aerial_perspective = 0.6
	var we := WorldEnvironment.new()
	we.name = "Environment"
	we.environment = env
	parent.add_child(we)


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
