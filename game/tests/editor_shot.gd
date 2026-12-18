extends SceneTree
## Screenshots of the map editor and of a map made with it (for reviews and docs). Draws a
## floor plan picture like an estate agent's, traces a small flat over it the way a player
## would, furnishes it, saves it, and renders the editor and views of the flat.
##   FPV_SHOT_DIR=/tmp/shots godot --path game -s res://tests/editor_shot.gd
## Needs a renderer (not --headless).

const PX_PER_M := 60.0
const ORIGIN := Vector2(-4.5, -3.5)  # where the picture's top left corner lies (m)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_environment("FPV_SHOT_DIR") if OS.get_environment("FPV_SHOT_DIR") != "" else "/tmp"
	var ed := MapEditor.new()
	root.add_child(ed)
	await process_frame
	ed.open("")
	ed.data.title = "Sample flat"
	ed.set_underlay(_plan_picture())
	# Pretend the picture came in at the wrong size, then set the scale from the 1 m door.
	var u: Dictionary = ed.data.editor.underlay
	var o := FpvMap.v2(u.origin)
	var mpp: float = u.metres_per_px
	var door_a: Vector2 = o + _px(Vector2(-3.0, 3.0)) * mpp
	var door_b: Vector2 = o + _px(Vector2(-2.0, 3.0)) * mpp
	ed.scale_underlay(door_a, door_b, 1.0)
	# Line the picture up with the grid (the player drags it, tool I).
	ed.data.editor.underlay.origin = [ORIGIN.x, ORIGIN.y]
	# Walls: the outline, then the inner walls.
	ed.add_walls([Vector2(-4, -3), Vector2(4, -3), Vector2(4, 3), Vector2(-4, 3), Vector2(-4, -3)])
	ed.add_walls([Vector2(1.5, -3), Vector2(1.5, 3)], -1.0, 0.1)
	ed.add_walls([Vector2(1.5, 0.5), Vector2(4, 0.5)], -1.0, 0.1)
	ed.data.walls[0].material = "wall"
	ed.data.walls[3].material = "wall_green"
	for p in [Vector2(-2.5, -3), Vector2(2.75, -3), Vector2(-4, 0.5)]:
		ed.add_opening(p, "window")
	for p in [Vector2(-2.5, 3), Vector2(1.5, -1.0), Vector2(1.5, 1.6)]:
		ed.add_opening(p, "door")
	# Furniture.
	ed.add_item("rug", Vector2(-1.2, 0.6))
	ed.add_item("sofa", Vector2(-1.2, 1.9), 180.0)
	ed.add_item("coffee_table", Vector2(-1.2, 0.7))
	ed.add_item("tv_unit", Vector2(-1.2, -0.75))
	ed.add_item("dining", Vector2(-2.6, -1.9), 90.0)
	ed.add_item("bookshelf", Vector2(1.2, 0.6), -90.0)
	ed.add_item("plant", Vector2(0.9, -2.6))
	ed.add_item("floor_lamp", Vector2(-3.5, 2.5))
	ed.add_item("pendant", Vector2(-2.6, -1.9))
	ed.add_item("bed", Vector2(2.9, -1.8), -90.0)
	ed.add_item("wardrobe", Vector2(3.7, -0.9), -90.0)
	ed.data.items[-1].params.width = 1.4
	ed.add_item("bathtub", Vector2(3.15, 2.55), 180.0)
	ed.add_item("toilet", Vector2(3.65, 1.05), -90.0)
	ed.add_item("vanity", Vector2(1.95, 1.05), 90.0)
	ed.data.items[-1].params.width = 0.8
	ed.set_spawn(Vector2(-0.2, 0.6), 90.0)
	ed._sync_controls()
	var id: String = await ed.save()
	print("editor_shot: saved %s" % id)

	# The editor: plan picture under the traced walls, the sofa selected.
	ed.set_tool(MapEditor.Tool.SELECT)
	ed.sel = {"kind": "item", "i": 1}
	ed._build_props()
	ed.fit_view()
	for f in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir + "/editor_0.png")
	# The same without the picture, the furniture tool picked.
	ed.data.editor.underlay.opacity = 0.0
	ed.sel = {}
	ed._build_props()
	ed._place_id = "armchair"
	ed.set_tool(MapEditor.Tool.FURNITURE)
	ed._mouse = Vector2(-2.9, 1.2)
	ed._place_yaw = 135.0
	ed._canvas.queue_redraw()
	for f in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir + "/editor_1.png")
	ed.visible = false

	# The flat in 3D, as the game draws it.
	var root3d := Node3D.new()
	root.add_child(root3d)
	var map := World.get_map(id)
	World.build(root3d, map)
	var cam := Camera3D.new()
	root3d.add_child(cam)
	cam.current = true
	cam.fov = 120.0
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	cam.near = 0.01
	var views := [[Vector3(-0.2, 1.1, 0.6), Vector3(-2.5, 0.6, -1.6)], [Vector3(-3.4, 1.4, -2.4), Vector3(0.5, 0.6, 1.5)],
		[Vector3(2.2, 1.4, 0.1), Vector3(3.3, 0.5, -2.2)]]
	for i in views.size():
		cam.position = views[i][0]
		cam.look_at(views[i][1], Vector3.UP)
		for f in 20:
			await process_frame
		root.get_viewport().get_texture().get_image().save_png("%s/editor_flat_%d.png" % [dir, i])
	print("editor_shot: done, %d collision shapes" % map.boxes.size())
	DirAccess.remove_absolute(FpvMap.user_path(id))
	quit()


func _px(p: Vector2) -> Vector2:
	return (p - ORIGIN) * PX_PER_M


## An agent-style plan: white paper, black walls with gaps for doors, thin window marks.
func _plan_picture() -> Image:
	var img := Image.create(int(9 * PX_PER_M), int(7 * PX_PER_M), false, Image.FORMAT_RGB8)
	img.fill(Color(0.97, 0.96, 0.93))
	var ink := Color(0.1, 0.1, 0.1)
	var t := 0.14 * PX_PER_M
	var walls := [[Vector2(-4, -3), Vector2(4, -3)], [Vector2(4, -3), Vector2(4, 3)], [Vector2(4, 3), Vector2(-4, 3)],
		[Vector2(-4, 3), Vector2(-4, -3)], [Vector2(1.5, -3), Vector2(1.5, 3)], [Vector2(1.5, 0.5), Vector2(4, 0.5)]]
	for w in walls:
		var a := _px(w[0])
		var b := _px(w[1])
		img.fill_rect(Rect2i(Rect2(a.min(b) - Vector2(t, t) / 2, (b - a).abs() + Vector2(t, t))), ink)
	var paper := Color(0.97, 0.96, 0.93)
	var blue := Color(0.35, 0.55, 0.8)
	# Door gaps and window marks.
	for d in [[Vector2(-3.0, 3), true], [Vector2(1.5, -1.5), false], [Vector2(1.5, 1.1), false]]:
		var c := _px(d[0])
		var r := Rect2(c - Vector2(0, t), Vector2(PX_PER_M, 2 * t)) if d[1] else Rect2(c - Vector2(t, 0), Vector2(2 * t, PX_PER_M))
		img.fill_rect(Rect2i(r), paper)
	for wdw in [[Vector2(-3.1, -3), true], [Vector2(2.15, -3), true], [Vector2(-4, -0.1), false]]:
		var c := _px(wdw[0])
		var r := Rect2(c - Vector2(0, t / 2), Vector2(1.2 * PX_PER_M, t)) if wdw[1] else Rect2(c - Vector2(t / 2, 0), Vector2(t, 1.2 * PX_PER_M))
		img.fill_rect(Rect2i(r), paper)
		img.fill_rect(Rect2i(r.grow(-t * 0.3)), blue)
	# Fixed kitchen and bath outlines, like agent plans draw them.
	for rr in [Rect2(-4, -0.6, 0.6, 2.4), Rect2(2.4, 2.2, 1.6, 0.8)]:
		var a := _px(rr.position)
		var s: Vector2 = rr.size * PX_PER_M
		img.fill_rect(Rect2i(Rect2(a, Vector2(s.x, 2))), ink)
		img.fill_rect(Rect2i(Rect2(a + Vector2(0, s.y), Vector2(s.x, 2))), ink)
		img.fill_rect(Rect2i(Rect2(a, Vector2(2, s.y))), ink)
		img.fill_rect(Rect2i(Rect2(a + Vector2(s.x, 0), Vector2(2, s.y))), ink)
	return img
