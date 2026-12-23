extends SceneTree
## Headless test of the scan refinement (ScanRefine, ScanFit): a synthetic FPV Scan capture
## (tests/scan_synth.gd: RoomPlan boxes a little off, a LiDAR point cloud with 5 mm noise)
## goes through the map editor's import. Every piece must come back as a clean piece
## ("fitted", ScanPieces) of the right kind, size, heading and colour; things lying around
## as clean boxes, cylinders and balls only where they clearly are one, nothing made up
## and no scan-shaped lumps; and the map must survive saving and loading.
##
##   godot --headless --path game -s res://tests/scan_refine_test.gd
## Exits 0 on PASS, 1 on FAIL.

const Synth := preload("res://tests/scan_synth.gd")
const ZIP := "user://scan_refine_test.zip"

var fails := []
var checks := 0
var syn
var to_map: Transform3D
var items := []


func _initialize() -> void:
	syn = Synth.new()
	var s: Dictionary = syn.write_zip(ZIP)
	to_map = RoomPlanImport.from_scan(s.room).xf * syn.to_scan
	var t0 := Time.get_ticks_msec()
	var r := RoomPlanImport.read_file(ProjectSettings.globalize_path(ZIP), "Scanned test room")
	var ms := Time.get_ticks_msec() - t0
	_check(r.ok, "scan reads: %s" % r.error)
	if r.ok:
		_check(ms < 90_000, "refinement took %d ms" % ms)
		for it in r.data.items:
			_check(it.id != "scanned", "no scan-shaped pieces in the map")
			if it.id == "fitted":
				items.append(it)
		_furniture()
		_loose()
		_report(r.report)
		_round_trip()
	_floor_off()
	_rules()
	if checks < 40:
		fails.append("only %d checks ran (script error?)" % checks)
	if fails.is_empty():
		print("PASS scan refine (%d checks, %d ms)" % [checks, ms])
		quit(0)
	else:
		for f in fails:
			print("FAIL ", f)
		quit(1)


## The scanned item nearest to a truth point (map frame), its world box and its parts.
func _near(room_p: Vector3) -> Dictionary:
	var at := to_map * room_p
	var best := {}
	var bd := 0.35
	for it in items:
		var p := FpvMap.v3(it.pos)
		var d := Vector2(p.x - at.x, p.z - at.z).length()
		if d < bd:
			bd = d
			best = it
	return best


func _size(it: Dictionary) -> Vector3:
	return Vector3(it.params.w, it.params.h, it.params.d)


## How far the piece's front (+z) points towards `room_p` (1 straight at it).
func _faces(it: Dictionary, room_p: Vector3) -> float:
	var fwd := Basis(Vector3.UP, deg_to_rad(it.yaw)) * Vector3(0, 0, 1)
	var p := FpvMap.v3(it.pos)
	var to := to_map * room_p - p
	to.y = 0
	return fwd.dot(to.normalized())


func _colour(it: Dictionary, want: Color, what: String) -> void:
	var c: Array = it.params.tint
	_check(absf(c[0] - want.r) + absf(c[1] - want.g) + absf(c[2] - want.b) < 0.15, "%s colour %s" % [what, c])


func _kind(at: Vector3, kind: String, what: String) -> Dictionary:
	var it := _near(at)
	_check(not it.is_empty() and it.params.kind == kind, "%s is a clean %s (%s)" % [what, kind,
		"%s/%s" % [it.params.kind, it.params.style] if not it.is_empty() else "nothing"])
	return it if not it.is_empty() and it.params.kind == kind else {}


func _furniture() -> void:
	# Dining table: 1.4 x 0.8, top at 0.75, oak.
	var t := _kind(Vector3(0.6, 0, 0.6), "table", "dining table")
	if not t.is_empty():
		_check(t.params.style == "", "dining table looks like a dining table (%s)" % t.params.style)
		var s := _size(t)
		_near_v(maxf(s.x, s.z), 1.4, 0.04, "table length")
		_near_v(minf(s.x, s.z), 0.8, 0.04, "table width")
		_near_v(s.y, 0.75, 0.02, "table height")
		_colour(t, Color(0.62, 0.45, 0.3), "table top")
	# Chairs at the table, facing it.
	for at in [Vector3(0.6, 0, 1.32), Vector3(0.6, 0, -0.12)]:
		var ch := _kind(at, "chair", "chair at %s" % at)
		if ch.is_empty():
			continue
		_check(ch.params.style == "", "chair is a dining chair, not an armchair (%s)" % ch.params.style)
		_near_v(ch.params.h, 0.9, 0.04, "chair height")
		_check(_faces(ch, Vector3(0.6, 0, 0.6)) > 0.9, "chair faces the table (%.2f)" % _faces(ch, Vector3(0.6, 0, 0.6)))
		var p := FpvMap.v3(ch.pos)
		var want: Vector3 = to_map * at
		_check(Vector2(p.x - want.x, p.z - want.z).length() < 0.08, "chair where it stands (%s vs %s)" % [p, want])
	# Sofa: 2.0 x 0.9, back 0.85, its front into the room, its own blue-grey.
	var so := _kind(Vector3(-0.8, 0, -1.52), "sofa", "sofa")
	if not so.is_empty():
		_near_v(so.params.w, 2.0, 0.05, "sofa width")
		_near_v(so.params.d, 0.9, 0.07, "sofa depth")
		_near_v(so.params.h, 0.85, 0.03, "sofa height")
		_check(_faces(so, Vector3(-0.8, 0, 0.5)) > 0.9, "sofa faces the room")
		_colour(so, Color(0.35, 0.4, 0.5), "sofa")
	# The glass coffee table RoomPlan doesn't box: found in front of the sofa from its legs.
	var ct := _kind(Vector3(-0.8, 0, -0.3), "table", "coffee table")
	if not ct.is_empty():
		_check(ct.params.style == "glass", "coffee table is glass (%s)" % ct.params.style)
		_near_v(ct.params.w, 1.0, 0.1, "coffee table width")
		_near_v(ct.params.d, 0.55, 0.1, "coffee table depth")
		_near_v(ct.params.h, 0.44, 0.04, "coffee table height")
	# Round side table, 0.6 across, 0.55 high, black.
	var st := _kind(Vector3(-1.95, 0, 1.35), "table", "side table")
	if not st.is_empty():
		_check(st.params.style == "round", "side table is round (%s)" % st.params.style)
		_near_v(st.params.w, 0.6, 0.03, "side table width")
		_near_v(st.params.h, 0.55, 0.02, "side table height")
	# Open shelf: 0.8 wide, 1.6 high, its front into the room (-x).
	var sh := _kind(Vector3(2.28, 0, -0.9), "shelf", "open shelf")
	if not sh.is_empty():
		_near_v(sh.params.h, 1.6, 0.03, "shelf height")
		_near_v(sh.params.w, 0.8, 0.04, "shelf width")
		_check(_faces(sh, Vector3(0.0, 0, -0.9)) > 0.9, "shelf faces the room")


func _loose() -> void:
	var objects := 0
	for it in items:
		if it.params.kind in ["box", "cylinder", "ball"]:
			objects += 1
	# The tilted cushion is no clear shape: it is left out, not shown as a lump.
	_check(objects == 5, "five clean things lying around, nothing made up (%d)" % objects)
	_check(_near(Vector3(-1.6, 0, 0.3)).is_empty(), "tilted cushion left out")
	var ball := _kind(Vector3(1.55, 0, 1.25), "ball", "ball")
	if not ball.is_empty():
		_near_v(ball.params.w, 0.22, 0.03, "ball size")
		_colour(ball, Color(0.95, 0.45, 0.1), "ball")
	var crate := _kind(Vector3(-0.45, 0, 0.85), "box", "crate")
	if not crate.is_empty():
		_near_v(crate.params.h, 0.26, 0.02, "crate height")
		_near_v(minf(crate.params.w, crate.params.d), 0.22, 0.02, "crate depth")
		_near_v(maxf(crate.params.w, crate.params.d), 0.32, 0.02, "crate width")
	var bottle := _kind(Vector3(0.88, 0, 0.78), "cylinder", "bottle")
	if not bottle.is_empty():
		_near_v(bottle.params.w, 0.07, 0.02, "bottle width")
		_near_v(bottle.params.y, 0.75, 0.02, "bottle stands on the table top")
		_near_v(bottle.params.y + bottle.params.h, 1.01, 0.02, "bottle top")
	var book := _kind(Vector3(0.25, 0, 0.45), "box", "book on the table")
	if not book.is_empty():
		_near_v(book.params.y + book.params.h, 0.79, 0.02, "book top")
	_kind(Vector3(1.95, 0, 0.1), "cylinder", "lamp shade")


func _report(report: Array) -> void:
	_check(report.size() == 11, "report lists 6 pieces and 5 things (%d)" % report.size())
	for e in report:
		_check(e.fit_cm >= 0.0 and e.fit_cm < 1.5, "%s (%s) fits within 1.5 cm: %.1f" % [e.label, e.model, e.fit_cm])


func _round_trip() -> void:
	var r := FpvMap.import_file(ProjectSettings.globalize_path(ZIP))
	_check(r.ok, "import into the player's maps: %s" % r.error)
	if not r.ok:
		return
	var d := FpvMap.load_id(r.id)
	var n := 0
	for it in d.get("items", []):
		if it.id == "fitted" and it.params.has("kind"):
			n += 1
	_check(n == items.size(), "clean pieces survive saving (%d of %d)" % [n, items.size()])
	var wm := FpvMap.to_world_map(d)
	var cb := World.collision_boxes(wm)
	_check(cb[0].size() > 40, "collision shapes (%d)" % cb[0].size())
	_check(FpvMap.collision_hash(wm) == FpvMap.collision_hash(FpvMap.to_world_map(FpvMap.load_id(r.id))), "collision stamp is stable")
	DirAccess.remove_absolute(FpvMap.user_path(r.id))


## RoomPlan's floor 16 cm below the real one (as in a real scan): the mesh's floor wins,
## and the furniture still stands on it.
func _floor_off() -> void:
	syn = Synth.new()
	syn.floor_error = 0.16
	var s: Dictionary = syn.write_zip(ZIP)
	var r := RoomPlanImport.read_file(ProjectSettings.globalize_path(ZIP), "Floor off")
	_check(r.ok, "scan with RoomPlan's floor off reads")
	if not r.ok:
		return
	to_map = RoomPlanImport.from_scan(s.room, "", 0.0).xf * syn.to_scan
	items = []
	for it in r.data.items:
		if it.id == "fitted":
			items.append(it)
	var objects := 0
	for it in items:
		if it.params.kind in ["box", "cylinder", "ball"]:
			objects += 1
	_check(objects == 5, "floor off: five things lying around, no floor taken for one (%d)" % objects)
	var t := _kind(Vector3(0.6, 0, 0.6), "table", "floor off: dining table")
	if not t.is_empty():
		_near_v(t.params.h, 0.75, 0.02, "floor off: table height")
	var ch := _kind(Vector3(0.6, 0, 1.32), "chair", "floor off: chair")
	if not ch.is_empty():
		_near_v(ch.params.h, 0.9, 0.04, "floor off: chair height")


## The clean pieces' own rules, on made-up input.
func _rules() -> void:
	# Points the phone never coloured (its grey) don't colour a piece; the main colour wins
	# over a few red cushions.
	var g := Color(150 / 255.0, 150 / 255.0, 150 / 255.0)
	var beige := Color(0.82, 0.76, 0.66)
	var cs := []
	for i in 30:
		cs.append(g)
	for i in 12:
		cs.append(beige)
	for i in 5:
		cs.append(Color(0.75, 0.15, 0.15))
	var m = ScanFit.main_colour(cs)
	_check(m != null and (m as Color).is_equal_approx(beige), "main colour skips uncoloured and cushions: %s" % [m])
	_check(ScanFit.main_colour([g, g, g]) == null, "no colour when the phone coloured nothing")
	var walls := [{"a": [-3.0, -2.0], "b": [3.0, -2.0]}]
	# A TV RoomPlan boxed from the floor up is a screen, not a post: 0.06 deep, off the floor.
	var tv := ScanRefine._finish(["tv", ""], Vector3(0, 0, -1.9), 0.0, 0.2, 1.1, 0.0, 1.4, null, walls, [])
	_check(tv.params.w > 1.0 and tv.params.d < 0.1 and tv.params.y > 0.3, "TV across, thin, off the floor: %s" % [tv.params])
	# A cupboard on the wall hangs; it doesn't reach the floor.
	var wc := ScanRefine._finish(["cabinet", ""], Vector3(0, 0, -1.8), 0.0, 1.2, 0.35, 1.5, 2.2, null, walls, [])
	_near_v(wc.params.y, 1.5, 0.001, "wall cupboard bottom")
	_near_v(wc.params.h, 0.7, 0.001, "wall cupboard height")
	# Two sofas meeting in a corner, as RoomPlan boxes them: the short one overlapping the
	# long one's right end, turned the same way. One L: the short side across the end, its
	# back outward, the long side stopping where it starts; no arms where they meet.
	var a := ScanRefine._fitted(["sofa", ""], Vector3(0, 0, -1.5), 0.0, Vector3(2.4, 0.85, 0.9), 0.0, beige)
	var b := ScanRefine._fitted(["sofa", "armchair"], Vector3(1.0, 0, -1.2), 0.0, Vector3(1.1, 0.85, 0.7), 0.0, beige)
	ScanRefine._join_sofas([a, b])
	_check(b.params.style == "", "corner sofa: the short side is no armchair")
	var fb := Basis(Vector3.UP, deg_to_rad(b.yaw)) * Vector3(0, 0, 1)
	_check(fb.dot(Vector3(-1, 0, 0)) > 0.99, "corner sofa: the short side faces along the long one (%s)" % fb)
	_near_v(b.pos[0], 1.2 - 0.35, 0.01, "corner sofa: short side at the long one's end")
	_near_v(a.params.w, 1.7, 0.01, "corner sofa: long side stops at the short one")
	_check(a.params.get("arm_r", 1.0) == 0.0 and a.params.get("arm_l", 1.0) == 1.0, "corner sofa: long side open at the corner")
	_check(b.params.get("arm_l", 1.0) + b.params.get("arm_r", 1.0) == 1.0, "corner sofa: short side open at the corner")

	# A kitchen: two units RoomPlan boxed a little turned and off in height make one row.
	ScanRefine._kitchen_spots = [Vector3(0, 0, -1.7)]
	var u1 := ScanRefine._fitted(["counter", "stove"], Vector3(0, 0, -1.7), 0.0, Vector3(0.6, 0.97, 0.6), 0.0, Color(0.2, 0.2, 0.2))
	var u2 := ScanRefine._fitted(["cabinet", ""], Vector3(0.62, 0, -1.7), 3.0, Vector3(0.6, 0.86, 0.58), 0.0, beige)
	ScanRefine._kitchen_rows([u1, u2])
	_check(u1.params.h == u2.params.h and u1.yaw == u2.yaw and u1.params.tint == u2.params.tint,
		"kitchen units are one row: %s / %s" % [u1, u2])
	_check(u2.params.kind == "counter", "a cupboard in the row gets the worktop")
	# A sink with no kitchen near is a wash basin; one in the kitchen stays a sink unit.
	var bs := ScanRefine._finish(["counter", "sink"], Vector3(2, 0, 1.8), 0.0, 0.5, 0.3, 0.6, 0.9, null, walls, [])
	_check(bs.params.kind == "basin", "bathroom sink is a basin (%s)" % bs.params.kind)
	var ks := ScanRefine._finish(["counter", "sink"], Vector3(0.3, 0, -1.7), 0.0, 0.6, 0.6, 0.0, 0.9, null, walls, [])
	_check(ks.params.kind == "counter", "kitchen sink stays in its counter (%s)" % ks.params.kind)
	# An L kitchen: two units along one wall and a wider one round the corner stay two rows,
	# each with its own heading; a hob and an oven boxed in one place are one unit.
	var l1 := ScanRefine._fitted(["counter", "stove"], Vector3(3.4, 0, -3.2), -90.0, Vector3(0.6, 0.95, 0.6), 0.0, beige)
	var l2 := ScanRefine._fitted(["counter", "oven"], Vector3(3.42, 0, -3.18), -88.0, Vector3(0.6, 0.9, 0.6), 0.0, beige)
	var l3 := ScanRefine._fitted(["counter", "dishwasher"], Vector3(3.4, 0, -2.55), -91.0, Vector3(0.6, 0.91, 0.58), 0.0, beige)
	var l4 := ScanRefine._fitted(["cabinet", ""], Vector3(2.9, 0, -3.95), 179.0, Vector3(1.07, 0.95, 0.6), 0.0, beige)
	ScanRefine._kitchen_spots = [Vector3(3.4, 0, -3.2)]
	ScanRefine._kitchen_rows([l1, l2, l3, l4])
	_check(absf(wrapf(l1.yaw + 90.0, -180, 180)) < 3.0 and absf(wrapf(l3.yaw + 90.0, -180, 180)) < 3.0,
		"L kitchen: the long side keeps its heading (%s, %s)" % [l1.yaw, l3.yaw])
	_check(absf(wrapf(l4.yaw - 179.0, -180, 180)) < 0.5, "L kitchen: the corner unit keeps its own (%s)" % l4.yaw)
	_check(l2.params.kind == "drop", "hob and oven in one place are one unit")
	_check(absf(l3.params.w + l1.params.w - 2 * (FpvMap.v3(l3.pos).distance_to(FpvMap.v3(l1.pos)))) < 0.01,
		"L kitchen: no gap between units (%.3f + %.3f vs %.3f)" % [l1.params.w, l3.params.w,
			FpvMap.v3(l3.pos).distance_to(FpvMap.v3(l1.pos))])
	ScanRefine._kitchen_spots = []
	# A straight wall with a piece left out is closed; a corner is not.
	var ws := [{"a": [0.0, 0.0], "b": [2.0, 0.0], "height": 2.5, "thick": 0.12, "y0": 0.0, "material": "wall", "openings": []},
		{"a": [2.95, 0.0], "b": [5.0, 0.0], "height": 2.5, "thick": 0.12, "y0": 0.0, "material": "wall", "openings": []}]
	RoomPlanImport._close_gaps(ws)
	_check(ws.size() == 3 and absf(ws[2].a[0] - 2.0) < 0.01 and absf(ws[2].b[0] - 2.95) < 0.01, "a gap in a straight wall is closed")
	# ... also where another wall meets its end round a corner.
	var wk := [{"a": [0.0, 0.0], "b": [2.0, 0.0], "height": 2.5, "thick": 0.12, "y0": 0.0, "material": "wall", "openings": []},
		{"a": [2.0, -2.5], "b": [2.0, 0.0], "height": 2.5, "thick": 0.12, "y0": 0.0, "material": "wall", "openings": []},
		{"a": [2.95, 0.0], "b": [5.0, 0.0], "height": 2.5, "thick": 0.12, "y0": 0.0, "material": "wall", "openings": []}]
	RoomPlanImport._close_gaps(wk)
	_check(wk.size() == 4, "a gap next to a corner is closed (%d walls)" % wk.size())
	# A door to where the scan saw no floor (a balcony) gets glass; one between rooms doesn't.
	var seen := {}
	for x in range(-8, 9):
		for z in range(-8, 0):
			seen[Vector2i(x, z)] = true
	var gd := {"walls": [{"a": [-2.0, 0.0], "b": [2.0, 0.0], "openings": [{"type": "door", "from": 1.5, "to": 2.5, "bottom": 0.0, "top": 2.0}]},
		{"a": [0.0, -2.0], "b": [0.0, -0.2], "openings": [{"type": "door", "from": 0.5, "to": 1.3, "bottom": 0.0, "top": 2.0}]}]}
	ScanRefine._glaze_outside(gd, seen)
	_check(gd.walls[0].openings[0].type == "window", "balcony door glazed")
	_check(gd.walls[1].openings[0].type == "door", "inside door stays open")
	# A room with no scan points at all: a door on the plan's outer edge is to the outside.
	var ge := {"walls": [{"a": [-4.0, -3.0], "b": [-4.0, 3.0], "openings": [{"type": "door", "from": 1.0, "to": 2.0, "bottom": 0.0, "top": 2.0}]},
		{"a": [-4.0, 3.0], "b": [4.0, 3.0], "openings": []}, {"a": [4.0, -3.0], "b": [4.0, 3.0], "openings": []},
		{"a": [0.0, -3.0], "b": [0.0, 3.0], "openings": [{"type": "door", "from": 1.0, "to": 2.0, "bottom": 0.0, "top": 2.0}]}]}
	ScanRefine._glaze_outside(ge, {Vector2i(100, 100): true})
	_check(ge.walls[0].openings[0].type == "window" and ge.walls[3].openings[0].type == "door",
		"unscanned room: outer door glazed, inner one open")
	# A chair RoomPlan put inside a desk: out at the nearest long edge, facing the desk,
	# only the seat's front under it.
	ScanRefine._table_boxes = [[Transform3D(Basis.IDENTITY, Vector3(-1.69, 0.37, -0.6)), Vector3(2.35, 0.74, 0.76), true]]
	var oc := ScanRefine._finish(["chair", ""], Vector3(-1.68, 0, -0.43), 90.0, 0.53, 0.6, 0.0, 1.0, null, walls,
		[Vector3(-1.69, 0.37, -0.6)])
	var op := FpvMap.v3(oc.pos)
	_check(op.z > -0.6 + 0.38 + 0.6 / 2.0 - 0.13, "office chair out from under the desk (z %.2f)" % op.z)
	var ofw := Basis(Vector3.UP, deg_to_rad(oc.yaw)) * Vector3(0, 0, 1)
	_check(ofw.z < -0.99, "office chair faces the desk (%s)" % ofw)
	_check(oc.params.style == "office", "a chair at a desk is an office chair (%s)" % oc.params.style)
	ScanRefine._table_boxes = []
	# Two cupboards a fit and a box put into each other: the smaller moves out.
	var big := ScanRefine._fitted(["cabinet", ""], Vector3(0, 0, 0), 0.0, Vector3(1.5, 0.9, 0.4), 0.0, beige)
	var small := ScanRefine._fitted(["cabinet", ""], Vector3(0.9, 0, 0.0), 0.0, Vector3(0.5, 0.9, 0.4), 0.0, beige)
	ScanRefine._separate([big, small])
	_near_v(small.pos[0], 1.0, 0.01, "overlapping cupboard moved beside the other")
	# A glass coffee table in front of a corner sofa, the scan only having three of its legs
	# (no rails, no top) and a strip of the short side's seat: built from the legs.
	var lsofa := ScanRefine._fitted(["sofa", ""], Vector3(-1.53, 0, -1.64), 179.0, Vector3(1.84, 0.85, 1.21), 0.0, beige)
	var ssofa := ScanRefine._fitted(["sofa", ""], Vector3(-2.8, 0, -1.92), 89.0, Vector3(1.71, 0.85, 0.69), 0.0, beige)
	var cp := PackedVector3Array()
	var cc := PackedColorArray()
	for leg in [Vector3(-2.04, 0.53, -2.80), Vector3(-1.45, 0.56, -2.84), Vector3(-1.40, 0.35, -2.27)]:
		for i in 40:  # the leg next to the sofa only caught to 35 cm
			cp.append(Vector3(leg.x + randf_range(-0.02, 0.02), randf_range(0.26, leg.y), leg.z + randf_range(-0.02, 0.02)))
			cc.append(Color(0.9, 0.9, 0.9))
	for i in 200:  # the short side's seat
		cp.append(Vector3(randf_range(-2.6, -2.185), 0.45, randf_range(-2.6, -1.4)))
		cc.append(beige)
	var cadded := []
	var cl := PackedByteArray()
	cl.resize(cp.size())
	cl.fill(0)
	ScanRefine._coffee_tables([lsofa, ssofa], cadded, cp, cc, cl)
	_check(cadded.size() == 1, "one coffee table in front of the corner sofa (%d)" % cadded.size())
	if cadded.size() == 1:
		var ctp := FpvMap.v3(cadded[0].pos)
		_check(Vector2(ctp.x + 1.72, ctp.z + 2.55).length() < 0.12, "coffee table where its legs are (%s)" % ctp)
		_near_v(cadded[0].params.h, 0.56, 0.02, "coffee table height from its tallest leg")
		_near_v(cadded[0].params.w, 0.72, 0.06, "coffee table width from its legs and frame")
		_near_v(cadded[0].params.d, 0.66, 0.08, "coffee table depth from its legs and frame")
		_check(cadded[0].params.w < 0.8 and cadded[0].params.d < 0.8, "coffee table the size its legs give (%s)" % [cadded[0].params])
	# Only its two far legs seen, just over half a metre in front: it still reaches the sofa.
	var cp2 := PackedVector3Array()
	var cc2 := PackedColorArray()
	for leg in [Vector3(-2.04, 0.53, -2.80), Vector3(-1.45, 0.56, -2.84)]:
		for i in 40:
			cp2.append(Vector3(leg.x + randf_range(-0.02, 0.02), randf_range(0.26, leg.y), leg.z + randf_range(-0.02, 0.02)))
			cc2.append(Color(0.9, 0.9, 0.9))
	var cadded2 := []
	var cl2 := PackedByteArray()
	cl2.resize(cp2.size())
	cl2.fill(0)
	ScanRefine._coffee_tables([lsofa, ssofa], cadded2, cp2, cc2, cl2)
	_check(cadded2.size() == 1, "coffee table from its two far legs (%d)" % cadded2.size())
	if cadded2.size() == 1:
		_near_v(cadded2[0].params.d, 0.66, 0.08, "coffee table from far legs reaches the sofa")
	# A desk RoomPlan calls storage.
	# A chair RoomPlan put under a desk with no back seen is left out; a white office chair
	# it missed beside the desk is found.
	var saved: Array = ScanRefine._table_boxes
	ScanRefine._table_boxes = [[Transform3D(Basis(), Vector3(-1.4, 0.37, -0.6)), Vector3(1.6, 0.74, 0.7), true]]
	var dp := PackedVector3Array()
	var dc := PackedColorArray()
	for i in 60:  # something dark under the desk
		dp.append(Vector3(randf_range(-1.8, -1.45), randf_range(0.05, 0.55), randf_range(-0.46, -0.3)))
		dc.append(Color(0.1, 0.1, 0.1))
	for i in 900:  # the white chair: seat at 0.47 m, back up to 1.1 m on its far side
		var u := randf()
		if u < 0.5:
			dp.append(Vector3(randf_range(-1.2, -0.7), randf_range(0.44, 0.5), randf_range(-0.2, 0.25)))
		elif u < 0.85:
			dp.append(Vector3(randf_range(-1.2, -0.7), randf_range(0.5, 1.1), randf_range(0.18, 0.26)))
		else:
			dp.append(Vector3(-0.95 + randf_range(-0.03, 0.03), randf_range(0.06, 0.44), randf_range(-0.03, 0.03)))
		dc.append(Color(0.62, 0.62, 0.6))
	for i in 300:  # a lamp and books on the desk above the made-up chair
		dp.append(Vector3(randf_range(-1.9, -1.4), randf_range(0.75, 1.2), randf_range(-0.5, -0.3)))
		dc.append(Color(0.3, 0.3, 0.3))
	var dcl := PackedByteArray()
	dcl.resize(dp.size())
	dcl.fill(0)
	var ghost := {"cat": "chair", "xf": Transform3D(Basis(), Vector3(-1.68, 0.36, -0.43)), "dim": Vector3(0.61, 0.72, 0.72)}
	_check(ScanRefine._phantom_chair(ghost, dp, dcl), "a chair under a desk with no back is left out")
	var real := {"cat": "chair", "xf": Transform3D(Basis(), Vector3(-0.95, 0.55, 0.02)), "dim": Vector3(0.55, 1.1, 0.5)}
	_check(not ScanRefine._phantom_chair(real, dp, dcl), "a chair beside a desk stays")
	var dadded := []
	ScanRefine._desk_chairs([], dadded, dp, dc, dcl, [], [Vector3(-1.4, 0.37, -0.6)])
	_check(dadded.size() == 1, "the missed chair by the desk is found (%d)" % dadded.size())
	if dadded.size() == 1:
		var dch: Dictionary = dadded[0]
		_check(dch.params.kind == "chair" and dch.params.style == "office", "it is an office chair (%s)" % [dch.params])
		_check(absf(dch.pos[0] + 0.95) < 0.15, "it stands where the scan has it (%s)" % [dch.pos])
		_check(dch.params.tint[0] > 0.5, "it is light, from its back (%s)" % [dch.params.tint])
	ScanRefine._table_boxes = saved
	_check(ScanRefine._kind("storage", "", 2.35, 0.74, 0.76) == ["table", "desk"], "storage at desk height and depth is a desk")
	# Bedside tables either side of a bed's head: an open pair, alike.
	var bed := ScanRefine._fitted(["bed", ""], Vector3(0, 0, 0), 0.0, Vector3(1.6, 0.8, 2.1), 0.0, beige)
	var n1 := ScanRefine._fitted(["table", "side"], Vector3(-1.1, 0, -0.85), 0.0, Vector3(0.42, 0.76, 0.36), 0.0, beige)
	var n2 := ScanRefine._fitted(["cabinet", ""], Vector3(1.1, 0, -0.85), 0.0, Vector3(0.43, 0.7, 0.29), 0.0, Color.WHITE)
	ScanRefine._nightstands([bed, n1, n2])
	_check(n1.params.style == "open" and n2.params.style == "open" and n1.params.tint == n2.params.tint
		and n1.params.h == n2.params.h, "bedside tables are a pair: %s / %s" % [n1.params, n2.params])


func _near_v(got: float, want: float, tol: float, what: String) -> void:
	_check(absf(got - want) <= tol, "%s: %.3f (want %.3f ± %.3f)" % [what, got, want, tol])


func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails.append(what)
