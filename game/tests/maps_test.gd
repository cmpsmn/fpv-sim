extends SceneTree
## Headless test of the maps: every map has data, and on the race track a lap flown
## through all gates in order is timed, while skipping a gate or flying a gate backwards
## doesn't count.
##
##   godot --headless --path game -s res://tests/maps_test.gd
## Exits 0 on PASS, 1 on FAIL.

var fails := []


func _initialize() -> void:
	for m in World.MAPS:
		var map := World.get_map(m)
		_check(map.has("room") and map.has("boxes"), "%s has a room and boxes" % m)
	# The detailed living room: furniture to hit, and its bake matches the layout.
	var lr := World.get_map("living_room")
	_check(lr.boxes.size() > 40, "living room has %d collision boxes" % lr.boxes.size())
	var half_lr: Vector3 = lr.room / 2.0 + Vector3(0.05, 0.05, 0.05)
	var outside := 0
	for b in lr.boxes:
		var o: Vector3 = (b[1] as Transform3D).origin
		if absf(o.x) > half_lr.x or absf(o.z) > half_lr.z or o.y < 0.0 or o.y > lr.room.y:
			outside += 1
	_check(outside == 0, "living room collision boxes inside the room (%d outside)" % outside)
	var spawn_clear := true
	for b in lr.boxes:
		var xf: Transform3D = b[1]
		var local := xf.affine_inverse() * Vector3(0, 0.05, 0)
		var hs: Vector3 = b[0] / 2.0 + Vector3(0.1, 0.1, 0.1)
		if absf(local.x) < hs.x and absf(local.y) < hs.y and absf(local.z) < hs.z:
			spawn_clear = false
	_check(spawn_clear, "living room spawn point is clear")
	_check(World.get_map("living_room").boxes == lr.boxes, "living room layout is the same every time")
	var baked := World.baked_path(lr.detail)
	if ResourceLoader.exists(baked):
		var scene := (load(baked) as PackedScene).instantiate()
		_check(scene.get_meta("layout_stamp", 0) == World.detail_stamp(lr),
			"living room bake matches the layout (else run scripts/bake_maps.sh)")
		_check(scene.get_node_or_null("LightmapGI") != null and (scene.get_node("LightmapGI") as LightmapGI).light_data != null,
			"living room bake has its lightmap")
		scene.free()

	var race := World.get_map("race_track")
	var gates: Array = race.get("gates", [])
	_check(gates.size() >= 6, "race track has %d gates" % gates.size())
	var half: Vector3 = race.room / 2.0
	for i in gates.size():
		var o: Vector3 = (gates[i][0] as Transform3D).origin
		_check(absf(o.x) < half.x and absf(o.z) < half.z and o.y > 0.0, "gate %d inside the track" % (i + 1))

	var lt := LapTimer.new()
	lt.set_gates(gates)
	var t := 0.0
	# Two laps: in front of each gate, then behind it, and back through the start.
	var route: Array = []
	for lap in 2:
		for g in gates:
			route.append_array(_through(g))
	route.append_array(_through(gates[0]))
	var laps: Array = []
	var pos: Vector3 = route[0]
	for target in route:
		while pos.distance_to(target) > 0.05:
			pos = pos.move_toward(target, 0.1)
			t += 0.01
			var lap := lt.update(pos, t)
			if lap > 0.0:
				laps.append(lap)
	_check(laps.size() == 2, "two laps timed (got %d)" % laps.size())
	_check(lt.best_lap > 0.0 and lt.best_lap == laps.min(), "best lap kept")
	_check(lt.next_gate == 1, "next gate is the second after crossing the start")
	_check(lt.text(t).begins_with("lap: next gate 2/"), "HUD line: %s" % lt.text(t))

	# Skipping gate 2: through the start, then straight through gate 3 doesn't count.
	lt.reset()
	t = 0.0
	pos = _through(gates[0])[0]
	for target in _through(gates[0]) + _through(gates[2]):
		while pos.distance_to(target) > 0.05:
			pos = pos.move_toward(target, 0.1)
			t += 0.01
			lt.update(pos, t)
	_check(lt.next_gate == 1, "a skipped gate holds the lap at gate 2")

	# Through the start gate backwards doesn't start a lap.
	lt.reset()
	var back: Array = _through(gates[0])
	back.reverse()
	pos = back[0]
	for target in back:
		while pos.distance_to(target) > 0.05:
			pos = pos.move_toward(target, 0.1)
			lt.update(pos, 1.0)
	_check(lt.next_gate == 0 and lt.lap_start < 0.0, "backwards through the start doesn't count")

	if fails.is_empty():
		print("PASS maps")
		quit(0)
	else:
		for f in fails:
			print("FAIL ", f)
		quit(1)


## Points 1 m in front of a gate's centre and 1 m behind it (flying along its -z).
func _through(g: Array) -> Array:
	var tr: Transform3D = g[0]
	var c := tr.origin
	var fwd := -(tr.basis.z.normalized())
	return [c - fwd, c + fwd]


func _check(ok: bool, what: String) -> void:
	if not ok:
		fails.append(what)
