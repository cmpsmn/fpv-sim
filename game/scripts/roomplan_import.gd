class_name RoomPlanImport
extends RefCounted
## Turns an iPhone LiDAR room scan (Apple RoomPlan) into a map the editor opens.
##
## Input: the JSON that RoomPlan's CapturedRoom (or CapturedStructure, several rooms) writes
## with Swift's JSONEncoder, as a .json file or inside a .zip (the capture bundles of scan
## apps hold it next to photos and meshes; only JSON entries are read, nothing else).
## Each surface and object has
##   dimensions [x, y, z]   metres; a wall is [length, height, ~0], an object its box
##   transform  16 numbers  simd_float4x4, column by column (the last column is the position)
##   category   {"wall": {}}, {"door": {"isOpen": true}}, {"table": {}} ...
##   identifier, parentIdentifier (doors and windows name their wall, iOS 17+)
## ARKit's frame is metric, y up, right handed, like Godot's; only its heading and origin
## are wherever the scan began. So the importer turns the plan until most walls lie along
## x or z, puts the floor at y = 0 and the middle of the walls at the origin.
##
## Out: an fpvmap dictionary (see FpvMap) with walls and their doors, windows and openings,
## each object as a catalogue item sized from its box, and a spawn point in free space.
## RoomPlan knows furniture only as boxes, so sofas, beds and the like become the catalogue's
## pieces at the scanned size and heading; whatever has no piece becomes a plain box of the
## scanned size, so the collision matches the room even where the look does not.

const MAX_SURFACES := 2000
const MAX_OBJECTS := 2000
const MAX_ZIP_ENTRIES := 4000
const WALL_THICK := 0.1


## Is this parsed JSON a RoomPlan room or structure?
static func looks_like_roomplan(v) -> bool:
	if not v is Dictionary:
		return false
	if v.get("format", "") == FpvMap.FORMAT:
		return false
	var walls = v.get("walls", null)
	if walls is Array and not walls.is_empty() and walls[0] is Dictionary and walls[0].has("transform"):
		return true
	var rooms = v.get("rooms", null)
	return rooms is Array and not rooms.is_empty() and looks_like_roomplan(rooms[0])


## Reads a RoomPlan .json, or the first RoomPlan JSON in a .zip. Returns {ok, error, data,
## warnings} like FpvMap.read_file, data being a cleaned fpvmap.
## With `refine` and a LiDAR mesh in the zip (FPV Scan app), ScanRefine fits furniture
## models and the things lying around to it; res.report then lists what it fitted.
static func read_file(path: String, title := "", refine := true) -> Dictionary:
	var res := {"ok": false, "error": "", "data": {}, "warnings": [], "report": []}
	var mesh: ScanMesh = null
	if not FileAccess.file_exists(path):
		res.error = "File not found: %s" % path
		return res
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		res.error = "Cannot open %s" % path
		return res
	var size := f.get_length()
	f.close()
	if size > FpvMap.MAX_FILE_BYTES * 8:
		res.error = "File too big"
		return res
	var parsed = null
	if path.get_extension().to_lower() == "json":
		if size > FpvMap.MAX_JSON_BYTES:
			res.error = "The scan file is too big"
			return res
		parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	else:
		var zip := ZIPReader.new()
		if zip.open(path) != OK:
			res.error = "Not a zip or JSON file"
			return res
		var names := zip.get_files()
		# Most likely names first, then any other JSON entry.
		var jsons := []
		for n in names.slice(0, MAX_ZIP_ENTRIES):
			if n.get_extension().to_lower() == "json" and not n.get_file().begins_with("."):
				jsons.append(n)
		jsons.sort_custom(func(p, q): return _name_rank(p) < _name_rank(q))
		for n in jsons:
			var text := FpvMap._zip_text(zip, n, FpvMap.MAX_JSON_BYTES)
			if text.is_empty():
				continue
			var v = JSON.parse_string(text)
			if looks_like_roomplan(v):
				parsed = v
				break
		# The LiDAR mesh of an FPV Scan capture (ios/), next to the room.
		if refine:
			for n in names.slice(0, MAX_ZIP_ENTRIES):
				if n.get_file().to_lower() == "mesh.ply":
					var bytes := zip.read_file(n)
					if bytes.size() <= ScanMesh.MAX_VERTICES * 40:
						mesh = ScanMesh.new()
						var err := mesh.parse(bytes)
						if err != "":
							res.warnings.append(err)
							mesh = null
					break
		zip.close()
		if parsed == null:
			res.error = "No RoomPlan room scan (JSON) found in the zip"
			return res
	if not looks_like_roomplan(parsed):
		res.error = "This is not a RoomPlan room scan"
		return res
	if title == "":
		title = path.get_file().get_basename().capitalize()
	# With a LiDAR mesh, its floor sets the heights (RoomPlan's can be 10 to 20 cm off).
	var floor_hint := NAN
	if mesh != null and mesh.size() > 0:
		floor_hint = mesh.floor_level()
	var r := from_scan(parsed, title, floor_hint)
	res.warnings.append_array(r.warnings)
	if mesh != null and mesh.size() > 0:
		var rr := ScanRefine.refine(r.data, r.objects, r.xf, mesh)
		res.report = rr.report
		res.warnings.append_array(rr.warnings)
		r.data.description = "Scanned with FPV Scan (iPhone LiDAR); furniture and objects fitted to the scan."
	res.data = FpvMap.clean(r.data, res.warnings)
	res.ok = true
	return res


static func _name_rank(n: String) -> int:
	var s := n.get_file().to_lower()
	if s.contains("capturedroom") or s.contains("structure"):
		return 0
	if s.contains("room"):
		return 1
	return 2


## RoomPlan JSON (already parsed) -> {data: fpvmap dictionary (not yet cleaned), warnings}.
## `floor_hint`: the floor's height in the scan frame when it is known better than from
## RoomPlan's floors and walls (the LiDAR mesh's floor).
static func from_scan(src: Dictionary, title := "Scanned room", floor_hint := NAN) -> Dictionary:
	var warnings := []
	var parts := _gather(src)
	var walls: Array = parts.walls
	if walls.is_empty():
		return {"data": FpvMap.blank(title), "warnings": ["The scan has no walls"]}
	if parts.curved > 0:
		warnings.append("%d curved wall(s) drawn straight" % parts.curved)

	# Floor height: the scanned floors, or else the lowest wall foot.
	var floor_y := INF
	for fl in parts.floors:
		floor_y = minf(floor_y, fl.xf.origin.y)
	if floor_y == INF:
		for w in walls:
			floor_y = minf(floor_y, w.xf.origin.y - w.dim.y / 2.0)
	if not is_nan(floor_hint) and absf(floor_hint - floor_y) < 1.0:
		floor_y = floor_hint

	# Heading: the length-weighted mean wall direction, folded to a quarter turn.
	var s := Vector2.ZERO
	for w in walls:
		var ang := _heading(w.xf)
		s += Vector2(cos(4.0 * ang), sin(4.0 * ang)) * w.dim.x
	var turn := -atan2(s.y, s.x) / 4.0
	var rot := Basis(Vector3.UP, turn)

	# Plan placement: rotate, then centre the walls' bounding box on the origin.
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for w in walls:
		for e in _wall_ends(w):
			var p: Vector3 = rot * e
			lo = lo.min(Vector2(p.x, p.z))
			hi = hi.max(Vector2(p.x, p.z))
	var mid := (lo + hi) / 2.0
	var shift := Vector3(-mid.x, -floor_y, -mid.y)
	var to_map := func(p: Vector3) -> Vector3: return rot * p + shift
	var turn_deg := rad_to_deg(turn)

	var d := FpvMap.blank(title)
	d.description = "Scanned with RoomPlan (iPhone LiDAR)."
	var heights := []
	var by_id := {}
	for w in walls:
		var ends := _wall_ends(w)
		var a: Vector3 = to_map.call(ends[0])
		var b: Vector3 = to_map.call(ends[1])
		# A wall whose foot RoomPlan put below the floor loses that part.
		var foot: float = w.xf.origin.y - w.dim.y / 2.0 - floor_y
		var wall := {"a": [_r(a.x), _r(a.z)], "b": [_r(b.x), _r(b.z)], "height": _r(w.dim.y + minf(foot, 0.0)),
			"thick": WALL_THICK, "y0": _r(maxf(0.0, foot)),
			"material": "wall", "openings": []}
		heights.append(wall.height)
		if w.id != "":
			by_id[w.id] = d.walls.size()
		d.walls.append(wall)
	heights.sort()
	d.editor = {"wall_height": _r(heights[heights.size() / 2])}
	# The shell hugs the walls (FpvMap's own fit adds a metre round the furniture).
	var top := 0.0
	for w in d.walls:
		top = maxf(top, w.y0 + w.height)
	_close_gaps(d.walls)
	# One flat ceiling at the tallest wall: walls a little lower (RoomPlan measures each on
	# its own) go up to it, or sky shows between them and the ceiling.
	for w in d.walls:
		if w.y0 + w.height > 1.2:
			w.height = _r(top - w.y0)
	d.room = {"size": [_r(hi.x - lo.x + WALL_THICK), _r(top), _r(hi.y - lo.y + WALL_THICK)], "center": [0.0, 0.0, 0.0]}

	# Doors, windows and openings cut their wall.
	var lost := 0
	for o in parts.openings:
		var c: Vector3 = to_map.call(o.xf.origin)
		var wi: int = by_id.get(o.parent, -1)
		if wi < 0:
			wi = _nearest_wall(d.walls, Vector2(c.x, c.z), _plan_dir(rot * o.xf.basis.x))
		if wi < 0:
			lost += 1
			continue
		var wall: Dictionary = d.walls[wi]
		var a := Vector2(wall.a[0], wall.a[1])
		var b := Vector2(wall.b[0], wall.b[1])
		var along: float = (Vector2(c.x, c.z) - a).dot((b - a).normalized())
		var bottom: float = c.y - o.dim.y / 2.0 - wall.y0
		var kind: String = o.kind
		if kind == "door" or (kind == "opening" and bottom < 0.15):
			bottom = 0.0
		wall.openings.append({"type": kind, "from": _r(along - o.dim.x / 2.0), "to": _r(along + o.dim.x / 2.0),
			"bottom": _r(maxf(0.0, bottom)), "top": _r(minf(wall.height, bottom + o.dim.y))})
	if lost > 0:
		warnings.append("%d door(s) or window(s) not on any wall, left out" % lost)

	# Objects: catalogue pieces or plain boxes, at the scanned size and heading.
	var tables := []
	for ob in parts.objects:
		if ob.cat == "table":
			tables.append(to_map.call(ob.xf.origin))
	var counts := {}
	var objects := []
	for ob in parts.objects:
		var it := _item(ob, to_map, turn_deg, d.walls, tables, floor_y)
		# Each piece's box in the map frame (upright, its own heading), for ScanRefine.
		var yaw := _heading(ob.xf) + turn
		objects.append({"cat": ob.cat, "dim": ob.dim, "item": d.items.size() if not it.is_empty() else -1,
			"xf": Transform3D(Basis(Vector3.UP, yaw), to_map.call(ob.xf.origin))})
		if it.is_empty():
			continue
		d.items.append(it)
		counts[ob.cat] = counts.get(ob.cat, 0) + 1
	d.spawn = _spawn(d, lo - mid, hi - mid)
	# xf: ARKit's world frame (the scan's) into the map's.
	return {"data": d, "warnings": warnings, "counts": counts, "objects": objects,
		"xf": Transform3D(rot, shift)}


# ---------------------------------------------------------------- reading RoomPlan

## Walls, openings, objects and floors of a room, or of all rooms of a structure.
static func _gather(src: Dictionary) -> Dictionary:
	var out := {"walls": [], "openings": [], "objects": [], "floors": [], "curved": 0}
	var sources := [src]
	if not (src.get("walls", null) is Array and not src.walls.is_empty()) and src.get("rooms", null) is Array:
		sources = src.rooms.slice(0, 64)
	var seen := {}
	for room in sources:
		if not room is Dictionary:
			continue
		for key in ["walls", "doors", "windows", "openings", "objects", "floors"]:
			var list = room.get(key, [])
			if not list is Array:
				continue
			var limit := MAX_OBJECTS if key == "objects" else MAX_SURFACES
			for e in list.slice(0, limit):
				var p := _entry(e)
				if p.is_empty():
					continue
				if p.id != "":
					if seen.has(p.id):
						continue
					seen[p.id] = true
				match key:
					"walls":
						if p.dim.x < 0.05 or p.dim.y < 0.05:
							continue
						if e.get("curve", null) is Dictionary:
							out.curved += 1
						out.walls.append(p)
					"doors", "windows", "openings":
						if p.dim.x < 0.05 or p.dim.y < 0.05:
							continue
						p.kind = {"doors": "door", "windows": "window", "openings": "opening"}[key]
						out.openings.append(p)
					"objects":
						out.objects.append(p)
					"floors":
						out.floors.append(p)
	return out


## One surface or object: {xf, dim, id, parent, cat}, or {} when it is not readable.
static func _entry(e) -> Dictionary:
	if not e is Dictionary:
		return {}
	var xf = _transform(e.get("transform", null))
	var dv = e.get("dimensions", null)
	if xf == null or not dv is Array or dv.size() < 3:
		return {}
	var dim := Vector3.ZERO
	for i in 3:
		if not (dv[i] is float or dv[i] is int):
			return {}
		dim[i] = clampf(absf(float(dv[i])), 0.0, 100.0)
	if not xf.origin.is_finite() or xf.origin.length() > FpvMap.MAX_COORD:
		return {}
	var cat := ""
	var c = e.get("category", null)
	if c is Dictionary and not c.is_empty():
		cat = str(c.keys()[0]).left(40)
	elif c is String:
		cat = c.left(40)
	var parent = e.get("parentIdentifier", "")
	var id = e.get("identifier", "")
	return {"xf": xf, "dim": dim, "id": id if id is String else "", "parent": parent if parent is String else "",
		"cat": cat}


## simd_float4x4 as JSONEncoder writes it: 16 numbers, column by column. Also takes four
## columns as nested arrays, and a row by row list (its position then sits in the 4th column).
static func _transform(v):
	if not v is Array:
		return null
	var m := []
	for x in v:
		if x is Array:
			m.append_array(x)
		else:
			m.append(x)
	if m.size() != 16:
		return null
	for x in m:
		if not (x is float or x is int) or not is_finite(float(x)):
			return null
	# Column by column the bottom row (3, 7, 11) is 0; row by row the position is there.
	var row_major := absf(m[3]) + absf(m[7]) + absf(m[11]) > 1e-4 and absf(m[12]) + absf(m[13]) + absf(m[14]) < 1e-6
	var col := func(i: int) -> Vector3:
		if row_major:
			return Vector3(m[i], m[4 + i], m[8 + i])
		return Vector3(m[4 * i], m[4 * i + 1], m[4 * i + 2])
	var basis := Basis(col.call(0), col.call(1), col.call(2)).orthonormalized()
	return Transform3D(basis, col.call(3))


## Heading of a frame's x axis in the plan, radians, in Godot's yaw sense.
static func _heading(xf: Transform3D) -> float:
	var x := xf.basis.x
	return atan2(-x.z, x.x)


static func _wall_ends(w: Dictionary) -> Array:
	var half: Vector3 = w.xf.basis.x * (w.dim.x / 2.0)
	half.y = 0.0
	var o: Vector3 = w.xf.origin
	return [o - half, o + half]


static func _plan_dir(v: Vector3) -> Vector2:
	var p := Vector2(v.x, v.z)
	return p.normalized() if p.length() > 1e-4 else Vector2.RIGHT


## The wall nearest to `p` that runs along `dir`, within 0.5 m; -1 when there is none.
static func _nearest_wall(walls: Array, p: Vector2, dir: Vector2) -> int:
	var best := -1
	var best_d := 0.5
	for i in walls.size():
		var a := Vector2(walls[i].a[0], walls[i].a[1])
		var b := Vector2(walls[i].b[0], walls[i].b[1])
		if absf((b - a).normalized().dot(dir)) < 0.9:
			continue
		var dd := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
		if dd < best_d:
			best_d = dd
			best = i
	return best


static func _wall_distance(walls: Array, p: Vector2) -> float:
	var best := INF
	for w in walls:
		var a := Vector2(w.a[0], w.a[1])
		var b := Vector2(w.b[0], w.b[1])
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)))
	return best


## A straight wall RoomPlan left a piece out of (a gap under a metre between two walls in
## one line, neither carried on past its end): the piece put back, so no sky shows through.
static func _close_gaps(walls: Array) -> void:
	var ends := []  # [point, wall index, direction away from the wall]
	for i in walls.size():
		var a := Vector2(walls[i].a[0], walls[i].a[1])
		var b := Vector2(walls[i].b[0], walls[i].b[1])
		ends.append([a, i, (a - b).normalized()])
		ends.append([b, i, (b - a).normalized()])
	# An open end: no other wall at it carries on the way this one points (a wall meeting
	# it round a corner doesn't close it).
	var free := []
	for e in ends:
		var open := true
		for f in ends:
			if f[1] != e[1] and e[0].distance_to(f[0]) < 0.15 and (-f[2]).dot(e[2]) > 0.97:
				open = false
				break
		if open:
			free.append(e)
	var used := {}
	var add := []
	for i in free.size():
		for j in range(i + 1, free.size()):
			if used.has(i) or used.has(j) or free[i][1] == free[j][1]:
				continue
			var p: Vector2 = free[i][0]
			var q: Vector2 = free[j][0]
			var g := p.distance_to(q)
			if g < 0.15 or g > 1.0:
				continue
			var dir := (q - p) / g
			# Both walls point at each other along the gap.
			if free[i][2].dot(dir) < 0.97 or free[j][2].dot(-dir) < 0.97:
				continue
			var w: Dictionary = walls[free[i][1]]
			add.append({"a": [_r(p.x), _r(p.y)], "b": [_r(q.x), _r(q.y)], "height": w.height, "thick": w.thick,
				"y0": w.y0, "material": w.material, "openings": []})
			used[i] = true
			used[j] = true
	walls.append_array(add)


# ---------------------------------------------------------------- objects

## Box colour for objects with no catalogue piece.
const BOX_MATERIAL := {
	"storage": "oak", "stove": "steel", "oven": "steel", "dishwasher": "paint_white",
	"washerDryer": "paint_white", "sink": "paint_white", "fireplace": "stone",
	"television": "black", "stairs": "concrete", "refrigerator": "steel",
}


## One RoomPlan object as a catalogue item; {} to leave it out.
static func _item(ob: Dictionary, to_map: Callable, turn_deg: float, walls: Array, tables: Array, floor_y: float) -> Dictionary:
	var c: Vector3 = to_map.call(ob.xf.origin)
	var dim: Vector3 = ob.dim
	if dim.x < 0.03 or dim.y < 0.03 or dim.z < 0.03:
		return {}
	var foot := Vector3(c.x, maxf(0.0, c.y - dim.y / 2.0), c.z)
	var yaw := rad_to_deg(_heading(ob.xf)) + turn_deg
	var wide := maxf(dim.x, dim.z)
	var deep := minf(dim.x, dim.z)
	# The long side along the piece's x: turn a quarter when the scan has it along z.
	var long_yaw := yaw if dim.x >= dim.z else yaw + 90.0
	var on_floor := foot.y < 0.15
	match ob.cat:
		"sofa":
			if on_floor:
				return _piece("sofa", foot, _back_to_wall(foot, long_yaw, deep, walls), {"width": wide})
		"bed":
			if on_floor:
				# Bed: width along x, length along z, headboard (-z) against the wall. The scan's
				# box holds the headboard (9 cm behind the frame); bedside tables are scanned
				# on their own, so the piece brings none.
				var by := _back_to_wall(foot, long_yaw + 90.0, wide, walls)
				var toward_foot := Basis(Vector3.UP, deg_to_rad(by)) * Vector3(0, 0, 0.045)
				return _piece("bed", foot + toward_foot, by, {"width": deep, "length": wide - 0.09, "bedside": 0.0})
		"chair":
			if on_floor:
				return _piece("chair", foot, _face(foot, yaw, tables, walls), {})
		"table":
			if on_floor:
				if dim.y < 0.55:
					return _piece("coffee_table", foot, long_yaw, {"width": wide, "depth": deep})
				return _piece("table", foot, long_yaw, {"width": wide, "depth": deep, "height": dim.y})
		"toilet":
			if on_floor:
				return _piece("toilet", foot, _back_to_wall(foot, yaw, deep, walls), {})
		"bathtub":
			if on_floor and wide > 1.3:
				return _piece("bathtub", foot, long_yaw, {})
		"refrigerator":
			if on_floor and wide < 1.0 and dim.y > 1.5:
				return _piece("fridge", foot, _back_to_wall(foot, yaw, deep, walls), {})
		"storage":
			if on_floor and dim.y > 1.5 and deep > 0.45:
				return _piece("wardrobe", foot, _back_to_wall(foot, long_yaw, deep, walls), {"width": wide, "height": dim.y})
	# Anything else: a box of the scanned size where the scan put it.
	return _piece("block", foot, yaw, {"width": dim.x, "depth": dim.z, "height": dim.y,
		"material": BOX_MATERIAL.get(ob.cat, "concrete")})


static func _piece(id: String, foot: Vector3, yaw: float, params: Dictionary) -> Dictionary:
	for k in params:
		if params[k] is float:
			params[k] = _r(params[k])
	return {"id": id, "pos": [_r(foot.x), _r(foot.y), _r(foot.z)], "yaw": _r(wrapf(yaw, -180.0, 180.0)),
		"params": params}


## Of `yaw` and its half turn, the one whose back (-z) is nearer a wall.
static func _back_to_wall(foot: Vector3, yaw: float, depth: float, walls: Array) -> float:
	var best := yaw
	var best_d := INF
	for y in [yaw, yaw + 180.0]:
		var back := Basis(Vector3.UP, deg_to_rad(y)) * Vector3(0, 0, -depth / 2.0)
		var dd := _wall_distance(walls, Vector2(foot.x + back.x, foot.z + back.z))
		if dd < best_d - 1e-4:
			best_d = dd
			best = y
	return best


## A chair faces the nearest table within 1.5 m (a quarter turn at a time from its
## scanned heading); with none, its back goes to the wall.
static func _face(foot: Vector3, yaw: float, tables: Array, walls: Array) -> float:
	var near: Variant = null
	var nd := 1.5
	for t in tables:
		var dd: float = Vector2(t.x - foot.x, t.z - foot.z).length()
		if dd < nd:
			nd = dd
			near = t
	if near == null:
		return _back_to_wall(foot, yaw, 0.45, walls)
	var to := Vector2(near.x - foot.x, near.z - foot.z).normalized()
	var best := yaw
	var best_dot := -INF
	for q in 4:
		var y := yaw + 90.0 * q
		var f := Basis(Vector3.UP, deg_to_rad(y)) * Vector3(0, 0, 1)
		var dt := Vector2(f.x, f.z).dot(to)
		if dt > best_dot:
			best_dot = dt
			best = y
	return best


# ---------------------------------------------------------------- spawn

## The free floor point farthest from walls and furniture, facing the room's middle.
static func _spawn(d: Dictionary, lo: Vector2, hi: Vector2) -> Dictionary:
	var feet := []
	for it in d.items:
		var size := Vector2(0.6, 0.6)
		var p = it.params
		if p.has("width"):
			size.x = p.width
		if p.has("depth"):
			size.y = p.depth
		elif p.has("length"):
			size.y = p.length
		feet.append([Vector2(it.pos[0], it.pos[2]), maxf(size.x, size.y) / 2.0])
	var best := Vector2.ZERO
	var best_d := -INF
	var step := 0.25
	var x := lo.x + 0.5
	while x <= hi.x - 0.5:
		var z := lo.y + 0.5
		while z <= hi.y - 0.5:
			var p := Vector2(x, z)
			var dd := _wall_distance(d.walls, p)
			for f in feet:
				dd = minf(dd, p.distance_to(f[0]) - f[1])
			# Prefer the middle a little, so ties do not pick a corner.
			dd -= p.length() * 0.02
			if dd > best_d:
				best_d = dd
				best = p
			z += step
		x += step
	var yaw := 0.0
	if best.length() > 0.3:
		# Forward is -z at yaw 0; turn it towards the middle.
		yaw = rad_to_deg(atan2(best.x, best.y))
	return {"pos": [_r(best.x), 0.0, _r(best.y)], "yaw": _r(yaw)}


static func _r(f: float) -> float:
	return snappedf(f, 0.001)
