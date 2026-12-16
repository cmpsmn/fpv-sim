class_name Villa
extends RefCounted
## A modern luxury villa in a big garden, about 80 x 64 m. One long storey with a flat
## roof that reaches out over the pool terrace; the whole pool side is glass, with three
## sliding doors standing open, so you can fly from the garden straight into the house.
##
## Inside (x right, z towards the back; you start in the great room facing the pool):
##   x -4..10, z -2..10    great room: lounge, fireplace, grand piano, dining for eight,
##                         open kitchen with an island at the back right
##   x -14..-4, z -2..5    master bedroom, glass to the pool
##   x -14..-9, z 5..10    bathroom          x -9..-4, z 5..10   study
## Outside: a 14 x 6 m pool with loungers and parasols, a teak deck, an outdoor dining
## table, lawns, olive trees, cypresses, clipped hedges round the plot, a fountain, a
## garage with a car on the gravel drive.

const ROOM := Vector3(80.0, 30.0, 64.0)
const CENTER := Vector3(0.0, 0.0, -2.0)
const OUTDOOR := true
const H := 3.4  # ceiling
const HOUSE_MIN := Vector2(-14.0, -2.0)
const HOUSE_MAX := Vector2(10.0, 10.0)


static func build(k: DetailKit) -> void:
	k.bake_area = AABB(Vector3(-15, -0.5, -5), Vector3(26, 5, 17))
	_garden(k)
	_house(k)
	_great_room(k)
	_bedroom(k)
	_bath_and_study(k)
	k.outdoor_environment(1.7, 70.0)


static func _house(k: DetailKit) -> void:
	var lo := HOUSE_MIN
	var hi := HOUSE_MAX
	# Floors.
	k.box(Vector3(14.0, 0.02, 12.0), Vector3(3, 0.01, 4), "marble", Vector3.ZERO, false)
	k.box(Vector3(10.0, 0.02, 7.0), Vector3(-9, 0.01, 1.5), "floor", Vector3.ZERO, false)
	k.box(Vector3(5.0, 0.02, 5.0), Vector3(-11.5, 0.01, 7.5), "marble", Vector3.ZERO, false)
	k.box(Vector3(5.0, 0.02, 5.0), Vector3(-6.5, 0.01, 7.5), "floor", Vector3.ZERO, false)
	# Roof slab with a deep overhang over the terrace; white soffit; slim steel columns.
	k.box(Vector3(26.0, 0.35, 15.5), Vector3(-2, H + 0.175, 2.75), "paint_white")
	k.box(Vector3(26.2, 0.12, 15.7), Vector3(-2, H + 0.4, 2.75), "roof_grey", Vector3.ZERO, false)
	for x in [-13.5, -6.0, 2.0, 9.5]:
		k.cyl(0.08, 0.08, H, Vector3(x, H / 2, -4.6), "black")
	# Pool front: floor-to-ceiling glass, three open sliding doors.
	var g := 0.02
	k.wall(Vector2(lo.x, lo.y), Vector2(hi.x, lo.y), H, "paint_white",
		[[0.3, 4.0, g, H - 0.1], [4.0, 5.6, 0.0, H - 0.1], [5.6, 9.85, g, H - 0.1], [10.4, 12.4, 0.0, H - 0.1],
		[12.4, 17.6, g, H - 0.1], [17.6, 19.8, 0.0, H - 0.1], [19.8, 23.7, g, H - 0.1]], true, 0.15)
	# Back wall (garden side), with windows; side walls.
	k.wall(Vector2(hi.x, hi.y), Vector2(lo.x, hi.y), H, "stone",
		[[16.5, 18.5, 0.9, 2.6], [20.5, 22.5, 1.0, 2.6]], true, 0.25)
	k.wall(Vector2(lo.x, hi.y), Vector2(lo.x, lo.y), H, "stone", [[1.5, 3.5, 1.2, 2.6]], true, 0.25)
	k.wall(Vector2(hi.x, lo.y), Vector2(hi.x, hi.y), H, "stone", [[2.0, 4.5, 0.9, 2.9]], true, 0.25)
	# Inner walls: great room | bedroom (a door), bedroom | bath and study, bath | study,
	# great room | study (a door).
	k.wall(Vector2(-4, lo.y), Vector2(-4, 5), H, "paint_white", [[5.2, 6.2, 0.0, 2.4]])
	k.wall(Vector2(-4, 5), Vector2(-4, hi.y), H, "paint_white", [[1.0, 2.0, 0.0, 2.4]])
	k.wall(Vector2(lo.x, 5), Vector2(-4, 5), H, "paint_white", [[2.6, 3.6, 0.0, 2.4]])
	k.wall(Vector2(-9, 5), Vector2(-9, hi.y), H, "paint_white")
	# Ceiling lights.
	for p in [Vector3(0, 0, 2), Vector3(6, 0, 2), Vector3(-9, 0, 1.5), Vector3(-11.5, 0, 7.5), Vector3(-6.5, 0, 7.5)]:
		k.cyl(0.25, 0.25, 0.03, p + Vector3(0, H - 0.015, 0), "lamp_glow", Vector3.ZERO, false)
		k.lamp(p + Vector3(0, H - 0.2, 0), 0.5, 6.0)


static func _great_room(k: DetailKit) -> void:
	# Lounge round a fireplace on the back wall.
	Furniture.rug(k, Vector3(-0.5, 0, 5.4), 0.0, Vector2(4.4, 3.4), "pillow2", "rug_border")
	Furniture.sofa(k, Vector3(-0.5, 0, 3.6), 0.0, 3.0, "pillow2", "velvet")
	Furniture.sofa(k, Vector3(-2.9, 0, 5.6), 90.0, 2.4, "pillow2", "velvet")
	Furniture.armchair(k, Vector3(1.9, 0, 5.2), -110.0, "leather")
	Furniture.coffee_table(k, Vector3(-0.5, 0, 5.3), 0.0, 1.4, 0.8)
	k.rbox(Vector3(3.2, 1.5, 0.5), Vector3(-0.5, 0.75, 9.6), "marble_dark", 0.02)
	k.box(Vector3(1.6, 0.6, 0.1), Vector3(-0.5, 0.65, 9.33), "black", Vector3.ZERO, false)
	k.box(Vector3(1.3, 0.15, 0.05), Vector3(-0.5, 0.45, 9.3), "lamp_glow", Vector3.ZERO, false)
	Furniture.picture(k, Vector3(-0.5, 2.4, 9.85), 180.0, 2.4, 1.2, "art2")
	# Grand piano by the glass.
	var pn := Vector3(-2.6, 0, 1.0)
	k.rbox(Vector3(1.5, 0.3, 2.0), pn + Vector3(0, 0.85, 0), "black", 0.3, Vector3(0, 20, 0))
	for p in [Vector3(-0.5, 0, -0.7), Vector3(0.6, 0, -0.4), Vector3(-0.2, 0, 0.9)]:
		k.cyl(0.05, 0.04, 0.7, pn + p + Vector3(0, 0.35, 0), "black")
	k.rbox(Vector3(0.8, 0.45, 0.35), pn + Vector3(0.4, 0.22, -1.25), "black", 0.02, Vector3(0, 20, 0))
	# Dining for eight under two pendants.
	Furniture.dining(k, Vector3(5.0, 0, 1.6), 0.0, 2.8, 1.0, "leather")
	for x in [4.2, 5.8]:
		Furniture.pendant(k, Vector3(x, 0, 1.6), H, 2.2, "gold", 0.6)
	# Open kitchen at the back right.
	Furniture.kitchen_run(k, Vector3(7.0, 0, 9.68), 180.0, 4.8, true, "lacquer_dark", "marble")
	Furniture.fridge(k, Vector3(9.55, 0, 7.4), -90.0)
	Furniture.island(k, Vector3(6.4, 0, 6.6), 180.0, 3.0, 4)
	# Plants and art.
	Furniture.plant(k, Vector3(9.3, 0, -1.4), 1.3)
	Furniture.plant(k, Vector3(-3.5, 0, 9.4), 1.1)
	Furniture.picture(k, Vector3(-3.92, 1.9, 1.5), 90.0, 1.6, 1.1, "art1")


static func _bedroom(k: DetailKit) -> void:
	Furniture.rug(k, Vector3(-9, 0, 2.2), 0.0, Vector2(3.4, 2.8), "rug", "rug_border")
	Furniture.bed(k, Vector3(-9, 0, 2.8), 180.0, 2.0, 2.2, "velvet")
	Furniture.wardrobe(k, Vector3(-13.55, 0, 1.6), 90.0, 3.0, 2.6)
	Furniture.armchair(k, Vector3(-5.2, 0, -0.8), -140.0, "pillow2")
	Furniture.floor_lamp(k, Vector3(-4.6, 0, -1.4))
	Furniture.picture(k, Vector3(-9, 1.9, 4.88), 180.0, 1.8, 0.9, "art3")


static func _bath_and_study(k: DetailKit) -> void:
	k.box(Vector3(0.01, 2.2, 4.8), Vector3(-13.86, 1.1, 7.5), "marble", Vector3.ZERO, false)
	Furniture.bathtub(k, Vector3(-11.6, 0, 9.3), 180.0)
	Furniture.vanity(k, Vector3(-9.3, 0, 7.6), -90.0, 1.8)
	Furniture.shower(k, Vector3(-13.35, 0, 5.65), 90.0, 1.1)
	Furniture.toilet(k, Vector3(-13.6, 0, 7.3), 90.0)
	Furniture.desk(k, Vector3(-6.5, 0, 9.4), 180.0, 1.8)
	Furniture.bookshelf(k, Vector3(-8.75, 0, 7.5), 90.0, 2.2, 2.4)
	Furniture.armchair(k, Vector3(-5.0, 0, 6.0), -60.0, "leather")
	Furniture.plant(k, Vector3(-4.5, 0, 9.4), 0.8)


static func _garden(k: DetailKit) -> void:
	var hx := ROOM.x / 2
	var lo := CENTER.z - ROOM.z / 2
	var hi := CENTER.z + ROOM.z / 2
	k.box(Vector3(ROOM.x * 4, 0.1, ROOM.z * 4), Vector3(0, -0.06, 0), "grass", Vector3.ZERO, false)
	# Terrace: stone paving round the pool, a teak deck in front of the house.
	k.box(Vector3(30.0, 0.03, 13.0), Vector3(-2, 0.015, -8.5), "paving", Vector3.ZERO, false)
	k.box(Vector3(24.0, 0.04, 3.0), Vector3(-2, 0.02, -3.5), "deck", Vector3.ZERO, false)
	# The pool: a raised basin (the ground can't be dug), water 10 cm under the coping.
	var pc := Vector3(-1, 0, -10)
	k.box(Vector3(14.6, 0.45, 0.3), pc + Vector3(0, 0.225, -3.15), "paving")
	k.box(Vector3(14.6, 0.45, 0.3), pc + Vector3(0, 0.225, 3.15), "paving")
	k.box(Vector3(0.3, 0.45, 6.0), pc + Vector3(-7.15, 0.225, 0), "paving")
	k.box(Vector3(0.3, 0.45, 6.0), pc + Vector3(7.15, 0.225, 0), "paving")
	k.box(Vector3(14.0, 0.02, 6.0), pc + Vector3(0, 0.03, 0), "pool_tile", Vector3.ZERO, false)
	k.box(Vector3(14.0, 0.32, 6.0), pc + Vector3(0, 0.19, 0), "water")
	k.box(Vector3(14.0, 0.02, 6.0), pc + Vector3(0, 0.36, 0), "water_clear", Vector3.ZERO, false)
	for i in 5:
		Furniture.lounger(k, Vector3(-7 + i * 2.6, 0, -14.6), 180.0)
	for x in [-5.7, 2.1]:
		Furniture.umbrella(k, Vector3(x, 0, -15.5))
	# Outdoor dining under the overhang end, and a fire bowl.
	Furniture.dining(k, Vector3(-11.0, 0, -6.5), 0.0, 2.1, 0.9, "canvas")
	k.cyl(0.6, 0.35, 0.45, Vector3(8.0, 0.225, -7.5), "black")
	# Lawn paths, olive trees, cypresses along the drive, bushes.
	k.box(Vector3(1.6, 0.02, 14.0), Vector3(-2, 0.012, -21.0), "gravel", Vector3.ZERO, false)
	k.cyl(1.6, 1.8, 0.5, Vector3(-2, 0.25, -26), "stone")
	k.cyl(0.25, 0.3, 1.0, Vector3(-2, 0.7, -26), "stone")
	k.ball(0.5, Vector3(-2, 1.25, -26), "stone", Vector3(1, 0.4, 1), Vector3.ZERO, true)
	k.box(Vector3(3.0, 0.02, 3.0), Vector3(-2, 0.51, -26), "water", Vector3.ZERO, false)
	for p in [Vector3(-22, 0, -14), Vector3(26, 0, -18), Vector3(-26, 0, 6), Vector3(-18, 0, 20),
			Vector3(26, 0, -6), Vector3(-30, 0, -24), Vector3(30, 0, -26)]:
		Furniture.tree(k, p, k.rng.randf_range(6.0, 8.0), k.rng.randf_range(4.5, 6.0), 1.8)
	for i in 7:
		Furniture.cypress(k, Vector3(13.5, 0, -24 + i * 4.0), 6.5)
	for i in 6:
		Furniture.cypress(k, Vector3(-17.5 + i * 3.0, 0, 13.5), 5.5)
	for i in 24:
		Furniture.bush(k, Vector3(k.rng.randf_range(-36, 36), 0, k.rng.randf_range(-30, 26)), k.rng.randf_range(0.5, 0.9))
	# Drive, garage and car.
	k.box(Vector3(5.0, 0.02, 40.0), Vector3(17.5, 0.013, -10), "gravel", Vector3.ZERO, false)
	k.box(Vector3(7.0, 3.2, 7.0), Vector3(17.5, 1.6, 6.5), "stone")
	k.box(Vector3(5.0, 2.5, 0.05), Vector3(17.5, 1.25, 2.98), "lacquer_dark", Vector3.ZERO, false)
	k.box(Vector3(7.4, 0.3, 7.4), Vector3(17.5, 3.35, 6.5), "paint_white", Vector3.ZERO, false)
	Furniture.car(k, Vector3(17.5, 0, -4.0), 90.0, "paint_blue")
	# Clipped hedges round the plot with a gate at the drive.
	Furniture.hedge(k, Vector2(-hx + 1, lo + 1), Vector2(15.0, lo + 1), 2.0)
	Furniture.hedge(k, Vector2(20.0, lo + 1), Vector2(hx - 1, lo + 1), 2.0)
	Furniture.hedge(k, Vector2(-hx + 1, hi - 1), Vector2(hx - 1, hi - 1), 2.0)
	Furniture.hedge(k, Vector2(-hx + 1, lo + 1), Vector2(-hx + 1, hi - 1), 2.0)
	Furniture.hedge(k, Vector2(hx - 1, lo + 1), Vector2(hx - 1, hi - 1), 2.0)
	for x in [15.0, 20.0]:
		k.box(Vector3(0.5, 2.4, 0.5), Vector3(x, 1.2, lo + 1), "stone")
	# Hills and neighbours' trees beyond the hedge.
	for i in 16:
		var a := i * TAU / 16.0
		var t := k.ball(14.0 + k.rng.randf() * 8.0, Vector3(cos(a) * 75.0, -6.0, sin(a) * 65.0), "foliage", Vector3(1.6, 1.0, 1.6))
		if t:
			t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
