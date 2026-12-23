extends SceneTree
## Pictures of a scanned home as it looks in the game: a room scan zip (FPV_SCAN) is
## imported like the map editor does, then drawn live and shot from above with the ceiling
## off (a view at an angle and one straight down) and from inside, at the biggest fitted
## pieces. Writes scan_view_*.png and one sheet of all of them, scan_view_sheet.png.
##   FPV_SCAN=/path/scan.zip FPV_SHOT_DIR=/tmp/shots godot --path game -s res://tests/scan_view.gd
## Needs a renderer (not --headless). The map is not kept in the player's maps.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_environment("FPV_SHOT_DIR") if OS.get_environment("FPV_SHOT_DIR") != "" else "/tmp"
	var scan := OS.get_environment("FPV_SCAN")
	var r := RoomPlanImport.read_file(scan, "Scan")
	if not r.ok:
		print("scan_view: %s" % r.error)
		quit(1)
		return
	for w in r.warnings:
		print("scan_view: warning: ", w)
	var d: Dictionary = r.data
	var world := FpvMap.to_world_map(d)
	var root3d := Node3D.new()
	root.add_child(root3d)
	var k := DetailKit.new(root3d, DetailKit.Mode.LIVE)
	FpvMap.build(k, d)
	var room := FpvMap.room_of(d)
	var size: Vector3 = room[0]
	var centre: Vector3 = room[1]
	# The ceiling off, so the rooms can be seen from above.
	var ceiling := []
	for ch in root3d.get_children():
		if ch is MeshInstance3D and ch.position.y > size.y - 0.01 and ch.mesh is BoxMesh and ch.mesh.size.x > 1.0:
			ceiling.append(ch)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	cam.near = 0.02
	cam.far = 200.0
	var shots := []
	# 1. From above at an angle, and straight down.
	for c in ceiling:
		c.visible = false
	var span := maxf(size.x, size.z)
	cam.fov = 55.0
	cam.position = centre + Vector3(0, span * 1.05, span * 0.55)
	cam.look_at(centre, Vector3.UP)
	shots.append(await _shot(dir, "overview"))
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = span * 1.08
	cam.position = centre + Vector3(0, size.y + 5.0, 0)
	cam.look_at(centre, Vector3.FORWARD)
	shots.append(await _shot(dir, "plan"))
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	for c in ceiling:
		c.visible = true
	# 2. Inside: the four biggest fitted pieces, seen from the room's middle side.
	var pieces := []
	for it in d.items:
		if it.id != "fitted" or it.params.kind in ["box", "cylinder", "ball"]:
			continue
		var kk := DetailKit.new()
		MapCatalogue.build(kk, it.id, FpvMap.v3(it.pos), it.yaw, it.params)
		var lo := Vector3.INF
		var hi := -Vector3.INF
		for b in kk.boxes:
			lo = lo.min(b[1].origin - b[0] / 2.0)
			hi = hi.max(b[1].origin + b[0] / 2.0)
		pieces.append([(hi.x - lo.x) * (hi.z - lo.z), (lo + hi) / 2.0, it.params.kind])
	pieces.sort_custom(func(a, b): return a[0] > b[0])
	cam.fov = 80.0
	var n := 0
	for p in pieces:
		if n >= 4:
			break
		var at: Vector3 = p[1]
		var away := Vector2(centre.x - at.x, centre.z - at.z)
		away = away.normalized() if away.length() > 0.3 else Vector2(0, 1)
		var eye := Vector3(at.x + away.x * 2.0, 1.5, at.z + away.y * 2.0)
		eye.x = clampf(eye.x, centre.x - size.x / 2.0 + 0.3, centre.x + size.x / 2.0 - 0.3)
		eye.z = clampf(eye.z, centre.z - size.z / 2.0 + 0.3, centre.z + size.z / 2.0 - 0.3)
		cam.position = eye
		cam.look_at(Vector3(at.x, 0.5, at.z), Vector3.UP)
		shots.append(await _shot(dir, "%d_%s" % [n, p[2]]))
		n += 1
	_sheet(shots, dir + "/scan_view_sheet.png")
	var fitted := 0
	var things := 0
	for it in d.items:
		if it.id == "fitted":
			if it.params.kind in ["box", "cylinder", "ball"]:
				things += 1
			else:
				fitted += 1
	print("scan_view: %d walls, %d pieces fitted, %d things lying around, %d catalogue pieces; room %.1f x %.1f m; %d collision shapes" % [
		d.walls.size(), fitted, things, d.items.size() - fitted - things, size.x, size.z, World.collision_boxes(world)[0].size()])
	quit()


func _shot(dir: String, name: String) -> Image:
	for f in 12:
		await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/scan_view_%s.png" % [dir, name])
	return img


## All pictures on one sheet, three across.
func _sheet(shots: Array, path: String) -> void:
	if shots.is_empty():
		return
	var w: int = shots[0].get_width() / 2
	var h: int = shots[0].get_height() / 2
	var cols := 3
	var rows := (shots.size() + cols - 1) / cols
	var sheet := Image.create(w * cols, h * rows, false, Image.FORMAT_RGB8)
	sheet.fill(Color(0.08, 0.08, 0.09))
	for i in shots.size():
		var s: Image = shots[i].duplicate()
		s.convert(Image.FORMAT_RGB8)
		s.resize(w, h)
		sheet.blit_rect(s, Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	sheet.save_png(path)
