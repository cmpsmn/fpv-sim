class_name Penthouse
extends RefCounted
## A luxury penthouse on top of a Viennese town house in the old town. The street is at
## the ground (y 0); the building is six storeys, and on its flat roof, 22 m up, stands a
## glass pavilion: an open living room with kitchen and dining, a bedroom and a bathroom.
## All round it a roof terrace: a pool, a hot tub, loungers, a pergola over an outdoor
## dining table, an outdoor lounge, planted olive trees and cypresses, a stone balustrade.
## Round the block: streets with trees, lamps and parked cars, more town-house blocks, a
## baroque church on a square and a gothic spire on the skyline.
##
## Pavilion plan at roof level (x right, z towards the back):
##   x -9..3, z -6..6   living, dining and kitchen     x 3..9, z -6..1   bedroom
##   x 3..9, z 1..6     bathroom
## Terrace: the roof, x -17..17, z -17..17; the pool is in front (-z).

const ROOM := Vector3(170.0, 70.0, 170.0)
const OUTDOOR := true
## Inside the pavilion the air is still (no breeze up there).
const INDOOR := [AABB(Vector3(-9.0, 22.2, -6.0), Vector3(18.0, 3.2, 12.0))]
const ROOF := 22.2  # terrace level
const H := 3.2
## Where you start: on the living room floor, facing the terrace and the pool.
const SPAWN := Vector3(-3.0, ROOF + 0.02, 1.0)


static func build(k: DetailKit) -> void:
	k.bake_area = AABB(Vector3(-17.5, ROOF - 0.5, -17.5), Vector3(35, 5, 35))
	_streets(k)
	_building(k)
	_pavilion(k)
	_interior(k)
	_terrace(k)
	k.outdoor_environment(1.7, 90.0)


static func _building(k: DetailKit) -> void:
	# Our house: a corner-to-corner town house filling its block, 34 x 34 m.
	var floors := 5
	for side in 4:
		var yaw := side * 90.0
		var out := Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), Vector3.ZERO) * Vector3(0, 0, 10.5)
		# Front and back wings run the full 34 m; the side wings fit between them, so no
		# two facades lie in the same plane at the corners.
		var w := 34.0 if side % 2 == 0 else 34.0 - 2 * 13.0
		City.house(k, out, yaw, w, 13.0, floors, "facade_ochre" if side % 2 == 0 else "facade_cream", true, true, false)
	k.box(Vector3(34, 0.3, 34), Vector3(0, ROOF - 0.15, 0), "paving")
	# Balustrade: stone rail on little columns, all round the roof edge.
	for side in 4:
		k.place(Vector3.ZERO, side * 90.0)
		k.rbox(Vector3(34.0, 0.12, 0.3), Vector3(0, ROOF + 1.0, -16.85), "facade_trim", 0.02)
		k.rbox(Vector3(34.0, 0.15, 0.32), Vector3(0, ROOF + 0.08, -16.85), "facade_trim", 0.02, Vector3.ZERO, false)
		for i in 56:
			k.cyl(0.07, 0.09, 0.85, Vector3(-16.6 + i * 0.6, ROOF + 0.55, -16.85), "facade_trim", Vector3.ZERO, false)
		k.solid_only(Vector3(34.0, 1.06, 0.3), Vector3(0, ROOF + 0.53, -16.85))
		k.unplace()


static func _pavilion(k: DetailKit) -> void:
	var y := ROOF
	k.box(Vector3(18, 0.02, 12), Vector3(0, y + 0.01, 0), "floor", Vector3.ZERO, false)
	k.box(Vector3(6, 0.03, 5), Vector3(6, y + 0.02, 3.5), "marble", Vector3.ZERO, false)
	# Flat roof with an overhang, thin and white.
	k.box(Vector3(21, 0.3, 15), Vector3(0, y + H + 0.15, 0), "paint_white")
	var g := 0.02
	# Glass all round, with open sliding doors to the terrace on three sides.
	k.wall(Vector2(-9, -6), Vector2(9, -6), H, "paint_white",
		[[0.2, 4.0, g, H - 0.05], [4.0, 6.0, 0.0, H - 0.05], [6.0, 11.8, g, H - 0.05], [12.2, 14.0, g, H - 0.05],
		[14.0, 15.6, 0.0, H - 0.05], [15.6, 17.8, g, H - 0.05]], true, 0.12, y)
	k.wall(Vector2(9, -6), Vector2(9, 6), H, "paint_white", [[0.2, 6.8, g, H - 0.05], [7.2, 11.8, 1.4, H - 0.4]], true, 0.12, y)
	k.wall(Vector2(9, 6), Vector2(-9, 6), H, "paint_white",
		[[6.4, 12.9, g, H - 0.05], [13.0, 15.0, 0.0, H - 0.05], [15.0, 17.8, g, H - 0.05]], true, 0.12, y)
	k.wall(Vector2(-9, 6), Vector2(-9, -6), H, "paint_white", [[4.2, 11.8, g, H - 0.05]], true, 0.12, y)
	# Inner walls: living | bedroom and bathroom (two doors), bedroom | bathroom.
	k.wall(Vector2(3, -6), Vector2(3, 6), H, "paint_white", [[2.6, 3.6, 0.0, 2.3], [8.4, 9.4, 0.0, 2.3]], true, 0.12, y)
	k.wall(Vector2(3, 1), Vector2(9, 1), H, "paint_white", [], true, 0.12, y)
	for p in [Vector3(-6, 0, 0), Vector3(-1, 0, 0), Vector3(6, 0, -2.5), Vector3(6, 0, 3.5)]:
		k.cyl(0.25, 0.25, 0.03, p + Vector3(0, y + H - 0.015, 0), "lamp_glow", Vector3.ZERO, false)
		k.lamp(p + Vector3(0, y + H - 0.2, 0), 0.5, 6.0)


static func _interior(k: DetailKit) -> void:
	var y := ROOF
	Furniture.rug(k, Vector3(-5.5, y, -2.0), 0.0, Vector2(4.0, 3.0), "pillow2", "rug_border")
	Furniture.sofa(k, Vector3(-5.5, y, -0.6), 180.0, 3.0, "pillow2", "velvet")
	Furniture.armchair(k, Vector3(-7.9, y, -2.4), 70.0, "leather")
	Furniture.armchair(k, Vector3(-3.1, y, -2.4), -70.0, "leather")
	Furniture.coffee_table(k, Vector3(-5.5, y, -2.2), 0.0, 1.3, 0.7)
	Furniture.dining(k, Vector3(-0.5, y, -2.4), 0.0, 2.1, 0.95, "leather")
	Furniture.pendant(k, Vector3(-0.5, y, -2.4), y + H, y + 2.0, "gold", 0.6)
	Furniture.kitchen_run(k, Vector3(-1.5, y, 5.62), 180.0, 4.8, false, "lacquer", "marble_dark")
	Furniture.island(k, Vector3(-1.5, y, 3.4), 180.0, 2.6, 3)
	Furniture.fridge(k, Vector3(1.4, y, 5.6), 180.0)
	Furniture.bookshelf(k, Vector3(-8.75, y, 3.6), 90.0, 2.4, 2.4)
	Furniture.plant(k, Vector3(-8.4, y, -5.4), 1.2)
	Furniture.plant(k, Vector3(2.4, y, -5.4), 1.0)
	Furniture.bed(k, Vector3(6.2, y, -1.2), 180.0, 2.0, 2.2, "velvet")
	Furniture.wardrobe(k, Vector3(8.6, y, -3.6), -90.0, 2.4, 2.6)
	Furniture.bathtub(k, Vector3(6.6, y, 5.4), 180.0)
	Furniture.vanity(k, Vector3(3.35, y, 4.9), 90.0, 1.6)
	Furniture.shower(k, Vector3(8.4, y, 1.65), -90.0, 1.1)


static func _terrace(k: DetailKit) -> void:
	var y := ROOF
	k.box(Vector3(34, 0.03, 11), Vector3(0, y + 0.015, -11.5), "deck", Vector3.ZERO, false)
	# Pool (raised basin) and hot tub.
	var pc := Vector3(-4, y, -12.5)
	k.box(Vector3(10.6, 0.5, 0.3), pc + Vector3(0, 0.25, -2.0), "marble")
	k.box(Vector3(10.6, 0.5, 0.3), pc + Vector3(0, 0.25, 2.0), "marble")
	k.box(Vector3(0.3, 0.5, 3.7), pc + Vector3(-5.15, 0.25, 0), "marble")
	k.box(Vector3(0.3, 0.5, 3.7), pc + Vector3(5.15, 0.25, 0), "marble")
	k.box(Vector3(10.0, 0.36, 3.7), pc + Vector3(0, 0.2, 0), "water")
	k.box(Vector3(10.0, 0.02, 3.7), pc + Vector3(0, 0.4, 0), "water_clear", Vector3.ZERO, false)
	k.cyl(1.3, 1.3, 0.6, Vector3(5.0, y + 0.3, -12.5), "marble")
	k.cyl(1.1, 1.1, 0.02, Vector3(5.0, y + 0.56, -12.5), "water_clear", Vector3.ZERO, false)
	for i in 4:
		Furniture.lounger(k, Vector3(-8 + i * 2.4, y, -15.6), 180.0)
	Furniture.umbrella(k, Vector3(-9.8, y, -16.0))
	# Pergola over an outdoor dining table, east side.
	var pg := Vector3(12.5, y, -10.0)
	for dx in [-2.5, 2.5]:
		for dz in [-3.0, 3.0]:
			k.box(Vector3(0.15, 2.6, 0.15), pg + Vector3(dx, 1.3, dz), "walnut")
	for i in 11:
		k.box(Vector3(5.6, 0.18, 0.06), pg + Vector3(0, 2.68, -3.0 + i * 0.6), "walnut", Vector3.ZERO, false)
	k.solid_only(Vector3(5.6, 0.2, 6.3), pg + Vector3(0, 2.68, 0))
	Furniture.dining(k, pg, 90.0, 2.4, 1.0, "canvas")
	# Outdoor lounge behind the pavilion and on the west side.
	Furniture.sofa(k, Vector3(0, y, 12.6), 180.0, 3.2, "canvas", "pillow")
	Furniture.sofa(k, Vector3(-2.6, y, 10.6), 90.0, 2.0, "canvas", "pillow")
	Furniture.coffee_table(k, Vector3(0, y, 10.8), 0.0, 1.4, 0.8)
	Furniture.umbrella(k, Vector3(3.0, y, 12.0))
	# Planters with olive trees and cypresses along the balustrade.
	for p in [Vector3(-14.5, 0, -14.5), Vector3(14.5, 0, -14.5), Vector3(-14.5, 0, 14.5), Vector3(14.5, 0, 14.5),
			Vector3(-14.5, 0, 0), Vector3(14.5, 0, 3)]:
		k.rbox(Vector3(1.6, 0.7, 1.6), p + Vector3(0, y + 0.35, 0), "concrete", 0.04)
		Furniture.tree(k, p + Vector3(0, y + 0.7, 0), 3.6, 2.6, 1.0)
	for i in 8:
		k.rbox(Vector3(0.8, 0.5, 0.8), Vector3(-14 + i * 4.0, y + 0.25, 15.6), "concrete", 0.04)
		Furniture.cypress(k, Vector3(-14 + i * 4.0, y + 0.5, 15.6), 2.4)
	for i in 5:
		Furniture.bush(k, Vector3(15.6, y, -6 + i * 2.6), 0.5)
	# Roof bits: a chimney and the stair housing.
	k.box(Vector3(0.8, 1.8, 0.8), Vector3(-15.5, y + 0.9, 8.0), "facade_cream")
	k.box(Vector3(3.0, 2.8, 3.5), Vector3(13.0, y + 1.4, 11.5), "facade_cream")
	k.box(Vector3(1.0, 2.1, 0.05), Vector3(13.0, y + 1.05, 9.73), "lacquer_dark", Vector3.ZERO, false)


static func _streets(k: DetailKit) -> void:
	k.box(Vector3(ROOM.x * 4, 0.1, ROOM.z * 4), Vector3(0, -0.06, 0), "asphalt", Vector3.ZERO, false)
	# Blocks 34 m square, streets 16 m wide (pavements 3 m each side), on a 50 m grid.
	for bx in [-1, 0, 1]:
		for bz in [-1, 0, 1]:
			var c := Vector2(bx * 50.0, bz * 50.0)
			k.box(Vector3(40, 0.15, 40), Vector3(c.x, 0.075, c.y), "paving", Vector3.ZERO, false)
			if bx == 0 and bz == 0:
				continue
			if bx == 1 and bz == -1:
				_square(k, c)
				continue
			City.block(k, c - Vector2(17, 17), c + Vector2(17, 17), true, true)
	# Street trees, lamps and parked cars.
	for i in 13:
		var t := -75.0 + i * 12.5
		for line in [-25.0, 25.0]:
			if absf(t - line) < 10.0 or absf(t + line) < 10.0:
				continue
			Furniture.street_lamp(k, Vector3(t, 0.15, line - 6.5), 5.0)
			if i % 2 == 0:
				Furniture.tree(k, Vector3(line + 6.5, 0.15, t), 9.0, 5.0, 3.5)
			Furniture.car(k, Vector3(t + 4.0, 0, line + 5.5), 0.0, ["paint_red", "paint_blue", "paint_white", "black"][i % 4])
	# The outer town and landmarks on the skyline.
	City.skyline(k, Vector2(-76, -76), Vector2(76, 76), 4)
	City.spire(k, Vector3(-150, 0, -170))
	for i in 18:
		var a := i * TAU / 18.0
		City.house(k, Vector3(cos(a) * 140, 0, sin(a) * 140), rad_to_deg(-a) - 90.0, 40, 30, 4 + i % 3,
			City.COLOURS[i % 4], false, false)


## A square with a baroque church in place of one block.
static func _square(k: DetailKit, c: Vector2) -> void:
	k.box(Vector3(36, 0.17, 36), Vector3(c.x, 0.085, c.y), "cobble", Vector3.ZERO, false)
	City.church(k, Vector3(c.x, 0.15, c.y + 2), 180.0, true)
	for dx in [-14.0, 14.0]:
		for dz in [-14.0, 14.0]:
			Furniture.tree(k, Vector3(c.x + dx, 0.15, c.y + dz), 8.0, 4.5, 3.0)
