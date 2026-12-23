class_name ScanPieces
extends RefCounted
## Clean pieces for a scanned home: the scan says what a thing is, where it stands, its size
## and its colour; what is drawn is a tidy piece in the game's own style (a CC0 furniture
## model scaled to the scanned size, or a built unit for kitchens, cupboards and the like),
## never the scan's own shape. Saved in maps as the hidden catalogue id "fitted":
## {kind, style, w, h, d (metres: width along x, height, depth along z), y (bottom above the
## floor), tint [r, g, b]}. The piece faces +z, its back at -z, its foot point at the middle.

const KINDS := ["sofa", "chair", "table", "bed", "cabinet", "shelf", "tv", "fridge", "counter",
	"washer", "toilet", "bathtub", "fireplace", "box", "cylinder", "ball", "plant"]
const STYLES := ["", "armchair", "dining", "round", "coffee", "coffee_round", "side", "desk", "drawers",
	"open", "stove", "sink", "oven", "dishwasher", "soft"]


static func clean(params) -> Dictionary:
	var g: Dictionary = params if params is Dictionary else {}
	var out := {}
	out.kind = g.get("kind", "box") if g.get("kind", "") in KINDS else "box"
	out.style = g.get("style", "") if g.get("style", "") in STYLES else ""
	for k in ["w", "h", "d"]:
		var v = g.get(k, 0.5)
		out[k] = clampf(float(v), 0.02, 6.0) if (v is float or v is int) else 0.5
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
			var m := "armchair_modern" if p.style == "armchair" else "sofa_modern"
			if not k.model(m, Vector3.ZERO, 0.0, Vector3(w, h, d), false, c):
				_soft_box(k, w, h, d, c)
		"chair":
			var m := "armchair_modern" if p.style == "armchair" else "chair_dining"
			if not k.model(m, Vector3.ZERO, 0.0, Vector3(w, h, d), false, c if p.style == "armchair" else null):
				_cabinet(k, w, h, d, c)
		"table":
			_table(k, p.style, w, h, d, c)
		"bed":
			Furniture.bed(k, pos, yaw, w, d, "blanket", false)  # places itself
		"cabinet":
			_cabinet(k, w, h, d, c, p.style == "drawers")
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
		"washer":
			k.rbox(Vector3(w, h, d), Vector3(0, h / 2.0, 0), "paint_white", 0.02)
			k.cyl(minf(w, h) * 0.3, minf(w, h) * 0.3, 0.02, Vector3(0, h * 0.45, d / 2.0), "glass",
				Vector3(90, 0, 0), false)
		"toilet":
			Furniture.toilet(k, pos, yaw)
		"bathtub":
			k.rbox(Vector3(w, h, d), Vector3(0, h / 2.0, 0), "ceramic", 0.05, Vector3.ZERO, false)
			k.solid_only(Vector3(w, 0.08, d), Vector3(0, 0.04, 0))
			for s in [-1.0, 1.0]:
				k.solid_only(Vector3(w, h, 0.06), Vector3(0, h / 2.0, s * (d / 2.0 - 0.03)))
				k.solid_only(Vector3(0.06, h, d), Vector3(s * (w / 2.0 - 0.03), h / 2.0, 0))
			k.rbox(Vector3(w - 0.12, 0.02, d - 0.12), Vector3(0, h - 0.06, 0), "water", 0.01, Vector3.ZERO, false)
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
	var legs := c.darkened(0.15)
	k.rbox(Vector3(w, top, d), Vector3(0, h - top / 2.0, 0), "oak", 0.012, Vector3.ZERO, true, c)
	k.rbox(Vector3(w - 0.12, 0.07, d - 0.12), Vector3(0, h - top - 0.035, 0), "oak", 0.004, Vector3.ZERO, false, legs)
	var lh := h - top
	for x in [-w / 2.0 + 0.06, w / 2.0 - 0.06]:
		for z in [-d / 2.0 + 0.06, d / 2.0 - 0.06]:
			k.cyl(0.024, 0.016, lh, Vector3(x, lh / 2.0, z), "oak", Vector3.ZERO, true, true, legs)


## A cupboard, sideboard or wardrobe: a body on a plinth, doors (or drawers) with gaps and
## handles, in the scanned colour.
static func _cabinet(k: DetailKit, w: float, h: float, d: float, c: Color, drawers := false) -> void:
	var plinth := minf(0.08, h * 0.1)
	k.rbox(Vector3(w - 0.04, plinth, d - 0.05), Vector3(0, plinth / 2.0, -0.02), "black", 0.005)
	k.rbox(Vector3(w, h - plinth, d), Vector3(0, plinth + (h - plinth) / 2.0, 0), "lacquer", 0.008, Vector3.ZERO,
		true, c)
	var body := h - plinth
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
	k.rbox(Vector3(w, top, d), Vector3(0, h - top / 2.0, 0.01), "marble", 0.004)
	match style:
		"stove":
			k.box(Vector3(minf(w, 0.6) - 0.04, 0.008, minf(d, 0.55) - 0.06), Vector3(0, h + 0.004, 0.0), "black",
				Vector3.ZERO, false)
			for x in [-0.14, 0.14]:
				for z in [-0.12, 0.12]:
					k.cyl(0.08, 0.08, 0.002, Vector3(x * minf(1.0, w / 0.6), h + 0.009, z), "metal", Vector3.ZERO, false)
		"oven":
			k.box(Vector3(w * 0.85, (h - top) * 0.45, 0.01), Vector3(0, (h - top) * 0.55, (d - 0.02) / 2.0 + 0.004),
				"screen", Vector3.ZERO, false)
		"sink":
			var bw := minf(w - 0.1, 0.6)
			k.box(Vector3(bw, 0.006, minf(d - 0.15, 0.42)), Vector3(0, h + 0.002, 0.02), "steel", Vector3.ZERO, false)
			k.cyl(0.015, 0.015, 0.28, Vector3(0, h + 0.14, -d / 2.0 + 0.08), "steel", Vector3.ZERO, false)
			k.cyl(0.012, 0.012, 0.18, Vector3(0, h + 0.27, -d / 2.0 + 0.16), "steel", Vector3(90, 0, 0), false)


static func _soft_box(k: DetailKit, w: float, h: float, d: float, c: Color) -> void:
	k.rbox(Vector3(w, h * 0.55, d), Vector3(0, h * 0.275, 0), "sofa", 0.05, Vector3.ZERO, true, c)
	k.rbox(Vector3(w, h * 0.45, 0.2), Vector3(0, h * 0.775, -d / 2.0 + 0.1), "sofa", 0.06, Vector3.ZERO, true, c)
