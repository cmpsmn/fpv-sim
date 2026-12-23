extends SceneTree
## Headless test of map files (.fpvmap): the built-in sports hall loads from its file and
## collides like before, a map survives a save and load, and hostile or broken files are
## refused or cleaned (no code, unknown furniture dropped, numbers clamped).
##
##   godot --headless --path game -s res://tests/fpvmap_test.gd
## Exits 0 on PASS, 1 on FAIL.

var fails := []
const TMP := "user://fpvmap_test"


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)
	_builtin_hall()
	_round_trip()
	_hostile()
	_catalogue()
	_import()
	if fails.is_empty():
		print("PASS fpvmap")
		quit(0)
	else:
		for f in fails:
			print("FAIL ", f)
		quit(1)


func _builtin_hall() -> void:
	var m := World.get_map("hall")
	_check(m.has("fpvmap"), "the sports hall comes from its map file")
	var cb := World.collision_boxes(m)
	# The shell (6) plus 6 gates of 4 bars and 3 blocks, as before the conversion.
	_check(cb[0].size() == 6 + 24 + 3, "sports hall has %d collision shapes (33 expected)" % cb[0].size())
	_check((m.room as Vector3).is_equal_approx(Vector3(24, 6, 16)), "sports hall room 24 x 6 x 16")
	var first_gate_post := cb[0][6] as Vector3
	_check(first_gate_post.is_equal_approx(Vector3(-0.64, 0.8, -5)), "first gate post where it was: %s" % first_gate_post)
	_check(FpvMap.collision_hash(m) == FpvMap.collision_hash(World.get_map("hall")), "collision hash is stable")


func _sample() -> Dictionary:
	var d := FpvMap.blank("Test flat")
	d.walls = [
		{"a": [-3, -2], "b": [3, -2], "height": 2.5, "thick": 0.12, "y0": 0, "material": "wall",
			"openings": [{"type": "door", "from": 1.0, "to": 2.0, "bottom": 0, "top": 2.1},
				{"type": "window", "from": 3.0, "to": 4.5, "bottom": 0.9, "top": 2.1}]},
		{"a": [3, -2], "b": [3, 2], "height": 2.5, "thick": 0.12, "y0": 0, "material": "wall_green", "openings": []},
		{"a": [3, 2], "b": [-3, 2], "height": 2.5, "thick": 0.12, "y0": 0, "material": "wall", "openings": []},
		{"a": [-3, 2], "b": [-3, -2], "height": 2.5, "thick": 0.12, "y0": 0, "material": "wall", "openings": []},
	]
	d.items = [
		{"id": "sofa", "pos": [0, 0, 1.4], "yaw": 180, "params": {"width": 2.4}},
		{"id": "coffee_table", "pos": [0, 0, 0.3], "yaw": 0, "params": {}},
		{"id": "gate", "pos": [-1.5, 0, -1], "yaw": 0, "params": {"width": 1.0, "height": 1.0, "bottom": 0.5}},
	]
	d.spawn = {"pos": [1, 0, -1], "yaw": 90}
	return d


func _round_trip() -> void:
	var d := _sample()
	var path := TMP + "/flat.fpvmap"
	var thumb := Image.create(64, 32, false, Image.FORMAT_RGB8)
	thumb.fill(Color.ORANGE)
	_check(FpvMap.write_file(path, d, thumb) == OK, "map writes")
	var r := FpvMap.read_file(path)
	_check(r.ok, "map reads back: %s" % r.error)
	if not r.ok:
		return
	var back: Dictionary = r.data
	_check(back.walls.size() == 4 and back.items.size() == 3, "walls and items kept")
	_check(back.walls[0].openings.size() == 2 and back.walls[0].openings[1].type == "window", "openings kept")
	_check(back.items[0].params.width == 2.4, "sofa width kept")
	_check(r.images.has("thumbnail") and not r.images.has("underlay"), "thumbnail stored, no floor plan image unless asked")
	var m := FpvMap.to_world_map(back)
	var m0 := FpvMap.to_world_map(FpvMap.clean(d))
	_check(FpvMap.collision_hash(m) == FpvMap.collision_hash(m0), "same physics after the round trip")
	_check((m.room as Vector3).x > 6.0 and (m.room as Vector3).y == 2.5, "room fitted round the walls: %s" % m.room)
	_check(m.gates.size() == 1, "the gate item is a timed gate")
	_check((m.spawn as Vector3).is_equal_approx(Vector3(1, 0, -1)) and m.spawn_yaw == 90.0, "spawn kept")
	# The door is a gap: a point in the doorway hits nothing, a point in the wall does.
	_check(not _hits(m, Vector3(-1.5, 1.0, -2)), "door opening is open")
	_check(_hits(m, Vector3(-2.5, 1.0, -2)), "wall beside the door is solid")
	_check(_hits(m, Vector3(1.0, 1.5, -2)), "window glass is solid")
	_check(not _hits(m, Vector3(1.0, 2.3, 0)), "middle of the room is clear")
	# JSON version of the same map.
	_check(FpvMap.write_file(TMP + "/flat.json", d) == OK and FpvMap.read_file(TMP + "/flat.json").ok, "plain map.json works too")


func _hostile() -> void:
	# A zip with a script and a scene next to the map: those are never loaded.
	var path := TMP + "/evil.fpvmap"
	var zip := ZIPPacker.new()
	zip.open(path)
	var d := _sample()
	d.items.append({"id": "../../evil", "pos": [0, 0, 0], "yaw": 0})
	d.items.append({"id": "sofa", "pos": [1e9, "x", null], "yaw": 1e12, "params": {"width": 1000, "script": "res://x.gd"}})
	d.walls.append({"a": [0, 0], "b": [0, 0]})
	d.walls.append("not a wall")
	d.shapes.append({"type": "mesh", "path": "res://evil.tscn"})
	d.title = "x".repeat(5000)
	d["script"] = "extends Node"
	for e in [["map.json", JSON.stringify(d)], ["evil.gd", "extends Node\nfunc _init(): OS.shell_open('x')"],
			["scene.tscn", "[gd_scene]"], ["../outside.txt", "x"]]:
		zip.start_file(e[0])
		zip.write_file((e[1] as String).to_utf8_buffer())
		zip.close_file()
	zip.close()
	var r := FpvMap.read_file(path)
	_check(r.ok, "a map with extra files still loads its data")
	_check(r.warnings.size() >= 3, "extra files and unknown furniture are reported (%s)" % [r.warnings])
	_check(r.data.items.size() == 4, "unknown furniture dropped (%d items)" % r.data.items.size())
	var sofa: Dictionary = r.data.items[3]
	_check(absf(sofa.pos[0]) <= FpvMap.MAX_COORD and sofa.params.width <= 3.6 and not sofa.params.has("script"),
		"numbers clamped, unknown settings dropped")
	_check(r.data.walls.size() == 4, "zero-length and broken walls dropped")
	_check(r.data.shapes.is_empty(), "unknown shape types dropped")
	_check(r.data.title.length() <= FpvMap.MAX_TEXT and not r.data.has("script"), "unknown fields dropped, text cut")
	# Not a map at all.
	var junk := TMP + "/junk.fpvmap"
	var f := FileAccess.open(junk, FileAccess.WRITE)
	f.store_string("hello")
	f.close()
	_check(not FpvMap.read_file(junk).ok, "a file that is not a zip is refused")
	var wrong := TMP + "/wrong.json"
	f = FileAccess.open(wrong, FileAccess.WRITE)
	f.store_string("[1, 2, 3]")
	f.close()
	_check(not FpvMap.read_file(wrong).ok, "JSON that is not a map is refused")
	f = FileAccess.open(wrong, FileAccess.WRITE)
	f.store_string('{"format": "fpvmap", "version": 99}')
	f.close()
	_check(FpvMap.read_file(wrong).error.contains("newer"), "a map from a newer version says so")


func _catalogue() -> void:
	for id in MapCatalogue.ITEMS:
		var k := DetailKit.new()
		var gates := []
		MapCatalogue.build(k, id, Vector3(1, 0, 2), 30.0, {}, 2.6, gates)
		var o := MapCatalogue.outline(id, {})
		_check(not o.is_empty(), "%s has an outline" % id)
		_check(MapCatalogue.ITEMS[id].group in MapCatalogue.GROUPS or MapCatalogue.ITEMS[id].get("hidden", false),
			"%s is in a known group" % id)
		if id == "gate":
			_check(gates.size() == 1, "gate item registers a timed gate")


func _import() -> void:
	var src := TMP + "/flat.fpvmap"
	var r := FpvMap.import_file(src)
	_check(r.ok and r.id.begins_with("user/"), "import gives a user map id: %s" % r.id)
	_check(r.id in World.all_maps(), "imported map is in the map list")
	var m := World.get_map(r.id)
	_check(m.has("fpvmap") and m.title == "Test flat", "imported map flies: %s" % m.get("title", "?"))
	var r2 := FpvMap.import_file(src)
	_check(r2.ok and r2.id != r.id, "importing twice keeps both (%s, %s)" % [r.id, r2.id])
	for id in [r.id, r2.id]:
		DirAccess.remove_absolute(FpvMap.user_path(id))


func _hits(m: Dictionary, p: Vector3) -> bool:
	var cb := World.collision_boxes(m)
	for i in cb[0].size():
		var local: Vector3 = (cb[2][i] as Quaternion).inverse() * (p - cb[0][i])
		var h: Vector3 = cb[1][i]
		if absf(local.x) <= h.x and absf(local.y) <= h.y and absf(local.z) <= h.z:
			return true
	return false


func _check(ok: bool, what: String) -> void:
	if not ok:
		fails.append(what)
