extends SceneTree
## Renders every built furniture model (res://assets/models) for review: one image per
## model, the model on the left and its collision hulls (red) on the right, seen from the
## front-right (the model should face the camera, +z).
##   FPV_SHOT_DIR=/tmp/models godot --path game --rendering-driver vulkan -s res://tests/model_sheet.gd

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_environment("FPV_SHOT_DIR") if OS.get_environment("FPV_SHOT_DIR") != "" else "/tmp/models"
	DirAccess.make_dir_recursive_absolute(dir)
	root.size = Vector2i(800, 450)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.93, 0.93, 0.92)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.75, 0.78)
	env.environment.ambient_light_energy = 0.6
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var hull_mat := StandardMaterial3D.new()
	hull_mat.albedo_color = Color(0.85, 0.25, 0.2)
	hull_mat.roughness = 0.8
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.8, 0.8, 0.78)
	var only := OS.get_environment("FPV_MODEL_ONLY").split(",", false)
	for f in DirAccess.get_files_at(DetailKit.MODEL_DIR):
		if not f.ends_with(".res"):
			continue
		var piece := f.get_basename()
		if not only.is_empty() and not only.has(piece):
			continue
		var mesh := DetailKit.model_mesh(piece)
		var holder := Node3D.new()
		root.add_child(holder)
		var sz := mesh.get_aabb().size
		var gap := sz.x * 0.6 + 0.3
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.position.x = -gap
		holder.add_child(mi)
		var hulls := Node3D.new()
		hulls.position.x = gap
		holder.add_child(hulls)
		for h in mesh.get_meta("hulls", []):
			var hm := MeshInstance3D.new()
			hm.mesh = _hull_mesh(h)
			hm.material_override = hull_mat
			hulls.add_child(hm)
		var fl := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(gap * 2 + sz.x + 2, sz.z + 3)
		fl.mesh = pm
		fl.material_override = floor_mat
		holder.add_child(fl)
		var cam := Camera3D.new()
		cam.fov = 40
		var span := maxf(gap * 2 + sz.x, sz.y * 1.9)
		var target := Vector3(0, sz.y * 0.45, 0)
		cam.position = target + Vector3(0.35, 0.45, 1.0).normalized() * span * 1.45
		holder.add_child(cam)
		cam.look_at(target)
		cam.current = true
		for i in 6:
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_jpg(dir.path_join(piece + ".jpg"), 0.85)
		print("model_sheet: %s (%d hulls)" % [piece, mesh.get_meta("hulls", []).size()])
		holder.queue_free()
		await process_frame
	quit()


## A solid mesh of a convex point set (Godot's own hull helper).
func _hull_mesh(pts: PackedVector3Array) -> Mesh:
	# Every triangle of points whose plane has all the points on one side is a face
	# (hulls have at most 32 points, so the brute force is quick).
	var tris := PackedVector3Array()
	var n := pts.size()
	for a in n:
		for b in range(a + 1, n):
			for c in range(b + 1, n):
				var pl := Plane(pts[a], pts[b], pts[c])
				if pl.normal.length_squared() < 0.5:
					continue
				var pos := 0
				var neg := 0
				for q in pts:
					var d := pl.distance_to(q)
					if d > 1e-4:
						pos += 1
					elif d < -1e-4:
						neg += 1
				if pos == 0 or neg == 0:
					var flip := pos > 0
					if flip:
						tris.append_array([pts[a], pts[c], pts[b]])
					else:
						tris.append_array([pts[a], pts[b], pts[c]])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = tris
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.generate_normals()
	return st.commit()
