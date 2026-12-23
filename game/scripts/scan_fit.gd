class_name ScanFit
extends RefCounted
## Fits furniture models to the scanned points of one piece, and simple shapes to the
## things lying around.
##
## A model is a list of parts (boxes, rounded boxes, cylinders, balls, convex hulls), in the
## piece's own frame: floor at y = 0, the piece's middle at x = z = 0. Each kind of piece
## (table, chair, sofa, bed, cabinet) is a family of such models driven by a few numbers
## (seat height, leg spacing, back tilt ...) and a few variants (four legs or a pedestal,
## round or square legs, with or without arms). Fitting:
##   1. measure: first guesses from the points (the seat is the densest level surface at
##      seat height, legs are the point clusters below it, the back is where points rise
##      above the seat ...), which also picks the likely variants;
##   2. refine: for each variant, a pattern search moves every number until the model and
##      the scan match best, and the best variant wins.
## The match ("error") is the mean distance from the scanned points to the model's surface,
## plus a smaller share of the distance from the model's surface to the nearest scanned
## point (so a leg where the scan saw none costs), plus a little per part (so a simpler
## model wins a tie).
##
## Parts as dictionaries: {t: "box"|"rbox"|"cyl"|"ball"|"hull", p: centre Vector3,
## b: Basis, s: size (box), rad, rt, h (cyl: bottom and top radius, height), pts (hull,
## relative to p), role: a name (seat, leg, ...), soft: fabric look}.

const CAP := 0.08          # a point farther than this from the model counts this much
const COVER_W := 0.5       # weight of the model-to-scan distance
const COVER_CAP := 0.06
const PART_COST := 0.0004  # metres of error per part
const GRID := 0.03         # cell of the scan's distance grid
const MAX_FIT_POINTS := 450
const MAX_HULL_POINTS := 40

var pts := PackedVector3Array()   # all points of the piece, local frame
var nrm := PackedVector3Array()
var col := PackedColorArray()
var sub := PackedVector3Array()   # the points the error is measured on
var _grid := PackedFloat32Array()
var _g_lo := Vector3.ZERO
var _g_n := Vector3i.ZERO
var rng := RandomNumberGenerator.new()
## How far the points have been turned about y (radians) to square the piece up and put
## its back at -z: the piece's own frame is the input frame turned back by this.
var spin := 0.0


func _init(p: PackedVector3Array, n: PackedVector3Array, c: PackedColorArray) -> void:
	# Own copies: the fit turns its points, the caller keeps its own.
	pts = p.duplicate()
	nrm = n.duplicate()
	col = c
	rng.seed = 1234
	if pts.size() <= MAX_FIT_POINTS:
		sub = pts
	else:
		var idx := range(pts.size())
		for i in range(idx.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var t = idx[i]
			idx[i] = idx[j]
			idx[j] = t
		for i in MAX_FIT_POINTS:
			sub.append(pts[idx[i]])
	_build_grid()


# ---------------------------------------------------------------- distances

static func sdf_part(q: Dictionary, x: Vector3) -> float:
	match q.t:
		"box", "rbox":
			var l: Vector3 = q.b.transposed() * (x - q.p)
			var d: Vector3 = l.abs() - q.s / 2.0
			return Vector3(maxf(d.x, 0), maxf(d.y, 0), maxf(d.z, 0)).length() + minf(maxf(d.x, maxf(d.y, d.z)), 0.0)
		"cyl":
			var l: Vector3 = q.b.transposed() * (x - q.p)
			var h: float = q.h
			var k := clampf((l.y + h / 2.0) / h, 0.0, 1.0)
			var r: float = lerpf(q.rad, q.rt, k)
			var dr := Vector2(l.x, l.z).length() - r
			var dy := absf(l.y) - h / 2.0
			return Vector2(maxf(dr, 0), maxf(dy, 0)).length() + minf(maxf(dr, dy), 0.0)
		"ball":
			return (x - q.p).length() - q.rad
		"hull":
			var m := -INF
			for pl in q.planes:
				m = maxf(m, pl.distance_to(x - q.p))
			return m
	return INF


static func sdf(parts: Array, x: Vector3) -> float:
	var m := INF
	for q in parts:
		m = minf(m, sdf_part(q, x))
	return m


func _build_grid() -> void:
	if pts.is_empty():
		return
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = lo.min(p)
		hi = hi.max(p)
	lo -= Vector3.ONE * 0.2
	hi += Vector3.ONE * 0.2
	_g_lo = lo
	_g_n = Vector3i(ceili((hi.x - lo.x) / GRID), ceili((hi.y - lo.y) / GRID), ceili((hi.z - lo.z) / GRID))
	var n := _g_n.x * _g_n.y * _g_n.z
	if n > 600_000:
		_g_n = Vector3i.ZERO
		return
	_grid.resize(n)
	_grid.fill(99.0)
	var queue := PackedInt32Array()
	for p in pts:
		var c := Vector3i(((p - lo) / GRID).floor())
		var i := (c.y * _g_n.z + c.z) * _g_n.x + c.x
		if _grid[i] != 0.0:
			_grid[i] = 0.0
			queue.append(i)
	# Breadth first over the 26 neighbours: distance in cells (Chebyshev), up to 3 cells.
	var head := 0
	var sx := _g_n.x
	var sxz := _g_n.x * _g_n.z
	while head < queue.size():
		var i := queue[head]
		head += 1
		var d := _grid[i] + 1.0
		if d > 3.0:
			continue
		var x := i % sx
		var z := (i / sx) % _g_n.z
		var y := i / sxz
		for dy in [-1, 0, 1]:
			var yy: int = y + dy
			if yy < 0 or yy >= _g_n.y:
				continue
			for dz in [-1, 0, 1]:
				var zz: int = z + dz
				if zz < 0 or zz >= _g_n.z:
					continue
				for dx in [-1, 0, 1]:
					var xx: int = x + dx
					if xx < 0 or xx >= sx:
						continue
					var j: int = (yy * _g_n.z + zz) * sx + xx
					if _grid[j] > d:
						_grid[j] = d
						queue.append(j)


## Distance from `x` to the nearest scanned point, roughly (grid cells), capped.
func scan_distance(x: Vector3) -> float:
	if _g_n == Vector3i.ZERO:
		return 0.0
	var c := Vector3i(((x - _g_lo) / GRID).floor())
	if c.x < 0 or c.y < 0 or c.z < 0 or c.x >= _g_n.x or c.y >= _g_n.y or c.z >= _g_n.z:
		return COVER_CAP
	return minf(_grid[(c.y * _g_n.z + c.z) * _g_n.x + c.x] * GRID, COVER_CAP)


## Surface samples of a model, about `n` of them spread by area. Downward faces are left
## out (the scan rarely sees under things), and so are faces on the floor.
static func samples(parts: Array, n := 160) -> PackedVector3Array:
	var out := PackedVector3Array()
	var areas := []
	var total := 0.0
	for q in parts:
		var a := 0.0
		match q.t:
			"box", "rbox":
				a = 2.0 * (q.s.x * q.s.y + q.s.y * q.s.z + q.s.x * q.s.z)
			"cyl":
				a = TAU * maxf(q.rad, q.rt) * q.h
			"ball":
				a = 4.0 * PI * q.rad * q.rad
		areas.append(a)
		total += a
	if total <= 0.0:
		return out
	for qi in parts.size():
		var q: Dictionary = parts[qi]
		var k := maxi(2, int(round(n * areas[qi] / total)))
		match q.t:
			"box", "rbox":
				# A grid on each face but the bottom one.
				var s: Vector3 = q.s
				var faces := [[Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1), s.x, s.z, s.y],
					[Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), s.y, s.z, s.x],
					[Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), s.y, s.z, s.x],
					[Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0), s.x, s.y, s.z],
					[Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 1, 0), s.x, s.y, s.z]]
				var fa := 0.0
				for f in faces:
					fa += f[3] * f[4]
				for f in faces:
					var m := maxi(1, int(round(k * f[3] * f[4] / maxf(fa, 1e-6))))
					var side := maxi(1, int(ceil(sqrt(float(m)))))
					for i in side:
						for j in side:
							var u: float = ((i + 0.5) / side - 0.5) * f[3]
							var v: float = ((j + 0.5) / side - 0.5) * f[4]
							var l: Vector3 = f[0] * f[5] / 2.0 + f[1] * u + f[2] * v
							out.append(q.p + q.b * l)
			"cyl":
				var rings := maxi(1, int(sqrt(k / 3.0)))
				var around := maxi(3, k / rings)
				for i in rings:
					var y: float = ((i + 0.5) / rings - 0.5) * q.h
					var r: float = lerpf(q.rad, q.rt, (y + q.h / 2.0) / q.h)
					for j in around:
						var a := TAU * j / around
						out.append(q.p + q.b * Vector3(cos(a) * r, y, sin(a) * r))
				out.append(q.p + q.b * Vector3(0, q.h / 2.0, 0))
			"ball":
				for i in k:
					# Fibonacci sphere, upper 80 %.
					var y := 1.0 - 1.6 * (i + 0.5) / k
					var r := sqrt(maxf(0.0, 1.0 - y * y))
					var a := i * 2.399963
					out.append(q.p + Vector3(cos(a) * r, y, sin(a) * r) * q.rad)
	var kept := PackedVector3Array()
	for p in out:
		if p.y > 0.02:
			kept.append(p)
	return kept


## The match of a model to the scan, in metres (lower is better).
func error(parts: Array) -> float:
	if parts.is_empty() or sub.is_empty():
		return INF
	var e := 0.0
	for p in sub:
		e += minf(absf(sdf(parts, p)), CAP)
	e /= sub.size()
	var s := samples(parts)
	if not s.is_empty():
		var c := 0.0
		for p in s:
			c += scan_distance(p)
		e += COVER_W * c / s.size()
	return e + PART_COST * parts.size()


## Mean distance from the scanned points to the model, metres (the number shown to people).
func mean_distance(parts: Array) -> float:
	if sub.is_empty():
		return 0.0
	var e := 0.0
	for p in sub:
		e += minf(absf(sdf(parts, p)), CAP)
	return e / sub.size()


## Pattern search: moves each number up and down by its step, keeps what lowers the error,
## halves the steps when nothing helps; stops when the steps are below `min_step` of their
## start or after `max_evals`. `build`: Callable(params) -> parts. Returns {params, parts, err}.
func refine(build: Callable, params: Dictionary, steps: Dictionary, max_evals := 260) -> Dictionary:
	var best := params.duplicate()
	var parts: Array = build.call(best)
	var err := error(parts)
	var st := steps.duplicate()
	var evals := 1
	var scale := 1.0
	while evals < max_evals and scale > 0.06:
		var better := false
		for k in st:
			for sgn in [1.0, -1.0]:
				var trial := best.duplicate()
				trial[k] = best[k] + sgn * st[k] * scale
				var tp: Array = build.call(trial)
				var te := error(tp)
				evals += 1
				if te < err - 1e-6:
					err = te
					best = trial
					parts = tp
					better = true
					break
		if not better:
			scale *= 0.5
	return {"params": best, "parts": parts, "err": err}


# ---------------------------------------------------------------- measuring

## Height of the densest level, upward-facing surface between lo and hi (1 cm bins); -1
## when there is none. `min_share`: the bin must hold this share of the upward points.
func level(lo: float, hi: float, xz_box := Rect2(), min_n := 6) -> float:
	var bins := {}
	for i in pts.size():
		var p := pts[i]
		if p.y < lo or p.y > hi or nrm[i].y < 0.75:
			continue
		if xz_box.has_area() and not xz_box.has_point(Vector2(p.x, p.z)):
			continue
		var b := int(floor(p.y / 0.01))
		bins[b] = bins.get(b, 0) + 1
	var best := -1
	var best_n := 0
	for b in bins:
		# Smooth over neighbours: a slightly tilted seat spreads over two bins.
		var n: int = bins[b] + bins.get(b - 1, 0) / 2 + bins.get(b + 1, 0) / 2
		if n > best_n or (n == best_n and b > best):
			best_n = n
			best = b
	if best_n < min_n:
		return -1.0
	# The mean height of the points in the peak.
	var s := 0.0
	var c := 0
	for i in pts.size():
		var p := pts[i]
		if absf(p.y - (best + 0.5) * 0.01) <= 0.015 and nrm[i].y >= 0.75 and p.y >= lo and p.y <= hi:
			s += p.y
			c += 1
	return s / c if c > 0 else (best + 0.5) * 0.01


## Heights of every level, upward-facing surface between lo and hi with at least `min_n`
## points (shelf boards), at least 8 cm apart, lowest first.
func levels(lo: float, hi: float, min_n := 12) -> Array:
	var bins := {}
	for i in pts.size():
		var p := pts[i]
		if p.y >= lo and p.y <= hi and nrm[i].y >= 0.75:
			var b := int(floor(p.y / 0.01))
			bins[b] = bins.get(b, 0) + 1
	var keys := bins.keys()
	keys.sort()
	var peaks := []
	for b in keys:
		var n: int = bins[b] + bins.get(b - 1, 0) + bins.get(b + 1, 0)
		if n < min_n or bins.get(b - 1, 0) > bins[b] or bins.get(b + 1, 0) > bins[b]:
			continue
		var y: float = (b + 0.5) * 0.01
		if not peaks.is_empty() and y - peaks[-1][0] < 0.08:
			if n > peaks[-1][1]:
				peaks[-1] = [y, n]
			continue
		peaks.append([y, n])
	var out := []
	for pk in peaks:
		out.append(pk[0])
	return out


## The points' plan positions (x, z) between two heights.
func band(lo: float, hi: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		if p.y >= lo and p.y <= hi:
			out.append(Vector2(p.x, p.z))
	return out


## Plan points grouped into connected clumps (cells of `cell` metres touching); each as
## {c: centre, lo, hi, n}, the biggest first. Clumps under `min_n` points are dropped.
static func clumps(p2: PackedVector2Array, cell := 0.03, min_n := 4) -> Array:
	var cells := {}
	for i in p2.size():
		var k := Vector2i((p2[i] / cell).floor())
		if not cells.has(k):
			cells[k] = []
		cells[k].append(i)
	var seen := {}
	var out := []
	for k in cells:
		if seen.has(k):
			continue
		var stack := [k]
		seen[k] = true
		var idx := []
		while not stack.is_empty():
			var c: Vector2i = stack.pop_back()
			idx.append_array(cells[c])
			for dx in [-1, 0, 1]:
				for dz in [-1, 0, 1]:
					var nk := c + Vector2i(dx, dz)
					if cells.has(nk) and not seen.has(nk):
						seen[nk] = true
						stack.append(nk)
		if idx.size() < min_n:
			continue
		var lo := Vector2(INF, INF)
		var hi := -lo
		var s := Vector2.ZERO
		for i in idx:
			lo = lo.min(p2[i])
			hi = hi.max(p2[i])
			s += p2[i]
		out.append({"c": s / idx.size(), "lo": lo, "hi": hi, "n": idx.size()})
	out.sort_custom(func(a, b): return a.n > b.n)
	return out


static func extent2(p2: PackedVector2Array) -> Rect2:
	if p2.is_empty():
		return Rect2()
	var lo := p2[0]
	var hi := p2[0]
	for p in p2:
		lo = lo.min(p)
		hi = hi.max(p)
	return Rect2(lo, hi - lo)


func top_y() -> float:
	var t := 0.0
	var ys := PackedFloat32Array()
	for p in pts:
		ys.append(p.y)
	ys.sort()
	if ys.is_empty():
		return 0.0
	# Nearly the highest: the odd stray point above does not count, but a thin top edge
	# (a chair's back) still does.
	t = ys[int((ys.size() - 1) * 0.997)]
	return t


# ---------------------------------------------------------------- parts

static func box(s: Vector3, p: Vector3, role := "", soft := false, b := Basis.IDENTITY) -> Dictionary:
	return {"t": "rbox" if soft else "box", "s": s.max(Vector3.ONE * 0.005), "p": p, "b": b, "role": role, "soft": soft}


static func cyl(r: float, h: float, p: Vector3, role := "", rt := -1.0, b := Basis.IDENTITY) -> Dictionary:
	return {"t": "cyl", "rad": maxf(r, 0.004), "rt": maxf(rt if rt >= 0.0 else r, 0.0), "h": maxf(h, 0.005), "p": p,
		"b": b, "role": role, "soft": false}


static func ball(r: float, p: Vector3, role := "") -> Dictionary:
	return {"t": "ball", "rad": maxf(r, 0.01), "p": p, "b": Basis.IDENTITY, "role": role, "soft": false}


## Four legs at (±ix, ±iz), `h` tall, round or square, `s` thick.
static func legs4(ix: float, iz: float, h: float, s: float, round_legs: bool, cx := 0.0, cz := 0.0) -> Array:
	var out := []
	for x in [-ix, ix]:
		for z in [-iz, iz]:
			var p := Vector3(cx + x, h / 2.0, cz + z)
			out.append(cyl(s / 2.0, h, p, "leg") if round_legs else box(Vector3(s, h, s), p, "leg"))
	return out


# ---------------------------------------------------------------- families

## Fits the family for a RoomPlan category to the points. `dim`: RoomPlan's box size.
## Returns {parts, err, dist (mean point distance, m), model (variant name), label}.
func fit_piece(category: String, dim: Vector3) -> Dictionary:
	if pts.size() < 25:
		return {}
	if category in ["table", "chair", "sofa", "bed", "storage", "refrigerator", "oven", "dishwasher", "washerDryer",
			"stove", "television", "fireplace", "sink"]:
		align()
	match category:
		"table":
			return _fit_table(dim)
		"chair":
			return _fit_chair(dim)
		"sofa":
			return _fit_sofa(dim)
		"bed":
			return _fit_bed(dim)
		"storage", "refrigerator", "oven", "dishwasher", "washerDryer", "stove", "television", "fireplace", "sink":
			return _fit_cabinet(dim, category)
	# Toilets, bathtubs, stairs ...: the closest simple shape or hull.
	var r := fit_loose()
	if not r.is_empty():
		r.label = category if category != "" else "object"
	return r


func _best(cands: Array) -> Dictionary:
	var best := {}
	for c in cands:
		if best.is_empty() or c.err < best.err:
			best = c
	if not best.is_empty():
		best.dist = mean_distance(best.parts)
	return best


## Refines one variant. Every variant also gets a small turn of its own ("yaw", degrees),
## so a piece standing a little askew in its box still fits.
func _variant(name: String, build: Callable, params: Dictionary, steps: Dictionary, evals := 260) -> Dictionary:
	var p := params.duplicate()
	var st := steps.duplicate()
	p.yaw = 0.0
	st.yaw = 1.0
	var turned := func(q):
		var parts: Array = build.call(q)
		var y: float = clampf(q.yaw, -10.0, 10.0)
		if absf(y) > 1e-4:
			var b := Basis(Vector3.UP, deg_to_rad(y))
			for part in parts:
				part.p = b * part.p
				part.b = b * part.b
		return parts
	var r := refine(turned, p, st, evals)
	r.model = name
	return r


## Squares the piece up: turns the points (within 15 degrees) so their plan footprint is
## smallest, which puts a table's or a sofa's sides along x and z.
func align() -> void:
	var probe := PackedVector2Array()
	for p in sub:
		if p.y > 0.05:
			probe.append(Vector2(p.x, p.z))
	if probe.size() < 10:
		return
	var area := func(a: float) -> float:
		var c := cos(a)
		var sn := sin(a)
		var lo := Vector2(INF, INF)
		var hi := -lo
		for q in probe:
			var r := Vector2(c * q.x + sn * q.y, -sn * q.x + c * q.y)
			lo = lo.min(r)
			hi = hi.max(r)
		return (hi.x - lo.x) * (hi.y - lo.y)
	var best := 0.0
	var best_a: float = area.call(0.0)
	for i in range(-15, 16):
		var a := deg_to_rad(i)
		var v: float = area.call(a)
		if v < best_a - 1e-6:
			best_a = v
			best = a
	for i in range(-4, 5):
		var a := best + deg_to_rad(i * 0.25)
		var v: float = area.call(a)
		if v < best_a - 1e-6:
			best_a = v
			best = a
	if absf(best) > deg_to_rad(0.2):
		# Turning the plan point (x, z) as above is Basis(UP, best).
		_rotate_points(best)


## Footprint of the upward-facing points between two heights (a seat, not the arms' sides).
func _foot_up(lo: float, hi: float) -> Rect2:
	var out := PackedVector2Array()
	for i in pts.size():
		if pts[i].y >= lo and pts[i].y <= hi and nrm[i].y > 0.75:
			out.append(Vector2(pts[i].x, pts[i].z))
	return extent2(out)


## Footprint of the points between two heights, or of all points.
func _foot(lo := -INF, hi := INF) -> Rect2:
	var b := band(lo, hi) if lo > -INF else band(-1.0, 100.0)
	return extent2(b)


# Tables: a top (square-edged, or round) on four legs, a pedestal or two end panels.
func _fit_table(dim: Vector3) -> Dictionary:
	var top := level(maxf(0.25, dim.y - 0.25), dim.y + 0.12)
	if top < 0.0:
		top = top_y()
	var slab := _foot(top - 0.05, top + 0.02)
	if not slab.has_area():
		slab = Rect2(-dim.x / 2.0, -dim.z / 2.0, dim.x, dim.z)
	var c := slab.get_center()
	var legs_band := band(0.12, maxf(0.15, top - 0.14))
	var cl := clumps(legs_band, 0.03, 4)
	var leg_s := 0.045
	var ix := maxf(0.05, slab.size.x / 2.0 - 0.06)
	var iz := maxf(0.05, slab.size.y / 2.0 - 0.06)
	if cl.size() >= 2:
		var ax := 0.0
		var az := 0.0
		var sz := 0.0
		var k := mini(cl.size(), 4)
		for i in k:
			ax += absf(cl[i].c.x - c.x)
			az += absf(cl[i].c.y - c.y)
			sz += maxf(cl[i].hi.x - cl[i].lo.x, cl[i].hi.y - cl[i].lo.y)
		ix = ax / k
		iz = az / k
		leg_s = clampf(sz / k, 0.02, 0.12)
	var p := {"cx": c.x, "cz": c.y, "w": slab.size.x, "d": slab.size.y, "top": top, "t": 0.03,
		"ix": ix, "iz": iz, "ls": leg_s}
	var st := {"cx": 0.02, "cz": 0.02, "w": 0.04, "d": 0.04, "top": 0.01, "t": 0.01, "ix": 0.03, "iz": 0.03, "ls": 0.01}
	var cands := []
	var near_square := absf(slab.size.x - slab.size.y) < 0.12 * maxf(slab.size.x, slab.size.y)
	var tops := ["rect", "round"] if near_square else ["rect"]
	# Support: what the points under the top look like.
	var supports := []
	var central: bool = cl.size() >= 1 and Vector2(cl[0].c - c).length() < 0.15 * maxf(slab.size.x, slab.size.y) \
		and (cl.size() == 1 or cl[1].n < cl[0].n / 3)
	if central:
		supports = ["pedestal", "legs_round"]
	elif cl.size() == 2 and _elongated(cl[0]) and _elongated(cl[1]):
		supports = ["panels", "legs_square"]
	else:
		supports = ["legs_round", "legs_square"]
	for tp in tops:
		for sp in supports:
			var b := func(q): return _table_parts(q, tp, sp)
			var pp := p.duplicate()
			var ss := st.duplicate()
			if sp == "pedestal":
				pp.ix = clampf(maxf(cl[0].hi.x - cl[0].lo.x, cl[0].hi.y - cl[0].lo.y) / 2.0, 0.03, 0.2) if not cl.is_empty() else 0.06
				pp.iz = minf(slab.size.x, slab.size.y) * 0.3
			cands.append(_variant("table %s top, %s" % [tp, sp.replace("_", " ")], b, pp, ss))
	var r := _best(cands)
	r.label = "table"
	return r


static func _elongated(c: Dictionary) -> bool:
	var e: Vector2 = c.hi - c.lo
	return maxf(e.x, e.y) > 2.5 * maxf(0.02, minf(e.x, e.y)) and maxf(e.x, e.y) > 0.2


static func _table_parts(q: Dictionary, top: String, support: String) -> Array:
	var w := clampf(q.w, 0.2, 4.0)
	var d := clampf(q.d, 0.2, 2.5)
	var t := clampf(q.t, 0.012, 0.09)
	var y := clampf(q.top, 0.2, 1.3)
	var out := []
	var c := Vector3(q.cx, 0, q.cz)
	if top == "round":
		var r := (w + d) / 4.0
		out.append(cyl(r, t, c + Vector3(0, y - t / 2.0, 0), "top"))
	else:
		out.append(box(Vector3(w, t, d), c + Vector3(0, y - t / 2.0, 0), "top"))
	var h := y - t
	var ls := clampf(q.ls, 0.02, 0.14)
	match support:
		"legs_round", "legs_square":
			var ix := clampf(q.ix, ls / 2.0, w / 2.0 - ls / 2.0 + 0.01)
			var iz := clampf(q.iz, ls / 2.0, d / 2.0 - ls / 2.0 + 0.01)
			if top == "round":
				# Legs under a round top stand on its circle's inside.
				var r := (w + d) / 4.0
				var k := minf(1.0, (r - ls / 2.0) / maxf(0.01, Vector2(ix, iz).length()))
				ix *= k
				iz *= k
			out.append_array(legs4(ix, iz, h, ls, support == "legs_round", c.x, c.z))
		"pedestal":
			var col_r := clampf(q.ix, 0.025, 0.25)
			var base_r := clampf(q.iz, col_r, 0.6)
			out.append(cyl(col_r, h - 0.04, c + Vector3(0, 0.04 + (h - 0.04) / 2.0, 0), "column"))
			out.append(cyl(base_r, 0.04, c + Vector3(0, 0.02, 0), "base", base_r * 0.9))
		"panels":
			var ix := clampf(q.ix, 0.05, w / 2.0)
			var pt := clampf(q.ls, 0.02, 0.12)
			var pd := d * 0.8
			for x in [-ix, ix]:
				out.append(box(Vector3(pt, h, pd), c + Vector3(x, h / 2.0, 0), "panel"))
	return out


# Chairs: a seat on four legs or a swivel column, a back (upright or leaning), arms or none.
func _fit_chair(dim: Vector3) -> Dictionary:
	var seat := level(0.3, minf(0.75, dim.y - 0.05))
	if seat < 0.0:
		seat = clampf(dim.y * 0.55, 0.38, 0.55)
	var top := top_y()
	var slab := _foot(seat - 0.05, seat + 0.03)
	if not slab.has_area():
		slab = Rect2(-dim.x / 2.0, -dim.z / 2.0, dim.x, dim.z)
	# The back: the points well above the seat. Turn the frame so it lies at -z.
	var above := band(seat + 0.12, 3.0)
	var turn := 0
	if above.size() >= 8:
		var m := Vector2.ZERO
		for a in above:
			m += a - slab.get_center()
		m /= above.size()
		# Which side (in quarter turns) the back is on: -z is 0.
		if absf(m.x) > absf(m.y):
			turn = 1 if m.x < 0 else 3
		else:
			turn = 0 if m.y < 0 else 2
	_turn_points(turn)
	slab = _foot(seat - 0.05, seat + 0.03)
	if not slab.has_area():
		slab = Rect2(-dim.x / 2.0, -dim.z / 2.0, dim.x, dim.z)
	var c := slab.get_center()
	var back_pts := band(seat + 0.12, 3.0)
	var has_back := back_pts.size() >= 8 and top > seat + 0.15
	var back_z := slab.position.y + 0.02
	var back_t := 0.03
	var tilt := 0.0
	if has_back:
		var lo := extent2(back_pts)
		back_z = lo.position.y + 0.015
		back_t = clampf(lo.size.y * 0.5, 0.015, 0.12)
		# Lean: the back's z at its top against at its bottom.
		var low_z := 0.0
		var high_z := 0.0
		var nl := 0
		var nh := 0
		var mid := (seat + top) / 2.0
		for p in pts:
			if p.y > seat + 0.1 and p.z < c.y:
				if p.y < mid:
					low_z += p.z
					nl += 1
				else:
					high_z += p.z
					nh += 1
		if nl > 3 and nh > 3:
			tilt = rad_to_deg(atan2((low_z / nl) - (high_z / nh), maxf(0.1, (top - seat) / 2.0)))
	# Arms: points above the seat at both sides, in front of the back.
	var arm_h := 0.0
	var side_l := 0
	var side_r := 0
	var arm_top := 0.0
	var middle := 0
	for p in pts:
		if p.y > seat + 0.1 and p.y < seat + 0.4 and p.z > back_z + 0.1:
			if p.x < slab.position.x + 0.08:
				side_l += 1
				arm_top = maxf(arm_top, p.y)
			elif p.x > slab.end.x - 0.08:
				side_r += 1
				arm_top = maxf(arm_top, p.y)
			elif absf(p.x - slab.get_center().x) < slab.size.x / 4.0:
				middle += 1
	# Arms: points at both sides and the middle open (not the edge of a table behind).
	if side_l >= 5 and side_r >= 5 and middle < (side_l + side_r) / 4:
		arm_h = arm_top
	# Support: four leg clumps, or one in the middle (swivel chair).
	var cl := clumps(band(0.06, maxf(0.1, seat - 0.08)), 0.03, 3)
	var ix := maxf(0.05, slab.size.x / 2.0 - 0.04)
	var iz := maxf(0.05, slab.size.y / 2.0 - 0.04)
	var ls := 0.03
	if cl.size() >= 2:
		var ax := 0.0
		var az := 0.0
		var k := mini(cl.size(), 4)
		for i in k:
			ax += absf(cl[i].c.x - c.x)
			az += absf(cl[i].c.y - c.y)
			ls += maxf(cl[i].hi.x - cl[i].lo.x, cl[i].hi.y - cl[i].lo.y)
		ix = ax / k
		iz = az / k
		ls = clampf(ls / k, 0.018, 0.07)
	var central: bool = cl.size() >= 1 and Vector2(cl[0].c - c).length() < 0.1 and (cl.size() == 1 or cl[1].n < cl[0].n / 3)
	var p := {"cx": c.x, "cz": c.y, "w": slab.size.x, "d": slab.size.y, "seat": seat, "st": 0.05,
		"ix": ix, "iz": iz, "ls": ls, "top": top, "bt": back_t, "tilt": tilt, "arm": arm_h}
	var st := {"cx": 0.015, "cz": 0.015, "w": 0.03, "d": 0.03, "seat": 0.01, "st": 0.01, "ix": 0.02, "iz": 0.02,
		"ls": 0.008, "top": 0.02, "bt": 0.01, "tilt": 3.0}
	if arm_h > 0.0:
		st.arm = 0.02
	var cands := []
	var supports := ["swivel", "legs_round"] if central else ["legs_round", "legs_square"]
	for sp in supports:
		var b := func(q): return _chair_parts(q, sp, has_back, arm_h > 0.0)
		var pp := p.duplicate()
		if sp == "swivel":
			pp.ix = 0.03
			pp.iz = maxf(0.25, minf(slab.size.x, slab.size.y) / 2.0)
		cands.append(_variant("chair, %s%s%s" % [sp.replace("_", " "), ", back" if has_back else ", no back",
			", arms" if arm_h > 0.0 else ""], b, pp, st))
	var r := _best(cands)
	r.label = "chair" if has_back else "stool"
	r.turn = turn
	return r


## Turns the points a quarter turn `q` times about y (so a piece's back lies at -z).
func _turn_points(q: int) -> void:
	if q != 0:
		_rotate_points(q * PI / 2.0)


func _rotate_points(a: float) -> void:
	spin += a
	var b := Basis(Vector3.UP, a)
	for i in pts.size():
		pts[i] = b * pts[i]
		nrm[i] = b * nrm[i]
	for i in sub.size():
		sub[i] = b * sub[i]
	_build_grid()


static func _chair_parts(q: Dictionary, support: String, back: bool, arms: bool) -> Array:
	var w := clampf(q.w, 0.25, 1.2)
	var d := clampf(q.d, 0.25, 1.2)
	var seat := clampf(q.seat, 0.2, 0.9)
	var st := clampf(q.st, 0.015, 0.2)
	var c := Vector3(q.cx, 0, q.cz)
	var out := [box(Vector3(w, st, d), c + Vector3(0, seat - st / 2.0, 0), "seat", st > 0.06)]
	var h := seat - st
	var ls := clampf(q.ls, 0.015, 0.08)
	match support:
		"legs_round", "legs_square":
			var ix := clampf(q.ix, ls / 2.0, w / 2.0)
			var iz := clampf(q.iz, ls / 2.0, d / 2.0)
			out.append_array(legs4(ix, iz, h, ls, support == "legs_round", c.x, c.z))
		"swivel":
			var r := clampf(q.iz, 0.15, 0.4)
			out.append(cyl(clampf(q.ix, 0.02, 0.06), h - 0.08, c + Vector3(0, 0.08 + (h - 0.08) / 2.0, 0), "column"))
			for k in 5:
				var a := TAU * k / 5.0
				var dir := Vector3(cos(a), 0, sin(a))
				out.append(box(Vector3(r, 0.04, 0.04), c + dir * r / 2.0 + Vector3(0, 0.05, 0), "foot",
					false, Basis(Vector3.UP, -a)))
	if back:
		var top := clampf(q.top, seat + 0.12, seat + 1.0)
		var bt := clampf(q.bt, 0.012, 0.15)
		var bh := top - seat
		var tilt := deg_to_rad(clampf(q.tilt, -5.0, 30.0))
		# Leaning back (towards -z) about its bottom edge.
		var b := Basis(Vector3.RIGHT, -tilt)
		var centre := c + Vector3(0, seat, -d / 2.0 + bt / 2.0) + b * Vector3(0, bh / 2.0, 0)
		out.append(box(Vector3(w, bh, bt), centre, "back", bt > 0.06, b))
	if arms:
		var ah := clampf(q.get("arm", seat + 0.2), seat + 0.08, seat + 0.45)
		for x in [-w / 2.0 + 0.03, w / 2.0 - 0.03]:
			out.append(box(Vector3(0.05, ah - seat, d * 0.8), c + Vector3(x, (ah + seat) / 2.0, 0.05), "arm"))
	return out


# Sofas: a base, seat cushions, a back, an arm at each end, short legs or none.
func _fit_sofa(dim: Vector3) -> Dictionary:
	var seat := level(0.25, 0.6)
	if seat < 0.0:
		seat = 0.44
	var top := top_y()
	var foot := _foot()
	var turn := _back_side(seat + 0.12, foot)
	_turn_points(turn)
	foot = _foot()
	var c := foot.get_center()
	var seat_pts := _foot_up(seat - 0.04, seat + 0.03)
	var arm_l := clampf(seat_pts.position.x - foot.position.x, 0.0, 0.4) if seat_pts.has_area() else 0.18
	var arm_r := clampf(foot.end.x - seat_pts.end.x, 0.0, 0.4) if seat_pts.has_area() else 0.18
	var arm_h := seat + 0.18
	var hi_l := -1.0
	var hi_r := -1.0
	for p in pts:
		if p.z > foot.position.y + 0.3:
			if p.x < foot.position.x + maxf(arm_l, 0.08):
				hi_l = maxf(hi_l, p.y)
			elif p.x > foot.end.x - maxf(arm_r, 0.08):
				hi_r = maxf(hi_r, p.y)
	if hi_l > seat + 0.05 and hi_r > seat + 0.05:
		arm_h = (hi_l + hi_r) / 2.0
	var base_lo := 0.0
	var under := band(0.0, 0.07)
	if under.size() < pts.size() * 0.01:
		base_lo = 0.08
	var back_pts := band(maxf(seat + 0.15, arm_h + 0.04), 3.0)
	var back_d := clampf(extent2(back_pts).size.y, 0.12, 0.4) if back_pts.size() > 5 else 0.22
	var p := {"cx": c.x, "cz": c.y, "w": foot.size.x, "d": foot.size.y, "seat": seat, "top": top,
		"bd": back_d, "al": maxf(arm_l, 0.0), "ar": maxf(arm_r, 0.0), "ah": arm_h, "lo": base_lo}
	var st := {"cx": 0.02, "cz": 0.02, "w": 0.04, "d": 0.03, "seat": 0.015, "top": 0.02, "bd": 0.02,
		"al": 0.02, "ar": 0.02, "ah": 0.02, "lo": 0.01}
	var r := _best([_variant("sofa", func(q): return _sofa_parts(q), p, st, 260)])
	r.label = "sofa"
	r.turn = turn
	return r


## Quarter turns that put the side with the most high points at -z.
func _back_side(above: float, foot: Rect2) -> int:
	var hp := band(above, 3.0)
	if hp.size() < 8:
		return 0
	var m := Vector2.ZERO
	for a in hp:
		m += a - foot.get_center()
	m /= hp.size()
	if absf(m.x) > absf(m.y):
		return 1 if m.x < 0 else 3
	return 0 if m.y < 0 else 2


static func _sofa_parts(q: Dictionary) -> Array:
	var w := clampf(q.w, 0.6, 4.5)
	var d := clampf(q.d, 0.5, 2.0)
	var seat := clampf(q.seat, 0.2, 0.7)
	var lo := clampf(q.lo, 0.0, 0.2)
	var top := clampf(q.top, seat + 0.1, 1.4)
	var bd := clampf(q.bd, 0.08, d * 0.5)
	var al := clampf(q.al, 0.0, w * 0.3)
	var ar := clampf(q.ar, 0.0, w * 0.3)
	var ah := clampf(q.ah, seat, top)
	var c := Vector3(q.cx, 0, q.cz)
	var out := []
	var cush := 0.12
	var base_top := seat - cush
	var inner := w - al - ar
	out.append(box(Vector3(inner, base_top - lo, d - bd), c + Vector3((al - ar) / 2.0, lo + (base_top - lo) / 2.0, bd / 2.0), "base", true))
	var n := clampi(int(round(inner / 0.7)), 1, 4)
	var cw := inner / n
	for i in n:
		var x := -w / 2.0 + al + cw * (i + 0.5)
		out.append(box(Vector3(cw - 0.01, cush, d - bd), c + Vector3(x, base_top + cush / 2.0, bd / 2.0), "cushion", true))
	out.append(box(Vector3(w, top - lo, bd), c + Vector3(0, lo + (top - lo) / 2.0, -d / 2.0 + bd / 2.0), "back", true))
	if al > 0.03:
		out.append(box(Vector3(al, ah - lo, d - bd), c + Vector3(-w / 2.0 + al / 2.0, lo + (ah - lo) / 2.0, bd / 2.0), "arm", true))
	if ar > 0.03:
		out.append(box(Vector3(ar, ah - lo, d - bd), c + Vector3(w / 2.0 - ar / 2.0, lo + (ah - lo) / 2.0, bd / 2.0), "arm", true))
	if lo > 0.03:
		out.append_array(legs4(w / 2.0 - 0.06, d / 2.0 - 0.06, lo, 0.04, true, c.x, c.z))
	return out


# Beds: a frame, the mattress, a headboard, a footboard when there is one.
func _fit_bed(dim: Vector3) -> Dictionary:
	var foot := _foot()
	# The headboard is the high side: one of the two short... any side; turn it to -z.
	var mat := level(0.25, 0.85)
	if mat < 0.0:
		mat = 0.55
	var turn := _back_side(mat + 0.15, foot)
	_turn_points(turn)
	foot = _foot()
	var c := foot.get_center()
	var head_pts := band(mat + 0.1, 3.0)
	var head_h := top_y() if head_pts.size() > 8 else mat
	var foot_h := 0.0
	for p in pts:
		if p.z > foot.end.y - 0.1 and p.y > mat + 0.05:
			foot_h = maxf(foot_h, p.y)
	var lo := 0.0 if band(0.0, 0.07).size() > pts.size() * 0.01 else 0.1
	var p := {"cx": c.x, "cz": c.y, "w": foot.size.x, "l": foot.size.y, "mat": mat, "head": head_h,
		"ht": 0.06, "foot": foot_h, "lo": lo}
	var st := {"cx": 0.02, "cz": 0.02, "w": 0.03, "l": 0.03, "mat": 0.015, "head": 0.03, "ht": 0.015, "lo": 0.01}
	if foot_h > 0.0:
		st.foot = 0.02
	var r := _best([_variant("bed", func(q): return _bed_parts(q), p, st, 240)])
	r.label = "bed"
	r.turn = turn
	return r


static func _bed_parts(q: Dictionary) -> Array:
	var w := clampf(q.w, 0.7, 2.4)
	var l := clampf(q.l, 1.5, 2.6)
	var mat := clampf(q.mat, 0.2, 1.0)
	var lo := clampf(q.lo, 0.0, 0.3)
	var ht := clampf(q.ht, 0.02, 0.15)
	var c := Vector3(q.cx, 0, q.cz)
	var mt := minf(0.22, mat - lo - 0.05)
	var out := []
	out.append(box(Vector3(w, mat - mt - lo, l - ht), c + Vector3(0, lo + (mat - mt - lo) / 2.0, ht / 2.0), "frame"))
	out.append(box(Vector3(w - 0.04, mt, l - ht - 0.04), c + Vector3(0, mat - mt / 2.0, ht / 2.0), "mattress", true))
	var head := clampf(q.head, mat, 1.8)
	if head > mat + 0.05:
		out.append(box(Vector3(w, head - lo, ht), c + Vector3(0, lo + (head - lo) / 2.0, -l / 2.0 + ht / 2.0), "headboard", true))
	var fh: float = q.get("foot", 0.0)
	if fh > mat - 0.1:
		fh = clampf(fh, 0.1, 1.4)
		out.append(box(Vector3(w, fh - lo, 0.05), c + Vector3(0, lo + (fh - lo) / 2.0, l / 2.0 - 0.025), "footboard"))
	if lo > 0.03:
		out.append_array(legs4(w / 2.0 - 0.06, l / 2.0 - 0.06, lo, 0.05, false, c.x, c.z))
	return out


# Cabinets, shelves and appliances: a closed box, or open shelves (sides, back and boards)
# when the points show a front recessed into it.
func _fit_cabinet(dim: Vector3, category: String) -> Dictionary:
	var foot := _foot()
	# The back stands against a wall, where the scan has (almost) nothing: the side of the
	# footprint with the fewest points near it goes to -z.
	var near := [0, 0, 0, 0]
	for p in pts:
		if p.z < foot.position.y + 0.04:
			near[0] += 1
		if p.x > foot.end.x - 0.04:
			near[1] += 1
		if p.z > foot.end.y - 0.04:
			near[2] += 1
		if p.x < foot.position.x + 0.04:
			near[3] += 1
	# Side 0 (-z) needs no turn; +x a quarter turn, and so on (see _back_side).
	var fewest := 0
	for i in 4:
		if near[i] < near[fewest]:
			fewest = i
	var turn: int = [0, 1, 2, 3][fewest]
	_turn_points(turn)
	foot = _foot()
	var top := top_y()
	var c := foot.get_center()
	var p := {"cx": c.x, "cz": c.y, "w": foot.size.x, "d": foot.size.y, "h": top}
	var st := {"cx": 0.015, "cz": 0.015, "w": 0.02, "d": 0.02, "h": 0.02}
	var cands := [_variant(category, func(q): return _cabinet_parts(q, []), p, st, 120)]
	# Shelves: level surfaces inside the box, below its top.
	var boards := levels(0.1, top - 0.08, 12)
	if boards.size() >= 1 and category == "storage":
		var b := boards.duplicate()
		cands.append(_variant("shelves (%d)" % (boards.size() + 1), func(q): return _cabinet_parts(q, b), p, st, 120))
	var r := _best(cands)
	r.label = category
	r.turn = turn
	return r


static func _cabinet_parts(q: Dictionary, boards: Array) -> Array:
	var w := clampf(q.w, 0.1, 6.0)
	var d := clampf(q.d, 0.05, 2.0)
	var h := clampf(q.h, 0.05, 3.0)
	var c := Vector3(q.cx, 0, q.cz)
	if boards.is_empty():
		return [box(Vector3(w, h, d), c + Vector3(0, h / 2.0, 0), "body")]
	var t := 0.02
	var out := []
	# Open along its longer side's front (+z after the turn).
	for x in [-w / 2.0 + t / 2.0, w / 2.0 - t / 2.0]:
		out.append(box(Vector3(t, h, d), c + Vector3(x, h / 2.0, 0), "side"))
	out.append(box(Vector3(w, h, t), c + Vector3(0, h / 2.0, -d / 2.0 + t / 2.0), "back"))
	out.append(box(Vector3(w, t, d), c + Vector3(0, h - t / 2.0, 0), "board"))
	out.append(box(Vector3(w, 0.06, d), c + Vector3(0, 0.03, 0), "plinth"))
	for y in boards:
		out.append(box(Vector3(w - 2 * t, t, d - t), c + Vector3(0, y - t / 2.0, t / 2.0), "board"))
	return out


# ---------------------------------------------------------------- loose things

## The best of a box, an upright cylinder, a ball and a convex hull for a clump of points
## (frame: floor at 0; the clump's own middle need not be at the origin). Simple shapes
## win unless the hull matches clearly better.
func fit_loose(support_y := 0.0) -> Dictionary:
	if pts.size() < 6:
		return {}
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = lo.min(p)
		hi = hi.max(p)
	# Things stand on something: reach down to it when the scan stops just short.
	var bottom := lo.y
	if lo.y - support_y < 0.08:
		bottom = support_y
	var h := maxf(0.01, hi.y - bottom)
	# Box: oriented by the plan's main direction.
	var yaw := _plan_yaw()
	var bb := Basis(Vector3.UP, yaw)
	# Extents without the scan's stray points: the 1.5 % at each end are noise.
	var lx := PackedFloat32Array()
	var lz := PackedFloat32Array()
	var ly := PackedFloat32Array()
	for p in pts:
		var l := bb.transposed() * p
		lx.append(l.x)
		ly.append(l.y)
		lz.append(l.z)
	lx.sort()
	ly.sort()
	lz.sort()
	var a := int(lx.size() * 0.015)
	var z := lx.size() - 1 - a
	var llo := Vector3(lx[a], ly[a], lz[a])
	var lhi := Vector3(lx[z], ly[z], lz[z])
	if lo.y - support_y >= 0.08:
		bottom = llo.y
	h = maxf(0.01, lhi.y - bottom)
	var bc := bb * ((llo + lhi) / 2.0)
	var bs := (lhi - llo).max(Vector3.ONE * 0.01)
	bs.y = h
	bc.y = bottom + h / 2.0
	var cands := []
	# The box, refined: the extents above still sit a little outside a noisy surface.
	var bot := bottom
	var bp := {"w": bs.x, "h": bs.y, "d": bs.z, "x": bc.x, "z": bc.z, "yaw": rad_to_deg(yaw)}
	var bst := {"w": 0.01, "h": 0.01, "d": 0.01, "x": 0.005, "z": 0.005, "yaw": 2.0}
	var rb := refine(func(q):
		return [box(Vector3(q.w, q.h, q.d), Vector3(q.x, bot + q.h / 2.0, q.z), "object", false,
			Basis(Vector3.UP, deg_to_rad(q.yaw)))], bp, bst, 90)
	cands.append({"model": "box", "parts": rb.parts})
	# Cylinder: a circle through the plan points.
	var circ := _circle()
	if circ.r > 0.01 and circ.r < 1.0:
		var rc := refine(func(q):
			return [cyl(q.r, q.h, Vector3(q.x, bot + q.h / 2.0, q.z), "object", q.rt)],
			{"r": circ.r, "rt": circ.r, "h": h, "x": circ.c.x, "z": circ.c.y},
			{"r": 0.005, "rt": 0.005, "h": 0.01, "x": 0.005, "z": 0.005}, 90)
		cands.append({"model": "cylinder", "parts": rc.parts})
	# Ball.
	var sph := _sphere()
	if sph.r > 0.02 and sph.r < 0.8:
		var rs := refine(func(q): return [ball(q.r, Vector3(q.x, q.y, q.z), "object")],
			{"r": sph.r, "x": sph.c.x, "y": sph.c.y, "z": sph.c.z}, {"r": 0.005, "x": 0.005, "y": 0.005, "z": 0.005}, 80)
		cands.append({"model": "ball", "parts": rs.parts})
	var best := {}
	for cnd in cands:
		cnd.err = error(cnd.parts)
		if best.is_empty() or cnd.err < best.err:
			best = cnd
	# Hull: only when no simple shape is within 1 cm.
	var hull := hull_part(bottom)
	if not hull.is_empty():
		var he := error([hull])
		if best.is_empty() or he + 0.01 < best.err:
			best = {"model": "hull", "parts": [hull], "err": he}
	best.dist = mean_distance(best.parts)
	best.label = "object"
	return best


## Share of a model's surface that has scanned points within 3 cm: low when the model
## fills air the scan saw through (a hull round a TV and its stand, a box round an L).
func covered(parts: Array) -> float:
	var s := samples(parts)
	if s.is_empty():
		return 1.0
	var n := 0
	for p in s:
		if scan_distance(p) <= 0.03:
			n += 1
	return float(n) / s.size()


func _plan_yaw() -> float:
	var m := Vector2.ZERO
	for p in pts:
		m += Vector2(p.x, p.z)
	m /= pts.size()
	var sxx := 0.0
	var szz := 0.0
	var sxz := 0.0
	for p in pts:
		var d := Vector2(p.x, p.z) - m
		sxx += d.x * d.x
		szz += d.y * d.y
		sxz += d.x * d.y
	# Main axis angle in the plan, as a turn about y (Godot: +yaw turns x towards -z).
	var a := 0.5 * atan2(2.0 * sxz, sxx - szz)
	return -a


## Least squares circle through the points' plan positions (Kåsa).
func _circle() -> Dictionary:
	var n := pts.size()
	var sx := 0.0
	var sz := 0.0
	for p in pts:
		sx += p.x
		sz += p.z
	var mx := sx / n
	var mz := sz / n
	var suu := 0.0
	var svv := 0.0
	var suv := 0.0
	var suuu := 0.0
	var svvv := 0.0
	var suvv := 0.0
	var svuu := 0.0
	for p in pts:
		var u := p.x - mx
		var v := p.z - mz
		suu += u * u
		svv += v * v
		suv += u * v
		suuu += u * u * u
		svvv += v * v * v
		suvv += u * v * v
		svuu += v * u * u
	var det := suu * svv - suv * suv
	if absf(det) < 1e-12:
		return {"c": Vector2(mx, mz), "r": 0.0}
	var b1 := 0.5 * (suuu + suvv)
	var b2 := 0.5 * (svvv + svuu)
	var uc := (b1 * svv - b2 * suv) / det
	var vc := (suu * b2 - suv * b1) / det
	var r := sqrt(uc * uc + vc * vc + (suu + svv) / n)
	return {"c": Vector2(mx + uc, mz + vc), "r": r}


## Least squares sphere (algebraic), {c, r}.
func _sphere() -> Dictionary:
	# Solve for x^2+y^2+z^2 + Dx + Ey + Fz + G = 0 by the normal equations (4 x 4).
	var a := []
	for i in 4:
		a.append([0.0, 0.0, 0.0, 0.0, 0.0])
	for p in pts:
		var row := [p.x, p.y, p.z, 1.0]
		var rhs := -(p.x * p.x + p.y * p.y + p.z * p.z)
		for i in 4:
			for j in 4:
				a[i][j] += row[i] * row[j]
			a[i][4] += row[i] * rhs
	var s := _solve4(a)
	if s.is_empty():
		return {"c": Vector3.ZERO, "r": 0.0}
	var c := Vector3(-s[0] / 2.0, -s[1] / 2.0, -s[2] / 2.0)
	var r2: float = c.length_squared() - s[3]
	return {"c": c, "r": sqrt(r2) if r2 > 0.0 else 0.0}


static func _solve4(a: Array) -> Array:
	var n := 4
	for i in n:
		var piv := i
		for r in range(i + 1, n):
			if absf(a[r][i]) > absf(a[piv][i]):
				piv = r
		if absf(a[piv][i]) < 1e-12:
			return []
		var t = a[i]
		a[i] = a[piv]
		a[piv] = t
		for r in range(i + 1, n):
			var f: float = a[r][i] / a[i][i]
			for cc in range(i, n + 1):
				a[r][cc] -= f * a[i][cc]
	var x := [0.0, 0.0, 0.0, 0.0]
	for i in range(n - 1, -1, -1):
		var s: float = a[i][n]
		for cc in range(i + 1, n):
			s -= a[i][cc] * x[cc]
		x[i] = s / a[i][i]
	return x


## A convex hull part round the points (reaching down to `bottom`), at most
## MAX_HULL_POINTS corners; {} when the points are flat or too few.
func hull_part(bottom: float) -> Dictionary:
	var cand := PackedVector3Array()
	# Extreme points in many directions keep the hull small and its shape.
	var dirs := ScanHull.directions(48)
	var picked := {}
	for d in dirs:
		var best := -1
		var bv := -INF
		for i in pts.size():
			var v := pts[i].dot(d)
			if v > bv:
				bv = v
				best = i
		picked[best] = true
	for i in picked:
		cand.append(pts[i])
	# The foot: the lowest ring pushed down to the support.
	var ring := PackedVector3Array()
	for p in cand:
		if p.y < bottom + 0.04:
			ring.append(Vector3(p.x, bottom, p.z))
	cand.append_array(ring)
	var h := ScanHull.hull(cand, MAX_HULL_POINTS)
	if h.is_empty():
		return {}
	var c := Vector3.ZERO
	for v in h.points:
		c += v
	c /= h.points.size()
	var rel := PackedVector3Array()
	for v in h.points:
		rel.append(v - c)
	var planes := []
	for pl in h.planes:
		planes.append(Plane(pl.normal, pl.d - pl.normal.dot(c)))
	return {"t": "hull", "p": c, "b": Basis.IDENTITY, "pts": rel, "planes": planes, "role": "object", "soft": false}


# ---------------------------------------------------------------- colours

## Each part's colour: the main colour of the points nearest to it (see main_colour);
## parts no coloured point is near get the main colour of all. Sets q.c on every part,
## and q.nocol where the scan had no colour for it at all.
func colour_parts(parts: Array) -> void:
	var lists := []
	for q in parts:
		lists.append([])
	for i in pts.size():
		var best := -1
		var bd := 0.04
		for k in parts.size():
			var d := absf(sdf_part(parts[k], pts[i]))
			if d < bd:
				bd = d
				best = k
		if best >= 0:
			lists[best].append(col[i])
	var all := []
	for i in pts.size():
		all.append(col[i])
	var fallback = main_colour(all)
	for k in parts.size():
		var c = main_colour(lists[k]) if lists[k].size() >= 4 else null
		if c == null:
			c = fallback
		parts[k].c = c if c != null else Color(0.6, 0.6, 0.6)
		parts[k].nocol = c == null


## The phone writes this grey for points no photo saw (FPV Scan's BundleWriter).
const NO_COLOUR := 150.0 / 255.0

static func _uncoloured(c: Color) -> bool:
	return absf(c.r - NO_COLOUR) < 0.003 and absf(c.g - NO_COLOUR) < 0.003 and absf(c.b - NO_COLOUR) < 0.003


## The colour most of the points have: points without a colour left out, the fullest of
## 6 x 6 x 6 colour bins (with its neighbours), the median inside it. A beige sofa with red cushions is beige,
## not the pink a plain median would give. null when no point has a colour.
static func main_colour(cs: Array) -> Variant:
	var bins := {}
	for c in cs:
		if _uncoloured(c):
			continue
		var key := Vector3i(int(clampf(c.r, 0, 0.999) * 6), int(clampf(c.g, 0, 0.999) * 6), int(clampf(c.b, 0, 0.999) * 6))
		if not bins.has(key):
			bins[key] = []
		bins[key].append(c)
	if bins.is_empty():
		return null
	# The fullest neighbourhood of bins: a colour on a bin edge is not split in two.
	var best_k := Vector3i.ZERO
	var best_n := -1
	for k in bins:
		var n := 0
		for dx in [-1, 0, 1]:
			for dy in [-1, 0, 1]:
				for dz in [-1, 0, 1]:
					n += bins.get(k + Vector3i(dx, dy, dz), []).size()
		if n > best_n:
			best_n = n
			best_k = k
	var best := []
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				best.append_array(bins.get(best_k + Vector3i(dx, dy, dz), []))
	return median_colour(best)


## The lightest colour a fair share (`share`) of the points have: a desk's wood round the
## dark screens and papers standing on it. null when no point has a colour.
static func light_colour(cs: Array, share := 0.15) -> Variant:
	var bins := {}
	var n := 0
	for c in cs:
		if _uncoloured(c):
			continue
		n += 1
		var key := Vector3i(int(clampf(c.r, 0, 0.999) * 6), int(clampf(c.g, 0, 0.999) * 6), int(clampf(c.b, 0, 0.999) * 6))
		if not bins.has(key):
			bins[key] = []
		bins[key].append(c)
	var best = null
	for k in bins:
		if bins[k].size() < share * n:
			continue
		var m := median_colour(bins[k])
		if best == null or m.get_luminance() > (best as Color).get_luminance():
			best = m
	return best if best != null else main_colour(cs)


static func median_colour(cs: Array) -> Color:
	if cs.is_empty():
		return Color(0.6, 0.6, 0.6)
	var r := PackedFloat32Array()
	var g := PackedFloat32Array()
	var b := PackedFloat32Array()
	for c in cs:
		r.append(c.r)
		g.append(c.g)
		b.append(c.b)
	r.sort()
	g.sort()
	b.sort()
	var m := cs.size() / 2
	return Color(r[m], g[m], b[m])
