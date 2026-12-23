class_name ScanHull
extends RefCounted
## Convex hulls of small point sets (a few hundred points at most), for the scanned
## things that are neither boxes, cylinders nor balls. Incremental: start from a
## tetrahedron, add each point outside, replacing the faces it sees.


## Hull of `points`: {points: PackedVector3Array (the corners), faces: [[i, j, k]] (outward,
## counter-clockwise seen from outside), planes: [Plane] (distance positive outside)}.
## {} when the points are (nearly) flat or too few. With more corners than `max_points`
## the input is thinned and the hull taken again.
static func hull(points: PackedVector3Array, max_points := 64) -> Dictionary:
	var src := points
	for attempt in 6:
		var h := _hull(src)
		if h.is_empty() or h.points.size() <= max_points:
			return h
		# Keep every other corner and take the hull of those.
		var thin := PackedVector3Array()
		for i in h.points.size():
			if i % 2 == 0:
				thin.append(h.points[i])
		src = thin
	return {}


static func _hull(p: PackedVector3Array) -> Dictionary:
	var n := p.size()
	if n < 4:
		return {}
	var lo := p[0]
	var hi := p[0]
	for v in p:
		lo = lo.min(v)
		hi = hi.max(v)
	var eps := maxf(1e-6, (hi - lo).length() * 1e-5)
	# A starting tetrahedron of well spread points.
	var a := 0
	var b := 0
	var bd := -1.0
	for i in n:
		var d := p[i].distance_squared_to(p[a])
		if d > bd:
			bd = d
			b = i
	a = b
	bd = -1.0
	for i in n:
		var d := p[i].distance_squared_to(p[a])
		if d > bd:
			bd = d
			b = i
	if bd < eps * eps:
		return {}
	var c := -1
	var cd := -1.0
	var ab := (p[b] - p[a]).normalized()
	for i in n:
		var v := p[i] - p[a]
		var d := (v - ab * v.dot(ab)).length_squared()
		if d > cd:
			cd = d
			c = i
	if cd < eps * eps:
		return {}
	var nrm := (p[b] - p[a]).cross(p[c] - p[a]).normalized()
	var e := -1
	var ed := 0.0
	for i in n:
		var d := absf((p[i] - p[a]).dot(nrm))
		if d > ed:
			ed = d
			e = i
	if ed < eps * 10.0:
		return {}
	var faces := []
	var centre := (p[a] + p[b] + p[c] + p[e]) / 4.0
	for f in [[a, b, c], [a, c, e], [a, e, b], [b, e, c]]:
		faces.append(_orient(p, f, centre))
	for i in n:
		if i == a or i == b or i == c or i == e:
			continue
		var visible := []
		for fi in faces.size():
			var f: Array = faces[fi]
			var fn := (p[f[1]] - p[f[0]]).cross(p[f[2]] - p[f[0]])
			if fn.dot(p[i] - p[f[0]]) > eps * fn.length():
				visible.append(fi)
		if visible.is_empty():
			continue
		# Horizon: the visible faces' edges that no other visible face shares.
		var edges := {}
		for fi in visible:
			var f: Array = faces[fi]
			for k in 3:
				var u: int = f[k]
				var w: int = f[(k + 1) % 3]
				var rev := Vector2i(w, u)
				if edges.has(rev):
					edges.erase(rev)
				else:
					edges[Vector2i(u, w)] = true
		var keep := []
		var vis := {}
		for fi in visible:
			vis[fi] = true
		for fi in faces.size():
			if not vis.has(fi):
				keep.append(faces[fi])
		for ed2 in edges:
			keep.append([ed2.x, ed2.y, i])
		faces = keep
	# Corners and planes.
	var remap := {}
	var pts := PackedVector3Array()
	var out_faces := []
	var planes := []
	for f in faces:
		var g := []
		for k in f:
			if not remap.has(k):
				remap[k] = pts.size()
				pts.append(p[k])
			g.append(remap[k])
		out_faces.append(g)
		var fn := (p[f[1]] - p[f[0]]).cross(p[f[2]] - p[f[0]])
		if fn.length() > 1e-12:
			fn = fn.normalized()
			planes.append(Plane(fn, fn.dot(p[f[0]])))
	return {"points": pts, "faces": out_faces, "planes": planes}


static func _orient(p: PackedVector3Array, f: Array, centre: Vector3) -> Array:
	var fn := (p[f[1]] - p[f[0]]).cross(p[f[2]] - p[f[0]])
	if fn.dot(p[f[0]] - centre) < 0.0:
		return [f[0], f[2], f[1]]
	return f


## `n` directions spread evenly over the sphere.
static func directions(n: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in n:
		var y := 1.0 - 2.0 * (i + 0.5) / n
		var r := sqrt(maxf(0.0, 1.0 - y * y))
		var a := i * 2.399963
		out.append(Vector3(cos(a) * r, y, sin(a) * r))
	return out


## A flat-shaded mesh of the hull (for drawing).
static func mesh(h: Dictionary) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in h.faces:
		var a: Vector3 = h.points[f[0]]
		var b: Vector3 = h.points[f[1]]
		var c: Vector3 = h.points[f[2]]
		var n := (b - a).cross(c - a).normalized()
		st.set_normal(n)
		# Godot's front faces wind clockwise: emit a, c, b.
		st.add_vertex(a)
		st.set_normal(n)
		st.add_vertex(c)
		st.set_normal(n)
		st.add_vertex(b)
	return st.commit()
