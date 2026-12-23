class_name MapEditor
extends PanelContainer
## Floor plan map editor: put a floor plan picture under the grid, set its scale from one
## length you know, trace the walls, cut doors and windows into them, furnish the rooms
## from the catalogue, set where the drone starts, and fly it. Maps are saved as .fpvmap
## files in user://maps (FpvMap) and can be exported to share, or imported.
##
## Mouse: left click uses the tool, right or middle drag pans, wheel zooms.
## Keys: V select, W walls, D door, N window, F furniture, S start point, K scale,
##   I move the plan image, Q/E turn 15° (R 90°), Delete removes, Ctrl+Z/Ctrl+Y undo/redo,
##   Ctrl+S save, Esc ends a wall or closes. Alt: no snapping. Shift: walls at 15° steps.

signal fly_requested(map_id: String)
signal closed

enum Tool { SELECT, WALL, DOOR, WINDOW, FURNITURE, SPAWN, SCALE, IMAGE }
const TOOL_NAMES := ["Select (V)", "Walls (W)", "Door (D)", "Window (N)", "Furniture (F)", "Start point (S)",
	"Set scale (K)", "Move plan image (I)"]
const TOOL_KEYS := [KEY_V, KEY_W, KEY_D, KEY_N, KEY_F, KEY_S, KEY_K, KEY_I]
const TOOL_HINTS := [
	"Click to pick a wall, door, window, piece of furniture or the start point; drag to move it. Wall ends drag on their own.",
	"Click to start a wall, click again for each corner. Double click, right click, Enter or Esc ends it. Shift: 15° steps.",
	"Click on a wall to put a door there.",
	"Click on a wall to put a window there.",
	"Pick a piece on the right, then click to place it. Q and E turn it, R by 90°.",
	"Click where the drone starts. Q and E turn it.",
	"Click both ends of something you know the length of (a door is often 0.9 to 1 m), then type its length.",
	"Drag the floor plan picture into place.",
]
const DOOR_W := 1.0
const DOOR_H := 2.1
const WINDOW := [1.2, 0.9, 2.1]  # width, sill, top
const SNAP := 0.05
const PICK_PX := 9.0
const GROUP_COLORS := {"Living": Color(0.55, 0.7, 0.95), "Dining and kitchen": Color(0.95, 0.75, 0.45),
	"Bedroom": Color(0.75, 0.6, 0.95), "Bathroom": Color(0.45, 0.85, 0.85), "Office": Color(0.8, 0.8, 0.55),
	"Lights": Color(1.0, 0.9, 0.4), "Garden": Color(0.45, 0.8, 0.45), "Race": Color(1.0, 0.4, 0.3),
	"Blocks": Color(0.75, 0.75, 0.75)}

var data: Dictionary = FpvMap.blank()
var map_id := ""  ## "user/<name>" once saved; "" for a new or copied map
var dirty := false
var tool := Tool.SELECT
var sel: Dictionary = {}  ## {kind: wall|opening|item|spawn, i, j}
var underlay: Image
var underlay_tex: ImageTexture

# View: plan point (x, z) -> screen = (p - cam) * zoom + canvas centre.
var cam := Vector2.ZERO
var zoom := 50.0  # pixels per metre

var _canvas: Control
var _status: Label
var _side: VBoxContainer
var _props: GridContainer
var _catalogue: Tree
var _title: LineEdit
var _outdoor: OptionButton
var _open_menu: MenuButton
var _tool_buttons: Array = []
var _opacity: HSlider
var _scale_dialog: ConfirmationDialog
var _scale_len: SpinBox
var _file_dialog: FileDialog
var _file_mode := ""
var _export_dialog: ConfirmationDialog
var _export_underlay: CheckBox

var _undo: Array = []
var _redo: Array = []
var _change_key := ""
var _change_time := 0
var _chain: Array = []  ## wall corners clicked so far (Vector2)
var _mouse := Vector2.ZERO  ## plan point under the mouse, snapped
var _mouse_raw := Vector2.ZERO
var _pan_from = null
var _drag = null  ## {start: Vector2, what: ..., before: data copy}
var _place_id := ""
var _place_yaw := 0.0
var _scale_pts: Array = []
var _outline_cache := {}
var _hide_underlay := false
var _building_props := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.07, 0.08, 0.1, 0.98)
	bg.set_content_margin_all(8)
	add_theme_stylebox_override("panel", bg)
	var root := VBoxContainer.new()
	add_child(root)

	# Top bar: file, plan image, map settings.
	var bar := HBoxContainer.new()
	root.add_child(bar)
	var name_label := Label.new()
	name_label.text = "Map editor"
	name_label.add_theme_font_size_override("font_size", 20)
	bar.add_child(name_label)
	_button(bar, "New", _on_new)
	_open_menu = MenuButton.new()
	_open_menu.text = "Open"
	_open_menu.flat = false
	_open_menu.about_to_popup.connect(_fill_open_menu)
	_open_menu.get_popup().id_pressed.connect(_on_open_pick)
	bar.add_child(_open_menu)
	_button(bar, "Save", _on_save)
	_button(bar, "Fly it", _on_fly)
	bar.add_child(VSeparator.new())
	_button(bar, "Floor plan picture…", func(): _pick_file("underlay"))
	var ol := Label.new()
	ol.text = "Picture"
	bar.add_child(ol)
	_opacity = HSlider.new()
	_opacity.min_value = 0.0
	_opacity.max_value = 1.0
	_opacity.step = 0.05
	_opacity.value = 0.6
	_opacity.custom_minimum_size.x = 80
	_opacity.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_opacity.value_changed.connect(func(v):
		if data.editor.has("underlay"):
			data.editor.underlay.opacity = v
		_canvas.queue_redraw())
	bar.add_child(_opacity)
	bar.add_child(VSeparator.new())
	_button(bar, "Import…", func(): _pick_file("import"))
	_button(bar, "Export…", _on_export)
	bar.add_child(VSeparator.new())
	_title = LineEdit.new()
	_title.custom_minimum_size.x = 200
	_title.placeholder_text = "Map name"
	_title.text_changed.connect(func(t):
		_begin_change("title")
		data.title = t.left(FpvMap.MAX_TEXT))
	bar.add_child(_title)
	_outdoor = OptionButton.new()
	_outdoor.add_item("Indoors")
	_outdoor.add_item("Outdoors")
	_outdoor.item_selected.connect(func(i):
		_begin_change("outdoor")
		data.outdoor = i == 1
		data.surfaces.floor = "grass" if data.outdoor else "floor"
		_canvas.queue_redraw())
	bar.add_child(_outdoor)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	_button(bar, "Close", _on_close)

	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(cols)

	# Tools.
	var tools := VBoxContainer.new()
	tools.custom_minimum_size.x = 170
	cols.add_child(tools)
	var group := ButtonGroup.new()
	for i in TOOL_NAMES.size():
		var b := Button.new()
		b.text = TOOL_NAMES[i]
		b.toggle_mode = true
		b.button_group = group
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(set_tool.bind(i))
		tools.add_child(b)
		_tool_buttons.append(b)
	_tool_buttons[0].button_pressed = true
	tools.add_child(HSeparator.new())
	_button(tools, "Undo (Ctrl+Z)", undo)
	_button(tools, "Redo (Ctrl+Y)", redo)
	_button(tools, "Fit view", fit_view)

	# The plan.
	_canvas = Control.new()
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.clip_contents = true
	_canvas.focus_mode = Control.FOCUS_CLICK
	_canvas.mouse_default_cursor_shape = Control.CURSOR_CROSS
	_canvas.draw.connect(_draw_plan)
	_canvas.gui_input.connect(_on_canvas_input)
	cols.add_child(_canvas)

	# Catalogue and properties.
	_side = VBoxContainer.new()
	_side.custom_minimum_size.x = 290
	cols.add_child(_side)
	_catalogue = Tree.new()
	_catalogue.hide_root = true
	_catalogue.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_catalogue.item_selected.connect(_on_catalogue_pick)
	_side.add_child(_catalogue)
	_fill_catalogue()
	var pt := Label.new()
	pt.text = "Selected"
	pt.add_theme_font_size_override("font_size", 16)
	_side.add_child(pt)
	var ps := ScrollContainer.new()
	ps.custom_minimum_size.y = 260
	ps.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_side.add_child(ps)
	_props = GridContainer.new()
	_props.columns = 2
	_props.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ps.add_child(_props)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_status)

	# Dialogs.
	_scale_dialog = ConfirmationDialog.new()
	_scale_dialog.title = "Set the scale"
	var sv := VBoxContainer.new()
	var sl := Label.new()
	sl.text = "How long is the line you drew, in reality?"
	sv.add_child(sl)
	_scale_len = SpinBox.new()
	_scale_len.min_value = 0.05
	_scale_len.max_value = 500
	_scale_len.step = 0.01
	_scale_len.value = 1.0
	_scale_len.suffix = "m"
	sv.add_child(_scale_len)
	_scale_dialog.add_child(sv)
	_scale_dialog.confirmed.connect(_apply_scale)
	_scale_dialog.canceled.connect(func(): _scale_pts.clear())
	add_child(_scale_dialog)
	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.file_selected.connect(_on_file)
	add_child(_file_dialog)
	_export_dialog = ConfirmationDialog.new()
	_export_dialog.title = "Export map"
	var ev := VBoxContainer.new()
	var el := Label.new()
	el.text = "Saves a .fpvmap file you can send to other pilots.\nIt holds the walls, furniture and start point."
	ev.add_child(el)
	_export_underlay = CheckBox.new()
	_export_underlay.text = "Include the floor plan picture (it shows your home's layout)"
	ev.add_child(_export_underlay)
	_export_dialog.add_child(ev)
	_export_dialog.confirmed.connect(func(): _pick_file("export"))
	add_child(_export_dialog)

	_sync_controls()
	set_tool(Tool.SELECT)


func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


# ---------------------------------------------------------------- open, save, fly

## Shows the editor with a map: a user map id, a built-in map file id (opened as a copy),
## or "" for a new map.
func open(id := "") -> void:
	visible = true
	if id == "":
		if data.walls.is_empty() and data.items.is_empty() and map_id == "":
			_new_map()
	else:
		load_map(id)
	fit_view()
	_canvas.grab_focus()


func _new_map() -> void:
	data = FpvMap.blank("My map")
	map_id = ""
	underlay = null
	underlay_tex = null
	dirty = false
	_after_load()


func load_map(id: String) -> bool:
	var path := FpvMap.user_path(id) if id.begins_with("user/") else FpvMap.BUILTIN_DIR.path_join(FpvMap.BUILTIN.get(id, ""))
	var r := FpvMap.read_file(path)
	if not r.ok:
		_say("Could not open the map: %s" % r.error)
		return false
	data = r.data
	map_id = id if id.begins_with("user/") else ""
	if map_id == "":
		data.title = "%s (copy)" % data.title
	underlay = r.images.get("underlay", null)
	underlay_tex = ImageTexture.create_from_image(underlay) if underlay else null
	dirty = false
	_after_load()
	if not r.warnings.is_empty():
		_say("; ".join(r.warnings))
	return true


func _after_load() -> void:
	_undo.clear()
	_redo.clear()
	_chain.clear()
	sel = {}
	_outline_cache.clear()
	_sync_controls()
	_build_props()
	fit_view()


func _sync_controls() -> void:
	if not _title:
		return
	_title.text = data.title
	_outdoor.select(1 if data.outdoor else 0)
	_opacity.value = data.editor.get("underlay", {}).get("opacity", 0.6)


## Saves to user://maps. Returns the map id, or "" when it failed.
func save() -> String:
	if map_id == "":
		map_id = FpvMap.new_user_id(data.title)
	var err := FpvMap.write_file(FpvMap.user_path(map_id), data, await _thumbnail(), underlay)
	if err != OK:
		_say("Could not save: %s" % error_string(err))
		return ""
	dirty = false
	_say("Saved %s" % data.title)
	return map_id


func _on_save() -> void:
	await save()


func _on_fly() -> void:
	var id: String = await save()
	if id != "":
		visible = false
		fly_requested.emit(id)


func _on_new() -> void:
	_new_map()


func _on_close() -> void:
	if dirty:
		await save()
	visible = false
	closed.emit()


func _fill_open_menu() -> void:
	var pm := _open_menu.get_popup()
	pm.clear()
	var i := 0
	for id in FpvMap.user_maps():
		pm.add_item(FpvMap.title_of(id), i)
		pm.set_item_metadata(pm.item_count - 1, id)
		i += 1
	if i > 0:
		pm.add_separator()
	for id in FpvMap.BUILTIN:
		pm.add_item("Copy of built-in: %s" % World.title(id), i)
		pm.set_item_metadata(pm.item_count - 1, id)
		i += 1


func _on_open_pick(pid: int) -> void:
	var pm := _open_menu.get_popup()
	var id: String = pm.get_item_metadata(pm.get_item_index(pid))
	if dirty:
		await save()
	load_map(id)


func _pick_file(mode: String) -> void:
	_file_mode = mode
	match mode:
		"underlay":
			_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			_file_dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg ; Floor plan pictures"])
			_file_dialog.title = "Floor plan picture"
		"import":
			_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			_file_dialog.filters = PackedStringArray(["*.fpvmap ; FPV maps",
				"*.json, *.zip ; iPhone room scans (RoomPlan)"])
			_file_dialog.title = "Import a map or a room scan"
		"export":
			_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			_file_dialog.filters = PackedStringArray(["*.fpvmap ; FPV maps"])
			_file_dialog.title = "Export the map"
			_file_dialog.current_file = FpvMap.slug(data.title) + ".fpvmap"
	if _file_dialog.current_dir == "" or _file_dialog.current_dir == "/":
		_file_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	_file_dialog.popup_centered_ratio(0.6)


func _on_file(path: String) -> void:
	match _file_mode:
		"underlay":
			set_underlay_file(path)
		"import":
			if path.get_extension().to_lower() == "zip":
				# A scan with its LiDAR mesh takes a while to fit: do it off the main thread.
				_say("Fitting the furniture and the things lying around to the scan…")
				WorkerThreadPool.add_task(func():
					var res := FpvMap.import_file(path)
					_after_import.call_deferred(res))
			else:
				_after_import(FpvMap.import_file(path))
		"export":
			export_to(path, _export_underlay.button_pressed)


func _after_import(r: Dictionary) -> void:
	if not r.ok:
		_say("Import failed: %s" % r.error)
		return
	load_map(r.id)
	var text := "Imported %s" % data.title
	var report: Array = r.get("report", [])
	if not report.is_empty():
		var pieces := 0
		var things := 0
		var kept := 0
		var sum := 0.0
		for e in report:
			if e.fit_cm < 0.0:
				kept += 1
				continue
			sum += e.fit_cm
			if e.label == "object":
				things += 1
			else:
				pieces += 1
		text += ": %d pieces fitted to the scan, %d things lying around" % [pieces, things]
		if pieces + things > 0:
			text += " (on average %.1f cm off)" % (sum / (pieces + things))
		if kept > 0:
			text += ", %d left as catalogue pieces" % kept
	if not r.warnings.is_empty():
		text += " (%s)" % "; ".join(r.warnings)
	_say(text)


func _on_export() -> void:
	_export_underlay.button_pressed = false
	_export_underlay.disabled = underlay == null
	_export_dialog.popup_centered()


## Writes the map to `path` for sharing; the floor plan picture only when asked.
func export_to(path: String, with_underlay := false) -> Error:
	if path.get_extension().to_lower() != FpvMap.EXT:
		path += "." + FpvMap.EXT
	var err := FpvMap.write_file(path, data, await _thumbnail(), underlay if with_underlay else null)
	_say("Exported to %s" % path if err == OK else "Export failed: %s" % error_string(err))
	return err


## A picture of the plan (without the floor plan picture) for the map list and sharing.
func _thumbnail() -> Image:
	if DisplayServer.get_name() == "headless" or not is_visible_in_tree() or _canvas.size.x < 8:
		return null
	_hide_underlay = true
	var keep := sel
	sel = {}
	_canvas.queue_redraw()
	await RenderingServer.frame_post_draw
	var shot := get_viewport().get_texture().get_image()
	_hide_underlay = false
	sel = keep
	_canvas.queue_redraw()
	var r := Rect2i(_canvas.get_global_rect())
	r = r.intersection(Rect2i(Vector2i.ZERO, shot.get_size()))
	if r.size.x < 8 or r.size.y < 8:
		return null
	return shot.get_region(r)


func set_underlay_file(path: String) -> bool:
	var ext := path.get_extension().to_lower()
	var bytes := FileAccess.get_file_as_bytes(path)
	var img := FpvMap.image_from_bytes(bytes, "png" if ext == "png" else "jpg")
	if img == null:
		_say("That picture could not be read (PNG or JPEG, up to %d px)" % FpvMap.MAX_IMAGE_PX)
		return false
	set_underlay(img)
	return true


## Puts a floor plan picture under the grid, about 12 m wide until the scale is set.
func set_underlay(img: Image) -> void:
	_push_undo()
	if img.get_width() > 4096 or img.get_height() > 4096:
		var f := 4096.0 / maxf(img.get_width(), img.get_height())
		img.resize(int(img.get_width() * f), int(img.get_height() * f), Image.INTERPOLATE_LANCZOS)
	underlay = img
	underlay_tex = ImageTexture.create_from_image(img)
	var mpp := 12.0 / img.get_width()
	data.editor.underlay = {"metres_per_px": mpp, "origin": [-6.0, snappedf(-img.get_height() * mpp / 2.0, 0.001)],
		"opacity": _opacity.value}
	dirty = true
	fit_view()
	set_tool(Tool.SCALE)
	_say("Now set the scale: click both ends of something you know the length of.")


# ---------------------------------------------------------------- undo

func _push_undo() -> void:
	_undo.append(data.duplicate(true))
	if _undo.size() > 200:
		_undo.pop_front()
	_redo.clear()
	_change_key = ""
	dirty = true


## Starts an edit from a property field: one undo step per field, however many keystrokes.
func _begin_change(key: String) -> void:
	var now := Time.get_ticks_msec()
	if key != _change_key or now - _change_time > 1500:
		_push_undo()
	_change_key = key
	_change_time = now
	dirty = true


func undo() -> void:
	if _undo.is_empty():
		return
	_redo.append(data.duplicate(true))
	data = _undo.pop_back()
	_after_undo()


func redo() -> void:
	if _redo.is_empty():
		return
	_undo.append(data.duplicate(true))
	data = _redo.pop_back()
	_after_undo()


func _after_undo() -> void:
	sel = {}
	_chain.clear()
	_change_key = ""
	_sync_controls()
	_build_props()
	_canvas.queue_redraw()


# ---------------------------------------------------------------- tools

func set_tool(t: int) -> void:
	if t != Tool.WALL:
		_chain.clear()
	tool = t
	_scale_pts.clear()
	if _tool_buttons.size() > t:
		_tool_buttons[t].button_pressed = true
	_say(TOOL_HINTS[t])
	_canvas.queue_redraw()


func _fill_catalogue() -> void:
	_catalogue.clear()
	var root := _catalogue.create_item()
	var groups := {}
	for g in MapCatalogue.GROUPS:
		var gi := _catalogue.create_item(root)
		gi.set_text(0, g)
		gi.set_selectable(0, false)
		gi.set_custom_color(0, GROUP_COLORS.get(g, Color.WHITE))
		groups[g] = gi
	for id in MapCatalogue.ITEMS:
		if MapCatalogue.ITEMS[id].get("hidden", false):
			continue
		var it := _catalogue.create_item(groups[MapCatalogue.ITEMS[id].group])
		it.set_text(0, MapCatalogue.title(id))
		it.set_metadata(0, id)


func _on_catalogue_pick() -> void:
	var it := _catalogue.get_selected()
	if it and it.get_metadata(0) is String:
		_place_id = it.get_metadata(0)
		_place_yaw = 0.0
		set_tool(Tool.FURNITURE)
		_canvas.grab_focus()


## Adds a chain of walls through `points` (plan points). Returns the first wall's index.
func add_walls(points: Array, height := -1.0, thick := 0.12, material := "wall") -> int:
	_push_undo()
	var first: int = data.walls.size()
	var h: float = height if height > 0.0 else data.editor.get("wall_height", 2.6)
	for i in points.size() - 1:
		var a: Vector2 = points[i]
		var b: Vector2 = points[i + 1]
		if a.distance_to(b) < 0.05:
			continue
		data.walls.append({"a": [a.x, a.y], "b": [b.x, b.y], "height": h, "thick": thick, "y0": 0.0,
			"material": material, "openings": []})
	_canvas.queue_redraw()
	return first


## Cuts a door or window into the wall nearest `p` (within `reach` metres), centred there.
## Returns true when it found a wall.
func add_opening(p: Vector2, kind: String, reach := 0.6) -> bool:
	var hit := _nearest_wall(p, reach)
	if hit.is_empty():
		return false
	var w: Dictionary = data.walls[hit.i]
	var length := FpvMap.v2(w.a).distance_to(FpvMap.v2(w.b))
	var width: float = DOOR_W if kind == "door" else WINDOW[0]
	width = minf(width, length - 0.1)
	var from := clampf(hit.t * length - width / 2.0, 0.05, length - width - 0.05)
	from = snappedf(from, SNAP)
	var o := {"type": kind, "from": from, "to": from + width,
		"bottom": 0.0 if kind == "door" else WINDOW[1], "top": minf(DOOR_H if kind == "door" else WINDOW[2], w.height - 0.05)}
	for other in w.openings:
		if o.from < other.to and other.from < o.to:
			_say("There is already an opening there.")
			return false
	_push_undo()
	w.openings.append(o)
	w.openings.sort_custom(func(x, y): return x.from < y.from)
	sel = {"kind": "opening", "i": hit.i, "j": w.openings.find(o)}
	_build_props()
	_canvas.queue_redraw()
	return true


func add_item(id: String, p: Vector2, yaw := 0.0) -> int:
	_push_undo()
	data.items.append({"id": id, "pos": [snappedf(p.x, 0.001), 0.0, snappedf(p.y, 0.001)],
		"yaw": yaw if MapCatalogue.can_turn(id) else 0.0, "params": MapCatalogue.clean_params(id, {})})
	sel = {"kind": "item", "i": data.items.size() - 1}
	_build_props()
	_canvas.queue_redraw()
	return data.items.size() - 1


func set_spawn(p: Vector2, yaw = null) -> void:
	_push_undo()
	data.spawn.pos = [snappedf(p.x, 0.001), data.spawn.pos[1], snappedf(p.y, 0.001)]
	if yaw != null:
		data.spawn.yaw = yaw
	sel = {"kind": "spawn"}
	_build_props()
	_canvas.queue_redraw()


## Sets the plan picture's scale so the line from `a` to `b` (plan points) is `metres` long,
## keeping `a` where it is on the picture.
func scale_underlay(a: Vector2, b: Vector2, metres: float) -> void:
	if not data.editor.has("underlay") or a.distance_to(b) < 1e-4:
		return
	_push_undo()
	var u: Dictionary = data.editor.underlay
	var mpp: float = u.metres_per_px
	var origin := FpvMap.v2(u.origin)
	var px_a := (a - origin) / mpp
	var new_mpp := metres / (a.distance_to(b) / mpp)
	u.metres_per_px = new_mpp
	var o := a - px_a * new_mpp
	u.origin = [o.x, o.y]
	_canvas.queue_redraw()


func _apply_scale() -> void:
	if _scale_pts.size() == 2:
		scale_underlay(_scale_pts[0], _scale_pts[1], _scale_len.value)
		_say("Scale set: %.2f m. Now trace the walls (W)." % _scale_len.value)
		_scale_pts.clear()
		set_tool(Tool.WALL)
		fit_view()


func delete_selected() -> void:
	if sel.is_empty():
		return
	_push_undo()
	match sel.kind:
		"wall": data.walls.remove_at(sel.i)
		"opening": data.walls[sel.i].openings.remove_at(sel.j)
		"item": data.items.remove_at(sel.i)
	sel = {}
	_build_props()
	_canvas.queue_redraw()


func _turn(deg: float) -> void:
	if tool == Tool.FURNITURE:
		_place_yaw = fposmod(_place_yaw + deg, 360.0)
	elif tool == Tool.SPAWN or sel.get("kind", "") == "spawn":
		_push_undo()
		data.spawn.yaw = fposmod(data.spawn.yaw + deg + 180.0, 360.0) - 180.0
		_build_props()
	elif sel.get("kind", "") == "item" and MapCatalogue.can_turn(data.items[sel.i].id):
		_push_undo()
		var it: Dictionary = data.items[sel.i]
		it.yaw = fposmod(it.yaw + deg + 180.0, 360.0) - 180.0
		_build_props()
	_canvas.queue_redraw()


# ---------------------------------------------------------------- input

func _unhandled_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey and event.pressed):
		return
	if get_viewport().gui_get_focus_owner() is LineEdit or _file_dialog.visible or _scale_dialog.visible:
		return
	var k: int = event.keycode
	var ctrl: bool = event.ctrl_pressed or event.meta_pressed
	var handled := true
	if ctrl and k == KEY_Z:
		if event.shift_pressed:
			redo()
		else:
			undo()
	elif ctrl and k == KEY_Y:
		redo()
	elif ctrl and k == KEY_S:
		save()
	elif k in TOOL_KEYS and not ctrl:
		set_tool(TOOL_KEYS.find(k))
	elif k == KEY_Q:
		_turn(-15.0)
	elif k == KEY_E:
		_turn(15.0)
	elif k == KEY_R:
		_turn(90.0)
	elif k in [KEY_DELETE, KEY_BACKSPACE]:
		delete_selected()
	elif k in [KEY_ENTER, KEY_KP_ENTER]:
		_end_chain()
	elif k == KEY_ESCAPE:
		if not _chain.is_empty():
			_end_chain()
		elif not sel.is_empty():
			sel = {}
			_build_props()
			_canvas.queue_redraw()
		else:
			_on_close()
	else:
		handled = false
	if handled:
		get_viewport().set_input_as_handled()


func _on_canvas_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_mouse_raw = to_plan(event.position)
		_mouse = _snap(_mouse_raw, event.alt_pressed, event.shift_pressed)
		if _pan_from != null:
			cam -= event.relative / zoom
		elif _drag != null:
			_drag_to(_mouse_raw, event.alt_pressed)
		_status_line()
		_canvas.queue_redraw()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and mb.pressed:
			if mb.ctrl_pressed and tool == Tool.FURNITURE:
				_turn(15.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -15.0)
			else:
				var before := to_plan(mb.position)
				zoom = clampf(zoom * (1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1 / 1.15), 2.0, 600.0)
				cam += before - to_plan(mb.position)
			_canvas.queue_redraw()
		elif mb.button_index == MOUSE_BUTTON_MIDDLE or (mb.button_index == MOUSE_BUTTON_RIGHT and _chain.is_empty()):
			_pan_from = mb.position if mb.pressed else null
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_end_chain()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_mouse_raw = to_plan(mb.position)
			_mouse = _snap(_mouse_raw, mb.alt_pressed, mb.shift_pressed)
			if mb.pressed:
				_click(mb.double_click)
			else:
				_drag = null
		_canvas.grab_focus()


func _click(double: bool) -> void:
	match tool:
		Tool.SELECT:
			_pick(_mouse_raw)
			if not sel.is_empty():
				_drag = {"start": _mouse_raw, "sel": sel.duplicate(), "orig": data.duplicate(true), "moved": false}
		Tool.WALL:
			if double:
				_end_chain()
				return
			if not _chain.is_empty() and _chain[-1].distance_to(_mouse) < 0.05:
				return
			_chain.append(_mouse)
			if _chain.size() >= 2:
				add_walls([_chain[-2], _chain[-1]])
				# Closing the loop on the first corner ends the chain.
				if _chain.size() > 2 and _chain[0].distance_to(_mouse) < 0.05:
					_chain.clear()
		Tool.DOOR, Tool.WINDOW:
			if not add_opening(_mouse_raw, "door" if tool == Tool.DOOR else "window", PICK_PX * 2.0 / zoom + 0.3):
				_say("Click on a wall to put a %s there." % ("door" if tool == Tool.DOOR else "window"))
		Tool.FURNITURE:
			if _place_id == "":
				_say("Pick a piece of furniture on the right first.")
			else:
				add_item(_place_id, _mouse, _place_yaw)
		Tool.SPAWN:
			set_spawn(_mouse)
		Tool.SCALE:
			if not data.editor.has("underlay"):
				_say("Load a floor plan picture first.")
				return
			_scale_pts.append(_mouse_raw)
			if _scale_pts.size() == 2:
				_scale_len.value = 1.0
				_scale_dialog.popup_centered()
				_scale_len.get_line_edit().grab_focus()
				_scale_len.get_line_edit().select_all()
		Tool.IMAGE:
			if data.editor.has("underlay"):
				_drag = {"start": _mouse_raw, "sel": {"kind": "underlay"}, "orig": data.duplicate(true), "moved": false}
	_canvas.queue_redraw()


func _end_chain() -> void:
	_chain.clear()
	_canvas.queue_redraw()


## Drags the selection by the mouse's way from where the drag began.
func _drag_to(p: Vector2, free: bool) -> void:
	var delta: Vector2 = p - _drag.start
	if not _drag.moved:
		if delta.length() * zoom < 4.0:
			return
		_undo.append(_drag.orig)
		_redo.clear()
		_drag.moved = true
		dirty = true
	var s: Dictionary = _drag.sel
	var orig: Dictionary = _drag.orig
	if not free:
		delta = delta.snapped(Vector2(SNAP, SNAP))
	match s.kind:
		"item":
			var o := FpvMap.v3(orig.items[s.i].pos)
			data.items[s.i].pos = [snappedf(o.x + delta.x, 0.001), o.y, snappedf(o.z + delta.y, 0.001)]
		"spawn":
			var o := FpvMap.v3(orig.spawn.pos)
			data.spawn.pos = [snappedf(o.x + delta.x, 0.001), o.y, snappedf(o.z + delta.y, 0.001)]
		"underlay":
			var o := FpvMap.v2(orig.editor.underlay.origin)
			data.editor.underlay.origin = [o.x + delta.x, o.y + delta.y]
		"end":
			# A wall corner, and every other wall end that sat on the same point.
			var w0: Dictionary = orig.walls[s.i]
			var at := FpvMap.v2(w0[s.j])
			var moving := {}
			for i in orig.walls.size():
				for e in ["a", "b"]:
					if FpvMap.v2(orig.walls[i][e]).distance_to(at) < 0.01:
						moving["%d%s" % [i, e]] = true
			var to := _snap(p, free, false, moving)
			for key in moving:
				data.walls[int(key.left(-1))][key.right(1)] = [snappedf(to.x, 0.001), snappedf(to.y, 0.001)]
			_fit_openings()
		"wall":
			var w0: Dictionary = orig.walls[s.i]
			var ends := [FpvMap.v2(w0.a), FpvMap.v2(w0.b)]
			for i in orig.walls.size():
				for e in ["a", "b"]:
					var q := FpvMap.v2(orig.walls[i][e])
					if q.distance_to(ends[0]) < 0.01 or q.distance_to(ends[1]) < 0.01:
						data.walls[i][e] = [snappedf(q.x + delta.x, 0.001), snappedf(q.y + delta.y, 0.001)]
			_fit_openings()
		"opening":
			var w: Dictionary = data.walls[s.i]
			var a := FpvMap.v2(w.a)
			var dir := (FpvMap.v2(w.b) - a).normalized()
			var length := FpvMap.v2(w.b).distance_to(a)
			var o0: Dictionary = orig.walls[s.i].openings[s.j]
			var width: float = o0.to - o0.from
			var from := clampf(o0.from + delta.dot(dir), 0.0, length - width)
			if not free:
				from = snappedf(from, SNAP)
			var o: Dictionary = w.openings[s.j]
			for other in w.openings:
				if other != o and from < other.to and other.from < from + width:
					return
			o.from = from
			o.to = from + width
	_build_props()


## Openings that no longer fit a shortened wall are trimmed or removed.
func _fit_openings() -> void:
	for w in data.walls:
		var length := FpvMap.v2(w.a).distance_to(FpvMap.v2(w.b))
		var keep := []
		for o in w.openings:
			o.to = minf(o.to, length)
			if o.to - o.from >= 0.1:
				keep.append(o)
		w.openings = keep


## Snaps a plan point: to wall ends nearby, else to the grid; with `angle` (Shift) the wall
## being drawn keeps to 15° steps.
func _snap(p: Vector2, free: bool, angle: bool, skip := {}) -> Vector2:
	if free:
		return p
	var best := PICK_PX / zoom
	var hit = null
	for i in data.walls.size():
		var w: Dictionary = data.walls[i]
		for end in ["a", "b"]:
			if skip.has("%d%s" % [i, end]):
				continue
			var e := FpvMap.v2(w[end])
			var d := p.distance_to(e)
			if d < best:
				best = d
				hit = e
	if hit != null:
		return hit
	if angle and tool == Tool.WALL and not _chain.is_empty():
		var from: Vector2 = _chain[-1]
		var v := p - from
		var a := snappedf(v.angle(), PI / 12.0)
		return from + Vector2.from_angle(a) * snappedf(v.length(), SNAP)
	return p.snapped(Vector2(SNAP, SNAP))


func _nearest_wall(p: Vector2, reach: float) -> Dictionary:
	var best := reach
	var out := {}
	for i in data.walls.size():
		var w: Dictionary = data.walls[i]
		var a := FpvMap.v2(w.a)
		var b := FpvMap.v2(w.b)
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d: float = p.distance_to(q) - w.thick / 2.0
		if d < best:
			best = d
			out = {"i": i, "t": a.distance_to(q) / a.distance_to(b)}
	return out


## Selects what is under the plan point `p`: the start point, a wall end, a piece of
## furniture, an opening, then a wall.
func _pick(p: Vector2) -> void:
	var r := PICK_PX / zoom
	sel = {}
	var sp := FpvMap.v3(data.spawn.pos)
	if Vector2(sp.x, sp.z).distance_to(p) < maxf(r, 0.25):
		sel = {"kind": "spawn"}
	if sel.is_empty():
		for i in data.walls.size():
			for e in ["a", "b"]:
				if FpvMap.v2(data.walls[i][e]).distance_to(p) < r:
					sel = {"kind": "end", "i": i, "j": e}
	if sel.is_empty():
		for i in range(data.items.size() - 1, -1, -1):
			if _item_hit(data.items[i], p, r):
				sel = {"kind": "item", "i": i}
				break
	if sel.is_empty():
		var hit := _nearest_wall(p, r)
		if not hit.is_empty():
			var w: Dictionary = data.walls[hit.i]
			var along: float = hit.t * FpvMap.v2(w.a).distance_to(FpvMap.v2(w.b))
			sel = {"kind": "wall", "i": hit.i}
			for j in w.openings.size():
				if along >= w.openings[j].from and along <= w.openings[j].to:
					sel = {"kind": "opening", "i": hit.i, "j": j}
	_build_props()


func _item_hit(it: Dictionary, p: Vector2, r: float) -> bool:
	var local := _to_item(it, p)
	for s in _outline(it):
		var c: Vector2 = s[0]
		var h: Vector2 = s[1]
		var q := (local - c).rotated(deg_to_rad(s[2]))
		if absf(q.x) <= h.x + r and absf(q.y) <= h.y + r:
			return true
	return false


## A plan point in an item's own frame (its yaw undone).
func _to_item(it: Dictionary, p: Vector2) -> Vector2:
	var pos := FpvMap.v3(it.pos)
	return (p - Vector2(pos.x, pos.z)).rotated(deg_to_rad(it.yaw))


## An item-frame point on the plan.
func _from_item(it: Dictionary, q: Vector2) -> Vector2:
	var pos := FpvMap.v3(it.pos)
	return q.rotated(-deg_to_rad(it.yaw)) + Vector2(pos.x, pos.z)


func _outline(it: Dictionary) -> Array:
	var key := "%s|%s" % [it.id, it.params]
	if not _outline_cache.has(key):
		_outline_cache[key] = MapCatalogue.outline(it.id, it.params)
	return _outline_cache[key]


# ---------------------------------------------------------------- view

func to_screen(p: Vector2) -> Vector2:
	return (p - cam) * zoom + _canvas.size / 2.0


func to_plan(s: Vector2) -> Vector2:
	return (s - _canvas.size / 2.0) / zoom + cam


## Frames the walls, furniture and the plan picture.
func fit_view() -> void:
	var r := Rect2(Vector2(-5, -5), Vector2(10, 10))
	var first := true
	var pts: Array = []
	for w in data.walls:
		pts.append(FpvMap.v2(w.a))
		pts.append(FpvMap.v2(w.b))
	for it in data.items:
		pts.append(Vector2(it.pos[0], it.pos[2]))
	if data.editor.has("underlay") and underlay:
		var u: Dictionary = data.editor.underlay
		var o := FpvMap.v2(u.origin)
		pts.append(o)
		pts.append(o + Vector2(underlay.get_width(), underlay.get_height()) * u.metres_per_px)
	for p in pts:
		if first:
			r = Rect2(p, Vector2.ZERO)
			first = false
		else:
			r = r.expand(p)
	r = r.grow(1.0)
	cam = r.get_center()
	var avail := _canvas.size if _canvas and _canvas.size.x > 10 else Vector2(900, 600)
	zoom = clampf(minf(avail.x / maxf(r.size.x, 1.0), avail.y / maxf(r.size.y, 1.0)) * 0.9, 2.0, 600.0)
	if _canvas:
		_canvas.queue_redraw()


func _draw_plan() -> void:
	var c := _canvas
	c.draw_rect(Rect2(Vector2.ZERO, c.size), Color(0.12, 0.13, 0.15))
	# The floor plan picture.
	if underlay_tex and data.editor.has("underlay") and not _hide_underlay:
		var u: Dictionary = data.editor.underlay
		var o := to_screen(FpvMap.v2(u.origin))
		var sz: Vector2 = Vector2(underlay.get_width(), underlay.get_height()) * u.metres_per_px * zoom
		c.draw_texture_rect(underlay_tex, Rect2(o, sz), false, Color(1, 1, 1, u.opacity))
	_draw_grid()
	# Walls with their openings.
	for i in data.walls.size():
		_draw_wall(i)
	# Furniture.
	for i in data.items.size():
		_draw_item(data.items[i], sel.get("kind", "") == "item" and sel.i == i, 1.0)
	if tool == Tool.FURNITURE and _place_id != "":
		_draw_item({"id": _place_id, "pos": [_mouse.x, 0, _mouse.y], "yaw": _place_yaw,
			"params": MapCatalogue.clean_params(_place_id, {})}, false, 0.5)
	# Start point: a drone arrow pointing where it faces (-z at yaw 0).
	var sp := FpvMap.v3(data.spawn.pos)
	var at := to_screen(Vector2(sp.x, sp.z))
	var fwd := Vector2(0, -1).rotated(-deg_to_rad(data.spawn.yaw))
	var sz := maxf(10.0, 0.3 * zoom)
	var col := Color(1, 1, 0.3) if sel.get("kind", "") == "spawn" else Color(0.3, 1.0, 0.45)
	c.draw_colored_polygon(PackedVector2Array([at + fwd * sz, at + fwd.rotated(2.5) * sz * 0.7,
		at + fwd.rotated(-2.5) * sz * 0.7]), col)
	c.draw_string(get_theme_default_font(), at + Vector2(sz, sz), "Start", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col)
	# The wall being drawn.
	if tool == Tool.WALL and not _chain.is_empty():
		var a := to_screen(_chain[-1])
		var b := to_screen(_mouse)
		c.draw_line(a, b, Color(1, 0.85, 0.3), maxf(2.0, 0.12 * zoom))
		var mid := (a + b) / 2.0
		c.draw_string(get_theme_default_font(), mid + Vector2(8, -8), "%.2f m" % _chain[-1].distance_to(_mouse),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 0.9, 0.5))
	if tool == Tool.WALL:
		c.draw_circle(to_screen(_mouse), 4.0, Color(1, 0.85, 0.3))
	# The scale line.
	if tool == Tool.SCALE and not _scale_pts.is_empty():
		var a := to_screen(_scale_pts[0])
		var b := to_screen(_scale_pts[1] if _scale_pts.size() > 1 else _mouse_raw)
		c.draw_line(a, b, Color(0.3, 0.9, 1.0), 2.0)
		c.draw_circle(a, 4.0, Color(0.3, 0.9, 1.0))
		c.draw_circle(b, 4.0, Color(0.3, 0.9, 1.0))
	# Scale bar.
	var bar_m := _nice_step(120.0 / zoom)
	var y := c.size.y - 20.0
	c.draw_line(Vector2(20, y), Vector2(20 + bar_m * zoom, y), Color.WHITE, 2.0)
	c.draw_string(get_theme_default_font(), Vector2(20, y - 6), "%s m" % str(bar_m), HORIZONTAL_ALIGNMENT_LEFT, -1, 13)


func _draw_grid() -> void:
	var c := _canvas
	var step := _nice_step(25.0 / zoom)
	var lo := to_plan(Vector2.ZERO)
	var hi := to_plan(c.size)
	var x := floorf(lo.x / step) * step
	while x <= hi.x:
		var major := int(roundf(x / step)) % 5 == 0
		c.draw_line(Vector2(to_screen(Vector2(x, 0)).x, 0), Vector2(to_screen(Vector2(x, 0)).x, c.size.y),
			Color(1, 1, 1, 0.12 if major else 0.04))
		x += step
	var z := floorf(lo.y / step) * step
	while z <= hi.y:
		var major := int(roundf(z / step)) % 5 == 0
		c.draw_line(Vector2(0, to_screen(Vector2(0, z)).y), Vector2(c.size.x, to_screen(Vector2(0, z)).y),
			Color(1, 1, 1, 0.12 if major else 0.04))
		z += step
	var o := to_screen(Vector2.ZERO)
	c.draw_line(o + Vector2(-8, 0), o + Vector2(8, 0), Color(1, 1, 1, 0.4))
	c.draw_line(o + Vector2(0, -8), o + Vector2(0, 8), Color(1, 1, 1, 0.4))


static func _nice_step(min_m: float) -> float:
	for s in [0.05, 0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0]:
		if s >= min_m:
			return s
	return 200.0


func _draw_wall(i: int) -> void:
	var c := _canvas
	var w: Dictionary = data.walls[i]
	var a := FpvMap.v2(w.a)
	var b := FpvMap.v2(w.b)
	var length := a.distance_to(b)
	var dir := (b - a) / length
	var n: Vector2 = Vector2(-dir.y, dir.x) * w.thick / 2.0
	var selected: bool = sel.get("kind", "") in ["wall", "end"] and sel.i == i
	var col := Color(1, 0.9, 0.4) if selected else Color(0.86, 0.86, 0.84)
	# Solid stretches between openings.
	var x := 0.0
	var pieces := []
	for o in w.openings:
		pieces.append([x, o.from])
		x = o.to
	pieces.append([x, length])
	for pc in pieces:
		if pc[1] - pc[0] <= 0.0:
			continue
		var p0: Vector2 = a + dir * pc[0]
		var p1: Vector2 = a + dir * pc[1]
		c.draw_colored_polygon(PackedVector2Array([to_screen(p0 + n), to_screen(p1 + n), to_screen(p1 - n),
			to_screen(p0 - n)]), col)
	for j in w.openings.size():
		var o: Dictionary = w.openings[j]
		var p0: Vector2 = a + dir * o.from
		var p1: Vector2 = a + dir * o.to
		var osel: bool = sel.get("kind", "") == "opening" and sel.i == i and sel.j == j
		var oc := Color(1, 0.9, 0.4) if osel else (Color(0.5, 0.8, 1.0) if o.type == "window" else Color(0.95, 0.6, 0.35))
		if o.type == "window":
			c.draw_line(to_screen(p0 + n * 0.5), to_screen(p1 + n * 0.5), oc, 2.0)
			c.draw_line(to_screen(p0 - n * 0.5), to_screen(p1 - n * 0.5), oc, 2.0)
		else:
			# Door: the leaf and its swing.
			var width: float = o.to - o.from
			var nn := Vector2(-dir.y, dir.x)
			c.draw_line(to_screen(p0), to_screen(p0 + nn * width), oc, 2.0)
			var arc := PackedVector2Array()
			for k in 13:
				arc.append(to_screen(p0 + (dir * cos(k * PI / 24.0) + nn * sin(k * PI / 24.0)) * width))
			c.draw_polyline(arc, Color(oc, 0.6), 1.0)
		c.draw_line(to_screen(p0 + n), to_screen(p0 - n), oc, 2.0)
		c.draw_line(to_screen(p1 + n), to_screen(p1 - n), oc, 2.0)
	if selected or zoom > 40.0:
		var mid := to_screen((a + b) / 2.0) + Vector2(-dir.y, dir.x) * 14.0
		c.draw_string(get_theme_default_font(), mid - Vector2(18, -4), "%.2f" % length, HORIZONTAL_ALIGNMENT_LEFT, -1, 12,
			Color(1, 1, 1, 0.9 if selected else 0.45))
	for e in [a, b]:
		c.draw_circle(to_screen(e), 3.0, Color(1, 0.9, 0.4) if selected else Color(0.6, 0.6, 0.6))


func _draw_item(it: Dictionary, selected: bool, alpha: float) -> void:
	var c := _canvas
	var group: String = MapCatalogue.ITEMS[it.id].group
	var col: Color = Color(1, 0.9, 0.4) if selected else GROUP_COLORS.get(group, Color.WHITE)
	for s in _outline(it):
		var centre: Vector2 = s[0]
		var h: Vector2 = s[1]
		if s[3]:
			var r := maxf(h.x, h.y)
			c.draw_circle(to_screen(_from_item(it, centre)), r * zoom, Color(col, 0.25 * alpha))
			c.draw_arc(to_screen(_from_item(it, centre)), r * zoom, 0, TAU, 24, Color(col, 0.9 * alpha), 1.0)
			continue
		var pts := PackedVector2Array()
		for corner in [Vector2(-h.x, -h.y), Vector2(h.x, -h.y), Vector2(h.x, h.y), Vector2(-h.x, h.y)]:
			pts.append(to_screen(_from_item(it, centre + corner.rotated(-deg_to_rad(s[2])))))
		c.draw_colored_polygon(pts, Color(col, 0.22 * alpha))
		pts.append(pts[0])
		c.draw_polyline(pts, Color(col, 0.9 * alpha), 1.0)
	var at := to_screen(Vector2(it.pos[0], it.pos[2]))
	if MapCatalogue.can_turn(it.id):
		# Which way it faces (+z in its own frame).
		var front := to_screen(_from_item(it, Vector2(0, 0.35)))
		c.draw_line(at, front, Color(col, alpha), 2.0)
	if zoom > 35.0 or selected:
		c.draw_string(get_theme_default_font(), at + Vector2(6, -6), MapCatalogue.title(it.id), HORIZONTAL_ALIGNMENT_LEFT,
			-1, 12, Color(col, 0.85 * alpha))


func _status_line() -> void:
	var t := "x %.2f  z %.2f m" % [_mouse.x, _mouse.y]
	if dirty:
		t += "   (not saved)"
	_status.text = "%s     %s" % [TOOL_HINTS[tool], t]


func _say(text: String) -> void:
	if _status:
		_status.text = text


# ---------------------------------------------------------------- properties

func _build_props() -> void:
	if not _props:
		return
	_building_props = true
	for ch in _props.get_children():
		ch.queue_free()
	var kind: String = sel.get("kind", "")
	match kind:
		"wall", "end":
			var w: Dictionary = data.walls[sel.i]
			_info("Wall", "%.2f m long" % FpvMap.v2(w.a).distance_to(FpvMap.v2(w.b)))
			_num_field("Height", w.height, 0.3, 20.0, 0.05, "m", func(v):
				w.height = v
				_fit_heights(w))
			_num_field("Thickness", w.thick, 0.02, 1.0, 0.01, "m", func(v): w.thick = v)
			_num_field("Stands on", w.y0, -10.0, 100.0, 0.05, "m", func(v): w.y0 = v)
			_choice_field("Surface", w.material, MapCatalogue.SURFACES, func(v): w.material = v)
		"opening":
			var o: Dictionary = data.walls[sel.i].openings[sel.j]
			_info("Opening", o.type.capitalize())
			_choice_field("Kind", o.type, ["door", "window", "opening"], func(v): o.type = v)
			_num_field("Width", o.to - o.from, 0.2, 10.0, 0.05, "m", func(v): _set_opening_width(o, v))
			_num_field("Bottom", o.bottom, 0.0, 10.0, 0.05, "m", func(v): o.bottom = minf(v, o.top - 0.1))
			_num_field("Top", o.top, 0.2, 20.0, 0.05, "m", func(v): o.top = clampf(v, o.bottom + 0.1, data.walls[sel.i].height))
		"item":
			var it: Dictionary = data.items[sel.i]
			if it.id == "scanned":
				_info("Scanned %s" % it.params.label, "%s, fits the scan to %.1f cm" % [it.params.model, it.params.fit_cm])
			else:
				_info("Piece", MapCatalogue.title(it.id))
			if MapCatalogue.can_turn(it.id):
				_num_field("Heading", it.yaw, -180.0, 180.0, 1.0, "°", func(v): it.yaw = v)
			_num_field("Above the floor", it.pos[1], 0.0, 50.0, 0.05, "m", func(v): it.pos[1] = v)
			var spec: Dictionary = MapCatalogue.ITEMS[it.id].params
			for pname in spec:
				var s: Array = spec[pname]
				if s[0] is String:
					_choice_field(pname.capitalize(), it.params[pname], MapCatalogue.SURFACES,
						func(v): it.params[pname] = v)
				else:
					_num_field(pname.capitalize(), it.params[pname], s[1], s[2], 0.05 if s[2] > 1.5 else 0.01, "",
						func(v): it.params[pname] = v)
		"spawn":
			_info("Start point", "")
			_num_field("Heading", data.spawn.yaw, -180.0, 180.0, 1.0, "°", func(v): data.spawn.yaw = v)
			_num_field("Height", data.spawn.pos[1], 0.0, 100.0, 0.05, "m", func(v): data.spawn.pos[1] = v)
		_:
			_info("Map", "%d walls, %d pieces" % [data.walls.size(), data.items.size()])
			_num_field("New wall height", data.editor.get("wall_height", 2.6), 0.5, 20.0, 0.05, "m",
				func(v): data.editor.wall_height = v)
			_num_field("Room light", data.ambient, 0.0, 2.0, 0.05, "", func(v): data.ambient = v)
			if data.outdoor:
				_num_field("Wind gusts", data.turbulence_ms, 0.0, 5.0, 0.1, "m/s", func(v): data.turbulence_ms = v)
			_choice_field("Floor", data.surfaces.floor, MapCatalogue.SURFACES, func(v): data.surfaces.floor = v)
	_building_props = false


func _fit_heights(w: Dictionary) -> void:
	for o in w.openings:
		o.top = minf(o.top, w.height)
		o.bottom = minf(o.bottom, o.top - 0.1)


func _set_opening_width(o: Dictionary, v: float) -> void:
	var w: Dictionary = data.walls[sel.i]
	var length := FpvMap.v2(w.a).distance_to(FpvMap.v2(w.b))
	var mid: float = (o.from + o.to) / 2.0
	var from := clampf(mid - v / 2.0, 0.0, maxf(0.0, length - v))
	o.from = from
	o.to = minf(from + v, length)


func _info(a: String, b: String) -> void:
	var l := Label.new()
	l.text = a
	l.add_theme_font_size_override("font_size", 15)
	_props.add_child(l)
	var r := Label.new()
	r.text = b
	_props.add_child(r)


func _num_field(label: String, value: float, lo: float, hi: float, step: float, suffix: String, apply: Callable) -> void:
	var l := Label.new()
	l.text = label
	_props.add_child(l)
	var sb := SpinBox.new()
	sb.min_value = lo
	sb.max_value = hi
	sb.step = step
	sb.suffix = suffix
	sb.value = value
	sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sb.value_changed.connect(func(v):
		if _building_props:
			return
		_begin_change("%s|%s" % [sel, label])
		apply.call(v)
		_outline_cache.clear()
		_canvas.queue_redraw())
	_props.add_child(sb)


func _choice_field(label: String, value: String, options: Array, apply: Callable) -> void:
	var l := Label.new()
	l.text = label
	_props.add_child(l)
	var ob := OptionButton.new()
	for o in options:
		ob.add_item(String(o).capitalize())
	ob.select(maxi(0, options.find(value)))
	ob.item_selected.connect(func(i):
		_begin_change("%s|%s" % [sel, label])
		apply.call(options[i])
		_build_props.call_deferred()
		_canvas.queue_redraw())
	_props.add_child(ob)
