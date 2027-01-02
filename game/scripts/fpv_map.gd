class_name FpvMap
extends RefCounted
## Maps as data: the .fpvmap format, its safe loader and writer, and the bridge to World.
##
## A .fpvmap file is a zip that holds data only:
##   map.json       the map (below)
##   thumbnail.png  optional preview (under 1 MB)
##   underlay.png   optional floor plan image the editor traced (or .jpg); never required
##   ground.jpg     optional picture draped over the terrain from above (or .png): maps of
##                  real places carry their aerial photo here
## A plain map.json works too (built-in maps ship that way, so their diffs stay readable).
##
## Nothing in a map file is ever handed to Godot's resource loader: no scenes, scripts or
## resources, only JSON and PNG/JPEG decoded from bytes, all with size and count limits.
## Unknown furniture ids and materials are dropped or replaced, numbers are clamped.
##
## map.json, version 1 (lengths in metres, angles in degrees; plan points [x, z]; Godot axes,
## x right, y up, -z forward):
##   format "fpvmap", version 1, title, author, licence, description
##   outdoor: bool (sky and gusts; no ceiling or walls round the map)
##   room: {size [x, y, z], center [x, y, z]}: the simulator's shell (floor, ceiling and four
##       walls you cannot fly through; outdoors only its floor, and an edge far out).
##       Missing: fitted round the walls.
##   surfaces: {floor, ceiling} palette keys; draw_shell: bool (draw the shell's four walls)
##   spawn: {pos [x, y, z], yaw}
##   ambient: 0..2, sun: {from [x, y, z], to [x, y, z], energy} or absent, turbulence_ms
##   lights: [{pos, energy, range}]
##   walls: [{a [x, z], b [x, z], height, thick, y0, material,
##            openings: [{type "door"|"window"|"opening", from, to, bottom, top}]}]
##       from/to: metres along the wall from a.
##   items: [{id (MapCatalogue), pos [x, y, z], yaw, params {}}]
##   shapes: [{type "box"|"rbox"|"cylinder"|"sphere", size [x, y, z] (box), radius, radius_top,
##             height (cylinder), pos, rot [x, y, z], material, color [r, g, b], solid}]
##       type "column": an upright prism over a convex plan polygon, points [[x, z], ...]
##       (3 to 16), from bottom (y) up to tops [y per point] (a planar top that may slope),
##       material, color, top_material, top_color, solid. Buildings of real places are made
##       of these: a roof face is a column's top. Collides as its exact convex hull.
##   terrain: {origin [x, z], cell, nx, nz, heights [(nx + 1) * (nz + 1) numbers, row by row
##       from origin's z], material}: ground that follows a height grid (hills, dips), drawn
##       with ground.jpg when the file has one; collides as two prisms per cell.
##   indoor: [{min [x, y, z], max [x, y, z]}]: still air inside these (houses on outdoor maps)
##   editor: {wall_height, underlay: {metres_per_px, origin [x, z], opacity}} (the editor's
##       own state; origin is where the image's top left corner lies)
## Timed gates are "gate" items, in lap order.

const FORMAT := "fpvmap"
const VERSION := 1
const EXT := "fpvmap"
const USER_DIR := "user://maps"
const BUILTIN_DIR := "res://maps"
## Built-in maps stored as map files (id -> file under BUILTIN_DIR).
const BUILTIN := {"hall": "hall.json"}

# Limits: a map that breaks them is cut down (counts) or refused (sizes).
const MAX_FILE_BYTES := 64 * 1024 * 1024
const MAX_JSON_BYTES := 8 * 1024 * 1024
const MAX_IMAGE_BYTES := 16 * 1024 * 1024
const MAX_IMAGE_PX := 8192
const MAX_WALLS := 4000
const MAX_OPENINGS := 32
const MAX_ITEMS := 4000
const MAX_SHAPES := 20000
const MAX_LIGHTS := 64
const MAX_INDOOR := 32
const MAX_COORD := 2000.0
const MAX_COLUMN_POINTS := 16
## Terrain corners (257 x 257: 256 cells a side).
const MAX_TERRAIN_SIDE := 256
const MAX_TEXT := 200
## Files a .fpvmap may hold; anything else in the zip is ignored.
const ENTRIES := ["map.json", "thumbnail.png", "thumbnail.jpg", "underlay.png", "underlay.jpg", "ground.jpg",
	"ground.png"]


# ---------------------------------------------------------------- new and default

static func blank(title := "My map", outdoor := false) -> Dictionary:
	return {
		"format": FORMAT, "version": VERSION, "title": title, "author": "", "licence": "CC-BY-4.0",
		"description": "", "outdoor": outdoor,
		"surfaces": {"floor": "grass" if outdoor else "floor", "ceiling": "ceiling"},
		"draw_shell": false, "spawn": {"pos": [0.0, 0.0, 0.0], "yaw": 0.0},
		"ambient": 0.5 if outdoor else 0.35, "turbulence_ms": 0.8,
		"lights": [], "walls": [], "items": [], "shapes": [], "indoor": [], "editor": {"wall_height": 2.6},
	}


# ---------------------------------------------------------------- reading

## Reads a .fpvmap (zip) or a map.json. Returns {ok, error, data, warnings, images}:
## data is the cleaned map; images: {"thumbnail": Image, "underlay": Image} when present.
static func read_file(path: String) -> Dictionary:
	var res := {"ok": false, "error": "", "data": {}, "warnings": [], "images": {}}
	if not FileAccess.file_exists(path):
		res.error = "File not found: %s" % path
		return res
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		res.error = "Cannot open %s" % path
		return res
	var size := f.get_length()
	f.close()
	if size > MAX_FILE_BYTES:
		res.error = "File too big (%d MB, the limit is %d MB)" % [size >> 20, MAX_FILE_BYTES >> 20]
		return res
	var json_text := ""
	if path.get_extension().to_lower() == "json":
		if size > MAX_JSON_BYTES:
			res.error = "map.json too big"
			return res
		json_text = FileAccess.get_file_as_string(path)
	else:
		var zip := ZIPReader.new()
		if zip.open(path) != OK:
			res.error = "Not a map file (it should be a .fpvmap zip)"
			return res
		var names := zip.get_files()
		if not "map.json" in names:
			zip.close()
			res.error = "The file has no map.json"
			return res
		for n in names:
			if not n in ENTRIES:
				res.warnings.append("Ignored %s (maps hold data only)" % n.left(80))
		json_text = _zip_text(zip, "map.json", MAX_JSON_BYTES)
		for img_name in ["thumbnail", "underlay", "ground"]:
			for ext in ["png", "jpg"]:
				var entry: String = img_name + "." + ext
				if entry in names:
					var img := _zip_image(zip, entry, ext)
					if img:
						res.images[img_name] = img
					else:
						res.warnings.append("%s is not a readable image" % entry)
		zip.close()
	if json_text.is_empty():
		res.error = "map.json is empty or too big"
		return res
	var parsed = JSON.parse_string(json_text)
	if not parsed is Dictionary:
		res.error = "map.json is not a map (JSON object expected)"
		return res
	if parsed.get("format", "") != FORMAT:
		res.error = "map.json is not an fpvmap (format field)"
		return res
	if int(_num(parsed.get("version", 0), 0, 1000, 0)) > VERSION:
		res.error = "This map needs a newer version of the sim (map format %d)" % int(parsed.version)
		return res
	res.data = clean(parsed, res.warnings)
	if res.images.has("ground"):
		res.data.ground_image = res.images.ground  # drawn on the terrain; never written to map.json
	res.ok = true
	return res


static func _zip_text(zip: ZIPReader, entry: String, limit: int) -> String:
	var bytes := zip.read_file(entry)
	if bytes.size() > limit:
		return ""
	return bytes.get_string_from_utf8()


static func _zip_image(zip: ZIPReader, entry: String, ext: String) -> Image:
	var bytes := zip.read_file(entry)
	if bytes.is_empty() or bytes.size() > MAX_IMAGE_BYTES:
		return null
	return image_from_bytes(bytes, ext)


## Decodes PNG or JPEG bytes (nothing else), refusing huge pictures.
static func image_from_bytes(bytes: PackedByteArray, ext: String) -> Image:
	if bytes.size() > MAX_IMAGE_BYTES:
		return null
	var img := Image.new()
	var err := img.load_png_from_buffer(bytes) if ext == "png" else img.load_jpg_from_buffer(bytes)
	if err != OK or img.get_width() > MAX_IMAGE_PX or img.get_height() > MAX_IMAGE_PX:
		return null
	return img


# ---------------------------------------------------------------- cleaning

## A safe copy of a parsed map: known fields only, numbers clamped, counts limited, unknown
## furniture dropped and unknown materials replaced. Notes go to `warnings`.
static func clean(src: Dictionary, warnings: Array = []) -> Dictionary:
	var d := blank()
	d.title = _text(src.get("title", "Untitled"))
	d.author = _text(src.get("author", ""))
	d.licence = _text(src.get("licence", "CC-BY-4.0"))
	d.description = _text(src.get("description", ""), 2000)
	d.outdoor = src.get("outdoor", false) == true
	var surf = src.get("surfaces", {})
	surf = surf if surf is Dictionary else {}
	d.surfaces = {"floor": _mat(surf.get("floor", "grass" if d.outdoor else "floor"), "floor"),
		"ceiling": _mat(surf.get("ceiling", "ceiling"), "ceiling"),
		"wall": _mat(surf.get("wall", "wall"), "wall")}
	d.draw_shell = src.get("draw_shell", false) == true
	var room = src.get("room", null)
	if room is Dictionary:
		var size := _vec3(room.get("size", null), Vector3(10, 3, 10))
		d.room = {"size": _arr3(size.clamp(Vector3(1, 1, 1), Vector3(1, 1, 1) * MAX_COORD)),
			"center": _arr3(_vec3(room.get("center", null), Vector3.ZERO))}
	var spawn = src.get("spawn", {})
	spawn = spawn if spawn is Dictionary else {}
	d.spawn = {"pos": _arr3(_vec3(spawn.get("pos", null), Vector3.ZERO)), "yaw": _num(spawn.get("yaw", 0), -360, 360, 0)}
	d.ambient = _num(src.get("ambient", d.ambient), 0, 2, d.ambient)
	d.turbulence_ms = _num(src.get("turbulence_ms", 0.8), 0, 5, 0.8)
	var sun = src.get("sun", null)
	if sun is Dictionary:
		d.sun = {"from": _arr3(_vec3(sun.get("from", null), Vector3(5, 10, 5))),
			"to": _arr3(_vec3(sun.get("to", null), Vector3.ZERO)), "energy": _num(sun.get("energy", 1.5), 0, 8, 1.5)}
	for l in _list(src, "lights", MAX_LIGHTS, warnings):
		if l is Dictionary:
			d.lights.append({"pos": _arr3(_vec3(l.get("pos", null), Vector3(0, 2, 0))),
				"energy": _num(l.get("energy", 1), 0, 16, 1), "range": _num(l.get("range", 5), 0.1, 100, 5)})
	for w in _list(src, "walls", MAX_WALLS, warnings):
		if not w is Dictionary:
			continue
		var a := _vec2(w.get("a", null), Vector2.ZERO)
		var b := _vec2(w.get("b", null), Vector2.ZERO)
		var length := a.distance_to(b)
		if length < 0.02:
			continue
		var h := _num(w.get("height", 2.6), 0.05, 50, 2.6)
		var wall := {"a": _arr2(a), "b": _arr2(b), "height": h, "thick": _num(w.get("thick", 0.12), 0.02, 3, 0.12),
			"y0": _num(w.get("y0", 0), -50, 200, 0), "material": _mat(w.get("material", "wall"), "wall"), "openings": []}
		var ops = w.get("openings", [])
		if ops is Array:
			for o in ops.slice(0, MAX_OPENINGS):
				if not o is Dictionary:
					continue
				var from := _num(o.get("from", 0), 0, length, 0)
				var to := _num(o.get("to", 0), 0, length, 0)
				var bottom := _num(o.get("bottom", 0), 0, h, 0)
				var top := _num(o.get("top", h), 0, h, h)
				if to - from < 0.05 or top - bottom < 0.05:
					continue
				var kind: String = o.get("type", "door") if o.get("type", "") in ["door", "window", "opening"] else "door"
				wall.openings.append({"type": kind, "from": from, "to": to, "bottom": bottom, "top": top})
		wall.openings = _no_overlap(wall.openings)
		d.walls.append(wall)
	var dropped := {}
	for it in _list(src, "items", MAX_ITEMS, warnings):
		if not it is Dictionary:
			continue
		var id = it.get("id", "")
		if not (id is String and MapCatalogue.has(id)):
			dropped[str(id).left(40)] = true
			continue
		d.items.append({"id": id, "pos": _arr3(_vec3(it.get("pos", null), Vector3.ZERO)),
			"yaw": _num(it.get("yaw", 0), -360, 360, 0), "params": MapCatalogue.clean_params(id, it.get("params", {}))})
	if not dropped.is_empty():
		warnings.append("Unknown furniture left out: %s" % ", ".join(dropped.keys()))
	for s in _list(src, "shapes", MAX_SHAPES, warnings):
		if not s is Dictionary:
			continue
		var t = s.get("type", "box")
		if not t in ["box", "rbox", "cylinder", "sphere", "column"]:
			continue
		if t == "column":
			var col_shape := _column(s)
			if not col_shape.is_empty():
				d.shapes.append(col_shape)
			continue
		var shape := {"type": t, "pos": _arr3(_vec3(s.get("pos", null), Vector3.ZERO)),
			"rot": _arr3(_vec3(s.get("rot", null), Vector3.ZERO)), "material": _mat(s.get("material", "concrete"), "concrete"),
			"solid": s.get("solid", true) != false}
		match t:
			"box", "rbox":
				shape.size = _arr3(_vec3(s.get("size", null), Vector3.ONE).clamp(Vector3.ONE * 0.001, Vector3.ONE * MAX_COORD))
			"cylinder":
				shape.radius = _num(s.get("radius", 0.2), 0.001, 100, 0.2)
				shape.radius_top = _num(s.get("radius_top", shape.radius), 0.0, 100, shape.radius)
				shape.height = _num(s.get("height", 1), 0.001, MAX_COORD, 1)
			"sphere":
				shape.radius = _num(s.get("radius", 0.2), 0.001, 100, 0.2)
		var col = s.get("color", null)
		if col is Array and col.size() >= 3:
			shape.color = [_num(col[0], 0, 1, 1), _num(col[1], 0, 1, 1), _num(col[2], 0, 1, 1)]
		d.shapes.append(shape)
	var ter := _terrain(src.get("terrain", null), warnings)
	if not ter.is_empty():
		d.terrain = ter
	for z in _list(src, "indoor", MAX_INDOOR, warnings):
		if z is Dictionary:
			var lo := _vec3(z.get("min", null), Vector3.ZERO)
			var hi := _vec3(z.get("max", null), Vector3.ZERO)
			d.indoor.append({"min": _arr3(lo.min(hi)), "max": _arr3(lo.max(hi))})
	var ed = src.get("editor", {})
	if ed is Dictionary:
		d.editor = {"wall_height": _num(ed.get("wall_height", 2.6), 0.5, 20, 2.6)}
		if ed.get("underlay", null) is Dictionary:
			var u: Dictionary = ed.underlay
			d.editor.underlay = {"metres_per_px": _num(u.get("metres_per_px", 0.01), 0.0001, 10, 0.01),
				"origin": _arr2(_vec2(u.get("origin", null), Vector2.ZERO)), "opacity": _num(u.get("opacity", 0.6), 0, 1, 0.6)}
	return d


## A clean column shape, or {} when it is not a convex polygon of 3 to 16 points.
static func _column(s: Dictionary) -> Dictionary:
	var pts = s.get("points", null)
	var tops = s.get("tops", null)
	if not (pts is Array and pts.size() >= 3 and pts.size() <= MAX_COLUMN_POINTS):
		return {}
	var bottom := _num(s.get("bottom", 0), -MAX_COORD, MAX_COORD, 0)
	var flat := _num(s.get("top", bottom + 1.0), -MAX_COORD, MAX_COORD, bottom + 1.0)
	var out_pts := []
	var out_tops := []
	for i in pts.size():
		out_pts.append(_arr2(_vec2(pts[i], Vector2.ZERO)))
		var h = tops[i] if tops is Array and tops.size() == pts.size() else flat
		out_tops.append(_r(_num(h, bottom + 0.01, MAX_COORD, flat)))
	if not _convex(out_pts):
		return {}
	var c := {"type": "column", "points": out_pts, "bottom": _r(bottom), "tops": out_tops,
		"material": _mat(s.get("material", "concrete"), "concrete"), "solid": s.get("solid", true) != false}
	for key in ["color", "top_color"]:
		var col = s.get(key, null)
		if col is Array and col.size() >= 3:
			c[key] = [_num(col[0], 0, 1, 1), _num(col[1], 0, 1, 1), _num(col[2], 0, 1, 1)]
	if s.has("top_material"):
		c.top_material = _mat(s.top_material, c.material)
	return c


## Whether a plan polygon ([[x, z], ...]) is convex and not degenerate (either winding).
static func _convex(pts: Array) -> bool:
	var sign := 0.0
	var area := 0.0
	var n := pts.size()
	for i in n:
		var a := v2(pts[i])
		var b := v2(pts[(i + 1) % n])
		var c := v2(pts[(i + 2) % n])
		var cr := (b - a).cross(c - b)
		area += a.cross(b)
		if absf(cr) < 1e-9:
			continue
		if sign == 0.0:
			sign = signf(cr)
		elif signf(cr) != sign:
			return false
	return absf(area) > 1e-6


## A clean terrain grid, or {} when there is none or it is broken.
static func _terrain(t, warnings: Array) -> Dictionary:
	if not t is Dictionary:
		return {}
	var nx := int(_num(t.get("nx", 0), 0, MAX_TERRAIN_SIDE, 0))
	var nz := int(_num(t.get("nz", 0), 0, MAX_TERRAIN_SIDE, 0))
	var hs = t.get("heights", null)
	if nx < 1 or nz < 1 or not hs is Array or hs.size() != (nx + 1) * (nz + 1):
		warnings.append("The terrain was left out (its height grid does not match nx and nz)")
		return {}
	var heights := []
	heights.resize(hs.size())
	for i in hs.size():
		heights[i] = _r(_num(hs[i], -MAX_COORD, MAX_COORD, 0))
	return {"origin": _arr2(_vec2(t.get("origin", null), Vector2.ZERO)), "cell": _num(t.get("cell", 1), 0.1, 50, 1),
		"nx": nx, "nz": nz, "heights": heights, "material": _mat(t.get("material", "grass"), "grass")}


## Openings sorted along the wall, overlaps trimmed (the wall builder needs them apart).
static func _no_overlap(ops: Array) -> Array:
	ops.sort_custom(func(p, q): return p.from < q.from)
	var out := []
	var end := -1.0
	for o in ops:
		if o.from < end:
			o.from = end
		if o.to - o.from >= 0.05:
			out.append(o)
			end = o.to
	return out


static func _list(src: Dictionary, key: String, limit: int, warnings: Array) -> Array:
	var v = src.get(key, [])
	if not v is Array:
		return []
	if v.size() > limit:
		warnings.append("Only the first %d %s were loaded (of %d)" % [limit, key, v.size()])
		return v.slice(0, limit)
	return v


static func _text(v, limit := MAX_TEXT) -> String:
	return str(v).strip_edges().left(limit) if v is String else ""


static func _num(v, lo: float, hi: float, default: float) -> float:
	if not (v is float or v is int):
		return default
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return default
	return clampf(f, lo, hi)


static func _mat(v, default: String) -> String:
	return v if v is String and DetailKit.PALETTE.has(v) else default


static func _vec3(v, default: Vector3) -> Vector3:
	if not (v is Array and v.size() == 3):
		return default
	return Vector3(_num(v[0], -MAX_COORD, MAX_COORD, default.x), _num(v[1], -MAX_COORD, MAX_COORD, default.y),
		_num(v[2], -MAX_COORD, MAX_COORD, default.z))


static func _vec2(v, default: Vector2) -> Vector2:
	if not (v is Array and v.size() == 2):
		return default
	return Vector2(_num(v[0], -MAX_COORD, MAX_COORD, default.x), _num(v[1], -MAX_COORD, MAX_COORD, default.y))


static func _r(f: float) -> float:
	return snappedf(f, 0.001)


static func _arr3(v: Vector3) -> Array:
	return [_r(v.x), _r(v.y), _r(v.z)]


static func _arr2(v: Vector2) -> Array:
	return [_r(v.x), _r(v.y)]


static func v3(a) -> Vector3:
	return Vector3(a[0], a[1], a[2])


static func v2(a) -> Vector2:
	return Vector2(a[0], a[1])


# ---------------------------------------------------------------- writing

## Writes a map. A path ending in .json gets map.json alone; otherwise a .fpvmap zip with
## the thumbnail and, only when `underlay` is given, the floor plan image.
static func write_file(path: String, data: Dictionary, thumbnail: Image = null, underlay: Image = null,
		ground: Image = null) -> Error:
	var d := clean(data)
	d.collision_hash = collision_hash(to_world_map(d))
	var text := to_json(d)
	if path.get_extension().to_lower() == "json":
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return FileAccess.get_open_error()
		f.store_string(text + "\n")
		f.close()
		return OK
	var tmp := path + ".part"
	var zip := ZIPPacker.new()
	var err := zip.open(tmp)
	if err != OK:
		return err
	zip.start_file("map.json")
	zip.write_file(text.to_utf8_buffer())
	zip.close_file()
	if thumbnail:
		var t := thumbnail.duplicate() as Image
		if t.get_width() > 640:
			t.resize(640, int(640.0 * t.get_height() / t.get_width()), Image.INTERPOLATE_LANCZOS)
		zip.start_file("thumbnail.png")
		zip.write_file(t.save_png_to_buffer())
		zip.close_file()
	if underlay:
		zip.start_file("underlay.png")
		zip.write_file(underlay.save_png_to_buffer())
		zip.close_file()
	if ground == null:
		ground = data.get("ground_image", null)
	if ground:
		zip.start_file("ground.jpg")
		zip.write_file(ground.save_jpg_to_buffer(0.9))
		zip.close_file()
	zip.close()
	DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(tmp, path)


## JSON with one line per wall, item or shape: small, and readable in a diff.
static func to_json(d: Dictionary) -> String:
	var lines := PackedStringArray()
	var keys := d.keys()
	for i in keys.size():
		var key: String = keys[i]
		var v = d[key]
		var row := "\t%s: " % JSON.stringify(key)
		if v is Array and not v.is_empty() and v[0] is Dictionary:
			var parts := PackedStringArray()
			for e in v:
				parts.append("\t\t" + JSON.stringify(e, "", false))
			row += "[\n" + ",\n".join(parts) + "\n\t]"
		else:
			row += JSON.stringify(v, "", false)
		lines.append(row + ("," if i < keys.size() - 1 else ""))
	return "{\n" + "\n".join(lines) + "\n}"


# ---------------------------------------------------------------- the user's maps

## Every map the player can fly: built-in ids first, then "user/<name>" for files in
## user://maps.
static func user_maps() -> Array:
	var out := []
	var dir := DirAccess.open(USER_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		if f.get_extension() == EXT:
			out.append("user/" + f.get_basename())
	out.sort()
	return out


static func user_path(id: String) -> String:
	return USER_DIR.path_join(id.trim_prefix("user/") + "." + EXT)


## A file name from a title: letters, digits and dashes.
static func slug(title: String) -> String:
	var s := ""
	for c in title.to_lower().strip_edges():
		s += c if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") else "-"
	while s.contains("--"):
		s = s.replace("--", "-")
	s = s.trim_prefix("-").trim_suffix("-").left(48)
	return s if s != "" else "map"


## A free id for a new user map called `title`.
static func new_user_id(title: String) -> String:
	DirAccess.make_dir_recursive_absolute(USER_DIR)
	var base := slug(title)
	var id := "user/" + base
	var n := 2
	while FileAccess.file_exists(user_path(id)):
		id = "user/%s-%d" % [base, n]
		n += 1
	return id


## Imports a map file into the player's maps (checked first). Returns {ok, error, id, warnings}.
static func import_file(src: String) -> Dictionary:
	var r := read_file(src)
	if not r.ok:
		return {"ok": false, "error": r.error, "id": "", "warnings": r.warnings}
	var id := new_user_id(r.data.title)
	var err := write_file(user_path(id), r.data, r.images.get("thumbnail", null), r.images.get("underlay", null),
		r.images.get("ground", null))
	if err != OK:
		return {"ok": false, "error": "Could not save the map (%s)" % error_string(err), "id": "", "warnings": r.warnings}
	return {"ok": true, "error": "", "id": id, "warnings": r.warnings}


## Reads a built-in or user map by id; {} when it is missing or broken.
static func load_id(id: String) -> Dictionary:
	var path := ""
	if id.begins_with("user/"):
		path = user_path(id)
	elif BUILTIN.has(id):
		path = BUILTIN_DIR.path_join(BUILTIN[id])
	if path == "":
		return {}
	var r := read_file(path)
	if not r.ok:
		push_warning("Map %s: %s" % [id, r.error])
		return {}
	return r.data


static func title_of(id: String) -> String:
	var d := load_id(id)
	return d.get("title", id)


# ---------------------------------------------------------------- into the game

## The room the walls stand in: their bounding box (outdoors with a margin), or the map's
## own room when it gives one. Returns [size, center].
static func room_of(d: Dictionary) -> Array:
	if d.has("room"):
		return [v3(d.room.size), v3(d.room.center)]
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var top := 0.0
	for w in d.walls:
		for p in [v2(w.a), v2(w.b)]:
			lo = lo.min(p - Vector2.ONE * w.thick / 2.0)
			hi = hi.max(p + Vector2.ONE * w.thick / 2.0)
		top = maxf(top, w.y0 + w.height)
	for it in d.items:
		var p := v3(it.pos)
		lo = lo.min(Vector2(p.x, p.z) - Vector2.ONE)
		hi = hi.max(Vector2(p.x, p.z) + Vector2.ONE)
	var sp := v3(d.spawn.pos)
	lo = lo.min(Vector2(sp.x, sp.z) - Vector2.ONE)
	hi = hi.max(Vector2(sp.x, sp.z) + Vector2.ONE)
	if d.has("terrain"):
		var t: Dictionary = d.terrain
		lo = lo.min(v2(t.origin))
		hi = hi.max(v2(t.origin) + Vector2(t.nx, t.nz) * t.cell)
		for h in t.heights:
			top = maxf(top, h)
	for s in d.shapes:
		if s.type == "column":
			for h in s.tops:
				top = maxf(top, h)
	if d.outdoor:
		lo -= Vector2.ONE * 5.0
		hi += Vector2.ONE * 5.0
		top = maxf(top + 10.0, 30.0)
	elif top <= 0.0:
		top = 2.6
	var size := Vector3(hi.x - lo.x, top, hi.y - lo.y)
	var c := (lo + hi) / 2.0
	return [size, Vector3(c.x, 0, c.y)]


## The ceiling height of an indoor map (hanging lamps hang from it).
static func ceiling_of(d: Dictionary) -> float:
	return room_of(d)[0].y


## The map in World's format, with its collision boxes and gates collected.
static func to_world_map(d: Dictionary) -> Dictionary:
	var k := DetailKit.new()
	var gates := []
	build(k, d, gates)
	var room := room_of(d)
	var indoor := []
	for z in d.indoor:
		indoor.append(AABB(v3(z.min), v3(z.max) - v3(z.min)))
	return {
		"room": room[0], "center": room[1], "boxes": k.boxes, "pad": false, "fpvmap": d,
		"outdoor": d.outdoor, "indoor": indoor, "gates": gates, "turbulence_ms": d.turbulence_ms,
		"spawn": v3(d.spawn.pos), "spawn_yaw": d.spawn.yaw, "title": d.title,
		"floor": d.surfaces.floor, "wall": "wall", "ceiling": d.surfaces.ceiling, "lights": [], "ambient": d.ambient,
	}


## Draws (or, with a collect-only kit, just collects) the whole map.
static func build(k: DetailKit, d: Dictionary, gates: Array = []) -> void:
	var room := room_of(d)
	var size: Vector3 = room[0]
	var c: Vector3 = room[1]
	if d.outdoor:
		k.box(Vector3(size.x + 400, 0.1, size.z + 400), c + Vector3(0, -0.05, 0), d.surfaces.floor, Vector3.ZERO, false)
	else:
		k.box(Vector3(size.x, 0.1, size.z), c + Vector3(0, -0.05, 0), d.surfaces.floor, Vector3.ZERO, false)
		k.box(Vector3(size.x, 0.1, size.z), c + Vector3(0, size.y + 0.05, 0), d.surfaces.ceiling, Vector3.ZERO, false)
		if d.draw_shell:
			var hx := size.x / 2.0
			var hz := size.z / 2.0
			for s in [[Vector3(size.x, size.y, 0.1), Vector3(0, size.y / 2, -hz - 0.05)],
					[Vector3(size.x, size.y, 0.1), Vector3(0, size.y / 2, hz + 0.05)],
					[Vector3(0.1, size.y, size.z), Vector3(-hx - 0.05, size.y / 2, 0)],
					[Vector3(0.1, size.y, size.z), Vector3(hx + 0.05, size.y / 2, 0)]]:
				k.box(s[0], c + s[1], d.surfaces.get("wall", "wall"), Vector3.ZERO, false)
	for w in d.walls:
		var ops := []
		for o in w.openings:
			ops.append([o.from, o.to, o.bottom, o.top])
		k.wall(v2(w.a), v2(w.b), w.height, w.material, ops, true, w.thick, w.y0)
	for s in d.shapes:
		var col = Color(s.color[0], s.color[1], s.color[2]) if s.has("color") else null
		var pos := v3(s.pos) if s.has("pos") else Vector3.ZERO
		var rot := v3(s.rot) if s.has("rot") else Vector3.ZERO
		match s.type:
			"box":
				if col == null:
					k.box(v3(s.size), pos, s.material, rot, s.solid)
				else:
					k.rbox(v3(s.size), pos, s.material, 0.0, rot, s.solid, col)
			"rbox":
				k.rbox(v3(s.size), pos, s.material, 0.02, rot, s.solid, col)
			"cylinder":
				k.cyl(s.radius_top, s.radius, s.height, pos, s.material, rot, s.solid)
			"sphere":
				k.ball(s.radius, pos, s.material, Vector3.ONE, rot, s.solid)
			"column":
				var pts := PackedVector2Array()
				for p in s.points:
					pts.append(v2(p))
				var tc = Color(s.top_color[0], s.top_color[1], s.top_color[2]) if s.has("top_color") else null
				k.column(pts, s.bottom, PackedFloat32Array(s.tops), s.material, col, s.get("top_material", ""),
					tc, s.solid)
	if d.has("terrain"):
		var t: Dictionary = d.terrain
		k.terrain(v2(t.origin), t.cell, t.nx, t.nz, PackedFloat32Array(t.heights), t.material,
			d.get("ground_image", null))
	var ceiling := size.y
	for it in d.items:
		MapCatalogue.build(k, it.id, v3(it.pos), it.yaw, it.params, ceiling, gates)
	for l in d.lights:
		k.lamp(v3(l.pos), l.energy, l.range)
	if d.outdoor:
		k.outdoor_environment(d.sun.energy if d.has("sun") else 1.6)
	else:
		if d.has("sun"):
			k.sun(v3(d.sun.from), v3(d.sun.to), d.sun.energy)
		elif d.lights.is_empty() and not _has_lamp(d):
			# No light at all: a soft ceiling light in the middle, so it is never black.
			k.lamp(c + Vector3(0, size.y - 0.3, 0), 1.2, maxf(size.x, size.z))
		k.environment(d.ambient)
		if k.reflection_probe:
			k.reflection_probe.size = size
			k.reflection_probe.position = c + Vector3(0, size.y / 2, 0)


static func _has_lamp(d: Dictionary) -> bool:
	for it in d.items:
		if it.id in ["floor_lamp", "pendant", "chandelier", "street_lamp"]:
			return true
	return false


## A stamp of the map's physics: the collision shapes rounded to a millimetre. Leaderboards
## and ghost runs keep it, so a time counts only on the exact same map.
static func collision_hash(world_map: Dictionary) -> String:
	var rows := PackedStringArray()
	var cb := World.collision_boxes(world_map)
	for i in cb[0].size():
		var q: Quaternion = cb[2][i]
		if q.w < 0.0 or (q.w == 0.0 and q.y < 0.0):
			q = -q  # the same turn either way
		rows.append("%.3f,%.3f,%.3f|%.3f,%.3f,%.3f|%.4f,%.4f,%.4f,%.4f|%d|%.3f,%.3f" % [
			cb[0][i].x, cb[0][i].y, cb[0][i].z, cb[1][i].x, cb[1][i].y, cb[1][i].z,
			q.x, q.y, q.z, q.w, cb[3][i], cb[4][i].x, cb[4][i].y])
		if cb.size() > 5 and cb[5][i] is PackedVector3Array:
			for v in cb[5][i]:
				rows[-1] += "|%.3f,%.3f,%.3f" % [v.x, v.y, v.z]  # convex hull points
	return "\n".join(rows).sha256_text().left(16)
