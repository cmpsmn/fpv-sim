class_name ScanPieces
extends RefCounted
## Clean pieces for a scanned home: the scan says what a thing is, where it stands, its size
## and its colour; what is drawn is a tidy piece in the game's own style (a CC0 furniture
## model scaled to the scanned size, or a built unit for kitchens, cupboards and the like),
## never the scan's own shape. Saved in maps as the hidden catalogue id "fitted":
## {kind, style, w, h, d (metres: width along x, height, depth along z), y (bottom above the
## floor), tint [r, g, b]}. The piece faces +z, its back at -z, its foot point at the middle.

const BRASS := Color(0.78, 0.6, 0.3)
const KINDS := ["sofa", "chair", "table", "bed", "cabinet", "shelf", "tv", "fridge", "counter", "basin",
	"washer", "toilet", "bathtub", "fireplace", "box", "cylinder", "ball", "plant"]
const STYLES := ["", "armchair", "office", "glass", "dining", "round", "coffee", "coffee_round", "side", "desk", "drawers", "row",
	"open", "stove", "sink", "oven", "dishwasher", "soft"]


static func clean(params) -> Dictionary:
	var g: Dictionary = params if params is Dictionary else {}
	var out := {}
	out.kind = g.get("kind", "box") if g.get("kind", "") in KINDS else "box"
	out.style = g.get("style", "") if g.get("style", "") in STYLES else ""
	for k in ["w", "h", "d"]:
		var v = g.get(k, 0.5)
		out[k] = clampf(float(v), 0.02, 6.0) if (v is float or v is int) else 0.5
	for k in ["arm_l", "arm_r"]:
		var a = g.get(k, 1.0)
		out[k] = 1.0 if not (a is float or a is int) or float(a) >= 0.5 else 0.0
	var y = g.get("y", 0.0)
	out.y = clampf(float(y), 0.0, 3.0) if (y is float or y is int) else 0.0
	var t = g.get("tint", [])
	out.tint = [0.6, 0.6, 0.6]
	if t is Array and t.size() == 3:
		out.tint = [clampf(float(t[0]), 0.0, 1.0), clampf(float(t[1]), 0.0, 1.0), clampf(float(t[2]), 0.0, 1.0)]
	return out


static func build(k: DetailKit, pos: Vector3, yaw: float, p: Dictionary) -> void:
	var was := k.models
	k.models = true
	k.place(pos, yaw)
	var w: float = p.w
	var h: float = p.h
	var d: float = p.d
	var c := Color(p.tint[0], p.tint[1], p.tint[2])
	match p.kind:
		"sofa":
			if p.style != "armchair" or not k.model("armchair_modern", Vector3.ZERO, 0.0, Vector3(w, h, d), false, c):
				_sofa(k, w, h, d, c, p.arm_l >= 0.5, p.arm_r >= 0.5)
		"chair":
			if p.style == "office":
				_office_chair(k, w, h, d, c)
			elif p.style != "armchair" or not k.model("armchair_modern", Vector3.ZERO, 0.0, Vector3(w, h, d), false, c):
				_chair(k, w, h, d, c)
		"table":
			_table(k, p.style, w, h, d, c)
		"bed":
			_bed(k, w, d, c)
		"cabinet":
			if p.style == "open":
				_open_stand(k, w, h, d, c)
			else:
				_cabinet(k, w, h, d, c, p.style == "drawers", p.y)
		"shelf":
			if not k.model("bookshelf_wood", Vector3.ZERO, 0.0, Vector3(w, h, d), false, c):
				_shelf(k, w, h, d, c)
		"tv":
			# The screen and a thin frame where the scan saw it, nothing below.
			k.rbox(Vector3(w, h, minf(d, 0.05)), Vector3(0, p.y + h / 2.0, 0), "black", 0.006)
			k.rbox(Vector3(w - 0.03, h - 0.03, 0.005), Vector3(0, p.y + h / 2.0, minf(d, 0.05) / 2.0), "screen", 0.002,
				Vector3.ZERO, false)
		"fridge":
			k.rbox(Vector3(w, h, d), Vector3(0, h / 2.0, 0), "paint_white", 0.02, Vector3.ZERO, true, c)
			k.box(Vector3(w - 0.01, 0.006, 0.01), Vector3(0, h * 0.62, d / 2.0), "black", Vector3.ZERO, false)
			k.rbox(Vector3(0.02, 0.35, 0.03), Vector3(w / 2.0 - 0.06, h * 0.78, d / 2.0 + 0.02), "metal", 0.008,
				Vector3.ZERO, false)
			k.rbox(Vector3(0.02, 0.35, 0.03), Vector3(w / 2.0 - 0.06, h * 0.45, d / 2.0 + 0.02), "metal", 0.008,
				Vector3.ZERO, false)
		"counter":
			_counter(k, p.style, w, h, d, c)
		"basin":
			# A round wash basin on the wall (or on a cabinet), its top where the scan saw it.
			var r := clampf(minf(w, d) / 2.0, 0.15, 0.32)
			k.cyl(r, r * 0.75, 0.14, Vector3(0, h - 0.07, 0.0), "ceramic", Vector3.ZERO, true, true)
			# The bowl: a shaded disc just above the rim's top, a drain in it.
			k.cyl(r - 0.03, r - 0.03, 0.002, Vector3(0, h + 0.002, 0.0), "ceramic", Vector3.ZERO, false, true,
				Color(0.78, 0.78, 0.77))
			k.cyl(0.02, 0.02, 0.002, Vector3(0, h + 0.004, 0.0), "steel", Vector3.ZERO, false)
			k.cyl(0.012, 0.012, 0.16, Vector3(0, h + 0.08, -r + 0.03), "steel", Vector3.ZERO, false)
		"washer":
			k.rbox(Vector3(w, h, d), Vector3(0, h / 2.0, 0), "paint_white", 0.02)
			k.cyl(minf(w, h) * 0.3, minf(w, h) * 0.3, 0.02, Vector3(0, h * 0.45, d / 2.0), "glass",
				Vector3(90, 0, 0), false)
		"toilet":
			Furniture.toilet(k, pos, yaw)
		"bathtub":
			# A tub: rim walls round a low white floor, empty.
			var t := 0.07
			k.rbox(Vector3(w, 0.1, d), Vector3(0, 0.05, 0), "ceramic", 0.02)
			for sz in [-1.0, 1.0]:
				k.rbox(Vector3(w, h, t), Vector3(0, h / 2.0, sz * (d / 2.0 - t / 2.0)), "ceramic", 0.03)
			for sx in [-1.0, 1.0]:
				k.rbox(Vector3(t, h, d), Vector3(sx * (w / 2.0 - t / 2.0), h / 2.0, 0), "ceramic", 0.03)
		"fireplace":
			k.rbox(Vector3(w, h, d), Vector3(0, h / 2.0, 0), "stone", 0.02, Vector3.ZERO, true, c)
			k.box(Vector3(w * 0.5, h * 0.45, 0.02), Vector3(0, h * 0.3, d / 2.0), "black", Vector3.ZERO, false)
		"box":
			k.rbox(Vector3(w, h, d), Vector3(0, p.y + h / 2.0, 0), "scan_soft" if p.style == "soft" else "scan",
				minf(0.02, minf(w, minf(h, d)) * 0.2), Vector3.ZERO, true, c)
		"cylinder":
			k.cyl(w / 2.0, w / 2.0, h, Vector3(0, p.y + h / 2.0, 0), "scan", Vector3.ZERO, true, true, c)
		"ball":
			k.ball(w / 2.0, Vector3(0, p.y + w / 2.0, 0), "scan", Vector3.ONE, Vector3.ZERO, true, c)
		"plant":
			if not k.model("plant_potted2", Vector3.ZERO, 0.0, Vector3(0, h, 0), true):
				Furniture.plant(k, pos, h / 1.3)
	k.unplace()
	k.models = was


static func _table(k: DetailKit, style: String, w: float, h: float, d: float, c: Color) -> void:
	var m := ""
	match style:
		"round": m = "table_round"
		"coffee": m = "coffee_modern"
		"coffee_round": m = "coffee_round"
		"side": m = "side_table"
	if style == "glass":
		# A glass top in a thin brass frame on four wooden legs in `c`.
		k.box(Vector3(w - 0.03, 0.012, d - 0.03), Vector3(0, h - 0.015, 0), "glass", Vector3.ZERO, true)
		for sz in [-1.0, 1.0]:
			k.rbox(Vector3(w, 0.02, 0.015), Vector3(0, h - 0.01, sz * (d / 2.0 - 0.0075)), "lacquer", 0.003, Vector3.ZERO, false, BRASS)
			k.rbox(Vector3(w - 0.06, 0.012, 0.012), Vector3(0, 0.12, sz * (d / 2.0 - 0.04)), "lacquer", 0.003, Vector3.ZERO, false, BRASS)
		for sx in [-1.0, 1.0]:
			k.rbox(Vector3(0.015, 0.02, d), Vector3(sx * (w / 2.0 - 0.0075), h - 0.01, 0), "lacquer", 0.003, Vector3.ZERO, false, BRASS)
			for sz in [-1.0, 1.0]:
				k.rbox(Vector3(0.05, h - 0.02, 0.05), Vector3(sx * (w / 2.0 - 0.04), (h - 0.02) / 2.0, sz * (d / 2.0 - 0.04)),
					"oak", 0.01, Vector3.ZERO, true, c)
		return
	if m != "":
		var fit := Vector3(w, h, d)
		var turn := float(Furniture.MODEL_YAW.get(m, 0.0))
		if absf(fposmod(turn, 180.0) - 90.0) < 1.0:
			fit = Vector3(d, h, w)
		if k.model(m, Vector3.ZERO, turn, fit, false, c):
			return
	# A dining table or desk (the dining model wears a cloth): a top with a soft edge on an
	# apron, tapered legs a shade darker.
	var top := 0.04
	var legs := Color(0.06, 0.06, 0.07) if style == "desk" else c.darkened(0.15)
	k.rbox(Vector3(w, top, d), Vector3(0, h - top / 2.0, 0), "oak", 0.012, Vector3.ZERO, true, c)
	k.rbox(Vector3(w - 0.12, 0.07, d - 0.12), Vector3(0, h - top - 0.035, 0), "oak", 0.004, Vector3.ZERO, false, legs)
	var lh := h - top
	for x in [-w / 2.0 + 0.06, w / 2.0 - 0.06]:
		for z in [-d / 2.0 + 0.06, d / 2.0 - 0.06]:
			k.cyl(0.024, 0.016, lh, Vector3(x, lh / 2.0, z), "oak", Vector3.ZERO, true, true, legs)


## A cupboard, sideboard or wardrobe: a body on a plinth, doors (or drawers) with gaps and
## handles, in the scanned colour.
static func _cabinet(k: DetailKit, w: float, h: float, d: float, c: Color, drawers := false, y := 0.0) -> void:
	if y > 0.05:
		# A wall cupboard: no plinth, hung at `y`.
		var hang := k.frame * Transform3D(Basis.IDENTITY, Vector3(0, y, 0))
		var keep := k.frame
		k.frame = hang
		_doors(k, w, h, d, c, 0.0, h, drawers)
		k.frame = keep
		return
	var plinth := minf(0.08, h * 0.1)
	k.rbox(Vector3(w - 0.04, plinth, d - 0.05), Vector3(0, plinth / 2.0, -0.02), "black", 0.005)
	_doors(k, w, h, d, c, plinth, h - plinth, drawers)


## A cupboard body from `plinth` up, `body` high, with doors or drawers, gaps and handles.
static func _doors(k: DetailKit, w: float, h: float, d: float, c: Color, plinth: float, body: float, drawers: bool) -> void:
	k.rbox(Vector3(w, body, d), Vector3(0, plinth + body / 2.0, 0), "lacquer", 0.008, Vector3.ZERO, true, c)
	if drawers or h < 0.5:
		var n := clampi(int(round(body / 0.22)), 1, 8)
		for i in range(1, n):
			k.box(Vector3(w - 0.01, 0.004, 0.006), Vector3(0, plinth + body * i / n, d / 2.0), "black",
				Vector3.ZERO, false)
		for i in n:
			k.rbox(Vector3(minf(0.16, w * 0.3), 0.015, 0.02), Vector3(0, plinth + body * (i + 0.7) / n, d / 2.0 + 0.01),
				"metal", 0.005, Vector3.ZERO, false)
		return
	var doors := clampi(int(round(w / 0.5)), 1, 8)
	for i in range(1, doors):
		k.box(Vector3(0.004, body - 0.01, 0.006), Vector3(-w / 2.0 + w * i / doors, plinth + body / 2.0, d / 2.0),
			"black", Vector3.ZERO, false)
	for i in doors:
		var x := -w / 2.0 + w * (i + 0.5) / doors
		var side := 1.0 if i % 2 == 0 else -1.0
		var hx: float = x + side * (w / doors / 2.0 - 0.05)
		var hy := plinth + body * (0.5 if h < 1.2 else 0.45)
		k.rbox(Vector3(0.015, minf(0.16, body * 0.3), 0.02), Vector3(hx, hy, d / 2.0 + 0.01), "metal", 0.005,
			Vector3.ZERO, false)


## A small open stand (a bedside table): sides, top, one shelf.
static func _open_stand(k: DetailKit, w: float, h: float, d: float, c: Color) -> void:
	k.solid_only(Vector3(w, h, d), Vector3(0, h / 2.0, 0))
	for x in [-w / 2.0 + 0.01, w / 2.0 - 0.01]:
		k.rbox(Vector3(0.02, h, d), Vector3(x, h / 2.0, 0), "lacquer", 0.004, Vector3.ZERO, false, c)
	for y in [0.04, h * 0.45, h - 0.01]:
		k.rbox(Vector3(w, 0.02, d), Vector3(0, y, 0), "lacquer", 0.004, Vector3.ZERO, false, c)
	k.rbox(Vector3(w, h, 0.01), Vector3(0, h / 2.0, -d / 2.0 + 0.005), "lacquer", 0.004, Vector3.ZERO, false, c)


## A bed: a frame, a white mattress and duvet, pillows, a plain upholstered headboard in `c`.
static func _bed(k: DetailKit, w: float, l: float, c: Color) -> void:
	w = clampf(w, 0.8, 2.2)
	l = clampf(l, 1.8, 2.4)
	var hz := -l / 2.0 + 0.05
	k.rbox(Vector3(w, 0.25, l - 0.1), Vector3(0, 0.125 + 0.05, 0.05), "sofa", 0.03, Vector3.ZERO, true, c)
	k.rbox(Vector3(w - 0.04, 0.22, l - 0.14), Vector3(0, 0.41, 0.05), "bedding", 0.07)
	k.rbox(Vector3(w + 0.02, 0.07, l * 0.68), Vector3(0, 0.54, l / 2.0 - l * 0.34), "bedding", 0.04, Vector3.ZERO, false,
		Color(0.93, 0.92, 0.9))
	for x in [-w / 4.0, w / 4.0]:
		k.rbox(Vector3(w / 2.0 - 0.12, 0.14, 0.4), Vector3(x, 0.59, hz + 0.32), "bedding", 0.06, Vector3(-12, 0, 0), false)
	k.rbox(Vector3(w + 0.06, 1.05, 0.1), Vector3(0, 0.525, hz - 0.05), "sofa", 0.04, Vector3.ZERO, true, c)


static func _shelf(k: DetailKit, w: float, h: float, d: float, c: Color) -> void:
	k.solid_only(Vector3(w, h, d), Vector3(0, h / 2.0, 0))
	for x in [-w / 2.0 + 0.01, w / 2.0 - 0.01]:
		k.box(Vector3(0.02, h, d), Vector3(x, h / 2.0, 0), "oak", Vector3.ZERO, false)
	var n := clampi(int(round(h / 0.38)), 1, 8)
	for i in n + 1:
		var y := clampf(h * i / n, 0.01, h - 0.01)
		k.box(Vector3(w, 0.02, d), Vector3(0, y, 0), "oak", Vector3.ZERO, false)
	k.box(Vector3(w, h, 0.01), Vector3(0, h / 2.0, -d / 2.0 + 0.005), "oak", Vector3.ZERO, false)


## A kitchen base unit with a worktop: a hob on a stove, a basin and tap on a sink, a glass
## door on an oven.
static func _counter(k: DetailKit, style: String, w: float, h: float, d: float, c: Color) -> void:
	var top := 0.035
	_cabinet(k, w, h - top, d - 0.02, c, style == "dishwasher")
	k.rbox(Vector3(w, top, d), Vector3(0, h - top / 2.0, 0.01), "concrete", 0.004)
	match style:
		"stove":
			k.box(Vector3(minf(w, 0.6) - 0.04, 0.008, minf(d, 0.55) - 0.06), Vector3(0, h + 0.004, 0.0), "black",
				Vector3.ZERO, false)
			for x in [-0.14, 0.14]:
				for z in [-0.12, 0.12]:
					k.cyl(0.08, 0.08, 0.002, Vector3(x * minf(1.0, w / 0.6), h + 0.009, z), "metal", Vector3.ZERO, false)
			k.box(Vector3(minf(w, 0.6) * 0.85, (h - top) * 0.45, 0.01), Vector3(0, (h - top) * 0.55, (d - 0.02) / 2.0 + 0.004),
				"screen", Vector3.ZERO, false)
		"oven":
			k.box(Vector3(w * 0.85, (h - top) * 0.45, 0.01), Vector3(0, (h - top) * 0.55, (d - 0.02) / 2.0 + 0.004),
				"screen", Vector3.ZERO, false)
		"sink":
			var bw := minf(w - 0.1, 0.6)
			k.box(Vector3(bw, 0.006, minf(d - 0.15, 0.42)), Vector3(0, h + 0.002, 0.02), "steel", Vector3.ZERO, false)
			k.cyl(0.015, 0.015, 0.28, Vector3(0, h + 0.14, -d / 2.0 + 0.08), "steel", Vector3.ZERO, false)
			k.cyl(0.012, 0.012, 0.18, Vector3(0, h + 0.27, -d / 2.0 + 0.16), "steel", Vector3(90, 0, 0), false)


## A dining chair: an upholstered seat and back in the scanned colour on thin dark legs.
static func _chair(k: DetailKit, w: float, h: float, d: float, c: Color) -> void:
	w = clampf(w, 0.4, 0.6)
	d = clampf(d, 0.42, 0.62)
	h = clampf(h, 0.7, 1.1)
	var seat := 0.46
	var legs := Color(0.08, 0.08, 0.09)
	for x in [-w / 2.0 + 0.03, w / 2.0 - 0.03]:
		for z in [-d / 2.0 + 0.04, d / 2.0 - 0.03]:
			k.cyl(0.012, 0.01, seat - 0.06, Vector3(x, (seat - 0.06) / 2.0, z), "metal", Vector3.ZERO, true, true, legs)
	k.rbox(Vector3(w, 0.07, d), Vector3(0, seat - 0.035, 0.01), "sofa", 0.025, Vector3.ZERO, true, c)
	k.rbox(Vector3(w - 0.02, h - seat, 0.06), Vector3(0, seat + (h - seat) / 2.0, -d / 2.0 + 0.04), "sofa", 0.025,
		Vector3(-7, 0, 0), true, c)


## An office chair: five-star base on castors, a column, seat and back in `c`.
static func _office_chair(k: DetailKit, w: float, h: float, d: float, c: Color) -> void:
	w = clampf(w, 0.45, 0.65)
	h = clampf(h, 0.85, 1.2)
	var seat := 0.48
	var dark := Color(0.08, 0.08, 0.09)
	for i in 5:
		var a := deg_to_rad(72.0 * i)
		var dir := Vector3(sin(a), 0, cos(a))
		k.rbox(Vector3(0.04, 0.03, 0.3), dir * 0.15 + Vector3(0, 0.07, 0), "metal", 0.01, Vector3(0, rad_to_deg(a), 0), true, dark)
		k.ball(0.025, dir * 0.29 + Vector3(0, 0.025, 0), "black", Vector3.ONE, Vector3.ZERO, false)
	k.cyl(0.025, 0.025, seat - 0.12, Vector3(0, (seat + 0.06) / 2.0, 0), "metal", Vector3.ZERO, true, true, dark)
	k.rbox(Vector3(w, 0.08, w * 0.95), Vector3(0, seat, 0.02), "sofa", 0.03, Vector3.ZERO, true, c)
	k.rbox(Vector3(w * 0.9, h - seat - 0.08, 0.07), Vector3(0, seat + 0.06 + (h - seat - 0.08) / 2.0, -w * 0.45),
		"sofa", 0.04, Vector3(-8, 0, 0), true, c)


## A sofa (or one side of a corner sofa): base, seat and back cushions, arms where asked;
## all in the scanned fabric colour, feet dark.
static func _sofa(k: DetailKit, w: float, h: float, d: float, c: Color, arm_l: bool, arm_r: bool) -> void:
	h = clampf(h, 0.6, 1.1)
	var seat := clampf(h * 0.52, 0.38, 0.48)
	var arm := 0.16
	var back := clampf(d * 0.24, 0.16, 0.26)
	var x0 := -w / 2.0 + (arm if arm_l else 0.0)
	var x1 := w / 2.0 - (arm if arm_r else 0.0)
	var feet := 0.06
	for fx in [-w / 2.0 + 0.06, w / 2.0 - 0.06]:
		for fz in [-d / 2.0 + 0.06, d / 2.0 - 0.06]:
			k.cyl(0.02, 0.016, feet, Vector3(fx, feet / 2.0, fz), "black", Vector3.ZERO, false)
	var base := seat - 0.14
	k.rbox(Vector3(w, base - feet, d), Vector3(0, feet + (base - feet) / 2.0, 0), "sofa", 0.03, Vector3.ZERO, true, c)
	# Seat cushions, about 0.65 m each.
	var n := maxi(1, int(round((x1 - x0) / 0.65)))
	var cw := (x1 - x0) / n
	for i in n:
		k.rbox(Vector3(cw - 0.01, 0.14, d - back - 0.02), Vector3(x0 + cw * (i + 0.5), base + 0.07, back / 2.0 + 0.01),
			"sofa", 0.05, Vector3.ZERO, true, c)
		k.rbox(Vector3(cw - 0.02, h - seat, back), Vector3(x0 + cw * (i + 0.5), seat + (h - seat) / 2.0, -d / 2.0 + back / 2.0 + 0.02),
			"sofa", 0.07, Vector3(-6, 0, 0), true, c)
	k.rbox(Vector3(w, h - base - 0.1, 0.1), Vector3(0, base + (h - base - 0.1) / 2.0, -d / 2.0 + 0.05), "sofa", 0.03,
		Vector3.ZERO, true, c)
	for side in [[arm_l, -1.0], [arm_r, 1.0]]:
		if side[0]:
			k.rbox(Vector3(arm, seat + 0.2 - feet, d), Vector3(side[1] * (w / 2.0 - arm / 2.0), feet + (seat + 0.2 - feet) / 2.0, 0),
				"sofa", 0.05, Vector3.ZERO, true, c)
