class_name Villa
extends RefCounted
## An old-money country manor in a formal garden, about 96 x 96 m. Two full storeys under
## a slate mansard roof; cream render, limestone trim, green shutters. A two-storey
## columned portico at the entrance (+z), a balcony and a stone terrace on the garden
## side (-z). You start in the hall facing the garden; its three French doors stand
## open, and so does the front door, so you can fly straight through the house.
##
## Ground floor (x right, z towards the entrance):
##   x -4..4               hall, double height over z 0..8, two flights of stairs up
##                         to a gallery, chequered marble, a chandelier
##   x -15..-4, z -6..2    salon: fireplace, sofas, grand piano
##   x -15..-4, z 2..8     library, through a door from the salon
##   x 4..15, z -6..2      dining room, a table for twelve
##   x 4..15, z 2..8       kitchen, through a door from the dining room
## Upper floor (+4.5 m): gallery and landing (balcony door) in the middle; master
## bedroom and marble bathroom west; guest bedroom and study east.
## Garden: terrace with balustrade, a gravel axis past a fountain, four box parterres and
## a reflecting pool to a round temple; linden avenues, statues, clipped hedges.
## Forecourt: a gravel circle with a fountain, the drive and the gate.

const ROOM := Vector3(96.0, 40.0, 96.0)
const CENTER := Vector3(0.0, 0.0, -10.0)
const OUTDOOR := true
## Inside the house the air is still (no garden breeze).
const INDOOR := [AABB(Vector3(-15.0, 0.0, -6.0), Vector3(30.0, 8.1, 14.0))]
const G := 4.2  # ground floor ceiling
const F := 4.5  # upper floor level
const U := 3.6  # upper floor height
const TOP := 8.1  # top of the walls
const T := 0.4  # outer wall thickness
const LO := Vector2(-15.0, -6.0)
const HI := Vector2(15.0, 8.0)


static func build(k: DetailKit) -> void:
	k.bake_area = AABB(Vector3(-15.5, -0.5, -7.5), Vector3(31, 9, 19))
	_garden(k)
	_forecourt(k)
	_shell(k)
	_roof(k)
	_hall(k)
	_salon_library(k)
	_dining_kitchen(k)
	_upper(k)
	k.outdoor_environment(1.7, 80.0)


# ---------------------------------------------------------------- shell

## A facade wall from `a` to `b` with windows [centre, width, bottom, top] (metres along
## the wall from `a`). Windows get a stone sill, green shutters and a lintel outside;
## openings from the floor (bottom 0) are open doors.
static func _facade(k: DetailKit, a: Vector2, b: Vector2, y0: float, h: float, wins: Array) -> void:
	var ops: Array = []
	for w in wins:
		ops.append([w[0] - w[1] / 2, w[0] + w[1] / 2, w[2], w[3]])
	k.wall(a, b, h, "facade_cream", ops, true, T, y0)
	var d := (b - a).normalized()
	var n := Vector2(-d.y, d.x)
	var mid := (a + b) / 2
	var s := 1.0 if n.dot(mid - Vector2(0, 1)) > 0 else -1.0
	var face := s * (T / 2)
	k.place(Vector3(a.x, y0, a.y), rad_to_deg(atan2(-d.y, d.x)))
	for w in wins:
		var c: float = w[0]
		var ww: float = w[1]
		var bot: float = w[2]
		var top: float = w[3]
		# Surround and lintel.
		k.box(Vector3(ww + 0.3, 0.3, 0.12), Vector3(c, top + 0.15, face + s * 0.06), "limestone", Vector3.ZERO, false)
		for x in [c - ww / 2 - 0.08, c + ww / 2 + 0.08]:
			k.box(Vector3(0.16, top - bot, 0.08), Vector3(x, (top + bot) / 2, face + s * 0.04), "limestone", Vector3.ZERO, false)
		if bot > 0.0:
			k.box(Vector3(ww + 0.4, 0.12, 0.25), Vector3(c, bot - 0.06, face + s * 0.12), "limestone", Vector3.ZERO, false)
			for side in [-1.0, 1.0]:
				k.box(Vector3(ww / 2, top - bot, 0.05), Vector3(c + side * (ww * 0.75 + 0.2), (top + bot) / 2, face + s * 0.1),
					"shutter", Vector3.ZERO, false)
		if top > 3.0 and y0 < 1.0:
			# A hood over the tall ground-floor windows.
			k.prism(Vector3(ww + 0.7, 0.45, 0.3), Vector3(c, top + 0.53, face + s * 0.15), "limestone")
	k.unplace()


static func _shell(k: DetailKit) -> void:
	var ground := 0.0
	var up := 0.9
	# Garden front: windows at x ±6.5, ±9.5, ±12.5, three open French doors in the hall.
	var gw: Array = []
	var uw: Array = []
	for x in [-12.5, -9.5, -6.5, 6.5, 9.5, 12.5]:
		gw.append([x + 15.0, 1.4, 0.6, 3.4])
		uw.append([x + 15.0, 1.4, up, 3.0])
	for x in [-2.2, 0.0, 2.2]:
		gw.append([x + 15.0, 1.4, ground, 3.4])
	uw.append([15.0, 1.4, ground, 3.0])  # balcony door
	uw.append([12.8, 1.2, up, 3.0])
	uw.append([17.2, 1.2, up, 3.0])
	_facade(k, Vector2(LO.x, LO.y), Vector2(HI.x, LO.y), 0.0, F, gw)
	_facade(k, Vector2(LO.x, LO.y), Vector2(HI.x, LO.y), F, U, uw)
	# Entrance front (walked from +x to -x): the front door in the middle; the kitchen
	# windows (east) sit higher above the worktop.
	gw = [[15.0, 1.8, ground, 3.4]]
	uw = [[15.0, 1.4, up, 3.0], [12.8, 1.2, up, 3.0], [17.2, 1.2, up, 3.0]]
	for x in [-12.5, -9.5, -6.5, 6.5, 9.5, 12.5]:
		gw.append([15.0 - x, 1.4, 1.1 if x > 0 else 0.6, 3.4])
		uw.append([15.0 - x, 1.4, up, 3.0])
	_facade(k, Vector2(HI.x, HI.y), Vector2(LO.x, HI.y), 0.0, F, gw)
	_facade(k, Vector2(HI.x, HI.y), Vector2(LO.x, HI.y), F, U, uw)
	# Sides.
	var west := [[3.0, 1.4, 0.6, 3.4], [8.5, 1.4, 0.6, 3.4], [11.5, 1.4, 0.6, 3.4]]
	var west_up := [[3.0, 1.4, up, 3.0], [8.5, 1.4, up, 3.0], [11.5, 1.4, up, 3.0]]
	_facade(k, Vector2(LO.x, HI.y), Vector2(LO.x, LO.y), 0.0, F, west)
	_facade(k, Vector2(LO.x, HI.y), Vector2(LO.x, LO.y), F, U, west_up)
	var east := [[2.5, 1.4, 0.6, 3.4], [5.5, 1.4, 0.6, 3.4], [11.0, 1.4, 1.1, 3.4]]
	var east_up := [[2.5, 1.4, up, 3.0], [5.5, 1.4, up, 3.0], [11.0, 1.4, up, 3.0]]
	_facade(k, Vector2(HI.x, LO.y), Vector2(HI.x, HI.y), 0.0, F, east)
	_facade(k, Vector2(HI.x, LO.y), Vector2(HI.x, HI.y), F, U, east_up)
	# Stone plinth, a string course between the floors, a cornice on top, quoins.
	var size := HI - LO
	var c := (HI + LO) / 2
	_band(k, 0.0, 0.5, 0.3)
	_band(k, F - 0.21, 0.22, 0.28)
	_band(k, TOP - 0.12, 0.35, 0.45)
	for cx in [LO.x, HI.x]:
		for cz in [LO.y, HI.y]:
			var i := 0
			var y := 0.5
			var ix := -1.0 if cx > 0 else 1.0
			var iz := -1.0 if cz > 0 else 1.0
			while y < TOP - 0.2:
				var wx := 0.9 if i % 2 == 0 else 0.55
				var wz := 1.45 - wx
				k.box(Vector3(wx, 0.4, 0.06), Vector3(cx + ix * (wx / 2 - 0.25), y + 0.2, cz - iz * (T / 2 + 0.03)), "limestone", Vector3.ZERO, false)
				k.box(Vector3(0.06, 0.4, wz), Vector3(cx - ix * (T / 2 + 0.03), y + 0.2, cz + iz * (wz / 2 - 0.25)), "limestone", Vector3.ZERO, false)
				y += 0.45
				i += 1
	# Floors: chequered marble in the hall, parquet and stone elsewhere.
	k.box(Vector3(8.0, 0.02, 14.0), Vector3(0, 0.01, 1), "checker", Vector3.ZERO, false)
	k.box(Vector3(11.0, 0.02, 14.0), Vector3(-9.5, 0.01, 1), "floor", Vector3.ZERO, false)
	k.box(Vector3(11.0, 0.02, 8.0), Vector3(9.5, 0.01, -2), "floor", Vector3.ZERO, false)
	k.box(Vector3(11.0, 0.02, 6.0), Vector3(9.5, 0.01, 5), "checker", Vector3.ZERO, false)
	# The upper floor slab, open over the hall (x -4..4, z 0..8).
	for part in [[Vector3(11.0, 0.3, 14.0), Vector3(-9.5, G + 0.15, 1)], [Vector3(11.0, 0.3, 14.0), Vector3(9.5, G + 0.15, 1)],
			[Vector3(8.0, 0.3, 6.0), Vector3(0, G + 0.15, -3)]]:
		k.box(part[0], part[1], "paint_white")
	k.box(Vector3(8.0, 0.02, 6.0), Vector3(0, F + 0.01, -3), "floor", Vector3.ZERO, false)
	k.box(Vector3(11.0, 0.02, 8.0), Vector3(-9.5, F + 0.01, -2), "floor", Vector3.ZERO, false)
	k.box(Vector3(11.0, 0.02, 6.0), Vector3(-9.5, F + 0.01, 5), "marble", Vector3.ZERO, false)
	k.box(Vector3(11.0, 0.02, 14.0), Vector3(9.5, F + 0.01, 1), "floor", Vector3.ZERO, false)
	# Ceiling under the roof.
	k.box(Vector3(size.x, 0.3, size.y), Vector3(c.x, TOP + 0.15, c.y), "paint_white")
	# Inner walls, ground floor: hall | wings (a door each), salon | library, dining | kitchen.
	k.wall(Vector2(-4, LO.y), Vector2(-4, HI.y), F, "wall_cream", [[2.8, 4.4, 0.0, 3.2]])
	k.wall(Vector2(4, LO.y), Vector2(4, HI.y), F, "wall_cream", [[2.8, 4.4, 0.0, 3.2]])
	k.wall(Vector2(LO.x, 2), Vector2(-4, 2), G, "wall_green", [[6.0, 7.2, 0.0, 2.8]])
	k.wall(Vector2(4, 2), Vector2(HI.x, 2), G, "wall_blue", [[1.0, 2.2, 0.0, 2.8]])
	# Upper floor: landing | wings, bedroom | bath, guest room | study.
	k.wall(Vector2(-4, LO.y), Vector2(-4, HI.y), U, "wall_cream", [[2.4, 3.4, 0.0, 2.6]], true, 0.12, F)
	k.wall(Vector2(4, LO.y), Vector2(4, HI.y), U, "wall_cream", [[2.4, 3.4, 0.0, 2.6]], true, 0.12, F)
	k.wall(Vector2(LO.x, 2), Vector2(-4, 2), U, "wall_red", [[8.6, 9.6, 0.0, 2.4]], true, 0.12, F)
	k.wall(Vector2(4, 2), Vector2(HI.x, 2), U, "wall_green", [[1.2, 2.2, 0.0, 2.4]], true, 0.12, F)
	# The garden balcony over the French doors.
	k.box(Vector3(7.6, 0.25, 1.6), Vector3(0, F - 0.05, -6.95), "limestone")
	for x in [-3.4, -1.1, 1.1, 3.4]:
		k.prism(Vector3(0.25, 0.6, 1.4), Vector3(x, F - 0.5, -6.9), "limestone", Vector3(-90, 0, 0))
	Furniture.balustrade(k, Vector2(-3.8, -7.6), Vector2(3.8, -7.6), F + 0.07, 1.0)
	Furniture.balustrade(k, Vector2(-3.8, -6.2), Vector2(-3.8, -7.6), F + 0.07, 1.0)
	Furniture.balustrade(k, Vector2(3.8, -6.2), Vector2(3.8, -7.6), F + 0.07, 1.0)


## A stone band round the outside of the walls (plinth, string course, cornice).
static func _band(k: DetailKit, y: float, h: float, out: float) -> void:
	var size := HI - LO
	var c := (HI + LO) / 2
	var d := out - T / 2
	for sz in [-1.0, 1.0]:
		k.box(Vector3(size.x + 2 * out, h, out - T / 2 + 0.05), Vector3(c.x, y + h / 2, c.y + sz * (size.y / 2 + T / 2 + d / 2 - 0.025)),
			"limestone", Vector3.ZERO, false)
	for sx in [-1.0, 1.0]:
		k.box(Vector3(out - T / 2 + 0.05, h, size.y + 2 * out), Vector3(c.x + sx * (size.x / 2 + T / 2 + d / 2 - 0.025), y + h / 2, c.y),
			"limestone", Vector3.ZERO, false)


static func _roof(k: DetailKit) -> void:
	var base := TOP + 0.3
	var rise := 2.8
	var inset := 1.1
	var ang := rad_to_deg(atan2(rise, inset))
	var slope := sqrt(rise * rise + inset * inset)
	var size := HI - LO
	var c := (HI + LO) / 2
	# Mansard: steep slate slopes on all four sides and a low top.
	for sz in [-1.0, 1.0]:
		var z: float = c.y + sz * (size.y / 2 - inset / 2)
		k.box(Vector3(size.x, slope, 0.2), Vector3(c.x, base + rise / 2, z), "slate", Vector3(sz * (90.0 - ang), 0, 0), false)
	for sx in [-1.0, 1.0]:
		var x: float = c.x + sx * (size.x / 2 - inset / 2)
		k.box(Vector3(0.2, slope, size.y), Vector3(x, base + rise / 2, c.y), "slate", Vector3(0, 0, -sx * (90.0 - ang)), false)
	k.box(Vector3(size.x - 2 * inset + 0.2, 0.2, size.y - 2 * inset + 0.2), Vector3(c.x, base + rise, c.y), "slate")
	k.solid_only(Vector3(size.x - inset, rise, size.y - inset), Vector3(c.x, base + rise / 2, c.y))
	k.box(Vector3(size.x - 2 * inset + 0.4, 0.12, size.y - 2 * inset + 0.4), Vector3(c.x, base + rise + 0.05, c.y), "bronze", Vector3.ZERO, false)
	# Dormers in the slopes, over the windows below.
	for x in [-12.5, -9.5, -6.5, 0.0, 6.5, 9.5, 12.5]:
		for sz in [-1.0, 1.0]:
			var z: float = (LO.y if sz < 0 else HI.y) - sz * 0.75
			k.box(Vector3(1.3, 1.5, 1.2), Vector3(x, base + 0.95, z), "facade_cream")
			k.box(Vector3(0.8, 1.0, 0.04), Vector3(x, base + 0.95, z + sz * 0.61), "window_dark", Vector3.ZERO, false)
			k.box(Vector3(0.9, 0.06, 0.08), Vector3(x, base + 0.45, z + sz * 0.62), "limestone", Vector3.ZERO, false)
			k.prism(Vector3(1.6, 0.6, 1.4), Vector3(x, base + 2.0, z), "slate", Vector3.ZERO, false)
	# Chimneys.
	for x in [-10.0, 10.0]:
		for z in [-1.5, 3.5]:
			k.box(Vector3(0.9, 2.0, 0.7), Vector3(x, base + rise + 0.9, z), "facade_cream")
			k.box(Vector3(1.1, 0.15, 0.9), Vector3(x, base + rise + 1.95, z), "limestone", Vector3.ZERO, false)
			for dx in [-0.2, 0.2]:
				k.cyl(0.1, 0.1, 0.4, Vector3(x + dx, base + rise + 2.2, z), "roof_tile", Vector3.ZERO, false)


# ---------------------------------------------------------------- ground floor

static func _hall(k: DetailKit) -> void:
	# Two flights up to the gallery, one each side, climbing towards the garden.
	for x in [-3.0, 3.0]:
		Furniture.stairs(k, Vector3(x, 0, 6.4), 0.0, 1.4, F, 6.4, 24, "marble")
	Furniture.chandelier(k, Vector3(0, 0, 4.0), TOP, 5.6, 1.8, 1.6)
	# A round table with flowers under the chandelier.
	k.cyl(0.85, 0.85, 0.05, Vector3(0, 0.78, 3.6), "walnut")
	k.cyl(0.12, 0.3, 0.76, Vector3(0, 0.38, 3.6), "walnut")
	k.cyl(0.15, 0.1, 0.35, Vector3(0, 0.98, 3.6), "crystal", Vector3.ZERO, false)
	for i in 7:
		var a := i * TAU / 7.0
		k.dynamic_gi(k.ball(0.14, Vector3(cos(a) * 0.15, 1.25 + (i % 2) * 0.08, 3.6 + sin(a) * 0.15), "paint_white"))
	k.dynamic_gi(k.ball(0.25, Vector3(0, 1.3, 3.6), "foliage", Vector3(1, 0.7, 1)))
	Furniture.rug(k, Vector3(0, 0, 3.6), 0.0, Vector2(3.0, 3.0), "rug", "rug_border")
	# Under the gallery: a console with a mirror between the garden doors, armchairs.
	Furniture.armchair(k, Vector3(-2.6, 0, -4.6), 40.0, "velvet")
	Furniture.armchair(k, Vector3(2.6, 0, -4.6), -40.0, "velvet")
	Furniture.coffee_table(k, Vector3(0, 0, -3.8), 0.0, 1.2, 0.6)
	Furniture.picture(k, Vector3(-3.92, 2.0, -4.6), 90.0, 1.2, 1.5, "art1", "gold")
	Furniture.picture(k, Vector3(3.92, 2.0, -4.6), -90.0, 1.2, 1.5, "art3", "gold")
	Furniture.plant(k, Vector3(-1.6, 0, 7.4), 1.3)
	Furniture.plant(k, Vector3(1.6, 0, 7.4), 1.3)
	Furniture.chandelier(k, Vector3(0, 0, -3.0), G, 3.3, 0.9, 0.8)


static func _salon_library(k: DetailKit) -> void:
	# Salon: a fireplace on the west wall, sofas facing each other, a grand piano.
	var fz := -2.0
	k.rbox(Vector3(0.5, 1.35, 1.9), Vector3(-14.55, 0.675, fz), "marble", 0.02)
	k.box(Vector3(0.06, 0.75, 1.0), Vector3(-14.3, 0.5, fz), "black", Vector3.ZERO, false)
	k.box(Vector3(0.04, 0.15, 0.8), Vector3(-14.26, 0.2, fz), "lamp_glow", Vector3.ZERO, false)
	k.box(Vector3(0.6, 0.08, 2.1), Vector3(-14.5, 1.39, fz), "marble", Vector3.ZERO, false)
	k.box(Vector3(0.05, 1.5, 1.2), Vector3(-14.77, 2.4, fz), "mirror", Vector3.ZERO, false)
	k.box(Vector3(0.07, 1.62, 1.32), Vector3(-14.79, 2.4, fz), "gold", Vector3.ZERO, false)
	Furniture.rug(k, Vector3(-11.0, 0, fz), 0.0, Vector2(4.2, 4.6), "rug", "rug_border")
	Furniture.sofa(k, Vector3(-11.0, 0, fz - 1.7), 0.0, 2.4, "velvet", "pillow2")
	Furniture.sofa(k, Vector3(-11.0, 0, fz + 1.7), 180.0, 2.4, "velvet", "pillow2")
	Furniture.coffee_table(k, Vector3(-11.0, 0, fz), 90.0, 1.2, 0.6)
	Furniture.armchair(k, Vector3(-8.5, 0, fz), -90.0, "leather")
	Furniture.piano(k, Vector3(-6.4, 0, -3.8), 30.0)
	Furniture.chandelier(k, Vector3(-11.0, 0, fz), G, 3.1, 1.1, 1.0)
	Furniture.floor_lamp(k, Vector3(-14.2, 0, 1.2))
	Furniture.plant(k, Vector3(-4.6, 0, 1.4), 1.2)
	Furniture.picture(k, Vector3(-12.0, 2.3, 1.92), 180.0, 2.2, 1.4, "art2", "gold")
	# Library: shelves floor to ceiling, a desk, two leather armchairs by the shelves.
	for p in [[-12.0, 4.6], [-6.0, 3.0]]:
		Furniture.bookshelf(k, Vector3(p[0], 0, 2.3), 0.0, p[1], 3.8)
	Furniture.bookshelf(k, Vector3(-4.32, 0, 5.2), -90.0, 4.8, 3.8)
	Furniture.rug(k, Vector3(-9.5, 0, 5.2), 0.0, Vector2(4.0, 3.0), "pillow2", "rug_border")
	Furniture.desk(k, Vector3(-11.5, 0, 5.4), 90.0, 1.8)
	Furniture.armchair(k, Vector3(-7.2, 0, 4.4), 130.0, "leather")
	Furniture.armchair(k, Vector3(-7.2, 0, 6.6), 50.0, "leather")
	k.cyl(0.3, 0.3, 0.55, Vector3(-6.4, 0.275, 5.5), "walnut")
	Furniture.chandelier(k, Vector3(-9.5, 0, 5.0), G, 3.3, 0.8, 0.8)


static func _dining_kitchen(k: DetailKit) -> void:
	# Dining room: a long table for twelve, two chandeliers, a sideboard.
	Furniture.rug(k, Vector3(9.5, 0, -2.0), 0.0, Vector2(6.4, 3.6), "rug", "rug_border")
	Furniture.dining(k, Vector3(9.5, 0, -2.0), 0.0, 4.2, 1.1, "velvet")
	for x in [8.3, 10.7]:
		Furniture.chandelier(k, Vector3(x, 0, -2.0), G, 3.0, 0.9, 0.8)
	k.rbox(Vector3(2.4, 0.9, 0.5), Vector3(9.5, 0.45, 1.68), "walnut", 0.02)
	for x in [8.7, 10.3]:
		k.cyl(0.03, 0.06, 0.35, Vector3(x, 1.07, 1.68), "gold")
	Furniture.picture(k, Vector3(9.5, 2.3, 1.92), 180.0, 2.4, 1.3, "art1", "gold")
	Furniture.plant(k, Vector3(14.4, 0, 1.4), 1.2)
	Furniture.plant(k, Vector3(4.6, 0, -5.4), 1.2)
	# Kitchen: a long run under the windows, an island, a range against the east wall.
	Furniture.kitchen_run(k, Vector3(9.5, 0, 7.48), 180.0, 9.0, false, "shutter", "marble")
	Furniture.fridge(k, Vector3(14.5, 0, 3.0), -90.0)
	Furniture.island(k, Vector3(9.5, 0, 4.8), 180.0, 3.2, 4)
	for x in [8.5, 10.5]:
		Furniture.pendant(k, Vector3(x, 0, 4.8), G, 2.4, "bronze", 0.6)


# ---------------------------------------------------------------- upper floor

static func _upper(k: DetailKit) -> void:
	var y := F
	# Gallery over the hall, and the landing with the balcony door.
	Furniture.balustrade(k, Vector2(-2.3, 0.0), Vector2(2.3, 0.0), y, 1.0, "walnut")
	Furniture.balustrade(k, Vector2(-3.8, 0.0), Vector2(-3.7, 0.0), y, 1.0, "walnut")
	Furniture.sofa(k, Vector3(0, y, -2.4), 180.0, 2.0, "velvet", "pillow")
	Furniture.rug(k, Vector3(0, y, -3.4), 0.0, Vector2(3.0, 2.0), "rug", "rug_border")
	Furniture.plant(k, Vector3(-3.4, y, -5.4), 1.0)
	Furniture.plant(k, Vector3(3.4, y, -5.4), 1.0)
	Furniture.chandelier(k, Vector3(0, 0, -3.0), TOP, y + 2.6, 0.8, 0.7)
	# Master bedroom (west, garden side).
	Furniture.rug(k, Vector3(-10.0, y, -0.4), 0.0, Vector2(3.6, 3.0), "rug", "rug_border")
	Furniture.bed(k, Vector3(-10.0, y, 0.85), 180.0, 2.0, 2.2, "velvet")
	for x in [-11.4, -8.6]:
		k.rbox(Vector3(0.5, 0.55, 0.45), Vector3(x, y + 0.275, 1.65), "walnut", 0.02)
		k.cyl(0.13, 0.18, 0.25, Vector3(x, y + 0.85, 1.65), "lamp_glow", Vector3.ZERO, false, false)
		k.lamp(Vector3(x, y + 0.9, 1.65), 0.2, 3.0)
	Furniture.wardrobe(k, Vector3(-4.45, y, 0.0), -90.0, 2.2, 2.6)
	Furniture.armchair(k, Vector3(-13.6, y, -4.6), 50.0, "velvet")
	Furniture.armchair(k, Vector3(-13.6, y, -2.2), 130.0, "velvet")
	Furniture.chandelier(k, Vector3(-10.0, 0, -2.0), TOP, y + 2.5, 0.9, 0.8)
	Furniture.picture(k, Vector3(-10.0, y + 2.2, 1.92), 180.0, 2.0, 0.9, "art2", "gold")
	# Marble bathroom (west, entrance side).
	k.box(Vector3(10.9, 1.4, 0.02), Vector3(-9.5, y + 0.7, 2.07), "marble", Vector3.ZERO, false)
	Furniture.bathtub(k, Vector3(-11.0, y, 6.6), 0.0)
	Furniture.vanity(k, Vector3(-4.45, y, 5.6), -90.0, 1.8)
	Furniture.shower(k, Vector3(-14.25, y, 2.9), 90.0, 1.1)
	Furniture.toilet(k, Vector3(-14.5, y, 6.8), 90.0)
	Furniture.chandelier(k, Vector3(-9.5, 0, 5.0), TOP, y + 2.7, 0.6, 0.6)
	# Guest bedroom (east, garden side).
	Furniture.rug(k, Vector3(10.0, y, -0.4), 0.0, Vector2(3.4, 2.8), "pillow2", "rug_border")
	Furniture.bed(k, Vector3(10.0, y, 0.85), 180.0, 1.8, 2.1, "blanket")
	Furniture.wardrobe(k, Vector3(4.45, y, -0.5), 90.0, 2.0, 2.4)
	Furniture.armchair(k, Vector3(13.6, y, -4.6), -50.0, "pillow2")
	Furniture.chandelier(k, Vector3(10.0, 0, -2.0), TOP, y + 2.6, 0.7, 0.7)
	# Study (east, entrance side).
	Furniture.bookshelf(k, Vector3(10.0, y, 2.3), 0.0, 5.0, 3.0)
	Furniture.desk(k, Vector3(10.0, y, 5.6), 180.0, 1.8)
	Furniture.armchair(k, Vector3(6.0, y, 6.4), 60.0, "leather")
	Furniture.rug(k, Vector3(9.5, y, 5.2), 0.0, Vector2(3.6, 2.6), "rug", "rug_border")
	Furniture.chandelier(k, Vector3(9.5, 0, 5.0), TOP, y + 2.7, 0.6, 0.6)
	Furniture.plant(k, Vector3(14.4, y, 7.4), 1.0)


# ---------------------------------------------------------------- outside

static func _garden(k: DetailKit) -> void:
	var lo := CENTER.z - ROOM.z / 2  # -58
	var hi := CENTER.z + ROOM.z / 2  # 38
	var hx := ROOM.x / 2
	k.box(Vector3(ROOM.x * 4, 0.1, ROOM.z * 4), Vector3(0, -0.06, 0), "grass", Vector3.ZERO, false)
	# Stone terrace along the garden front, a balustrade with a gap to the garden.
	k.box(Vector3(31.0, 0.04, 8.0), Vector3(0, 0.02, -10.0), "limestone", Vector3.ZERO, false)
	Furniture.balustrade(k, Vector2(-15.5, -14.0), Vector2(-2.5, -14.0))
	Furniture.balustrade(k, Vector2(2.5, -14.0), Vector2(15.5, -14.0))
	Furniture.balustrade(k, Vector2(-15.5, -6.3), Vector2(-15.5, -14.0))
	Furniture.balustrade(k, Vector2(15.5, -6.3), Vector2(15.5, -14.0))
	for x in [-2.5, 2.5]:
		k.rbox(Vector3(0.5, 1.2, 0.5), Vector3(x, 0.6, -14.0), "limestone", 0.02)
		k.cyl(0.18, 0.12, 0.4, Vector3(x, 1.4, -14.0), "bronze")
	Furniture.dining(k, Vector3(-9.5, 0, -10.2), 0.0, 2.4, 1.0, "canvas")
	Furniture.umbrella(k, Vector3(-9.5, 0, -10.2))
	Furniture.bench(k, Vector3(9.5, 0, -13.2), 0.0)
	for x in [-5.0, 5.0, -14.6, 14.6]:
		Furniture.topiary(k, Vector3(x, 0, -7.0), 1.4, true)
	# The axis: gravel from the terrace to the temple.
	k.box(Vector3(3.0, 0.02, 37.0), Vector3(0, 0.012, -32.5), "gravel", Vector3.ZERO, false)
	k.box(Vector3(36.0, 0.02, 2.4), Vector3(0, 0.013, -26.0), "gravel", Vector3.ZERO, false)
	# Fountain at the cross: a round basin, a two-tier bowl.
	var fc := Vector3(0, 0, -26.0)
	k.cyl(3.0, 3.1, 0.5, fc + Vector3(0, 0.25, 0), "limestone")
	k.cyl(2.8, 2.8, 0.02, fc + Vector3(0, 0.45, 0), "water", Vector3.ZERO, false)
	k.cyl(0.3, 0.4, 1.4, fc + Vector3(0, 0.9, 0), "limestone")
	k.cyl(1.2, 0.5, 0.35, fc + Vector3(0, 1.7, 0), "limestone")
	k.cyl(0.15, 0.2, 0.9, fc + Vector3(0, 2.2, 0), "limestone")
	k.cyl(0.6, 0.25, 0.2, fc + Vector3(0, 2.7, 0), "limestone")
	# Reflecting pool.
	var pc := Vector3(0, 0, -39.0)
	k.box(Vector3(7.2, 0.4, 13.2), pc + Vector3(0, 0.2, 0), "limestone")
	k.box(Vector3(6.6, 0.02, 12.6), pc + Vector3(0, 0.41, 0), "water", Vector3.ZERO, false)
	# Four box parterres: low hedges round lawn squares, cones at the corners, an urn.
	for sx in [-1.0, 1.0]:
		for z in [-19.5, -32.5]:
			var c := Vector2(sx * 10.5, z)
			var r := 4.0
			Furniture.hedge(k, c + Vector2(-r, -r), c + Vector2(r, -r), 0.6, 0.45)
			Furniture.hedge(k, c + Vector2(-r, r), c + Vector2(r, r), 0.6, 0.45)
			Furniture.hedge(k, c + Vector2(-r, -r + 0.45), c + Vector2(-r, r - 0.45), 0.6, 0.45)
			Furniture.hedge(k, c + Vector2(r, -r + 0.45), c + Vector2(r, r - 0.45), 0.6, 0.45)
			Furniture.hedge(k, c + Vector2(-2.2, 0), c + Vector2(2.2, 0), 0.45, 0.35)
			Furniture.hedge(k, c + Vector2(0, -2.2), c + Vector2(0, 2.2), 0.45, 0.35)
			for dx in [-r, r]:
				for dz in [-r, r]:
					k.cyl(0.02, 0.45, 1.6, Vector3(c.x + dx, 0.8, c.y + dz), "hedge")
			k.rbox(Vector3(0.6, 0.9, 0.6), Vector3(c.x, 0.45, c.y), "limestone", 0.02)
			k.cyl(0.35, 0.2, 0.5, Vector3(c.x, 1.15, c.y), "bronze")
			k.dynamic_gi(k.ball(0.3, Vector3(c.x, 1.45, c.y), "foliage", Vector3(1, 0.6, 1)))
	# Statues along the axis.
	for z in [-16.5, -36.0, -44.0]:
		for x in [-4.8, 4.8]:
			Furniture.statue(k, Vector3(x, 0, z))
	# The temple at the end: a ring of columns under a dome.
	var tc := Vector3(0, 0, -50.5)
	k.cyl(4.2, 4.4, 0.3, tc + Vector3(0, 0.15, 0), "limestone")
	k.cyl(3.8, 4.0, 0.3, tc + Vector3(0, 0.45, 0), "limestone")
	for i in 8:
		var a := i * TAU / 8.0
		Furniture.column(k, tc + Vector3(cos(a) * 3.2, 0.6, sin(a) * 3.2), 4.2, 0.25)
	k.cyl(3.7, 3.7, 0.6, tc + Vector3(0, 5.1, 0), "limestone")
	k.ball(3.5, tc + Vector3(0, 5.4, 0), "roof_copper", Vector3(1, 0.65, 1), Vector3.ZERO, true)
	k.ball(0.25, tc + Vector3(0, 7.8, 0), "gold")
	Furniture.statue(k, tc + Vector3(0, 0.6, 0))
	# Linden avenues either side, big old trees, the boundary hedge with a gate.
	for sx in [-1.0, 1.0]:
		for i in 9:
			Furniture.tree(k, Vector3(sx * 20.0, 0, -14.0 - i * 4.6), 9.0, 3.2, 2.8)
		Furniture.hedge(k, Vector2(sx * 17.0, -14.0), Vector2(sx * 17.0, -54.0), 1.4, 0.7)
	for p in [Vector3(-34, 0, -20), Vector3(34, 0, -30), Vector3(-36, 0, -46), Vector3(36, 0, -8),
			Vector3(-32, 0, 10), Vector3(30, 0, 24), Vector3(-30, 0, 28), Vector3(38, 0, 6)]:
		Furniture.tree(k, p, k.rng.randf_range(10.0, 13.0), k.rng.randf_range(5.5, 7.0), 2.5)
	Furniture.hedge(k, Vector2(-hx + 2, lo + 2), Vector2(hx - 2, lo + 2), 2.6)
	Furniture.hedge(k, Vector2(-hx + 2, hi - 2), Vector2(-3.5, hi - 2), 2.6)
	Furniture.hedge(k, Vector2(3.5, hi - 2), Vector2(hx - 2, hi - 2), 2.6)
	Furniture.hedge(k, Vector2(-hx + 2, lo + 2), Vector2(-hx + 2, hi - 2), 2.6)
	Furniture.hedge(k, Vector2(hx - 2, lo + 2), Vector2(hx - 2, hi - 2), 2.6)
	# Woods beyond.
	for i in 18:
		var a := i * TAU / 18.0
		var t := k.ball(13.0 + k.rng.randf() * 8.0, Vector3(cos(a) * 80.0, -5.0, -10.0 + sin(a) * 80.0), "foliage", Vector3(1.5, 1.1, 1.5))
		if t:
			t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func _forecourt(k: DetailKit) -> void:
	var hi := CENTER.z + ROOM.z / 2 - 2.0  # the hedge line
	# Portico: four columns two storeys high, an entablature and a pediment.
	k.box(Vector3(9.0, 0.15, 3.6), Vector3(0, 0.075, 9.8), "limestone")
	for x in [-3.3, -1.1, 1.1, 3.3]:
		Furniture.column(k, Vector3(x, 0.15, 10.6), TOP - 0.65, 0.32)
	k.box(Vector3(8.6, 0.6, 3.2), Vector3(0, TOP - 0.2, 9.6), "limestone")
	k.prism(Vector3(8.8, 1.7, 3.3), Vector3(0, TOP + 0.95, 9.6), "limestone", Vector3.ZERO, true)
	k.prism(Vector3(9.2, 1.85, 3.0), Vector3(0, TOP + 1.0, 9.5), "slate")
	k.box(Vector3(8.6, 0.04, 2.8), Vector3(0, TOP - 0.52, 9.6), "paint_white", Vector3.ZERO, false)
	Furniture.chandelier(k, Vector3(0, 0, 9.6), TOP - 0.5, 5.2, 0.8, 0.6)
	# Front door leaves standing open, a fanlight above.
	for side in [-1.0, 1.0]:
		k.box(Vector3(0.06, 3.3, 0.9), Vector3(side * 0.93, 1.7, 7.7), "shutter", Vector3.ZERO, true)
	for x in [-4.6, 4.6]:
		Furniture.topiary(k, Vector3(x, 0, 11.0), 1.8)
	# Gravel forecourt with a round lawn, a fountain and a statue in the middle.
	k.box(Vector3(20.0, 0.02, 6.0), Vector3(0, 0.011, 13.0), "gravel", Vector3.ZERO, false)
	k.cyl(9.0, 9.0, 0.02, Vector3(0, 0.012, 21.0), "gravel", Vector3.ZERO, false)
	k.cyl(5.5, 5.5, 0.03, Vector3(0, 0.02, 21.0), "grass", Vector3.ZERO, false)
	k.cyl(2.2, 2.3, 0.5, Vector3(0, 0.25, 21.0), "limestone")
	k.cyl(2.0, 2.0, 0.02, Vector3(0, 0.45, 21.0), "water", Vector3.ZERO, false)
	Furniture.statue(k, Vector3(0, 0.5, 21.0), "bronze")
	k.box(Vector3(5.0, 0.02, hi - 29.0), Vector3(0, 0.011, (hi + 29.0) / 2), "gravel", Vector3.ZERO, false)
	Furniture.car(k, Vector3(6.5, 0, 15.5), 75.0, "shutter")
	# Lime trees round the circle, the gate piers with bronze urns.
	for i in 8:
		var a := (i + 0.5) * TAU / 8.0
		if absf(cos(a)) < 0.3 and sin(a) > 0:
			continue
		Furniture.tree(k, Vector3(cos(a) * 12.5, 0, 21.0 + sin(a) * 12.5), 8.5, 3.5, 2.6)
	for x in [-3.5, 3.5]:
		k.box(Vector3(1.0, 3.0, 1.0), Vector3(x, 1.5, hi), "limestone")
		k.cyl(0.35, 0.22, 0.6, Vector3(x, 3.3, hi), "bronze")
		k.ball(0.18, Vector3(x, 3.75, hi), "bronze")
	for x in [-9.0, 9.0]:
		Furniture.street_lamp(k, Vector3(x, 0, 12.5), 3.2)
