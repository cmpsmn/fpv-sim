class_name Rc3Model
extends Node3D
## A 3D stand-in for the DJI FPV Remote Controller 3 on the radio screen, built from simple
## shapes (no DJI artwork): body with two grips, two gimbals whose sticks tilt with the
## real sticks, the two 3-position switches and two buttons on the top edge, C1 and the
## back button. Switches and buttons follow the radio's raw USB buttons (see
## RadioPresets: left switch b7 up / none middle / b6 down, right switch none / b4 / b5,
## top-left button b2, top-right b3, C1 b0, back bottom-right b1).
##
## Axes: the face points up (+Y), the top edge (switches) away from the viewer (-Z).
## Sizes in metres from DJI's specs: 165 x 119 x 62 mm (width, front to back with the
## grips, height with the sticks), grey. Details not in the specs are estimates.

const STICK_TILT_DEG := 24.0
const SWITCH_DEG := 28.0

var _sticks := {}        ## "left" / "right" -> pivot Node3D
var _ghosts := {}        ## "left" / "right" -> pivot of the translucent target stick
var _rings := {}         ## "left" / "right" -> MeshInstance3D glow ring
var _switches := {}      ## "left" / "right" -> lever pivot
var _switch_glow := {}   ## "left" / "right" -> MeshInstance3D
var _buttons := {}       ## button index -> [MeshInstance3D, rest y]
var _labels := {}        ## "left" / "right" switch -> Label3D
var _glow_mat: StandardMaterial3D
var _ghost_mat: StandardMaterial3D

var body_mat := _mat(Color(0.25, 0.26, 0.27), 0.6)
var trim_mat := _mat(Color(0.19, 0.195, 0.205), 0.55)
var metal_mat := _mat(Color(0.55, 0.57, 0.6), 0.3, 0.8)
var rubber_mat := _mat(Color(0.03, 0.03, 0.035), 0.9)
var accent_mat := _mat(Color(1.0, 0.55, 0.12), 0.4)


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
	_build_body()
	for side in ["left", "right"]:
		_build_gimbal(side)
		_build_switch(side)
	# Top-edge buttons, inboard of the switches: top-left (b2) and top-right (b3).
	_button(2, Vector3(-0.036, 0.0, -0.038), 0.006, true)
	_button(3, Vector3(0.036, 0.0, -0.038), 0.006, true)
	# Face: C1 below the right gimbal, power in the middle (not a USB button).
	_button(0, Vector3(0.022, 0.0, 0.026), 0.0045, false)
	var power := _cyl(0.005, 0.003, trim_mat)
	power.position = Vector3(0, 0.0015, 0.012)
	add_child(power)
	var led := _cyl(0.0015, 0.002, _glow_mat)
	led.position = Vector3(0, 0.001, -0.004)
	add_child(led)
	# Back bottom-right button (b1), on the underside of the right grip.
	_button(1, Vector3(0.056, -0.03, 0.05), 0.005, false, true)


# ---------------------------------------------------------------- shapes

func _build_body() -> void:
	var csg := CSGCombiner3D.new()
	add_child(csg)
	# Main slab: a rounded rectangle seen from above, extruded downwards.
	var slab := CSGPolygon3D.new()
	slab.polygon = _rounded_rect(0.165, 0.074, 0.028)
	slab.depth = 0.026
	slab.smooth_faces = true
	slab.rotation_degrees.x = 90.0  # polygon XY -> XZ, extruded upwards from below
	slab.position.y = -0.026  # so the face is at y = 0
	slab.material = body_mat
	csg.add_child(slab)
	# Grips: fat rounded cylinders under the lower corners, angled back like a gamepad.
	for sx in [-1.0, 1.0]:
		var grip := CSGCylinder3D.new()
		grip.radius = 0.019
		grip.height = 0.05
		grip.sides = 32
		grip.smooth_faces = true
		grip.material = body_mat
		grip.position = Vector3(sx * 0.056, -0.03, 0.04)
		grip.rotation_degrees = Vector3(130.0, 0.0, sx * 12.0)  # down and towards you
		csg.add_child(grip)
		var cap := CSGSphere3D.new()
		cap.radius = 0.019
		cap.radial_segments = 24
		cap.rings = 12
		cap.material = body_mat
		cap.position = grip.position + grip.basis.y * 0.025
		csg.add_child(cap)
	# Top bumper where the switches sit.
	var bumper := CSGBox3D.new()
	bumper.size = Vector3(0.14, 0.014, 0.01)
	bumper.position = Vector3(0, -0.008, -0.035)
	bumper.material = trim_mat
	csg.add_child(bumper)
	# A face plate a touch lighter, so the outline reads.
	var plate := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(0.148, 0.06)
	plate.mesh = pm
	plate.material_override = trim_mat
	plate.position = Vector3(0, 0.0003, 0.0)
	add_child(plate)


static func _rounded_rect(w: float, h: float, r: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var corners := [Vector2(w / 2 - r, h / 2 - r), Vector2(-w / 2 + r, h / 2 - r),
		Vector2(-w / 2 + r, -h / 2 + r), Vector2(w / 2 - r, -h / 2 + r)]
	for i in 4:
		for k in 9:
			var a := PI / 2.0 * i + PI / 2.0 * k / 8.0
			pts.append(corners[i] + Vector2(cos(a), sin(a)) * r)
	return pts


func _cyl(r: float, h: float, m: Material, sides := 24) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = sides
	mi.mesh = cm
	mi.material_override = m
	return mi


func _build_gimbal(side: String) -> void:
	var sx := -1.0 if side == "left" else 1.0
	var base := Vector3(sx * 0.047, 0.0, 0.002)
	# Recessed well and the gimbal's boot.
	var well := _cyl(0.021, 0.002, rubber_mat, 40)
	well.position = base + Vector3(0, 0.0005, 0)
	add_child(well)
	var boot := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.012
	sm.height = 0.012
	boot.mesh = sm
	boot.material_override = rubber_mat
	boot.position = base
	add_child(boot)
	# Glow ring for the setup: lit when this stick is the one to move.
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.0215
	tm.outer_radius = 0.024
	ring.mesh = tm
	ring.material_override = _glow_mat
	ring.position = base + Vector3(0, 0.001, 0)
	ring.visible = false
	add_child(ring)
	_rings[side] = ring
	_sticks[side] = _stick(base, metal_mat, rubber_mat)
	_ghosts[side] = _stick(base, _ghost_mat, _ghost_mat)
	_ghosts[side].visible = false


## A stick pivoting at the gimbal centre: shaft and a knurled-looking end.
func _stick(base: Vector3, shaft_mat: Material, end_mat: Material) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = base
	add_child(pivot)
	var shaft := _cyl(0.0022, 0.03, shaft_mat, 12)
	shaft.position.y = 0.015
	pivot.add_child(shaft)
	var end := _cyl(0.0055, 0.011, end_mat, 16)
	end.position.y = 0.033
	pivot.add_child(end)
	return pivot


func _build_switch(side: String) -> void:
	var sx := -1.0 if side == "left" else 1.0
	var at := Vector3(sx * 0.06, -0.002, -0.04)
	var housing := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.012, 0.006, 0.008)
	housing.mesh = bm
	housing.material_override = trim_mat
	housing.position = at
	add_child(housing)
	var pivot := Node3D.new()
	pivot.position = at + Vector3(0, 0.002, 0)
	add_child(pivot)
	var lever := _cyl(0.0022, 0.016, metal_mat, 12)
	lever.position.y = 0.008
	pivot.add_child(lever)
	var tip := MeshInstance3D.new()
	var tsm := SphereMesh.new()
	tsm.radius = 0.0032
	tsm.height = 0.0064
	tip.mesh = tsm
	tip.material_override = metal_mat
	tip.position.y = 0.016
	pivot.add_child(tip)
	_switches[side] = pivot
	_switch_glow[side] = tip
	var label := Label3D.new()
	label.font_size = 40
	label.pixel_size = 0.00015
	label.outline_size = 8
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = at + Vector3(0, 0.03, -0.004)
	label.modulate = Color(0.85, 0.9, 1.0)
	add_child(label)
	_labels[side] = label


func _button(index: int, at: Vector3, r: float, top_edge: bool, underside := false) -> void:
	var b := _cyl(r, 0.004, trim_mat if not top_edge else metal_mat, 20)
	if top_edge:
		b.rotation_degrees.x = 90.0  # faces away, on the top edge
		at.y = -0.006
	if underside:
		b.rotation_degrees.x = 180.0
	b.position = at
	add_child(b)
	_buttons[index] = [b, at]


# ---------------------------------------------------------------- live state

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

	# Switches: up, middle or down from the held buttons.
	var left := 0  # -1 up (away), 0 middle, 1 down (towards you)
	if pressed.call(7):
		left = -1
	elif pressed.call(6):
		left = 1
	var right := -1
	if pressed.call(5):
		right = 1
	elif pressed.call(4):
		right = 0
	_switches.left.rotation_degrees.x = left * SWITCH_DEG
	_switches.right.rotation_degrees.x = right * SWITCH_DEG
	var aux: int = target.get("aux", -1)
	_switch_glow.left.material_override = _glow_mat if aux == 0 else metal_mat
	_switch_glow.right.material_override = _glow_mat if aux == 1 else metal_mat
	for side in _labels:
		_labels[side].text = aux_text.get(side, "")

	for i in _buttons:
		var b: MeshInstance3D = _buttons[i][0]
		var rest: Vector3 = _buttons[i][1]
		var down: bool = pressed.call(i)
		var glow: bool = (aux == 2 and i == 2) or (aux == 3 and i == 3) or (aux == 4 and i == 0)
		b.material_override = _glow_mat if down or glow else (metal_mat if i in [2, 3] else trim_mat)
		b.position = rest + (b.basis.y * -0.0015 if down else Vector3.ZERO)


## Stick tilt: x right, y up (away from you), each -1..1.
func _tilt(pivot: Node3D, x: float, y: float) -> void:
	pivot.rotation = Vector3(deg_to_rad(-y * STICK_TILT_DEG), 0.0, deg_to_rad(-x * STICK_TILT_DEG))
