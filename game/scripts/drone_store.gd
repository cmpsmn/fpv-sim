class_name DroneStore
extends RefCounted
## The drones the pilot can fly: the built-in presets (read only) and their own, saved as
## user://drones/<folder>/drone.json plus betaflight.txt, the same layout as the repository's
## drones/ folder. Entries are {key, name, folder, json, cli, builtin}; keys are
## "builtin:<folder>" or "user:<folder>".

const DIR := "user://drones"


static func list() -> Array:
	var out := []
	for p in FpvDroneLab.presets():
		out.append({"key": "builtin:" + p.folder, "name": p.name, "folder": p.folder,
			"json": p.json, "cli": p.cli, "builtin": true})
	var dir := DirAccess.open(DIR)
	if dir == null:
		return out
	var folders := dir.get_directories()
	folders.sort()
	for f in folders:
		var json := FileAccess.get_file_as_string(DIR.path_join(f).path_join("drone.json"))
		if json.is_empty():
			continue
		var cli := FileAccess.get_file_as_string(DIR.path_join(f).path_join("betaflight.txt"))
		var data = JSON.parse_string(json)
		var name: String = data.get("name", f) if data is Dictionary else f
		out.append({"key": "user:" + f, "name": name, "folder": f, "json": json, "cli": cli, "builtin": false})
	return out


static func find(key: String) -> Dictionary:
	for e in list():
		if e.key == key:
			return e
	return {}


## Saves a drone under the folder its name gives. Returns its key, or "" on failure.
static func save(json: String, cli: String) -> String:
	var data = JSON.parse_string(json)
	if not data is Dictionary:
		return ""
	var folder := FpvDroneLab.folder_name(data.get("name", "drone"))
	var path := DIR.path_join(folder)
	if DirAccess.make_dir_recursive_absolute(path) != OK:
		return ""
	var f := FileAccess.open(path.path_join("drone.json"), FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(json if json.ends_with("\n") else json + "\n")
	f.close()
	f = FileAccess.open(path.path_join("betaflight.txt"), FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(cli)
	f.close()
	return "user:" + folder


static func remove(key: String) -> void:
	if not key.begins_with("user:"):
		return
	var path := DIR.path_join(key.substr(5))
	for file in ["drone.json", "betaflight.txt"]:
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)
