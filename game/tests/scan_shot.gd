extends SceneTree
## Pictures of the scan refinement: the synthetic capture (tests/scan_synth.gd), or
## FPV_SCAN=/path/to/capture.zip, imported. For each view one picture of the scan's points
## (what the iPhone saw) and one of the fitted map, plus the editor's plan.
##   FPV_SHOT_DIR=/tmp/shots godot --path game -s res://tests/scan_shot.gd
## Needs a renderer (not --headless).

const Synth := preload("res://tests/scan_synth.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_environment("FPV_SHOT_DIR") if OS.get_environment("FPV_SHOT_DIR") != "" else "/tmp"
	var scan := OS.get_environment("FPV_SCAN")
	if scan == "":
		Synth.new().write_zip("user://scan_shot.zip")
		scan = ProjectSettings.globalize_path("user://scan_shot.zip")
	var r := FpvMap.import_file(scan)
	if not r.ok:
		print("scan_shot: %s" % r.error)
		quit(1)
		return
	for e in r.report:
		print("scan_shot: ", e)
	var ed := MapEditor.new()
	root.add_child(ed)
	await process_frame
	ed.open(r.id)
	ed.set_tool(MapEditor.Tool.SELECT)
	ed.fit_view()
	for f in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir + "/scan_editor.png")
	ed.visible = false

	# The scan's own points, in the map frame (the same as the import uses).
	var raw := RoomPlanImport.read_file(scan, "", false)
	var cloud := _cloud(scan)
	var root3d := Node3D.new()
	root.add_child(root3d)
	var map := World.get_map(r.id)
	World.build(root3d, map)
	var pts := MeshInstance3D.new()
	pts.mesh = cloud
	var pm := StandardMaterial3D.new()
	pm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pm.vertex_color_use_as_albedo = true
	pm.use_point_size = true
	pm.point_size = 3.0
	pts.material_override = pm
	var pts_root := Node3D.new()
	root.add_child(pts_root)
	pts_root.add_child(pts)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	cam.fov = 75.0
	cam.near = 0.01
	var views := [[Vector3(2.2, 1.9, 1.8), Vector3(-0.4, 0.3, -0.4)], [Vector3(-2.2, 1.6, 1.8), Vector3(-0.6, 0.4, -1.0)],
		[Vector3(1.6, 1.25, -0.4), Vector3(0.3, 0.55, 0.8)]]
	for i in views.size():
		cam.position = views[i][0]
		cam.look_at(views[i][1], Vector3.UP)
		root3d.visible = true
		pts_root.visible = false
		for f in 20:
			await process_frame
		root.get_viewport().get_texture().get_image().save_png("%s/scan_fit_%d.png" % [dir, i])
		root3d.visible = false
		pts_root.visible = true
		for f in 6:
			await process_frame
		root.get_viewport().get_texture().get_image().save_png("%s/scan_points_%d.png" % [dir, i])
	print("scan_shot: done (%s)" % raw.get("error", ""))
	DirAccess.remove_absolute(FpvMap.user_path(r.id))
	quit()


## The capture's mesh points in the map frame, as a point mesh with their colours.
func _cloud(zip_path: String) -> ArrayMesh:
	var zip := ZIPReader.new()
	zip.open(zip_path)
	var mesh := ScanMesh.new()
	var room = null
	for n in zip.get_files():
		if n.get_file() == "mesh.ply":
			mesh.parse(zip.read_file(n))
		elif n.get_file() == "room.json":
			room = JSON.parse_string(zip.read_file(n).get_string_from_utf8())
	zip.close()
	var xf: Transform3D = RoomPlanImport.from_scan(room).xf
	var pos: PackedVector3Array = xf * mesh.positions
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	# Leave the ceiling out so the room can be seen from above.
	var keep := PackedVector3Array()
	var cols := PackedColorArray()
	for i in pos.size():
		if pos[i].y < 2.3:
			keep.append(pos[i])
			cols.append(mesh.colors[i])
	arrays[Mesh.ARRAY_VERTEX] = keep
	arrays[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arrays)
	return am
