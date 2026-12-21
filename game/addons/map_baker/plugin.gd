@tool
extends EditorPlugin
## Bakes the detailed maps (scripts/bake_maps.sh). Runs only when the editor starts with
## FPV_BAKE_MAPS set, then quits; otherwise it does nothing.
##
## For each detailed map: make its textures (res://maps/textures/), build the scene with a
## DetailKit in bake mode (lightmap UVs, static lights), save it, open it, press the
## editor's own "Bake Lightmaps" button (Godot has no script call for a bake), then store
## the lightmap inside a .res as BC6H so no import step is needed, and stamp the scene
## with the layout it was baked from.

## The detailed maps to bake; FPV_BAKE_ONLY=villa,park bakes just those.
const MAPS := ["apartment", "villa", "park", "penthouse"]
## Lightmap texel size (m) per map: coarser for the big houses so the bake stays small.
const TEXEL := {"apartment": 0.04, "villa": 0.08, "park": 0.2, "penthouse": 0.06, "living_room": 0.03}


func _enter_tree() -> void:
	if OS.get_environment("FPV_BAKE_MAPS") == "":
		return
	# Start once the editor has settled: its first file scans reload scripts, which cancels
	# any coroutine that's waiting. A timer survives reloads.
	var timer := Timer.new()
	timer.wait_time = 1.0
	timer.timeout.connect(_tick)
	add_child(timer)
	timer.start()


var _quiet := 0
var _started := false


func _tick() -> void:
	if _started:
		return
	_quiet = 0 if EditorInterface.get_resource_filesystem().is_scanning() else _quiet + 1
	if _quiet >= 8:
		_started = true
		_run()


func _run() -> void:
	var ok := true
	print("map_baker: start")
	if OS.get_environment("FPV_BAKE_SKIP_TEXTURES") == "":
		print("map_baker: textures")
		MapTextures.make_all(DetailKit.TEXTURE_DIR)
	var only := OS.get_environment("FPV_BAKE_ONLY")
	for name in (only.split(",") if only != "" else MAPS):
		var t := Time.get_ticks_msec()
		var err := await _bake(name)
		print("map_baker: %s %s in %.1f s" % [name, "OK" if err == "" else "FAILED: " + err,
			(Time.get_ticks_msec() - t) / 1000.0])
		ok = ok and err == ""
	get_tree().quit(0 if ok else 1)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _bake(name: String) -> String:
	var map := World.get_map(name)
	var path := World.baked_path(name)
	var base := path.get_basename()
	# 1. Build and save the scene.
	var root := Node3D.new()
	root.name = name.to_pascal_case()
	var k := DetailKit.new(root, DetailKit.Mode.BAKE)
	if name == "living_room":
		LivingRoom.build(k)
	else:
		World.detail_script(name).build(k)
	var outdoor: bool = map.get("outdoor", false)
	# Join the shapes into a few hundred meshes (one per material and grid square), then
	# give the joined meshes lightmap UVs.
	k.merge(20.0 if outdoor else 8.0)
	var texel: float = TEXEL.get(name, 0.05)
	var unwrapped := {}
	for n in root.get_children():
		var mi := n as MeshInstance3D
		if mi and mi.gi_mode == GeometryInstance3D.GI_MODE_STATIC and mi.mesh is ArrayMesh:
			if not unwrapped.has(mi.mesh):
				(mi.mesh as ArrayMesh).lightmap_unwrap(Transform3D.IDENTITY, texel)
				unwrapped[mi.mesh] = true
		if mi and mi.material_override and (mi.material_override as StandardMaterial3D).emission_enabled \
				and mi.mesh.get_aabb().size.length() > 5.0:
			mi.gi_lightmap_texel_scale = 0.05  # the big sky panel: light, not detail
	var lm := LightmapGI.new()
	lm.name = "LightmapGI"
	lm.quality = LightmapGI.BAKE_QUALITY_HIGH
	lm.bounces = 3
	lm.interior = not outdoor
	lm.use_denoiser = true
	lm.environment_mode = LightmapGI.ENVIRONMENT_MODE_SCENE if outdoor else LightmapGI.ENVIRONMENT_MODE_DISABLED
	lm.max_texture_size = 4096
	root.add_child(lm)
	_own(root, root)
	root.set_meta("layout_stamp", World.detail_stamp(map))
	for f in [path, base + ".exr", base + ".exr.import", base + ".lmbake", base + "_light.res"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	var ps := PackedScene.new()
	ps.pack(root)
	if ResourceSaver.save(ps, path, ResourceSaver.FLAG_COMPRESS) != OK:
		return "can't save " + path
	root.free()
	print("map_baker: %s scene saved, %d collision boxes" % [name, map.boxes.size()])
	# 2. Open it and press "Bake Lightmaps".
	EditorInterface.open_scene_from_path(path)
	await _frames(10)
	var er := EditorInterface.get_edited_scene_root()
	if not er or er.scene_file_path != path:
		return "scene didn't open"
	var lmn: LightmapGI = er.get_node("LightmapGI")
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(lmn)
	EditorInterface.edit_node(lmn)
	await _frames(10)
	var button := _find_button(EditorInterface.get_base_control(), "Bake Lightmaps")
	if not button:
		return "no Bake Lightmaps button"
	print("map_baker: baking")
	button.pressed.emit()
	await _frames(3)
	# Without a saved light data resource the editor asks where to put it.
	var fd := _find_file_dialog(get_tree().root)
	if fd:
		fd.hide()
		fd.file_selected.emit(base + ".lmbake")
	await _frames(3)
	var data: LightmapGIData = lmn.light_data
	if not data or data.get_lightmap_textures().is_empty():
		return "bake produced no lightmap"
	# 3. Keep the lightmap inside the repo as BC6H, no import step.
	var arrays: Array[TextureLayered] = []
	var bytes := 0
	for tex in data.get_lightmap_textures():
		var layers: Array[Image] = []
		for i in (tex as TextureLayered).get_layers():
			var img := (tex as TextureLayered).get_layer_data(i)
			img.decompress()
			if img.get_format() != Image.FORMAT_RGBAH:
				img.convert(Image.FORMAT_RGBAH)
			img.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC)
			bytes += img.get_data_size()
			layers.append(img)
		var arr := Texture2DArray.new()
		arr.create_from_images(layers)
		arrays.append(arr)
	data.set_lightmap_textures(arrays)
	print("map_baker: %s lightmap %d layer(s), %.1f MB" % [name, arrays[0].get_layers(), bytes / 1048576.0])
	if ResourceSaver.save(data, base + "_light.res") != OK:
		return "can't save the lightmap"
	lmn.light_data = load(base + "_light.res")
	var out := PackedScene.new()
	out.pack(er)
	if ResourceSaver.save(out, path, ResourceSaver.FLAG_COMPRESS) != OK:
		return "can't save the baked scene"
	for f in [base + ".exr", base + ".exr.import", base + ".lmbake"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	return ""


func _own(n: Node, owner_: Node) -> void:
	for c in n.get_children():
		c.owner = owner_
		_own(c, owner_)


func _find_button(n: Node, text: String) -> Button:
	if n is Button and (n as Button).text == text:
		return n
	for c in n.get_children(true):
		var r := _find_button(c, text)
		if r:
			return r
	return null


func _find_file_dialog(n: Node) -> EditorFileDialog:
	if n is EditorFileDialog and (n as Window).visible:
		return n
	for c in n.get_children(true):
		var r := _find_file_dialog(c)
		if r:
			return r
	return null
