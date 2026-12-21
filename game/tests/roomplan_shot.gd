extends SceneTree
## Screenshots of a RoomPlan scan imported into the map editor (tests/data/roomplan_room.json,
## or FPV_SCAN=/path/to/scan.json or .zip): the plan in the editor and a view in 3D.
##   FPV_SHOT_DIR=/tmp/shots godot --path game -s res://tests/roomplan_shot.gd
## Needs a renderer (not --headless).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_environment("FPV_SHOT_DIR") if OS.get_environment("FPV_SHOT_DIR") != "" else "/tmp"
	var scan := OS.get_environment("FPV_SCAN")
	if scan == "":
		scan = ProjectSettings.globalize_path("res://tests/data/roomplan_room.json")
	var r := FpvMap.import_file(scan)
	if not r.ok:
		print("roomplan_shot: %s" % r.error)
		quit(1)
		return
	print("roomplan_shot: imported %s %s" % [r.id, r.warnings])
	var ed := MapEditor.new()
	root.add_child(ed)
	await process_frame
	ed.open(r.id)
	ed.set_tool(MapEditor.Tool.SELECT)
	ed.fit_view()
	for f in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir + "/roomplan_editor.png")
	ed.visible = false

	var root3d := Node3D.new()
	root.add_child(root3d)
	var map := World.get_map(r.id)
	World.build(root3d, map)
	var cam := Camera3D.new()
	root3d.add_child(cam)
	cam.current = true
	cam.fov = 110.0
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	cam.near = 0.01
	var views := [[map.spawn + Vector3(0, 1.0, 0), Vector3(-1.2, 0.5, -0.6)], [Vector3(2.2, 2.2, -1.8), Vector3(-1.0, 0.4, 1.0)]]
	for i in views.size():
		cam.position = views[i][0]
		cam.look_at(views[i][1], Vector3.UP)
		for f in 20:
			await process_frame
		root.get_viewport().get_texture().get_image().save_png("%s/roomplan_3d_%d.png" % [dir, i])
	print("roomplan_shot: done, %d collision shapes" % map.boxes.size())
	DirAccess.remove_absolute(FpvMap.user_path(r.id))
	quit()
