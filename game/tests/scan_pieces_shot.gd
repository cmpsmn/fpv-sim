extends SceneTree
## Review sheet of every clean piece a scan can turn into (ScanPieces): each kind at a
## typical scanned size and colour, in a row against a back wall, from the front.
##   FPV_SHOT_DIR=/tmp/shots godot --path game -s res://tests/scan_pieces_shot.gd
## Needs a renderer (not --headless).

const PIECES := [
	["sofa", "", Vector3(2.1, 0.82, 0.92), [0.35, 0.4, 0.5]],
	["sofa", "armchair", Vector3(0.85, 0.8, 0.85), [0.55, 0.3, 0.25]],
	["chair", "", Vector3(0.45, 0.92, 0.5), [0.85, 0.85, 0.82]],
	["table", "", Vector3(1.6, 0.75, 0.9), [0.62, 0.45, 0.3]],
	["table", "round", Vector3(0.9, 0.74, 0.9), [0.9, 0.9, 0.88]],
	["table", "coffee", Vector3(1.1, 0.42, 0.6), [0.3, 0.22, 0.15]],
	["cabinet", "", Vector3(1.6, 0.8, 0.45), [0.93, 0.93, 0.9]],
	["cabinet", "", Vector3(1.0, 2.1, 0.6), [0.55, 0.42, 0.3]],
	["cabinet", "drawers", Vector3(0.8, 0.9, 0.45), [0.4, 0.45, 0.5]],
	["shelf", "", Vector3(0.9, 1.9, 0.35), [0.95, 0.95, 0.93]],
	["tv", "", Vector3(1.3, 0.75, 0.08), [0.05, 0.05, 0.05]],
	["counter", "sink", Vector3(1.2, 0.9, 0.6), [0.95, 0.95, 0.93]],
	["counter", "stove", Vector3(0.6, 0.9, 0.6), [0.95, 0.95, 0.93]],
	["counter", "oven", Vector3(0.6, 0.9, 0.6), [0.95, 0.95, 0.93]],
	["counter", "dishwasher", Vector3(0.6, 0.9, 0.6), [0.95, 0.95, 0.93]],
	["fridge", "", Vector3(0.6, 1.85, 0.65), [0.8, 0.8, 0.8]],
	["washer", "", Vector3(0.6, 0.85, 0.6), [0.95, 0.95, 0.95]],
	["bed", "", Vector3(1.6, 0.5, 2.05), [0.6, 0.6, 0.62]],
	["bathtub", "", Vector3(1.7, 0.55, 0.75), [0.95, 0.95, 0.95]],
	["toilet", "", Vector3(0.4, 0.75, 0.65), [0.95, 0.95, 0.95]],
	["basin", "", Vector3(0.5, 0.85, 0.4), [0.95, 0.95, 0.95]],
	["cabinet", "open", Vector3(0.45, 0.6, 0.38), [0.93, 0.93, 0.91]],
	["table", "desk", Vector3(1.6, 0.74, 0.75), [0.8, 0.66, 0.48]],
	["box", "", Vector3(0.4, 0.3, 0.3), [0.55, 0.36, 0.2]],
	["cylinder", "", Vector3(0.25, 0.4, 0.25), [0.2, 0.5, 0.3]],
	["ball", "", Vector3(0.22, 0.22, 0.22), [0.95, 0.45, 0.1]],
]


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_environment("FPV_SHOT_DIR") if OS.get_environment("FPV_SHOT_DIR") != "" else "/tmp"
	var d := FpvMap.blank("Pieces")
	d.surfaces.floor = "floor_oak"
	var x := 0.0
	var spots := []
	for p in PIECES:
		var w: float = maxf(p[2].x, p[2].z)
		x += w / 2.0 + 0.35
		var params := {"kind": p[0], "style": p[1], "w": p[2].x, "h": p[2].y, "d": p[2].z, "tint": p[3],
			"y": 0.9 if p[0] == "tv" else 0.0}
		d.items.append({"id": "fitted", "pos": [x, 0.0, 0.0], "yaw": 0.0, "params": params})
		spots.append(x)
		x += w / 2.0 + 0.35
	d.walls.append({"a": [0.0, -1.3], "b": [x, -1.3], "height": 2.6, "openings": [], "material": "wall"})
	var root3d := Node3D.new()
	root.add_child(root3d)
	var k := DetailKit.new(root3d, DetailKit.Mode.LIVE)
	FpvMap.build(k, FpvMap.clean(d))
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	cam.fov = 50.0
	var shots := []
	# Four pictures along the row, from the front and a little above.
	var n := 8
	for i in n:
		var cx := x * (i + 0.5) / n
		cam.position = Vector3(cx, 1.7, 3.6)
		cam.look_at(Vector3(cx, 0.6, -0.2), Vector3.UP)
		for f in 12:
			await process_frame
		var img := root.get_viewport().get_texture().get_image()
		img.save_png("%s/pieces_%d.png" % [dir, i])
		shots.append(img)
	var w2: int = shots[0].get_width() / 2
	var h2: int = shots[0].get_height() / 2
	var sheet := Image.create(w2 * 2, h2 * 4, false, Image.FORMAT_RGB8)
	for i in shots.size():
		var s: Image = shots[i]
		s.convert(Image.FORMAT_RGB8)
		s.resize(w2, h2)
		sheet.blit_rect(s, Rect2i(0, 0, w2, h2), Vector2i((i % 2) * w2, (i / 2) * h2))
	sheet.save_png("%s/pieces_sheet.png" % dir)
	print("pieces: %d kinds" % PIECES.size())
	quit()
