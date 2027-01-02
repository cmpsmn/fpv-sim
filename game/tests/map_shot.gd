extends SceneTree
## Renders a map to PNGs, without the simulator (no extension needed): FPV views and a
## plan from above (ceilings cut away).
##   FPV_MAP=apartment FPV_SHOT_DIR=/tmp/shots godot --path game -s res://tests/map_shot.gd
## Needs a renderer (not --headless). A view: [position, look-at, roll in degrees]; a plan:
## ["plan", centre, width in metres, cut height].
## A map file: FPV_MAP_FILE=/path/x.fpvmap, with views as JSON in FPV_VIEWS:
##   [[[x, y, z], [x, y, z], roll], ["plan", [x, y, z], width, cut], ...]

const VIEWS := {
	"apartment": [
		[Vector3(1.9, 1.15, -1.5), Vector3(-0.6, 0.55, 1.3), -8.0],
		[Vector3(-1.0, 1.3, 0.8), Vector3(5.5, 0.8, -0.6), 10.0],
		[Vector3(-1.4, 1.2, 3.4), Vector3(0.0, 0.5, 6.6), -6.0],
		[Vector3(5.6, 1.3, 3.2), Vector3(7.5, 0.7, 6.8), 8.0],
		[Vector3(3.6, 1.6, 3.0), Vector3(3.4, 0.5, 7.0), 0.0],
		["plan", Vector3(3.0, 0, 2.5), 10.6, 2.55],
	],
	"park": [
		[Vector3(0, 1.6, 30), Vector3(0, 1.0, 0), -6.0],
		[Vector3(10, 2.5, -2), Vector3(18, 1.5, -6), 12.0],
		[Vector3(-10, 4.0, 0), Vector3(-16, 1.5, 6), -10.0],
		["plan", Vector3(0, 0, 0), 72.0, 1000.0],
	],
	"villa": [
		[Vector3(0, 1.8, -21.5), Vector3(0, 4.8, -4), 0.0],
		[Vector3(23, 3.5, 23), Vector3(0, 4.5, 8), -6.0],
		[Vector3(0.5, 1.4, -1.0), Vector3(0.0, 3.0, 7.9), 0.0],
		[Vector3(-5.0, 1.6, 0.6), Vector3(-14.0, 1.0, -3.0), -10.0],
		[Vector3(1.6, 6.2, -4.5), Vector3(-1.0, 4.0, 6.0), 8.0],
		[Vector3(5.2, 1.4, 0.8), Vector3(13.0, 0.8, -4.0), 6.0],
		[Vector3(20, 14, -60), Vector3(0, 0, -20), 0.0],
		["plan", Vector3(0, 0, 1), 31.0, 4.15],
		["plan", Vector3(0, 0, 1), 31.0, 8.05],
		["plan", Vector3(0, 0, -10), 96.0, 1000.0],
	],
	"penthouse": [
		[Vector3(-3.0, 23.4, 1.0), Vector3(-5.5, 22.8, -6.0), 0.0],
		[Vector3(1.0, 23.6, 2.0), Vector3(-2.0, 22.8, 5.5), -10.0],
		[Vector3(10, 24.5, -16), Vector3(-6, 22.6, -8), 12.0],
		[Vector3(-14, 25, -15), Vector3(40, 18, -45), -8.0],
		[Vector3(-30, 8, -25), Vector3(0, 18, 0), 15.0],
		["plan", Vector3(0, 0, 0), 36.0, 25.35],
		["plan", Vector3(0, 0, 0), 172.0, 1000.0],
	],
	"living_room": [
		[Vector3(1.9, 1.15, -1.5), Vector3(-0.6, 0.55, 1.3), -8.0],
	],
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var map_name := OS.get_environment("FPV_MAP") if OS.get_environment("FPV_MAP") != "" else "apartment"
	var dir := OS.get_environment("FPV_SHOT_DIR") if OS.get_environment("FPV_SHOT_DIR") != "" else "/tmp"
	var root3d := Node3D.new()
	root.add_child(root3d)
	var map := World.get_map(map_name)
	var views: Array = VIEWS.get(map_name, [[Vector3(0, 1, 0), Vector3(0, 0.8, -3), 0.0]])
	var file := OS.get_environment("FPV_MAP_FILE")
	if file != "":
		var r := FpvMap.read_file(file)
		if not r.ok:
			push_error(r.error)
			quit(1)
			return
		map = FpvMap.to_world_map(r.data)
		map_name = FpvMap.slug(r.data.title)
		views = []
		for v in JSON.parse_string(OS.get_environment("FPV_VIEWS")):
			if v[0] is String:
				views.append(["plan", FpvMap.v3(v[1]), float(v[2]), float(v[3])])
			else:
				views.append([FpvMap.v3(v[0]), FpvMap.v3(v[1]), float(v[2])])
	var how := "plain"
	if map.has("detail"):
		how = World.build_detail(root3d, map)
	else:
		World.build(root3d, map)
	var cam := Camera3D.new()
	root3d.add_child(cam)
	cam.current = true
	var only := OS.get_environment("FPV_SHOT_ONLY")
	for i in views.size():
		if only != "" and not str(i) in only.split(","):
			continue
		var v: Array = views[i]
		cam.transform = Transform3D.IDENTITY
		var hidden: Array = []
		if v[0] is String:
			# A plan: from high above, anything starting above the cut (ceilings, roofs) hidden.
			for n in root3d.find_children("*", "MeshInstance3D", true, false):
				var mi := n as MeshInstance3D
				if mi.visible and (mi.global_transform * mi.get_aabb()).position.y >= v[3]:
					mi.visible = false
					hidden.append(mi)
			for we in root3d.find_children("*", "WorldEnvironment", true, false):
				(we as WorldEnvironment).environment.fog_enabled = false
			cam.projection = Camera3D.PROJECTION_ORTHOGONAL
			cam.keep_aspect = Camera3D.KEEP_HEIGHT
			cam.size = v[2]
			cam.near = 0.05
			cam.far = 2000.0
			cam.position = v[1] + Vector3(0, v[3] + 200.0, 0)
			cam.rotation_degrees = Vector3(-90, 0, 0)
		else:
			for we in root3d.find_children("*", "WorldEnvironment", true, false):
				(we as WorldEnvironment).environment.fog_enabled = map.get("outdoor", false)
			cam.projection = Camera3D.PROJECTION_PERSPECTIVE
			cam.keep_aspect = Camera3D.KEEP_WIDTH
			cam.fov = 120.0
			cam.near = 0.01
			cam.far = 4000.0
			cam.position = v[0]
			cam.look_at(v[1], Vector3.UP)
			cam.rotate_object_local(Vector3.FORWARD, deg_to_rad(v[2]))
		for f in 20:
			await process_frame
		var path := "%s/%s_%d.png" % [dir, map_name, i]
		root.get_viewport().get_texture().get_image().save_png(path)
		for mi in hidden:
			mi.visible = true
		print("map_shot: %s (%s) draw calls %d, boxes %d" % [path, how,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), map.boxes.size()])
	quit()
