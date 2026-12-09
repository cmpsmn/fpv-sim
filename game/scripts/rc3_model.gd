class_name Rc3Model
extends Node3D
## A 3D model of the DJI FPV Remote Controller 3 for the radio screen, built from code
## (no artwork from DJI, no logo) after Simon's own videos of his RC3 (2026-12-08) and
## DJI's specs: 165 x 119 x 62 mm (width, top edge to grip ends, height with sticks).
##
## Looking at it as the pilot holds it:
##   face   - two gimbals in raised rings near the top corners; between them, towards
##            you, C1 (left), a lanyard loop (middle) and power (right), and a row of four
##            green battery LEDs below the loop and C1
##   top edge, left to right - pause / return-home button, M/S/N mode switch (AUX1), a
##            large dark panel, the right 3-position switch (AUX2), the record button
##   back   - the gimbal wheel under the left grip, a button under the right grip
## Its sticks, switches and buttons follow the radio's raw USB inputs (see RadioPresets:
## left switch b7 up / none middle / b6 down, right switch none / b4 / b5, top-left
## button b2, top-right b3, C1 b0, back button b1).
##
## Axes: face up (+Y), top edge away from the viewer (-Z), pilot's right +X. Metres.

const STICK_TILT_DEG := 24.0
const BODY_H := 0.028        # thickness at the top edge
const BEVEL := 0.006
const GIMBAL_X := 0.046
const GIMBAL_Z := -0.012
const SLIDER_TRAVEL := 0.0055

var _sticks := {}        ## "left" / "right" -> pivot Node3D
var _ghosts := {}        ## "left" / "right" -> pivot of the translucent target stick
var _rings := {}         ## "left" / "right" -> glow ring
var _sliders := {}       ## "left" / "right" -> [knob, centre position]
var _slider_glow := {}   ## "left" / "right" -> housing MeshInstance3D
var _buttons := {}       ## raw button -> [MeshInstance3D, rest position, push direction, material]
var _labels := {}        ## "left" / "right" switch -> Label3D
var _glow_mat: StandardMaterial3D
var _ghost_mat: StandardMaterial3D
var _outline: PackedVector2Array

# Colours picked from the videos.
var body_mat := _mat(Color(0.6, 0.6, 0.57), 0.78)
var ring_mat := _mat(Color(0.66, 0.66, 0.63), 0.5)
var dark_mat := _mat(Color(0.3, 0.31, 0.32), 0.7)
var black_mat := _mat(Color(0.045, 0.045, 0.05), 0.6)
var metal_mat := _mat(Color(0.78, 0.79, 0.8), 0.32, 0.9)
var red_mat := _mat(Color(0.85, 0.12, 0.1), 0.5)
var white_mat := _mat(Color(0.92, 0.92, 0.9), 0.6)
var led_mat: StandardMaterial3D


static func _mat(c: Color, rough: float, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


func _ready() -> void:
	_glow_mat = StandardMaterial3D.new()
	_glow_mat.albedo_color = Color(1.0, 0.55, 0.12)
	_glow_mat.emission_enabled = true
	_glow_mat.emission = Color(1.0, 0.5, 0.1)
	_glow_mat.emission_energy_multiplier = 2.0
	_ghost_mat = StandardMaterial3D.new()
	_ghost_mat.albedo_color = Color(1.0, 0.55, 0.12, 0.35)
	_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	led_mat = StandardMaterial3D.new()
	led_mat.albedo_color = Color(0.3, 1.0, 0.45)
	led_mat.emission_enabled = true
	led_mat.emission = Color(0.25, 1.0, 0.4)
	led_mat.emission_energy_multiplier = 2.5
	body_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_outline = outline()
	_build_body()
	for side in ["left", "right"]:
		_build_gimbal(side)
	_build_face()
	_build_top_edge()
	_build_back()


# ================================================================== body

## The outline seen from above: a bar along the top edge, a lobe around each gimbal, and
## two grips coming towards you, rounded off where they meet.
static func outline() -> PackedVector2Array:
	var shapes := []
	shapes.append(_stadium(Vector2(-0.052, -0.02), Vector2(0.052, -0.02), 0.016))  # top bar
	shapes.append(_rounded_box(Vector2(0, 0.006), Vector2(0.06, 0.03), 0.012))    # centre
	for sx in [-1.0, 1.0]:
		shapes.append(_circle(Vector2(sx * GIMBAL_X, GIMBAL_Z), 0.026, 40))
		shapes.append(_stadium(Vector2(sx * 0.058, -0.004), Vector2(sx * 0.056, 0.058), 0.0245))
	var poly: PackedVector2Array = shapes[0]
	for i in range(1, shapes.size()):
		var merged := Geometry2D.merge_polygons(poly, shapes[i])
		var best := 0.0
		for m in merged:
			var a := absf(_area(m))
			if a > best:
				best = a
				poly = m
	# Soften the corners where the shapes meet (Chaikin), then make it counter-clockwise.
	for it in 3:
		var out := PackedVector2Array()
		for i in poly.size():
			var p := poly[i]
			var q := poly[(i + 1) % poly.size()]
			out.append(p.lerp(q, 0.25))
			out.append(p.lerp(q, 0.75))
		poly = out
	if _area(poly) < 0.0:
		poly.reverse()
	return poly


static func _area(p: PackedVector2Array) -> float:
	var a := 0.0
	for i in p.size():
		a += p[i].cross(p[(i + 1) % p.size()])
	return a / 2.0


static func _circle(c: Vector2, r: float, n := 32) -> PackedVector2Array:
	var p := PackedVector2Array()
	for i in n:
		var a := TAU * i / n
		p.append(c + Vector2(cos(a), sin(a)) * r)
	return p


static func _stadium(a: Vector2, b: Vector2, r: float) -> PackedVector2Array:
	var d := (b - a).normalized()
	var base := Vector2(-d.y, d.x).angle()
	var p := PackedVector2Array()
	for i in 17:
		var t := base + PI + PI * i / 16.0
		p.append(b + Vector2(cos(t), sin(t)) * r)
	for i in 17:
		var t := base + PI * i / 16.0
		p.append(a + Vector2(cos(t), sin(t)) * r)
	return p


static func _rounded_box(c: Vector2, half: Vector2, r: float) -> PackedVector2Array:
	var p := PackedVector2Array()
	var corners := [Vector2(half.x - r, half.y - r), Vector2(-half.x + r, half.y - r),
		Vector2(-half.x + r, -half.y + r), Vector2(half.x - r, -half.y + r)]
	for i in 4:
		for k in 7:
			var a := PI / 2.0 * i + PI / 2.0 * k / 6.0
			p.append(c + corners[i] + Vector2(cos(a), sin(a)) * r)
	return p


## The outline extruded down by `h` with rounded top and bottom edges of radius `r`.
static func body_mesh(poly: PackedVector2Array, h: float, r: float) -> ArrayMesh:
	var n := poly.size()
	var normals := PackedVector2Array()
	var miter := PackedFloat32Array()
	for i in n:
		var e1 := (poly[i] - poly[(i - 1 + n) % n]).normalized()
		var e2 := (poly[(i + 1) % n] - poly[i]).normalized()
		var n1 := Vector2(e1.y, -e1.x)
		var n2 := Vector2(e2.y, -e2.x)
		var nv := (n1 + n2).normalized()
		normals.append(nv)
		miter.append(1.0 / maxf(0.5, nv.dot(n1)))
	# Profile: [inset, y, angle of the normal from straight up].
	var prof := []
	var steps := 6
	for s in steps + 1:
		var a := PI / 2.0 * s / steps
		prof.append([r * (1.0 - sin(a)), -r * (1.0 - cos(a)), a])
	for s in steps + 1:
		var a := PI / 2.0 + PI / 2.0 * s / steps
		prof.append([r * (1.0 - sin(a)), -(h - r) + r * cos(a), a])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ring := func(k: int, i: int) -> Array:
		var pr: Array = prof[k]
		var p2: Vector2 = poly[i] - normals[i] * float(pr[0]) * miter[i]
		var a: float = pr[2]
		return [Vector3(p2.x, pr[1], p2.y), Vector3(normals[i].x * sin(a), cos(a), normals[i].y * sin(a))]
	for k in prof.size() - 1:
		for i in n:
			var j := (i + 1) % n
			var q := [ring.call(k, i), ring.call(k, j), ring.call(k + 1, j), ring.call(k + 1, i)]
			for t in [0, 1, 2, 0, 2, 3]:
				st.set_normal(q[t][1])
				st.add_vertex(q[t][0])
	# Flat caps.
	for cap in [[0, Vector3.UP], [prof.size() - 1, Vector3.DOWN]]:
		var flat := PackedVector2Array()
		var pts := []
		for i in n:
			var v: Array = ring.call(cap[0], i)
			pts.append(v[0])
			flat.append(Vector2(v[0].x, v[0].z))
		var tris := Geometry2D.triangulate_polygon(flat)
		for t in tris:
			st.set_normal(cap[1])
			st.add_vertex(pts[t])
	return st.commit()


func _build_body() -> void:
	var body := MeshInstance3D.new()
	body.mesh = body_mesh(_outline, BODY_H, BEVEL)
	body.material_override = body_mat
	add_child(body)
	# The grips are thicker than the top edge: rounded bellies underneath.
	for sx in [-1.0, 1.0]:
		var belly := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.021
		sm.height = 0.042
		sm.radial_segments = 32
		sm.rings = 16
		belly.mesh = sm
		belly.material_override = body_mat
		belly.position = Vector3(sx * 0.058, -0.026, 0.034)
		belly.scale = Vector3(1.0, 0.85, 2.0)
		belly.rotation_degrees.x = -12.0
		add_child(belly)


# ================================================================== face

func _cyl(r: float, h: float, m: Material, sides := 24, r_top := -1.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r if r_top < 0.0 else r_top
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = sides
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = m
	return mi


func _box(size: Vector3, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = m
	return mi


func _build_gimbal(side: String) -> void:
	var sx := -1.0 if side == "left" else 1.0
	var base := Vector3(sx * GIMBAL_X, 0.0, GIMBAL_Z)
	# Raised ring round the gimbal, a touch glossier than the body.
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.0175
	tm.outer_radius = 0.0235
	tm.rings = 48
	tm.ring_segments = 16
	ring.mesh = tm
	ring.material_override = ring_mat
	ring.scale = Vector3(1, 0.55, 1)
	ring.position = base + Vector3(0, 0.0012, 0)
	add_child(ring)
	# The black cup with the gimbal's slotted plate.
	var cup := _cyl(0.0178, 0.003, black_mat, 40)
	cup.position = base + Vector3(0, 0.0005, 0)
	add_child(cup)
	var plate := _box(Vector3(0.012, 0.002, 0.018), _mat(Color(0.09, 0.09, 0.1), 0.5))
	plate.position = base + Vector3(0, 0.0018, 0)
	add_child(plate)
	var glow := MeshInstance3D.new()
	var gm := TorusMesh.new()
	gm.inner_radius = 0.0238
	gm.outer_radius = 0.0262
	glow.mesh = gm
	glow.material_override = _glow_mat
	glow.position = base + Vector3(0, 0.0015, 0)
	glow.visible = false
	add_child(glow)
	_rings[side] = glow
	_sticks[side] = _stick(base, metal_mat, metal_mat)
	_ghosts[side] = _stick(base, _ghost_mat, _ghost_mat)
	_ghosts[side].visible = false


## A stick pivoting in the gimbal: thin silver shaft, knurled end with a rounded top.
func _stick(base: Vector3, shaft_mat: Material, end_mat: Material) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = base + Vector3(0, -0.004, 0)
	add_child(pivot)
	var shaft := _cyl(0.0017, 0.02, shaft_mat, 12)
	shaft.position.y = 0.012
	pivot.add_child(shaft)
	var end := _cyl(0.0038, 0.009, end_mat, 20)
	end.position.y = 0.0245
	pivot.add_child(end)
	for k in 3:  # knurl rings
		var knurl := _cyl(0.0040, 0.0012, end_mat, 20)
		knurl.position.y = 0.0215 + 0.003 * k
		pivot.add_child(knurl)
	var top := _cyl(0.0038, 0.0012, end_mat, 20, 0.0028)
	top.position.y = 0.0296
	pivot.add_child(top)
	return pivot


func _build_face() -> void:
	# C1 (left), lanyard loop (middle), power (right), all a little towards you.
	_face_button(0, Vector3(-0.019, 0.0, 0.008), "C1")
	var power := _cyl(0.0042, 0.0016, dark_mat, 24)
	power.position = Vector3(0.016, 0.0006, 0.007)
	add_child(power)
	var mark := _cyl(0.0016, 0.0003, white_mat, 16)
	mark.position = power.position + Vector3(0, 0.0009, 0)
	add_child(mark)
	var recess := _cyl(0.0045, 0.001, black_mat, 20)
	recess.scale = Vector3(1.0, 1.0, 1.4)
	recess.position = Vector3(-0.001, 0.0002, 0.0085)
	add_child(recess)
	var loop := MeshInstance3D.new()
	var lm := TorusMesh.new()
	lm.inner_radius = 0.0016
	lm.outer_radius = 0.0034
	loop.mesh = lm
	loop.material_override = black_mat
	loop.rotation_degrees.z = 90.0
	loop.position = Vector3(-0.001, 0.0025, 0.0085)
	add_child(loop)
	# Battery LEDs: a row of four, below the loop and C1.
	for i in 4:
		var led := _cyl(0.0008, 0.0005, led_mat, 10)
		led.position = Vector3(-0.005 - 0.0043 * i, 0.0002, 0.0155)
		add_child(led)


func _face_button(index: int, at: Vector3, text: String) -> void:
	var b := _cyl(0.0042, 0.0016, dark_mat, 24)
	b.position = at + Vector3(0, 0.0006, 0)
	add_child(b)
	_buttons[index] = [b, b.position, Vector3.DOWN, dark_mat]
	if text != "":
		var l := Label3D.new()
		l.text = text
		l.font_size = 32
		l.pixel_size = 0.0001
		l.modulate = Color(0.9, 0.9, 0.9)
		l.rotation_degrees.x = -90.0
		l.position = b.position + Vector3(0, 0.0009, 0)
		add_child(l)


# ================================================================== top edge

## Where the top edge is at `x` (its z), from the outline.
func edge_z(x: float) -> float:
	var best := 0.0
	var n := _outline.size()
	for i in n:
		var a := _outline[i]
		var b := _outline[(i + 1) % n]
		if (a.x - x) * (b.x - x) <= 0.0 and absf(b.x - a.x) > 1e-9:
			best = minf(best, lerpf(a.y, b.y, (x - a.x) / (b.x - a.x)))
	return best


func _build_top_edge() -> void:
	var y := -BODY_H * 0.48
	# Large dark panel, a little right of the middle.
	var panel := _box(Vector3(0.052, BODY_H * 0.72, 0.004), dark_mat)
	panel.position = Vector3(0.008, y - 0.001, edge_z(0.008) - 0.0005)
	add_child(panel)
	_edge_button(2, -0.056, Vector3(0.026, 0.012, 0.004), "pause")   # pause / return home
	_slider("left", -0.033, "N S M")
	_slider("right", 0.047, "")
	_edge_button(3, 0.066, Vector3(0.012, 0.013, 0.004), "record")  # start / stop


func _edge_button(index: int, x: float, size: Vector3, kind: String) -> void:
	var z := edge_z(x) + 0.0012
	var b := _box(size, dark_mat)
	b.position = Vector3(x, -BODY_H * 0.48, z)
	add_child(b)
	_buttons[index] = [b, b.position, Vector3.BACK, dark_mat]
	if kind == "record":
		var dot := _cyl(0.0014, 0.0008, red_mat, 12)
		dot.rotation_degrees.x = 90.0
		dot.position = b.position + Vector3(0, 0, -size.z / 2.0 - 0.0002)
		add_child(dot)
	else:
		for k in 2:  # red "II"
			var bar := _box(Vector3(0.0009, 0.0042, 0.0006), red_mat)
			bar.position = b.position + Vector3(0.006 - 0.0018 * k, 0, -size.z / 2.0 - 0.0002)
			add_child(bar)
		var icon := _cyl(0.0022, 0.0006, white_mat, 16)
		icon.rotation_degrees.x = 90.0
		icon.position = b.position + Vector3(-0.005, 0, -size.z / 2.0 - 0.0002)
		add_child(icon)


## A three-position slide switch on the top edge: a dark housing, the knob slides up and down.
func _slider(side: String, x: float, letters: String) -> void:
	var z := edge_z(x) + 0.0012
	var housing := _box(Vector3(0.0085, 0.019, 0.004), dark_mat)
	housing.position = Vector3(x, -BODY_H * 0.48, z)
	add_child(housing)
	_slider_glow[side] = housing
	var knob := _box(Vector3(0.0055, 0.0055, 0.003), _mat(Color(0.2, 0.2, 0.21), 0.5))
	var centre := housing.position + Vector3(0, 0, -0.0025)
	knob.position = centre
	add_child(knob)
	_sliders[side] = [knob, centre]
	if letters != "":
		var l := Label3D.new()
		l.text = letters.replace(" ", "\n")
		l.font_size = 24
		l.pixel_size = 0.0001
		l.line_spacing = 4
		l.modulate = Color(0.85, 0.85, 0.85)
		l.rotation_degrees.y = 180.0
		l.position = housing.position + Vector3(-0.0062, 0, -0.0021)
		add_child(l)
	var label := Label3D.new()
	label.font_size = 40
	label.pixel_size = 0.00015
	label.outline_size = 8
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = Vector3(x, 0.02, z - 0.004)
	label.modulate = Color(0.85, 0.9, 1.0)
	add_child(label)
	_labels[side] = label


# ================================================================== back

func _build_back() -> void:
	# Gimbal wheel under the left grip, near the top edge.
	var wheel := _cyl(0.0068, 0.0075, black_mat, 28)
	wheel.rotation_degrees.z = 90.0
	wheel.position = Vector3(-0.054, -BODY_H - 0.002, -0.014)
	add_child(wheel)
	for k in 14:  # ribs
		var rib := _box(Vector3(0.0076, 0.0012, 0.0012), _mat(Color(0.1, 0.1, 0.11), 0.6))
		var a := TAU * k / 14.0
		rib.position = wheel.position + Vector3(0, cos(a), sin(a)) * 0.0068
		rib.rotation.x = -a
		add_child(rib)
	# Button under the right grip (b1).
	var b := _box(Vector3(0.012, 0.003, 0.016), dark_mat)
	b.position = Vector3(0.054, -BODY_H - 0.0015, -0.012)
	add_child(b)
	_buttons[1] = [b, b.position, Vector3.UP, dark_mat]


# ================================================================== live state

## `sticks`: RcInput.stick_values(). `pressed`: raw button -> bool. `target`: what the
## setup step asks for (RadioScreen.target()). `aux_text`: "left"/"right" -> label text.
func update_state(sticks: Dictionary, pressed: Callable, target: Dictionary, aux_text: Dictionary, t: float) -> void:
	var thr: float = sticks.get("throttle", 0.0) * 2.0 - 1.0
	_tilt(_sticks.left, sticks.get("yaw", 0.0), thr if sticks.has("throttle") else -1.0)
	_tilt(_sticks.right, sticks.get("roll", 0.0), sticks.get("pitch", 0.0))

	# The setup's target: a ghost stick where it wants the stick, and a glowing ring.
	var lt := target.has("throttle") or target.has("yaw")
	var rt := target.has("roll") or target.has("pitch")
	_ghosts.left.visible = lt
	_ghosts.right.visible = rt
	_rings.left.visible = lt
	_rings.right.visible = rt
	if lt:
		_tilt(_ghosts.left, target.get("yaw", 0.0), float(target.get("throttle", 0.5)) * 2.0 - 1.0)
	if rt:
		_tilt(_ghosts.right, target.get("roll", 0.0), target.get("pitch", 0.0))
	_glow_mat.emission_energy_multiplier = 1.2 + 1.2 * sin(t * 5.0)

	# Switches: up, middle or down from the held buttons (up = towards the face).
	var left := 0
	if pressed.call(7):
		left = 1
	elif pressed.call(6):
		left = -1
	var right := 1
	if pressed.call(5):
		right = -1
	elif pressed.call(4):
		right = 0
	for s in [["left", left], ["right", right]]:
		var knob: MeshInstance3D = _sliders[s[0]][0]
		knob.position = _sliders[s[0]][1] + Vector3(0, s[1] * SLIDER_TRAVEL, 0)
	var aux: int = target.get("aux", -1)
	_slider_glow.left.material_override = _glow_mat if aux == 0 else dark_mat
	_slider_glow.right.material_override = _glow_mat if aux == 1 else dark_mat
	for side in _labels:
		_labels[side].text = aux_text.get(side, "")

	for i in _buttons:
		var b: MeshInstance3D = _buttons[i][0]
		var down: bool = pressed.call(i)
		var glow: bool = (aux == 2 and i == 2) or (aux == 3 and i == 3) or (aux == 4 and i == 0)
		b.material_override = _glow_mat if down or glow else _buttons[i][3]
		b.position = _buttons[i][1] + (_buttons[i][2] * 0.0012 if down else Vector3.ZERO)


## Stick tilt: x right, y up (away from you), each -1..1.
func _tilt(pivot: Node3D, x: float, y: float) -> void:
	pivot.rotation = Vector3(deg_to_rad(-y * STICK_TILT_DEG), 0.0, deg_to_rad(-x * STICK_TILT_DEG))
