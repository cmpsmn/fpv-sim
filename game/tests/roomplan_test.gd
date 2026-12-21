extends SceneTree
## Headless test of the RoomPlan import: a scanned 5 x 4 m room (tests/data/roomplan_room.json,
## written the way RoomPlan's JSONEncoder writes a CapturedRoom, its scan turned 30 degrees
## and begun 1.35 m above the floor) comes in square to the axes, floor at 0, centred, with
## its door and window cut into the right walls, furniture at the scanned sizes and
## headings, a free spawn point, and it survives the import into the player's maps.
##
##   godot --headless --path game -s res://tests/roomplan_test.gd
## Exits 0 on PASS, 1 on FAIL.

var fails := []
var checks := 0
const SCAN := "res://tests/data/roomplan_room.json"
const TMP := "user://roomplan_test"


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)
	_convert()
	_zip_and_import()
	_not_a_scan()
	# A script error ends a part early without failing a check: count them too.
	if checks < 45:
		fails.append("only %d checks ran (script error?)" % checks)
	if fails.is_empty():
		print("PASS roomplan (%d checks)" % checks)
		quit(0)
	else:
		for f in fails:
			print("FAIL ", f)
		quit(1)


func _convert() -> void:
	var r := RoomPlanImport.read_file(SCAN, "Scanned flat")
	_check(r.ok, "scan reads: %s" % r.error)
	if not r.ok:
		return
	var d: Dictionary = r.data
	_check(d.title == "Scanned flat", "title kept")
	_check(d.walls.size() == 4, "4 walls (%d)" % d.walls.size())
	# Square to the axes and centred: the walls' ends are the room's corners.
	var corners := {}
	for w in d.walls:
		for p in [w.a, w.b]:
			corners["%.2f,%.2f" % [absf(p[0]), absf(p[1])]] = true
		_check(is_equal_approx(w.height, 2.5) and absf(w.y0) < 0.01, "wall 2.5 m high on the floor (%s, %s)" % [w.height, w.y0])
	_check(corners.keys() == ["2.50,2.00"], "corners at +-2.5, +-2 (%s)" % [corners.keys()])
	_check(is_equal_approx(d.editor.wall_height, 2.5), "editor wall height from the scan")

	# The door on the -z wall, 1.5 m right of the middle; the window on the +x wall.
	var door := {}
	var window := {}
	for w in d.walls:
		for o in w.openings:
			if o.type == "door":
				door = {"wall": w, "o": o}
			elif o.type == "window":
				window = {"wall": w, "o": o}
	_check(not door.is_empty(), "door found")
	if not door.is_empty():
		_check(absf(door.wall.a[1] + 2.0) < 0.01 and absf(door.wall.b[1] + 2.0) < 0.01, "door in the -z wall")
		var c := _along(door.wall, (door.o.from + door.o.to) / 2.0)
		_check(c.distance_to(Vector2(1.5, -2.0)) < 0.02, "door centre at (1.5, -2): %s" % c)
		_check(is_equal_approx(door.o.to - door.o.from, 0.9) and door.o.bottom == 0.0
			and absf(door.o.top - 2.05) < 0.01, "door 0.9 x 2.05 from the floor (%s)" % [door.o])
	_check(not window.is_empty(), "window found (it names no wall)")
	if not window.is_empty():
		_check(absf(window.wall.a[0] - 2.5) < 0.01, "window in the +x wall")
		_check(absf(window.o.bottom - 0.9) < 0.01 and absf(window.o.top - 2.1) < 0.01,
			"window sill 0.9, top 2.1 (%s, %s)" % [window.o.bottom, window.o.top])

	var by := {}
	for it in d.items:
		by[it.id] = it
	for id in ["sofa", "bed", "table", "chair", "block"]:
		_check(by.has(id), "has a %s (items: %s)" % [id, by.keys()])
	if by.size() < 5:
		return
	# Sofa: 2.1 m wide, its back to the +z wall, so it faces -z (yaw 180).
	_check(is_equal_approx(by.sofa.params.width, 2.1), "sofa width 2.1")
	_check(absf(absf(by.sofa.yaw) - 180.0) < 1.0, "sofa faces into the room (yaw %s)" % by.sofa.yaw)
	_check(Vector2(by.sofa.pos[0], by.sofa.pos[2]).distance_to(Vector2(-1.0, 1.55)) < 0.02, "sofa where scanned")
	# Bed: 1.6 x 2.05, scanned lying along z, one end 7 cm from the +z wall: the headboard goes there.
	_check(is_equal_approx(by.bed.params.width, 1.6) and is_equal_approx(by.bed.params.length, 1.96)
		and by.bed.params.bedside == 0.0, "bed 1.6 x 2.05 with its headboard, no bedside tables (%s)" % by.bed.params)
	var head := Basis(Vector3.UP, deg_to_rad(by.bed.yaw)) * Vector3(0, 0, -1)
	_check(head.z > 0.99, "bed headboard towards +z (yaw %s)" % by.bed.yaw)
	# Table: dining height, open underneath.
	_check(is_equal_approx(by.table.params.height, 0.75) and is_equal_approx(by.table.params.width, 1.4), "table 1.4 long, 0.75 high")
	# Chair: faces the table (+z).
	var fwd := Basis(Vector3.UP, deg_to_rad(by.chair.yaw)) * Vector3(0, 0, 1)
	_check(fwd.z > 0.9, "chair faces the table (yaw %s)" % by.chair.yaw)
	# The TV hangs 1 m up: a box at its height, not on the floor.
	var tv := {}
	for it in d.items:
		if it.id == "block" and it.params.material == "black":
			tv = it
	_check(not tv.is_empty() and absf(tv.pos[1] - 1.0) < 0.01, "TV box 1 m above the floor")

	# Nothing pokes out through the walls (the shell is 5 x 4).
	var kit := DetailKit.new()
	for it in d.items:
		MapCatalogue.build(kit, it.id, FpvMap.v3(it.pos), it.yaw, it.params, 2.5, [])
	for b in kit.boxes:
		var xf: Transform3D = b[1]
		var half: Vector3 = b[0] / 2.0
		for corner in [Vector3(-1, 0, -1), Vector3(1, 0, -1), Vector3(-1, 0, 1), Vector3(1, 0, 1)]:
			var p: Vector3 = xf * (half * corner)
			_check(absf(p.x) < 2.52 and absf(p.z) < 2.02, "furniture inside the walls (%s)" % p)
	# Spawn: inside, clear of walls and furniture.
	var sp := Vector2(d.spawn.pos[0], d.spawn.pos[2])
	_check(absf(sp.x) < 2.0 and absf(sp.y) < 1.5, "spawn inside the room: %s" % sp)
	for it in d.items:
		_check(sp.distance_to(Vector2(it.pos[0], it.pos[2])) > 0.6, "spawn clear of the %s" % it.id)

	# The map builds, with collision for walls and furniture, and the room fits the walls.
	var m := FpvMap.to_world_map(d)
	_check((m.room as Vector3).is_equal_approx(Vector3(5.1, 2.5, 4.1)), "room hugs the walls: %s" % m.room)
	_check(m.boxes.size() > 20, "collision boxes built (%d)" % m.boxes.size())


func _along(w: Dictionary, s: float) -> Vector2:
	var a := Vector2(w.a[0], w.a[1])
	var b := Vector2(w.b[0], w.b[1])
	return a + (b - a).normalized() * s


## A capture bundle: the scan JSON inside a zip with other files, imported like a map.
func _zip_and_import() -> void:
	var zp := TMP.path_join("capture.zip")
	var zip := ZIPPacker.new()
	zip.open(zp)
	zip.start_file("manifest.json")
	zip.write_file('{"app": "capture", "version": 5}'.to_utf8_buffer())
	zip.close_file()
	zip.start_file("photos/0001.jpg")
	zip.write_file(PackedByteArray([1, 2, 3]))
	zip.close_file()
	zip.start_file("room/capturedRoom.json")
	zip.write_file(FileAccess.get_file_as_bytes(SCAN))
	zip.close_file()
	zip.close()
	var r := FpvMap.import_file(zp)
	_check(r.ok, "capture zip imports: %s" % r.error)
	if r.ok:
		var d := FpvMap.load_id(r.id)
		_check(d.walls.size() == 4 and d.items.size() == 6, "imported map holds the scan (%d walls, %d items)" % [d.walls.size(), d.items.size()])
		DirAccess.remove_absolute(FpvMap.user_path(r.id))
	var j := FpvMap.import_file(ProjectSettings.globalize_path(SCAN))
	_check(j.ok, "plain scan JSON imports: %s" % j.error)
	if j.ok:
		DirAccess.remove_absolute(FpvMap.user_path(j.id))


func _not_a_scan() -> void:
	var p := TMP.path_join("other.json")
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string('{"walls": [1, 2], "hello": true}')
	f.close()
	_check(not RoomPlanImport.read_file(p).ok, "other JSON refused")
	_check(not FpvMap.import_file(p).ok, "other JSON not imported")
	var bad := {"walls": [{"transform": [1, 0, 0], "dimensions": [1, 2, 0]}, {"transform": "x"}]}
	_check(RoomPlanImport.looks_like_roomplan(bad), "shape check")
	var r := RoomPlanImport.from_scan(bad)
	_check(r.data.walls.is_empty() and not r.warnings.is_empty(), "broken walls skipped, warned")


func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails.append(what)
