class_name ScanMesh
extends RefCounted
## The LiDAR mesh of an FPV Scan capture (ios/README.md): reads its mesh.ply, a binary
## little-endian PLY, as a point cloud (only the vertices: positions, normals, colours).
## Faces are not needed by the refinement and are not read.
##
## Data only: the header is checked property by property, sizes and counts are limited,
## and anything unexpected is refused.

const MAX_VERTICES := 3_000_000
const MAX_HEADER := 4096
const TYPES := {"char": 1, "uchar": 1, "int8": 1, "uint8": 1, "short": 2, "ushort": 2, "int16": 2,
	"uint16": 2, "int": 4, "uint": 4, "int32": 4, "uint32": 4, "float": 4, "float32": 4, "double": 8,
	"float64": 8}

var positions := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()


func size() -> int:
	return positions.size()


## Parses PLY bytes. Returns "" or an error message.
func parse(bytes: PackedByteArray) -> String:
	var head_end := -1
	var limit := mini(bytes.size(), MAX_HEADER)
	var text := bytes.slice(0, limit).get_string_from_ascii()
	var at := text.find("end_header\n")
	if not text.begins_with("ply") or at < 0:
		return "mesh.ply is not a PLY file"
	head_end = at + "end_header\n".length()
	var lines := text.substr(0, at).split("\n", false)
	var count := 0
	var props := []  # [name, type] of the vertex element
	var element := ""
	var binary := false
	for raw in lines:
		var w := raw.strip_edges().split(" ", false)
		if w.is_empty():
			continue
		match w[0]:
			"format":
				binary = w.size() > 1 and w[1] == "binary_little_endian"
			"element":
				element = w[1] if w.size() > 1 else ""
				if element == "vertex" and w.size() > 2:
					count = int(w[2])
			"property":
				if element == "vertex":
					if w.size() < 3 or w[1] == "list" or not TYPES.has(w[1]):
						return "mesh.ply: unsupported vertex property"
					props.append([w[2], w[1]])
	if not binary:
		return "mesh.ply must be binary little endian"
	if count <= 0 or count > MAX_VERTICES:
		return "mesh.ply has %d vertices" % count
	var offs := {}
	var stride := 0
	for p in props:
		offs[p[0]] = [stride, p[1]]
		stride += TYPES[p[1]]
	for need in ["x", "y", "z"]:
		if not offs.has(need) or offs[need][1] != "float":
			return "mesh.ply: vertex %s must be a float" % need
	if bytes.size() < head_end + stride * count:
		return "mesh.ply is cut short"
	var has_n: bool = offs.has("nx") and offs.has("ny") and offs.has("nz") and offs.nx[1] == "float"
	var has_c: bool = offs.has("red") and offs.has("green") and offs.has("blue") and offs.red[1] == "uchar"
	positions.resize(count)
	normals.resize(count)
	colors.resize(count)
	var ox: int = offs.x[0]
	var oy: int = offs.y[0]
	var oz: int = offs.z[0]
	var onx: int = offs.nx[0] if has_n else 0
	var ony: int = offs.ny[0] if has_n else 0
	var onz: int = offs.nz[0] if has_n else 0
	var orr: int = offs.red[0] if has_c else 0
	var og: int = offs.green[0] if has_c else 0
	var ob: int = offs.blue[0] if has_c else 0
	var grey := Color(0.6, 0.6, 0.6)
	var i := 0
	var base := head_end
	while i < count:
		positions[i] = Vector3(bytes.decode_float(base + ox), bytes.decode_float(base + oy), bytes.decode_float(base + oz))
		if has_n:
			normals[i] = Vector3(bytes.decode_float(base + onx), bytes.decode_float(base + ony), bytes.decode_float(base + onz))
		if has_c:
			colors[i] = Color8(bytes[base + orr], bytes[base + og], bytes[base + ob])
		else:
			colors[i] = grey
		base += stride
		i += 1
	if not has_n:
		normals.fill(Vector3.ZERO)
	return ""


## Height of the floor in the scan's own frame (y up): the lowest level surface that holds
## a big share of all upward-facing points. NAN when there are too few. RoomPlan's own
## floor can be off by a hand's width, and every height in the map hangs on this one.
func floor_level() -> float:
	var bins := {}
	var peak := 0
	for i in positions.size():
		if normals[i].y > 0.9:
			var b := int(floor(positions[i].y / 0.02))
			var n: int = bins.get(b, 0) + 1
			bins[b] = n
			peak = maxi(peak, n)
	if peak < 50:
		return NAN
	var keys := bins.keys()
	keys.sort()
	for b in keys:
		if bins[b] + bins.get(b + 1, 0) >= peak * 0.25:
			# The mean height of the points in this bin and the next.
			var s := 0.0
			var c := 0
			for i in positions.size():
				var y := positions[i].y
				if normals[i].y > 0.9 and y >= b * 0.02 and y < (b + 2) * 0.02:
					s += y
					c += 1
			return s / c if c > 0 else b * 0.02
	return NAN


## Writes a point cloud as a PLY like the app's (vertices only, no faces). For tests.
static func write_ply(path: String, pos: PackedVector3Array, nrm: PackedVector3Array, col: PackedColorArray) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(to_ply(pos, nrm, col))
	f.close()
	return OK


static func to_ply(pos: PackedVector3Array, nrm: PackedVector3Array, col: PackedColorArray) -> PackedByteArray:
	var head := "ply\nformat binary_little_endian 1.0\nelement vertex %d\n" % pos.size()
	for p in ["x", "y", "z", "nx", "ny", "nz"]:
		head += "property float %s\n" % p
	head += "property uchar red\nproperty uchar green\nproperty uchar blue\n"
	head += "element face 0\nproperty list uchar uint vertex_indices\nproperty uchar classification\nend_header\n"
	var out := head.to_ascii_buffer()
	var body := PackedByteArray()
	body.resize(pos.size() * 27)
	for i in pos.size():
		var b := i * 27
		body.encode_float(b, pos[i].x)
		body.encode_float(b + 4, pos[i].y)
		body.encode_float(b + 8, pos[i].z)
		body.encode_float(b + 12, nrm[i].x)
		body.encode_float(b + 16, nrm[i].y)
		body.encode_float(b + 20, nrm[i].z)
		body[b + 24] = col[i].r8
		body[b + 25] = col[i].g8
		body[b + 26] = col[i].b8
	out.append_array(body)
	return out
