class_name ScanParts
extends RefCounted
## The "scanned" map piece: a piece fitted to a room scan (ScanRefine), stored as its own
## list of simple parts in its own frame, so it can be moved, turned and deleted in the
## editor like any catalogue piece. Its params:
##   label   what it is ("chair", "table", "object" ...)
##   model   the model that fitted best ("table round top, pedestal" ...)
##   fit_cm  mean distance from the scanned points to the model, centimetres
##   parts   [{t: "box"|"rbox"|"cyl"|"ball"|"hull", p [x, y, z] (centre), r [x, y, z] (degrees),
##            s [x, y, z] (box), rad, rt, h (cylinder: bottom and top radius, height; ball: rad),
##            pts [[x, y, z]] (hull corners, relative to p), c [r, g, b], m: "scan"|"scan_soft"}]
## Everything is clamped and counted like the rest of a map file.

const MAX_PARTS := 64
const MAX_HULL_POINTS := 64
const MATERIALS := ["scan", "scan_soft"]


## A fitted part (ScanFit's dictionaries) as map data.
static func to_data(q: Dictionary) -> Dictionary:
	var c: Color = q.get("c", Color(0.6, 0.6, 0.6))
	var out := {"t": q.t, "p": _a(q.p), "c": [_r(c.r), _r(c.g), _r(c.b)], "m": "scan_soft" if q.get("soft", false) else "scan"}
	var b: Basis = q.get("b", Basis.IDENTITY)
	if not b.is_equal_approx(Basis.IDENTITY):
		out.r = _a(b.get_euler() * (180.0 / PI))
	match q.t:
		"box", "rbox":
			out.s = _a(q.s)
		"cyl":
			out.rad = _r(q.rad)
			out.rt = _r(q.rt)
			out.h = _r(q.h)
		"ball":
			out.rad = _r(q.rad)
		"hull":
			var pts := []
			for v in q.pts:
				pts.append(_a(v))
			out.pts = pts
	return out


## Cleans a scanned piece's params read from a file.
static func clean(params) -> Dictionary:
	var src: Dictionary = params if params is Dictionary else {}
	var out := {"label": str(src.get("label", "scanned")).left(40), "model": str(src.get("model", "")).left(80),
		"fit_cm": FpvMap._num(src.get("fit_cm", 0.0), 0.0, 100.0, 0.0), "parts": []}
	var parts = src.get("parts", [])
	if not parts is Array:
		return out
	for q in parts.slice(0, MAX_PARTS):
		if not q is Dictionary:
			continue
		var t = q.get("t", "")
		if not t in ["box", "rbox", "cyl", "ball", "hull"]:
			continue
		var p := {"t": t, "p": FpvMap._arr3(FpvMap._vec3(q.get("p", null), Vector3.ZERO).clamp(-Vector3.ONE * 20, Vector3.ONE * 20)),
			"m": q.get("m", "scan") if q.get("m", "") in MATERIALS else "scan"}
		if q.has("r"):
			p.r = FpvMap._arr3(FpvMap._vec3(q.r, Vector3.ZERO).clamp(-Vector3.ONE * 360, Vector3.ONE * 360))
		var c = q.get("c", null)
		p.c = [0.6, 0.6, 0.6]
		if c is Array and c.size() >= 3:
			p.c = [FpvMap._num(c[0], 0, 1, 0.6), FpvMap._num(c[1], 0, 1, 0.6), FpvMap._num(c[2], 0, 1, 0.6)]
		match t:
			"box", "rbox":
				p.s = FpvMap._arr3(FpvMap._vec3(q.get("s", null), Vector3.ONE * 0.1).clamp(Vector3.ONE * 0.003, Vector3.ONE * 10))
			"cyl":
				p.rad = FpvMap._num(q.get("rad", 0.05), 0.002, 5, 0.05)
				p.rt = FpvMap._num(q.get("rt", p.rad), 0.0, 5, p.rad)
				p.h = FpvMap._num(q.get("h", 0.1), 0.003, 10, 0.1)
			"ball":
				p.rad = FpvMap._num(q.get("rad", 0.05), 0.005, 5, 0.05)
			"hull":
				var pts := []
				var given = q.get("pts", [])
				if given is Array:
					for v in given.slice(0, MAX_HULL_POINTS):
						pts.append(FpvMap._arr3(FpvMap._vec3(v, Vector3.ZERO).clamp(-Vector3.ONE * 10, Vector3.ONE * 10)))
				if pts.size() < 4:
					continue
				p.pts = pts
		out.parts.append(p)
	return out


## Draws a scanned piece (its floor point `pos`, heading `yaw` degrees) through the kit.
static func build(k: DetailKit, pos: Vector3, yaw: float, params: Dictionary) -> void:
	k.place(pos, yaw)
	for q in params.get("parts", []):
		var c := Color(q.c[0], q.c[1], q.c[2])
		var p := FpvMap.v3(q.p)
		var r := FpvMap.v3(q.get("r", [0, 0, 0]))
		match q.t:
			"box":
				k.rbox(FpvMap.v3(q.s), p, q.m, 0.0, r, true, c)
			"rbox":
				var s := FpvMap.v3(q.s)
				k.rbox(s, p, q.m, minf(0.03, minf(s.x, minf(s.y, s.z)) * 0.3), r, true, c)
			"cyl":
				k.cyl(q.rt, q.rad, q.h, p, q.m, r, true, true, c)
			"ball":
				k.ball(q.rad, p, q.m, Vector3.ONE, r, true, c)
			"hull":
				var pts := PackedVector3Array()
				for v in q.pts:
					pts.append(FpvMap.v3(v))
				k.hull(pts, p, q.m, c)
	k.unplace()


static func _a(v: Vector3) -> Array:
	return [_r(v.x), _r(v.y), _r(v.z)]


static func _r(f: float) -> float:
	return snappedf(f, 0.001)
