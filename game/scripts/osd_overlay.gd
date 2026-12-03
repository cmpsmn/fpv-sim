class_name OsdOverlay
extends Control
## Betaflight's OSD drawn like HD goggles show it: a 53 x 20 character grid over the FPV
## view, white with a dark outline. Rows come from FpvSim's snapshot ("osd"); each cell is
## drawn at its own grid position, so the layout holds whatever the font.

const COLS := 53
const ROWS := 20

var rows := PackedStringArray()
var font: Font


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Menlo", "DejaVu Sans Mono", "Consolas", "Liberation Mono", "monospace"])
	f.font_weight = 600
	font = f
	get_viewport().size_changed.connect(queue_redraw)


func set_rows(new_rows: PackedStringArray) -> void:
	if new_rows != rows:
		rows = new_rows
		queue_redraw()


func _draw() -> void:
	if rows.is_empty():
		return
	# The canvas is 16:9, fitted inside the view like the goggles' picture.
	var view := get_viewport_rect().size
	var w := minf(view.x, view.y * 16.0 / 9.0)
	var h := w * 9.0 / 16.0
	var origin := Vector2((view.x - w) / 2.0, (view.y - h) / 2.0)
	var cell := Vector2(w / COLS, h / ROWS)
	var font_size := int(minf(cell.y * 0.8, cell.x * 1.45))
	if font_size < 4:
		return
	var outline := maxi(2, font_size / 6)
	var ascent := font.get_ascent(font_size)
	for r in mini(rows.size(), ROWS):
		var line := rows[r]
		for c in mini(line.length(), COLS):
			var ch := line[c]
			if ch == " ":
				continue
			var cw := font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			var pos := origin + Vector2(c * cell.x + (cell.x - cw) / 2.0, r * cell.y + (cell.y - font_size) / 2.0 + ascent)
			draw_string_outline(font, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, outline, Color(0, 0, 0, 0.85))
			draw_string(font, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)
