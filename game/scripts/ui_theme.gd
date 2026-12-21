class_name UiTheme
extends RefCounted
## The look of every menu and screen: dark glass panels, one accent colour, large buttons
## that light up under the mouse, the keyboard focus and the radio's sticks alike.

const ACCENT := Color(1.0, 0.55, 0.12)        # orange, the colour of the selection
const ACCENT_DIM := Color(1.0, 0.55, 0.12, 0.25)
const INFO := Color(0.45, 0.78, 1.0)          # headings, live values
const GOOD := Color(0.35, 0.9, 0.45)
const WARN := Color(1.0, 0.78, 0.25)
const BAD := Color(1.0, 0.35, 0.3)
const TEXT := Color(0.93, 0.95, 0.98)
const MUTED := Color(0.62, 0.66, 0.72)
const PANEL := Color(0.06, 0.07, 0.09, 0.92)
const CARD := Color(0.11, 0.12, 0.15, 0.95)

static var _theme: Theme


static func get_theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font_size = 16

	var normal := _box(CARD, Color(1, 1, 1, 0.06), 1, 6)
	normal.set_content_margin_all(10)
	normal.content_margin_left = 16
	normal.content_margin_right = 16
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.17, 0.18, 0.22)
	hover.border_color = ACCENT
	var focus := normal.duplicate() as StyleBoxFlat
	focus.bg_color = Color(0, 0, 0, 0)
	focus.border_color = ACCENT
	focus.set_border_width_all(2)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.32, 0.17, 0.05)
	pressed.border_color = ACCENT
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.09, 0.1, 0.12, 0.8)
	for cls in ["Button", "OptionButton", "CheckButton", "CheckBox"]:
		t.set_stylebox("focus", cls, focus)
		# A switch shows its state with its knob, not by lighting up the whole row.
		var toggle_style: bool = cls in ["CheckButton", "CheckBox"]
		t.set_stylebox("pressed", cls, StyleBoxEmpty.new() if toggle_style else pressed)
		t.set_stylebox("hover_pressed", cls, StyleBoxEmpty.new() if toggle_style else pressed)
		t.set_stylebox("normal", cls, StyleBoxEmpty.new() if toggle_style else normal)
		t.set_stylebox("hover", cls, StyleBoxEmpty.new() if toggle_style else hover)
		t.set_stylebox("disabled", cls, disabled)
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_hover_color", cls, Color.WHITE)
		t.set_color("font_focus_color", cls, Color.WHITE)
		t.set_color("font_pressed_color", cls, Color.WHITE)
		t.set_color("font_disabled_color", cls, MUTED.darkened(0.3))

	var field := _box(Color(0.03, 0.035, 0.045, 0.95), Color(1, 1, 1, 0.1), 1, 4)
	field.set_content_margin_all(6)
	var field_focus := field.duplicate() as StyleBoxFlat
	field_focus.border_color = ACCENT
	for cls in ["LineEdit", "TextEdit", "SpinBox"]:
		t.set_stylebox("normal", cls, field)
		t.set_stylebox("focus", cls, field_focus)
	t.set_stylebox("panel", "ItemList", field)
	t.set_stylebox("focus", "ItemList", field_focus)
	t.set_stylebox("selected", "ItemList", _box(ACCENT_DIM, ACCENT, 1, 3))
	t.set_stylebox("selected_focus", "ItemList", _box(ACCENT_DIM, ACCENT, 1, 3))
	t.set_stylebox("panel", "PanelContainer", _box(PANEL, Color(0, 0, 0, 0), 0, 0))
	t.set_stylebox("panel", "PopupMenu", _box(CARD, ACCENT, 1, 4))
	t.set_color("font_color", "Label", TEXT)

	# Sliders: a thick track that fills with the accent colour.
	var track := _box(Color(1, 1, 1, 0.12), Color(0, 0, 0, 0), 0, 3)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	var fill := _box(ACCENT, Color(0, 0, 0, 0), 0, 3)
	fill.content_margin_top = 3
	fill.content_margin_bottom = 3
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)
	_theme = t
	return t


static func _box(bg: Color, border: Color, border_w: int, radius: int) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = bg
	b.border_color = border
	b.set_border_width_all(border_w)
	b.set_corner_radius_all(radius)
	b.anti_aliasing = true
	return b


## A rounded card for grouping things on a screen.
static func card(color := CARD, accent := false) -> StyleBoxFlat:
	var b := _box(color, ACCENT if accent else Color(1, 1, 1, 0.07), 2 if accent else 1, 10)
	b.set_content_margin_all(16)
	return b


static func label(text: String, size := 16, color := TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


## Small caps-like heading above a group of controls.
static func heading(text: String) -> Label:
	return label(text.to_upper(), 13, INFO)
