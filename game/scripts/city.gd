class_name City
extends RefCounted
## Viennese-style town houses ("Gründerzeit"): five or six storeys of rendered facade in
## cream, ochre, grey or rose; a rusticated ground floor with shop fronts; tall windows
## with frames, sills and little pediments on the first floors; a cornice and a steep
## roof with dormers. Near buildings are solid and detailed, the skyline far away is
## drawn only, with plainer windows.

const COLOURS := ["facade_cream", "facade_ochre", "facade_grey", "facade_rose"]
const FLOOR_H := 3.6


## One town house: its street front faces +z (local), `w` wide, `d` deep, `floors`
## storeys over the ground floor. `detail` false: plain windows only (far away).
static func house(k: DetailKit, p: Vector3, yaw: float, w: float, d: float, floors: int, colour: String,
		detail := true, solid := true, roof_on := true) -> float:
	k.place(p, yaw)
	var ground := 4.2
	var h := ground + floors * FLOOR_H
	# Without a roof something else covers the top (a roof terrace): stop 5 cm short of
	# it, so the two surfaces don't flicker through each other.
	var body := h if roof_on else h - 0.05
	k.box(Vector3(w, body, d), Vector3(0, body / 2, 0), colour, Vector3.ZERO, solid)
	var fz := d / 2
	var cols := maxi(2, int(w / 2.6))
	var step := w / cols
	# Ground floor: stone plinth, shop windows and a door.
	k.box(Vector3(w + 0.02, ground, 0.1), Vector3(0, ground / 2, fz + 0.03), "stone", Vector3.ZERO, false)
	if true:
		for i in cols:
			var x := -w / 2 + step * (i + 0.5)
			var key := "window_dark" if i != cols / 2 else "lacquer_dark"
			k.box(Vector3(step * 0.7, ground * 0.62, 0.06), Vector3(x, ground * 0.4, fz + 0.06), key, Vector3.ZERO, false)
		k.box(Vector3(w + 0.3, 0.35, 0.35), Vector3(0, ground, fz + 0.12), "facade_trim", Vector3.ZERO, false)
	# Upper floors: windows, sills, pediments on the first upper floor, a band per floor.
	for f in floors:
		var y0 := ground + f * FLOOR_H
		var wh := 2.0 if f < floors - 1 else 1.6
		for i in cols:
			var x := -w / 2 + step * (i + 0.5)
			var cy := y0 + 0.9 + wh / 2
			k.box(Vector3(1.1, wh, 0.05), Vector3(x, cy, fz + 0.03), "window_dark", Vector3.ZERO, false)
			if detail:
				k.box(Vector3(1.35, wh + 0.25, 0.04), Vector3(x, cy, fz + 0.015), "facade_trim", Vector3.ZERO, false)
				k.box(Vector3(1.5, 0.1, 0.18), Vector3(x, y0 + 0.85, fz + 0.09), "facade_trim", Vector3.ZERO, false)
				if f == 0:
					k.box(Vector3(1.6, 0.14, 0.2), Vector3(x, cy + wh / 2 + 0.25, fz + 0.1), "facade_trim", Vector3.ZERO, false)
					k.box(Vector3(1.2, 0.3, 0.12), Vector3(x, cy + wh / 2 + 0.45, fz + 0.06), "facade_trim", Vector3(0, 0, 0), false)
				elif f == 1 and i % 2 == 1:
					k.box(Vector3(1.6, 0.12, 0.16), Vector3(x, cy + wh / 2 + 0.2, fz + 0.08), "facade_trim", Vector3.ZERO, false)
		if detail and f > 0:
			k.box(Vector3(w + 0.04, 0.12, 0.1), Vector3(0, y0 + 0.05, fz + 0.05), "facade_trim", Vector3.ZERO, false)
	# Cornice and roof.
	k.box(Vector3(w + 0.5, 0.45, 0.6), Vector3(0, h + 0.1, fz + 0.05), "facade_trim", Vector3.ZERO, false)
	if not roof_on:
		k.unplace()
		return h
	var roof := "roof_grey" if colour != "facade_ochre" else "roof_tile"
	var rise := minf(4.5, d * 0.4)
	var ang := rad_to_deg(atan2(rise, d / 2))
	var slope := sqrt(d * d / 4 + rise * rise)
	k.box(Vector3(w, 0.25, slope), Vector3(0, h + rise / 2, d / 4), roof, Vector3(ang, 0, 0), false)
	k.box(Vector3(w, 0.25, slope), Vector3(0, h + rise / 2, -d / 4), roof, Vector3(-ang, 0, 0), false)
	if solid:
		k.solid_only(Vector3(w, rise * 0.6, d * 0.7), Vector3(0, h + rise * 0.3, 0))
	if detail:
		for i in range(1, cols, 2):
			var x := -w / 2 + step * (i + 0.5)
			k.box(Vector3(1.1, 1.5, 1.4), Vector3(x, h + 1.2, fz - 1.4), roof, Vector3.ZERO, false)
			k.box(Vector3(0.7, 0.9, 0.05), Vector3(x, h + 1.15, fz - 0.68), "window_dark", Vector3.ZERO, false)
	k.unplace()
	return h


## A row of houses along a line, from `a` to `b` (plan points), fronts to the left of the
## direction of travel.
static func row(k: DetailKit, a: Vector2, b: Vector2, d: float, detail: bool, solid: bool, min_floors := 4,
		max_floors := 5) -> void:
	var dir := (b - a).normalized()
	var length := (b - a).length()
	var yaw := rad_to_deg(atan2(-dir.y, dir.x))
	var x := 0.0
	var left := Vector2(dir.y, -dir.x)  # the street side
	while x < length - 6.0:
		var w := minf(k.rng.randf_range(12.0, 20.0), length - x)
		var c := a + dir * (x + w / 2) - left * (d / 2)
		house(k, Vector3(c.x, 0, c.y), yaw + 180.0, w - 0.05, d, k.rng.randi_range(min_floors, max_floors),
			COLOURS[k.rng.randi() % COLOURS.size()], detail, solid)
		x += w


## Houses all round a rectangle (plan corners `lo`, `hi`), outside it and facing in: the
## skyline round a park or a square. Drawn only.
static func skyline(k: DetailKit, lo: Vector2, hi: Vector2, floors := 4) -> void:
	var d := 14.0
	row(k, Vector2(hi.x + d, lo.y), Vector2(lo.x - d, lo.y), d, false, false, floors, floors + 1)
	row(k, Vector2(lo.x, lo.y - d), Vector2(lo.x, hi.y + d), d, false, false, floors, floors + 1)
	row(k, Vector2(lo.x - d, hi.y), Vector2(hi.x + d, hi.y), d, false, false, floors, floors + 1)
	row(k, Vector2(hi.x, hi.y + d), Vector2(hi.x, lo.y - d), d, false, false, floors, floors + 1)


## A city block: houses along all four sides of the rectangle `lo`..`hi`, fronts out to
## the streets, a courtyard in the middle.
static func block(k: DetailKit, lo: Vector2, hi: Vector2, detail: bool, solid: bool, d := 13.0) -> void:
	row(k, Vector2(lo.x, lo.y), Vector2(hi.x, lo.y), d, detail, solid)
	row(k, Vector2(hi.x, lo.y + d), Vector2(hi.x, hi.y), d, detail, solid)
	row(k, Vector2(hi.x - d, hi.y), Vector2(lo.x, hi.y), d, detail, solid)
	row(k, Vector2(lo.x, hi.y - d), Vector2(lo.x, lo.y + d), d, detail, solid)


## A baroque church: nave, two towers and a copper dome (a landmark on the skyline).
static func church(k: DetailKit, p: Vector3, yaw: float, solid := false) -> void:
	k.place(p, yaw)
	k.box(Vector3(18, 18, 30), Vector3(0, 9, 0), "facade_cream", Vector3.ZERO, solid)
	k.box(Vector3(18.6, 0.8, 30.6), Vector3(0, 18.2, 0), "facade_trim", Vector3.ZERO, false)
	k.cyl(7.0, 7.0, 6.0, Vector3(0, 21, -2), "facade_cream", Vector3.ZERO, solid)
	k.ball(7.2, Vector3(0, 24, -2), "roof_copper", Vector3(1, 1.25, 1), Vector3.ZERO, solid)
	k.cyl(1.2, 1.6, 4.0, Vector3(0, 34, -2), "roof_copper", Vector3.ZERO, solid)
	k.cyl(0.05, 0.3, 3.0, Vector3(0, 37.5, -2), "gold", Vector3.ZERO, false)
	for x in [-7.0, 7.0]:
		k.box(Vector3(5, 30, 5), Vector3(x, 15, 13), "facade_cream", Vector3.ZERO, solid)
		k.ball(2.8, Vector3(x, 31.5, 13), "roof_copper", Vector3(1, 1.4, 1), Vector3.ZERO, solid)
		k.cyl(0.04, 0.2, 2.5, Vector3(x, 36, 13), "gold", Vector3.ZERO, false)
		for y in [20.0, 25.0]:
			k.box(Vector3(1.4, 3.0, 0.1), Vector3(x, y, 15.55), "window_dark", Vector3.ZERO, false)
	k.unplace()


## A gothic cathedral spire, slender and very tall.
static func spire(k: DetailKit, p: Vector3) -> void:
	k.place(p)
	k.box(Vector3(12, 40, 12), Vector3(0, 20, 0), "facade_grey", Vector3.ZERO, false)
	for i in 6:
		var s := 11.0 - i * 1.7
		k.box(Vector3(s, 12, s), Vector3(0, 40 + i * 12 + 6, 0), "facade_grey", Vector3(0, 45 * (i % 2), 0), false)
	k.cyl(0.3, 2.5, 30, Vector3(0, 127, 0), "facade_grey", Vector3.ZERO, false)
	k.box(Vector3(60, 34, 30), Vector3(0, 17, -21), "facade_grey", Vector3.ZERO, false)
	k.box(Vector3(60, 18, 26), Vector3(0, 40, -21), "roof_tile", Vector3(45, 0, 0), false)
	k.unplace()
