extends SceneTree
## Headless test of the floor plan editor: trace a flat over a floor plan picture (by
## clicks, as a player would), set the scale, cut a door and a window, furnish it, set the
## start, undo and redo, save, and fly the result; export without and with the picture.
##
##   godot --headless --path game -s res://tests/map_editor_test.gd
## Exits 0 on PASS, 1 on FAIL.

var fails := []
var ed: MapEditor


func _initialize() -> void:
	ed = MapEditor.new()
	root.add_child(ed)
	_run.call_deferred()


func _run() -> void:
	await process_frame
	ed.open("")
	await process_frame
	_check(ed.data.walls.is_empty() and ed.map_id == "", "a new map is empty")

	# A floor plan picture 1000 px wide, then the scale: 200 px on it are 4 m.
	var img := Image.create(1000, 600, false, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	ed.set_underlay(img)
	var u: Dictionary = ed.data.editor.underlay
	var o := FpvMap.v2(u.origin)
	var a: Vector2 = o + Vector2(100, 100) * u.metres_per_px
	var b: Vector2 = o + Vector2(300, 100) * u.metres_per_px
	ed.scale_underlay(a, b, 4.0)
	_check(is_equal_approx(ed.data.editor.underlay.metres_per_px, 0.02), "scale: 4 m over 200 px is 2 cm a pixel (%f)" % ed.data.editor.underlay.metres_per_px)
	_check((FpvMap.v2(ed.data.editor.underlay.origin) + Vector2(100, 100) * 0.02).distance_to(a) < 0.002, "the first point stays put")

	# Trace a 6 x 4 m room by clicking its corners, closing the loop.
	ed.set_tool(MapEditor.Tool.WALL)
	ed.cam = Vector2.ZERO
	ed.zoom = 50.0
	for p in [Vector2(-3, -2), Vector2(3, -2), Vector2(3, 2), Vector2(-3, 2), Vector2(-3, -2)]:
		_click(p)
	_check(ed.data.walls.size() == 4, "four walls traced (%d)" % ed.data.walls.size())
	_check(ed._chain.is_empty(), "closing the loop ends the wall")
	_check(FpvMap.v2(ed.data.walls[1].a) == Vector2(3, -2), "corners snap together")

	# A door in the front wall, a window in the right one.
	ed.set_tool(MapEditor.Tool.DOOR)
	_click(Vector2(-1.5, -2.02))
	ed.set_tool(MapEditor.Tool.WINDOW)
	_click(Vector2(3.03, 0.0))
	_check(ed.data.walls[0].openings.size() == 1 and ed.data.walls[0].openings[0].type == "door", "door cut")
	_check(ed.data.walls[1].openings.size() == 1 and ed.data.walls[1].openings[0].bottom > 0.5, "window cut")
	ed.set_tool(MapEditor.Tool.DOOR)
	_click(Vector2(-1.4, -2.0))
	_check(ed.data.walls[0].openings.size() == 1, "no second door on top of the first")

	# Furniture and the start point.
	ed.set_tool(MapEditor.Tool.FURNITURE)
	ed._place_id = "sofa"
	ed._turn(180.0)
	_click(Vector2(0, 1.4))
	ed._place_id = "dining"
	ed._place_yaw = 0.0
	_click(Vector2(-1.5, 0))
	_check(ed.data.items.size() == 2 and ed.data.items[0].id == "sofa" and ed.data.items[0].yaw == 180.0, "furniture placed and turned")
	ed.set_tool(MapEditor.Tool.SPAWN)
	_click(Vector2(1.5, -1.0))
	_check(FpvMap.v3(ed.data.spawn.pos).is_equal_approx(Vector3(1.5, 0, -1)), "start point set")

	# Select and drag the sofa 0.5 m to the right; undo, redo.
	ed.set_tool(MapEditor.Tool.SELECT)
	_press(Vector2(0, 1.4))
	_move(Vector2(0.5, 1.4))
	_release(Vector2(0.5, 1.4))
	_check(is_equal_approx(ed.data.items[0].pos[0], 0.5), "sofa dragged (x %.2f)" % ed.data.items[0].pos[0])
	ed.undo()
	_check(is_equal_approx(ed.data.items[0].pos[0], 0.0), "undo puts it back")
	ed.redo()
	_check(is_equal_approx(ed.data.items[0].pos[0], 0.5), "redo moves it again")
	# Drag a corner: both walls on it follow.
	_press(Vector2(3, 2))
	_move(Vector2(3.5, 2))
	_release(Vector2(3.5, 2))
	_check(FpvMap.v2(ed.data.walls[1].b) == Vector2(3.5, 2) and FpvMap.v2(ed.data.walls[2].a) == Vector2(3.5, 2), "corner drag moves both walls")
	# Delete the dining table.
	_press(Vector2(-1.5, 0))
	_release(Vector2(-1.5, 0))
	_check(ed.sel.get("kind", "") == "item" and ed.sel.i == 1, "click picks the table")
	ed.delete_selected()
	_check(ed.data.items.size() == 1, "table deleted")

	# Save and fly.
	ed.data.title = "Editor test flat"
	var id: String = await ed.save()
	_check(id.begins_with("user/") and FileAccess.file_exists(FpvMap.user_path(id)), "saved as %s" % id)
	var r := FpvMap.read_file(FpvMap.user_path(id))
	_check(r.ok and r.images.has("underlay"), "own copy keeps the floor plan picture")
	var m := World.get_map(id)
	_check(m.has("fpvmap") and m.boxes.size() > 10, "the map flies (%d collision shapes)" % m.boxes.size())
	_check(id in World.all_maps(), "the map is in the map list")
	# Export: without the picture by default, with it when asked.
	var out := "user://editor_test_export.fpvmap"
	await ed.export_to(out)
	_check(not FpvMap.read_file(out).images.has("underlay"), "export leaves out the floor plan picture")
	await ed.export_to(out, true)
	_check(FpvMap.read_file(out).images.has("underlay"), "export includes it when asked")
	DirAccess.remove_absolute(out)
	# Open it again in the editor.
	ed.load_map(id)
	_check(ed.data.walls.size() == 4 and ed.data.items.size() == 1 and ed.underlay != null, "reopens with walls, furniture and picture")
	DirAccess.remove_absolute(FpvMap.user_path(id))

	if fails.is_empty():
		print("PASS map editor")
		quit(0)
	else:
		for f in fails:
			print("FAIL ", f)
		quit(1)


func _mb(p: Vector2, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.position = ed.to_screen(p)
	ed._on_canvas_input(e)


func _click(p: Vector2) -> void:
	_mb(p, true)
	_mb(p, false)


func _press(p: Vector2) -> void:
	_mb(p, true)


func _release(p: Vector2) -> void:
	_mb(p, false)


func _move(p: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	var from := ed.to_screen(ed._mouse_raw)
	e.position = ed.to_screen(p)
	e.relative = e.position - from
	ed._on_canvas_input(e)


func _check(ok: bool, what: String) -> void:
	if not ok:
		fails.append(what)
