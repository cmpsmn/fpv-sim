extends SceneTree
## Converts a built-in map written in code (World's box maps) into a map file:
##   godot --headless --path game -s res://tools/convert_builtin_map.gd -- hall maps/hall.json
## Collisions come over exactly; looks use DetailKit materials tinted like the old ones.

## Old World material -> DetailKit palette key (its texture); the colour comes along.
const PALETTE_FOR := {"hall_floor": "concrete", "hall_wall": "wall_cream", "block": "concrete",
	"concrete_floor": "concrete", "block_wall": "wall_cream", "crate": "oak", "rack": "paint_white",
	"grass": "grass", "turf": "grass", "path": "gravel", "hedge": "hedge", "brick": "stone"}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		print("usage: -- <map name> <output .json or .fpvmap>")
		quit(2)
		return
	var m := World.get_map(args[0])
	var d := FpvMap.blank(World.title(args[0]), m.get("outdoor", false))
	d.author = "fpv-sim"
	d.licence = "CC0-1.0"
	d.room = {"size": _a(m.room), "center": _a(m.get("center", Vector3.ZERO))}
	d.draw_shell = not d.outdoor
	d.surfaces = {"floor": PALETTE_FOR.get(m.floor, "concrete"), "ceiling": PALETTE_FOR.get(m.ceiling, "ceiling"),
		"wall": PALETTE_FOR.get(m.wall, "wall_cream")}
	d.ambient = m.get("ambient", 0.5)
	var cache := {}
	for b in m.boxes:
		var xf: Transform3D = b[1]
		var mat := World._material(b[2], cache) as StandardMaterial3D
		var c := mat.albedo_color
		d.shapes.append({"type": "box", "size": _a(b[0]), "pos": _a(xf.origin),
			"rot": _a(xf.basis.get_euler() * (180.0 / PI)), "material": PALETTE_FOR.get(b[2], "paint_white"),
			"color": [snappedf(c.r, 0.001), snappedf(c.g, 0.001), snappedf(c.b, 0.001)], "solid": b[3]})
	if m.get("pad", false):
		d.shapes.append({"type": "box", "size": [0.6, 0.004, 0.6], "pos": [0, 0.002, 0], "rot": [0, 0, 0],
			"material": "paint_white", "color": [0.1, 0.6, 0.2], "solid": false})
	for l in m.lights:
		if l[0] == "sun":
			var dir := Basis.from_euler(l[1] * (PI / 180.0)) * Vector3.FORWARD
			d.sun = {"from": _a(-dir * 20.0), "to": [0, 0, 0], "energy": l[2]}
		else:
			d.lights.append({"pos": _a(l[1]), "energy": l[2], "range": l[3]})
	var err := FpvMap.write_file(args[1], d)
	print("%s -> %s: %s" % [args[0], args[1], error_string(err)])
	quit(0 if err == OK else 1)


func _a(v: Vector3) -> Array:
	return [snappedf(v.x, 0.0001), snappedf(v.y, 0.0001), snappedf(v.z, 0.0001)]
