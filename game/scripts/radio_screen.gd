class_name RadioScreen
extends Control
## The radio, drawn: both gimbals with the sticks where they are now, the switches, and
## the twelve channels Betaflight gets, with the drone's modes on the AUX channels (as in
## Betaflight's Receiver and Modes tabs). The stick and switch setups run here too, with
## the stick to move drawn on the radio; a stick held at full deflection for a moment
## moves the setup on by itself, so both hands stay on the sticks.

signal closed
signal saved

## Betaflight mode ids (permanent box ids, as in "aux" CLI lines) -> name.
const MODE_NAMES := {0: "ARM", 1: "ANGLE", 2: "HORIZON", 3: "ALT HOLD", 5: "MAG", 6: "HEADFREE",
	13: "BEEPER", 15: "LED LOW", 19: "OSD OFF", 26: "BLACKBOX", 27: "FAILSAFE", 28: "AIR MODE",
	35: "TURTLE", 36: "PREARM", 39: "VTX PIT", 46: "PARALYZE", 53: "READY", 54: "LAP RESET"}

const STEP_TITLES := {"rest": "CENTRE THE STICKS", "throttle": "THROTTLE FULLY UP",
	"roll": "ROLL FULLY RIGHT", "pitch": "PITCH FULLY UP", "yaw": "YAW FULLY RIGHT"}

var rc: RcInput
## channel index (4 = AUX1) -> [[mode name, low us, high us], ...] from the drone's CLI
var modes := {}
var arm_aux := 0
var error := ""

var _radio: StickDrawing
var _rc3: RadioView  ## the DJI RC3 in 3D (game/assets/rc3), instead of the drawing
var _bars: ChannelBars
var _raw: RawInputs
var _device: OptionButton
var _preset: Label
var _wizard: PanelContainer
var _step_title: Label
var _step_hint: Label
var _step_count: Label
var _hold: ProgressBar
var _error: Label
var _status: Label
var _next_btn: Button
var _mid_btn: Button
var _actions: HBoxContainer
var _sticks_btn: Button
var _switches_btn: Button
var _status_until := 0.0
var _was_active := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UiTheme.get_theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.035, 0.045, 0.97)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 28)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 14)
	margin.add_child(root)

	# Title bar: which radio, and whether the sim knows it.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 16)
	root.add_child(top)
	var title := UiTheme.label("RADIO", 30, Color.WHITE)
	top.add_child(title)
	_device = OptionButton.new()
	_device.custom_minimum_size.x = 280
	_device.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_device.item_selected.connect(_on_device_picked)
	top.add_child(_device)
	_preset = UiTheme.label("", 14, UiTheme.MUTED)
	_preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_preset.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top.add_child(_preset)

	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 16)
	root.add_child(cols)

	# Left: the setup step (while one runs), the radio, the raw inputs.
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 12)
	cols.add_child(left)

	_wizard = PanelContainer.new()
	_wizard.add_theme_stylebox_override("panel", UiTheme.card(Color(0.13, 0.09, 0.05, 0.97), true))
	left.add_child(_wizard)
	var wv := VBoxContainer.new()
	wv.add_theme_constant_override("separation", 6)
	_wizard.add_child(wv)
	var wt := HBoxContainer.new()
	wv.add_child(wt)
	_step_title = UiTheme.label("", 26, Color.WHITE)
	_step_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wt.add_child(_step_title)
	_step_count = UiTheme.label("", 14, UiTheme.ACCENT)
	wt.add_child(_step_count)
	_step_hint = UiTheme.label("", 15, UiTheme.TEXT)
	_step_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	wv.add_child(_step_hint)
	_hold = ProgressBar.new()
	_hold.show_percentage = false
	_hold.custom_minimum_size.y = 6
	_hold.max_value = 1.0
	var hold_fill := StyleBoxFlat.new()
	hold_fill.bg_color = UiTheme.ACCENT
	hold_fill.set_corner_radius_all(3)
	var hold_bg := StyleBoxFlat.new()
	hold_bg.bg_color = Color(1, 1, 1, 0.1)
	hold_bg.set_corner_radius_all(3)
	_hold.add_theme_stylebox_override("fill", hold_fill)
	_hold.add_theme_stylebox_override("background", hold_bg)
	wv.add_child(_hold)
	_error = UiTheme.label("", 15, UiTheme.BAD)
	_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	wv.add_child(_error)
	var wb := HBoxContainer.new()
	wb.add_theme_constant_override("separation", 10)
	wv.add_child(wb)
	_next_btn = _button(wb, "NEXT  (Enter)", confirm)
	_mid_btn = _button(wb, "NO MIDDLE POSITION  (Space)", no_middle)
	_button(wb, "CANCEL  (Esc)", cancel)

	var radio_card := PanelContainer.new()
	radio_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	radio_card.add_theme_stylebox_override("panel", UiTheme.card())
	left.add_child(radio_card)
	_radio = StickDrawing.new()
	_radio.screen = self
	_radio.custom_minimum_size = Vector2(480, 260)
	radio_card.add_child(_radio)
	_rc3 = RadioView.new()
	_rc3.custom_minimum_size = Vector2(480, 260)
	_rc3.visible = false
	radio_card.add_child(_rc3)

	var raw_card := PanelContainer.new()
	var raw_sb := UiTheme.card()
	raw_sb.set_content_margin_all(10)
	raw_card.add_theme_stylebox_override("panel", raw_sb)
	left.add_child(raw_card)
	_raw = RawInputs.new()
	_raw.screen = self
	_raw.custom_minimum_size = Vector2(0, 64)
	raw_card.add_child(_raw)

	# Right: the channels.
	var right := PanelContainer.new()
	right.custom_minimum_size.x = 400
	right.add_theme_stylebox_override("panel", UiTheme.card())
	cols.add_child(right)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 8)
	right.add_child(rv)
	rv.add_child(UiTheme.heading("What Betaflight gets"))
	_bars = ChannelBars.new()
	_bars.screen = self
	_bars.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rv.add_child(_bars)
	rv.add_child(UiTheme.label("Shaded: the drone's modes on each AUX channel; lit when on.", 13, UiTheme.MUTED))

	# Bottom: what you can do.
	_actions = HBoxContainer.new()
	_actions.add_theme_constant_override("separation", 12)
	root.add_child(_actions)
	_sticks_btn = _button(_actions, "CALIBRATE STICKS  (F1)", func(): start("sticks"), true)
	_switches_btn = _button(_actions, "SET UP SWITCHES  (F3)", func(): start("switches"), true)
	_status = UiTheme.label("", 15, UiTheme.GOOD)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_actions.add_child(_status)
	_button(_actions, "BACK  (Esc)", cancel, true)


func _button(parent: Control, text: String, cb: Callable, focusable := false) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	# Enter and Space belong to the setup, not to whichever button has the focus.
	if not focusable:
		b.focus_mode = Control.FOCUS_NONE
	parent.add_child(b)
	return b


## Shows the screen; `wizard` "sticks" or "switches" starts that setup straight away.
## Without a stick setup for this radio, the stick setup starts anyway.
func open(wizard := "") -> void:
	visible = true
	error = ""
	_refresh_devices()
	if rc.wizard_active() and wizard == "":
		pass  # a setup already running (a radio plugged in) carries on
	elif rc.device >= 0 and (wizard == "sticks" or not rc.is_complete()):
		start("sticks")
	elif wizard == "switches":
		start("switches")
	if not rc.wizard_active():
		_sticks_btn.grab_focus.call_deferred()


## The drone's modes per AUX channel, from its Betaflight CLI (aux lines).
func set_cli(cli: String) -> void:
	modes.clear()
	for line in cli.split("\n"):
		var w := line.strip_edges().split(" ", false)
		if w.size() < 6 or w[0] != "aux" or int(w[5]) <= int(w[4]):
			continue
		var ch := 4 + int(w[3])
		if not modes.has(ch):
			modes[ch] = []
		# The last line for a slot wins, as in the CLI; slots rarely repeat, so just append.
		modes[ch].append([MODE_NAMES.get(int(w[2]), "MODE %s" % w[2]), int(w[4]), int(w[5])])
	arm_aux = rc.arm_aux if rc else 0


func start(which: String) -> void:
	if rc.device < 0:
		_show_status("No radio connected", UiTheme.BAD)
		return
	if which == "switches" and not rc.is_complete():
		which = "sticks"
	rc.wizard_start(which == "switches")
	error = ""


func confirm() -> void:
	if rc.wizard_active():
		error = rc.wizard_confirm()


func no_middle() -> void:
	if rc.wizard_active():
		error = rc.wizard_no_middle()


## Esc: out of the setup (back to the old one), or off the screen.
func cancel() -> void:
	if rc.wizard_active():
		if rc.wizard_skip():
			error = ""
			_show_status("Setup cancelled; the radio stays as it was", UiTheme.WARN)
		else:
			error = "This radio needs its sticks set up before you can fly. Esc again goes back to the menu."
			rc.wizard_step = -1
		return
	visible = false
	closed.emit()


## Keys while the screen shows. Returns true when the key was used.
func handle_key(key: int) -> bool:
	match key:
		KEY_ENTER, KEY_KP_ENTER:
			if rc.wizard_active():
				confirm()
				return true
		KEY_SPACE:
			if rc.wizard_active():
				no_middle()
				return true
		KEY_ESCAPE:
			cancel()
			return true
		KEY_F1:
			start("sticks")
			return true
		KEY_F3:
			start("switches")
			return true
	return false


func _show_status(text: String, color := UiTheme.GOOD) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)
	_status_until = Time.get_ticks_msec() / 1000.0 + 4.0


func _refresh_devices() -> void:
	_device.clear()
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		_device.add_item(rc.device_name if rc.device >= 0 else "No radio connected")
		_device.disabled = true
	else:
		_device.disabled = pads.size() < 2
		for p in pads:
			_device.add_item(Input.get_joy_name(p), p)
			if p == rc.device:
				_device.select(_device.item_count - 1)


func _on_device_picked(i: int) -> void:
	var p := _device.get_item_id(i)
	if p == rc.device:
		return
	rc.device = p
	rc.device_name = Input.get_joy_name(p)
	rc.preset = RadioPresets.identify(rc.device_name, Input.get_joy_info(p))
	rc.clear_toggles()
	if not rc.load_map():
		start("sticks")


func _process(delta: float) -> void:
	if not visible:
		return
	var active := rc.wizard_active()
	if active:
		rc.wizard_update()
		if rc.wizard_hold(rc.sample_all(), delta):
			error = rc.wizard_confirm()
	elif _was_active and rc.is_complete():
		_show_status("Saved. Sticks and switches are ready to fly.")
		saved.emit()
	_was_active = active

	var key := rc.wizard_key()
	_wizard.visible = active or error != ""
	_actions.visible = not active
	if active:
		var n := rc.wizard_step + 1
		_step_count.text = ("SWITCHES" if rc.wizard_switch_mode() else "STICKS") + "  %d / %d" % [n, rc.wizard_count()]
		_step_title.text = _title(key)
		_step_hint.text = _hint(key)
		_hold.visible = key in RcInput.REQUIRED
		_hold.value = rc.hold_progress
		_mid_btn.visible = key.ends_with(":mid")
		_next_btn.visible = true
	else:
		_step_count.text = ""
		_step_title.text = "RADIO SETUP"
		_step_hint.text = ""
		_hold.visible = false
		_mid_btn.visible = false
		_next_btn.visible = false
	_error.text = error
	_error.visible = error != ""

	if rc.device < 0:
		_preset.text = "Plug in your radio by USB in joystick (HID) mode."
	elif rc.preset != "":
		_preset.text = "%s: %s" % [RadioPresets.title(rc.preset), RadioPresets.note(rc.preset)]
	else:
		_preset.text = "Any USB joystick works: set up the sticks, then the switches you use."
	_switches_btn.disabled = not rc.is_complete()
	if Time.get_ticks_msec() / 1000.0 > _status_until:
		_status.text = ""
	var in_3d := rc.device >= 0 and rc.preset == RadioPresets.DJI_RC3 and ResourceLoader.exists(RadioView.MODEL)
	_rc3.visible = in_3d
	if in_3d:
		var v := rc.stick_values()
		var left := Vector2(v.get("yaw", 0.0), float(v.get("throttle", 0.0)) * 2.0 - 1.0 if v.has("throttle") else -1.0)
		var right := Vector2(v.get("roll", 0.0), v.get("pitch", 0.0))
		var step := rc.wizard_key()
		_rc3.show_sticks(left, right, step if step in RcInput.REQUIRED else "")
	_radio.visible = not in_3d
	if not in_3d:
		_radio.queue_redraw()
	_bars.queue_redraw()
	_raw.queue_redraw()


func _title(key: String) -> String:
	if STEP_TITLES.has(key):
		return STEP_TITLES[key]
	if key == "rest":
		return "SWITCHES OFF"
	if key.contains(":"):
		var i := RcInput.SWITCHES.find(key.get_slice(":", 0))
		var pos := key.get_slice(":", 1)
		return "AUX%d  ·  %s POSITION%s" % [i + 1, pos.to_upper(), "  ·  " + _modes_text(4 + i) if modes.has(4 + i) else ""]
	return ""


func _hint(key: String) -> String:
	match key:
		"rest":
			if rc.wizard_switch_mode():
				return "Put every switch in its OFF position, sticks centred, throttle down. Then press Enter. Esc keeps the switches you have."
			return "Let go of roll, pitch and yaw so they centre, put the throttle fully DOWN and every switch OFF. Then press Enter."
		"throttle", "roll", "pitch", "yaw":
			return "Move the stick shown on the radio as far as it goes and hold it there. The setup moves on by itself after a moment (or press Enter)."
	var i := RcInput.SWITCHES.find(key.get_slice(":", 0))
	match key.get_slice(":", 1):
		"low":
			var t := "Put the switch you use for AUX%d in its LOW position (near 1000 in your real quad's Receiver tab), then press Enter. For a push button, just press Enter. Esc when you are done; the rest stay free." % (i + 1)
			if i == rc.arm_aux:
				t += "\nThis is the drone's ARM channel. Without a switch on it, the sim arms by itself when the throttle is down."
			return t
		"high":
			return "Now its HIGH position (near 2000), then press Enter. A push button: press and release it, then press Enter."
		"mid":
			return "Now its MIDDLE position, then press Enter. No middle position: press Space."
	return ""


func _modes_text(ch: int) -> String:
	var names := []
	for m in modes.get(ch, []):
		names.append(m[0])
	return " / ".join(names)


## Which part of the radio the current step is about, for the drawing.
func target() -> Dictionary:
	var key := rc.wizard_key()
	match key:
		"rest":
			return {} if rc.wizard_switch_mode() else {"roll": 0.0, "pitch": 0.0, "yaw": 0.0, "throttle": 0.0}
		"throttle":
			return {"throttle": 1.0}
		"roll":
			return {"roll": 1.0}
		"pitch":
			return {"pitch": 1.0}
		"yaw":
			return {"yaw": 1.0}
	if key.contains(":"):
		return {"aux": RcInput.SWITCHES.find(key.get_slice(":", 0))}
	return {}


# =================================================================== drawing

## The transmitter (mode 2): throttle and yaw on the left gimbal, pitch and roll on the
## right, the AUX switches along the top.
class StickDrawing extends Control:
	var screen: RadioScreen

	func _draw() -> void:
		var rc := screen.rc
		var r := Rect2(Vector2.ZERO, size)
		var font := get_theme_default_font()
		var t := Time.get_ticks_msec() / 1000.0
		var target := screen.target()
		var sticks := rc.stick_values() if rc.device >= 0 else {}

		# Body.
		var bw := minf(r.size.x, r.size.y * 2.1)
		var bh := minf(r.size.y, bw / 2.1)
		var body := Rect2(r.position + (r.size - Vector2(bw, bh)) / 2.0, Vector2(bw, bh))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.15, 0.16, 0.19)
		sb.border_color = Color(1, 1, 1, 0.08)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(int(bh * 0.18))
		sb.anti_aliasing = true
		draw_style_box(sb, body)

		# Switches along the top edge.
		var ch := rc.channels()
		var sw_y := body.position.y + bh * 0.06
		var sw_h := bh * 0.16
		var slot_w := bw / 10.0
		for i in RcInput.AUX_COUNT:
			var cx := body.position.x + slot_w * (1.0 + i)
			var mapped := rc.map.has(RcInput.SWITCHES[i])
			var is_target: bool = target.get("aux", -1) == i
			var track := Rect2(cx - 5, sw_y, 10, sw_h)
			var col := Color(1, 1, 1, 0.12)
			if is_target:
				col = UiTheme.ACCENT.lerp(Color.WHITE, 0.5 + 0.5 * sin(t * 6.0))
			draw_rect(track, col, true)
			if mapped or is_target:
				var us: int = ch[4 + i] if mapped else 1000
				var f := clampf((us - 1000) / 1000.0, 0.0, 1.0)
				var knob := Vector2(cx, sw_y + sw_h * (1.0 - f))
				var on := _mode_on(4 + i, us)
				draw_circle(knob, 7.0, UiTheme.GOOD if on else (UiTheme.INFO if mapped else UiTheme.MUTED))
			var label := "AUX%d" % (i + 1)
			var lc := UiTheme.TEXT if mapped else UiTheme.MUTED.darkened(0.3)
			draw_string(font, Vector2(cx - 20, sw_y + sw_h + 24), label, HORIZONTAL_ALIGNMENT_CENTER, 40, 11, lc)
			var mode := screen._modes_text(4 + i)
			if mode != "" and mapped:
				draw_string(font, Vector2(cx - 34, sw_y + sw_h + 37), mode, HORIZONTAL_ALIGNMENT_CENTER, 68, 9, UiTheme.MUTED)

		# Gimbals.
		var g := minf(bh * 0.5, bw * 0.24)
		var gy := body.position.y + bh * 0.62
		var left := Vector2(body.position.x + bw * 0.27, gy)
		var right := Vector2(body.position.x + bw * 0.73, gy)
		var lx: float = sticks.get("yaw", 0.0)
		var ly: float = sticks.get("throttle", 0.0) * 2.0 - 1.0
		var rx: float = sticks.get("roll", 0.0)
		var ry: float = sticks.get("pitch", 0.0)
		var left_known := sticks.has("yaw") or sticks.has("throttle")
		var right_known := sticks.has("roll") or sticks.has("pitch")
		var lt := Vector2.INF
		var rt := Vector2.INF
		if target.has("throttle") or target.has("yaw"):
			lt = Vector2(target.get("yaw", lx if sticks.has("yaw") else 0.0),
				float(target.get("throttle", sticks.get("throttle", 0.0))) * 2.0 - 1.0)
		if target.has("roll") or target.has("pitch"):
			rt = Vector2(target.get("roll", rx if sticks.has("roll") else 0.0),
				target.get("pitch", ry if sticks.has("pitch") else 0.0))
		var us := func(f: String, v: float) -> String:
			if not sticks.has(f):
				return "-"
			return str(int(round((1000.0 + 1000.0 * v) if f == "throttle" else (1500.0 + 500.0 * v))))
		_gimbal(left, g, Vector2(lx, ly), left_known, lt, "THROTTLE  %s   YAW  %s" % [us.call("throttle", sticks.get("throttle", 0.0)), us.call("yaw", lx)], t)
		_gimbal(right, g, Vector2(rx, ry), right_known, rt, "PITCH  %s   ROLL  %s" % [us.call("pitch", ry), us.call("roll", rx)], t)
		if rc.device < 0:
			draw_string(font, Vector2(body.position.x, body.get_center().y), "NO RADIO", HORIZONTAL_ALIGNMENT_CENTER, bw, 28, UiTheme.BAD)

	func _mode_on(ch: int, us: int) -> bool:
		for m in screen.modes.get(ch, []):
			if us >= m[1] and us < m[2]:
				return true
		return false

	## One gimbal: square well, crosshair, stick. `target` (or INF) is where the current
	## step wants the stick, drawn as a pulsing ring with an arrow to it.
	func _gimbal(c: Vector2, s: float, v: Vector2, known: bool, target: Vector2, caption: String, t: float) -> void:
		var half := s / 2.0
		var well := StyleBoxFlat.new()
		well.bg_color = Color(0.05, 0.055, 0.07)
		well.set_corner_radius_all(int(s * 0.12))
		well.border_color = UiTheme.ACCENT if target != Vector2.INF else Color(1, 1, 1, 0.08)
		well.set_border_width_all(2)
		well.anti_aliasing = true
		draw_style_box(well, Rect2(c - Vector2(half, half), Vector2(s, s)))
		var grid := Color(1, 1, 1, 0.07)
		draw_line(c - Vector2(half * 0.9, 0), c + Vector2(half * 0.9, 0), grid, 1.0)
		draw_line(c - Vector2(0, half * 0.9), c + Vector2(0, half * 0.9), grid, 1.0)
		draw_arc(c, half * 0.86, 0, TAU, 48, grid, 1.0, true)
		var travel := half * 0.8
		var to_px := func(p: Vector2) -> Vector2: return c + Vector2(p.x, -p.y) * travel
		if target != Vector2.INF:
			var tp: Vector2 = to_px.call(target)
			var pulse := 0.5 + 0.5 * sin(t * 5.0)
			draw_arc(tp, 14.0 + 4.0 * pulse, 0, TAU, 32, Color(UiTheme.ACCENT, 0.5 + 0.5 * pulse), 2.5, true)
			var hp: float = screen.rc.hold_progress
			if hp > 0.0:
				draw_arc(tp, 22.0, -PI / 2.0, -PI / 2.0 + TAU * hp, 40, UiTheme.ACCENT, 4.0, true)
			var from: Vector2 = c if not known else to_px.call(v)
			if from.distance_to(tp) > 30.0:
				var d := (tp - from).normalized()
				var a := from + d * 18.0
				var b := tp - d * 20.0
				draw_line(a, b, Color(UiTheme.ACCENT, 0.6), 3.0, true)
				draw_line(b, b - d.rotated(0.5) * 10.0, Color(UiTheme.ACCENT, 0.6), 3.0, true)
				draw_line(b, b - d.rotated(-0.5) * 10.0, Color(UiTheme.ACCENT, 0.6), 3.0, true)
		if known:
			var p: Vector2 = to_px.call(v)
			draw_line(c, p, Color(1, 1, 1, 0.25), 3.0, true)
			draw_circle(p, 11.0, Color(0.02, 0.02, 0.03))
			draw_circle(p, 9.0, UiTheme.TEXT)
			draw_circle(p, 4.0, UiTheme.ACCENT)
		else:
			draw_string(get_theme_default_font(), c + Vector2(-half, 6), "?", HORIZONTAL_ALIGNMENT_CENTER, s, 22, UiTheme.MUTED)
		draw_string(get_theme_default_font(), c + Vector2(-half - 30, half + 22), caption, HORIZONTAL_ALIGNMENT_CENTER, s + 60, 12, UiTheme.MUTED)


## The 12 channels as bars from 1000 to 2000, with the drone's mode ranges on the AUX ones.
class ChannelBars extends Control:
	var screen: RadioScreen
	const NAMES := ["Roll", "Pitch", "Throttle", "Yaw"]

	func _draw() -> void:
		var rc := screen.rc
		var ch := rc.channels()
		var font := get_theme_default_font()
		var n := 4 + RcInput.AUX_COUNT
		var row_h := minf(size.y / n, 44.0)
		var label_w := 96.0
		var value_w := 52.0
		var bar_w := size.x - label_w - value_w - 8.0
		var target := screen.target()
		for i in n:
			var y := i * row_h
			var mapped := i < 4 and rc.is_complete() or i >= 4 and rc.map.has(RcInput.SWITCHES[i - 4])
			var name: String = NAMES[i] if i < 4 else "AUX%d" % (i - 3)
			var hot: bool = (i >= 4 and target.get("aux", -1) == i - 4) or (i < 4 and target.has(["roll", "pitch", "throttle", "yaw"][i]))
			var lc := UiTheme.ACCENT if hot else (UiTheme.TEXT if mapped else UiTheme.MUTED.darkened(0.3))
			draw_string(font, Vector2(0, y + row_h * 0.62), "%d  %s" % [i + 1, name], HORIZONTAL_ALIGNMENT_LEFT, label_w, 14, lc)
			var bar := Rect2(label_w, y + row_h * 0.22, bar_w, row_h * 0.56)
			draw_rect(bar, Color(1, 1, 1, 0.06), true)
			# Mode ranges (Betaflight shows modes from 900 to 2100).
			for m in screen.modes.get(i, []):
				var x0 := bar.position.x + bar_w * clampf((m[1] - 900) / 1200.0, 0.0, 1.0)
				var x1 := bar.position.x + bar_w * clampf((m[2] - 900) / 1200.0, 0.0, 1.0)
				var on: bool = mapped and ch[i] >= m[1] and ch[i] < m[2]
				var mc: Color = UiTheme.GOOD if on else Color(0.45, 0.78, 1.0, 0.16)
				if on:
					mc.a = 0.35
				draw_rect(Rect2(x0, bar.position.y, x1 - x0, bar.size.y), mc, true)
				draw_string(font, Vector2(x0 + 4, bar.position.y + bar.size.y * 0.72), m[0], HORIZONTAL_ALIGNMENT_LEFT, x1 - x0 - 6, 10,
					Color.WHITE if on else UiTheme.MUTED)
			if mapped:
				var f := clampf((ch[i] - 900) / 1200.0, 0.0, 1.0)
				var px := bar.position.x + bar_w * f
				draw_rect(Rect2(bar.position.x, bar.position.y + bar.size.y - 3, px - bar.position.x, 3), UiTheme.ACCENT, true)
				draw_line(Vector2(px, bar.position.y - 2), Vector2(px, bar.end.y + 2), Color.WHITE, 2.0)
				draw_string(font, Vector2(size.x - value_w, y + row_h * 0.62), str(ch[i]), HORIZONTAL_ALIGNMENT_RIGHT, value_w, 14, UiTheme.INFO)
			else:
				draw_string(font, Vector2(size.x - value_w - 20, y + row_h * 0.62), "free" if i >= 4 else "-", HORIZONTAL_ALIGNMENT_RIGHT, value_w + 20, 12, UiTheme.MUTED.darkened(0.3))


## What the radio sends over USB before any setup: every axis and button.
class RawInputs extends Control:
	var screen: RadioScreen

	func _draw() -> void:
		var rc := screen.rc
		var font := get_theme_default_font()
		draw_string(font, Vector2(0, 12), "USB INPUTS", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UiTheme.INFO)
		if rc.device < 0:
			draw_string(font, Vector2(0, 36), "Godot sees %d controller(s)." % Input.get_connected_joypads().size(), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.MUTED)
			return
		var axes := 6
		var aw := (size.x * 0.5) / axes
		for i in axes:
			var x := i * aw
			var v := rc.axis(i)
			var bar := Rect2(x + 4, 22, aw - 12, 10)
			draw_rect(bar, Color(1, 1, 1, 0.08), true)
			var mid := bar.position.x + bar.size.x / 2.0
			var px := mid + v * bar.size.x / 2.0
			draw_rect(Rect2(minf(mid, px), bar.position.y, absf(px - mid), bar.size.y), UiTheme.INFO, true)
			draw_string(font, Vector2(x + 4, 50), "A%d  %+.2f" % [i, v], HORIZONTAL_ALIGNMENT_LEFT, aw, 11, UiTheme.MUTED)
		var bx0 := size.x * 0.52
		var per_row := 12
		var bs := minf((size.x - bx0) / per_row, 22.0)
		for i in 24:
			var c := Vector2(bx0 + (i % per_row) * bs + bs / 2.0, 24 + (i / per_row) * bs)
			var on := rc.button(i)
			draw_circle(c, bs * 0.32, UiTheme.ACCENT if on else Color(1, 1, 1, 0.08))
			draw_string(font, c + Vector2(-bs / 2.0, 4), str(i), HORIZONTAL_ALIGNMENT_CENTER, bs, 9,
				Color.BLACK if on else UiTheme.MUTED)
