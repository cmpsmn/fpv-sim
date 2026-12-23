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
const MIN_THICKNESS := 0.012    # loose things thinner than this are scan noise
const MAX_LOOSE_DIST := 0.015   # loose fits farther off than this are left out
const MIN_LOOSE_COVER := 0.8    # ... and so are ones with less of their surface on the scan
const LOOSE_MIN := 0.08         # loose things smaller than this are left out (m)
const LOOSE_MAX := 1.2          # ... and so are bigger ones: no loose thing is that big


## `d`: the map from RoomPlanImport.from_scan (changed in place). `objects`: its boxes in the
## map frame. `xf`: scan frame to map frame. Returns {report, warnings}.
static func refine(d: Dictionary, objects: Array, xf: Transform3D, mesh: ScanMesh) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var report := []
	var warnings := []
	var cloud := _prepare(d, xf, mesh)
	_glaze_outside(d, cloud.seen)
	var fc = ScanFit.main_colour(cloud.floor)
	if fc != null:
		d.surfaces.floor = floor_surface(fc)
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
	var tables := []  # RoomPlan's tables' middles: chairs face them
	_table_boxes = []  # and their boxes: chairs stand out of them
	_dining = []  # RoomPlan's tables only (not desks): chairs round one are a set
	_kitchen_spots = []
	for ob in objects:
		if ob.cat == "table" or (ob.cat == "storage" and _desk_like(ob.dim, ob.xf.origin.y - ob.dim.y / 2.0)):
			tables.append(ob.xf.origin)
			_table_boxes.append([ob.xf, ob.dim, ob.cat != "table"])
		if ob.cat == "table":
			_dining.append(ob.xf.origin)
		if ob.cat in ["stove", "oven", "dishwasher", "refrigerator"]:
			_kitchen_spots.append(ob.xf.origin)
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
		if ob.cat == "chair" and _phantom_chair(ob, P, claimed):
			# Mostly under a desk with no back the scan saw: a bag or a bin there, no chair.
			if ob.item >= 0:
				replace[ob.item] = _fitted(["drop", ""], Vector3.ZERO, 0.0, Vector3.ONE, 0.0, Color.BLACK)
			for i in ids:
				claimed[i] = 1
			report.append({"label": name, "model": "left out (under a desk, no back)", "fit_cm": -1.0, "points": ids.size()})
			continue
		if ids.size() < MIN_PIECE_POINTS:
			_unfitted(d, ob, replace, tables)
			report.append({"label": name, "model": "catalogue piece (too few scanned points)", "fit_cm": -1.0, "points": ids.size()})
			continue
		var f := ScanFit.new(lp, ln, lc)
		var r := f.fit_piece(ob.cat, dim)
		if r.is_empty() or r.dist * 100.0 > MAX_FIT_CM:
			_unfitted(d, ob, replace, tables)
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
		var item := _clean_piece(ob, r, to_map, d.walls, tables, _piece_colour(f, r, ob))
		if item.is_empty():
			# No clean piece for this kind of thing: RoomPlan's own catalogue piece stays.
			report.append({"label": name, "model": "catalogue piece (no clean model)", "fit_cm": -1.0, "points": ids.size()})
			continue
		if ob.item >= 0:
			replace[ob.item] = item
		else:
			added.append(item)
		fitted += 1
		report.append({"label": r.label, "model": r.model, "fit_cm": snappedf(r.dist * 100.0, 0.1), "points": ids.size()})
	for k in replace:
		d.items[k] = replace[k]
	_join_sofas(d.items + added)
	_match_chairs(d.items + added)
	_kitchen_rows(d.items + added)
	_nightstands(d.items + added)
	_separate(d.items + added)
	for list in [d.items, added]:
		for i in range(list.size() - 1, -1, -1):
			if list[i].get("params", {}).get("kind", "") == "drop":
				list.remove_at(i)

	_desk_chairs(d.items, added, P, C, claimed, d.walls, tables)

	# 3. The things lying around.
	var loose := 0
	var dropped := 0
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
		var held := lo.y < 0.06
		if lo.y >= 0.06:
			for tp in tops:
				if tp[0].has_point(Vector2(c.x, c.z)) and tp[1] <= lo.y + 0.01 and lo.y - tp[1] < 0.08:
					support = tp[1]
					held = true
		# Nothing under it: a picture, a shelf's edge or a lamp the scan caught in part.
		if not held:
			dropped += 1
			continue
		# Thin as a sheet: a floor or wall patch the scan doubled, not a thing.
		if _thickness(P, cl) < MIN_THICKNESS:
			continue
		var r := f.fit_loose(support)
		if r.is_empty():
			continue
		# Only a thing that clearly is a box, a cylinder or a ball becomes one: anything else
		# is left out rather than shown as a lump.
		if not r.model in ["box", "cylinder", "ball"] or r.dist > MAX_LOOSE_DIST \
				or f.covered(r.parts) < MIN_LOOSE_COVER:
			dropped += 1
			continue
		f.colour_parts(r.parts)
		# No photo saw it: a scrap of something else, not a thing worth drawing grey.
		if r.parts[0].get("nocol", false):
			dropped += 1
			continue
		var it := _loose_piece(r.parts[0], origin)
		if it.is_empty():
			dropped += 1
			continue
		added.append(it)
		loose += 1
		report.append({"label": "object", "model": r.model, "fit_cm": snappedf(r.dist * 100.0, 0.1), "points": cl.size()})
	_coffee_tables(d.items, added, P, C, claimed)
	if dropped > 0:
		warnings.append("Left out %d loose things that are no clear box, cylinder or ball, or stand on nothing" % dropped)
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


## How thin a cluster is: its narrowest spread (5th to 95th percentile) over 13 directions.
static func _thickness(P: PackedVector3Array, cl: PackedInt32Array) -> float:
	var thin := INF
	var dirs := []
	for x in [-1, 0, 1]:
		for y in [-1, 0, 1]:
			for z in [-1, 0, 1]:
				var v := Vector3(x, y, z)
				if v != Vector3.ZERO and (x > 0 or (x == 0 and y > 0) or (x == 0 and y == 0 and z > 0)):
					dirs.append(v.normalized())
	for dv in dirs:
		var vals := PackedFloat32Array()
		for i in cl:
			vals.append(P[i].dot(dv))
		vals.sort()
		var a := int(vals.size() * 0.05)
		thin = minf(thin, vals[vals.size() - 1 - a] - vals[a])
	return thin


## The floor material nearest the scanned floor's colour (texture times palette colour).
const FLOORS := {"floor_oak": Color(0.71, 0.54, 0.33), "floor": Color(0.55, 0.38, 0.22), "tile_floor": Color(0.61, 0.61, 0.6),
	"marble": Color(0.92, 0.9, 0.89), "marble_dark": Color(0.21, 0.21, 0.22), "concrete": Color(0.64, 0.63, 0.6)}

static func floor_surface(c: Color) -> String:
	var best := "floor"
	var bd := INF
	for k in FLOORS:
		var f: Color = FLOORS[k]
		var dd := Vector3(f.r - c.r, f.g - c.g, f.b - c.b).length()
		if dd < bd:
			bd = dd
			best = k
	return best


# ---------------------------------------------------------------- clean pieces

## What a scanned piece is drawn as (ScanPieces): [kind, style] for a RoomPlan category,
## the fit's variant name and its size; [] when there is no clean piece for it.
static func _kind(cat: String, model: String, w: float, h: float, d: float) -> Array:
	match cat:
		"sofa":
			return ["sofa", "armchair" if w < 1.2 else ""]
		"chair":
			if model.contains("swivel"):
				return ["chair", "office"]
			return ["chair", "armchair" if model.contains("arms") or w > 0.7 else ""]
		"table":
			if model.contains("round top"):
				return ["table", "coffee_round" if h < 0.45 else "round"]
			if h < 0.5:
				return ["table", "coffee"]
			return ["table", "side" if maxf(w, d) < 0.65 else ""]
		"bed":
			return ["bed", ""]
		"storage":
			if h > 0.68 and h < 0.8 and minf(w, d) >= 0.6 and maxf(w, d) >= 1.0:
				return ["table", "desk"]
			# Open shelves only when tall and standing: a low board or a wall cupboard the
			# scan saw into is drawn with doors.
			if model.begins_with("shelves") and h > 1.2 and maxf(w, d) < 2.5:
				return ["shelf", ""]
			return ["cabinet", ""]
		"television":
			return ["tv", ""]
		"refrigerator":
			return ["fridge", ""]
		"stove", "oven", "dishwasher":
			return ["counter", cat]
		"sink":
			return ["counter", "sink"]  # a wash basin away from a kitchen: see _finish
		"washerDryer":
			return ["washer", ""]
		"toilet":
			return ["toilet", ""]
		"bathtub":
			return ["bathtub", ""]
		"fireplace":
			return ["fireplace", ""]
	return []


## The clean piece for a fitted one: kind from the category and the fit, size from the
## fit's parts, `colour` the main colour of its points (null: none seen). {} when none.
static func _clean_piece(ob: Dictionary, r: Dictionary, to_map: Transform3D, walls: Array, tables: Array,
		colour = null) -> Dictionary:
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for q in r.parts:
		var e := _extent(q)
		lo = lo.min(e[0])
		hi = hi.max(e[1])
	var size := hi - lo
	var kd := _kind(ob.cat, str(r.model), size.x, hi.y, size.z)
	if kd.is_empty():
		return {}
	if kd[0] == "tv":
		return _piece_from_box(ob, walls, tables)  # RoomPlan's box knows a screen best
	if kd[0] in ["counter", "fridge", "washer"]:
		# Kitchen units sit in RoomPlan's row: its box has the heading (a fit in a corner
		# can take the end wall's).
		return _piece_from_box(ob, walls, tables, colour)
	var dim: Vector3 = ob.dim
	var box_bottom: float = ob.xf.origin.y - dim.y / 2.0
	if kd[0] in ["cabinet", "shelf", "fridge", "washer", "fireplace", "counter"] and (size.x * size.z < 0.55 * dim.x * dim.z
			or hi.y < 0.75 * (box_bottom + dim.y) or absf(maxf(0.0, lo.y) - maxf(0.0, box_bottom)) > 0.3):
		# The scan saw only part of it (a fridge's side, a wardrobe's front edge): RoomPlan's
		# box has its size and height.
		return _piece_from_box(ob, walls, tables, colour)
	# The colour most of its points have (a sofa's fabric, not its cushions).
	var c = colour
	var mid: Vector3 = to_map * Vector3((lo.x + hi.x) / 2.0, 0.0, (lo.z + hi.z) / 2.0)
	var x := to_map.basis.x
	var yaw := rad_to_deg(atan2(-x.z, x.x))
	return _finish(kd, Vector3(mid.x, 0.0, mid.z), yaw, size.x, size.z, maxf(0.0, lo.y), hi.y, c, walls, tables)


## The colour most of a piece's points have; a table's from its top alone (what stands on
## a desk, a screen, papers, is not the desk).
static func _piece_colour(f: ScanFit, r: Dictionary, ob: Dictionary) -> Variant:
	var desk: bool = ob.cat == "storage" and _desk_like(ob.dim, ob.xf.origin.y - ob.dim.y / 2.0)
	if r.get("label", "") == "table" or desk:
		var top := -INF
		for q in r.parts:
			top = maxf(top, _extent(q)[1].y)
		var cs := []
		for i in f.pts.size():
			if f.nrm[i].y > 0.8 and absf(f.pts[i].y - top) < 0.04:
				cs.append(f.col[i])
		var c = ScanFit.light_colour(cs) if desk else ScanFit.main_colour(cs)
		if c != null:
			return c
	if ob.cat == "chair" and (str(r.get("model", "")).contains("swivel")
			or _seat_at_table(ob.xf.origin, 0.0, ob.dim.z)[2] == true):
		# An office chair's back, not a cushion on its seat, the desk it stands under or the floor.
		var bottom: float = ob.xf.origin.y - ob.dim.y / 2.0
		var frame := Transform3D(ob.xf.basis, Vector3(ob.xf.origin.x, 0.0, ob.xf.origin.z))
		var cs := []
		for i in f.pts.size():  # the fit's points are in that frame
			if f.pts[i].y > bottom + 0.65 and not _in_table_box(frame * f.pts[i]):
				cs.append(f.col[i])
		var c = ScanFit.main_colour(cs)
		if c != null:
			return c
	return ScanFit.main_colour(Array(f.col))


## Above a table's or desk's plan (+5 cm), at any height: on it or under it.
static func _over_table(p: Vector3) -> bool:
	for tb in _table_boxes:
		var l: Vector3 = tb[0].affine_inverse() * p
		if absf(l.x) < tb[1].x / 2.0 + 0.05 and absf(l.z) < tb[1].z / 2.0 + 0.05:
			return true
	return false


static func _in_table_box(p: Vector3) -> bool:
	for tb in _table_boxes:
		var l: Vector3 = tb[0].affine_inverse() * p
		if absf(l.x) < tb[1].x / 2.0 + 0.02 and absf(l.y) < tb[1].y / 2.0 + 0.02 and absf(l.z) < tb[1].z / 2.0 + 0.02:
			return true
	return false


## RoomPlan's box for a piece the scan can't fit: a clean piece of the box's size.
## Kinds with no clean piece keep RoomPlan's catalogue piece.
static func _unfitted(d: Dictionary, ob: Dictionary, replace: Dictionary, tables: Array) -> void:
	if ob.item < 0:
		return
	var it := _piece_from_box(ob, d.walls, tables)
	if not it.is_empty():
		replace[ob.item] = it


static func _piece_from_box(ob: Dictionary, walls: Array, tables: Array, colour = null) -> Dictionary:
	var dim: Vector3 = ob.dim
	var xf: Transform3D = ob.xf
	var yaw := rad_to_deg(atan2(-xf.basis.x.z, xf.basis.x.x))
	var kd := _kind(ob.cat, "", maxf(dim.x, dim.z), dim.y, minf(dim.x, dim.z))
	if kd.is_empty() or kd[0] == "toilet":
		return {}  # RoomPlan's own piece already is the clean one
	var bottom := maxf(0.0, xf.origin.y - dim.y / 2.0)
	var c = colour
	var mat: String = RoomPlanImport.BOX_MATERIAL.get(ob.cat, "")
	if c == null and mat != "" and not kd[0] in ["cabinet", "shelf", "table"]:
		c = DetailKit.PALETTE[mat][0]
	return _finish(kd, Vector3(xf.origin.x, 0.0, xf.origin.z), yaw, dim.x, dim.z, bottom, bottom + dim.y, c, walls, tables)


static var _table_boxes := []  # [Transform3D, size] of this scan's tables and desks
static var _dining := []  # middles of this scan's RoomPlan tables
static var _kitchen_spots := []  # middles of this scan's stoves, ovens, dishwashers, fridges


## A RoomPlan "storage" box that is a desk: table height, deep, wide, on the floor.
static func _desk_like(dim: Vector3, bottom: float) -> bool:
	return bottom < 0.15 and dim.y > 0.68 and dim.y < 0.8 and minf(dim.x, dim.z) >= 0.6 and maxf(dim.x, dim.z) >= 1.0


static func _near_kitchen(p: Vector3) -> bool:
	for k in _kitchen_spots:
		if Vector2(k.x - p.x, k.z - p.z).length() < 2.0:
			return true
	return false


## Colours for pieces the phone's photos never saw.
const DEFAULT_TINT := {"sofa": Color(0.55, 0.55, 0.53), "chair": Color(0.5, 0.48, 0.45), "table": Color(0.62, 0.45, 0.3),
	"cabinet": Color(0.92, 0.92, 0.9), "shelf": Color(0.92, 0.92, 0.9), "counter": Color(0.95, 0.95, 0.93),
	"fridge": Color(0.92, 0.92, 0.92), "washer": Color(0.95, 0.95, 0.95), "fireplace": Color(0.7, 0.68, 0.64),
	"tv": Color(0.05, 0.05, 0.05), "bed": Color(0.72, 0.72, 0.72)}

## Kinds that stand with their back to a wall, long side across.
const WALL_BACKED := ["sofa", "cabinet", "shelf", "counter", "fridge", "washer", "fireplace", "tv"]


## The rules every clean piece goes through, fitted or not: `w` and `d` along the heading
## `yaw`'s x and z; `bottom` and `top` above the floor; `c` its colour or null.
static func _finish(kd: Array, foot: Vector3, yaw: float, w: float, d: float, bottom: float, top: float, c,
		walls: Array, tables: Array) -> Dictionary:
	var kind: String = kd[0]
	var h := top
	var y := 0.0
	if kind == "shelf" and bottom > 0.3:
		kind = "cabinet"  # shelves above a counter are wall cupboards
		kd = ["cabinet", ""]
	if kind in WALL_BACKED:
		# Long side across, back to the nearer wall (a fit's own front can be a side).
		if d > w * 1.15 or (kind == "tv" and d > w):
			yaw += 90.0
			var t := w
			w = d
			d = t
		yaw = RoomPlanImport._back_to_wall(foot, yaw, d, walls)
	if kind == "bed":
		# Headboard (-z) to the wall, length along z.
		if w > d:
			yaw += 90.0
			var t := w
			w = d
			d = t
		yaw = RoomPlanImport._back_to_wall(foot, yaw, d, walls)
		# The headboard stands in front of the wall, not in it.
		var back_dir := Basis(Vector3.UP, deg_to_rad(yaw)) * Vector3(0, 0, -1)
		var head: Vector3 = foot + back_dir * (d / 2.0 + 0.05)
		var gap := RoomPlanImport._wall_distance(walls, Vector2(head.x, head.z))
		if gap < 0.08:
			foot -= back_dir * (0.08 - gap)
	if kind == "counter" and kd[1] == "sink" and not _near_kitchen(foot):
		# A wash basin: on the wall at the height the scan saw, no cupboard of its own.
		kind = "basin"
		kd = ["basin", ""]
		h = clampf(top, 0.75, 0.95)
		w = maxf(w, 0.4)
		d = maxf(d, 0.35)
		yaw = RoomPlanImport._back_to_wall(foot, yaw, d, walls)
	if kind == "fridge":
		c = Color(0.82, 0.83, 0.84)  # fridges are white or steel; the scan sees their surroundings
	match kind:
		"tv":
			# A screen where the scan saw it, on the wall or a stand; never down to the floor.
			d = 0.06
			h = clampf(top - bottom, 0.25, 1.4)
			y = bottom if bottom > 0.2 else maxf(0.45, top - h)
		"cabinet", "shelf":
			if bottom > 0.3:
				# A wall cupboard: hangs where it is, nothing below it.
				y = bottom
				h = top - bottom
		"counter":
			h = clampf(top, 0.82, 0.95)  # a hood or wall units above are not the counter
		"chair":
			# Chairs at a table face it; a squashed fit keeps a chair's size.
			w = maxf(w, 0.42)
			d = maxf(d, 0.45)
			h = minf(h, 1.0)  # clothes over a chair's back are not the chair
			yaw = RoomPlanImport._face(foot, yaw, tables, walls)
			var seat := _seat_at_table(foot, yaw, d)
			foot = seat[0]
			yaw = seat[1]
			# At a desk an office chair, at a dining table a dining chair, whatever the fit
			# made of it (clothes over a back, a pedestal leg).
			if seat[2] == true:
				kd = ["chair", "office"]
			elif seat[2] == false:
				kd = ["chair", ""]
	if kd[0] == "chair" and kd[1] == "office" and c != null and c.get_luminance() < 0.3:
		c = Color(0.08, 0.08, 0.09)  # a dark office chair is black (a jacket over it isn't)
	if c == null:
		c = DEFAULT_TINT.get(kind, Color(0.6, 0.6, 0.6))
	return _fitted(kd, foot, yaw, Vector3(w, h, d), y, c)


static func _fitted(kd: Array, foot: Vector3, yaw: float, size: Vector3, bottom: float, c: Color) -> Dictionary:
	return {"id": "fitted", "pos": [snappedf(foot.x, 0.001), snappedf(foot.y, 0.001), snappedf(foot.z, 0.001)],
		"yaw": snappedf(wrapf(yaw, -180.0, 180.0), 0.01),
		"params": {"kind": kd[0], "style": kd[1], "w": snappedf(size.x, 0.001), "h": snappedf(size.y, 0.001),
			"d": snappedf(size.z, 0.001), "y": snappedf(bottom, 0.001),
			"tint": [snappedf(c.r, 0.001), snappedf(c.g, 0.001), snappedf(c.b, 0.001)]}}


## A RoomPlan chair mostly inside a desk's plan with no back above 75 cm the scan saw
## outside the desk: something dark under the desk, not a chair.
static func _phantom_chair(ob: Dictionary, P: PackedVector3Array, claimed: PackedByteArray) -> bool:
	var xf: Transform3D = ob.xf
	var dim: Vector3 = ob.dim
	var inside := 0
	for i in 5:
		for j in 5:
			var l := Vector3((i / 4.0 - 0.5) * dim.x, 0, (j / 4.0 - 0.5) * dim.z)
			var p := xf * l
			for tb in _table_boxes:
				if tb[2]:
					var tl: Vector3 = tb[0].affine_inverse() * p
					if absf(tl.x) < tb[1].x / 2.0 and absf(tl.z) < tb[1].z / 2.0:
						inside += 1
						break
	if inside < 13:
		return false
	var bottom := xf.origin.y - dim.y / 2.0
	var back := 0
	var inv := xf.affine_inverse()
	for i in P.size():
		if P[i].y < bottom + 0.75 or P[i].y > bottom + 1.3:
			continue
		var l := inv * P[i]
		if absf(l.x) < dim.x / 2.0 and absf(l.z) < dim.z / 2.0 and not _over_table(P[i]):
			back += 1
	return back < 30


## A chair RoomPlan missed by a desk: a group of points, not part of any piece, within a
## metre of the desk, 40 to 80 cm across, with a seat at 38 to 58 cm and a back to at
## least 85 cm. It becomes an office chair at the desk, coloured by its back.
static func _desk_chairs(items: Array, added: Array, P: PackedVector3Array, C: PackedColorArray,
		claimed: PackedByteArray, walls: Array, tables: Array) -> void:
	var pieces := []
	for it in items + added:
		if it.get("id", "") == "fitted" and not it.params.kind in ["box", "cylinder", "ball", "drop"]:
			pieces.append(it)
	for tb in _table_boxes:
		if not tb[2]:
			continue
		var xf: Transform3D = tb[0]
		var dim: Vector3 = tb[1]
		var inv := xf.affine_inverse()
		var cells := {}
		for i in P.size():
			if claimed[i] != 0 or P[i].y < 0.05 or P[i].y > 1.3:
				continue
			var l := inv * P[i]
			if absf(l.x) > dim.x / 2.0 + 1.0 or absf(l.z) > dim.z / 2.0 + 1.0:
				continue
			if _in_table_box(P[i]) or _in_any(pieces, P[i], 0.08):
				continue
			var key := Vector3i((P[i] / 0.06).floor())
			if not cells.has(key):
				cells[key] = []
			cells[key].append(i)
		var seen := {}
		for k0 in cells:
			if seen.has(k0):
				continue
			seen[k0] = true
			var group := []
			var stack := [k0]
			while not stack.is_empty():
				var k1: Vector3i = stack.pop_back()
				group.append_array(cells[k1])
				for dx in [-1, 0, 1]:
					for dy in [-1, 0, 1]:
						for dz in [-1, 0, 1]:
							var nk: Vector3i = k1 + Vector3i(dx, dy, dz)
							if cells.has(nk) and not seen.has(nk):
								seen[nk] = true
								stack.append(nk)
			if group.size() < 200:
				continue
			var lo := Vector3.INF
			var hi := -Vector3.INF
			var seat := 0
			var cs := []
			for i in group:
				lo = lo.min(P[i])
				hi = hi.max(P[i])
				if P[i].y > 0.38 and P[i].y < 0.58:
					seat += 1
				if P[i].y > 0.65:
					cs.append(C[i])
			var ext := hi - lo
			if ext.x < 0.33 or ext.z < 0.33 or ext.x > 0.8 or ext.z > 0.8 or hi.y < 0.85 or seat < 40:
				continue
			var foot := Vector3((lo.x + hi.x) / 2.0, 0.0, (lo.z + hi.z) / 2.0)
			var taken := false
			for it in pieces:
				if it.params.kind == "chair" and Vector2(it.pos[0] - foot.x, it.pos[2] - foot.z).length() < 0.45:
					taken = true
			if taken:
				continue
			var c = ScanFit.main_colour(cs)
			var chair := _finish(["chair", "office"], foot, 0.0, minf(ext.x, ext.z), minf(ext.x, ext.z), 0.0,
				minf(hi.y, 1.15), c, walls, tables)
			added.append(chair)
			pieces.append(chair)
			for i in group:
				claimed[i] = 1


## A coffee table in front of a sofa: RoomPlan has no such category, and a glass top
## leaves the scan only legs and rails. The scan points 20 cm to 1.4 m in front of a sofa,
## 25 to 60 cm high, make one when they reach a table's height and size; the loose bits
## they made (legs, a rail) go.
static func _coffee_tables(items: Array, added: Array, P: PackedVector3Array, C: PackedColorArray,
		claimed: PackedByteArray) -> void:
	var sofas := []
	for it in items + added:
		if it.get("id", "") == "fitted" and it.params.kind == "sofa":
			sofas.append(it)
	sofas.sort_custom(func(a, b): return a.params.w > b.params.w)
	var pieces := []  # everything fitted that stands: its stray points are its own
	for it in items + added:
		if it.get("id", "") == "fitted" and not it.params.kind in ["box", "cylinder", "ball"]:
			pieces.append(it)
	var made := []
	for so in sofas:
		var bs := Basis(Vector3.UP, deg_to_rad(so.yaw))
		var ps := FpvMap.v3(so.pos)
		# The points in front (not on any other piece), grouped in 6 cm cells: one
		# table, not a lamp or a dining table's leg at the edge of the area.
		var cells := {}
		for i in P.size():
			# Above 25 cm: a cushion or a toy on the floor in front is not the table.
			if claimed[i] != 0 or P[i].y < 0.25 or P[i].y > 0.6:
				continue
			var l: Vector3 = bs.transposed() * (P[i] - ps)
			if absf(l.x) > so.params.w / 2.0 or l.z < so.params.d / 2.0 or l.z > so.params.d / 2.0 + 1.4:
				continue
			if _in_any(pieces, P[i], 0.1, so) or _in_any(sofas, P[i], 0.3, so):
				continue  # another piece; a corner sofa's other side (its seat overhangs its box)
			var key := Vector3i((l / 0.06).floor())
			if not cells.has(key):
				cells[key] = []
			cells[key].append([l, P[i].y, C[i]])
		var groups := []
		var seen := {}
		for k0 in cells:
			if seen.has(k0):
				continue
			seen[k0] = true
			var group := []
			var stack := [k0]
			while not stack.is_empty():
				var k1: Vector3i = stack.pop_back()
				group.append_array(cells[k1])
				for dx in [-1, 0, 1]:
					for dy in [-1, 0, 1]:
						for dz in [-1, 0, 1]:
							var nk: Vector3i = k1 + Vector3i(dx, dy, dz)
							if cells.has(nk) and not seen.has(nk):
								seen[nk] = true
								stack.append(nk)
			groups.append(group)
		# A glass top leaves only legs: the biggest group and every group within 1.2 m of it
		# that is as tall, or is a leg the scan caught only the foot of.
		groups.sort_custom(func(x, y): return x.size() > y.size())
		var best := []
		if not groups.is_empty():
			var c0 := _centroid(groups[0])
			var t0 := _top_y(groups[0])
			for g in groups:
				# Another leg reaches as high as the first (a cushion or a toy doesn't).
				if g.size() >= 8 and _centroid(g).distance_to(c0) < 1.2 and (absf(_top_y(g) - t0) < 0.08 or _post(g)):
					best.append_array(g)
		if best.size() < 30:
			continue
		var xs := PackedFloat32Array()
		var zs := PackedFloat32Array()
		var ys := PackedFloat32Array()
		var cs := []
		for e in best:
			xs.append(e[0].x)
			zs.append(e[0].z)
			ys.append(e[1])
			cs.append(e[2])
		xs.sort()
		zs.sort()
		ys.sort()
		var a := int(xs.size() * 0.02)
		var z := xs.size() - 1 - a
		var w := xs[z] - xs[a]
		var dd := zs[z] - zs[a]
		var h := ys[ys.size() - 1]  # the tallest leg
		# Its top rail is often taken for a loose bit already: reach up the legs' own columns.
		var cols := {}
		for e in best:
			cols[Vector2i(int(floor(e[0].x / 0.06)), int(floor(e[0].z / 0.06)))] = true
		for i in P.size():
			if P[i].y <= h or P[i].y > 0.8:
				continue
			var l2: Vector3 = bs.transposed() * (P[i] - ps)
			if cols.has(Vector2i(int(floor(l2.x / 0.06)), int(floor(l2.z / 0.06)))):
				h = P[i].y
		if dd < 0.3 and zs[a] < so.params.d / 2.0 + 0.8:
			zs[a] = so.params.d / 2.0 + 0.03  # only its far legs seen: it reaches to the sofa
			dd = zs[z] - zs[a]
		if w < 0.4 or dd < 0.3 or h < 0.3 or w > 2.0 or dd > 1.4:
			continue
		var mid: Vector3 = ps + bs * Vector3((xs[a] + xs[z]) / 2.0, 0, (zs[a] + zs[z]) / 2.0)
		var rect := Rect2(Vector2(mid.x, mid.z) - Vector2.ONE * maxf(w, dd) / 2.0, Vector2.ONE * maxf(w, dd))
		var taken := false
		for m in made:
			if m.intersects(rect):
				taken = true
		for it in items:
			if it.get("id", "") == "fitted" and it.params.kind == "table" and rect.has_point(Vector2(it.pos[0], it.pos[2])):
				taken = true
		if taken:
			continue
		# Its legs and rails, shown as loose bits, are the table's.
		for i in range(added.size() - 1, -1, -1):
			var it: Dictionary = added[i]
			if it.params.kind in ["box", "cylinder", "ball"] and rect.grow(0.05).has_point(Vector2(it.pos[0], it.pos[2])):
				added.remove_at(i)
		var c = ScanFit.main_colour(cs)
		# A solid top fills its middle with points at its height; glass leaves it empty.
		var cx := (xs[a] + xs[z]) / 2.0
		var cz := (zs[a] + zs[z]) / 2.0
		var filled := {}
		for e in best:
			if e[1] > h - 0.04 and absf(e[0].x - cx) < w / 2.0 - 0.08 and absf(e[0].z - cz) < dd / 2.0 - 0.08:
				filled[Vector2i(int(floor(e[0].x / 0.1)), int(floor(e[0].z / 0.1)))] = true
		var inner := maxf(1.0, (w - 0.16) * (dd - 0.16) / 0.01)
		var style := "glass" if filled.size() < inner * 0.3 else "coffee"
		if style == "glass":
			w += 0.06  # seen by its legs' middles: the frame reaches past them
			dd += 0.06
			c = Color(0.4, 0.22, 0.13)  # window light bleaches thin legs in the photos: wood
		added.append(_fitted(["table", style], Vector3(mid.x, 0, mid.z), so.yaw, Vector3(w, h, dd), 0.0,
			c if c != null else Color(0.45, 0.33, 0.22)))
		made.append(rect)


## A thin upright group: a table leg (a cushion edge or a toy is wider).
static func _post(g: Array) -> bool:
	var r := Rect2(Vector2(g[0][0].x, g[0][0].z), Vector2.ZERO)
	for e in g:
		r = r.expand(Vector2(e[0].x, e[0].z))
	return r.size.x < 0.12 and r.size.y < 0.12 and _top_y(g) > 0.3


static func _top_y(g: Array) -> float:
	var t := -INF
	for e in g:
		t = maxf(t, e[1])
	return t


static func _centroid(g: Array) -> Vector2:
	var c := Vector2.ZERO
	for e in g:
		c += Vector2(e[0].x, e[0].z)
	return c / maxf(1.0, g.size())


## Is `p` inside any of these pieces' plan outlines grown by `grow`?
static func _in_any(pieces: Array, p: Vector3, grow: float, skip = null) -> bool:
	for it in pieces:
		if it == skip:
			continue
		var l: Vector3 = Basis(Vector3.UP, deg_to_rad(it.yaw)).transposed() * (p - FpvMap.v3(it.pos))
		if absf(l.x) <= it.params.w / 2.0 + grow and absf(l.z) <= it.params.d / 2.0 + grow:
			return true
	return false


## A chair pushed under a table only as far as its seat: its back stays outside the
## table's box (a back through a desk top looks broken).
static func _out_of_tables(foot: Vector3, yaw: float, d: float) -> Vector3:
	return _seat_at_table(foot, yaw, d)[0]


## A chair at a table or desk: facing the table edge nearest to it, out from under it
## but for the front of its seat (12 cm), along that edge. [foot, yaw]; a chair away from
## every table stays as it is.
static func _seat_at_table(foot: Vector3, yaw: float, d: float) -> Array:
	var tuck := 0.12
	for tb in _table_boxes:
		var xf: Transform3D = tb[0]
		var dim: Vector3 = tb[1]
		var l: Vector3 = xf.affine_inverse() * foot
		var hx := dim.x / 2.0
		var hz := dim.z / 2.0
		if absf(l.x) > hx + d or absf(l.z) > hz + d:
			continue
		# The nearest edge: its outward normal in the table's frame.
		var edges := [[hx - l.x, Vector3(1, 0, 0)], [l.x + hx, Vector3(-1, 0, 0)],
			[hz - l.z, Vector3(0, 0, 1)], [l.z + hz, Vector3(0, 0, -1)]]
		var best: Array = edges[0]
		for e in edges:
			if e[0] < best[0]:
				best = e
		var n: Vector3 = best[1]
		var out := l
		if n.x != 0.0:
			out.x = n.x * (hx + d / 2.0 - tuck)
			out.z = clampf(l.z, -hz + 0.2, hz - 0.2) if hz > 0.2 else 0.0
		else:
			out.z = n.z * (hz + d / 2.0 - tuck)
			out.x = clampf(l.x, -hx + 0.2, hx - 0.2) if hx > 0.2 else 0.0
		# Only ever moved away from the table, never pulled in.
		if (l - out).dot(n) > 0.0:
			out = l
		var nw: Vector3 = xf.basis * (-n)
		var face := rad_to_deg(atan2(nw.x, nw.z))
		var p: Vector3 = xf * out
		return [Vector3(p.x, 0.0, p.z), face, tb[2] if tb.size() > 2 else false]
	return [foot, yaw, null]


## No two standing pieces in one another: where two overlap in plan (a fit and a RoomPlan
## box a little off), the smaller moves out the short way. Chairs at tables, a corner
## sofa's sides, a kitchen row's units and hung pieces are left alone.
static func _separate(items: Array) -> void:
	var solid := []
	for it in items:
		if it.get("id", "") != "fitted" or it.params.y > 0.05 or it.params.kind in ["box", "cylinder", "ball", "tv", "drop", "basin"]:
			continue
		solid.append(it)
	for round_i in 2:
		for a in solid:
			for b in solid:
				if is_same(a, b) or a.params.w * a.params.d < b.params.w * b.params.d:
					continue
				var ka: String = a.params.kind
				var kb: String = b.params.kind
				if (ka == "table" and kb == "chair") or (ka == kb and ka in ["sofa", "counter"]):
					continue
				# b's corners in a's frame; two chairs keep a hand's width between them.
				var room := 0.12 if ka == "chair" and kb == "chair" else 0.0
				var inv := Transform3D(Basis(Vector3.UP, deg_to_rad(a.yaw)), FpvMap.v3(a.pos)).affine_inverse()
				var bx := Transform3D(Basis(Vector3.UP, deg_to_rad(b.yaw)), FpvMap.v3(b.pos))
				var lo := Vector2(INF, INF)
				var hi := -lo
				for sx in [-0.5, 0.5]:
					for sz in [-0.5, 0.5]:
						var c: Vector3 = inv * (bx * Vector3(sx * (b.params.w + room), 0, sz * b.params.d))
						lo = lo.min(Vector2(c.x, c.z))
						hi = hi.max(Vector2(c.x, c.z))
				var ox: float = minf(hi.x, a.params.w / 2.0) - maxf(lo.x, -a.params.w / 2.0)
				var oz: float = minf(hi.y, a.params.d / 2.0) - maxf(lo.y, -a.params.d / 2.0)
				if ox <= 0.02 or oz <= 0.02:
					continue
				var mid := (lo + hi) / 2.0
				var move := Vector3.ZERO
				if ox < oz:
					move.x = ox * (1.0 if mid.x >= 0.0 else -1.0)
				else:
					move.z = oz * (1.0 if mid.y >= 0.0 else -1.0)
				var p: Vector3 = FpvMap.v3(b.pos) + Basis(Vector3.UP, deg_to_rad(a.yaw)) * move
				b.pos = [snappedf(p.x, 0.001), 0.0, snappedf(p.z, 0.001)]


## Chairs round one table are one set: the same size and colour (the scan sees each one
## from a different side and measures each a little differently).
static func _match_chairs(items: Array) -> void:
	var sets := {}
	for it in items:
		if it.get("id", "") != "fitted" or it.params.kind != "chair" or it.params.style != "":
			continue
		var p := FpvMap.v3(it.pos)
		var best := -1
		var bd := 1.5
		for i in _dining.size():
			var dd := Vector2(p.x - _dining[i].x, p.z - _dining[i].z).length()
			if dd < bd:
				bd = dd
				best = i
		if best >= 0:
			if not sets.has(best):
				sets[best] = []
			sets[best].append(it)
	for k in sets:
		var group: Array = sets[k]
		if group.size() < 2:
			continue
		for key in ["w", "h", "d"]:
			var v := []
			for it in group:
				v.append(it.params[key])
			v.sort()
			for it in group:
				it.params[key] = v[v.size() / 2]
		var cs := []
		for it in group:
			cs.append(Color(it.params.tint[0], it.params.tint[1], it.params.tint[2]))
		var c := ScanFit.median_colour(cs)
		for it in group:
			it.params.tint = [snappedf(c.r, 0.001), snappedf(c.g, 0.001), snappedf(c.b, 0.001)]


## Kitchen base units side by side along one wall are one row: one heading, one depth,
## backs in a line, one height, one front colour (RoomPlan boxes each unit on its own, a
## little turned and off in height, and the photos see appliance fronts darker). Plain
## cupboards in a row get the worktop; a hob and an oven RoomPlan boxed in one spot are
## one unit. An L kitchen is two rows: units only join when their headings agree.
static func _kitchen_rows(items: Array) -> void:
	var units := []
	for it in items:
		if it.get("id", "") != "fitted" or it.params.y > 0.05:
			continue
		var k: String = it.params.kind
		if k == "counter" or (k == "cabinet" and it.params.h > 0.75 and it.params.h < 1.05
				and _near_kitchen(FpvMap.v3(it.pos))):
			units.append(it)
	# A hob and an oven in one place: one unit (the stove draws both).
	for it in units.duplicate():
		if it.params.style != "oven":
			continue
		for st in units:
			if st.params.style == "stove" and FpvMap.v3(st.pos).distance_to(FpvMap.v3(it.pos)) < 0.35:
				it.params.kind = "drop"
				units.erase(it)
				break
	var group := {}
	for i in units.size():
		group[i] = i
	var find := func(i):
		while group[i] != i:
			i = group[i]
		return i
	for i in units.size():
		for j in range(i + 1, units.size()):
			var a: Dictionary = units[i]
			var b: Dictionary = units[j]
			if absf(wrapf(a.yaw - b.yaw, -180.0, 180.0)) > 30.0:
				continue
			var gap: float = FpvMap.v3(a.pos).distance_to(FpvMap.v3(b.pos)) - (a.params.w + b.params.w) / 2.0
			if gap < 0.25:
				group[find.call(j)] = find.call(i)
	var all_fronts := []
	for it in units:
		if it.params.kind == "cabinet" or it.params.style in ["", "sink"]:
			all_fronts.append(Color(it.params.tint[0], it.params.tint[1], it.params.tint[2]))
	var rows := {}
	for i in units.size():
		var r = find.call(i)
		if not rows.has(r):
			rows[r] = []
		rows[r].append(units[i])
	for r in rows:
		var row: Array = rows[r]
		var yaws := []
		var hs := []
		var ds := []
		var fronts := []
		for it in row:
			yaws.append(wrapf(it.yaw - row[0].yaw, -180.0, 180.0))
			hs.append(it.params.h)
			ds.append(it.params.d)
			if it.params.kind == "cabinet" or it.params.style in ["", "sink"]:
				fronts.append(Color(it.params.tint[0], it.params.tint[1], it.params.tint[2]))
		yaws.sort()
		hs.sort()
		ds.sort()
		var yaw: float = wrapf(row[0].yaw + yaws[yaws.size() / 2], -180.0, 180.0)
		var h: float = clampf(hs[hs.size() / 2], 0.85, 0.95)
		var depth: float = clampf(ds[ds.size() / 2], 0.5, 0.7)
		# One kitchen, one front colour (a corner unit alone in its row too).
		var c := ScanFit.median_colour(all_fronts) if not all_fronts.is_empty() else Color(0.95, 0.95, 0.93)
		# Backs in one line: the median of where each unit's back is.
		var fwd := Basis(Vector3.UP, deg_to_rad(yaw)) * Vector3(0, 0, 1)
		var backs := []
		for it in row:
			backs.append(FpvMap.v3(it.pos).dot(fwd) - it.params.d / 2.0)
		backs.sort()
		var back: float = backs[backs.size() / 2]
		for it in row:
			var p := FpvMap.v3(it.pos)
			p += fwd * (back + depth / 2.0 - p.dot(fwd))
			it.pos = [snappedf(p.x, 0.001), 0.0, snappedf(p.z, 0.001)]
			it.yaw = snappedf(yaw, 0.01)
			it.params.d = snappedf(depth, 0.001)
			it.params.h = snappedf(h, 0.001)
			it.params.tint = [snappedf(c.r, 0.001), snappedf(c.g, 0.001), snappedf(c.b, 0.001)]
			if it.params.kind == "cabinet":
				it.params.kind = "counter"
				it.params.style = ""
		# Small gaps between neighbours (RoomPlan's boxes a few cm short) closed.
		var side := Basis(Vector3.UP, deg_to_rad(yaw)) * Vector3(1, 0, 0)
		row.sort_custom(func(x, y): return FpvMap.v3(x.pos).dot(side) < FpvMap.v3(y.pos).dot(side))
		# A plain unit mostly under a sink or a hob unit is the same unit, boxed twice.
		for it in row.duplicate():
			if it.params.style != "":
				continue
			for o in row:
				if is_same(o, it) or o.params.style == "":
					continue
				var ov: float = minf(FpvMap.v3(it.pos).dot(side) + it.params.w / 2.0, FpvMap.v3(o.pos).dot(side) + o.params.w / 2.0) \
					- maxf(FpvMap.v3(it.pos).dot(side) - it.params.w / 2.0, FpvMap.v3(o.pos).dot(side) - o.params.w / 2.0)
				if ov > 0.5 * minf(it.params.w, o.params.w):
					# The styled one takes the plain one's place and width.
					if it.params.w > o.params.w:
						o.params.w = it.params.w
						o.pos = it.pos
					it.params.kind = "drop"
					row.erase(it)
					break
		for i in row.size() - 1:
			var a: Dictionary = row[i]
			var b: Dictionary = row[i + 1]
			var pa := FpvMap.v3(a.pos)
			var pb := FpvMap.v3(b.pos)
			var g: float = (pb.dot(side) - b.params.w / 2.0) - (pa.dot(side) + a.params.w / 2.0)
			if g > 0.0 and g < 0.2:
				a.params.w = snappedf(a.params.w + g / 2.0, 0.001)
				b.params.w = snappedf(b.params.w + g / 2.0, 0.001)
				pa += side * g / 4.0
				pb -= side * g / 4.0
				a.pos = [snappedf(pa.x, 0.001), 0.0, snappedf(pa.z, 0.001)]
				b.pos = [snappedf(pb.x, 0.001), 0.0, snappedf(pb.z, 0.001)]


## Small stands either side of a bed's head are a pair of bedside tables: open, alike.
static func _nightstands(items: Array) -> void:
	for bed in items:
		if bed.get("id", "") != "fitted" or bed.params.kind != "bed":
			continue
		var bb := Basis(Vector3.UP, deg_to_rad(bed.yaw))
		var pb := FpvMap.v3(bed.pos)
		var pair := []
		for it in items:
			if it.get("id", "") != "fitted" or not it.params.kind in ["table", "cabinet"] or it.params.y > 0.05:
				continue
			if maxf(it.params.w, it.params.d) > 0.7 or it.params.h < 0.3 or it.params.h > 0.9:
				continue
			var l: Vector3 = bb.transposed() * (FpvMap.v3(it.pos) - pb)
			if absf(l.x) > bed.params.w / 2.0 + 0.8 or absf(l.x) < bed.params.w / 2.0 - 0.1 or l.z > -bed.params.d / 2.0 + 0.8:
				continue
			pair.append(it)
		if pair.is_empty():
			continue
		var c := Color(0.93, 0.93, 0.91)
		for it in pair:
			var tc := Color(it.params.tint[0], it.params.tint[1], it.params.tint[2])
			if it.params.kind == "cabinet" and tc.get_luminance() > c.get_luminance() * 0.6:
				c = tc
		var h: float = pair[0].params.h if pair.size() == 1 else (pair[0].params.h + pair[1].params.h) / 2.0
		for it in pair:
			it.params.kind = "cabinet"
			it.params.style = "open"
			it.yaw = bed.yaw
			it.params.w = 0.45
			it.params.d = 0.38
			it.params.h = h
			it.params.tint = [snappedf(c.r, 0.001), snappedf(c.g, 0.001), snappedf(c.b, 0.001)]


## Two sofas meeting are one corner sofa. RoomPlan boxes the two sides of an L sofa on
## their own, often overlapping and the short one turned along the long one: the short
## side is turned across the long one's end, its back to the outside, running from the
## long side's back forward; the long side gives up the end under it. No arms where they
## meet, and the short side is no armchair.
static func _join_sofas(items: Array) -> void:
	var sofas := []
	for it in items:
		if it.get("id", "") == "fitted" and it.params.kind == "sofa":
			sofas.append(it)
	sofas.sort_custom(func(x, y): return x.params.w > y.params.w)
	var used := {}
	for ia in sofas.size():
		var a: Dictionary = sofas[ia]
		if used.has(ia):
			continue
		for ib in range(ia + 1, sofas.size()):
			if used.has(ib):
				continue
			var b: Dictionary = sofas[ib]
			var ba := Basis(Vector3.UP, deg_to_rad(a.yaw))
			var pa := FpvMap.v3(a.pos)
			var l: Vector3 = ba.transposed() * (FpvMap.v3(b.pos) - pa)
			var reach := maxf(b.params.w, b.params.d) / 2.0 + 0.3
			if absf(l.x) > a.params.w / 2.0 + reach or absf(l.z) > a.params.d / 2.0 + reach:
				continue
			if absf(l.x) < a.params.w / 4.0:
				continue  # in front of the middle: two sofas facing, not a corner
			var s := signf(l.x)
			var bd: float = minf(b.params.d, b.params.w)
			var bw: float = maxf(maxf(b.params.w, b.params.d), a.params.d + 0.5)
			var lb := Vector3(s * (a.params.w / 2.0 - bd / 2.0), 0, -a.params.d / 2.0 + bw / 2.0)
			var pb: Vector3 = pa + ba * lb
			b.pos = [snappedf(pb.x, 0.001), 0.0, snappedf(pb.z, 0.001)]
			b.yaw = snappedf(wrapf(a.yaw - s * 90.0, -180.0, 180.0), 0.01)
			b.params.w = snappedf(bw, 0.001)
			b.params.d = snappedf(bd, 0.001)
			b.params.style = ""
			# The short side's end at the long side's back meets it.
			var bx := Basis(Vector3.UP, deg_to_rad(b.yaw)) * Vector3(1, 0, 0)
			var back_end := ba * Vector3(0, 0, -1)
			b.params["arm_r" if bx.dot(back_end) > 0 else "arm_l"] = 0.0
			# The long side stops where the short one starts.
			var aw: float = a.params.w - bd
			var pa2: Vector3 = pa - ba * Vector3(s * bd / 2.0, 0, 0)
			a.pos = [snappedf(pa2.x, 0.001), 0.0, snappedf(pa2.z, 0.001)]
			a.params.w = snappedf(aw, 0.001)
			a.params["arm_l" if s < 0 else "arm_r"] = 0.0
			a.params.style = ""
			b.params.tint = a.params.tint  # one sofa, one fabric (a blanket on one side isn't it)
			used[ib] = true
			break


## A loose thing as a clean box, cylinder or ball; {} when its size is out of range.
static func _loose_piece(q: Dictionary, origin: Vector3) -> Dictionary:
	var e := _extent(q)
	var size: Vector3 = e[1] - e[0]
	var big := maxf(size.x, maxf(size.y, size.z))
	if big < LOOSE_MIN or big > LOOSE_MAX:
		return {}
	# A bar (a table's rail, a radiator pipe) is a piece of something bigger.
	if big > 8.0 * minf(size.x, minf(size.y, size.z)):
		return {}
	# A post on the floor, much taller than wide: the leg of a table the scan didn't box.
	if e[0].y < 0.05 and size.y > 3.0 * maxf(size.x, size.z) and maxf(size.x, size.z) < 0.12:
		return {}
	var c: Color = q.get("c", Color(0.6, 0.6, 0.6))
	var at: Vector3 = origin + q.p
	var bottom: float = e[0].y
	match q.t:
		"box", "rbox":
			var x: Vector3 = q.b.x
			return _fitted(["box", "soft" if q.soft else ""], Vector3(at.x, 0, at.z), rad_to_deg(atan2(-x.z, x.x)),
				q.s, maxf(0.0, bottom), c)
		"cyl":
			var r := (float(q.rad) + float(q.rt)) / 2.0
			return _fitted(["cylinder", ""], Vector3(at.x, 0, at.z), 0.0, Vector3(2 * r, q.h, 2 * r), maxf(0.0, bottom), c)
		"ball":
			return _fitted(["ball", ""], Vector3(at.x, 0, at.z), 0.0, Vector3.ONE * 2.0 * q.rad, maxf(0.0, bottom), c)
	return {}


## A part's corners' bounds in its piece's frame: [lo, hi].
static func _extent(q: Dictionary) -> Array:
	var lo := Vector3.INF
	var hi := -Vector3.INF
	var half := Vector3.ONE * 0.01
	match q.t:
		"box", "rbox":
			half = q.s / 2.0
		"cyl":
			var r := maxf(q.rad, q.rt)
			half = Vector3(r, q.h / 2.0, r)
		"ball":
			half = Vector3.ONE * q.rad
		"hull":
			for v in q.pts:
				lo = lo.min(q.p + v)
				hi = hi.max(q.p + v)
			return [lo, hi]
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var w: Vector3 = q.p + q.b * Vector3(sx * half.x, sy * half.y, sz * half.z)
				lo = lo.min(w)
				hi = hi.max(w)
	return [lo, hi]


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
	var floor_cols := []
	var floor_seen := {}
	var cells := {}
	for i in pos.size():
		var p := pos[i]
		p.y -= floor_at.get(Vector2i(int(floor(p.x / FLOOR_CELL)), int(floor(p.z / FLOOR_CELL))), 0.0)
		if p.y < FLOOR_BAND and p.y > -0.03 and nrm[i].y > 0.9:
			floor_seen[Vector2i(int(floor(p.x / 0.25)), int(floor(p.z / 0.25)))] = true
			if floor_cols.size() < 30000:
				floor_cols.append(mesh.colors[i])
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
	return {"pos": out_p, "nrm": out_n, "col": out_c, "floor": floor_cols, "seen": floor_seen}


const FLOOR_CELL := 0.5


## A wall along the outer edge of the plan's bounds (within 15 cm).
static func _on_edge(walls: Array, a: Vector2, b: Vector2) -> bool:
	var lo := Vector2(INF, INF)
	var hi := -lo
	for w in walls:
		for p in [FpvMap.v2(w.a), FpvMap.v2(w.b)]:
			lo = lo.min(p)
			hi = hi.max(p)
	for axis in [0, 1]:
		for edge in [lo[axis], hi[axis]]:
			if absf(a[axis] - edge) < 0.15 and absf(b[axis] - edge) < 0.15:
				return true
	return false


## Doors and openings to the outside (a balcony door, a window down to the floor) get
## glass: a side of the wall where the scan saw no floor is outside the home.
static func _glaze_outside(d: Dictionary, seen: Dictionary) -> void:
	if seen.is_empty():
		return
	for w in d.walls:
		var a := FpvMap.v2(w.a)
		var b := FpvMap.v2(w.b)
		var along := (b - a).normalized()
		var n := Vector2(-along.y, along.x)
		for o in w.openings:
			if o.type == "window":
				continue
			var mid: Vector2 = a + along * (o.from + o.to) / 2.0
			var sides := 0
			for sgn in [-1.0, 1.0]:
				var q: Vector2 = mid + n * sgn * 0.6
				var c := Vector2i(int(floor(q.x / 0.25)), int(floor(q.y / 0.25)))
				var found := false
				for dx in [-1, 0, 1]:
					for dz in [-1, 0, 1]:
						if seen.has(c + Vector2i(dx, dz)):
							found = true
				if found:
					sides += 1
			# One side seen: outside on the other. Neither (a room the scan has no points in):
			# outside when the wall is on the plan's outer edge.
			if sides == 1 or (sides == 0 and _on_edge(d.walls, a, b)):
				o.type = "window"
				o.bottom = maxf(o.bottom, 0.05)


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
		var found := false  # bins below the map's zero are negative: no -1 for "none"
		var first := 0
		var best := 0
		var best_n := 0
		for b in keys:
			var n: int = h[b] + h.get(b + 1, 0) + h.get(b - 1, 0)
			if not found and (n < 8 or n < peak * 0.15):
				continue
			if not found:
				found = true
				first = b
			if b > first + 3:
				break
			if n > best_n:
				best_n = n
				best = b
		if found:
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
