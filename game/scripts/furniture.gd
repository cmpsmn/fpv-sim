class_name Furniture
extends RefCounted
## Furniture and garden pieces for detailed maps, built through a DetailKit. Each takes a
## floor position and a heading (degrees; 0 = the piece faces +z, its back towards -z) and
## records its own collision boxes. Small things (books, fruit, leaves) are drawn but have
## no collision box of their own: the piece they sit on or in has one.

const BOOKS := [Color(0.85, 0.3, 0.3), Color(0.3, 0.5, 0.8), Color(0.95, 0.8, 0.35), Color(0.4, 0.7, 0.5),
	Color(0.9, 0.9, 0.85), Color(0.25, 0.25, 0.3), Color(0.7, 0.45, 0.7), Color(0.95, 0.55, 0.3)]


# ---------------------------------------------------------------- living

## Model turns: degrees that make each model face +z (checked on the review sheet).
const MODEL_YAW := {"coffee_modern": 90.0}


## Places a CC0 model in the current frame (see DetailKit.model); false when the map
## doesn't use models or it isn't built.
static func _model(k: DetailKit, name: String, fit := Vector3.ZERO, pos := Vector3.ZERO, yaw := 0.0,
		uniform := false) -> bool:
	var turn := float(MODEL_YAW.get(name, 0.0))
	if absf(fposmod(turn, 180.0) - 90.0) < 1.0:
		fit = Vector3(fit.z, fit.y, fit.x)  # the model's own width runs along the piece's depth
	return k.model(name, pos, yaw + turn, fit, uniform)


static func sofa(k: DetailKit, p: Vector3, yaw: float, w := 2.2, key := "sofa", pillow := "pillow") -> void:
	k.place(p, yaw)
	if _model(k, "sofa_modern", Vector3(w, 0, 0)):
		k.unplace()
		return
	var arm := 0.2
	var n := maxi(2, int(round((w - 2 * arm) / 0.7)))
	var cw := (w - 2 * arm) / n
	# Base on short tapered legs, the seat deck and the back frame.
	k.rbox(Vector3(w, 0.13, 0.9), Vector3(0, 0.165, 0), key, 0.03)
	k.rbox(Vector3(w - 2 * arm, 0.12, 0.82), Vector3(0, 0.29, 0.02), key, 0.04)
	k.rbox(Vector3(w, 0.46, 0.2), Vector3(0, 0.5, -0.35), key, 0.06)
	for x in [-(w / 2 - 0.06), w / 2 - 0.06]:
		for z in [-0.38, 0.38]:
			k.cyl(0.025, 0.016, 0.1, Vector3(x, 0.05, z), "walnut", Vector3(z * 20, 0, -signf(x) * 8), false)
	# Rolled arms.
	for side in [-1.0, 1.0]:
		var x: float = side * (w / 2 - arm / 2)
		k.rbox(Vector3(arm, 0.4, 0.9), Vector3(x, 0.42, 0), key, 0.05)
		k.cyl(0.11, 0.11, 0.9, Vector3(x + side * 0.01, 0.62, 0), key, Vector3(90, 0, 0))
	# Plump seat cushions and back cushions leaning back.
	for i in n:
		var x := -w / 2 + arm + cw * (i + 0.5)
		k.rbox(Vector3(cw - 0.015, 0.17, 0.68), Vector3(x, 0.43, 0.06), key, 0.07)
		k.rbox(Vector3(cw - 0.02, 0.5, 0.2), Vector3(x, 0.74, -0.2), key, 0.09, Vector3(-14, 0, 0))
	# Scatter cushions.
	k.rbox(Vector3(0.44, 0.42, 0.14), Vector3(-w / 2 + arm + 0.28, 0.72, -0.04), pillow, 0.08, Vector3(-18, 14, 8), false)
	k.rbox(Vector3(0.4, 0.4, 0.13), Vector3(w / 2 - arm - 0.28, 0.71, -0.05), "pillow2", 0.08, Vector3(-18, -12, -6), false)
	k.unplace()


static func armchair(k: DetailKit, p: Vector3, yaw: float, key := "velvet") -> void:
	k.place(p, yaw)
	if _model(k, "armchair_lounge" if key == "leather" else "armchair_modern"):
		k.unplace()
		return
	k.rbox(Vector3(0.86, 0.14, 0.84), Vector3(0, 0.17, 0), key, 0.03)
	k.rbox(Vector3(0.86, 0.6, 0.18), Vector3(0, 0.52, -0.33), key, 0.07, Vector3(-6, 0, 0))
	for side in [-1.0, 1.0]:
		var x: float = side * 0.36
		k.rbox(Vector3(0.15, 0.36, 0.82), Vector3(x, 0.42, 0.01), key, 0.05)
		k.cyl(0.085, 0.085, 0.82, Vector3(x + side * 0.01, 0.6, 0.01), key, Vector3(90, 0, 0))
	k.rbox(Vector3(0.56, 0.16, 0.66), Vector3(0, 0.33, 0.06), key, 0.07)
	k.rbox(Vector3(0.55, 0.42, 0.16), Vector3(0, 0.64, -0.2), key, 0.08, Vector3(-12, 0, 0))
	for x in [-0.37, 0.37]:
		for z in [-0.36, 0.36]:
			k.cyl(0.024, 0.015, 0.1, Vector3(x, 0.05, z), "walnut", Vector3(z * 20, 0, -signf(x) * 8), false)
	k.unplace()


static func coffee_table(k: DetailKit, p: Vector3, yaw: float, w := 1.1, d := 0.55) -> void:
	k.place(p, yaw)
	if _model(k, "coffee_modern", Vector3(w, 0, d)):
		k.unplace()
		return
	k.rbox(Vector3(w, 0.04, d), Vector3(0, 0.42, 0), "oak", 0.018)
	k.rbox(Vector3(w - 0.1, 0.025, d - 0.1), Vector3(0, 0.12, 0), "oak", 0.01, Vector3.ZERO, false)
	for x in [-w / 2 + 0.05, w / 2 - 0.05]:
		for z in [-d / 2 + 0.05, d / 2 - 0.05]:
			k.cyl(0.02, 0.013, 0.4, Vector3(x, 0.2, z), "oak", Vector3.ZERO, false)
	k.dynamic_gi(k.rbox(Vector3(0.26, 0.03, 0.2), Vector3(-w * 0.27, 0.455, 0.05), "art2", 0.004, Vector3(0, 8, 0), false))
	k.dynamic_gi(k.cyl(0.13, 0.07, 0.07, Vector3(w * 0.3, 0.475, 0.0), "ceramic", Vector3.ZERO, false))
	k.dynamic_gi(k.ball(0.04, Vector3(w * 0.28, 0.52, 0.0), "fruit"))
	k.unplace()


static func rug(k: DetailKit, p: Vector3, yaw: float, size: Vector2, key := "rug", border := "rug_border") -> void:
	k.place(p, yaw)
	k.rbox(Vector3(size.x, 0.01, size.y), Vector3(0, 0.005, 0), border, 0.004, Vector3.ZERO, false)
	k.rbox(Vector3(size.x - 0.2, 0.012, size.y - 0.2), Vector3(0, 0.007, 0), key, 0.004, Vector3.ZERO, false)
	k.unplace()


static func tv_unit(k: DetailKit, p: Vector3, yaw: float, w := 1.8, tv := 1.45) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(w, 0.42, 0.4), Vector3(0, 0.3, 0), "walnut", 0.02)
	k.rbox(Vector3(tv, tv * 0.58, 0.035), Vector3(0, 0.6 + tv * 0.33, -0.16), "black", 0.008)
	k.rbox(Vector3(tv - 0.04, tv * 0.58 - 0.04, 0.01), Vector3(0, 0.6 + tv * 0.33, -0.14), "screen", 0.002, Vector3.ZERO, false)
	k.rbox(Vector3(0.9, 0.06, 0.08), Vector3(0, 0.55, 0), "black", 0.025, Vector3.ZERO, false)
	k.unplace()


## A wall picture: frame and canvas, its back against the wall.
static func picture(k: DetailKit, p: Vector3, yaw: float, w: float, h: float, art := "art1", frame := "black") -> void:
	k.place(p, yaw)
	var b := 0.08 if frame == "black" else 0.2
	var d := 0.03 if frame == "black" else 0.06
	k.rbox(Vector3(w, h, d), Vector3(0, 0, d / 2), frame, 0.005 if frame == "black" else 0.02, Vector3.ZERO, false)
	k.rbox(Vector3(w - b, h - b, 0.02), Vector3(0, 0, d), art, 0.003, Vector3.ZERO, false)
	k.unplace()


static func bookshelf(k: DetailKit, p: Vector3, yaw: float, w := 1.0, h := 1.9) -> void:
	k.place(p, yaw)
	if _model(k, "shelves_steel", Vector3(w, h, 0.34)):
		k.unplace()
		return
	k.solid_only(Vector3(w + 0.03, h + 0.02, 0.34), Vector3(0, h / 2, 0))
	for x in [-w / 2, w / 2]:
		k.rbox(Vector3(0.03, h, 0.32), Vector3(x, h / 2, 0), "walnut", 0.008, Vector3.ZERO, false)
	k.rbox(Vector3(w, h, 0.02), Vector3(0, h / 2, -0.15), "walnut", 0.004, Vector3.ZERO, false)
	var shelves := int(h / 0.36)
	for n in shelves + 1:
		var y := 0.05 + n * (h - 0.08) / shelves
		k.rbox(Vector3(w, 0.03, 0.32), Vector3(0, y, 0), "walnut", 0.008, Vector3.ZERO, false)
		if n == shelves:
			continue
		var x := -w / 2 + 0.03
		while x < w / 2 - 0.06:
			var bw := k.rng.randf_range(0.025, 0.05)
			var bh := k.rng.randf_range(0.22, 0.31)
			if k.rng.randf() < 0.12:
				x += 0.08
				continue
			var col: Color = BOOKS[k.rng.randi() % BOOKS.size()]
			k.dynamic_gi(k.rbox(Vector3(bw, bh, 0.22), Vector3(x + bw / 2, y + 0.015 + bh / 2, 0.02), "art1", 0.0,
				Vector3.ZERO, false, col.darkened(0.25)))
			x += bw + 0.003
	k.unplace()


static func plant(k: DetailKit, p: Vector3, size := 1.0) -> void:
	k.place(p, k.rng.randf() * 360.0)
	if _model(k, "plant_potted", Vector3(0, 1.3 * size, 0), Vector3.ZERO, 0.0, true):
		k.unplace()
		return
	k.cyl(0.2 * size, 0.15 * size, 0.4 * size, Vector3(0, 0.2 * size, 0), "pot")
	k.solid_only(Vector3(0.7, 1.1, 0.7) * size, Vector3(0, 0.95 * size, 0))
	for i in int(22 * size):
		var a := k.rng.randf() * TAU
		var hgt := k.rng.randf_range(0.6, 1.5) * size
		var rad := k.rng.randf_range(0.05, 0.35) * size
		k.dynamic_gi(k.ball(0.11 * size, Vector3(cos(a) * rad, hgt, sin(a) * rad), "leaf" if i % 2 == 0 else "leaf2",
			Vector3(1.0, 0.18, 0.6), Vector3(k.rng.randf_range(-35, 35), rad_to_deg(-a), k.rng.randf_range(-25, 25))))
	k.unplace()


static func floor_lamp(k: DetailKit, p: Vector3) -> void:
	k.place(p)
	k.cyl(0.14, 0.15, 0.025, Vector3(0, 0.0125, 0), "black")
	k.cyl(0.012, 0.012, 1.45, Vector3(0, 0.74, 0), "black")
	k.cyl(0.17, 0.2, 0.28, Vector3(0, 1.58, 0), "shade", Vector3.ZERO, true, false)
	k.lamp(Vector3(0, 1.4, 0), 0.6, 3.5)
	k.unplace()


## A pendant lamp hanging from a ceiling at height `ceiling`, its shade at `y`.
static func pendant(k: DetailKit, p: Vector3, ceiling: float, y := 1.9, key := "shade_metal", energy := 0.8) -> void:
	k.place(p)
	k.cyl(0.004, 0.004, ceiling - y - 0.1, Vector3(0, (ceiling + y + 0.1) / 2, 0), "black")
	k.cyl(0.05, 0.24, 0.22, Vector3(0, y, 0), key, Vector3.ZERO, true, false)
	k.ball(0.045, Vector3(0, y - 0.07, 0), "bulb")
	k.lamp(Vector3(0, y - 0.15, 0), energy, 3.5)
	k.unplace()


# ---------------------------------------------------------------- dining

static func _chair(k: DetailKit, cx: Transform3D, seat := "black", wood := "oak") -> void:
	# Upholstered seat on a wooden frame, tapered front legs, back legs that rise into the
	# back posts, a padded back.
	k.shape_at(Vector3(0.46, 0.06, 0.44), cx * DetailKit.xform(Vector3(0, 0.43, 0), Vector3.ZERO), wood, 0.01)
	k.shape_at(Vector3(0.44, 0.07, 0.42), cx * DetailKit.xform(Vector3(0, 0.49, 0.01), Vector3.ZERO), seat, 0.03)
	for lx in [-0.2, 0.2]:
		k.shape_at(Vector3(0.04, 0.42, 0.04), cx * DetailKit.xform(Vector3(lx, 0.2, 0.19), Vector3(-3, 0, 0)), wood, 0.008)
		k.shape_at(Vector3(0.04, 0.98, 0.04), cx * DetailKit.xform(Vector3(lx, 0.48, -0.22), Vector3(-6, 0, 0)), wood, 0.008)
	k.shape_at(Vector3(0.38, 0.34, 0.06), cx * DetailKit.xform(Vector3(0, 0.76, -0.235), Vector3(-8, 0, 0)), seat, 0.025)
	k.shape_at(Vector3(0.44, 0.05, 0.035), cx * DetailKit.xform(Vector3(0, 0.95, -0.25), Vector3(-8, 0, 0)), wood, 0.012)


## A dining table `len` long (along x) with chairs on both long sides, two per 0.7 m.
static func dining(k: DetailKit, p: Vector3, yaw: float, len := 1.4, wid := 0.8, seat := "black") -> void:
	k.place(p, yaw)
	if k.models and DetailKit.model_mesh("dining_table") and DetailKit.model_mesh("chair_dining"):
		_model(k, "dining_table", Vector3(len, 0.76, wid))
		var n := maxi(1, int(len / 0.7))
		for i in n:
			var x := -len / 2 + len * (i + 0.5) / n
			_model(k, "chair_dining", Vector3.ZERO, Vector3(x, 0, -wid / 2 - 0.22), 0.0)
			_model(k, "chair_dining", Vector3.ZERO, Vector3(x, 0, wid / 2 + 0.22), 180.0)
		k.unplace()
		return
	# A thick top with a soft edge on an apron and square tapered legs.
	k.rbox(Vector3(len, 0.05, wid), Vector3(0, 0.745, 0), "oak", 0.02)
	k.rbox(Vector3(len - 0.14, 0.08, wid - 0.14), Vector3(0, 0.68, 0), "oak", 0.005, Vector3.ZERO, false)
	for x in [-len / 2 + 0.09, len / 2 - 0.09]:
		for z in [-wid / 2 + 0.09, wid / 2 - 0.09]:
			k.cyl(0.032, 0.02, 0.72, Vector3(x, 0.36, z), "oak")
	var per_side := maxi(1, int(len / 0.7))
	for i in per_side:
		var x := -len / 2 + len * (i + 0.5) / per_side
		_chair(k, Transform3D(Basis(), Vector3(x, 0, -wid / 2 - 0.22)), seat)
		_chair(k, Transform3D(Basis(Vector3.UP, PI), Vector3(x, 0, wid / 2 + 0.22)), seat)
	k.cyl(0.05, 0.035, 0.22, Vector3(0, 0.87, 0), "ceramic")
	for i in 5:
		var a := i * TAU / 5.0
		k.dynamic_gi(k.ball(0.04, Vector3(cos(a) * 0.07, 1.02 + (i % 2) * 0.05, sin(a) * 0.07), ["fruit2", "art3", "pillow"][i % 3]))
	k.solid_only(Vector3(0.22, 0.14, 0.22), Vector3(0, 1.04, 0))
	k.unplace()


# ---------------------------------------------------------------- kitchen

## A kitchen run `len` long along x, its back to -z: base cabinets, worktop, a sink and
## a hob, wall cabinets above (unless `upper` is false).
static func kitchen_run(k: DetailKit, p: Vector3, yaw: float, len: float, upper := true, front := "lacquer",
		top := "marble") -> void:
	k.place(p, yaw)
	k.rbox(Vector3(len, 0.84, 0.6), Vector3(0, 0.46, 0), front, 0.006)
	k.box(Vector3(len, 0.08, 0.56), Vector3(0, 0.04, -0.02), "black", Vector3.ZERO, false)
	k.rbox(Vector3(len + 0.02, 0.04, 0.64), Vector3(0, 0.9, 0.02), top, 0.004, Vector3.ZERO, false)
	var doors := int(len / 0.6)
	for i in doors:
		var x := -len / 2 + 0.6 * (i + 0.5)
		k.box(Vector3(0.004, 0.7, 0.01), Vector3(x + 0.3, 0.45, 0.305), "black", Vector3.ZERO, false)
		k.box(Vector3(0.12, 0.012, 0.02), Vector3(x, 0.8, 0.31), "steel", Vector3.ZERO, false)
	# Sink and tap, hob.
	k.box(Vector3(0.5, 0.01, 0.4), Vector3(-len * 0.2, 0.921, 0.02), "steel", Vector3.ZERO, false)
	k.cyl(0.012, 0.012, 0.3, Vector3(-len * 0.2, 1.07, -0.22), "steel", Vector3.ZERO, false)
	k.cyl(0.01, 0.01, 0.18, Vector3(-len * 0.2, 1.2, -0.13), "steel", Vector3(90, 0, 0), false)
	k.box(Vector3(0.6, 0.008, 0.5), Vector3(len * 0.22, 0.924, 0.02), "black", Vector3.ZERO, false)
	if upper:
		k.rbox(Vector3(len, 0.7, 0.35), Vector3(0, 1.85, -0.125), front, 0.006)
		for i in doors:
			k.box(Vector3(0.004, 0.66, 0.01), Vector3(-len / 2 + 0.6 * (i + 1), 1.85, 0.05), "black", Vector3.ZERO, false)
		k.box(Vector3(len, 0.6, 0.01), Vector3(0, 1.21, -0.295), "tile", Vector3.ZERO, false)
	k.unplace()


static func fridge(k: DetailKit, p: Vector3, yaw: float) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(0.7, 2.2, 0.62), Vector3(0, 1.1, 0), "lacquer", 0.008)
	k.box(Vector3(0.69, 0.006, 0.01), Vector3(0, 1.3, 0.312), "black", Vector3.ZERO, false)
	for y in [1.0, 1.6]:
		k.box(Vector3(0.02, 0.3, 0.03), Vector3(0.28, y, 0.33), "steel", Vector3.ZERO, false)
	k.unplace()


static func island(k: DetailKit, p: Vector3, yaw: float, len := 2.0, stools := 3) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(len, 0.86, 0.9), Vector3(0, 0.45, 0), "lacquer_dark", 0.008)
	k.rbox(Vector3(len + 0.1, 0.04, 1.1), Vector3(0, 0.9, 0.1), "marble", 0.006)
	for i in stools:
		var x := -len / 2 + len * (i + 0.5) / stools
		k.cyl(0.19, 0.19, 0.05, Vector3(x, 0.66, 0.85), "leather")
		k.cyl(0.02, 0.02, 0.64, Vector3(x, 0.32, 0.85), "steel")
		k.cyl(0.18, 0.2, 0.02, Vector3(x, 0.01, 0.85), "steel", Vector3.ZERO, false)
		k.dynamic_gi(k.cyl(0.13, 0.13, 0.01, Vector3(x, 0.25, 0.85), "steel", Vector3(0, 0, 0), false))
	k.dynamic_gi(k.cyl(0.14, 0.08, 0.08, Vector3(0, 0.96, 0), "ceramic", Vector3.ZERO, false))
	for i in 4:
		k.dynamic_gi(k.ball(0.04, Vector3(-0.04 + (i % 2) * 0.07, 1.0, -0.03 + (i / 2) * 0.06), "fruit" if i % 2 else "fruit2"))
	k.unplace()


# ---------------------------------------------------------------- bedroom and office

## A bed, headboard at -z; `bedside`: bedside tables with lamps either side.
static func bed(k: DetailKit, p: Vector3, yaw: float, w := 1.8, l := 2.1, blanket := "blanket",
		bedside := true) -> void:
	k.place(p, yaw)
	# Frame on legs, mattress, a duvet that hangs over the sides and the foot.
	k.rbox(Vector3(w + 0.1, 0.22, l + 0.05), Vector3(0, 0.22, 0), "walnut", 0.02)
	for x in [-w / 2, w / 2]:
		for z in [-l / 2 + 0.05, l / 2]:
			k.rbox(Vector3(0.07, 0.12, 0.07), Vector3(x, 0.06, z), "walnut", 0.01, Vector3.ZERO, false)
	k.rbox(Vector3(w, 0.24, l - 0.05), Vector3(0, 0.44, 0.02), "bedding", 0.08)
	var dl := l * 0.7
	var dz := l / 2 - dl / 2 + 0.04
	k.rbox(Vector3(w + 0.08, 0.08, dl), Vector3(0, 0.6, dz), blanket, 0.04)
	for side in [-1.0, 1.0]:
		k.rbox(Vector3(0.04, 0.32, dl), Vector3(side * (w / 2 + 0.03), 0.47, dz), blanket, 0.02, Vector3.ZERO, false)
	k.rbox(Vector3(w + 0.08, 0.32, 0.04), Vector3(0, 0.47, l / 2 + 0.05), blanket, 0.02, Vector3.ZERO, false)
	# A folded throw across the foot.
	k.rbox(Vector3(w + 0.12, 0.05, 0.42), Vector3(0, 0.66, l / 2 - 0.3), "pillow2", 0.02, Vector3.ZERO, false)
	# A tall upholstered headboard with vertical channels.
	var hz := -l / 2 - 0.04
	k.rbox(Vector3(w + 0.24, 1.25, 0.1), Vector3(0, 0.72, hz), "velvet", 0.04)
	var ch := 6
	for i in ch:
		var x := -(w + 0.1) / 2 + (w + 0.1) * (i + 0.5) / ch
		k.rbox(Vector3((w + 0.1) / ch - 0.025, 0.95, 0.06), Vector3(x, 0.86, hz + 0.06), "velvet", 0.028, Vector3.ZERO, false)
	# Pillows: two big ones against the headboard, two in front.
	for x in [-w / 4, w / 4]:
		k.rbox(Vector3(w / 2 - 0.1, 0.5, 0.15), Vector3(x, 0.84, -l / 2 + 0.16), "bedding", 0.08, Vector3(-16, 0, 0))
		k.rbox(Vector3(w / 2 - 0.18, 0.16, 0.42), Vector3(x, 0.68, -l / 2 + 0.42), "pillow", 0.07, Vector3(-24, 0, 0), false)
	# Bedside tables with a drawer and a lamp.
	if not bedside:
		k.unplace()
		return
	for side in [-1.0, 1.0]:
		var x: float = side * (w / 2 + 0.34)
		k.rbox(Vector3(0.48, 0.52, 0.42), Vector3(x, 0.3, -l / 2 + 0.24), "walnut", 0.015)
		k.box(Vector3(0.4, 0.005, 0.01), Vector3(x, 0.42, -l / 2 + 0.455), "black", Vector3.ZERO, false)
		k.cyl(0.015, 0.015, 0.08, Vector3(x, 0.48, -l / 2 + 0.46), "gold", Vector3(90, 0, 0), false)
		for lx in [-0.2, 0.2]:
			k.cyl(0.015, 0.01, 0.06, Vector3(x + lx, 0.03, -l / 2 + 0.24), "walnut", Vector3.ZERO, false)
		k.cyl(0.07, 0.09, 0.28, Vector3(x, 0.7, -l / 2 + 0.22), "ceramic")
		k.cyl(0.13, 0.17, 0.22, Vector3(x, 0.94, -l / 2 + 0.22), "shade", Vector3.ZERO, true, false)
	k.lamp(Vector3(w / 2 + 0.34, 0.85, -l / 2 + 0.22), 0.25, 2.5)
	k.unplace()


static func wardrobe(k: DetailKit, p: Vector3, yaw: float, w := 2.0, h := 2.3) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(w, h, 0.6), Vector3(0, h / 2, 0), "lacquer", 0.006)
	var doors := int(w / 0.5)
	for i in doors - 1:
		k.box(Vector3(0.004, h - 0.1, 0.01), Vector3(-w / 2 + w * (i + 1) / doors, h / 2, 0.302), "black", Vector3.ZERO, false)
	for i in doors:
		k.box(Vector3(0.015, 0.4, 0.03), Vector3(-w / 2 + w * (i + 0.5) / doors + (0.15 if i % 2 == 0 else -0.15), 1.1, 0.31), "gold", Vector3.ZERO, false)
	k.unplace()


static func desk(k: DetailKit, p: Vector3, yaw: float, w := 1.6) -> void:
	k.place(p, yaw)
	if not _model(k, "desk_metal", Vector3(w, 0.757, 0.75)):
		k.rbox(Vector3(w, 0.035, 0.75), Vector3(0, 0.74, 0), "oak", 0.01)
		for x in [-w / 2 + 0.05, w / 2 - 0.05]:
			k.rbox(Vector3(0.05, 0.72, 0.68), Vector3(x, 0.36, 0), "black", 0.01)
	k.rbox(Vector3(0.7, 0.4, 0.03), Vector3(0, 1.13, -0.22), "black", 0.006)
	k.rbox(Vector3(0.67, 0.37, 0.01), Vector3(0, 1.13, -0.205), "screen", 0.002, Vector3.ZERO, false)
	k.cyl(0.02, 0.02, 0.2, Vector3(0, 0.86, -0.25), "black", Vector3.ZERO, false)
	k.dynamic_gi(k.rbox(Vector3(0.45, 0.02, 0.15), Vector3(0, 0.77, 0.08), "black", 0.005, Vector3.ZERO, false))
	k.dynamic_gi(k.cyl(0.04, 0.035, 0.1, Vector3(0.5, 0.81, 0.05), "ceramic", Vector3.ZERO, false))
	# Office chair, pulled out a bit.
	k.cyl(0.25, 0.28, 0.04, Vector3(0, 0.05, 0.6), "black")
	k.cyl(0.025, 0.025, 0.42, Vector3(0, 0.27, 0.6), "steel")
	k.rbox(Vector3(0.5, 0.08, 0.48), Vector3(0, 0.5, 0.6), "black", 0.03)
	k.rbox(Vector3(0.48, 0.6, 0.06), Vector3(0, 0.88, 0.86), "black", 0.03, Vector3(10, 0, 0))
	k.unplace()


# ---------------------------------------------------------------- bathroom

static func bathtub(k: DetailKit, p: Vector3, yaw: float) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(1.75, 0.58, 0.8), Vector3(0, 0.29, 0), "ceramic", 0.08)
	k.rbox(Vector3(1.55, 0.05, 0.6), Vector3(0, 0.52, 0), "water_clear", 0.08, Vector3.ZERO, false)
	k.cyl(0.015, 0.015, 0.25, Vector3(-0.8, 0.7, 0), "steel", Vector3.ZERO, false)
	k.unplace()


## A walk-in shower: tray, glass screen along +z, a rain head.
static func shower(k: DetailKit, p: Vector3, yaw: float, w := 1.0) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(w, 0.04, w), Vector3(0, 0.02, 0), "marble", 0.01, Vector3.ZERO, false)
	k.box(Vector3(w, 2.0, 0.01), Vector3(0, 1.02, w / 2), "glass")
	k.cyl(0.015, 0.015, 0.3, Vector3(0, 2.1, -w / 2 + 0.15), "steel", Vector3(90, 0, 0))
	k.cyl(0.13, 0.13, 0.015, Vector3(0, 2.0, -w / 2 + 0.3), "steel")
	k.unplace()


static func toilet(k: DetailKit, p: Vector3, yaw: float) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(0.38, 0.4, 0.55), Vector3(0, 0.2, 0.05), "ceramic", 0.12)
	k.rbox(Vector3(0.4, 0.04, 0.5), Vector3(0, 0.42, 0.06), "ceramic", 0.04, Vector3.ZERO, false)
	k.rbox(Vector3(0.4, 0.35, 0.16), Vector3(0, 0.6, -0.22), "ceramic", 0.04)
	k.unplace()


## A vanity with a basin and a mirror above.
static func vanity(k: DetailKit, p: Vector3, yaw: float, w := 1.2) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(w, 0.5, 0.5), Vector3(0, 0.6, 0), "walnut", 0.01)
	k.rbox(Vector3(w + 0.02, 0.04, 0.52), Vector3(0, 0.87, 0.01), "marble", 0.004, Vector3.ZERO, false)
	k.cyl(0.2, 0.16, 0.14, Vector3(0, 0.96, 0.02), "ceramic")
	k.cyl(0.012, 0.012, 0.2, Vector3(0, 0.98, -0.18), "steel", Vector3.ZERO, false)
	k.rbox(Vector3(w - 0.1, 0.9, 0.02), Vector3(0, 1.55, -0.24), "mirror", 0.01, Vector3.ZERO, false)
	k.unplace()


# ---------------------------------------------------------------- garden and street

static func tree(k: DetailKit, p: Vector3, h := 8.0, crown := 4.0, low := 2.5) -> void:
	k.place(p, k.rng.randf() * 360.0)
	var top := h - low
	var balls: Array = []
	var lowest := h
	for i in 9:
		var a := k.rng.randf() * TAU
		var rr := k.rng.randf_range(0.0, crown * 0.3)
		var y := low + k.rng.randf_range(0.25, 0.8) * top
		var r := crown * k.rng.randf_range(0.28, 0.42) * (1.2 - (y - low) / top * 0.5)
		balls.append([Vector3(cos(a) * rr, y, sin(a) * rr), r])
		lowest = minf(lowest, y)
	# The trunk runs up into the crown, and a branch reaches into each outer leaf cluster,
	# so no clump floats.
	var trunk_top := maxf(low + 1.0, lowest + 0.4)
	var rb := 0.2 + h * 0.018
	k.cyl(0.12 + h * 0.01, rb, trunk_top, Vector3(0, trunk_top / 2, 0), "bark")
	var fork := Vector3(0, minf(trunk_top, low + 0.6), 0)
	for b in balls:
		var c: Vector3 = b[0]
		var reach := c - fork
		if Vector2(c.x, c.z).length() < 0.4 * float(b[1]) or reach.length() < 0.3:
			continue
		var yv := reach.normalized()
		var xv := yv.cross(Vector3.FORWARD if absf(yv.z) < 0.9 else Vector3.RIGHT).normalized()
		var xf := Transform3D(Basis(xv, yv, xv.cross(yv)), fork + reach * 0.5)
		k.cyl_at(0.05 + h * 0.004, 0.08 + h * 0.007, reach.length(), xf, "bark", false)
	for i in balls.size():
		k.ball(balls[i][1], balls[i][0], "foliage" if i % 3 else "foliage_light", Vector3(1, 0.8, 1), Vector3.ZERO, true)
	k.unplace()


## A slim cypress-like tree (villa gardens).
static func cypress(k: DetailKit, p: Vector3, h := 6.0) -> void:
	k.place(p)
	k.cyl(0.08, 0.1, 0.6, Vector3(0, 0.3, 0), "bark")
	k.ball(0.55, Vector3(0, h * 0.5 + 0.3, 0), "hedge", Vector3(1, h / 1.1, 1), Vector3.ZERO, true)
	k.unplace()


static func bush(k: DetailKit, p: Vector3, r := 0.6) -> void:
	k.place(p)
	k.ball(r, Vector3(0, r * 0.7, 0), "hedge", Vector3(1.2, 0.8, 1.0), Vector3(0, k.rng.randf() * 180, 0), true)
	k.unplace()


## A clipped hedge from `a` to `b` (floor plan points).
static func hedge(k: DetailKit, a: Vector2, b: Vector2, h := 1.6, thick := 0.9) -> void:
	var d := b - a
	k.place(Vector3((a.x + b.x) / 2, 0, (a.y + b.y) / 2), rad_to_deg(atan2(-d.y, d.x)))
	k.rbox(Vector3(d.length(), h, thick), Vector3(0, h / 2, 0), "hedge", 0.25)
	k.unplace()


## A park bench, facing +z.
static func bench(k: DetailKit, p: Vector3, yaw: float) -> void:
	k.place(p, yaw)
	for z in [-0.12, 0.0, 0.12]:
		k.rbox(Vector3(1.6, 0.035, 0.1), Vector3(0, 0.45, z), "oak", 0.01, Vector3.ZERO, false)
	for y in [0.62, 0.76]:
		k.rbox(Vector3(1.6, 0.1, 0.03), Vector3(0, y, -0.2), "oak", 0.01, Vector3(-12, 0, 0), false)
	k.solid_only(Vector3(1.6, 0.85, 0.45), Vector3(0, 0.425, -0.02))
	for x in [-0.7, 0.7]:
		k.rbox(Vector3(0.05, 0.45, 0.4), Vector3(x, 0.225, 0), "black", 0.01, Vector3.ZERO, false)
		k.rbox(Vector3(0.05, 0.4, 0.04), Vector3(x, 0.65, -0.19), "black", 0.01, Vector3(-12, 0, 0), false)
	k.unplace()


static func street_lamp(k: DetailKit, p: Vector3, h := 4.2) -> void:
	k.place(p)
	k.cyl(0.12, 0.16, 0.5, Vector3(0, 0.25, 0), "black")
	k.cyl(0.05, 0.07, h, Vector3(0, h / 2, 0), "black")
	k.cyl(0.12, 0.25, 0.35, Vector3(0, h + 0.1, 0), "black")
	k.ball(0.14, Vector3(0, h - 0.05, 0), "lamp_glow", Vector3(1, 0.8, 1))
	k.unplace()


static func lounger(k: DetailKit, p: Vector3, yaw: float) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(0.7, 0.1, 1.4), Vector3(0, 0.3, 0.2), "canvas", 0.04)
	k.rbox(Vector3(0.7, 0.1, 0.7), Vector3(0, 0.55, -0.7), "canvas", 0.04, Vector3(-40, 0, 0))
	for x in [-0.3, 0.3]:
		for z in [-0.6, 0.8]:
			k.cyl(0.02, 0.02, 0.26, Vector3(x, 0.13, z), "steel", Vector3.ZERO, false)
	k.unplace()


static func umbrella(k: DetailKit, p: Vector3) -> void:
	k.place(p)
	k.cyl(0.03, 0.03, 2.4, Vector3(0, 1.2, 0), "oak")
	k.cyl(0.05, 1.4, 0.45, Vector3(0, 2.3, 0), "canvas", Vector3.ZERO, true, false)
	k.cyl(0.3, 0.3, 0.08, Vector3(0, 0.04, 0), "concrete")
	k.unplace()


## A parked car along x.
static func car(k: DetailKit, p: Vector3, yaw: float, key := "paint_red") -> void:
	k.place(p, yaw)
	k.rbox(Vector3(4.3, 0.7, 1.8), Vector3(0, 0.6, 0), key, 0.25)
	k.rbox(Vector3(2.3, 0.55, 1.6), Vector3(-0.2, 1.15, 0), "window_dark", 0.22)
	for x in [-1.35, 1.35]:
		for z in [-0.82, 0.82]:
			k.cyl(0.33, 0.33, 0.22, Vector3(x, 0.33, z), "black", Vector3(90, 0, 0), false)
	k.unplace()


# ---------------------------------------------------------------- classical

## A straight flight of stairs: `steps` steps rising `rise` over `run` metres, starting at
## `p` (bottom front edge centre) and climbing towards local -z. A rail on both sides.
static func stairs(k: DetailKit, p: Vector3, yaw: float, width: float, rise: float, run: float, steps: int,
		key := "limestone") -> void:
	k.place(p, yaw)
	var sh := rise / steps
	var sd := run / steps
	var ang := rad_to_deg(atan2(rise, run))
	var length := sqrt(rise * rise + run * run)
	for i in steps:
		var top := sh * (i + 1)
		k.solid_only(Vector3(width, top, sd), Vector3(0, top / 2, -sd * (i + 0.5)))
		k.box(Vector3(width, sh, sd), Vector3(0, top - sh / 2, -sd * (i + 0.5)), key, Vector3.ZERO, false)
		k.box(Vector3(width + 0.02, 0.03, sd + 0.03), Vector3(0, top, -sd * (i + 0.5) + 0.015), "walnut", Vector3.ZERO, false)
	# The underside: a sloping soffit and two walnut stringers; open below.
	var t := 0.18
	var lift := sh - t / 2 / cos(deg_to_rad(ang))
	k.box(Vector3(width, t, length), Vector3(0, rise / 2 + lift - sh, -run / 2), "paint_white", Vector3(ang, 0, 0), false)
	for x in [-width / 2 - 0.03, width / 2 + 0.03]:
		k.box(Vector3(0.06, 0.4, length), Vector3(x, rise / 2 + 0.02, -run / 2), "walnut", Vector3(ang, 0, 0), false)
	for x in [-width / 2, width / 2]:
		k.rbox(Vector3(0.07, 0.07, length), Vector3(x, rise / 2 + 0.95, -run / 2), "walnut", 0.03, Vector3(ang, 0, 0), false)
		for i in range(0, steps, 2):
			k.cyl(0.02, 0.02, 0.9, Vector3(x, sh * (i + 1) + 0.45, -sd * (i + 0.5)), "gold", Vector3.ZERO, false)
	k.unplace()


## A stone balustrade from `a` to `b` (plan points) standing on `y`.
static func balustrade(k: DetailKit, a: Vector2, b: Vector2, y := 0.0, h := 1.0, key := "limestone") -> void:
	var d := b - a
	k.place(Vector3((a.x + b.x) / 2, y, (a.y + b.y) / 2), rad_to_deg(atan2(-d.y, d.x)))
	var length := d.length()
	k.rbox(Vector3(length, 0.12, 0.3), Vector3(0, h - 0.06, 0), key, 0.02, Vector3.ZERO, false)
	k.rbox(Vector3(length, 0.12, 0.32), Vector3(0, 0.06, 0), key, 0.02, Vector3.ZERO, false)
	var n := int(length / 0.32)
	for i in n:
		k.cyl(0.06, 0.08, h - 0.24, Vector3(-length / 2 + (i + 0.5) * length / n, h / 2, 0), key, Vector3.ZERO, false)
	k.solid_only(Vector3(length, h, 0.3), Vector3(0, h / 2, 0))
	k.unplace()


## A classical column with base and capital.
static func column(k: DetailKit, p: Vector3, h: float, r := 0.35, key := "limestone") -> void:
	k.place(p)
	k.rbox(Vector3(r * 2.6, 0.3, r * 2.6), Vector3(0, 0.15, 0), key, 0.02)
	k.cyl(r * 0.85, r, h - 0.6, Vector3(0, h / 2, 0), key)
	k.rbox(Vector3(r * 2.8, 0.3, r * 2.8), Vector3(0, h - 0.15, 0), key, 0.02)
	k.unplace()


## A crystal chandelier hanging from `ceiling`, its body at `y`.
static func chandelier(k: DetailKit, p: Vector3, ceiling: float, y: float, size := 1.0, energy := 1.0) -> void:
	k.place(p)
	var parts: Array = []
	parts.append(k.cyl(0.01, 0.01, ceiling - y, Vector3(0, (ceiling + y) / 2, 0), "gold"))
	parts.append(k.cyl(0.35 * size, 0.08 * size, 0.5 * size, Vector3(0, y - 0.1, 0), "gold", Vector3.ZERO, true))
	for i in 8:
		var a := i * TAU / 8.0
		parts.append(k.ball(0.06 * size, Vector3(cos(a) * 0.45 * size, y + 0.05, sin(a) * 0.45 * size), "crystal"))
		parts.append(k.cyl(0.008, 0.008, 0.45 * size, Vector3(cos(a) * 0.22 * size, y - 0.02, sin(a) * 0.22 * size), "gold",
			Vector3(0, rad_to_deg(-a), 90), false))
	for mi in parts:
		if mi:
			k.dynamic_gi(mi)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	k.lamp(Vector3(0, y - 0.3, 0), energy, 7.0)
	k.unplace()


## A statue on a pedestal (an abstract figure).
static func statue(k: DetailKit, p: Vector3, key := "limestone") -> void:
	k.place(p, k.rng.randf() * 360.0)
	k.rbox(Vector3(0.8, 1.2, 0.8), Vector3(0, 0.6, 0), key, 0.03)
	k.ball(0.32, Vector3(0, 1.75, 0), key, Vector3(0.8, 1.7, 0.6), Vector3.ZERO, true)
	k.ball(0.13, Vector3(0, 2.45, 0), key)
	k.unplace()


## A clipped box cone or ball (topiary) in a planter.
static func topiary(k: DetailKit, p: Vector3, h := 1.6, ball_shape := false) -> void:
	k.place(p)
	k.rbox(Vector3(0.7, 0.6, 0.7), Vector3(0, 0.3, 0), "limestone", 0.04)
	if ball_shape:
		k.cyl(0.04, 0.04, h * 0.5, Vector3(0, 0.6 + h * 0.25, 0), "bark", Vector3.ZERO, false)
		k.ball(h * 0.3, Vector3(0, 0.6 + h * 0.65, 0), "hedge", Vector3.ONE, Vector3.ZERO, true)
	else:
		k.cyl(0.02, h * 0.32, h, Vector3(0, 0.6 + h / 2, 0), "hedge")
	k.unplace()


## A grand piano.
static func piano(k: DetailKit, p: Vector3, yaw: float) -> void:
	k.place(p, yaw)
	k.rbox(Vector3(1.5, 0.3, 2.0), Vector3(0, 0.85, 0), "black", 0.3)
	for q in [Vector3(-0.5, 0, -0.7), Vector3(0.6, 0, -0.4), Vector3(-0.2, 0, 0.9)]:
		k.cyl(0.05, 0.04, 0.7, q + Vector3(0, 0.35, 0), "black")
	k.box(Vector3(1.4, 0.04, 0.18), Vector3(0, 0.8, -1.05), "paint_white", Vector3.ZERO, false)
	k.rbox(Vector3(0.8, 0.45, 0.35), Vector3(0, 0.22, -1.45), "black", 0.02)
	# The lid, propped open.
	k.rbox(Vector3(1.45, 0.03, 1.9), Vector3(-0.12, 1.36, 0.05), "black", 0.01, Vector3(0, 0, 30), false)
	k.cyl(0.012, 0.012, 0.75, Vector3(0.35, 1.3, 0.2), "black", Vector3(0, 0, 15), false)
	k.unplace()
