class_name ScanRefine
extends RefCounted
## Second step of a room scan import: makes the furniture and the things lying around as
## close to the real ones as the LiDAR mesh allows.
##
##   1. The mesh comes into the map frame; floor, ceiling and wall points are set aside,
##      and the rest is thinned to one point per 1.5 cm cell (mean position, normal and
##      colour).
##   2. Each piece RoomPlan found (a box with a category) takes the points in and around its
##      box, and ScanFit fits that category's model family to them, variant by variant,
##      refining until model and scan match. The fitted piece replaces the catalogue piece,
##      each part coloured like the scan. Points the model does not explain (a laptop on
##      the table, cushions on the sofa) go back to the pool.
##   3. What is left are the things RoomPlan does not know: clumps of points standing on the
##      floor or on furniture. Each becomes the closest of a box, a cylinder, a ball or a
##      convex hull.
## A piece whose fit stays poor (too few points, or more than MAX_FIT_CM off) keeps its
## catalogue piece. The report lists every piece with its model and how close it fits.

const CELL := 0.015
const FLOOR_BAND := 0.025
const WALL_BAND := 0.05
const MARGIN := 0.08
const EXPLAINED := 0.02
const MAX_FIT_CM := 4.0
const MIN_PIECE_POINTS := 30
const MIN_LOOSE_POINTS := 18
const MIN_LOOSE_SIZE := 0.05
const MAX_LOOSE := 300
const MAX_LOOSE_SIZE := 2.5
const HUG := 0.035


## `d`: the map from RoomPlanImport.from_scan (changed in place). `objects`: its boxes in the
## map frame. `xf`: scan frame to map frame. Returns {report, warnings}.
static func refine(d: Dictionary, objects: Array, xf: Transform3D, mesh: ScanMesh) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var report := []
	var warnings := []
	var cloud := _prepare(d, xf, mesh)
	var P: PackedVector3Array = cloud.pos
	var N: PackedVector3Array = cloud.nrm
	var C: PackedColorArray = cloud.col
	var claimed := PackedByteArray()
	claimed.resize(P.size())
	claimed.fill(0)
	var index := _index(P)

	# 2. RoomPlan's pieces, smallest first: a chair pushed under a table takes its own points
	# before the table does.
	var order := range(objects.size())
	order.sort_custom(func(a, b):
		var da: Vector3 = objects[a].dim
		var db: Vector3 = objects[b].dim
		return da.x * da.y * da.z < db.x * db.y * db.z)
	var replace := {}
	var added := []
	var tops := []  # [plan Rect2, height] of fitted surfaces things can stand on
	var fits := []  # [map to piece Transform3D, parts, plan Rect2] of every fitted piece
	var fitted := 0
	for oi in order:
		var ob: Dictionary = objects[oi]
		var box_xf: Transform3D = ob.xf
		var dim: Vector3 = ob.dim
		# The piece's frame: its box's heading, floor point below the box's middle.
		var frame := Transform3D(box_xf.basis, Vector3(box_xf.origin.x, 0.0, box_xf.origin.z))
		var inv := frame.affine_inverse()
		var top: float = box_xf.origin.y + dim.y / 2.0 + 0.1
		var half := Vector2(dim.x / 2.0 + MARGIN, dim.z / 2.0 + MARGIN)
		var ids := PackedInt32Array()
		var lp := PackedVector3Array()
		var ln := PackedVector3Array()
		var lc := PackedColorArray()
		for i in _near(index, box_xf.origin, half.length() + 0.05):
			if claimed[i] != 0 or P[i].y > top:
				continue
			var l := inv * P[i]
			if absf(l.x) > half.x or absf(l.z) > half.y:
				continue
			ids.append(i)
			lp.append(l)
			ln.append(inv.basis * N[i])
			lc.append(C[i])
		var name: String = ob.cat if ob.cat != "" else "piece"
		if ids.size() < MIN_PIECE_POINTS:
			report.append({"label": name, "model": "catalogue piece (too few scanned points)", "fit_cm": -1.0, "points": ids.size()})
			continue
		var f := ScanFit.new(lp, ln, lc)
		var r := f.fit_piece(ob.cat, dim)
		if r.is_empty() or r.dist * 100.0 > MAX_FIT_CM:
			report.append({"label": name, "model": "catalogue piece (fit %.1f cm off)" % (r.get("dist", 0.0) * 100.0),
				"fit_cm": -1.0, "points": ids.size()})
			for i in ids:
				claimed[i] = 1
			continue
		# The fit turned the points (squared up, back to -z): the piece turns the other way.
		var item_basis := frame.basis * Basis(Vector3.UP, -f.spin)
		f.colour_parts(r.parts)
		# What the model explains is this piece's; the rest goes back to the pool.
		var back := Basis(Vector3.UP, f.spin)
		for j in ids.size():
			var q := back * lp[j]
			if absf(ScanFit.sdf(r.parts, q)) <= EXPLAINED:
				claimed[ids[j]] = 1
		var to_map := Transform3D(item_basis, frame.origin)
		fits.append([to_map.affine_inverse(), r.parts, Rect2(Vector2(box_xf.origin.x, box_xf.origin.z) - half * 1.5, half * 3.0)])
		for q in r.parts:
			if q.role in ["top", "seat", "mattress", "cushion", "board", "body", "frame"]:
				tops.append(_top_of(q, to_map))
		var item := _item(frame.origin, item_basis, r.parts, r.label, r.model, r.dist)
		if ob.item >= 0:
			replace[ob.item] = item
		else:
			added.append(item)
		fitted += 1
		report.append({"label": r.label, "model": r.model, "fit_cm": snappedf(r.dist * 100.0, 0.1), "points": ids.size()})
	for k in replace:
		d.items[k] = replace[k]

	# 3. The things lying around.
	var loose := 0
	for cl in _clusters(P, claimed):
		if loose >= MAX_LOOSE:
			warnings.append("More than %d loose things: the rest left out" % MAX_LOOSE)
			break
		var lo := Vector3.INF
		var hi := -Vector3.INF
		var c := Vector3.ZERO
		for i in cl:
			lo = lo.min(P[i])
			hi = hi.max(P[i])
			c += P[i]
		c /= cl.size()
		var ext := hi - lo
		if maxf(ext.x, maxf(ext.y, ext.z)) < MIN_LOOSE_SIZE:
			continue
		if maxf(ext.x, ext.z) > MAX_LOOSE_SIZE:
			# No single thing lying around is this big: an unfitted piece of the room.
			warnings.append("Left out a %.1f x %.1f m clump of scan points no piece explains" % [ext.x, ext.z])
			continue
		# A sliver along a fitted piece (the edge of a chair's back the fit missed by a few
		# cm) is that piece's, not a thing of its own.
		if _hugs(P, cl, fits, Vector2(c.x, c.z)):
			continue
		var origin := Vector3(c.x, 0.0, c.z)
		var lp := PackedVector3Array()
		var ln := PackedVector3Array()
		var lc := PackedColorArray()
		for i in cl:
			lp.append(P[i] - origin)
			ln.append(N[i])
			lc.append(C[i])
		var f := ScanFit.new(lp, ln, lc)
		# What it stands on: the floor, a fitted top just below it, or nothing (hanging).
		var support := 0.0 if lo.y < 0.06 else lo.y
		if lo.y >= 0.06:
			for tp in tops:
				if tp[0].has_point(Vector2(c.x, c.z)) and tp[1] <= lo.y + 0.01 and lo.y - tp[1] < 0.08:
					support = tp[1]
		var r := f.fit_loose(support)
		if r.is_empty():
			continue
		f.colour_parts(r.parts)
		added.append(_item(origin, Basis.IDENTITY, r.parts, "object", r.model, r.dist))
		loose += 1
		report.append({"label": "object", "model": r.model, "fit_cm": snappedf(r.dist * 100.0, 0.1), "points": cl.size()})
	d.items.append_array(added)
	print("ScanRefine: %d points, %d pieces fitted, %d loose things, %d ms" % [P.size(), fitted, loose,
		Time.get_ticks_msec() - t0])
	return {"report": report, "warnings": warnings, "fitted": fitted, "loose": loose}


static func _hugs(P: PackedVector3Array, cl: PackedInt32Array, fits: Array, at: Vector2) -> bool:
	for f in fits:
		if not f[2].has_point(at):
			continue
		var inv: Transform3D = f[0]
		var near := 0
		for i in cl:
			if absf(ScanFit.sdf(f[1], inv * P[i])) < HUG:
				near += 1
		if near >= cl.size() * 0.75:
			return true
	return false


## A part's plan footprint (map frame) and the height of its top.
static func _top_of(q: Dictionary, xf: Transform3D) -> Array:
	var half := Vector3.ONE * 0.05
	var up := 0.0
	match q.t:
		"box", "rbox":
			half = q.s / 2.0
			up = q.s.y / 2.0
		"cyl":
			half = Vector3(maxf(q.rad, q.rt), q.h / 2.0, maxf(q.rad, q.rt))
			up = q.h / 2.0
		"ball":
			half = Vector3.ONE * q.rad
			up = q.rad
	var lo := Vector2(INF, INF)
	var hi := -lo
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var w: Vector3 = xf * (q.p + q.b * Vector3(sx * half.x, 0, sz * half.z))
			lo = lo.min(Vector2(w.x, w.z))
			hi = hi.max(Vector2(w.x, w.z))
	return [Rect2(lo, hi - lo), (xf * q.p).y + up]


static func _item(origin: Vector3, basis: Basis, parts: Array, label: String, model: String, dist: float) -> Dictionary:
	var data := []
	for q in parts:
		data.append(ScanParts.to_data(q))
	var x := basis.x
	var yaw := rad_to_deg(atan2(-x.z, x.x))
	return {"id": "scanned", "pos": [snappedf(origin.x, 0.001), snappedf(origin.y, 0.001), snappedf(origin.z, 0.001)],
		"yaw": snappedf(wrapf(yaw, -180.0, 180.0), 0.01),
		"params": {"label": label, "model": model, "fit_cm": snappedf(dist * 100.0, 0.1), "parts": data}}


# ---------------------------------------------------------------- the point cloud

## Mesh vertices in the map frame without floor, ceiling and walls, one per CELL.
static func _prepare(d: Dictionary, xf: Transform3D, mesh: ScanMesh) -> Dictionary:
	var pos: PackedVector3Array = xf * mesh.positions
	var ceiling := 0.0
	var segs := []
	for w in d.walls:
		ceiling = maxf(ceiling, w.y0 + w.height)
		segs.append([FpvMap.v2(w.a), FpvMap.v2(w.b), w.thick / 2.0 + WALL_BAND, w.y0 + w.height + 0.05])
	if ceiling <= 0.0:
		ceiling = 100.0
	var lo := Vector2(INF, INF)
	var hi := -lo
	for s in segs:
		lo = lo.min(s[0]).min(s[1])
		hi = hi.max(s[0]).max(s[1])
	lo -= Vector2.ONE * 0.05
	hi += Vector2.ONE * 0.05
	var nrm := PackedVector3Array()
	nrm.resize(pos.size())
	for i in pos.size():
		nrm[i] = xf.basis * mesh.normals[i]
	# Floors are not quite flat or level from room to room: every height is taken from the
	# floor right below (half-metre cells), so furniture stands on 0 everywhere.
	var floor_at := _floor_grid(pos, nrm)
	var cells := {}
	for i in pos.size():
		var p := pos[i]
		p.y -= floor_at.get(Vector2i(int(floor(p.x / FLOOR_CELL)), int(floor(p.z / FLOOR_CELL))), 0.0)
		if p.y < FLOOR_BAND or p.y > ceiling - 0.06:
			continue
		var q := Vector2(p.x, p.z)
		if not segs.is_empty() and (q.x < lo.x or q.y < lo.y or q.x > hi.x or q.y > hi.y):
			continue  # seen through a door or window
		var wall := false
		for s in segs:
			if p.y < s[3] and q.distance_to(Geometry2D.get_closest_point_to_segment(q, s[0], s[1])) < s[2]:
				wall = true
				break
		if wall:
			continue
		var k := Vector3i((p / CELL).floor())
		var e = cells.get(k, null)
		var n: Vector3 = nrm[i]
		var c: Color = mesh.colors[i]
		if e == null:
			cells[k] = [p, n, Vector3(c.r, c.g, c.b), 1]
		else:
			e[0] += p
			e[1] += n
			e[2] += Vector3(c.r, c.g, c.b)
			e[3] += 1
	var out_p := PackedVector3Array()
	var out_n := PackedVector3Array()
	var out_c := PackedColorArray()
	for k in cells:
		var e: Array = cells[k]
		var m: int = e[3]
		out_p.append(e[0] / m)
		out_n.append(e[1].normalized() if e[1].length() > 1e-6 else Vector3.ZERO)
		var cc: Vector3 = e[2] / m
		out_c.append(Color(cc.x, cc.y, cc.z))
	return {"pos": out_p, "nrm": out_n, "col": out_c}


const FLOOR_CELL := 0.5


## Floor height per FLOOR_CELL square of the plan: the lowest level surface between -0.25
## and 0.35 m that holds a fair share of the square's upward-facing points. Squares the scan could not see the floor in (under a
## sofa) take their nearest neighbour's.
static func _floor_grid(pos: PackedVector3Array, nrm: PackedVector3Array) -> Dictionary:
	var hist := {}
	for i in pos.size():
		var p := pos[i]
		if nrm[i].y < 0.9 or p.y < -0.25 or p.y > 0.35:
			continue
		var k := Vector2i(int(floor(p.x / FLOOR_CELL)), int(floor(p.z / FLOOR_CELL)))
		if not hist.has(k):
			hist[k] = {}
		var b := int(floor(p.y / 0.01))
		hist[k][b] = hist[k].get(b, 0) + 1
	var out := {}
	for k in hist:
		var h: Dictionary = hist[k]
		var keys := h.keys()
		keys.sort()
		# The floor is the lowest level that holds a fair share of the square's points: not
		# the lowest bin (stray points below the floor), not the strongest (a plinth or a bed
		# base can hold more points); then its strongest bin within 3 cm.
		var peak := 0
		for b in keys:
			peak = maxi(peak, h[b] + h.get(b + 1, 0) + h.get(b - 1, 0))
		var first := -1
		var best := -1
		var best_n := 0
		for b in keys:
			var n: int = h[b] + h.get(b + 1, 0) + h.get(b - 1, 0)
			if first < 0 and (n < 8 or n < peak * 0.15):
				continue
			if first < 0:
				first = b
			if b > first + 3:
				break
			if n > best_n:
				best_n = n
				best = b
		if best >= 0:
			# The mean of the three bins round it, not the bin's edge.
			var sy := 0.0
			for d in [-1, 0, 1]:
				sy += h.get(best + d, 0) * (best + d + 0.5) * 0.01
			out[k] = sy / best_n
	# A 3 x 3 median takes out single odd squares; within 1 cm of level counts as level.
	var smooth := {}
	for k in out:
		var vals := []
		for dx in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				var nk: Vector2i = k + Vector2i(dx, dz)
				if out.has(nk):
					vals.append(out[nk])
		vals.sort()
		var m: float = vals[vals.size() / 2]
		smooth[k] = 0.0 if absf(m) < 0.01 else m
	out = smooth
	# Fill the gaps from the neighbours, a ring at a time.
	var all := {}
	for k in hist:
		all[k] = true
	for ring in 8:
		var add := {}
		for k in out:
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nk: Vector2i = k + d
				if not out.has(nk) and not add.has(nk):
					add[nk] = out[k]
		if add.is_empty():
			break
		out.merge(add)
	return out


const INDEX_CELL := 0.25


## A plan grid of the points (cells of INDEX_CELL metres) for finding them by place.
static func _index(P: PackedVector3Array) -> Dictionary:
	var idx := {}
	for i in P.size():
		var k := Vector2i(int(floor(P[i].x / INDEX_CELL)), int(floor(P[i].z / INDEX_CELL)))
		if not idx.has(k):
			idx[k] = PackedInt32Array()
		idx[k].append(i)
	return idx


static func _near(idx: Dictionary, c: Vector3, r: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var a := Vector2i(int(floor((c.x - r) / INDEX_CELL)), int(floor((c.z - r) / INDEX_CELL)))
	var b := Vector2i(int(floor((c.x + r) / INDEX_CELL)), int(floor((c.z + r) / INDEX_CELL)))
	for x in range(a.x, b.x + 1):
		for z in range(a.y, b.y + 1):
			var k := Vector2i(x, z)
			if idx.has(k):
				out.append_array(idx[k])
	return out


## The points nobody claimed, in clumps that touch (3 cm cells, 26 neighbours); clumps of
## at least MIN_LOOSE_POINTS, biggest first. Each a PackedInt32Array of point indices.
static func _clusters(P: PackedVector3Array, claimed: PackedByteArray) -> Array:
	var cell := 0.03
	var cells := {}
	for i in P.size():
		if claimed[i] != 0:
			continue
		var k := Vector3i((P[i] / cell).floor())
		if not cells.has(k):
			cells[k] = PackedInt32Array()
		cells[k].append(i)
	var seen := {}
	var out := []
	for k in cells:
		if seen.has(k):
			continue
		seen[k] = true
		var stack := [k]
		var ids := PackedInt32Array()
		while not stack.is_empty():
			var c: Vector3i = stack.pop_back()
			ids.append_array(cells[c])
			for dx in [-1, 0, 1]:
				for dy in [-1, 0, 1]:
					for dz in [-1, 0, 1]:
						var nk := c + Vector3i(dx, dy, dz)
						if cells.has(nk) and not seen.has(nk):
							seen[nk] = true
							stack.append(nk)
		if ids.size() >= MIN_LOOSE_POINTS:
			out.append(ids)
	out.sort_custom(func(a, b): return a.size() > b.size())
	return out
