extends SceneTree
## Turns downloaded Poly Haven glTF models into the game's furniture meshes:
##   res://assets/models/<piece>.res  (ArrayMesh, one flat colour per material,
##                                      meta "hulls": convex collision parts)
## Run: tools/models/build_models.sh  (headless Godot, --path game)
##
## Each model is turned so it faces +z with its back to -z (Furniture's convention), its
## base centred on the origin at y = 0, and cut to at most `max_tris` triangles. Textures
## are replaced by their average colour: the shapes are what count. Collision is a convex
## decomposition (V-HACD), so the quad can fly under a table or between chair legs.

const OUT := "res://assets/models/"

var src_dir := ""
var manifest := {}


func _init() -> void:
	var here: String = ProjectSettings.globalize_path("res://").path_join("../tools/models").simplify_path()
	src_dir = OS.get_environment("FPV_MODEL_SRC")
	if src_dir == "":
		src_dir = here.path_join("src")
	var mpath := OS.get_environment("FPV_MODEL_MANIFEST")
	manifest = JSON.parse_string(FileAccess.get_file_as_string(mpath if mpath else here.path_join("models.json")))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var only := OS.get_environment("FPV_MODEL_ONLY").split(",", false)
	var failed := 0
	var rehull := OS.get_environment("FPV_MODEL_REHULL") != ""
	for piece in manifest.models:
		if not only.is_empty() and not only.has(piece):
			continue
		if rehull:
			# Only the collision parts again, from the built mesh (no sources needed).
			var path: String = OUT + piece + ".res"
			var mesh: ArrayMesh = load(path)
			var hulls := _hulls(mesh, manifest.models[piece])
			mesh.set_meta("hulls", hulls)
			ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
			print("models: %-18s %3d hulls" % [piece, hulls.size()])
		elif not _build(piece, manifest.models[piece]):
			failed += 1
	print("models: done, %d failed" % failed)
	quit(1 if failed else 0)


func _build(piece: String, m: Dictionary) -> bool:
	var pid: String = m.polyhaven
	var dir := src_dir.path_join(pid)
	var gltf := ""
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gltf") or f.ends_with(".glb"):
			gltf = dir.path_join(f)
	if gltf == "":
		printerr("models: %s: no glTF in %s (run fetch_polyhaven.py)" % [piece, dir])
		return false
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(gltf, state) != OK:
		printerr("models: %s: cannot read %s" % [piece, gltf])
		return false
	var scene := doc.generate_scene(state)
	# Optional sub-object: some Poly Haven files hold several pieces (a set of chairs).
	var keep: String = m.get("node", "")
	# Gather every surface in the model's frame, grouped by flat colour.
	var groups := {}  # colour key -> [SurfaceTool, StandardMaterial3D]
	var turn := Transform3D(Basis(Vector3.UP, deg_to_rad(float(m.get("yaw", 0.0)))), Vector3.ZERO)
	var meshes: Array = []
	_collect(scene, Transform3D.IDENTITY, meshes, keep, keep == "")
	if meshes.is_empty():
		printerr("models: %s: no meshes%s" % [piece, " under node " + keep if keep else ""])
		return false
	for e in meshes:
		var mesh: Mesh = e[0]
		var xf: Transform3D = turn * e[1]
		for s in mesh.get_surface_count():
			var mat := mesh.surface_get_material(s)
			if e[2] and e[2] is MeshInstance3D and (e[2] as MeshInstance3D).get_surface_override_material(s):
				mat = (e[2] as MeshInstance3D).get_surface_override_material(s)
			var flat := _flat(mat, m.get("colors", {}))
			var key := "%s" % [flat.albedo_color.to_html()] + ("%.2f" % flat.roughness)
			if not groups.has(key):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				groups[key] = [st, flat]
			var arr := mesh.surface_get_arrays(s)
			var one := ArrayMesh.new()
			var clean := []
			clean.resize(Mesh.ARRAY_MAX)
			clean[Mesh.ARRAY_VERTEX] = arr[Mesh.ARRAY_VERTEX]
			clean[Mesh.ARRAY_NORMAL] = arr[Mesh.ARRAY_NORMAL]
			clean[Mesh.ARRAY_INDEX] = arr[Mesh.ARRAY_INDEX]
			one.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, clean)
			(groups[key][0] as SurfaceTool).append_from(one, 0, xf)
	# Scale (Poly Haven is in metres, but some sets need a nudge) and put the base on the
	# origin.
	var out := ArrayMesh.new()
	var tmp := ArrayMesh.new()
	for key in groups:
		var st: SurfaceTool = groups[key][0]
		st.index()
		tmp.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
	var aabb := tmp.get_aabb()
	var scl := float(m.get("scale", 1.0))
	var base := Transform3D(Basis().scaled(Vector3.ONE * scl), Vector3.ZERO)
	base.origin = -Vector3(aabb.get_center().x, aabb.position.y, aabb.get_center().z) * scl
	var max_tris := int(m.get("max_tris", 12000))
	var total := 0
	var i := 0
	for key in groups:
		var arrays := tmp.surface_get_arrays(i)
		i += 1
		var st := SurfaceTool.new()
		var one := ArrayMesh.new()
		one.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		st.append_from(one, 0, base)
		st.index()
		var a := st.commit_to_arrays()
		total += (a[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		out.surface_set_material(out.get_surface_count() - 1, groups[key][1])
	var tris_before := total
	if total > max_tris:
		out = _decimate(out, float(max_tris) / total)
		total = 0
		for s in out.get_surface_count():
			total += (out.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var hulls := _hulls(out, m)
	out.set_meta("hulls", hulls)
	out.set_meta("polyhaven", pid)
	out.resource_name = piece
	var path := OUT + piece + ".res"
	var err := ResourceSaver.save(out, path, ResourceSaver.FLAG_COMPRESS)
	var sz := out.get_aabb().size
	print("models: %-14s %-28s %6d tris (from %d), %2d hulls, %.2f x %.2f x %.2f m -> %s" % [
		piece, pid, total, tris_before, hulls.size(), sz.x, sz.y, sz.z, path if err == OK else "SAVE FAILED"])
	scene.free()
	return err == OK


func _collect(n: Node, parent_xf: Transform3D, out: Array, keep: String, inside: bool) -> void:
	var xf := parent_xf
	if n is Node3D:
		xf = parent_xf * (n as Node3D).transform
	var now := inside or n.name == keep
	if now and n is MeshInstance3D and (n as MeshInstance3D).mesh:
		out.append([(n as MeshInstance3D).mesh, xf, n])
	elif now and n is ImporterMeshInstance3D and (n as ImporterMeshInstance3D).mesh:
		out.append([(n as ImporterMeshInstance3D).mesh.get_mesh(), xf, null])
	for c in n.get_children():
		_collect(c, xf, out, keep, now)


## A plain material with the average colour of the model's base colour map (times its
## colour factor) and the average roughness. `overrides` maps material names to colours.
func _flat(mat: Material, overrides: Dictionary) -> StandardMaterial3D:
	var flat := StandardMaterial3D.new()
	flat.roughness = 0.7
	var c := Color(0.7, 0.7, 0.7)
	if mat is BaseMaterial3D:
		var b := mat as BaseMaterial3D
		c = b.albedo_color
		if b.albedo_texture:
			c *= _average(b.albedo_texture)
		flat.roughness = b.roughness
		if b.roughness_texture:
			var r := _average(b.roughness_texture)
			flat.roughness *= [r.r, r.g, r.b, r.a][b.roughness_texture_channel] if b.roughness_texture_channel < 4 else r.g
		flat.metallic = b.metallic
		if b.metallic_texture and b.metallic > 0.0:
			var mt := _average(b.metallic_texture)
			flat.metallic *= mt.b
		if b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and c.a < 0.95:
			flat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if mat and overrides.has(mat.resource_name):
		c = Color.html(overrides[mat.resource_name])
	flat.albedo_color = Color(c.r, c.g, c.b, c.a)
	flat.roughness = clampf(flat.roughness, 0.05, 1.0)
	flat.resource_name = mat.resource_name if mat else ""
	return flat


func _average(tex: Texture2D) -> Color:
	var img := tex.get_image()
	if img == null:
		return Color.WHITE
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	# Average in linear light, from a small copy (box filter through mipmaps).
	img.resize(32, 32, Image.INTERPOLATE_TRILINEAR)
	var acc := Vector4.ZERO
	for y in 32:
		for x in 32:
			var p := img.get_pixel(x, y)
			acc += Vector4(p.srgb_to_linear().r, p.srgb_to_linear().g, p.srgb_to_linear().b, p.a)
	acc /= 1024.0
	return Color(acc.x, acc.y, acc.z, acc.w).linear_to_srgb()


## Fewer triangles with the mesh's own LOD generator (keeps the silhouette).
func _decimate(mesh: ArrayMesh, ratio: float) -> ArrayMesh:
	var im := ImporterMesh.new()
	for s in mesh.get_surface_count():
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(s), [], {}, mesh.surface_get_material(s))
	im.generate_lods(25.0, 60.0, [])
	var out := ArrayMesh.new()
	for s in im.get_surface_count():
		var arrays := im.get_surface_arrays(s)
		var full: int = (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
		var best: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for l in im.get_surface_lod_count(s):
			var idx := im.get_surface_lod_indices(s, l)
			# LODs come coarser and coarser: take the finest one under the budget.
			if float(idx.size()) <= ratio * full and idx.size() >= 36:
				best = idx
				break
		arrays[Mesh.ARRAY_INDEX] = best
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(s, im.get_surface_material(s))
	return out


## Convex parts for the simulator. Furniture is mostly made of separate pieces (legs, a
## top, drawers, cushions): each connected piece gets its own hull, and a big piece that
## is far from convex (a desk with a knee hole, a shelf unit) is split further by V-HACD.
## Pieces smaller than `min_part` metres are left out (screws, handles). Points are in the
## model frame.
func _hulls(mesh: ArrayMesh, m: Dictionary) -> Array:
	var min_part := float(m.get("min_part", 0.03))
	var verts := PackedVector3Array()
	var tris := PackedInt32Array()
	var weld := {}
	for s in mesh.get_surface_count():
		var a := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		var remap := PackedInt32Array()
		remap.resize(v.size())
		for i in v.size():
			var key := Vector3i((v[i] * 500.0).round())  # weld within 2 mm
			if not weld.has(key):
				weld[key] = verts.size()
				verts.append(v[i])
			remap[i] = weld[key]
		for i in idx:
			tris.append(remap[i])
	# Foliage: hundreds of leaves, one V-HACD over the whole plant is plenty.
	if m.get("hull_mode", "") == "vhacd":
		return _vhacd(verts, tris, m)
	# Connected pieces (union-find over shared vertices).
	var parent := PackedInt32Array()
	parent.resize(verts.size())
	for i in verts.size():
		parent[i] = i
	for t in range(0, tris.size(), 3):
		_union(parent, tris[t], tris[t + 1])
		_union(parent, tris[t], tris[t + 2])
	var pieces := {}
	for t in range(0, tris.size(), 3):
		var r := _find(parent, tris[t])
		if not pieces.has(r):
			pieces[r] = []
		(pieces[r] as Array).append_array([tris[t], tris[t + 1], tris[t + 2]])
	var hulls := []
	for r in pieces:
		var idx := PackedInt32Array(pieces[r])
		var pts := PackedVector3Array()
		var used := {}
		for i in idx:
			if not used.has(i):
				used[i] = true
				pts.append(verts[i])
		var box := AABB(pts[0], Vector3.ZERO)
		for q in pts:
			box = box.expand(q)
		if box.size.length() < min_part:
			continue
		# How much of the piece's hull it fills: area-weighted, via a voxel count would be
		# exact; the hull-to-mesh volume ratio is cheap and good enough for closed pieces.
		var hull := _simple_hull(pts)
		var concave := false
		if box.size.length() > 0.35:
			var mv := absf(_mesh_volume(verts, idx))
			var hv := _hull_volume(hull)
			concave = hv > 1e-6 and mv < 0.6 * hv
		if concave:
			hulls.append_array(_vhacd(verts, idx, m))
		elif hull.size() >= 4:
			hulls.append(hull)
	return hulls


func _find(parent: PackedInt32Array, i: int) -> int:
	while parent[i] != i:
		parent[i] = parent[parent[i]]
		i = parent[i]
	return i


func _union(parent: PackedInt32Array, a: int, b: int) -> void:
	var ra := _find(parent, a)
	var rb := _find(parent, b)
	if ra != rb:
		parent[ra] = rb


## The hull's corner points, at most ~32 (Godot's simplified convex shape).
func _simple_hull(pts: PackedVector3Array) -> PackedVector3Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pts
	var pm := ArrayMesh.new()
	# A point cloud as a triangle list: pad to a multiple of 3.
	var p := pts.duplicate()
	while p.size() % 3 != 0:
		p.append(p[0])
	arrays[Mesh.ARRAY_VERTEX] = p
	pm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var shape := pm.create_convex_shape(true, p.size() > 96)
	return shape.points if shape else PackedVector3Array()


## Signed volume of a closed triangle mesh (open meshes give a rough number).
func _mesh_volume(verts: PackedVector3Array, idx: PackedInt32Array) -> float:
	var v := 0.0
	for t in range(0, idx.size(), 3):
		v += verts[idx[t]].dot(verts[idx[t + 1]].cross(verts[idx[t + 2]]))
	return v / 6.0


## Volume of a convex point set: tetrahedra from its centre to its faces.
func _hull_volume(pts: PackedVector3Array) -> float:
	if pts.size() < 4:
		return 0.0
	var c := Vector3.ZERO
	for q in pts:
		c += q
	c /= pts.size()
	var vol := 0.0
	var n := pts.size()
	for a in n:
		for b in range(a + 1, n):
			for d in range(b + 1, n):
				var pl := Plane(pts[a], pts[b], pts[d])
				if pl.normal.length_squared() < 0.5:
					continue
				var pos := 0
				var neg := 0
				for q in pts:
					var dist := pl.distance_to(q)
					if dist > 1e-5:
						pos += 1
					elif dist < -1e-5:
						neg += 1
				if pos == 0 or neg == 0:
					vol += absf((pts[a] - c).dot((pts[b] - c).cross(pts[d] - c))) / 6.0
	return vol


## V-HACD on one piece.
func _vhacd(verts: PackedVector3Array, idx: PackedInt32Array, m: Dictionary) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var pm := ArrayMesh.new()
	pm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	root.add_child(mi)
	var s := MeshConvexDecompositionSettings.new()
	s.max_convex_hulls = int(m.get("hulls", 16))
	s.max_concavity = float(m.get("concavity", 0.0025))
	s.resolution = int(m.get("resolution", 200000))
	s.max_num_vertices_per_convex_hull = 32
	mi.create_multiple_convex_collisions(s)
	var hulls := []
	for c in mi.get_children():
		for cc in c.get_children():
			if cc is CollisionShape3D and cc.shape is ConvexPolygonShape3D:
				var pts: PackedVector3Array = (cc.shape as ConvexPolygonShape3D).points
				var xf: Transform3D = (cc as CollisionShape3D).transform
				var w := PackedVector3Array()
				for p in pts:
					w.append(xf * p)
				if w.size() >= 4:
					hulls.append(w)
	mi.free()
	return hulls
