class_name LapTimer
extends RefCounted
## Timed laps through a map's gates ([[Transform3D, width, height]], in flying order). A
## gate counts when the drone crosses its plane along the gate's -z inside the opening.
## The first gate starts and ends each lap.

var gates: Array = []
var next_gate := 0
var lap_start := -1.0
var last_lap := 0.0
var best_lap := 0.0
var _prev = null  # drone position at the last update


func set_gates(g: Array) -> void:
	gates = g
	best_lap = 0.0
	last_lap = 0.0
	reset()


## Back to the start gate (drone reset or new map); the best lap stays.
func reset() -> void:
	next_gate = 0
	lap_start = -1.0
	_prev = null


## Feeds the drone position at sim time t. Returns the lap time when a lap was just
## completed, else -1.
func update(pos: Vector3, t: float) -> float:
	if gates.is_empty():
		return -1.0
	if _prev == null or (pos - _prev).length() > 5.0:  # reset or teleport
		_prev = pos
		return -1.0
	var g: Array = gates[next_gate]
	var inv: Transform3D = (g[0] as Transform3D).affine_inverse()
	var a: Vector3 = inv * (_prev as Vector3)
	var b: Vector3 = inv * pos
	_prev = pos
	if not (a.z > 0.0 and b.z <= 0.0):
		return -1.0
	var p := a.lerp(b, a.z / (a.z - b.z))
	if absf(p.x) > g[1] / 2.0 or absf(p.y) > g[2] / 2.0:
		return -1.0
	var done := -1.0
	if next_gate == 0:
		if lap_start >= 0.0:
			last_lap = t - lap_start
			best_lap = last_lap if best_lap == 0.0 else minf(best_lap, last_lap)
			done = last_lap
		lap_start = t
	next_gate = (next_gate + 1) % gates.size()
	return done


## The HUD line ("" on maps without gates).
func text(t: float) -> String:
	if gates.is_empty():
		return ""
	var s := "lap: next gate %d/%d" % [next_gate + 1, gates.size()]
	if lap_start >= 0.0:
		s += "   %.1f s" % (t - lap_start)
	if best_lap > 0.0:
		s += "   last %.2f s   best %.2f s" % [last_lap, best_lap]
	return s
