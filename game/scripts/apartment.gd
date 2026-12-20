class_name Apartment
extends RefCounted
## A furnished flat, 12 x 10 m, 2.6 m ceilings. The living room from before (sofa, TV,
## dining table, bookshelf) sits at the front left and opens wide into the kitchen on the
## right; behind them along the back, a bedroom, a bathroom and an office, each through
## its own door. You start in the living room, facing the TV.
##
## Plan (x right, z towards the back; the start is at 0, 0):
##   x -3..3, z -2.5..2.5  living room      x 3..9, z -2.5..2.5  kitchen
##   x -3..2, z 2.5..7.5   bedroom          x 2..4.8              bathroom
##   x 4.8..9, z 2.5..7.5  office
## Outer walls are the simulator's room shell; inner walls are solid boxes.

const MIN := Vector2(-3.0, -2.5)
const MAX := Vector2(9.0, 7.5)
const H := 2.6
const ROOM := Vector3(12.0, 2.6, 10.0)
const CENTER := Vector3(3.0, 0.0, 2.5)


static func build(k: DetailKit) -> void:
	k.models = true  # CC0 furniture models where built (tools/models)
	_shell(k)
	_living(k)
	_kitchen(k)
	_bedroom(k)
	_bathroom(k)
	_office(k)
	_outside(k)
	k.sun(Vector3(6, 9, -14), Vector3(1.5, 0, 0.5), 2.2)
	k.environment(0.3)
	if k.reflection_probe:
		k.reflection_probe.size = ROOM
		k.reflection_probe.position = CENTER + Vector3(0, H / 2, 0)


static func _shell(k: DetailKit) -> void:
	var c := CENTER
	k.box(Vector3(ROOM.x, 0.1, ROOM.z), c + Vector3(0, -0.05, 0), "floor", Vector3.ZERO, false)
	k.box(Vector3(ROOM.x, 0.1, ROOM.z), c + Vector3(0, H + 0.05, 0), "ceiling", Vector3.ZERO, false)
	# Outer walls (drawn only: the shell collides). Windows have glass.
	var t := 0.1
	k.wall(Vector2(MIN.x, MIN.y - t / 2), Vector2(MAX.x, MIN.y - t / 2), H, "wall",
		[[0.25, 1.05, 0.0, 2.1], [4.0, 5.3, 0.8, 2.15]], false, t)  # front: entrance, living window
	k.wall(Vector2(MAX.x + t / 2, MIN.y), Vector2(MAX.x + t / 2, MAX.y), H, "wall",
		[[1.3, 3.7, 0.95, 2.15], [6.5, 8.5, 0.8, 2.15]], false, t)  # right: kitchen, office
	k.wall(Vector2(MAX.x, MAX.y + t / 2), Vector2(MIN.x, MAX.y + t / 2), H, "wall",
		[[1.2, 3.2, 0.8, 2.15], [5.1, 6.1, 1.4, 2.1]], false, t)  # back: office, bathroom
	k.wall(Vector2(MIN.x - t / 2, MAX.y), Vector2(MIN.x - t / 2, MIN.y), H, "wall_accent",
		[[1.0, 3.0, 0.8, 2.15]], false, t)  # left: bedroom
	# The entrance door (closed).
	k.rbox(Vector3(0.78, 2.08, 0.04), Vector3(-2.35, 1.04, -2.48), "lacquer_dark", 0.01, Vector3.ZERO, false)
	k.rbox(Vector3(0.03, 0.2, 0.06), Vector3(-2.05, 1.0, -2.44), "gold", 0.01, Vector3.ZERO, false)
	# Inner walls: living | kitchen (a wide opening), front rooms | back rooms (three doors),
	# bedroom | bathroom | office.
	k.wall(Vector2(3, MIN.y), Vector2(3, 2.5), H, "wall", [[0.9, 4.0, 0.0, 2.25]])
	k.wall(Vector2(MIN.x, 2.5), Vector2(MAX.x, 2.5), H, "wall", [[0.2, 1.2, 0.0, 2.1], [6.2, 7.2, 0.0, 2.1], [10.5, 11.5, 0.0, 2.1]])
	k.wall(Vector2(2, 2.5), Vector2(2, MAX.y), H, "wall")
	k.wall(Vector2(4.8, 2.5), Vector2(4.8, MAX.y), H, "wall")
	# Door leaves standing open against the walls, and door frames.
	for d in [[-2.8, -1.8], [3.2, 4.2], [7.5, 8.5]]:
		for x in d:
			k.rbox(Vector3(0.06, 2.12, 0.16), Vector3(x, 1.06, 2.5), "trim", 0.008, Vector3.ZERO, false)
		k.rbox(Vector3(1.06, 0.06, 0.16), Vector3((d[0] + d[1]) / 2, 2.13, 2.5), "trim", 0.008, Vector3.ZERO, false)
		k.rbox(Vector3(0.04, 2.04, 0.96), Vector3(d[1] - 0.05, 1.02, 3.05), "lacquer", 0.01)
	# Skirting boards round each room.
	for seg in [[Vector2(MIN.x, MIN.y), Vector2(MAX.x, MIN.y)], [Vector2(MIN.x, MAX.y), Vector2(MAX.x, MAX.y)],
			[Vector2(MIN.x, MIN.y), Vector2(MIN.x, MAX.y)], [Vector2(MAX.x, MIN.y), Vector2(MAX.x, MAX.y)]]:
		var a: Vector2 = seg[0]
		var b: Vector2 = seg[1]
		var mid := (a + b) / 2
		var len := (b - a).length()
		var along_x := absf(b.x - a.x) > 0.1
		k.box(Vector3(len if along_x else 0.015, 0.08, 0.015 if along_x else len),
			Vector3(mid.x + (0.0 if along_x else signf(CENTER.x - mid.x) * 0.008), 0.04,
				mid.y + (signf(CENTER.z - mid.y) * 0.008 if along_x else 0.0)), "trim", Vector3.ZERO, false)


static func _living(k: DetailKit) -> void:
	LivingRoom._sofa_corner(k)
	LivingRoom._tv(k)
	LivingRoom._dining(k)
	LivingRoom._bookshelf(k)
	Furniture.floor_lamp(k, Vector3(2.45, 0, 2.1))
	Furniture.plant(k, Vector3(2.55, 0, -2.05))
	k.lamp(Vector3(-1.7, 1.8, -1.0), 0.9, 3.5)  # the pendant over the dining table
	k.cyl(0.18, 0.2, 0.05, Vector3(0, H - 0.025, 0.5), "ceramic")
	k.lamp(Vector3(0, H - 0.15, 0.5), 0.35, 6.0)
	Furniture.picture(k, Vector3(0, 1.65, 2.44), 180.0, 1.1, 0.7, "art2")
	for i in 3:
		Furniture.picture(k, Vector3(-2.94, 1.5 + (i % 2) * 0.15, -0.9 + i * 0.45), 90.0, 0.32, 0.4, ["art3", "art1", "art2"][i])


static func _kitchen(k: DetailKit) -> void:
	k.box(Vector3(6.0, 0.012, 5.0), Vector3(6, 0.006, 0), "tile_floor", Vector3.ZERO, false)
	Furniture.kitchen_run(k, Vector3(5.8, 0, -2.18), 0.0, 4.2)
	Furniture.fridge(k, Vector3(8.55, 0, -2.18), 0.0)
	Furniture.kitchen_run(k, Vector3(8.68, 0, 0.0), -90.0, 1.8, false)  # under the window
	Furniture.island(k, Vector3(5.6, 0, -0.4), 0.0, 2.2)
	for x in [5.0, 6.2]:
		Furniture.pendant(k, Vector3(x, 0, -0.4), H, 1.75, "gold", 0.5)
	Furniture.plant(k, Vector3(8.5, 0, 2.0), 0.8)


static func _bedroom(k: DetailKit) -> void:
	Furniture.rug(k, Vector3(-0.5, 0, 5.6), 0.0, Vector2(2.8, 2.2), "pillow2", "rug_border")
	Furniture.bed(k, Vector3(-0.5, 0, 6.4), 180.0)
	Furniture.wardrobe(k, Vector3(1.64, 0, 4.0), -90.0, 2.0)
	Furniture.armchair(k, Vector3(-0.6, 0, 3.3), 0.0)
	Furniture.floor_lamp(k, Vector3(-2.65, 0, 4.0))
	Furniture.picture(k, Vector3(-0.5, 1.6, 7.44), 180.0, 1.4, 0.6, "art3")
	k.cyl(0.18, 0.2, 0.05, Vector3(-0.5, H - 0.025, 5.0), "ceramic")
	k.lamp(Vector3(-0.5, H - 0.15, 5.0), 0.3, 5.0)


static func _bathroom(k: DetailKit) -> void:
	k.box(Vector3(2.8, 0.012, 5.0), Vector3(3.4, 0.006, 5.0), "tile_floor", Vector3.ZERO, false)
	# Tiles on the walls up to 1.4 m.
	k.box(Vector3(0.01, 1.4, 4.9), Vector3(2.065, 0.7, 5.0), "tile", Vector3.ZERO, false)
	k.box(Vector3(0.01, 1.4, 4.9), Vector3(4.735, 0.7, 5.0), "tile", Vector3.ZERO, false)
	k.box(Vector3(2.6, 1.4, 0.01), Vector3(3.4, 0.7, 7.44), "tile", Vector3.ZERO, false)
	Furniture.bathtub(k, Vector3(3.4, 0, 7.0), 180.0)
	Furniture.shower(k, Vector3(2.56, 0, 3.55), 90.0)
	Furniture.toilet(k, Vector3(2.3, 0, 4.9), 90.0)
	Furniture.vanity(k, Vector3(4.5, 0, 5.2), -90.0)
	k.cyl(0.15, 0.15, 0.04, Vector3(3.4, H - 0.02, 5.0), "ceramic")
	k.lamp(Vector3(3.4, H - 0.15, 5.0), 0.3, 4.0, Color(1.0, 0.92, 0.82))


static func _office(k: DetailKit) -> void:
	Furniture.rug(k, Vector3(7.0, 0, 5.4), 0.0, Vector2(2.6, 2.0), "rug", "rug_border")
	Furniture.desk(k, Vector3(7.0, 0, 6.95), 180.0)
	Furniture.bookshelf(k, Vector3(4.98, 0, 4.4), 90.0, 1.8, 2.2)
	Furniture.bookshelf(k, Vector3(4.98, 0, 6.4), 90.0, 1.4, 2.2)
	Furniture.armchair(k, Vector3(6.2, 0, 3.4), 20.0, "leather")
	Furniture.floor_lamp(k, Vector3(5.6, 0, 3.0))
	Furniture.plant(k, Vector3(8.5, 0, 7.0), 0.9)
	k.cyl(0.18, 0.2, 0.05, Vector3(6.9, H - 0.025, 5.0), "ceramic")
	k.lamp(Vector3(6.9, H - 0.15, 5.0), 0.3, 5.0)


## Outside the windows: sky, trees and the houses across the street.
static func _outside(k: DetailKit) -> void:
	for s in [[Vector3(0.1, 14, 40), Vector3(MAX.x + 14, 3, 2.5)], [Vector3(0.1, 14, 40), Vector3(MIN.x - 14, 3, 2.5)],
			[Vector3(44, 14, 0.1), Vector3(3, 3, MIN.y - 14)], [Vector3(44, 14, 0.1), Vector3(3, 3, MAX.y + 14)]]:
		var sky := k.box(s[0], s[1], "sky", Vector3.ZERO, false)
		if sky:
			sky.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in 10:
		var side := i % 4
		var along := -6.0 + (i / 4) * 7.0 + k.rng.randf() * 3.0
		var p: Vector3
		match side:
			0: p = Vector3(MAX.x + 9, -1.0, along)
			1: p = Vector3(MIN.x - 9, -1.0, along + 4)
			2: p = Vector3(along + 2, -1.0, MIN.y - 9)
			_: p = Vector3(along + 4, -1.0, MAX.y + 9)
		var t := k.ball(1.8 + k.rng.randf(), p, "foliage")
		if t:
			t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
