extends SceneTree
## Renders a map from a few FPV views to PNGs, without the simulator (no extension needed).
##   FPV_MAP=living_room FPV_SHOT_DIR=/tmp/shots godot --path game -s res://tests/map_shot.gd
## Needs a renderer (not --headless). Views: position, look-at, roll in degrees.

const VIEWS := {
	"living_room": [
		[Vector3(1.9, 1.15, -1.5), Vector3(-0.6, 0.55, 1.3), -8.0],
		[Vector3(-2.3, 1.25, 1.9), Vector3(1.2, 0.75, -1.6), 12.0],
		[Vector3(0.6, 0.95, 0.2), Vector3(-1.9, 0.75, -1.3), -18.0],
	],
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var map_name := OS.get_environment("FPV_MAP") if OS.get_environment("FPV_MAP") != "" else "living_room"
	var dir := OS.get_environment("FPV_SHOT_DIR") if OS.get_environment("FPV_SHOT_DIR") != "" else "/tmp"
	var root3d := Node3D.new()
	root.add_child(root3d)
	var map := World.get_map(map_name)
	var how := "plain"
	if map.has("detail"):
		how = World.build_detail(root3d, map)
	else:
		World.build(root3d, map)
	var cam := Camera3D.new()
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	cam.fov = 120.0
	cam.near = 0.01
	root3d.add_child(cam)
	cam.current = true
	var views: Array = VIEWS.get(map_name, [[Vector3(0, 1, 0), Vector3(0, 0.8, -3), 0.0]])
	for i in views.size():
		var v: Array = views[i]
		cam.position = v[0]
		cam.look_at(v[1], Vector3.UP)
		cam.rotate_object_local(Vector3.FORWARD, deg_to_rad(v[2]))
		for f in 30:
			await process_frame
		var path := "%s/%s_%d.png" % [dir, map_name, i]
		root.get_viewport().get_texture().get_image().save_png(path)
		print("map_shot: %s (%s) %s draw calls %d" % [path, how, map_name,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
	quit()
