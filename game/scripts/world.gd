class_name World
extends RefCounted
## Maps. Each map is data: a room (floor, walls, ceiling; outdoors an invisible boundary
## and a sky), a list of boxes and its lights. The same boxes are drawn and handed to the simulator for collisions, and the
## room's ceiling and walls become aero surfaces (ceiling and wall effect), so what you see
## is what you hit.
##
## Godot axes: x right, y up, -z forward. The drone spawns at the origin, facing -z.

const MAPS := ["hall", "apartment", "warehouse", "park", "race_track", "villa", "penthouse"]
const TITLES := {"hall": "Sports hall", "apartment": "Apartment", "living_room": "Living room",
	"warehouse": "Warehouse", "park": "Park", "race_track": "Race track", "villa": "Villa",
	"penthouse": "Penthouse"}
const WALL := 1.0  # collision thickness of floor, walls and ceiling, outside the room


## The map definition: {room: Vector3, boxes: [[size, Transform3D, material, solid]],
## lights: [[kind, position, energy, range]], ambient: float, pad: bool, floor, wall, ceiling,
## outdoor: bool (sky, no walls or ceiling drawn), gates: [[Transform3D, width, height]]
## (a timed lap: fly through them in order, along -z of each)}.
static func get_map(map_name: String) -> Dictionary:
	match map_name:
		"living_room":
			return _living_room()
		"apartment":
			return _detailed("apartment")
		"villa":
			return _detailed("villa")
		"penthouse":
			return _detailed("penthouse")
		"warehouse":
			return _warehouse()
		"park":
			return _detailed("park")
		"park_classic":
			return _park()
		"race_track":
			return _race_track()
		_:
			return _hall()


static func title(map_name: String) -> String:
	return TITLES.get(map_name, map_name)


# ---------------------------------------------------------------- maps

static func _at(pos: Vector3, yaw_deg: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(yaw_deg)), pos)


static func _hall() -> Dictionary:
	var boxes: Array = []
	# Gates: 1.2 m wide, 1 m tall openings in a loop. Two posts, top bar, bottom bar.
	var gates := [
		[Vector3(0, 0, -5), 0.0], [Vector3(7, 0, -3), 60.0], [Vector3(8, 0, 4), 120.0],
		[Vector3(0, 0, 5), 180.0], [Vector3(-8, 0, 4), 240.0], [Vector3(-7, 0, -3), 300.0],
	]
	for g in gates:
		var gx := _at(g[0], g[1])
		boxes.append([Vector3(0.08, 1.6, 0.08), gx * _at(Vector3(-0.64, 0.8, 0)), "gate", true])
		boxes.append([Vector3(0.08, 1.6, 0.08), gx * _at(Vector3(0.64, 0.8, 0)), "gate", true])
		boxes.append([Vector3(1.36, 0.08, 0.08), gx * _at(Vector3(0, 1.6, 0)), "gate", true])
		boxes.append([Vector3(1.36, 0.08, 0.08), gx * _at(Vector3(0, 0.6, 0)), "gate", true])
	for b in [Vector3(3, 0.5, 1), Vector3(-3, 0.5, -1.5), Vector3(-2, 0.5, 2.5)]:
		boxes.append([Vector3.ONE, _at(b), "block", true])
	return {
		"room": Vector3(24.0, 6.0, 16.0), "boxes": boxes, "pad": true,
		"floor": "hall_floor", "wall": "hall_wall", "ceiling": "hall_wall",
		"lights": [["sun", Vector3(-60, 30, 0), 0.8, 0.0],
			["omni", Vector3(-6, 5.5, 0), 1.2, 14.0], ["omni", Vector3(6, 5.5, 0), 1.2, 14.0]],
		"ambient": 0.6,
	}


## The living room is drawn in detail (LivingRoom, through a DetailKit); its collision
## boxes are the bounding boxes of the furniture it draws.
static func _living_room() -> Dictionary:
	var k := DetailKit.new()
	LivingRoom.build(k)
	return {
		"room": LivingRoom.ROOM, "boxes": k.boxes, "pad": false, "detail": "living_room",
		"floor": "parquet", "wall": "plaster", "ceiling": "white", "lights": [], "ambient": 0.3,
	}


## A detailed map: its layout script draws it and lists its collision boxes.
## room: the simulator's shell (walls, ceiling; outdoors only the boundary), centred on
## `center`; the start is at the origin.
static func _detailed(name: String) -> Dictionary:
	var k := DetailKit.new()
	detail_script(name).build(k)
	var c := detail_script(name).get_script_constant_map()
	return {
		"room": c.ROOM, "center": c.get("CENTER", Vector3.ZERO), "boxes": k.boxes,
		"pad": false, "detail": name, "outdoor": c.get("OUTDOOR", false), "indoor": c.get("INDOOR", []),
		"spawn": c.get("SPAWN", Vector3.ZERO), "spawn_yaw": c.get("SPAWN_YAW", 0.0),
		"floor": "grass", "wall": "fence", "ceiling": "fence", "lights": [], "ambient": 0.5,
	}


static func detail_script(name: String) -> GDScript:
	match name:
		"apartment":
			return Apartment
		"park":
			return ParkMap
		"villa":
			return Villa
		"penthouse":
			return Penthouse
	return LivingRoom


static func _warehouse() -> Dictionary:
	var b: Array = []
	var hx := 7.0
	var hz := 11.0
	# Concrete pillars.
	for x in [-3.5, 3.5]:
		for z in [-7.0, 0.0, 7.0]:
			b.append([Vector3(0.4, 5.0, 0.4), _at(Vector3(x, 2.5, z)), "concrete", true])
	# Pallet racks along both side walls: uprights, two shelf levels, loads.
	for side in [-1.0, 1.0]:
		var x: float = side * (hx - 0.6)
		for i in 9:
			var z := -9.0 + i * 2.25
			for dx in [-0.45, 0.45]:
				b.append([Vector3(0.08, 3.4, 0.08), _at(Vector3(x + dx, 1.7, z)), "rack", true])
		for y in [1.4, 2.9]:
			b.append([Vector3(1.0, 0.06, 18.1), _at(Vector3(x, y, 0)), "rack", true])
		for i in 8:
			var z := -7.9 + i * 2.25
			if (i + int(side)) % 3 != 0:
				b.append([Vector3(0.9, 0.9, 1.0), _at(Vector3(x, 0.45, z)), "crate", true])
			if (i * 2 + int(side)) % 3 != 1:
				b.append([Vector3(0.9, 0.8, 1.0), _at(Vector3(x, 1.83, z)), "crate", true])
	# A parked van and stacks of pallets.
	b.append([Vector3(1.9, 1.0, 4.6), _at(Vector3(0.5, 0.7, -8.0)), "van", true])
	b.append([Vector3(1.9, 0.8, 3.0), _at(Vector3(0.5, 1.6, -8.6)), "van", true])
	for s in [[Vector3(-1.5, 0, 4.0), 6], [Vector3(1.8, 0, 6.5), 3], [Vector3(-0.8, 0, -3.5), 2]]:
		for k in s[1]:
			b.append([Vector3(1.2, 0.14, 1.0), _at(s[0] + Vector3(0, 0.07 + 0.15 * k, 0)), "pallet", true])
	# Two gates hanging from the roof beams, and the beams themselves.
	for z in [-5.0, 5.0]:
		b.append([Vector3(2 * hx, 0.3, 0.2), _at(Vector3(0, 4.6, z)), "rack", true])
		b.append([Vector3(0.05, 1.4, 0.05), _at(Vector3(-0.75, 3.75, z)), "dark", true])
		b.append([Vector3(0.05, 1.4, 0.05), _at(Vector3(0.75, 3.75, z)), "dark", true])
		b.append([Vector3(1.6, 0.1, 0.1), _at(Vector3(0, 3.0, z)), "gate", true])
	return {
		"room": Vector3(2 * hx, 5.0, 2 * hz), "boxes": b, "pad": false,
		"floor": "concrete_floor", "wall": "block_wall", "ceiling": "dark",
		"lights": [["omni", Vector3(-3, 4.6, -6), 1.1, 11.0], ["omni", Vector3(3, 4.6, -6), 1.1, 11.0],
			["omni", Vector3(-3, 4.6, 6), 1.1, 11.0], ["omni", Vector3(3, 4.6, 6), 1.1, 11.0]],
		"ambient": 0.35,
	}


## A tree: trunk and a crown of three blocks; `low` is the height of the lowest leaves.
static func _tree(b: Array, at: Vector3, height: float, crown: float, low: float) -> void:
	b.append([Vector3(0.35, low + 0.4, 0.35), _at(at + Vector3(0, (low + 0.4) / 2, 0)), "bark", true])
	var top := height - low
	b.append([Vector3(crown, top * 0.55, crown), _at(at + Vector3(0, low + top * 0.275, 0), 15.0), "leaves", true])
	b.append([Vector3(crown * 0.75, top * 0.35, crown * 0.75), _at(at + Vector3(0, low + top * 0.7, 0), 50.0), "leaves_light", true])
	b.append([Vector3(crown * 0.45, top * 0.2, crown * 0.45), _at(at + Vector3(0, low + top * 0.9, 0), 30.0), "leaves", true])


## A bench along x, facing +z.
static func _bench(b: Array, at: Vector3, yaw: float) -> void:
	var x := _at(at, yaw)
	b.append([Vector3(1.6, 0.06, 0.4), x * _at(Vector3(0, 0.45, 0)), "bench", true])
	b.append([Vector3(1.6, 0.35, 0.05), x * _at(Vector3(0, 0.7, -0.2)), "bench", true])
	for lx in [-0.7, 0.7]:
		b.append([Vector3(0.06, 0.45, 0.4), x * _at(Vector3(lx, 0.225, 0)), "metal", true])


## A medium city park, about 90 x 70 m: paths, trees with gaps between their crowns, a
## pavilion, a playground frame, a footbridge over a stream, a hedge with an opening, a
## low wall with a window, a football goal and lamp posts.
static func _park() -> Dictionary:
	var b: Array = []
	# Paths and a stream (visual only).
	b.append([Vector3(3.0, 0.02, 64.0), _at(Vector3(0, 0.01, -2)), "path", false])
	b.append([Vector3(80.0, 0.02, 3.0), _at(Vector3(0, 0.01, -14)), "path", false])
	b.append([Vector3(3.0, 0.02, 40.0), _at(Vector3(-22, 0.012, -2), 35.0), "path", false])
	b.append([Vector3(86.0, 0.03, 4.0), _at(Vector3(0, 0.015, 14)), "water", false])
	# Footbridge over the stream: deck, rails, and the gap under it (0.9 m).
	b.append([Vector3(3.2, 0.12, 6.0), _at(Vector3(0, 0.96, 14)), "wood", true])
	for x in [-1.55, 1.55]:
		b.append([Vector3(0.08, 0.9, 6.0), _at(Vector3(x, 1.47, 14)), "metal", true])
	for z in [11.2, 16.8]:
		for x in [-1.5, 1.5]:
			b.append([Vector3(0.25, 0.9, 0.25), _at(Vector3(x, 0.45, z)), "stone", true])
	# Rows of trees along the main path, crowns 1.5-2.5 m apart.
	for i in 7:
		var z := -30.0 + i * 8.0
		if absf(z - 14.0) < 3.0:
			continue
		_tree(b, Vector3(-4.5, 0, z), 9.0 + (i % 3), 4.5, 2.6 + (i % 2) * 0.6)
		_tree(b, Vector3(4.5, 0, z + 4.0), 8.5 + ((i + 1) % 3), 4.2, 2.4 + ((i + 1) % 2) * 0.7)
	# A small wood: trees close together, gaps to thread.
	for t in [[Vector3(-28, 0, -26), 11.0], [Vector3(-23, 0, -29), 9.5], [Vector3(-31, 0, -20), 10.0],
			[Vector3(-25, 0, -22), 8.0], [Vector3(-20, 0, -24), 10.5], [Vector3(-33, 0, -28), 9.0],
			[Vector3(-27, 0, -16), 9.0], [Vector3(-18, 0, -30), 8.5]]:
		_tree(b, t[0], t[1], 3.6, 2.2)
	# Single big trees on the lawns.
	for t in [[Vector3(18, 0, -26), 12.0, 6.5], [Vector3(30, 0, 2), 11.0, 6.0], [Vector3(-34, 0, 4), 10.0, 5.5],
			[Vector3(14, 0, 26), 9.0, 5.0], [Vector3(-16, 0, 26), 9.5, 5.0]]:
		_tree(b, t[0], t[1], t[2], 3.0)
	# Pavilion: eight posts, a roof ring and a cap; fly in one side and out the other.
	var pv := Vector3(18, 0, -6)
	for k in 8:
		var a := k * PI / 4.0
		b.append([Vector3(0.2, 2.6, 0.2), _at(pv + Vector3(cos(a) * 3.0, 1.3, sin(a) * 3.0)), "white_paint", true])
	b.append([Vector3(7.0, 0.3, 7.0), _at(pv + Vector3(0, 2.75, 0), 22.5), "roof", true])
	b.append([Vector3(4.5, 0.6, 4.5), _at(pv + Vector3(0, 3.2, 0), 22.5), "roof", true])
	b.append([Vector3(6.6, 0.15, 6.6), _at(pv + Vector3(0, 0.075, 0), 22.5), "stone", true])
	# Playground climbing frame: a grid of posts and bars, 1.2 m cells.
	var pg := Vector3(-16, 0, 4)
	for ix in 4:
		for iz in 3:
			b.append([Vector3(0.1, 3.0, 0.1), _at(pg + Vector3(ix * 1.2, 1.5, iz * 1.2)), "play_red", true])
	for y in [1.1, 2.3, 3.0]:
		for iz in 3:
			b.append([Vector3(3.7, 0.08, 0.08), _at(pg + Vector3(1.8, y, iz * 1.2)), "play_blue", true])
		for ix in 4:
			if y != 1.1:
				b.append([Vector3(0.08, 0.08, 2.5), _at(pg + Vector3(ix * 1.2, y, 1.2)), "play_blue", true])
	# Swing frame next to it.
	for x in [-1.6, 1.6]:
		b.append([Vector3(0.1, 2.5, 0.1), _at(pg + Vector3(x - 4.0, 1.25, 1.2)), "play_red", true])
	b.append([Vector3(3.4, 0.1, 0.1), _at(pg + Vector3(-4.0, 2.5, 1.2)), "play_red", true])
	# Hedge with a 1.4 m opening, and a low brick wall with a window.
	b.append([Vector3(10.0, 1.6, 1.0), _at(Vector3(-27.7, 0.8, -8)), "hedge", true])
	b.append([Vector3(10.0, 1.6, 1.0), _at(Vector3(-16.3, 0.8, -8)), "hedge", true])
	b.append([Vector3(8.0, 0.9, 0.4), _at(Vector3(28, 0.45, -18)), "brick", true])
	b.append([Vector3(3.3, 1.2, 0.4), _at(Vector3(25.65, 1.5, -18)), "brick", true])
	b.append([Vector3(3.3, 1.2, 0.4), _at(Vector3(30.35, 1.5, -18)), "brick", true])
	b.append([Vector3(8.0, 0.5, 0.4), _at(Vector3(28, 2.35, -18)), "brick", true])
	# Football goal on the east lawn.
	var g := Vector3(32, 0, 18)
	for x in [-3.66, 3.66]:
		b.append([Vector3(0.12, 2.44, 0.12), _at(g + Vector3(x, 1.22, 0)), "white_paint", true])
	b.append([Vector3(7.44, 0.12, 0.12), _at(g + Vector3(0, 2.44, 0)), "white_paint", true])
	# Benches, bins and lamp posts along the paths.
	for z in [-24.0, -8.0, 6.0, 22.0]:
		_bench(b, Vector3(-2.2, 0, z), 90.0)
		b.append([Vector3(0.12, 4.0, 0.12), _at(Vector3(2.0, 2.0, z + 2.0)), "metal", true])
		b.append([Vector3(0.5, 0.25, 0.5), _at(Vector3(2.0, 4.1, z + 2.0)), "lamp", true])
	for x in [-30.0, -12.0, 10.0, 26.0]:
		_bench(b, Vector3(x, 0, -16.2), 0.0)
	# A low fence round the park (the boundary keeps you in).
	var hx := 45.0
	var hz := 35.0
	for sgn in [-1.0, 1.0]:
		b.append([Vector3(2 * hx, 1.0, 0.08), _at(Vector3(0, 0.5, sgn * (hz - 0.5))), "fence", true])
		b.append([Vector3(0.08, 1.0, 2 * hz), _at(Vector3(sgn * (hx - 0.5), 0.5, 0)), "fence", true])
	return {
		"room": Vector3(2 * hx, 40.0, 2 * hz), "boxes": b, "pad": true, "outdoor": true,
		"floor": "grass", "wall": "fence", "ceiling": "fence",
		"lights": [["sun", Vector3(-50, 35, 0), 0.7, 0.0]],
		"ambient": 0.5,
	}


## A race gate: square frame, opening `w` x `h`, bottom of the opening at `y`.
static func _gate(b: Array, gates: Array, xf: Transform3D, w := 1.5, h := 1.5, y := 0.4, mat := "gate") -> void:
	var t := 0.1
	b.append([Vector3(t, h + y + t, t), xf * _at(Vector3(-(w + t) / 2, (h + y + t) / 2, 0)), mat, true])
	b.append([Vector3(t, h + y + t, t), xf * _at(Vector3((w + t) / 2, (h + y + t) / 2, 0)), mat, true])
	b.append([Vector3(w + 2 * t, t, t), xf * _at(Vector3(0, y + h + t / 2, 0)), mat, true])
	if y > 0.05:
		b.append([Vector3(w + 2 * t, t, t), xf * _at(Vector3(0, y - t / 2, 0)), mat, true])
	gates.append([xf * _at(Vector3(0, y + h / 2, 0)), w, h])


## A flag: pole and banner to fly round.
static func _flag(b: Array, at: Vector3, mat: String) -> void:
	b.append([Vector3(0.06, 2.8, 0.06), _at(at + Vector3(0, 1.4, 0)), "metal", true])
	b.append([Vector3(0.5, 1.6, 0.03), _at(at + Vector3(0.25, 1.9, 0)), mat, true])


## An outdoor race track, about 60 x 54 m, in the style of a club race: start gate,
## gates, flag turns, a ladder (two gates stacked), a dive gate on a scaffold and a
## hurdle. Laps are timed through the gates in order.
static func _race_track() -> Dictionary:
	var b: Array = []
	var gates: Array = []
	# The line (visual): a dashed path of markers between the elements.
	# Start/finish gate just ahead of the pad, flying -z.
	_gate(b, gates, _at(Vector3(0, 0, -4)), 1.5, 1.5, 0.4, "gate_start")
	_gate(b, gates, _at(Vector3(0, 0, -14)))
	# Flags: a left-hand hairpin at the far end.
	_flag(b, Vector3(-3, 0, -22), "flag_red")
	_flag(b, Vector3(-8, 0, -24), "flag_red")
	# Ladder: a low gate, then a high one, flying back towards the start line.
	_gate(b, gates, _at(Vector3(-14, 0, -16), 180.0), 1.5, 1.5, 0.4, "gate_blue")
	_gate(b, gates, _at(Vector3(-14, 0, -6), 180.0), 1.5, 1.5, 2.2, "gate_blue")
	b.append([Vector3(1.7, 0.1, 0.1), _at(Vector3(-14, 2.15, -6)), "gate_blue", true])
	# Dive gate: a horizontal frame on a 3.5 m scaffold; dive down through it.
	var dv := Vector3(-14, 0, 6)
	for x in [-1.1, 1.1]:
		for z in [-1.1, 1.1]:
			b.append([Vector3(0.1, 3.5, 0.1), _at(dv + Vector3(x, 1.75, z)), "scaffold", true])
	for z in [-0.8, 0.8]:
		b.append([Vector3(1.7, 0.1, 0.1), _at(dv + Vector3(0, 3.55, z)), "gate", true])
	for x in [-0.8, 0.8]:
		b.append([Vector3(0.1, 0.1, 1.7), _at(dv + Vector3(x, 3.55, 0)), "gate", true])
	gates.append([Transform3D(Basis(Vector3.RIGHT, -PI / 2), dv + Vector3(0, 3.55, 0)), 1.5, 1.5])
	# Hurdle: fly under a low bar, heading +x.
	b.append([Vector3(0.1, 0.9, 0.1), _at(Vector3(-3.75, 0.45, 12.75)), "gate_blue", true])
	b.append([Vector3(0.1, 0.9, 0.1), _at(Vector3(-3.75, 0.45, 15.25)), "gate_blue", true])
	b.append([Vector3(0.12, 0.12, 2.6), _at(Vector3(-3.75, 0.9, 14)), "gate_blue", true])
	gates.append([_at(Vector3(-3.75, 0.42, 14), 270.0), 2.4, 0.84])
	# Back straight, a flag turn round to the right, the last gate, then left onto the
	# start line.
	_gate(b, gates, _at(Vector3(8, 0, 12), 270.0))
	_flag(b, Vector3(19, 0, 7), "flag_red")
	_gate(b, gates, _at(Vector3(9, 0, 1), 90.0))
	# Pit area off the track: a safety net and tables.
	b.append([Vector3(10.0, 2.5, 0.05), _at(Vector3(23, 1.25, -9)), "net", true])
	for x in [20.0, 23.0, 26.0]:
		b.append([Vector3(1.8, 0.05, 0.8), _at(Vector3(x, 0.75, -12)), "bench", true])
		for lx in [-0.8, 0.8]:
			b.append([Vector3(0.05, 0.75, 0.7), _at(Vector3(x + lx, 0.375, -12)), "metal", true])
	var hx := 30.0
	var hz := 27.0
	for sgn in [-1.0, 1.0]:
		b.append([Vector3(2 * hx, 1.0, 0.08), _at(Vector3(0, 0.5, sgn * (hz - 0.5))), "fence", true])
		b.append([Vector3(0.08, 1.0, 2 * hz), _at(Vector3(sgn * (hx - 0.5), 0.5, 0)), "fence", true])
	return {
		"room": Vector3(2 * hx, 30.0, 2 * hz), "boxes": b, "pad": true, "outdoor": true,
		"floor": "turf", "wall": "fence", "ceiling": "fence", "gates": gates,
		"lights": [["sun", Vector3(-45, -30, 0), 0.7, 0.0]],
		"ambient": 0.5,
	}


# ---------------------------------------------------------------- simulator data

## Solid boxes for the simulator, in world space: [centers, half extents, rotations].
## Floor, walls and ceiling are WALL thick slabs outside the room, so a hard hit cannot
## push through them.
## How far past an outdoor map's edge you can fly before the invisible wall (m).
const OUTDOOR_MARGIN := 80.0


static func collision_boxes(map: Dictionary) -> Array:
	var centers := PackedVector3Array()
	var halves := PackedVector3Array()
	var rotations := []
	var kinds := PackedInt32Array()
	var radii := PackedVector2Array()
	var hulls := []
	var room: Vector3 = map.room
	if map.get("outdoor", false):
		# Outdoors the edge is an invisible wall: keep it far out, so drifting past a hedge
		# or the last house by mistake doesn't end the flight.
		room += Vector3(2 * OUTDOOR_MARGIN, OUTDOOR_MARGIN, 2 * OUTDOOR_MARGIN)
	var hx := room.x / 2.0
	var hz := room.z / 2.0
	var t := WALL
	var shell := [
		[Vector3(room.x + 2 * t, t, room.z + 2 * t), Vector3(0, -t / 2, 0)],
		[Vector3(room.x + 2 * t, t, room.z + 2 * t), Vector3(0, room.y + t / 2, 0)],
		[Vector3(room.x, room.y, t), Vector3(0, room.y / 2, -hz - t / 2)],
		[Vector3(room.x, room.y, t), Vector3(0, room.y / 2, hz + t / 2)],
		[Vector3(t, room.y, room.z), Vector3(-hx - t / 2, room.y / 2, 0)],
		[Vector3(t, room.y, room.z), Vector3(hx + t / 2, room.y / 2, 0)],
	]
	var center: Vector3 = map.get("center", Vector3.ZERO)
	for s in shell:
		centers.push_back(s[1] + center)
		halves.push_back(s[0] / 2.0)
		rotations.push_back(Quaternion.IDENTITY)
		kinds.push_back(0)
		radii.push_back(Vector2.ZERO)
		hulls.append(PackedVector3Array())
	for box in map.boxes:
		if not box[3]:
			continue
		var xf: Transform3D = box[1]
		centers.push_back(xf.origin)
		halves.push_back(box[0] / 2.0)
		rotations.push_back(xf.basis.get_rotation_quaternion())
		# Detailed maps say what each shape is (box, cylinder, sphere); the rest are boxes.
		kinds.push_back(box[4] if box.size() > 5 else 0)
		radii.push_back(box[5] if box.size() > 5 else Vector2.ZERO)
		hulls.append(box[6] if box.size() > 6 else PackedVector3Array())
	return [centers, halves, rotations, kinds, radii, hulls]


## The air for the simulator: room volume indoors (your downwash stirs it up), gusts
## outdoors. Temperature and elevation come from the settings ([air] section).
## `indoor`: an AABB of the map's house the drone is in (still room air there), or null.
static func atmosphere(map: Dictionary, temperature_c: float, elevation_m: float, indoor = null) -> Dictionary:
	var room: Vector3 = map.room
	var air := {"temperature_c": temperature_c, "elevation_m": elevation_m}
	if indoor is AABB:
		air["room_volume_m3"] = (indoor as AABB).get_volume()
		air["turbulence_ms"] = 0.0
	elif map.get("outdoor", false):
		air["room_volume_m3"] = 0.0
		air["turbulence_ms"] = map.get("turbulence_ms", 0.8)
		air["turbulence_length_m"] = 20.0
	else:
		air["room_volume_m3"] = room.x * room.y * room.z
		air["turbulence_ms"] = 0.0
	return air


## Inner faces of the ceiling and walls for the aero surface effects (the floor is built
## in). Returns [points, normals]; none outdoors.
static func aero_planes(map: Dictionary) -> Array:
	if map.get("outdoor", false):
		return [PackedVector3Array(), PackedVector3Array()]  # open sky: only the ground
	var room: Vector3 = map.room
	var hx := room.x / 2.0
	var hz := room.z / 2.0
	var points := PackedVector3Array([
		Vector3(0, room.y, 0), Vector3(0, 0, -hz), Vector3(0, 0, hz), Vector3(-hx, 0, 0), Vector3(hx, 0, 0)])
	var normals := PackedVector3Array([
		Vector3.DOWN, Vector3.BACK, Vector3.FORWARD, Vector3.RIGHT, Vector3.LEFT])
	var center: Vector3 = map.get("center", Vector3.ZERO)
	for i in points.size():
		points[i] += center
	return [points, normals]


# ---------------------------------------------------------------- visuals

static func _checker(a: Color, b: Color, cells: int = 8, size: int = 256) -> ImageTexture:
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	var c := size / cells
	for y in size:
		for x in size:
			img.set_pixel(x, y, a if ((x / c) + (y / c)) % 2 == 0 else b)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Parquet-like stripes: long boards in two alternating tones.
static func _boards(a: Color, b: Color, size: int = 256) -> ImageTexture:
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var board := (y / 32 + (x / 128) * 3) % 4
			var shade := [a, b, a.lerp(b, 0.5), b.lerp(Color.BLACK, 0.08)][board] as Color
			img.set_pixel(x, y, shade.darkened(0.25) if y % 32 == 0 or (x % 128 == 0) else shade)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _textured(tex: Texture2D, metres_per_tile: float, rough: float = 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE / metres_per_tile
	m.roughness = rough
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


static func _plain(c: Color, rough: float = 0.8, emission: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = emission
	return m


static func _material(key: String, cache: Dictionary) -> Material:
	if cache.has(key):
		return cache[key]
	var m: Material
	match key:
		"hall_floor": m = _textured(_checker(Color(0.55, 0.55, 0.58), Color(0.42, 0.42, 0.45)), 8.0)
		"hall_wall": m = _textured(_checker(Color(0.75, 0.73, 0.68), Color(0.68, 0.66, 0.61), 4), 4.0)
		"gate": m = _plain(Color(1.0, 0.45, 0.05), 0.6)
		"block": m = _textured(_checker(Color(0.2, 0.45, 0.8), Color(0.15, 0.35, 0.65), 2), 1.0)
		"pad": m = _plain(Color(0.1, 0.6, 0.2))
		"parquet": m = _textured(_boards(Color(0.62, 0.45, 0.3), Color(0.55, 0.38, 0.24)), 1.6, 0.6)
		"plaster": m = _plain(Color(0.86, 0.83, 0.78), 0.95)
		"white": m = _plain(Color(0.93, 0.93, 0.92), 0.95)
		"sofa": m = _plain(Color(0.25, 0.32, 0.42), 1.0)
		"wood": m = _plain(Color(0.55, 0.38, 0.22), 0.6)
		"wood_dark": m = _plain(Color(0.32, 0.22, 0.14), 0.6)
		"chair": m = _plain(Color(0.2, 0.2, 0.2), 0.7)
		"screen": m = _plain(Color(0.05, 0.05, 0.07), 0.2)
		"dark": m = _plain(Color(0.08, 0.08, 0.08), 0.7)
		"lampshade": m = _plain(Color(0.95, 0.88, 0.7), 0.9, 0.4)
		"pot": m = _plain(Color(0.7, 0.4, 0.3), 0.8)
		"plant": m = _plain(Color(0.2, 0.45, 0.2), 1.0)
		"rug": m = _textured(_checker(Color(0.6, 0.2, 0.2), Color(0.5, 0.15, 0.15), 4), 1.0)
		"window": m = _plain(Color(0.75, 0.85, 1.0), 0.3, 1.5)
		"concrete": m = _plain(Color(0.6, 0.6, 0.58), 0.95)
		"concrete_floor": m = _textured(_checker(Color(0.5, 0.5, 0.48), Color(0.46, 0.46, 0.44), 4), 4.0)
		"block_wall": m = _textured(_checker(Color(0.7, 0.7, 0.68), Color(0.64, 0.64, 0.62), 8), 3.2)
		"rack": m = _plain(Color(0.15, 0.3, 0.7), 0.5)
		"crate": m = _textured(_checker(Color(0.7, 0.55, 0.35), Color(0.62, 0.48, 0.3), 2), 0.9)
		"van": m = _plain(Color(0.85, 0.85, 0.88), 0.3)
		"pallet": m = _plain(Color(0.6, 0.48, 0.32), 0.9)
		"grass": m = _textured(_checker(Color(0.28, 0.48, 0.2), Color(0.25, 0.44, 0.18), 16), 6.0, 1.0)
		"turf": m = _textured(_checker(Color(0.25, 0.5, 0.22), Color(0.22, 0.45, 0.19), 2), 8.0, 1.0)
		"path": m = _textured(_checker(Color(0.68, 0.62, 0.52), Color(0.63, 0.57, 0.48), 32), 2.0, 1.0)
		"water": m = _plain(Color(0.2, 0.35, 0.45), 0.1)
		"bark": m = _plain(Color(0.33, 0.24, 0.16), 1.0)
		"leaves": m = _plain(Color(0.18, 0.38, 0.15), 1.0)
		"leaves_light": m = _plain(Color(0.25, 0.46, 0.18), 1.0)
		"bench": m = _plain(Color(0.5, 0.33, 0.2), 0.8)
		"metal": m = _plain(Color(0.25, 0.27, 0.28), 0.4)
		"stone": m = _plain(Color(0.62, 0.6, 0.56), 0.95)
		"white_paint": m = _plain(Color(0.92, 0.92, 0.9), 0.6)
		"roof": m = _plain(Color(0.55, 0.2, 0.15), 0.8)
		"play_red": m = _plain(Color(0.85, 0.2, 0.15), 0.5)
		"play_blue": m = _plain(Color(0.15, 0.35, 0.8), 0.5)
		"hedge": m = _textured(_checker(Color(0.15, 0.32, 0.12), Color(0.12, 0.27, 0.1), 8), 1.0, 1.0)
		"brick": m = _textured(_checker(Color(0.6, 0.3, 0.22), Color(0.52, 0.26, 0.19), 4), 0.6, 0.95)
		"fence": m = _plain(Color(0.3, 0.32, 0.3), 0.6)
		"lamp": m = _plain(Color(1.0, 0.95, 0.8), 0.5, 0.6)
		"gate_start": m = _textured(_checker(Color(0.95, 0.95, 0.95), Color(0.1, 0.1, 0.1), 2), 0.2, 0.6)
		"gate_blue": m = _plain(Color(0.1, 0.45, 1.0), 0.6)
		"scaffold": m = _plain(Color(0.6, 0.62, 0.65), 0.4)
		"flag_red": m = _plain(Color(0.95, 0.15, 0.1), 0.8)
		"net": m = _textured(_checker(Color(0.1, 0.1, 0.1), Color(0.3, 0.3, 0.3), 32), 1.0, 1.0)
		_: m = _plain(Color.MAGENTA)
	cache[key] = m
	return m


static func _box(parent: Node3D, size: Vector3, xf: Transform3D, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = xf
	parent.add_child(mi)
	return mi


## Where a detailed map's baked scene lives (made by scripts/bake_maps.sh).
static func baked_path(detail: String) -> String:
	return "res://maps/%s.scn" % detail


## A stamp of a detailed map's layout (its collision boxes). The bake stores it, so a stale
## bake (layout changed since) is noticed and not used.
static func detail_stamp(map: Dictionary) -> int:
	return var_to_str(map.boxes).hash()


## Builds a detailed map: its baked scene (lightmapped, cheap to draw) when there is one
## for this layout, else the same scene drawn live with real-time lights.
static func build_detail(parent: Node3D, map: Dictionary) -> String:
	var path := baked_path(map.detail)
	if ResourceLoader.exists(path):
		var scene: PackedScene = load(path)
		var root := scene.instantiate()
		if root.get_meta("layout_stamp", 0) == detail_stamp(map):
			parent.add_child(root)
			return "baked"
		root.free()
		push_warning("%s is stale (the layout changed): drawing it live. Run scripts/bake_maps.sh." % path)
	var k := DetailKit.new(parent, DetailKit.Mode.LIVE)
	detail_script(map.detail).build(k)
	k.merge(20.0 if map.get("outdoor", false) else 8.0)
	return "live"


## Builds the map's room, furniture, lights and environment under `parent`.
static func build(parent: Node3D, map: Dictionary) -> void:
	if map.has("detail"):
		build_detail(parent, map)
		return
	var cache := {}
	var room: Vector3 = map.room
	var hx := room.x / 2.0
	var hz := room.z / 2.0
	var wall := _material(map.wall, cache)
	var outdoor: bool = map.get("outdoor", false)
	if outdoor:
		# Ground beyond the boundary too, so the horizon isn't an edge.
		_box(parent, Vector3(room.x * 5, 0.1, room.z * 5), _at(Vector3(0, -0.06, 0)), _material(map.floor, cache))
	else:
		_box(parent, Vector3(room.x, 0.1, room.z), _at(Vector3(0, -0.05, 0)), _material(map.floor, cache))
		_box(parent, Vector3(room.x, 0.1, room.z), _at(Vector3(0, room.y + 0.05, 0)), _material(map.ceiling, cache))
		_box(parent, Vector3(room.x, room.y, 0.1), _at(Vector3(0, room.y / 2, -hz - 0.05)), wall)
		_box(parent, Vector3(room.x, room.y, 0.1), _at(Vector3(0, room.y / 2, hz + 0.05)), wall)
		_box(parent, Vector3(0.1, room.y, room.z), _at(Vector3(-hx - 0.05, room.y / 2, 0)), wall)
		_box(parent, Vector3(0.1, room.y, room.z), _at(Vector3(hx + 0.05, room.y / 2, 0)), wall)
	if map.get("pad", false):
		_box(parent, Vector3(0.6, 0.004, 0.6), _at(Vector3(0, 0.002, 0)), _material("pad", cache))
	for box in map.boxes:
		_box(parent, box[0], box[1], _material(box[2], cache))

	for l in map.lights:
		if l[0] == "sun":
			var sun := DirectionalLight3D.new()
			sun.rotation_degrees = l[1]
			sun.light_energy = l[2]
			sun.shadow_enabled = true
			if outdoor:
				sun.directional_shadow_max_distance = 60.0
			parent.add_child(sun)
		else:
			var lamp := OmniLight3D.new()
			lamp.position = l[1]
			lamp.light_energy = l[2]
			lamp.omni_range = l[3]
			lamp.shadow_enabled = true
			parent.add_child(lamp)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.1, 0.1, 0.12)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.6, 0.65)
	if outdoor:
		var sky_mat := ProceduralSkyMaterial.new()
		sky_mat.sky_top_color = Color(0.32, 0.52, 0.82)
		sky_mat.sky_horizon_color = Color(0.7, 0.78, 0.86)
		sky_mat.ground_horizon_color = Color(0.45, 0.5, 0.45)
		var sky := Sky.new()
		sky.sky_material = sky_mat
		env.sky = sky
		env.background_mode = Environment.BG_SKY
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		# Half sky, half a neutral grey, so shade isn't blue.
		env.ambient_light_color = Color(0.62, 0.62, 0.58)
		env.ambient_light_sky_contribution = 0.5
		env.fog_enabled = true
		env.fog_light_color = Color(0.7, 0.78, 0.86)
		env.fog_density = 0.004
	env.ambient_light_energy = map.get("ambient", 0.5)
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	parent.add_child(we)


static func build_drone() -> Node3D:
	var d := Node3D.new()
	d.name = "Drone"
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.12, 0.12, 0.14)
	var duct_mat := StandardMaterial3D.new()
	duct_mat.albedo_color = Color(0.85, 0.85, 0.9)
	var nose_mat := StandardMaterial3D.new()
	nose_mat.albedo_color = Color(0.9, 0.1, 0.1)
	_box(d, Vector3(0.035, 0.022, 0.05), _at(Vector3.ZERO), body_mat)
	_box(d, Vector3(0.02, 0.012, 0.01), _at(Vector3(0, 0.004, -0.028)), nose_mat)
	for p in [Vector3(0.032, 0, 0.032), Vector3(0.032, 0, -0.032), Vector3(-0.032, 0, 0.032), Vector3(-0.032, 0, -0.032)]:
		var duct := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.026
		cyl.bottom_radius = 0.026
		cyl.height = 0.018
		duct.mesh = cyl
		duct.material_override = duct_mat
		duct.position = p
		d.add_child(duct)
	# Render layer 2: seen by the chase camera, hidden from the drone's own FPV camera.
	for c in d.get_children():
		(c as VisualInstance3D).layers = 2
	return d
