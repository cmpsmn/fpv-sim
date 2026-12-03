class_name DroneBuilder
extends PanelContainer
## Drone builder (M1.5, requirements F1 to F4): pick a drone or build a new one from its
## parts, see what the model makes of it (weight, thrust, hover point, flight time) while
## you type, paste your Betaflight diff, save, and fly it.
##
## The numbers come from FpvDroneLab.analyze, which runs the same motor, prop and battery
## code as the flight.

signal fly_requested(entry: Dictionary)
## Wipe the drone's simulated flight controller back to its drone file.
signal reset_fc_requested(entry: Dictionary)
signal closed

## [path, label, kind, min, max, step, suffix] or [path, label, "enum", options] or a
## section title as a plain string.
const FIELDS := [
	["name", "Name", "text"],
	"Frame",
	["frame.size_mm", "Size, motor to motor", "num", 40, 600, 0.1, "mm"],
	["frame.ducts", "Ducts", "enum", ["none", "whoop_pa12"]],
	"Weight",
	["weight.dry_g", "Dry weight (no battery)", "num", 0, 3000, 0.01, "g"],
	["weight.avionics_g", "of which FC, ESC, VTX, camera", "num", 0, 500, 0.1, "g"],
	"Motors",
	["motor.stator", "Stator (e.g. 1104, 2207)", "text"],
	["motor.kv", "KV", "int", 100, 40000, 1, ""],
	["motor.mass_g", "Weight each", "num", 0.5, 200, 0.1, "g"],
	"Props",
	["prop.diameter_mm", "Diameter", "num", 20, 400, 0.01, "mm"],
	["prop.pitch_in", "Pitch", "num", 0.5, 10, 0.05, "in"],
	["prop.blades", "Blades", "int", 2, 6, 1, ""],
	["prop.mass_g", "Weight each", "num", 0.1, 50, 0.01, "g"],
	["prop.chord_scale", "Blade width (1 typical, whoop 1.3)", "num", 0.5, 2.5, 0.05, ""],
	"Battery",
	["battery.cells", "Cells", "int", 1, 8, 1, "S"],
	["battery.chemistry", "Chemistry", "enum", ["lipo", "lihv", "liion"]],
	["battery.capacity_mah", "Capacity", "num", 50, 20000, 10, "mAh"],
	["battery.mass_g", "Weight", "num", 1, 2000, 0.01, "g"],
	["battery.connector", "Connector", "enum", ["ph2.0", "bt2.0", "a30", "xt30", "xt60"]],
	["battery.length_mm", "Pack length (0: estimate)", "num", 0, 300, 0.5, "mm"],
	["battery.width_mm", "Pack width", "num", 0, 200, 0.5, "mm"],
	["battery.height_mm", "Pack height", "num", 0, 200, 0.5, "mm"],
	"Camera and electronics",
	["camera.uptilt_deg", "Camera uptilt", "num", 0, 60, 1, "°"],
	["avionics_current_a", "Electronics current (VTX, FC)", "num", 0, 5, 0.01, "A"],
]

const NEW_DRONE := {
	"schema": 1, "name": "New drone",
	"frame": {"size_mm": 90.0, "layout": "quad_x", "ducts": "none"},
	"weight": {"dry_g": 0.0, "avionics_g": 20.0},
	"motor": {"stator": "1103", "kv": 8000, "mass_g": 4.0},
	"prop": {"diameter_mm": 40.0, "pitch_in": 1.5, "blades": 3, "mass_g": 0.5, "chord_scale": 1.0},
	"battery": {"cells": 1, "chemistry": "lipo", "capacity_mah": 450.0, "mass_g": 12.0, "connector": "bt2.0",
		"length_mm": 0.0, "width_mm": 0.0, "height_mm": 0.0},
	"camera": {"uptilt_deg": 20.0, "fov_deg": 150.0},
	"avionics_current_a": 0.35,
}

var entries: Array = []
var current: Dictionary = {}   ## the entry being edited
var spec: Dictionary = {}      ## its drone.json, edited in place
var dirty := false
var last: Dictionary = {}      ## FpvDroneLab.analyze of the current edit
var flying_key := ""           ## shown as such in the list

var _list: ItemList
var _form: GridContainer
var _inputs := {}  ## path -> control
var _stats: RichTextLabel
var _cli: TextEdit
var _cli_info: Label
var _status: Label
var _delete_btn: Button
var _clear_fit_btn: Button
var _loading := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.07, 0.08, 0.1, 0.96)
	bg.set_content_margin_all(16)
	add_theme_stylebox_override("panel", bg)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	add_child(root)
	var title := Label.new()
	title.text = "Drone builder"
	title.add_theme_font_size_override("font_size", 22)
	root.add_child(title)

	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 16)
	root.add_child(cols)

	# Drone list.
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 230
	cols.add_child(left)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_pick)
	left.add_child(_list)
	var lb := HBoxContainer.new()
	left.add_child(lb)
	_button(lb, "New", _on_new)
	_button(lb, "Copy", _on_copy)
	_delete_btn = _button(lb, "Delete", _on_delete)

	# Parts form.
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	cols.add_child(scroll)
	_form = GridContainer.new()
	_form.columns = 2
	_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form.add_theme_constant_override("v_separation", 4)
	scroll.add_child(_form)
	_build_form()

	# Stats and Betaflight settings.
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right)
	_stats = RichTextLabel.new()
	_stats.bbcode_enabled = true
	_stats.fit_content = true
	_stats.scroll_active = false
	right.add_child(_stats)
	var fb := HBoxContainer.new()
	right.add_child(fb)
	_clear_fit_btn = _button(fb, "Clear fitted values", _on_clear_fit)
	var cli_title := Label.new()
	cli_title.text = "Betaflight settings: paste your CLI \"diff all\" here"
	right.add_child(cli_title)
	_cli = TextEdit.new()
	_cli.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_cli.custom_minimum_size.y = 120
	_cli.placeholder_text = "Empty: Betaflight defaults"
	_cli.text_changed.connect(_on_edit)
	right.add_child(_cli)
	_cli_info = Label.new()
	_cli_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_cli_info)

	var bottom := HBoxContainer.new()
	root.add_child(bottom)
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bottom.add_child(_status)
	_button(bottom, "Reset flight controller", _on_reset_fc)
	_button(bottom, "Save", _on_save)
	_button(bottom, "Fly this drone", _on_fly)
	_button(bottom, "Close (Esc)", _on_close)


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.x = 70
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _build_form() -> void:
	for f in FIELDS:
		if f is String:
			var h := Label.new()
			h.text = f
			h.add_theme_color_override("font_color", Color(0.55, 0.75, 1.0))
			_form.add_child(h)
			_form.add_child(Control.new())
			continue
		var l := Label.new()
		l.text = f[1]
		_form.add_child(l)
		var c: Control
		match f[2]:
			"text":
				var e := LineEdit.new()
				e.text_changed.connect(func(_t): _on_edit())
				c = e
			"enum":
				var o := OptionButton.new()
				for item in f[3]:
					o.add_item(item)
				o.item_selected.connect(func(_i): _on_edit())
				c = o
			_:
				var s := SpinBox.new()
				s.min_value = f[3]
				s.max_value = f[4]
				s.step = f[5]
				s.suffix = f[6]
				s.select_all_on_focus = true
				s.value_changed.connect(func(_v): _on_edit())
				c = s
		c.custom_minimum_size.x = 170
		_form.add_child(c)
		_inputs[f[0]] = c


## Opens the builder on the drone with `key` (the one flying).
func open(key: String) -> void:
	flying_key = key
	visible = true
	_refresh_list(key)


func _refresh_list(select_key: String) -> void:
	entries = DroneStore.list()
	_list.clear()
	var sel := 0
	for i in entries.size():
		var e: Dictionary = entries[i]
		var label: String = e.name + ("  (built-in)" if e.builtin else "")
		if e.key == flying_key:
			label += "  - flying"
		_list.add_item(label)
		if e.key == select_key:
			sel = i
	_list.select(sel)
	_load_entry(entries[sel])


func _on_pick(i: int) -> void:
	_load_entry(entries[i])


func _load_entry(e: Dictionary) -> void:
	current = e
	var data = JSON.parse_string(e.json)
	spec = data if data is Dictionary else NEW_DRONE.duplicate(true)
	_loading = true
	for f in FIELDS:
		if f is String:
			continue
		var v = _field(f[0])
		var c: Control = _inputs[f[0]]
		if c is LineEdit:
			c.text = str(v) if v != null else ""
		elif c is OptionButton:
			var idx: int = f[3].find(str(v))
			if idx < 0:  # a value the list does not have: keep it selectable
				c.add_item(str(v))
				idx = c.item_count - 1
			c.select(idx)
		elif c is SpinBox:
			c.value = float(v) if v != null else 0.0
	_cli.text = e.cli
	_loading = false
	dirty = false
	_delete_btn.disabled = e.builtin
	_analyze()


func _field(path: String):
	var node = spec
	for k in path.split("."):
		if not node is Dictionary or not node.has(k):
			return null
		node = node[k]
	return node


func _put(path: String, value) -> void:
	var parts := path.split(".")
	var node: Dictionary = spec
	for i in parts.size() - 1:
		if not node.has(parts[i]) or not node[parts[i]] is Dictionary:
			node[parts[i]] = {}
		node = node[parts[i]]
	node[parts[-1]] = value


func _on_edit() -> void:
	if _loading:
		return
	for f in FIELDS:
		if f is String:
			continue
		var c: Control = _inputs[f[0]]
		if c is LineEdit:
			_put(f[0], c.text.strip_edges())
		elif c is OptionButton:
			_put(f[0], c.get_item_text(c.selected))
		elif c is SpinBox:
			_put(f[0], int(c.value) if f[2] == "int" else c.value)
	dirty = true
	_analyze()


func _json() -> String:
	spec["schema"] = 1
	return JSON.stringify(spec, "  ", false)


func _analyze() -> void:
	last = FpvDroneLab.analyze(_json(), _cli.text)
	var who := "Built-in preset: Save keeps your changes as your own copy." if current.builtin else ""
	if not last.ok:
		_stats.text = "[color=#ff7070]%s[/color]" % last.error
		_clear_fit_btn.visible = false
		_cli_info.text = ""
		_status.text = who
		return
	var t := "[b]%s[/b]\n" % last.name
	t += "All-up weight  [b]%.1f g[/b]     thrust  %.0f g     T/W  [b]%.1f[/b]\n" % [
		last.mass_g, last.max_thrust_g, last.thrust_to_weight]
	if last.thrust_to_weight < 1.05:
		t += "[color=#ff7070]Cannot hover: the motors and props do not lift this weight.[/color]\n"
	else:
		t += "Hover  stick %.0f %% (OSD %.0f)   motors %.0f %%   %.0f rpm   %.1f A\n" % [
			last.hover_stick * 100.0, last.hover_osd, last.hover_duty * 100.0, last.hover_rpm, last.hover_current_a]
		t += "Flight time hovering  [b]%d:%02d[/b] min (to 3.5 V per cell)     max %.0f rpm\n" % [
			int(last.flight_time_min), int(fmod(last.flight_time_min, 1.0) * 60.0), last.max_rpm]
	var i: Vector3 = last.inertia
	t += "Inertia  roll %.0f, pitch %.0f, yaw %.0f g cm²\n" % [i.x * 1e7, i.y * 1e7, i.z * 1e7]
	if last.fitted > 0:
		t += "[color=#e0c060]%d values fitted to flight logs override the estimates (\"advanced\" in drone.json). They belong to the original parts.[/color]\n" % last.fitted
	_stats.text = t
	_clear_fit_btn.visible = last.fitted > 0
	var used: int = last.cli_used.size()
	var dropped: int = last.cli_dropped.size()
	_cli_info.text = "%d Betaflight lines used%s." % [used,
		", %d left out (board, receiver, ports and other hardware the sim replaces)" % dropped if dropped > 0 else ""]
	_status.text = (who + "  " if who else "") + ("Unsaved changes." if dirty else "")


## Drops the "advanced" overrides, so the model estimates everything from the parts again.
func _on_clear_fit() -> void:
	spec.erase("advanced")
	dirty = true
	_analyze()


func _on_new() -> void:
	_load_entry({"key": "", "name": "New drone", "json": JSON.stringify(NEW_DRONE), "cli": "", "builtin": false})
	_list.deselect_all()
	dirty = true
	_status.text = "New drone: fill in the parts, then Save."


func _on_copy() -> void:
	var data = spec.duplicate(true)
	data["name"] = str(data.get("name", "Drone")) + " copy"
	var cli := _cli.text
	_load_entry({"key": "", "name": data.name, "json": JSON.stringify(data), "cli": cli, "builtin": false})
	_list.deselect_all()
	dirty = true


func _on_delete() -> void:
	if current.get("builtin", true) or current.get("key", "") == "":
		return
	if current.key == flying_key:
		_status.text = "This drone is flying: fly another one before deleting it."
		return
	DroneStore.remove(current.key)
	_refresh_list(flying_key)


## Saves the edit as a user drone. Returns the saved entry, or {} on failure.
func _save() -> Dictionary:
	if not last.get("ok", false):
		_status.text = "Cannot save: " + str(last.get("error", ""))
		return {}
	if current.builtin and str(_field("name")) == current.name:
		_put("name", current.name + " (mine)")
		_inputs["name"].text = _field("name")
		_analyze()
	# Saving under another drone's name would overwrite it.
	var folder := FpvDroneLab.folder_name(str(_field("name")))
	var target := "user:" + folder
	if target != current.get("key", "") and not DroneStore.find(target).is_empty():
		_status.text = "A drone called \"%s\" exists already: pick another name." % _field("name")
		return {}
	var key := DroneStore.save(_json(), _cli.text)
	if key.is_empty():
		_status.text = "Could not write the drone file."
		return {}
	if current.get("key", "").begins_with("user:") and current.key != key:
		DroneStore.remove(current.key)  # renamed
	_refresh_list(key)
	_status.text = "Saved to %s" % ProjectSettings.globalize_path(DroneStore.DIR.path_join(folder))
	return current


func _on_save() -> void:
	_save()


func _on_fly() -> void:
	var e := current
	if dirty or current.get("key", "") == "":
		e = _save()
		if e.is_empty():
			return
	elif not last.get("ok", false):
		_status.text = "Cannot fly: " + str(last.get("error", ""))
		return
	fly_requested.emit(e)


## Like a real flight controller, each drone's keeps what the Betaflight App saved to it;
## only lines that change in the drone file are applied on top. This starts it over from
## Betaflight's defaults plus the drone file.
func _on_reset_fc() -> void:
	if current.get("key", "") == "":
		_status.text = "Save the drone first."
		return
	reset_fc_requested.emit(current)
	_status.text = "Flight controller of %s reset to its drone file." % current.name


func _on_close() -> void:
	visible = false
	closed.emit()
