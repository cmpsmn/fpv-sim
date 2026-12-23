extends SceneTree
## Headless test of the scan refinement (ScanRefine, ScanFit): a synthetic FPV Scan capture
## (tests/scan_synth.gd: RoomPlan boxes a little off, a LiDAR point cloud with 5 mm noise)
## goes through the map editor's import. Every piece must come back as a fitted model of
## the right kind and size, the things lying around as the right simple shapes, nothing
## made up, in the scan's colours, and the map must survive saving and loading.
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
			if it.id == "scanned":
				items.append(it)
		_furniture()
		_loose()
		_report(r.report)
		_round_trip()
	_floor_off()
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


func _parts(it: Dictionary, role := "") -> Array:
	# Roles are not stored; tell parts apart by kind and height instead.
	return it.params.parts


func _top(q: Dictionary) -> float:
	match q.t:
		"box", "rbox":
			return q.p[1] + q.s[1] / 2.0
		"cyl":
			return q.p[1] + q.h / 2.0
		"ball":
			return q.p[1] + q.rad
	return q.p[1]


func _max_top(it: Dictionary) -> float:
	var t := 0.0
	for q in it.params.parts:
		t = maxf(t, _top(q))
	return t


func _furniture() -> void:
	# Dining table: 1.4 x 0.8 top at 0.75 on four round legs (0.62, 0.32 from its middle).
	var t := _near(Vector3(0.6, 0, 0.6))
	_check(not t.is_empty() and t.params.label == "table", "dining table fitted")
	if not t.is_empty():
		var parts: Array = t.params.parts
		_check(parts.size() == 5, "table: top and 4 legs (%d parts)" % parts.size())
		_check(t.params.model.contains("legs"), "table on legs: %s" % t.params.model)
		var top: Dictionary = parts[0]
		_near_v(_top(top), 0.75, 0.015, "table top height")
		var size := [top.s[0], top.s[2]]
		size.sort()
		_near_v(size[0], 0.8, 0.03, "table depth")
		_near_v(size[1], 1.4, 0.03, "table width")
		var off := []
		for q in parts.slice(1):
			off.append(absf(q.p[0] - top.p[0]))
			off.append(absf(q.p[2] - top.p[2]))
		off.sort()
		_near_v((off[0] + off[3]) / 2.0, 0.32, 0.03, "legs apart (short side)")
		_near_v((off[4] + off[7]) / 2.0, 0.62, 0.03, "legs apart (long side)")
		var c: Array = top.c
		_check(Color(c[0], c[1], c[2]).is_equal_approx(Color(0.62, 0.45, 0.3)) or \
			absf(c[0] - 0.62) + absf(c[1] - 0.45) + absf(c[2] - 0.3) < 0.15, "table top is oak coloured: %s" % [c])
		var leg_c: Array = parts[1].c
		_check(absf(leg_c[0] - 0.3) + absf(leg_c[1] - 0.22) + absf(leg_c[2] - 0.15) < 0.15, "legs darker: %s" % [leg_c])
	# Chairs: seat top 0.46, back to 0.9, four legs, no arms.
	for at in [Vector3(0.6, 0, 1.32), Vector3(0.6, 0, -0.12)]:
		var ch := _near(at)
		_check(not ch.is_empty() and ch.params.label == "chair", "chair at %s fitted" % at)
		if ch.is_empty():
			continue
		var parts: Array = ch.params.parts
		_check(parts.size() == 6, "chair: seat, 4 legs, back (%d parts: %s)" % [parts.size(), ch.params.model])
		_check(not ch.params.model.contains("arms"), "chair has no arms: %s" % ch.params.model)
		_near_v(_top(parts[0]), 0.46, 0.02, "chair seat height")
		_near_v(_max_top(ch), 0.9, 0.03, "chair back height")
		var p := FpvMap.v3(ch.pos)
		var want: Vector3 = to_map * at
		_check(Vector2(p.x - want.x, p.z - want.z).length() < 0.06, "chair where it stands (%s vs %s)" % [p, want])
	# Sofa: seat 0.45, back 0.85, two arms.
	var so := _near(Vector3(-0.8, 0, -1.52))
	_check(not so.is_empty() and so.params.label == "sofa", "sofa fitted")
	if not so.is_empty():
		var arms := 0
		var seat := 0.0
		for q in so.params.parts:
			if q.t == "rbox" and q.s[1] < 0.2:
				seat = maxf(seat, _top(q))
			if q.t == "rbox" and q.s[0] < 0.3 and _top(q) > 0.5 and _top(q) < 0.75:
				arms += 1
		_check(arms == 2, "sofa has two arms (%d)" % arms)
		_near_v(seat, 0.45, 0.03, "sofa seat height")
		_near_v(_max_top(so), 0.85, 0.03, "sofa back height")
		_check(so.params.parts[0].m == "scan_soft", "sofa looks soft")
	# Round side table on a pedestal, top radius 0.3 at 0.55.
	var st := _near(Vector3(-1.95, 0, 1.35))
	_check(not st.is_empty() and st.params.model.contains("round") and st.params.model.contains("pedestal"),
		"side table: round top on a pedestal (%s)" % (st.params.model if not st.is_empty() else "none"))
	if not st.is_empty():
		_near_v(st.params.parts[0].rad, 0.3, 0.02, "side table radius")
		_near_v(_max_top(st), 0.55, 0.015, "side table height")
	# Shelf: open, three boards and a top.
	var sh := _near(Vector3(2.28, 0, -0.9))
	_check(not sh.is_empty() and sh.params.model.begins_with("shelves"), "open shelf fitted (%s)" % (sh.params.model if not sh.is_empty() else "none"))
	if not sh.is_empty():
		_near_v(_max_top(sh), 1.6, 0.03, "shelf height")


func _loose() -> void:
	var objects := 0
	for it in items:
		if it.params.label == "object":
			objects += 1
	_check(objects == 6, "six things lying around, nothing made up (%d)" % objects)
	var ball := _near(Vector3(1.55, 0, 1.25))
	_check(not ball.is_empty() and ball.params.model == "ball", "ball is a ball")
	if not ball.is_empty():
		_near_v(ball.params.parts[0].rad, 0.11, 0.015, "ball radius")
		var c: Array = ball.params.parts[0].c
		_check(absf(c[0] - 0.95) + absf(c[1] - 0.45) + absf(c[2] - 0.1) < 0.15, "ball is orange: %s" % [c])
	var crate := _near(Vector3(-0.45, 0, 0.85))
	_check(not crate.is_empty() and crate.params.model == "box", "crate is a box (%s)" % (crate.params.model if not crate.is_empty() else "none"))
	if not crate.is_empty() and crate.params.model == "box":
		var s: Array = crate.params.parts[0].s.duplicate()
		_near_v(s[1], 0.26, 0.02, "crate height")
		var plan := [s[0], s[2]]
		plan.sort()
		_near_v(plan[0], 0.22, 0.02, "crate depth")
		_near_v(plan[1], 0.32, 0.02, "crate width")
	var bottle := _near(Vector3(0.88, 0, 0.78))
	_check(not bottle.is_empty() and bottle.params.model == "cylinder", "bottle on the table is a cylinder (%s)" % [bottle.get("params", {}).get("model", "none")])
	if not bottle.is_empty() and bottle.params.model == "cylinder":
		var q: Dictionary = bottle.params.parts[0]
		_near_v(q.rad, 0.035, 0.01, "bottle radius")
		_near_v(q.p[1] - q.h / 2.0, 0.75, 0.02, "bottle stands on the table top")
		_near_v(q.p[1] + q.h / 2.0, 1.01, 0.02, "bottle top")
	var book := _near(Vector3(0.25, 0, 0.45))
	_check(not book.is_empty() and book.params.label == "object", "book on the table found")
	if not book.is_empty():
		_near_v(_max_top(book), 0.79, 0.02, "book top")
	var shade := _near(Vector3(1.95, 0, 0.1))
	_check(not shade.is_empty() and shade.params.model in ["hull", "cylinder"], "lamp shade found")
	if not shade.is_empty() and shade.params.model == "cylinder":
		var q: Dictionary = shade.params.parts[0]
		_check(q.rad > q.rt + 0.05, "lamp shade narrows to the top (%.2f to %.2f)" % [q.rad, q.rt])
	var cushion := _near(Vector3(-1.6, 0, 0.3))
	_check(not cushion.is_empty() and cushion.params.model == "hull", "tilted cushion is a hull (%s)" % [cushion.get("params", {}).get("model", "none")])


func _report(report: Array) -> void:
	_check(report.size() == 12, "report lists 6 pieces and 6 things (%d)" % report.size())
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
		if it.id == "scanned" and not it.params.parts.is_empty():
			n += 1
	_check(n == items.size(), "scanned pieces survive saving (%d of %d)" % [n, items.size()])
	var wm := FpvMap.to_world_map(d)
	var cb := World.collision_boxes(wm)
	var hulls := 0
	for k in cb[3]:
		if k == 3:
			hulls += 1
	_check(cb[0].size() > 40, "collision shapes (%d)" % cb[0].size())
	_check(hulls >= 1, "convex hull collisions (%d)" % hulls)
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
		if it.id == "scanned":
			items.append(it)
	var objects := 0
	for it in items:
		if it.params.label == "object":
			objects += 1
	_check(objects == 6, "floor off: six things lying around, no floor taken for one (%d)" % objects)
	var t := _near(Vector3(0.6, 0, 0.6))
	_check(not t.is_empty() and t.params.label == "table", "floor off: dining table fitted")
	if not t.is_empty():
		_near_v(_top(t.params.parts[0]), 0.75, 0.02, "floor off: table top height")
	var ch := _near(Vector3(0.6, 0, 1.32))
	_check(not ch.is_empty() and ch.params.label == "chair", "floor off: chair fitted")
	if not ch.is_empty():
		_near_v(_top(ch.params.parts[0]), 0.46, 0.02, "floor off: chair seat height")


func _near_v(got: float, want: float, tol: float, what: String) -> void:
	_check(absf(got - want) <= tol, "%s: %.3f (want %.3f ± %.3f)" % [what, got, want, tol])


func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails.append(what)
