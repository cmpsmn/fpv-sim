class_name LivingRoom
extends RefCounted
## The living room in detail: a 6 x 5 m room, 2.6 m high. Sofa against the back wall (+z)
## facing the TV on the front wall (-z), a dining table with four chairs and a pendant lamp
## front left, a bookshelf on the left wall, a big window with curtains on the right wall,
## a floor lamp, a side table and a big plant.
##
## Built through a DetailKit, so the same code draws it (live or for the lightmap bake) and
## lists its collision boxes. Change anything here and re-bake (scripts/bake_maps.sh),
## or the baked look and the collisions drift apart (maps_test checks the bake's stamp).

const ROOM := Vector3(6.0, 2.6, 5.0)
const RX := 3.0
const RZ := 2.5
const RY := 2.6
## Bumped by hand whenever the layout changes: the baked scene records it.
const LAYOUT_VERSION := 1

const BOOKS := [Color(0.85, 0.3, 0.3), Color(0.3, 0.5, 0.8), Color(0.95, 0.8, 0.35), Color(0.4, 0.7, 0.5),
	Color(0.9, 0.9, 0.85), Color(0.25, 0.25, 0.3), Color(0.7, 0.45, 0.7), Color(0.95, 0.55, 0.3)]


static func build(k: DetailKit) -> void:
	_shell(k)
	_sofa_corner(k)
	_tv(k)
	_dining(k)
	_bookshelf(k)
	_lamps_and_plant(k)
	# Lights: the sun through the window, the pendant over the table, the floor lamp and a
	# dim ceiling light.
	k.sun(Vector3(10, 7, 2.5), Vector3(0, 0, 0.2), 2.2)
	k.lamp(Vector3(-1.7, 1.8, -1.0), 0.9, 3.5)
	k.lamp(Vector3(2.45, 1.52, 2.1), 0.7, 3.5)
	k.lamp(Vector3(0, RY - 0.15, 0.5), 0.35, 6.0)
	k.environment(0.3)
	if k.reflection_probe:
		k.reflection_probe.size = ROOM
		k.reflection_probe.position = Vector3(0, RY / 2, 0)


## Floor, ceiling and walls (the simulator adds its own solid shell from ROOM), a door, a
## window with the outdoors behind it, skirting boards, pictures.
static func _shell(k: DetailKit) -> void:
	k.box(Vector3(6, 0.1, 5), Vector3(0, -0.05, 0), "floor", Vector3.ZERO, false)
	k.box(Vector3(6, 0.1, 5), Vector3(0, RY + 0.05, 0), "ceiling", Vector3.ZERO, false)
	k.box(Vector3(6, RY, 0.1), Vector3(0, RY / 2, RZ + 0.05), "wall", Vector3.ZERO, false)
	k.box(Vector3(0.1, RY, 5), Vector3(-RX - 0.05, RY / 2, 0), "wall_accent", Vector3.ZERO, false)
	# Front wall (-z) round a door at x -2.75..-1.95.
	k.box(Vector3(4.95, RY, 0.1), Vector3(0.525, RY / 2, -RZ - 0.05), "wall", Vector3.ZERO, false)
	k.box(Vector3(0.25, RY, 0.1), Vector3(-2.875, RY / 2, -RZ - 0.05), "wall", Vector3.ZERO, false)
	k.box(Vector3(0.8, 0.55, 0.1), Vector3(-2.35, RY - 0.275, -RZ - 0.05), "wall", Vector3.ZERO, false)
	k.rbox(Vector3(0.78, 2.03, 0.04), Vector3(-2.35, 1.025, -RZ), "trim", 0.01, Vector3.ZERO, false)
	k.rbox(Vector3(0.04, 0.18, 0.06), Vector3(-2.05, 1.0, -RZ + 0.05), "metal", 0.01, Vector3.ZERO, false)
	for x in [-2.77, -1.93]:
		k.rbox(Vector3(0.06, 2.1, 0.03), Vector3(x, 1.05, -RZ + 0.015), "trim", 0.008, Vector3.ZERO, false)
	k.rbox(Vector3(0.9, 0.06, 0.03), Vector3(-2.35, 2.08, -RZ + 0.015), "trim", 0.008, Vector3.ZERO, false)
	# Right wall (+x) round a big window: z -0.7..1.1, y 0.8..2.15. You can't fly through
	# it: the simulator's wall is solid there (glass).
	var wz0 := -0.7
	var wz1 := 1.1
	var wy0 := 0.8
	var wy1 := 2.15
	var wc := (wz0 + wz1) / 2
	k.box(Vector3(0.1, RY, wz0 + RZ), Vector3(RX + 0.05, RY / 2, (-RZ + wz0) / 2), "wall", Vector3.ZERO, false)
	k.box(Vector3(0.1, RY, RZ - wz1), Vector3(RX + 0.05, RY / 2, (RZ + wz1) / 2), "wall", Vector3.ZERO, false)
	k.box(Vector3(0.1, wy0, wz1 - wz0), Vector3(RX + 0.05, wy0 / 2, wc), "wall", Vector3.ZERO, false)
	k.box(Vector3(0.1, RY - wy1, wz1 - wz0), Vector3(RX + 0.05, (RY + wy1) / 2, wc), "wall", Vector3.ZERO, false)
	k.rbox(Vector3(0.2, 0.04, wz1 - wz0 + 0.12), Vector3(RX - 0.06, wy0 - 0.01, wc), "trim", 0.01)  # sill
	for z in [wz0, wc, wz1]:
		k.rbox(Vector3(0.06, wy1 - wy0, 0.05), Vector3(RX + 0.03, (wy0 + wy1) / 2, z), "trim", 0.008, Vector3.ZERO, false)
	for y in [wy0, wy1]:
		k.rbox(Vector3(0.06, 0.05, wz1 - wz0), Vector3(RX + 0.03, y, wc), "trim", 0.008, Vector3.ZERO, false)
	# Outdoors: a bright sky and a line of trees (lit by themselves, no shadows).
	var sky := k.box(Vector3(0.1, 12, 30), Vector3(RX + 12, 2, 0), "sky", Vector3.ZERO, false)
	if sky:
		sky.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		k.dynamic_gi(sky)
	for i in 7:
		var t := k.ball(1.4 + k.rng.randf() * 0.6, Vector3(RX + 10, -0.2 + k.rng.randf() * 0.6, -6 + i * 2.0), "tree")
		if t:
			t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			k.dynamic_gi(t)
	# Curtains, soft folds either side of the window, and their rail.
	for side in [[wz0 - 0.35, 1.0], [wz1 + 0.35, -1.0]]:
		for n in 5:
			k.rbox(Vector3(0.07, 2.3, 0.12), Vector3(RX - 0.12 - (n % 2) * 0.03, 1.2, side[0] + side[1] * (n - 2) * 0.09), "curtain", 0.035)
	k.cyl(0.012, 0.012, 2.6, Vector3(RX - 0.12, 2.42, wc), "metal", Vector3(90, 0, 0))
	# Skirting boards.
	k.rbox(Vector3(6, 0.08, 0.015), Vector3(0, 0.04, RZ - 0.008), "trim", 0.004, Vector3.ZERO, false)
	k.rbox(Vector3(0.015, 0.08, 5), Vector3(-RX + 0.008, 0.04, 0), "trim", 0.004, Vector3.ZERO, false)
	k.rbox(Vector3(4.5, 0.08, 0.015), Vector3(0.75, 0.04, -RZ + 0.008), "trim", 0.004, Vector3.ZERO, false)
	k.rbox(Vector3(0.015, 0.08, 5), Vector3(RX - 0.008, 0.04, 0), "trim", 0.004, Vector3.ZERO, false)
	# Pictures: a big one over the sofa, three by the dining table.
	k.rbox(Vector3(1.1, 0.7, 0.03), Vector3(0, 1.65, RZ - 0.02), "black", 0.005, Vector3.ZERO, false)
	k.rbox(Vector3(0.5, 0.62, 0.02), Vector3(-0.27, 1.65, RZ - 0.04), "art1", 0.003, Vector3.ZERO, false)
	k.rbox(Vector3(0.5, 0.62, 0.02), Vector3(0.27, 1.65, RZ - 0.04), "art2", 0.003, Vector3.ZERO, false)
	k.ball(0.14, Vector3(-0.27, 1.6, RZ - 0.05), "art3", Vector3(1, 1, 0.1))
	for i in 3:
		var y := 1.5 + (i % 2) * 0.15
		var z := -0.9 + i * 0.45
		k.rbox(Vector3(0.03, 0.4, 0.32), Vector3(-RX + 0.02, y, z), "black", 0.004, Vector3.ZERO, false)
		k.rbox(Vector3(0.02, 0.34, 0.26), Vector3(-RX + 0.035, y, z), ["art3", "art1", "art2"][i], 0.003, Vector3.ZERO, false)
	k.cyl(0.18, 0.2, 0.05, Vector3(0, RY - 0.025, 0.5), "ceramic")  # ceiling light


## Sofa, coffee table and rug.
static func _sofa_corner(k: DetailKit) -> void:
	var sz := 1.95
	k.rbox(Vector3(2.2, 0.24, 0.9), Vector3(0, 0.2, sz), "sofa", 0.05)
	k.rbox(Vector3(2.2, 0.5, 0.2), Vector3(0, 0.55, sz + 0.35), "sofa", 0.07)
	for x in [-1.06, 1.06]:
		k.rbox(Vector3(0.2, 0.62, 0.92), Vector3(x, 0.38, sz), "sofa", 0.08)
	for i in 3:
		var x := -0.64 + i * 0.64
		k.rbox(Vector3(0.63, 0.16, 0.7), Vector3(x, 0.39, sz - 0.07), "sofa", 0.06)
		k.rbox(Vector3(0.62, 0.44, 0.18), Vector3(x, 0.68, sz + 0.2), "sofa", 0.08, Vector3(-12, 0, 0))
	k.rbox(Vector3(0.42, 0.4, 0.13), Vector3(-0.72, 0.64, sz + 0.05), "pillow", 0.06, Vector3(-15, 12, 8))
	k.rbox(Vector3(0.38, 0.38, 0.12), Vector3(0.78, 0.63, sz + 0.06), "pillow2", 0.06, Vector3(-15, -10, -6))
	k.rbox(Vector3(0.38, 0.38, 0.12), Vector3(0.38, 0.62, sz + 0.1), "pillow", 0.06, Vector3(-18, 8, 4))
	for x in [-1.0, 1.0]:
		for z in [sz - 0.38, sz + 0.38]:
			k.cyl(0.018, 0.012, 0.08, Vector3(x, 0.04, z), "walnut", Vector3.ZERO, false)
	# Coffee table: rounded top, a lower shelf, tapered legs, a few things on top.
	var ct := Vector3(0, 0, 0.75)
	k.rbox(Vector3(1.1, 0.04, 0.55), ct + Vector3(0, 0.42, 0), "oak", 0.018)
	k.rbox(Vector3(1.0, 0.025, 0.45), ct + Vector3(0, 0.12, 0), "oak", 0.01)
	for x in [-0.5, 0.5]:
		for z in [-0.22, 0.22]:
			k.cyl(0.02, 0.013, 0.4, ct + Vector3(x, 0.2, z), "oak")
	k.dynamic_gi(k.rbox(Vector3(0.26, 0.03, 0.2), ct + Vector3(-0.3, 0.455, 0.05), "art2", 0.004, Vector3(0, 8, 0), false))
	k.dynamic_gi(k.rbox(Vector3(0.24, 0.025, 0.18), ct + Vector3(-0.31, 0.482, 0.05), "art3", 0.004, Vector3(0, -5, 0), false))
	k.dynamic_gi(k.cyl(0.04, 0.035, 0.09, ct + Vector3(0.12, 0.485, -0.08), "ceramic", Vector3.ZERO, false))
	k.dynamic_gi(k.cyl(0.13, 0.07, 0.07, ct + Vector3(0.35, 0.475, 0.06), "ceramic", Vector3.ZERO, false))
	k.dynamic_gi(k.ball(0.04, ct + Vector3(0.33, 0.52, 0.05), "fruit"))
	k.dynamic_gi(k.ball(0.038, ct + Vector3(0.39, 0.52, 0.09), "fruit2"))
	# Rug.
	k.rbox(Vector3(2.7, 0.01, 1.9), Vector3(0, 0.005, 0.75), "rug_border", 0.004, Vector3.ZERO, false)
	k.rbox(Vector3(2.5, 0.012, 1.7), Vector3(0, 0.007, 0.75), "rug", 0.004, Vector3.ZERO, false)
	# Side table with a little lamp, left of the sofa.
	var st := Vector3(-1.5, 0, 2.15)
	k.cyl(0.22, 0.22, 0.03, st + Vector3(0, 0.55, 0), "oak")
	k.cyl(0.025, 0.025, 0.54, st + Vector3(0, 0.27, 0), "black")
	k.cyl(0.15, 0.15, 0.02, st + Vector3(0, 0.01, 0), "black")
	k.ball(0.09, st + Vector3(0, 0.66, 0), "ceramic", Vector3(1, 1.1, 1), Vector3.ZERO, true)


## TV on a low cabinet, against the front wall.
static func _tv(k: DetailKit) -> void:
	k.rbox(Vector3(1.8, 0.42, 0.4), Vector3(0, 0.3, -2.28), "walnut", 0.02)
	for x in [-0.6, 0.0, 0.6]:
		k.rbox(Vector3(0.56, 0.32, 0.01), Vector3(x, 0.3, -2.075), "oak", 0.004, Vector3.ZERO, false)
	for x in [-0.8, 0.8]:
		for z in [-2.42, -2.14]:
			k.cyl(0.015, 0.01, 0.09, Vector3(x, 0.045, z), "black", Vector3.ZERO, false)
	k.rbox(Vector3(1.45, 0.84, 0.035), Vector3(0, 1.08, -2.44), "black", 0.008)
	k.rbox(Vector3(1.41, 0.8, 0.01), Vector3(0, 1.08, -2.42), "screen", 0.002, Vector3.ZERO, false)
	k.rbox(Vector3(0.9, 0.06, 0.08), Vector3(0, 0.55, -2.3), "black", 0.025)
	k.ball(0.07, Vector3(0.65, 0.58, -2.3), "ceramic", Vector3(1, 1.4, 1), Vector3.ZERO, true)


## Dining table, four chairs, a vase and plates, the pendant lamp.
static func _dining(k: DetailKit) -> void:
	var dt := Vector3(-1.7, 0, -1.0)
	k.rbox(Vector3(1.4, 0.04, 0.8), dt + Vector3(0, 0.74, 0), "oak", 0.02)
	for x in [-0.6, 0.6]:
		for z in [-0.3, 0.3]:
			k.cyl(0.025, 0.017, 0.72, dt + Vector3(x, 0.36, z), "oak", Vector3(z * 12, 0, -x * 6))
	for c in [[Vector3(-0.35, 0, -0.62), 0.0], [Vector3(0.35, 0, -0.62), 0.0],
			[Vector3(-0.35, 0, 0.62), 180.0], [Vector3(0.35, 0, 0.62), 180.0]]:
		var cx := Transform3D(Basis(Vector3.UP, deg_to_rad(c[1])), dt + c[0])
		k.shape_at(Vector3(0.44, 0.045, 0.42), cx * DetailKit.xform(Vector3(0, 0.46, 0), Vector3.ZERO), "black", 0.02)
		k.shape_at(Vector3(0.42, 0.3, 0.035), cx * DetailKit.xform(Vector3(0, 0.78, -0.2), Vector3(-10, 0, 0)), "black", 0.015)
		for lx in [-0.18, 0.18]:
			for lz in [-0.17, 0.17]:
				k.cyl_at(0.013, 0.01, 0.45, cx * DetailKit.xform(Vector3(lx, 0.225, lz), Vector3(-lz * 25, 0, lx * 25)), "oak")
		for bx in [-0.15, 0.15]:
			k.cyl_at(0.01, 0.01, 0.33, cx * DetailKit.xform(Vector3(bx, 0.62, -0.19), Vector3(-8, 0, 0)), "oak", false)
	k.cyl(0.05, 0.035, 0.22, dt + Vector3(0, 0.87, 0), "ceramic")
	for i in 5:
		var a := i * TAU / 5.0
		k.dynamic_gi(k.ball(0.04, dt + Vector3(cos(a) * 0.07, 1.02 + (i % 2) * 0.05, sin(a) * 0.07), ["fruit2", "art3", "pillow"][i % 3]))
	k.solid_only(Vector3(0.22, 0.14, 0.22), dt + Vector3(0, 1.04, 0))
	for p in [Vector3(-0.35, 0, -0.25), Vector3(0.35, 0, 0.25)]:
		k.cyl(0.12, 0.1, 0.015, dt + p + Vector3(0, 0.768, 0), "ceramic", Vector3.ZERO, false)
	# Pendant lamp: a cord and a shade to dodge.
	k.cyl(0.004, 0.004, 0.55, dt + Vector3(0, RY - 0.275, 0), "black")
	k.cyl(0.05, 0.24, 0.22, dt + Vector3(0, 1.94, 0), "shade_metal", Vector3.ZERO, true, false)
	k.ball(0.045, dt + Vector3(0, 1.87, 0), "bulb")


## Bookshelf on the left wall, full of books (drawn, one collision box for the lot).
static func _bookshelf(k: DetailKit) -> void:
	var bs := Vector3(-2.83, 0, 1.3)
	k.solid_only(Vector3(0.34, 1.92, 1.03), bs + Vector3(0, 0.96, 0))
	for z in [-0.5, 0.5]:
		k.rbox(Vector3(0.32, 1.9, 0.03), bs + Vector3(0, 0.95, z), "walnut", 0.008, Vector3.ZERO, false)
	k.rbox(Vector3(0.02, 1.9, 1.0), bs + Vector3(-0.15, 0.95, 0), "walnut", 0.004, Vector3.ZERO, false)
	for n in 6:
		var y := 0.05 + n * 0.36
		k.rbox(Vector3(0.32, 0.03, 1.0), bs + Vector3(0, y, 0), "walnut", 0.008, Vector3.ZERO, false)
		if n == 5:
			continue
		var z := -0.47
		while z < 0.45:
			var w := k.rng.randf_range(0.025, 0.05)
			var hh := k.rng.randf_range(0.22, 0.31)
			if k.rng.randf() < 0.12:
				z += 0.08
				continue
			var lean := 12.0 if k.rng.randf() < 0.08 else 0.0
			var col: Color = BOOKS[k.rng.randi() % BOOKS.size()]
			k.dynamic_gi(k.rbox(Vector3(0.22, hh, w), bs + Vector3(0.02, y + 0.015 + hh / 2, z + w / 2), "art1", 0.004,
				Vector3(lean, 0, 0), false, col.darkened(0.25)))
			z += w + 0.003
	k.cyl(0.06, 0.045, 0.12, bs + Vector3(0, 1.97, 0.25), "pot")
	for i in 6:
		k.dynamic_gi(k.ball(0.05, bs + Vector3(k.rng.randf_range(-0.05, 0.05), 2.06 + k.rng.randf() * 0.05,
			0.25 + k.rng.randf_range(-0.07, 0.07)), "leaf", Vector3(1, 0.5, 1.6), Vector3(0, k.rng.randf() * 180, 20)))


## Floor lamp right of the sofa, a big plant in the corner by the window.
static func _lamps_and_plant(k: DetailKit) -> void:
	var fl := Vector3(2.45, 0, 2.1)
	k.cyl(0.14, 0.15, 0.025, fl + Vector3(0, 0.0125, 0), "black")
	k.cyl(0.012, 0.012, 1.45, fl + Vector3(0, 0.74, 0), "black")
	k.cyl(0.17, 0.2, 0.28, fl + Vector3(0, 1.58, 0), "shade", Vector3.ZERO, true, false)
	k.ball(0.04, fl + Vector3(0, 1.52, 0), "bulb")
	var pl := Vector3(2.55, 0, -2.05)
	k.cyl(0.2, 0.15, 0.4, pl + Vector3(0, 0.2, 0), "pot")
	k.cyl(0.18, 0.18, 0.02, pl + Vector3(0, 0.39, 0), "soil", Vector3.ZERO, false)
	k.solid_only(Vector3(0.7, 1.1, 0.7), pl + Vector3(0, 0.95, 0))
	for i in 28:
		var a := k.rng.randf() * TAU
		var hgt := k.rng.randf_range(0.6, 1.5)
		var rad := k.rng.randf_range(0.05, 0.35)
		k.dynamic_gi(k.cyl(0.006, 0.006, hgt - 0.4, pl + Vector3(cos(a) * rad * 0.5, 0.4 + (hgt - 0.4) / 2, sin(a) * rad * 0.5),
			"leaf2", Vector3(rad * 40 * sin(a), 0, -rad * 40 * cos(a)), false))
		k.dynamic_gi(k.ball(0.11, pl + Vector3(cos(a) * rad, hgt, sin(a) * rad), "leaf" if i % 2 == 0 else "leaf2",
			Vector3(1.0, 0.18, 0.6), Vector3(k.rng.randf_range(-35, 35), rad_to_deg(-a), k.rng.randf_range(-25, 25))))
