class_name MainMenu
extends Control
## The game's front door and pause menu, laid out like other FPV sims: a column of large
## entries on the left (Fly, Drones, Maps, Radio, Tune, Betaflight App, Settings, Quit) and
## what the entry is about on the right: the drone, map and radio you fly with, the map
## picker, or the settings.
##
## Works with the mouse, the keyboard (arrows, Enter, Esc) and the radio: pitch moves
## through the entries, roll right picks one, roll left goes back. Hands never have to
## leave the sticks to start flying again.

signal fly_requested
signal drones_requested
signal radio_requested
signal tune_requested
signal app_requested
signal quit_requested
signal map_chosen(map_name: String)
signal editor_requested
signal setting_changed(key: String, value: Variant)

const NAV_HIGH := 1800
const NAV_LOW := 1200
const NAV_REPEAT_S := 0.32

## Shown on the map cards.
const MAP_NOTES := {
	"hall": "Indoor sports hall. Lots of room to learn and freestyle.",
	"living_room": "A flat with furniture: tight lines, propwash, walls close by.",
	"warehouse": "Racks and beams to weave through.",
	"park": "Outdoors: trees, benches, open sky.",
	"race_track": "Timed laps through the gates.",
}

var info := {}          ## what the status cards show (see refresh)
var _page := ""
var _entries: VBoxContainer
var _fly_btn: Button
var _content: PanelContainer
var _status_cards := {}  ## name -> [title Label, body Label, dot ColorRect]
var _pages := {}
var _map_buttons := {}
var _maps_listed: Array = []
var _settings := {}      ## key -> control
var _footer: Label
var _version: Label
var _quit_armed_until := 0.0
var _quit_btn: Button
var _nav_dir := 0        ## last stick direction: 1 up, -1 down, 2 right, -2 left, 0 centred
var _nav_t := 0.0
var _nav_ready := false  ## sticks were centred since the menu opened


func _ready() -> void:
	_strip_joypad_ui_events()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UiTheme.get_theme()
	mouse_filter = Control.MOUSE_FILTER_STOP

	# The flight shows through, dimmed, like a pause screen.
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.02, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)

	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 0)
	add_child(row)

	# Left column.
	var side := PanelContainer.new()
	side.custom_minimum_size.x = 340
	var side_bg := StyleBoxFlat.new()
	side_bg.bg_color = Color(0.035, 0.04, 0.05, 0.97)
	side_bg.border_color = UiTheme.ACCENT
	side_bg.border_width_right = 2
	side_bg.content_margin_left = 36
	side_bg.content_margin_right = 28
	side_bg.content_margin_top = 40
	side_bg.content_margin_bottom = 24
	side.add_theme_stylebox_override("panel", side_bg)
	row.add_child(side)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	side.add_child(col)
	var title := UiTheme.label("FPV SIM", 44, Color.WHITE)
	col.add_child(title)
	var bar := ColorRect.new()
	bar.color = UiTheme.ACCENT
	bar.custom_minimum_size = Vector2(64, 4)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.add_child(bar)
	_version = UiTheme.label("Betaflight in the loop", 13, UiTheme.MUTED)
	col.add_child(_version)
	var gap := Control.new()
	gap.custom_minimum_size.y = 28
	col.add_child(gap)

	_entries = VBoxContainer.new()
	_entries.add_theme_constant_override("separation", 8)
	col.add_child(_entries)
	_fly_btn = _entry("FLY", func(): fly_requested.emit(), "home")
	_fly_btn.add_theme_font_size_override("font_size", 26)
	_entry("DRONES", func(): drones_requested.emit(), "home")
	_entry("MAPS", func(): show_page("maps"), "maps")
	_entry("RADIO", func(): radio_requested.emit(), "radio")
	_entry("TUNE", func(): tune_requested.emit(), "home")
	_entry("BETAFLIGHT APP", func(): app_requested.emit(), "home")
	_entry("SETTINGS", func(): show_page("settings"), "settings")
	_quit_btn = _entry("QUIT", _on_quit, "home")

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(spacer)
	_footer = UiTheme.label("", 13, UiTheme.MUTED)
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_footer)

	# Right side: the page.
	var right := MarginContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side_name in ["left", "right", "top", "bottom"]:
		right.add_theme_constant_override("margin_" + side_name, 40)
	row.add_child(right)
	_content = PanelContainer.new()
	_content.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	right.add_child(_content)
	_pages["home"] = _build_home()
	_pages["maps"] = _build_maps()
	_pages["settings"] = _build_settings()
	for p in _pages:
		_content.add_child(_pages[p])
	show_page("home")
	visibility_changed.connect(_on_visibility)


func _entry(text: String, cb: Callable, page: String) -> Button:
	var b := Button.new()
	b.text = text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", 20)
	b.custom_minimum_size.y = 46
	b.pressed.connect(cb)
	# The page follows the selection, as in a console menu.
	b.focus_entered.connect(func(): show_page(page))
	b.mouse_entered.connect(func(): b.grab_focus())
	_entries.add_child(b)
	return b


func show_page(page: String) -> void:
	if page == "maps" and _pages.has("maps") and _maps_listed != World.all_maps():
		# The player's maps changed (saved in the editor, imported): list them again.
		var old: Control = _pages.maps
		_map_buttons.clear()
		_pages.maps = _build_maps()
		_content.add_child(_pages.maps)
		_content.move_child(_pages.maps, old.get_index())
		old.queue_free()
		_pages.maps.visible = page == _page
		refresh(info)
	if page == _page:
		return
	_page = page
	for p in _pages:
		_pages[p].visible = p == page


# ---------------------------------------------------------------- home: status cards

func _build_home() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 16)
	v.add_child(UiTheme.heading("Ready to fly"))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 16)
	v.add_child(grid)
	for c in ["drone", "map", "radio", "betaflight"]:
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", UiTheme.card())
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.custom_minimum_size = Vector2(300, 150)
		grid.add_child(card)
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 6)
		card.add_child(cv)
		var head := HBoxContainer.new()
		cv.add_child(head)
		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(10, 10)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(dot)
		var cap := UiTheme.heading({"drone": "Drone", "map": "Map", "radio": "Radio",
			"betaflight": "Flight controller"}[c])
		head.add_child(cap)
		var t := UiTheme.label("", 24, Color.WHITE)
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cv.add_child(t)
		var body := UiTheme.label("", 14, UiTheme.MUTED)
		body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cv.add_child(body)
		_status_cards[c] = [t, body, dot]
	var keys := UiTheme.label(
		"In flight:  Esc menu   R fresh pack   C camera   M next map   U auto flip-over   H flight data\n" +
		"Shortcuts:  B drones   T tune   E map editor   F2 Betaflight App   F1 sticks   F3 switches   F11 full screen", 14, UiTheme.MUTED)
	v.add_child(keys)
	return v


## Updates the status cards. `i` keys: drone, drone_info, map, radio, radio_info,
## radio_state ("ok", "setup", "none"), fc, fc_info, fc_state ("ok", "busy", "error"),
## in_flight (the menu was opened during a flight: Fly reads Resume), version.
func refresh(i: Dictionary) -> void:
	info = i
	if not is_node_ready():
		return
	var flying: bool = i.get("in_flight", false)
	_fly_btn.text = "RESUME" if flying else "FLY"
	if i.get("radio_state", "") != "ok":
		_fly_btn.text += "  (radio setup first)" if not flying else ""
	_set_card("drone", i.get("drone", ""), i.get("drone_info", ""), "ok")
	_set_card("map", World.title(i.get("map", "")), MAP_NOTES.get(i.get("map", ""), ""), "ok")
	_set_card("radio", i.get("radio", ""), i.get("radio_info", ""), i.get("radio_state", "none"))
	_set_card("betaflight", i.get("fc", ""), i.get("fc_info", ""), i.get("fc_state", "busy"))
	for m in _map_buttons:
		_map_buttons[m].button_pressed = m == i.get("map", "")
	_footer.text = "Arrows and Enter, or the radio: pitch to move, roll right to pick, roll left to go back.\nEsc %s." % ("resumes" if flying else "goes back")
	_version.text = i.get("version", "Betaflight in the loop")


func _set_card(c: String, title: String, body: String, state: String) -> void:
	var parts: Array = _status_cards[c]
	parts[0].text = title
	parts[1].text = body
	parts[2].color = {"ok": UiTheme.GOOD, "setup": UiTheme.WARN, "busy": UiTheme.WARN,
		"none": UiTheme.BAD, "error": UiTheme.BAD}.get(state, UiTheme.MUTED)


# ---------------------------------------------------------------- maps

func _build_maps() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 16)
	v.add_child(UiTheme.heading("Pick a map"))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 16)
	v.add_child(grid)
	var group := ButtonGroup.new()
	_maps_listed = World.all_maps()
	for m in _maps_listed:
		var b := Button.new()
		b.toggle_mode = true
		b.button_group = group
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(300, 110)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.text = "%s\n%s" % [World.title(m).to_upper(), MAP_NOTES.get(m, "")]
		b.add_theme_font_size_override("font_size", 17)
		b.pressed.connect(func(): map_chosen.emit(m))
		b.mouse_entered.connect(func(): b.grab_focus())
		grid.add_child(b)
		_map_buttons[m] = b
	var make := Button.new()
	make.text = "MAKE YOUR OWN MAP (E)"
	make.add_theme_font_size_override("font_size", 17)
	make.custom_minimum_size = Vector2(300, 56)
	make.pressed.connect(func(): editor_requested.emit())
	v.add_child(make)
	v.add_child(UiTheme.label("Picking a map puts the drone on its pad there. M changes the map in flight. Your own maps (and ones you import, or drop on the window) are listed too.", 14, UiTheme.MUTED))
	return v


# ---------------------------------------------------------------- settings

func _build_settings() -> Control:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 14)
	scroll.add_child(v)

	v.add_child(UiTheme.heading("Camera"))
	_slider(v, "uptilt_deg", "Camera uptilt", 0, 60, 1, "°")
	_slider(v, "fov_deg", "Field of view (horizontal)", 70, 150, 1, "°")
	_slider(v, "latency_ms", "Video latency", 0, 80, 1, " ms")
	v.add_child(UiTheme.label("Uptilt and FOV also change in flight with the arrow keys. Digital goggles have 20 to 40 ms.", 13, UiTheme.MUTED))

	v.add_child(UiTheme.heading("Screen"))
	_check(v, "fullscreen", "Full screen (F11)")
	_check(v, "debug_overlay", "Flight data overlay (H): altitude, speed, battery, timing")

	v.add_child(UiTheme.heading("Flight"))
	_check(v, "auto_upright", "Auto flip-over (U): turns over by itself after resting upside down")
	return scroll


func _setting_row(parent: Control, text: String) -> HBoxContainer:
	var card := PanelContainer.new()
	var sb := UiTheme.card()
	sb.set_content_margin_all(12)
	card.add_theme_stylebox_override("panel", sb)
	parent.add_child(card)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	card.add_child(h)
	var l := UiTheme.label(text, 16)
	l.custom_minimum_size.x = 260
	h.add_child(l)
	return h


func _slider(parent: Control, key: String, text: String, lo: float, hi: float, step: float, suffix: String) -> void:
	var h := _setting_row(parent, text)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(s)
	var val := UiTheme.label("", 16, UiTheme.INFO)
	val.custom_minimum_size.x = 70
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	h.add_child(val)
	s.value_changed.connect(func(x: float):
		val.text = "%d%s" % [int(x), suffix]
		if not _loading:
			setting_changed.emit(key, x))
	_settings[key] = s


func _check(parent: Control, key: String, text: String) -> void:
	var h := _setting_row(parent, text)
	var c := CheckButton.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	h.add_child(c)
	c.toggled.connect(func(on: bool):
		if not _loading:
			setting_changed.emit(key, on))
	_settings[key] = c


var _loading := false


## Puts the current values into the settings page.
func set_settings(values: Dictionary) -> void:
	_loading = true
	for k in values:
		if not _settings.has(k):
			continue
		var c: Control = _settings[k]
		if c is HSlider:
			c.value = values[k]
			c.value_changed.emit(c.value)  # the value label, without saving again
		elif c is CheckButton:
			c.button_pressed = values[k]
	_loading = false


# ---------------------------------------------------------------- open, back, sticks

func open(page := "home") -> void:
	visible = true
	show_page(page)
	_quit_btn.text = "QUIT"
	_nav_ready = false
	_focus_page_start.call_deferred()


func _focus_page_start() -> void:
	if _page == "maps" and _map_buttons.has(info.get("map", "")):
		_map_buttons[info.map].grab_focus()
	elif _page == "settings":
		_settings["uptilt_deg"].grab_focus()
	else:
		_fly_btn.grab_focus()


func _on_visibility() -> void:
	if not visible:
		_quit_btn.text = "QUIT"


func _on_quit() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now <= _quit_armed_until:
		quit_requested.emit()
		return
	_quit_armed_until = now + 2.5
	_quit_btn.text = "QUIT?  PICK AGAIN"


## Esc: out of a page into the entries, or (on the entries) back to the flight.
func back() -> void:
	var f := get_viewport().gui_get_focus_owner()
	if f != null and not _entries.is_ancestor_of(f) and _page != "home":
		_focus_entry_for(_page)
		return
	fly_requested.emit()


func _focus_entry_for(page: String) -> void:
	var names := {"maps": "MAPS", "settings": "SETTINGS"}
	for b in _entries.get_children():
		if b.text == names.get(page, ""):
			b.grab_focus()
			return
	_fly_btn.grab_focus()


## Call every frame while the menu shows, with the channels the radio sends. Pitch moves
## the selection, roll right picks, roll left goes back. Each move needs the stick to come
## back towards the centre, or a short wait while it is held.
func stick_nav(ch: PackedInt32Array, delta: float) -> void:
	if not visible or ch.size() < 4:
		return
	var dir := 0
	if ch[1] > NAV_HIGH:
		dir = 1
	elif ch[1] < NAV_LOW:
		dir = -1
	elif ch[0] > NAV_HIGH:
		dir = 2
	elif ch[0] < NAV_LOW:
		dir = -2
	if not _nav_ready:
		# Whatever the sticks did when the menu opened doesn't count.
		_nav_ready = dir == 0
		return
	if dir == 0:
		_nav_dir = 0
		return
	if dir == _nav_dir:
		_nav_t -= delta
		if _nav_t > 0.0 or absi(dir) == 2:
			return  # picking and going back never repeat
	_nav_dir = dir
	_nav_t = NAV_REPEAT_S
	match dir:
		1: _press_action("ui_up")
		-1: _press_action("ui_down")
		2: _stick_pick()
		-2: back()


## Roll right: presses the selected button. Quit never closes the game from the radio,
## only from the keyboard or the mouse.
func _stick_pick() -> void:
	var f := get_viewport().gui_get_focus_owner()
	if f == _quit_btn:
		_quit_btn.text = "QUIT: Enter or click"
		return
	if f is BaseButton and not f.disabled:
		if f.toggle_mode:
			f.button_pressed = not f.button_pressed if not f.button_group else true
		f.pressed.emit()


## Godot's own UI actions include gamepad buttons and sticks. A radio is a gamepad to Godot
## (the RC3's C1 is "A", its sticks are the left stick), so it would move through the menus
## and press buttons by itself. The radio navigates through stick_nav only.
static func _strip_joypad_ui_events() -> void:
	for action in InputMap.get_actions():
		if not String(action).begins_with("ui_"):
			continue
		for ev in InputMap.action_get_events(action):
			if ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
				InputMap.action_erase_event(action, ev)


func _press_action(action: String) -> void:
	for pressed in [true, false]:
		var ev := InputEventAction.new()
		ev.action = action
		ev.pressed = pressed
		Input.parse_input_event(ev)
