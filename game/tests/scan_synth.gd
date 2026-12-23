extends RefCounted
## A synthetic FPV Scan capture for the refinement tests: a 5 x 4 m room with a dining
## table and two chairs, a sofa, a round pedestal side table and an open shelf (all as
## RoomPlan boxes, a little off like real ones), and things lying around (a ball, a box,
## a lamp shade and a tilted cushion on the floor, a bottle and a book on the table). The LiDAR mesh is
## sampled from the true shapes every 2 cm with 5 mm noise; hidden faces are left out
## (inside other parts, the floor sides), as a real scan would.
##
## Everything is built in the room's own frame, then moved into a scan frame turned 30
## degrees and begun 1.35 m above the floor, like a real capture.

const SPACING := 0.02
const NOISE := 0.005

## The room frame to the scan (ARKit) frame.
var to_scan := Transform3D(Basis(Vector3.UP, 0.52), Vector3(0.7, -1.35, -3.9))
var rng := RandomNumberGenerator.new()
## Truth: name -> {parts (room frame, ScanFit's part dictionaries with c), cat, box}.
var truth := {}
var loose := {}
var unlabelled := {}  # things RoomPlan has no category for, scanned but not boxed
## How far below the real floor RoomPlan puts its floor and wall feet (real scans: 10 to
## 20 cm); the LiDAR mesh keeps the real floor.
var floor_error := 0.0


func _init() -> void:
	rng.seed = 42
	var oak := Color(0.62, 0.45, 0.3)
	var dark := Color(0.3, 0.22, 0.15)
	var white := Color(0.85, 0.85, 0.82)
	# Dining table: 1.4 x 0.8, top at 0.75, four round legs.
	var t := [ScanFit.box(Vector3(1.4, 0.04, 0.8), Vector3(0.6, 0.73, 0.6), "top")]
	for q in ScanFit.legs4(0.62, 0.32, 0.71, 0.044, true, 0.6, 0.6):
		t.append(q)
	_paint(t, oak)
	for i in range(1, 5):
		t[i].c = dark
	truth.table = {"parts": t, "cat": "table", "box": [Vector3(0.6, 0, 0.6), Vector3(1.4, 0.75, 0.8), 0.0]}
	# Two chairs, one each side, backs away from the table.
	for side in [["chair_a", 1.32, 180.0], ["chair_b", -0.12, 0.0]]:
		var c: Array = _chair(Vector3(0.6, 0, side[1]), side[2])
		_paint(c, white)
		truth[side[0]] = {"parts": c, "cat": "chair", "box": [Vector3(0.6, 0, side[1]), Vector3(0.44, 0.9, 0.44), side[2]]}
	# Sofa against the back wall.
	var s := ScanFit._sofa_parts({"cx": -0.8, "cz": -1.52, "w": 2.0, "d": 0.9, "seat": 0.45, "top": 0.85, "bd": 0.22,
		"al": 0.18, "ar": 0.18, "ah": 0.62, "lo": 0.1})
	_paint(s, Color(0.35, 0.4, 0.5))
	truth.sofa = {"parts": s, "cat": "sofa", "box": [Vector3(-0.8, 0, -1.52), Vector3(2.0, 0.85, 0.9), 0.0]}
	# Round side table on a pedestal.
	var p := [ScanFit.cyl(0.3, 0.03, Vector3(-1.95, 0.535, 1.35), "top"),
		ScanFit.cyl(0.04, 0.49, Vector3(-1.95, 0.275, 1.35), "column"),
		ScanFit.cyl(0.2, 0.03, Vector3(-1.95, 0.015, 1.35), "base")]
	_paint(p, Color(0.08, 0.08, 0.09))
	truth.side_table = {"parts": p, "cat": "table", "box": [Vector3(-1.95, 0, 1.35), Vector3(0.6, 0.55, 0.6), 0.0]}
	# Open shelf against the right wall, front towards -x.
	var sh := []
	var sb := Basis(Vector3.UP, -PI / 2.0)  # its x along the wall (room z), back to the wall
	var sc := Vector3(2.28, 0, -0.9)
	for q in ScanFit._cabinet_parts({"cx": 0.0, "cz": 0.0, "w": 0.8, "d": 0.3, "h": 1.6}, [0.42, 0.82, 1.22]):
		q.p = sc + sb * q.p
		q.b = sb * q.b
		sh.append(q)
	_paint(sh, white)
	truth.shelf = {"parts": sh, "cat": "storage", "box": [sc, Vector3(0.8, 1.6, 0.3), 90.0]}
	# A glass coffee table in front of the sofa: the LiDAR sees its wooden legs and brass
	# rails, not the glass. RoomPlan has no category for it.
	var ct := []
	for x in [-0.8 - 0.46, -0.8 + 0.46]:
		for z in [-0.3 - 0.24, -0.3 + 0.24]:
			ct.append(ScanFit.box(Vector3(0.045, 0.42, 0.045), Vector3(x, 0.21, z), "leg"))
	for z in [-0.3 - 0.27, -0.3 + 0.27]:
		ct.append(ScanFit.box(Vector3(1.0, 0.02, 0.015), Vector3(-0.8, 0.43, z), "rail"))
	for x in [-0.8 - 0.5, -0.8 + 0.5]:
		ct.append(ScanFit.box(Vector3(0.015, 0.02, 0.55), Vector3(x, 0.43, -0.3), "rail"))
	_paint(ct, Color(0.4, 0.28, 0.18))
	unlabelled.coffee = ct
	# Things lying around.
	loose.ball = [ScanFit.ball(0.11, Vector3(1.55, 0.11, 1.25))]
	_paint(loose.ball, Color(0.95, 0.45, 0.1))
	loose.crate = [ScanFit.box(Vector3(0.32, 0.26, 0.22), Vector3(-0.45, 0.13, 0.85), "object", false, Basis(Vector3.UP, 0.35))]
	_paint(loose.crate, Color(0.55, 0.36, 0.2))
	loose.shade = [ScanFit.cyl(0.13, 0.3, Vector3(1.95, 0.15, 0.1), "object", 0.04)]
	_paint(loose.shade, Color(0.5, 0.25, 0.6))
	loose.bottle = [ScanFit.cyl(0.035, 0.26, Vector3(0.88, 0.75 + 0.13, 0.78), "object")]
	_paint(loose.bottle, Color(0.15, 0.5, 0.25))
	# A cushion dropped on the floor, tilted: no upright shape fits it, a hull does.
	loose.cushion = [ScanFit.box(Vector3(0.42, 0.12, 0.38), Vector3(-1.6, 0.13, 0.3), "object", true,
		Basis.from_euler(Vector3(0.0, 0.6, 0.45)))]
	_paint(loose.cushion, Color(0.9, 0.8, 0.3))
	loose.book = [ScanFit.box(Vector3(0.24, 0.04, 0.17), Vector3(0.25, 0.77, 0.45), "object")]
	_paint(loose.book, Color(0.75, 0.12, 0.12))


static func _paint(parts: Array, c: Color) -> void:
	for q in parts:
		q.c = c


## A chair at `at` whose back is at its -z, turned `yaw` degrees.
static func _chair(at: Vector3, yaw: float) -> Array:
	var b := Basis(Vector3.UP, deg_to_rad(yaw))
	var out := ScanFit._chair_parts({"cx": 0.0, "cz": 0.0, "w": 0.44, "d": 0.44, "seat": 0.46, "st": 0.04, "ix": 0.18,
		"iz": 0.18, "ls": 0.035, "top": 0.9, "bt": 0.03, "tilt": 8.0}, "legs_square", true, false)
	for q in out:
		q.p = at + b * q.p
		q.b = b * q.b
	return out


func all_parts() -> Array:
	var out := []
	for k in truth:
		out.append_array(truth[k].parts)
	for k in loose:
		out.append_array(loose[k])
	for k in unlabelled:
		out.append_array(unlabelled[k])
	return out


## The scan: {room: RoomPlan JSON (Dictionary), pos, nrm, col} in the scan frame.
func build() -> Dictionary:
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var col := PackedColorArray()
	var everything := all_parts()
	for q in everything:
		_sample(q, everything, pos, nrm, col)
	# Walls, floor and ceiling, coarser (the refinement sets them aside anyway).
	var wall_c := Color(0.88, 0.86, 0.82)
	# The floor as densely as a real LiDAR mesh has it (it sets every height); the floor
	# under furniture is not seen.
	for x in range(-83, 84):
		for z in range(-66, 67):
			var fp := Vector3(x * 0.03, 0.0, z * 0.03)
			var under := false
			for q in everything:
				if ScanFit.sdf_part(q, fp + Vector3(0, 0.02, 0)) < 0.0:
					under = true
					break
			if not under:
				_add(fp, Vector3.UP, Color(0.6, 0.5, 0.4), pos, nrm, col)
	for x in range(-25, 26):
		for z in range(-20, 21):
			_add(Vector3(x * 0.1, 2.5, z * 0.1), Vector3.DOWN, Color(0.93, 0.93, 0.92), pos, nrm, col)
	for y in range(0, 26):
		for x in range(-25, 26):
			_add(Vector3(x * 0.1, y * 0.1, -2.0), Vector3.BACK, wall_c, pos, nrm, col)
			_add(Vector3(x * 0.1, y * 0.1, 2.0), Vector3.FORWARD, wall_c, pos, nrm, col)
		for z in range(-20, 21):
			_add(Vector3(-2.5, y * 0.1, z * 0.1), Vector3.RIGHT, wall_c, pos, nrm, col)
			_add(Vector3(2.5, y * 0.1, z * 0.1), Vector3.LEFT, wall_c, pos, nrm, col)
	# Into the scan frame.
	var sp: PackedVector3Array = to_scan * pos
	var sn := PackedVector3Array()
	for n in nrm:
		sn.append(to_scan.basis * n)
	return {"room": _roomplan(), "pos": sp, "nrm": sn, "col": col}


func _add(p: Vector3, n: Vector3, c: Color, pos: PackedVector3Array, nrm: PackedVector3Array, col: PackedColorArray) -> void:
	pos.append(p + Vector3(rng.randfn(0, NOISE), rng.randfn(0, NOISE), rng.randfn(0, NOISE)))
	nrm.append(n)
	col.append(Color(clampf(c.r + rng.randfn(0, 0.03), 0, 1), clampf(c.g + rng.randfn(0, 0.03), 0, 1),
		clampf(c.b + rng.randfn(0, 0.03), 0, 1)))


## Surface points of one part every SPACING, with their normals; hidden ones left out.
func _sample(q: Dictionary, everything: Array, pos: PackedVector3Array, nrm: PackedVector3Array, col: PackedColorArray) -> void:
	var pts := []  # [local point, local normal]
	match q.t:
		"box", "rbox":
			var s: Vector3 = q.s
			for ax in 3:
				for sgn in [-1.0, 1.0]:
					var n := Vector3.ZERO
					n[ax] = sgn
					var u := (ax + 1) % 3
					var v := (ax + 2) % 3
					var nu := maxi(1, int(s[u] / SPACING))
					var nv := maxi(1, int(s[v] / SPACING))
					for i in nu + 1:
						for j in nv + 1:
							var l := Vector3.ZERO
							l[ax] = sgn * s[ax] / 2.0
							l[u] = (float(i) / nu - 0.5) * s[u]
							l[v] = (float(j) / nv - 0.5) * s[v]
							pts.append([l, n])
		"cyl":
			var h: float = q.h
			var nh := maxi(1, int(h / SPACING))
			for i in nh + 1:
				var y := (float(i) / nh - 0.5) * h
				var r: float = lerpf(q.rad, q.rt, float(i) / nh)
				var na := maxi(6, int(TAU * r / SPACING))
				var slope: float = (q.rad - q.rt) / h
				for j in na:
					var a := TAU * j / na
					pts.append([Vector3(cos(a) * r, y, sin(a) * r), Vector3(cos(a), slope, sin(a)).normalized()])
			for cap in [[h / 2.0, q.rt, Vector3.UP], [-h / 2.0, q.rad, Vector3.DOWN]]:
				var rr: float = cap[1]
				var ring := 1
				while ring * SPACING < rr:
					var r := ring * SPACING
					var na := maxi(6, int(TAU * r / SPACING))
					for j in na:
						var a := TAU * j / na
						pts.append([Vector3(cos(a) * r, cap[0], sin(a) * r), cap[2]])
					ring += 1
				pts.append([Vector3(0, cap[0], 0), cap[2]])
		"ball":
			var n := int(4.0 * PI * q.rad * q.rad / (SPACING * SPACING))
			for d in ScanHull.directions(n):
				pts.append([d * q.rad, d])
	for e in pts:
		var w: Vector3 = q.p + q.b * e[0]
		var wn: Vector3 = (q.b * e[1]).normalized()
		if w.y < 0.012:
			continue  # on the floor
		if wn.y < -0.9 and w.y < 0.25:
			continue  # undersides low down are not seen
		var hidden := false
		for o in everything:
			if not is_same(o, q) and (o.p - w).length_squared() < 1.6 and ScanFit.sdf_part(o, w) < -0.004:
				hidden = true
				break
		if hidden:
			continue
		_add(w, wn, q.c, pos, nrm, col)


## RoomPlan's view of the room, in the scan frame: four walls and the pieces' boxes, each
## a little off (3 cm, 4 cm bigger, 3 degrees), as RoomPlan's are.
func _roomplan() -> Dictionary:
	var walls := []
	var wid := 1
	var e := floor_error
	for w in [[Vector3(0, 1.25 - e / 2.0, -2.0), 5.0, 0.0], [Vector3(0, 1.25 - e / 2.0, 2.0), 5.0, 180.0],
			[Vector3(-2.5, 1.25 - e / 2.0, 0), 4.0, -90.0], [Vector3(2.5, 1.25 - e / 2.0, 0), 4.0, 90.0]]:
		walls.append({"identifier": "00000000-0000-0000-0000-%012d" % wid, "category": {"wall": {}},
			"dimensions": [w[1], 2.5 + e, 0], "transform": _m(Transform3D(Basis(Vector3.UP, deg_to_rad(w[2])), w[0]))})
		wid += 1
	var objects := []
	for k in truth:
		var bx: Array = truth[k].box
		var dim: Vector3 = bx[1] + Vector3(0.04, 0.02, 0.04)
		var c: Vector3 = bx[0] + Vector3(0.03, dim.y / 2.0, -0.02)
		var yaw := deg_to_rad(bx[2] + 3.0)
		objects.append({"identifier": "00000000-0000-0000-0001-%012d" % wid, "category": {truth[k].cat: {}},
			"dimensions": [dim.x, dim.y, dim.z], "transform": _m(Transform3D(Basis(Vector3.UP, yaw), c)), "attributes": {}})
		wid += 1
	return {"identifier": "00000000-0000-0000-0000-000000000099", "version": 2, "story": 0, "walls": walls,
		"doors": [], "windows": [], "openings": [], "objects": objects,
		"floors": [{"identifier": "00000000-0000-0000-0002-000000000001", "category": {"floor": {}},
			"dimensions": [5.0, 4.0, 0], "transform": _m(Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3(0, -e, 0)))}]}


func _m(xf_room: Transform3D) -> Array:
	var xf := to_scan * xf_room
	var b := xf.basis
	return [b.x.x, b.x.y, b.x.z, 0, b.y.x, b.y.y, b.y.z, 0, b.z.x, b.z.y, b.z.z, 0, xf.origin.x, xf.origin.y, xf.origin.z, 1]


## Writes the capture zip (scan.json, room.json, mesh.ply) to `path`.
func write_zip(path: String) -> Dictionary:
	var s := build()
	var z := ZIPPacker.new()
	var err := z.open(path)
	if err != OK:
		return {}
	z.start_file("Scan_test/scan.json")
	z.write_file(JSON.stringify({"format": "fpvscan", "version": 1, "room": "room.json", "mesh": "mesh.ply"}).to_utf8_buffer())
	z.close_file()
	z.start_file("Scan_test/room.json")
	z.write_file(JSON.stringify(s.room).to_utf8_buffer())
	z.close_file()
	z.start_file("Scan_test/mesh.ply")
	z.write_file(ScanMesh.to_ply(s.pos, s.nrm, s.col))
	z.close_file()
	z.close()
	return s
