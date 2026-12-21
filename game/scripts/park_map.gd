class_name ParkMap
extends RefCounted
## The park, in detail: about 90 x 70 m of lawn with gravel paths, rows of trees, a small
## wood, a stream with a footbridge, a pavilion, a playground, a hedge with a gap, a ruin
## wall with a window, a football goal, benches and lamp posts. Same layout as the old
## park, drawn with round shapes and textures; real-time sun (nothing to bake outdoors).

const ROOM := Vector3(90.0, 40.0, 70.0)
const OUTDOOR := true


static func build(k: DetailKit) -> void:
	var hx := ROOM.x / 2
	var hz := ROOM.z / 2
	k.box(Vector3(ROOM.x * 5, 0.1, ROOM.z * 5), Vector3(0, -0.06, 0), "grass", Vector3.ZERO, false)
	# Paths and the stream.
	k.box(Vector3(3.0, 0.02, 64.0), Vector3(0, 0.01, -2), "gravel", Vector3.ZERO, false)
	k.box(Vector3(80.0, 0.02, 3.0), Vector3(0, 0.011, -14), "gravel", Vector3.ZERO, false)
	k.box(Vector3(3.0, 0.02, 40.0), Vector3(-22, 0.012, -2), "gravel", Vector3(0, 35, 0), false)
	k.box(Vector3(86.0, 0.03, 4.0), Vector3(0, 0.015, 14), "water", Vector3.ZERO, false)
	for sgn in [-1.0, 1.0]:
		k.rbox(Vector3(86.0, 0.12, 0.5), Vector3(0, 0.03, 14 + sgn * 2.15), "stone", 0.06, Vector3.ZERO, false)
	# Footbridge: deck, railings with posts, stone piers.
	k.rbox(Vector3(3.2, 0.12, 6.0), Vector3(0, 0.96, 14), "oak", 0.02)
	for x in [-1.55, 1.55]:
		k.rbox(Vector3(0.08, 0.06, 6.0), Vector3(x, 1.9, 14), "black", 0.02)
		for i in 7:
			k.cyl(0.025, 0.025, 0.9, Vector3(x, 1.47, 11.2 + i * 0.93), "black", Vector3.ZERO, false)
		k.solid_only(Vector3(0.08, 0.9, 6.0), Vector3(x, 1.47, 14))
	for z in [11.2, 16.8]:
		for x in [-1.5, 1.5]:
			k.rbox(Vector3(0.3, 0.9, 0.3), Vector3(x, 0.45, z), "stone", 0.03)
	# Trees along the main path, with gaps between the crowns.
	for i in 7:
		var z := -30.0 + i * 8.0
		if absf(z - 14.0) < 3.0:
			continue
		Furniture.tree(k, Vector3(-4.5, 0, z), 9.0 + (i % 3), 4.5, 2.6 + (i % 2) * 0.6)
		Furniture.tree(k, Vector3(4.5, 0, z + 4.0), 8.5 + ((i + 1) % 3), 4.2, 2.4 + ((i + 1) % 2) * 0.7)
	# A small wood.
	for t in [[Vector3(-28, 0, -26), 11.0], [Vector3(-23, 0, -29), 9.5], [Vector3(-31, 0, -20), 10.0],
			[Vector3(-25, 0, -22), 8.0], [Vector3(-20, 0, -24), 10.5], [Vector3(-33, 0, -28), 9.0],
			[Vector3(-27, 0, -16), 9.0], [Vector3(-18, 0, -30), 8.5]]:
		Furniture.tree(k, t[0], t[1], 3.6, 2.2)
	for i in 14:
		Furniture.bush(k, Vector3(-36 + k.rng.randf() * 20, 0, -32 + k.rng.randf() * 18), 0.4 + k.rng.randf() * 0.4)
	# Big single trees on the lawns.
	for t in [[Vector3(18, 0, -26), 12.0, 6.5], [Vector3(30, 0, 2), 11.0, 6.0], [Vector3(-34, 0, 4), 10.0, 5.5],
			[Vector3(14, 0, 26), 9.0, 5.0], [Vector3(-16, 0, 26), 9.5, 5.0]]:
		Furniture.tree(k, t[0], t[1], t[2], 3.0)
	# Pavilion: eight columns, a stone floor, a domed roof; fly in one side, out the other.
	var pv := Vector3(18, 0, -6)
	k.cyl(3.4, 3.5, 0.15, pv + Vector3(0, 0.075, 0), "stone")
	for n in 8:
		var a := n * PI / 4.0
		var c := pv + Vector3(cos(a) * 3.0, 0, sin(a) * 3.0)
		k.cyl(0.12, 0.14, 2.6, c + Vector3(0, 1.3, 0), "paint_white")
		k.rbox(Vector3(0.36, 0.12, 0.36), c + Vector3(0, 2.62, 0), "paint_white", 0.02, Vector3.ZERO, false)
	k.cyl(3.5, 3.5, 0.3, pv + Vector3(0, 2.83, 0), "paint_white")
	k.cyl(1.0, 3.6, 0.9, pv + Vector3(0, 3.43, 0), "roof_copper")
	k.ball(1.0, pv + Vector3(0, 3.9, 0), "roof_copper", Vector3(1, 0.6, 1), Vector3.ZERO, true)
	k.cyl(0.04, 0.06, 0.6, pv + Vector3(0, 4.7, 0), "gold")
	# Playground: climbing frame (1.2 m cells), swings.
	var pg := Vector3(-16, 0, 4)
	k.box(Vector3(9.5, 0.03, 5.5), pg + Vector3(-0.2, 0.015, 1.2), "gravel", Vector3.ZERO, false)
	for ix in 4:
		for iz in 3:
			k.cyl(0.05, 0.05, 3.0, pg + Vector3(ix * 1.2, 1.5, iz * 1.2), "paint_red")
	for y in [1.1, 2.3, 3.0]:
		for iz in 3:
			k.cyl(0.04, 0.04, 3.7, pg + Vector3(1.8, y, iz * 1.2), "paint_blue", Vector3(0, 0, 90))
		if y != 1.1:
			for ix in 4:
				k.cyl(0.04, 0.04, 2.5, pg + Vector3(ix * 1.2, y, 1.2), "paint_blue", Vector3(90, 0, 0))
	for x in [-1.6, 1.6]:
		k.cyl(0.05, 0.06, 2.5, pg + Vector3(x - 4.0, 1.25, 1.2), "paint_red")
	k.cyl(0.05, 0.05, 3.4, pg + Vector3(-4.0, 2.5, 1.2), "paint_red", Vector3(0, 0, 90))
	for x in [-4.6, -3.4]:
		for z in [1.0, 1.4]:
			k.cyl(0.01, 0.01, 1.9, pg + Vector3(x, 1.55, z), "steel", Vector3.ZERO, false)
		k.rbox(Vector3(0.45, 0.04, 0.2), pg + Vector3(x, 0.6, 1.2), "black", 0.01, Vector3.ZERO, false)
	# Hedge with a 1.4 m gap; a ruined brick wall with a window.
	Furniture.hedge(k, Vector2(-32.7, -8), Vector2(-22.7, -8))
	Furniture.hedge(k, Vector2(-21.3, -8), Vector2(-11.3, -8))
	k.rbox(Vector3(8.0, 0.9, 0.4), Vector3(28, 0.45, -18), "roof_tile", 0.03)
	k.rbox(Vector3(3.3, 1.2, 0.4), Vector3(25.65, 1.5, -18), "roof_tile", 0.03)
	k.rbox(Vector3(3.3, 1.2, 0.4), Vector3(30.35, 1.5, -18), "roof_tile", 0.03)
	k.rbox(Vector3(8.0, 0.5, 0.4), Vector3(28, 2.35, -18), "roof_tile", 0.03)
	# Football goal with a net.
	var g := Vector3(32, 0, 18)
	for x in [-3.66, 3.66]:
		k.cyl(0.06, 0.06, 2.44, g + Vector3(x, 1.22, 0), "paint_white")
	k.cyl(0.06, 0.06, 7.44, g + Vector3(0, 2.44, 0), "paint_white", Vector3(0, 0, 90))
	k.box(Vector3(7.3, 2.4, 0.02), g + Vector3(0, 1.2, 1.5), "canvas", Vector3(-25, 0, 0), false)
	# Benches, bins, lamp posts.
	for z in [-24.0, -8.0, 6.0, 22.0]:
		Furniture.bench(k, Vector3(-2.2, 0, z), 90.0)
		Furniture.street_lamp(k, Vector3(2.0, 0, z + 2.0))
		k.cyl(0.22, 0.2, 0.8, Vector3(-2.2, 0.4, z + 1.4), "black")
	for x in [-30.0, -12.0, 10.0, 26.0]:
		Furniture.bench(k, Vector3(x, 0, -16.2), 0.0)
	# A low railing round the park (the boundary keeps you in) and town houses beyond it.
	for sgn in [-1.0, 1.0]:
		k.box(Vector3(2 * hx, 0.05, 0.05), Vector3(0, 1.0, sgn * (hz - 0.5)), "black", Vector3.ZERO, true)
		k.box(Vector3(0.05, 0.05, 2 * hz), Vector3(sgn * (hx - 0.5), 1.0, 0), "black", Vector3.ZERO, true)
		for i in 45:
			k.box(Vector3(0.03, 1.0, 0.03), Vector3(-hx + i * 2.0, 0.5, sgn * (hz - 0.5)), "black", Vector3.ZERO, false)
		for i in 35:
			k.box(Vector3(0.03, 1.0, 0.03), Vector3(sgn * (hx - 0.5), 0.5, -hz + i * 2.0), "black", Vector3.ZERO, false)
	City.skyline(k, Vector2(-hx - 4, -hz - 4), Vector2(hx + 4, hz + 4), 3)
	k.outdoor_environment(1.6, 70.0)
