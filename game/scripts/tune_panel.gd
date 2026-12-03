class_name QuickTune
extends PanelContainer
## Quick-tune panel (M1.5, key T): the Betaflight values pilots change most, for the
## profiles the drone flies with (the PID and rate profiles its CLI selects last). Changes
## are kept as a small CLI overlay per drone (user://tune/<drone>.txt) applied after the
## drone's own settings, so the drone file stays as it is and "Reset" goes back to it.
## Applying restarts Betaflight with the new settings, which takes a few seconds.

signal apply_requested
signal closed

const DIR := "user://tune"

## [key, label, profile ("pid" or "rate"), min, max, step, default, hint]
## Defaults are Betaflight 2025.12's (pid.c, controlrate_profile.c).
const ROWS := [
	"Rates (Actual: centre and max in deg/s)",
	["roll_rc_rate", "Roll centre", "rate", 1, 255, 1, 7, "x10"],
	["roll_srate", "Roll max", "rate", 0, 255, 1, 67, "x10"],
	["roll_expo", "Roll expo", "rate", 0, 100, 1, 0, "%"],
	["pitch_rc_rate", "Pitch centre", "rate", 1, 255, 1, 7, "x10"],
	["pitch_srate", "Pitch max", "rate", 0, 255, 1, 67, "x10"],
	["pitch_expo", "Pitch expo", "rate", 0, 100, 1, 0, "%"],
	["yaw_rc_rate", "Yaw centre", "rate", 1, 255, 1, 7, "x10"],
	["yaw_srate", "Yaw max", "rate", 0, 255, 1, 67, "x10"],
	["yaw_expo", "Yaw expo", "rate", 0, 100, 1, 0, "%"],
	"Throttle",
	["thr_mid", "Throttle mid (stick)", "rate", 0, 100, 1, 50, "%"],
	["thr_hover", "Throttle at mid", "rate", 0, 100, 1, 50, "%"],
	["thr_expo", "Throttle expo", "rate", 0, 100, 1, 0, "%"],
	["throttle_limit_percent", "Throttle limit", "rate", 25, 100, 1, 100, "%"],
	"PID sliders (Betaflight recomputes the PIDs from these)",
	["simplified_master_multiplier", "Master multiplier", "pid", 0, 200, 5, 100, "%"],
	["simplified_d_gain", "Damping (D)", "pid", 0, 200, 5, 100, "%"],
	["simplified_pi_gain", "Tracking (P and I)", "pid", 0, 200, 5, 100, "%"],
	["simplified_feedforward_gain", "Stick response (FF)", "pid", 0, 200, 5, 100, "%"],
	["simplified_pitch_pi_gain", "Pitch tracking", "pid", 0, 200, 5, 100, "%"],
	"Angle mode",
	["angle_limit", "Angle limit", "pid", 10, 80, 1, 60, "°"],
]

var drone_key := ""
var base_cli := ""      ## the drone's own Betaflight settings
var base := {}          ## key -> value in the drone's own settings
var _inputs := {}
var _rate_info: Label
var _status: Label
var _loading := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.07, 0.08, 0.1, 0.96)
	bg.set_content_margin_all(16)
	add_theme_stylebox_override("panel", bg)
	var root := VBoxContainer.new()
	add_child(root)
	var title := Label.new()
	title.text = "Quick tune"
	title.add_theme_font_size_override("font_size", 22)
	root.add_child(title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 6
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 14)
	scroll.add_child(grid)
	for r in ROWS:
		if r is String:
			# Section titles start a new row of the 3-pair grid.
			while grid.get_child_count() % 6 != 0:
				grid.add_child(Control.new())
			var h := Label.new()
			h.text = r
			h.add_theme_color_override("font_color", Color(0.55, 0.75, 1.0))
			grid.add_child(h)
			for i in 5:
				grid.add_child(Control.new())
			continue
		var l := Label.new()
		l.text = r[1]
		grid.add_child(l)
		var s := SpinBox.new()
		s.min_value = r[3]
		s.max_value = r[4]
		s.step = r[5]
		s.suffix = r[7]
		s.select_all_on_focus = true
		s.custom_minimum_size.x = 110
		s.value_changed.connect(func(_v): _on_edit())
		grid.add_child(s)
		_inputs[r[0]] = s
	_rate_info = Label.new()
	root.add_child(_rate_info)
	var bottom := HBoxContainer.new()
	root.add_child(bottom)
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bottom.add_child(_status)
	for b in [["Reset to drone file", _on_reset], ["Apply and restart", _on_apply], ["Close (Esc)", _on_close]]:
		var btn := Button.new()
		btn.text = b[0]
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(b[1])
		bottom.add_child(btn)


## Opens the panel for a drone: its key and its own Betaflight settings.
func open(key: String, cli: String) -> void:
	drone_key = key
	base_cli = cli
	base = effective(cli)
	var now := effective(cli + "\n" + overlay(key))
	_loading = true
	for r in ROWS:
		if r is String:
			continue
		_inputs[r[0]].value = float(now.get(r[0], r[6]))
	_loading = false
	visible = true
	_on_edit()
	_status.text = "Tuning %s. Changes are kept apart from the drone file." % key.get_slice(":", 1) \
		if overlay(key) == "" else "This drone has a quick tune on top of its file."


## Values of the tune keys for the profiles a CLI text flies with: the PID and rate profile
## selected last, as `diff all` leaves them.
static func effective(cli: String) -> Dictionary:
	var pid_kind := {}
	for r in ROWS:
		if not r is String:
			pid_kind[r[0]] = r[2]
	var per := {"pid": {}, "rate": {}}  # profile index -> {key: value}
	var cur := {"pid": 0, "rate": 0}
	for raw in cli.split("\n"):
		var line := raw.strip_edges()
		if line.begins_with("profile "):
			cur.pid = int(line.substr(8))
		elif line.begins_with("rateprofile "):
			cur.rate = int(line.substr(12))
		elif line.begins_with("set "):
			var kv := line.substr(4).split("=", true, 1)
			if kv.size() != 2:
				continue
			var k := kv[0].strip_edges()
			if not pid_kind.has(k):
				continue
			var kind: String = pid_kind[k]
			if not per[kind].has(cur[kind]):
				per[kind][cur[kind]] = {}
			per[kind][cur[kind]][k] = float(kv[1].strip_edges())
	var out := {"_pid_profile": cur.pid, "_rate_profile": cur.rate}
	for kind in ["pid", "rate"]:
		out.merge(per[kind].get(cur[kind], {}))
	return out


static func overlay_path(key: String) -> String:
	return DIR.path_join(key.replace(":", "_") + ".txt")


## The quick-tune CLI lines saved for a drone ("" when none).
static func overlay(key: String) -> String:
	if not FileAccess.file_exists(overlay_path(key)):
		return ""
	return FileAccess.get_file_as_string(overlay_path(key))


## CLI lines that take the drone's own settings to the panel's values.
func build_overlay() -> String:
	var pid := []
	var rate := []
	var sliders := false
	for r in ROWS:
		if r is String:
			continue
		var v := int(_inputs[r[0]].value)
		if v == int(base.get(r[0], r[6])):
			continue
		(pid if r[2] == "pid" else rate).append("set %s = %d" % [r[0], v])
		sliders = sliders or r[0].begins_with("simplified_")
	if pid.is_empty() and rate.is_empty():
		return ""
	var lines := ["# quick tune (fpv-sim)"]
	if not pid.is_empty():
		lines.append("profile %d" % base._pid_profile)
		lines.append_array(pid)
		if sliders:
			lines.append("simplified_tuning apply")
	if not rate.is_empty():
		lines.append("rateprofile %d" % base._rate_profile)
		lines.append_array(rate)
	# Leave the drone's own profile selection last, as it was.
	lines.append("profile %d" % base._pid_profile)
	lines.append("rateprofile %d" % base._rate_profile)
	return "\n".join(lines) + "\n"


func _on_edit() -> void:
	if _loading or _inputs.is_empty():
		return
	var parts := []
	for axis in ["roll", "pitch", "yaw"]:
		parts.append("%s %d to %d °/s" % [axis, int(_inputs[axis + "_rc_rate"].value) * 10,
			maxi(int(_inputs[axis + "_srate"].value), int(_inputs[axis + "_rc_rate"].value)) * 10])
	_rate_info.text = "Rates: " + ",  ".join(parts) + \
		"   (Actual rates; other rate types read these numbers differently)"
	var changes := build_overlay().count("set ")
	_status.text = "%d change%s from the drone file." % [changes, "" if changes == 1 else "s"] if changes > 0 \
		else "Same as the drone file."


func _on_reset() -> void:
	_loading = true
	for r in ROWS:
		if not r is String:
			_inputs[r[0]].value = float(base.get(r[0], r[6]))
	_loading = false
	_on_edit()


func _on_apply() -> void:
	var text := build_overlay()
	if text == "":
		DirAccess.remove_absolute(overlay_path(drone_key))
	else:
		DirAccess.make_dir_recursive_absolute(DIR)
		var f := FileAccess.open(overlay_path(drone_key), FileAccess.WRITE)
		if f == null:
			_status.text = "Could not write " + overlay_path(drone_key)
			return
		f.store_string(text)
		f.close()
	visible = false
	apply_requested.emit()


func _on_close() -> void:
	visible = false
	closed.emit()
