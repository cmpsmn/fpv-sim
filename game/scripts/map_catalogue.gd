class_name MapCatalogue
extends RefCounted
## The furniture and props a .fpvmap can place (and the floor plan editor offers). Each id
## stands for one Furniture piece (or a simple prop) with a few size settings, so a saved
## map holds only ids, positions, headings and numbers, never code or meshes.
##
## ITEMS: id -> {title, group, params: {name: [default, min, max]}, turn: can be turned,
## hidden: not offered in the editor's list}.
## A param whose default is a String is a material choice from `choices`.
## Saved maps refer to these ids: rename or drop one only with a converter for old maps.

const GROUPS := ["Living", "Dining and kitchen", "Bedroom", "Bathroom", "Office", "Lights",
	"Garden", "Race", "Blocks"]

const ITEMS := {
	# Living
	"sofa": {"title": "Sofa", "group": "Living", "params": {"width": [2.2, 1.2, 3.6]}},
	"armchair": {"title": "Armchair", "group": "Living", "params": {}},
	"coffee_table": {"title": "Coffee table", "group": "Living",
		"params": {"width": [1.1, 0.5, 2.0], "depth": [0.55, 0.4, 1.2]}},
	"tv_unit": {"title": "TV and sideboard", "group": "Living",
		"params": {"width": [1.8, 0.8, 3.0], "tv": [1.45, 0.6, 2.2]}},
	"bookshelf": {"title": "Bookshelf", "group": "Living",
		"params": {"width": [1.0, 0.4, 3.0], "height": [1.9, 0.6, 2.6]}},
	"rug": {"title": "Rug", "group": "Living", "params": {"width": [2.4, 0.6, 6.0], "depth": [1.7, 0.6, 6.0]}},
	"picture": {"title": "Picture (on a wall)", "group": "Living",
		"params": {"width": [0.9, 0.2, 3.0], "height": [0.7, 0.2, 2.0], "y": [1.5, 0.5, 3.0]}},
	"plant": {"title": "Plant", "group": "Living", "params": {"size": [1.0, 0.4, 1.8]}, "turn": false},
	"piano": {"title": "Grand piano", "group": "Living", "params": {}},
	# Dining and kitchen
	"dining": {"title": "Dining table and chairs", "group": "Dining and kitchen",
		"params": {"length": [1.4, 0.8, 3.0], "width": [0.8, 0.6, 1.4]}},
	"kitchen_run": {"title": "Kitchen counter", "group": "Dining and kitchen",
		"params": {"length": [2.4, 0.6, 6.0], "upper": [1.0, 0.0, 1.0]}},
	"fridge": {"title": "Fridge", "group": "Dining and kitchen", "params": {}},
	"table": {"title": "Table", "group": "Dining and kitchen",
		"params": {"width": [1.2, 0.4, 4.0], "depth": [0.8, 0.3, 2.0], "height": [0.75, 0.3, 1.2]}},
	"chair": {"title": "Chair", "group": "Dining and kitchen", "params": {}},
	"island": {"title": "Kitchen island", "group": "Dining and kitchen",
		"params": {"length": [2.0, 1.0, 3.5], "stools": [3.0, 0.0, 5.0]}},
	# Bedroom
	"bed": {"title": "Bed", "group": "Bedroom", "params": {"width": [1.8, 0.9, 2.2], "length": [2.1, 1.9, 2.3],
		"bedside": [1.0, 0.0, 1.0]}},
	"wardrobe": {"title": "Wardrobe", "group": "Bedroom",
		"params": {"width": [2.0, 0.6, 4.0], "height": [2.3, 1.6, 2.6]}},
	# Bathroom
	"bathtub": {"title": "Bathtub", "group": "Bathroom", "params": {}},
	"shower": {"title": "Shower", "group": "Bathroom", "params": {"width": [1.0, 0.8, 1.6]}},
	"toilet": {"title": "Toilet", "group": "Bathroom", "params": {}},
	"vanity": {"title": "Wash basin", "group": "Bathroom", "params": {"width": [1.2, 0.6, 2.0]}},
	# Office
	"desk": {"title": "Desk and chair", "group": "Office", "params": {"width": [1.6, 1.0, 2.4]}},
	# Lights
	"floor_lamp": {"title": "Floor lamp", "group": "Lights", "params": {}, "turn": false},
	"pendant": {"title": "Pendant lamp", "group": "Lights", "params": {"y": [1.9, 1.2, 4.0]}, "turn": false},
	"chandelier": {"title": "Chandelier", "group": "Lights",
		"params": {"y": [2.4, 1.6, 6.0], "size": [1.0, 0.5, 2.0]}, "turn": false},
	"street_lamp": {"title": "Street lamp", "group": "Lights", "params": {"height": [4.2, 2.5, 6.0]}, "turn": false},
	# Garden
	"tree": {"title": "Tree", "group": "Garden",
		"params": {"height": [8.0, 3.0, 20.0], "crown": [4.0, 1.5, 10.0], "low": [2.5, 1.0, 6.0]}, "turn": false},
	"cypress": {"title": "Cypress", "group": "Garden", "params": {"height": [6.0, 2.0, 12.0]}, "turn": false},
	"bush": {"title": "Bush", "group": "Garden", "params": {"radius": [0.6, 0.3, 1.5]}, "turn": false},
	"hedge": {"title": "Hedge", "group": "Garden",
		"params": {"length": [4.0, 0.5, 30.0], "height": [1.6, 0.4, 3.0], "thick": [0.9, 0.3, 2.0]}},
	"bench": {"title": "Bench", "group": "Garden", "params": {}},
	"lounger": {"title": "Sun lounger", "group": "Garden", "params": {}},
	"umbrella": {"title": "Parasol", "group": "Garden", "params": {}, "turn": false},
	"car": {"title": "Car", "group": "Garden", "params": {}},
	"topiary": {"title": "Topiary", "group": "Garden", "params": {"height": [1.6, 0.6, 3.0]}, "turn": false},
	"statue": {"title": "Statue", "group": "Garden", "params": {}, "turn": false},
	"column": {"title": "Column", "group": "Garden", "params": {"height": [3.0, 1.0, 8.0], "radius": [0.35, 0.1, 0.8]}, "turn": false},
	# Race
	"gate": {"title": "Race gate (timed)", "group": "Race",
		"params": {"width": [1.5, 0.6, 4.0], "height": [1.5, 0.6, 4.0], "bottom": [0.4, 0.0, 5.0]}},
	"flag": {"title": "Flag", "group": "Race", "params": {}},
	# Blocks: plain shapes in any material.
	"block": {"title": "Box", "group": "Blocks",
		"params": {"width": [1.0, 0.05, 30.0], "depth": [1.0, 0.05, 30.0], "height": [1.0, 0.02, 15.0],
			"material": ["concrete", "", ""]}},
	"pillar": {"title": "Round pillar", "group": "Blocks",
		"params": {"radius": [0.3, 0.02, 3.0], "height": [2.5, 0.1, 15.0], "material": ["concrete", "", ""]},
		"turn": false},
	# A piece fitted to a room scan: its own parts (ScanParts); never offered in the editor's list.
	"scanned": {"title": "Scanned piece", "group": "", "hidden": true, "params": {}},
	# A clean piece standing for something scanned (ScanPieces): kind, size and colour.
	"fitted": {"title": "Scanned furniture", "group": "", "hidden": true, "params": {}},
	"platform": {"title": "Platform (raised floor)", "group": "Blocks",
		"params": {"width": [2.0, 0.2, 30.0], "depth": [2.0, 0.2, 30.0], "height": [0.4, 0.05, 6.0],
			"material": ["deck", "", ""]}},
}

## Materials a block or a wall may use (DetailKit palette keys), in the order the editor
## lists them.
const SURFACES := ["wall", "wall_accent", "wall_green", "wall_blue", "wall_red", "wall_cream", "panel",
	"plaster", "concrete", "limestone", "stone", "facade_cream", "facade_ochre", "facade_grey",
	"facade_rose", "floor", "deck", "tile", "tile_floor", "marble", "marble_dark", "checker", "paving",
	"cobble", "asphalt", "grass", "gravel", "hedge", "oak", "walnut", "lacquer", "lacquer_dark",
	"black", "steel", "metal", "glass", "paint_white", "paint_red", "paint_blue"]


static func has(id: String) -> bool:
	return ITEMS.has(id)


static func title(id: String) -> String:
	return ITEMS[id].title if ITEMS.has(id) else id


static func can_turn(id: String) -> bool:
	return ITEMS.get(id, {}).get("turn", true)


## The item's settings with defaults filled in and every number clamped to its range;
## unknown settings are dropped.
static func clean_params(id: String, params) -> Dictionary:
	if id == "scanned":
		return ScanParts.clean(params)
	if id == "fitted":
		return ScanPieces.clean(params)
	var out := {}
	var spec: Dictionary = ITEMS.get(id, {}).get("params", {})
	var given: Dictionary = params if params is Dictionary else {}
	for name in spec:
		var s: Array = spec[name]
		var v = given.get(name, s[0])
		if s[0] is String:
			out[name] = v if v is String and (v in SURFACES) else s[0]
		elif v is float or v is int:
			out[name] = clampf(float(v), s[1], s[2])
		else:
			out[name] = float(s[0])
	return out


## Builds one item through the kit. `pos` is its floor point, `yaw` its heading in degrees
## (0: it faces +z). `ceiling`: the room's ceiling height (hanging lamps). Timed gates are
## appended to `gates` as [Transform3D, width, height].
static func build(k: DetailKit, id: String, pos: Vector3, yaw: float, params: Dictionary,
		ceiling := 2.6, gates = null) -> void:
	var p := clean_params(id, params)
	match id:
		"scanned": ScanParts.build(k, pos, yaw, p)
		"fitted": ScanPieces.build(k, pos, yaw, p)
		"sofa": Furniture.sofa(k, pos, yaw, p.width)
		"armchair": Furniture.armchair(k, pos, yaw)
		"coffee_table": Furniture.coffee_table(k, pos, yaw, p.width, p.depth)
		"tv_unit": Furniture.tv_unit(k, pos, yaw, p.width, p.tv)
		"bookshelf": Furniture.bookshelf(k, pos, yaw, p.width, p.height)
		"rug": Furniture.rug(k, pos, yaw, Vector2(p.width, p.depth))
		"picture": Furniture.picture(k, pos + Vector3(0, p.y, 0), yaw, p.width, p.height)
		"plant": Furniture.plant(k, pos, p.size)
		"piano": Furniture.piano(k, pos, yaw)
		"dining": Furniture.dining(k, pos, yaw, p.length, p.width)
		"kitchen_run": Furniture.kitchen_run(k, pos, yaw, p.length, p.upper >= 0.5)
		"fridge": Furniture.fridge(k, pos, yaw)
		"table":
			# A plain table: top and four legs, open underneath.
			k.place(pos, yaw)
			k.rbox(Vector3(p.width, 0.04, p.depth), Vector3(0, p.height - 0.02, 0), "oak", 0.015)
			for x in [-p.width / 2 + 0.05, p.width / 2 - 0.05]:
				for z in [-p.depth / 2 + 0.05, p.depth / 2 - 0.05]:
					k.cyl(0.025, 0.02, p.height - 0.04, Vector3(x, (p.height - 0.04) / 2, z), "oak")
			k.unplace()
		"chair":
			k.place(pos, yaw)
			Furniture._chair(k, Transform3D.IDENTITY)
			k.unplace()
		"island": Furniture.island(k, pos, yaw, p.length, int(p.stools))
		"bed": Furniture.bed(k, pos, yaw, p.width, p.length, "blanket", p.bedside >= 0.5)
		"wardrobe": Furniture.wardrobe(k, pos, yaw, p.width, p.height)
		"bathtub": Furniture.bathtub(k, pos, yaw)
		"shower": Furniture.shower(k, pos, yaw, p.width)
		"toilet": Furniture.toilet(k, pos, yaw)
		"vanity": Furniture.vanity(k, pos, yaw, p.width)
		"desk": Furniture.desk(k, pos, yaw, p.width)
		"floor_lamp": Furniture.floor_lamp(k, pos)
		"pendant": Furniture.pendant(k, pos, ceiling, minf(p.y, ceiling - 0.3))
		"chandelier": Furniture.chandelier(k, pos, ceiling, minf(p.y, ceiling - 0.3), p.size)
		"street_lamp": Furniture.street_lamp(k, pos, p.height)
		"tree": Furniture.tree(k, pos, p.height, p.crown, minf(p.low, p.height * 0.6))
		"cypress": Furniture.cypress(k, pos, p.height)
		"bush": Furniture.bush(k, pos, p.radius)
		"hedge":
			var along: Vector2 = Vector2(cos(deg_to_rad(yaw)), -sin(deg_to_rad(yaw))) * p.length / 2.0
			var c: Vector2 = Vector2(pos.x, pos.z)
			Furniture.hedge(k, c - along, c + along, p.height, p.thick)
		"bench": Furniture.bench(k, pos, yaw)
		"lounger": Furniture.lounger(k, pos, yaw)
		"umbrella": Furniture.umbrella(k, pos)
		"car": Furniture.car(k, pos, yaw)
		"topiary": Furniture.topiary(k, pos, p.height)
		"statue": Furniture.statue(k, pos)
		"column": Furniture.column(k, pos, p.height, p.radius)
		"gate": _gate(k, pos, yaw, p.width, p.height, p.bottom, gates)
		"flag":
			k.place(pos, yaw)
			k.cyl(0.03, 0.03, 2.8, Vector3(0, 1.4, 0), "metal")
			k.rbox(Vector3(0.5, 1.6, 0.03), Vector3(0.25, 1.9, 0), "paint_red", 0.01)
			k.unplace()
		"block":
			k.place(pos, yaw)
			k.box(Vector3(p.width, p.height, p.depth), Vector3(0, p.height / 2, 0), p.material)
			k.unplace()
		"platform":
			k.place(pos, yaw)
			k.box(Vector3(p.width, p.height, p.depth), Vector3(0, p.height / 2, 0), p.material)
			k.unplace()
		"pillar":
			k.place(pos)
			k.cyl(p.radius, p.radius, p.height, Vector3(0, p.height / 2, 0), p.material)
			k.unplace()


## A square race gate, opening width x height, its bottom `bottom` above the floor; flown
## along its -z. Same frame as the built-in race track's gates.
static func _gate(k: DetailKit, pos: Vector3, yaw: float, w: float, h: float, y: float, gates) -> void:
	var t := 0.1
	k.place(pos, yaw)
	k.box(Vector3(t, h + y + t, t), Vector3(-(w + t) / 2, (h + y + t) / 2, 0), "paint_red")
	k.box(Vector3(t, h + y + t, t), Vector3((w + t) / 2, (h + y + t) / 2, 0), "paint_red")
	k.box(Vector3(w + 2 * t, t, t), Vector3(0, y + h + t / 2, 0), "paint_red")
	if y > 0.05:
		k.box(Vector3(w + 2 * t, t, t), Vector3(0, y - t / 2, 0), "paint_red")
	if gates is Array:
		gates.append([k.frame * Transform3D(Basis.IDENTITY, Vector3(0, y + h / 2, 0)), w, h])
	k.unplace()


## Top-down outline of an item for the editor: [[centre (x, z), half size (x, z), yaw deg,
## round]] per collision shape, in the item's own frame (yaw 0 at the origin). Items with no
## collision (rugs, pictures) get their size from their settings.
static func outline(id: String, params: Dictionary) -> Array:
	var p := clean_params(id, params)
	var k := DetailKit.new()
	build(k, id, Vector3.ZERO, 0.0, p, 2.6, [])
	var out := []
	for b in k.boxes:
		var xf: Transform3D = b[1]
		var size: Vector3 = b[0]
		var fwd := xf.basis.x
		out.append([Vector2(xf.origin.x, xf.origin.z), Vector2(size.x, size.z) / 2.0,
			rad_to_deg(atan2(-fwd.z, fwd.x)), b[4] in [1, 2] if b.size() > 4 else false])
	if out.is_empty():
		match id:
			"rug": out.append([Vector2.ZERO, Vector2(p.width, p.depth) / 2.0, 0.0, false])
			"picture": out.append([Vector2(0, 0.02), Vector2(p.width / 2.0, 0.03), 0.0, false])
			"pendant", "chandelier": out.append([Vector2.ZERO, Vector2(0.25, 0.25) * p.get("size", 1.0), 0.0, true])
			_: out.append([Vector2.ZERO, Vector2(0.2, 0.2), 0.0, true])
	return out
