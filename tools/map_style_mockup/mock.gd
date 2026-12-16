extends Node3D
## Map style mockup: the living room in three looks, rendered to PNG.
## STYLE=current|toon|real  VIEW=0..2  SHOT=/path.png

var style := "toon"
var view := 0
var mats := {}
var tex := {}
var meshes := {}
var rng := RandomNumberGenerator.new()

const VIEWS := [
	# position, look-at, roll (deg)
	[Vector3(1.9, 1.15, -1.5), Vector3(-0.6, 0.55, 1.3), -8.0],
	[Vector3(-2.3, 1.25, 1.9), Vector3(1.2, 0.75, -1.6), 12.0],
	[Vector3(0.6, 0.95, 0.2), Vector3(-1.9, 0.75, -1.3), -18.0],
]


func _ready() -> void:
	style = OS.get_environment("STYLE") if OS.get_environment("STYLE") != "" else "toon"
	view = int(OS.get_environment("VIEW")) if OS.get_environment("VIEW") != "" else 0
	rng.seed = 7
	if style == "current":
		World.build(self, World.get_map("living_room"))
	else:
		await _make_textures()
		_build_room()
		_build_furniture()
		_build_lights()
		_build_env()
	var cam := Camera3D.new()
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	cam.fov = 120.0
	cam.near = 0.02
	add_child(cam)
	var v: Array = VIEWS[view]
	cam.position = v[0]
	cam.look_at(v[1], Vector3.UP)
	cam.rotate_object_local(Vector3.FORWARD, deg_to_rad(v[2]))
	cam.current = true
	if style == "toon":
		_add_outline(cam)
	var frames := 90 if style == "real" else 12
	for i in frames:
		await get_tree().process_frame
	var info := "draw_calls=%d primitives=%d objects=%d" % [
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)]
	print("STATS ", style, " view ", view, " ", info)
	var img := get_viewport().get_texture().get_image()
	img.save_png(OS.get_environment("SHOT") if OS.get_environment("SHOT") != "" else "/tmp/shot.png")
	get_tree().quit()


# ---------------------------------------------------------------- textures

func _noise(size: int, freq: float, seed_: int, octaves := 4) -> Image:
	var n := FastNoiseLite.new()
	n.seed = seed_
	n.frequency = freq
	n.fractal_octaves = octaves
	var nt := NoiseTexture2D.new()
	nt.width = size
	nt.height = size
	nt.seamless = true
	nt.noise = n
	await nt.changed
	return nt.get_image()


func _make_textures() -> void:
	var g := await _noise(512, 0.01, 3)       # grain base
	var f := await _noise(512, 0.08, 5, 2)    # fine
	var b := await _noise(256, 0.006, 9, 3)   # big blotches
	if style == "real":
		tex.planks = _planks(g, f, false)
		tex.grain = _grain(g, f, false)
		tex.plaster = _gray(b, f, 0.04, 0.02)
		tex.fabric = _fabric(f, 0.12)
		tex.wool = _gray(f, f, 0.0, 0.25)
		tex.leaf = _gray(b, f, 0.08, 0.06)
	else:
		tex.planks = _planks(g, f, true)
		tex.grain = _grain(g, f, true)
		tex.plaster = _gray(b, b, 0.05, 0.0)
		tex.rug = _rug_stripes()


func _planks(g: Image, f: Image, toon: bool) -> Dictionary:
	var size := 1024
	var rows := 8
	var rh := size / rows
	var alb := Image.create(size, size, true, Image.FORMAT_RGB8)
	var h := Image.create(size, size, false, Image.FORMAT_RGB8)
	var rough := Image.create(size, size, true, Image.FORMAT_RGB8)
	var light := Color(0.72, 0.52, 0.33) if not toon else Color(0.86, 0.6, 0.36)
	var dark := Color(0.52, 0.34, 0.2) if not toon else Color(0.74, 0.47, 0.27)
	var seams := []
	var tints := []
	for r in rows:
		seams.append(rng.randi_range(0, size - 1))
		tints.append([rng.randf(), rng.randf()])
	for y in size:
		var r := y / rh
		var yy := y % rh
		for x in size:
			var second := 1 if x > seams[r] else 0
			var t: float = tints[r][second]
			var base := light.lerp(dark, t * 0.8)
			var gv := g.get_pixel(x % 512, (y * 6 + r * 37) % 512).r
			var fv := f.get_pixel(x % 512, (y * 3) % 512).r
			var c: Color
			var edge: bool = yy < 2 or abs(x - seams[r]) < 2
			if toon:
				var stroke := 1.0 if gv > 0.62 else 0.0
				c = base.darkened(0.12 * stroke)
				if edge:
					c = base.darkened(0.45)
			else:
				var grain := 0.5 + 0.5 * sin(gv * 60.0)
				c = base * (0.78 + 0.22 * grain) * (0.92 + 0.16 * fv)
				c.a = 1.0
				if edge:
					c = c.darkened(0.55)
			alb.set_pixel(x, y, c)
			var hv := 0.0 if edge else 0.5 + 0.06 * gv
			h.set_pixel(x, y, Color(hv, hv, hv))
			var rv := 0.35 + 0.25 * fv + (0.3 if edge else 0.0)
			rough.set_pixel(x, y, Color(rv, rv, rv))
	alb.generate_mipmaps()
	rough.generate_mipmaps()
	h.bump_map_to_normal_map(6.0)
	h.generate_mipmaps()
	return {"albedo": ImageTexture.create_from_image(alb), "normal": ImageTexture.create_from_image(h),
		"rough": ImageTexture.create_from_image(rough)}


func _grain(g: Image, f: Image, toon: bool) -> Dictionary:
	var size := 512
	var alb := Image.create(size, size, true, Image.FORMAT_RGB8)
	var h := Image.create(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var gv := g.get_pixel(x, (y * 8) % 512).r
			var v: float
			if toon:
				v = 0.88 if gv > 0.6 else 1.0
			else:
				v = 0.8 + 0.2 * (0.5 + 0.5 * sin(gv * 50.0)) * (0.9 + 0.1 * f.get_pixel(x, y).r)
			alb.set_pixel(x, y, Color(v, v, v))
			h.set_pixel(x, y, Color(v, v, v))
	alb.generate_mipmaps()
	h.bump_map_to_normal_map(1.5)
	h.generate_mipmaps()
	return {"albedo": ImageTexture.create_from_image(alb), "normal": ImageTexture.create_from_image(h)}


func _gray(lo: Image, hi: Image, lo_amp: float, hi_amp: float) -> Dictionary:
	var size := lo.get_width()
	var alb := Image.create(size, size, true, Image.FORMAT_RGB8)
	var h := Image.create(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var a := 1.0 - lo_amp * lo.get_pixel(x, y).r - hi_amp * hi.get_pixel(x % hi.get_width(), y % hi.get_height()).r
			alb.set_pixel(x, y, Color(a, a, a))
			var hv := hi.get_pixel(x % hi.get_width(), y % hi.get_height()).r
			h.set_pixel(x, y, Color(hv, hv, hv))
	alb.generate_mipmaps()
	h.bump_map_to_normal_map(2.0)
	h.generate_mipmaps()
	return {"albedo": ImageTexture.create_from_image(alb), "normal": ImageTexture.create_from_image(h)}


func _fabric(f: Image, amp: float) -> Dictionary:
	var size := 256
	var alb := Image.create(size, size, true, Image.FORMAT_RGB8)
	var h := Image.create(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var weave := 0.5 + 0.25 * sin(x * PI / 2.0) * sin(y * PI / 2.0)
			var n := f.get_pixel(x, y).r
			var a := 1.0 - amp * n
			alb.set_pixel(x, y, Color(a, a, a))
			var hv := weave * 0.6 + n * 0.4
			h.set_pixel(x, y, Color(hv, hv, hv))
	alb.generate_mipmaps()
	h.bump_map_to_normal_map(3.0)
	h.generate_mipmaps()
	return {"albedo": ImageTexture.create_from_image(alb), "normal": ImageTexture.create_from_image(h)}


func _rug_stripes() -> Dictionary:
	var size := 256
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	var cols := [Color(0.93, 0.84, 0.66), Color(0.86, 0.42, 0.3), Color(0.93, 0.84, 0.66), Color(0.25, 0.5, 0.55)]
	for y in size:
		for x in size:
			var band := int(floor(x / 32.0)) % 4
			var zig := int(floor((x + abs((y % 32) - 16)) / 16.0)) % 2
			img.set_pixel(x, y, (cols[band] as Color).darkened(0.08 * zig))
	img.generate_mipmaps()
	return {"albedo": ImageTexture.create_from_image(img)}


# ---------------------------------------------------------------- materials

## [toon colour, real colour, texture key, metres per tile, roughness, emission]
const PALETTE := {
	"floor": [Color.WHITE, Color.WHITE, "planks", 1.28, 0.5, 0.0],
	"wall": [Color(0.96, 0.9, 0.8), Color(0.88, 0.86, 0.82), "plaster", 2.5, 0.95, 0.0],
	"wall_accent": [Color(0.55, 0.72, 0.7), Color(0.45, 0.52, 0.5), "plaster", 2.5, 0.95, 0.0],
	"ceiling": [Color(0.98, 0.96, 0.92), Color(0.93, 0.93, 0.92), "none", 3.0, 0.95, 0.0],
	"trim": [Color(1.0, 0.99, 0.96), Color(0.94, 0.94, 0.92), "", 1.0, 0.4, 0.0],
	"sofa": [Color(0.36, 0.52, 0.72), Color(0.42, 0.44, 0.46), "fabric", 0.08, 1.0, 0.0],
	"pillow": [Color(0.97, 0.66, 0.32), Color(0.62, 0.28, 0.3), "fabric", 0.08, 1.0, 0.0],
	"pillow2": [Color(0.95, 0.9, 0.78), Color(0.85, 0.8, 0.72), "fabric", 0.08, 1.0, 0.0],
	"oak": [Color(0.9, 0.68, 0.45), Color(0.72, 0.54, 0.36), "grain", 0.6, 0.55, 0.0],
	"walnut": [Color(0.6, 0.4, 0.27), Color(0.36, 0.24, 0.16), "grain", 0.6, 0.5, 0.0],
	"black": [Color(0.18, 0.18, 0.2), Color(0.05, 0.05, 0.055), "", 1.0, 0.45, 0.0],
	"metal": [Color(0.25, 0.25, 0.28), Color(0.6, 0.6, 0.62), "", 1.0, 0.3, 0.0],
	"screen": [Color(0.12, 0.16, 0.24), Color(0.015, 0.018, 0.025), "", 1.0, 0.08, 0.0],
	"shade": [Color(1.0, 0.93, 0.78), Color(0.95, 0.9, 0.8), "fabric", 0.08, 1.0, 0.8],
	"shade_metal": [Color(0.95, 0.78, 0.35), Color(0.2, 0.35, 0.32), "", 1.0, 0.4, 0.0],
	"bulb": [Color(1.0, 0.95, 0.8), Color(1.0, 0.9, 0.7), "", 1.0, 0.5, 6.0],
	"pot": [Color(0.9, 0.5, 0.36), Color(0.68, 0.38, 0.28), "plaster", 0.3, 0.9, 0.0],
	"soil": [Color(0.3, 0.22, 0.17), Color(0.18, 0.13, 0.1), "", 1.0, 1.0, 0.0],
	"leaf": [Color(0.36, 0.7, 0.4), Color(0.18, 0.36, 0.16), "leaf", 0.3, 0.7, 0.0],
	"leaf2": [Color(0.27, 0.58, 0.35), Color(0.13, 0.28, 0.12), "leaf", 0.3, 0.7, 0.0],
	"rug": [Color.WHITE, Color(0.78, 0.74, 0.66), "rug", 0.9, 1.0, 0.0],
	"rug_border": [Color(0.25, 0.5, 0.55), Color(0.35, 0.3, 0.26), "wool", 0.3, 1.0, 0.0],
	"ceramic": [Color(0.98, 0.97, 0.95), Color(0.92, 0.91, 0.88), "", 1.0, 0.2, 0.0],
	"curtain": [Color(0.98, 0.88, 0.62), Color(0.88, 0.85, 0.78), "fabric", 0.08, 1.0, 0.0],
	"glass": [Color(0.7, 0.85, 0.9), Color(0.8, 0.9, 0.95), "", 1.0, 0.05, 0.0],
	"sky": [Color(0.62, 0.84, 1.0), Color(0.75, 0.86, 1.0), "", 1.0, 1.0, 1.6],
	"tree": [Color(0.42, 0.72, 0.42), Color(0.3, 0.45, 0.28), "", 1.0, 1.0, 0.9],
	"art1": [Color(0.95, 0.45, 0.35), Color(0.75, 0.42, 0.3), "", 1.0, 0.9, 0.0],
	"art2": [Color(0.3, 0.55, 0.8), Color(0.25, 0.35, 0.45), "", 1.0, 0.9, 0.0],
	"art3": [Color(0.98, 0.82, 0.35), Color(0.85, 0.75, 0.55), "", 1.0, 0.9, 0.0],
	"fruit": [Color(0.98, 0.55, 0.15), Color(0.85, 0.45, 0.12), "", 1.0, 0.5, 0.0],
	"fruit2": [Color(0.85, 0.2, 0.2), Color(0.6, 0.1, 0.1), "", 1.0, 0.4, 0.0],
}
const BOOKS := [Color(0.85, 0.3, 0.3), Color(0.3, 0.5, 0.8), Color(0.95, 0.8, 0.35), Color(0.4, 0.7, 0.5),
	Color(0.9, 0.9, 0.85), Color(0.25, 0.25, 0.3), Color(0.7, 0.45, 0.7), Color(0.95, 0.55, 0.3)]


func _toon_shader(two_sided := false) -> Shader:
	var sk := "_toon_shader%s" % two_sided
	if mats.has(sk):
		return mats[sk]
	var s := Shader.new()
	s.code = ("render_mode cull_disabled;\n" if two_sided else "") + """
uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_tex = false;
uniform float tile = 1.0;
uniform float emission = 0.0;
varying vec3 wpos;
varying vec3 wnrm;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec3 c = albedo.rgb;
	if (use_tex) {
		vec3 w = pow(abs(wnrm), vec3(4.0));
		w /= (w.x + w.y + w.z);
		vec3 p = wpos / tile;
		vec3 t = texture(tex, p.zy).rgb * w.x + texture(tex, p.xz).rgb * w.y + texture(tex, p.xy).rgb * w.z;
		c *= t;
	}
	ALBEDO = c;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	EMISSION = c * emission;
}
void light() {
	float l = clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION;
	float band = smoothstep(0.02, 0.06, l) * 0.55 + smoothstep(0.35, 0.4, l) * 0.45;
	DIFFUSE_LIGHT += band * LIGHT_COLOR / PI;
	// soft rim so silhouettes pop
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	DIFFUSE_LIGHT += rim * 0.15 * LIGHT_COLOR / PI * smoothstep(0.0, 0.05, l);
}
"""
	s.code = "shader_type spatial;\n" + s.code
	mats[sk] = s
	return s


func mat(key: String, override_color = null) -> Material:
	var ck := key + (str(override_color) if override_color != null else "")
	if mats.has(ck):
		return mats[ck]
	var p: Array = PALETTE.get(key, [Color.MAGENTA, Color.MAGENTA, "", 1.0, 1.0, 0.0])
	var m: Material
	var col: Color = override_color if override_color != null else (p[0] if style == "toon" else p[1])
	var tk: String = p[2]
	if style == "toon":
		var sm := ShaderMaterial.new()
		sm.shader = _toon_shader(key.begins_with("shade"))
		sm.set_shader_parameter("albedo", col)
		sm.set_shader_parameter("emission", p[5] * 0.6)
		if tex.has(tk):
			sm.set_shader_parameter("use_tex", true)
			sm.set_shader_parameter("tex", tex[tk].albedo)
			sm.set_shader_parameter("tile", p[3])
		m = sm
	else:
		var s := StandardMaterial3D.new()
		s.albedo_color = col
		s.roughness = p[4]
		if tex.has(tk):
			s.albedo_texture = tex[tk].albedo
			if tex[tk].has("normal"):
				s.normal_enabled = true
				s.normal_texture = tex[tk].normal
				s.normal_scale = 0.2 if tk in ["plaster", "leaf"] else 1.0
			if tex[tk].has("rough"):
				s.roughness_texture = tex[tk].rough
				s.roughness = 1.0
			s.uv1_triplanar = true
			s.uv1_world_triplanar = true
			s.uv1_scale = Vector3.ONE / p[3]
			s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		if key == "metal":
			s.metallic = 0.9
		if p[5] > 0.0:
			s.emission_enabled = true
			s.emission = col
			s.emission_energy_multiplier = p[5]
		if key == "glass":
			s.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			s.albedo_color.a = 0.15
			s.metallic_specular = 1.0
		if key == "shade":
			s.cull_mode = BaseMaterial3D.CULL_DISABLED
		m = s
	mats[ck] = m
	return m


# ---------------------------------------------------------------- meshes

## A box with rounded edges and corners (radius r): realistic silhouettes for cheap.
func rbox_mesh(size: Vector3, r: float, seg := 3) -> ArrayMesh:
	var key := "%s|%f" % [size, r]
	if meshes.has(key):
		return meshes[key]
	var h := size / 2.0
	r = minf(r, minf(h.x, minf(h.y, h.z)) * 0.999)
	var e := h - Vector3(r, r, r)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var faces := [[Vector3.RIGHT, Vector3.UP, Vector3.BACK], [Vector3.LEFT, Vector3.UP, Vector3.BACK],
		[Vector3.UP, Vector3.RIGHT, Vector3.BACK], [Vector3.DOWN, Vector3.RIGHT, Vector3.BACK],
		[Vector3.BACK, Vector3.RIGHT, Vector3.UP], [Vector3.FORWARD, Vector3.RIGHT, Vector3.UP]]
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var hu := absf(h.dot(u))
		var hv := absf(h.dot(v))
		var eu := absf(e.dot(u))
		var ev := absf(e.dot(v))
		var us := _axis_samples(eu, r, seg)
		var vs := _axis_samples(ev, r, seg)
		var grid := []
		for a in us:
			var row := []
			for b in vs:
				var q: Vector3 = n * absf(h.dot(n)) + u * a + v * b
				var cl := q.clamp(-e, e)
				var d := (q - cl).normalized()
				row.append([cl + d * r, d])
			grid.append(row)
		for i in us.size() - 1:
			for j in vs.size() - 1:
				var quad := [grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1]]
				for tri in [[0, 1, 2], [0, 2, 3]]:
					var a0: Array = quad[tri[0]]
					var a1: Array = quad[tri[1]]
					var a2: Array = quad[tri[2]]
					var gn: Vector3 = (a1[0] - a0[0]).cross(a2[0] - a0[0])
					if gn.length_squared() < 1e-14:
						continue
					if gn.dot(n) > 0.0:  # Godot: clockwise = front
						var t := a1
						a1 = a2
						a2 = t
					for vv in [a0, a1, a2]:
						verts.append(vv[0])
						norms.append(vv[1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	meshes[key] = m
	return m


func _axis_samples(e: float, r: float, seg: int) -> Array:
	var out := []
	for i in seg:
		out.append(-e - r * tan(deg_to_rad(45.0 * (1.0 - float(i) / seg))))
	out.append(-e)
	out.append(e)
	for i in range(seg - 1, -1, -1):
		out.append(e + r * tan(deg_to_rad(45.0 * (1.0 - float(i) / seg))))
	return out


func _inst(mesh: Mesh, xf: Transform3D, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	mi.transform = xf
	add_child(mi)
	return mi


func rbox(size: Vector3, pos: Vector3, key: String, r := 0.02, rot := Vector3.ZERO, col = null) -> void:
	_inst(rbox_mesh(size, r), _xf(pos, rot), mat(key, col))


func box(size: Vector3, pos: Vector3, key: String, rot := Vector3.ZERO) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	return _inst(bm, _xf(pos, rot), mat(key))


func cyl(rt: float, rb: float, hgt: float, pos: Vector3, key: String, rot := Vector3.ZERO, caps := true) -> void:
	var c := CylinderMesh.new()
	c.top_radius = rt
	c.bottom_radius = rb
	c.height = hgt
	c.radial_segments = 32
	c.cap_top = caps
	c.cap_bottom = caps
	_inst(c, _xf(pos, rot), mat(key))


func ball(rad: float, pos: Vector3, key: String, scl := Vector3.ONE, rot := Vector3.ZERO) -> MeshInstance3D:
	var s := SphereMesh.new()
	s.radius = rad
	s.height = rad * 2
	s.radial_segments = 24
	s.rings = 12
	var xf := _xf(pos, rot)
	xf.basis = xf.basis.scaled_local(scl)
	return _inst(s, xf, mat(key))


func _xf(pos: Vector3, rot_deg: Vector3) -> Transform3D:
	var b := Basis.from_euler(rot_deg * (PI / 180.0))
	return Transform3D(b, pos)


# ---------------------------------------------------------------- the room

const RX := 3.0
const RZ := 2.5
const RY := 2.6


func _build_room() -> void:
	box(Vector3(6, 0.1, 5), Vector3(0, -0.05, 0), "floor")
	box(Vector3(6, 0.1, 5), Vector3(0, RY + 0.05, 0), "ceiling")
	box(Vector3(6, RY, 0.1), Vector3(0, RY / 2, RZ + 0.05), "wall")            # back (+z)
	box(Vector3(0.1, RY, 5), Vector3(-RX - 0.05, RY / 2, 0), "wall_accent")   # left
	# Front wall (-z) with a door opening at x -2.75..-1.95.
	box(Vector3(4.95, RY, 0.1), Vector3(0.525, RY / 2, -RZ - 0.05), "wall")
	box(Vector3(0.25, RY, 0.1), Vector3(-2.875, RY / 2, -RZ - 0.05), "wall")
	box(Vector3(0.8, 0.55, 0.1), Vector3(-2.35, RY - 0.275, -RZ - 0.05), "wall")
	rbox(Vector3(0.78, 2.03, 0.04), Vector3(-2.35, 1.025, -RZ + 0.0), "trim", 0.01)
	rbox(Vector3(0.04, 0.18, 0.06), Vector3(-2.05, 1.0, -RZ + 0.05), "metal", 0.01)
	for x in [-2.77, -1.93]:
		rbox(Vector3(0.06, 2.1, 0.03), Vector3(x, 1.05, -RZ + 0.015), "trim", 0.008)
	rbox(Vector3(0.9, 0.06, 0.03), Vector3(-2.35, 2.08, -RZ + 0.015), "trim", 0.008)
	# Right wall (+x) with a big window: opening z -0.7..1.1, y 0.8..2.15.
	var wz0 := -0.7
	var wz1 := 1.1
	var wy0 := 0.8
	var wy1 := 2.15
	box(Vector3(0.1, RY, wz0 + RZ), Vector3(RX + 0.05, RY / 2, (-RZ + wz0) / 2), "wall")
	box(Vector3(0.1, RY, RZ - wz1), Vector3(RX + 0.05, RY / 2, (RZ + wz1) / 2), "wall")
	box(Vector3(0.1, wy0, wz1 - wz0), Vector3(RX + 0.05, wy0 / 2, (wz0 + wz1) / 2), "wall")
	box(Vector3(0.1, RY - wy1, wz1 - wz0), Vector3(RX + 0.05, (RY + wy1) / 2, (wz0 + wz1) / 2), "wall")
	var wc := (wz0 + wz1) / 2
	rbox(Vector3(0.2, 0.04, wz1 - wz0 + 0.12), Vector3(RX - 0.06, wy0 - 0.01, wc), "trim", 0.01)  # sill
	for z in [wz0, wc, wz1]:
		rbox(Vector3(0.06, wy1 - wy0, 0.05), Vector3(RX + 0.03, (wy0 + wy1) / 2, z), "trim", 0.008)
	for y in [wy0, wy1]:
		rbox(Vector3(0.06, 0.05, wz1 - wz0), Vector3(RX + 0.03, y, wc), "trim", 0.008)
	# Outside: sky and a tree line.
	box(Vector3(0.1, 12, 30), Vector3(RX + 12, 2, 0), "sky").cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in 7:
		ball(1.4 + rng.randf() * 0.6, Vector3(RX + 10, -0.2 + rng.randf() * 0.6, -6 + i * 2.0), "tree").cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Curtains: soft folds either side of the window.
	for side in [[wz0 - 0.35, 1.0], [wz1 + 0.35, -1.0]]:
		for k in 5:
			rbox(Vector3(0.07, 2.3, 0.12), Vector3(RX - 0.12 - (k % 2) * 0.03, 1.2, side[0] + side[1] * (k - 2) * 0.09), "curtain", 0.035)
	cyl(0.012, 0.012, 2.6, Vector3(RX - 0.12, 2.42, wc), "metal", Vector3(90, 0, 0))
	# Skirting boards.
	rbox(Vector3(6, 0.08, 0.015), Vector3(0, 0.04, RZ - 0.008), "trim", 0.004)
	rbox(Vector3(0.015, 0.08, 5), Vector3(-RX + 0.008, 0.04, 0), "trim", 0.004)
	rbox(Vector3(4.5, 0.08, 0.015), Vector3(0.75, 0.04, -RZ + 0.008), "trim", 0.004)
	rbox(Vector3(0.015, 0.08, 5), Vector3(RX - 0.008, 0.04, 0), "trim", 0.004)
	# Wall art above the sofa and beside the door.
	rbox(Vector3(1.1, 0.7, 0.03), Vector3(0, 1.65, RZ - 0.02), "black", 0.005)
	rbox(Vector3(0.5, 0.62, 0.02), Vector3(-0.27, 1.65, RZ - 0.04), "art1", 0.003)
	rbox(Vector3(0.5, 0.62, 0.02), Vector3(0.27, 1.65, RZ - 0.04), "art2", 0.003)
	ball(0.14, Vector3(-0.27, 1.6, RZ - 0.05), "art3", Vector3(1, 1, 0.1))
	for i in 3:
		rbox(Vector3(0.03, 0.4, 0.32), Vector3(-RX + 0.02, 1.5 + (i % 2) * 0.15, -0.9 + i * 0.45), "black", 0.004)
		rbox(Vector3(0.02, 0.34, 0.26), Vector3(-RX + 0.035, 1.5 + (i % 2) * 0.15, -0.9 + i * 0.45), ["art3", "art1", "art2"][i], 0.003)
	# Ceiling light.
	cyl(0.18, 0.2, 0.05, Vector3(0, RY - 0.025, 0.5), "ceramic")


func _build_furniture() -> void:
	# --- Sofa against the back wall, facing the TV.
	var sz := 1.95
	rbox(Vector3(2.2, 0.24, 0.9), Vector3(0, 0.2, sz), "sofa", 0.05)
	rbox(Vector3(2.2, 0.5, 0.2), Vector3(0, 0.55, sz + 0.35), "sofa", 0.07)
	for x in [-1.06, 1.06]:
		rbox(Vector3(0.2, 0.62, 0.92), Vector3(x, 0.38, sz), "sofa", 0.08)
	for i in 3:
		var x := -0.64 + i * 0.64
		rbox(Vector3(0.63, 0.16, 0.7), Vector3(x, 0.39, sz - 0.07), "sofa", 0.06)
		rbox(Vector3(0.62, 0.44, 0.18), Vector3(x, 0.68, sz + 0.2), "sofa", 0.08, Vector3(-12, 0, 0))
	rbox(Vector3(0.42, 0.4, 0.13), Vector3(-0.72, 0.64, sz + 0.05), "pillow", 0.06, Vector3(-15, 12, 8))
	rbox(Vector3(0.38, 0.38, 0.12), Vector3(0.78, 0.63, sz + 0.06), "pillow2", 0.06, Vector3(-15, -10, -6))
	rbox(Vector3(0.38, 0.38, 0.12), Vector3(0.38, 0.62, sz + 0.1), "pillow", 0.06, Vector3(-18, 8, 4))
	for x in [-1.0, 1.0]:
		for z in [sz - 0.38, sz + 0.38]:
			cyl(0.018, 0.012, 0.08, Vector3(x, 0.04, z), "walnut")
	# --- Coffee table: rounded top, lower shelf, tapered legs, a few things on it.
	var ct := Vector3(0, 0, 0.75)
	rbox(Vector3(1.1, 0.04, 0.55), ct + Vector3(0, 0.42, 0), "oak", 0.018)
	rbox(Vector3(1.0, 0.025, 0.45), ct + Vector3(0, 0.12, 0), "oak", 0.01)
	for x in [-0.5, 0.5]:
		for z in [-0.22, 0.22]:
			cyl(0.02, 0.013, 0.4, ct + Vector3(x, 0.2, z), "oak")
	rbox(Vector3(0.26, 0.03, 0.2), ct + Vector3(-0.3, 0.455, 0.05), "art2", 0.004, Vector3(0, 8, 0))
	rbox(Vector3(0.24, 0.025, 0.18), ct + Vector3(-0.31, 0.482, 0.05), "art3", 0.004, Vector3(0, -5, 0))
	cyl(0.04, 0.035, 0.09, ct + Vector3(0.12, 0.485, -0.08), "ceramic")
	cyl(0.13, 0.07, 0.07, ct + Vector3(0.35, 0.475, 0.06), "ceramic")
	ball(0.04, ct + Vector3(0.33, 0.52, 0.05), "fruit")
	ball(0.038, ct + Vector3(0.39, 0.52, 0.09), "fruit2")
	# --- Rug.
	rbox(Vector3(2.7, 0.01, 1.9), Vector3(0, 0.005, 0.75), "rug_border", 0.004)
	rbox(Vector3(2.5, 0.012, 1.7), Vector3(0, 0.007, 0.75), "rug", 0.004)
	# --- TV and stand on the front wall.
	rbox(Vector3(1.8, 0.42, 0.4), Vector3(0, 0.3, -2.28), "walnut", 0.02)
	for x in [-0.6, 0.0, 0.6]:
		rbox(Vector3(0.56, 0.32, 0.01), Vector3(x, 0.3, -2.075), "oak", 0.004)
	for x in [-0.8, 0.8]:
		for z in [-2.42, -2.14]:
			cyl(0.015, 0.01, 0.09, Vector3(x, 0.045, z), "black")
	rbox(Vector3(1.45, 0.84, 0.035), Vector3(0, 1.08, -2.44), "black", 0.008)
	rbox(Vector3(1.41, 0.8, 0.01), Vector3(0, 1.08, -2.42), "screen", 0.002)
	rbox(Vector3(0.9, 0.06, 0.08), Vector3(0, 0.55, -2.3), "black", 0.025)
	ball(0.07, Vector3(0.65, 0.58, -2.3), "ceramic", Vector3(1, 1.4, 1))
	# --- Dining table and four chairs, front left.
	var dt := Vector3(-1.7, 0, -1.0)
	rbox(Vector3(1.4, 0.04, 0.8), dt + Vector3(0, 0.74, 0), "oak", 0.02)
	for x in [-0.6, 0.6]:
		for z in [-0.3, 0.3]:
			cyl(0.025, 0.017, 0.72, dt + Vector3(x, 0.36, z), "oak", Vector3(z * 12, 0, -x * 6))
	for c in [[Vector3(-0.35, 0, -0.62), 0.0], [Vector3(0.35, 0, -0.62), 0.0],
			[Vector3(-0.35, 0, 0.62), 180.0], [Vector3(0.35, 0, 0.62), 180.0]]:
		var cx := Transform3D(Basis(Vector3.UP, deg_to_rad(c[1])), dt + c[0])
		var seat := Vector3(0.44, 0.045, 0.42)
		_inst(rbox_mesh(seat, 0.02), cx * _xf(Vector3(0, 0.46, 0), Vector3.ZERO), mat("black"))
		_inst(rbox_mesh(Vector3(0.42, 0.3, 0.035), 0.015), cx * _xf(Vector3(0, 0.78, -0.2), Vector3(-10, 0, 0)), mat("black"))
		for lx in [-0.18, 0.18]:
			for lz in [-0.17, 0.17]:
				var cl := CylinderMesh.new()
				cl.top_radius = 0.013
				cl.bottom_radius = 0.01
				cl.height = 0.45
				_inst(cl, cx * _xf(Vector3(lx, 0.225, lz), Vector3(-lz * 25, 0, lx * 25)), mat("oak"))
		for bx in [-0.15, 0.15]:
			var bl := CylinderMesh.new()
			bl.top_radius = 0.01
			bl.bottom_radius = 0.01
			bl.height = 0.33
			_inst(bl, cx * _xf(Vector3(bx, 0.62, -0.19), Vector3(-8, 0, 0)), mat("oak"))
	# Table setting: vase with flowers, plates.
	cyl(0.05, 0.035, 0.22, dt + Vector3(0, 0.87, 0), "ceramic")
	for i in 5:
		var a := i * TAU / 5.0
		ball(0.04, dt + Vector3(cos(a) * 0.07, 1.02 + (i % 2) * 0.05, sin(a) * 0.07), ["fruit2", "art3", "pillow"][i % 3])
	for p in [Vector3(-0.35, 0, -0.25), Vector3(0.35, 0, 0.25)]:
		cyl(0.12, 0.1, 0.015, dt + p + Vector3(0, 0.768, 0), "ceramic")
	# --- Pendant lamp over the table.
	cyl(0.004, 0.004, 0.55, dt + Vector3(0, RY - 0.275, 0), "black")
	cyl(0.05, 0.24, 0.22, dt + Vector3(0, 1.94, 0), "shade_metal", Vector3.ZERO, false)
	ball(0.045, dt + Vector3(0, 1.87, 0), "bulb")
	# --- Bookshelf on the left wall.
	var bs := Vector3(-2.83, 0, 1.3)
	for z in [-0.5, 0.5]:
		rbox(Vector3(0.32, 1.9, 0.03), bs + Vector3(0, 0.95, z), "walnut", 0.008)
	rbox(Vector3(0.02, 1.9, 1.0), bs + Vector3(-0.15, 0.95, 0), "walnut", 0.004)
	for k in 6:
		var y := 0.05 + k * 0.36
		rbox(Vector3(0.32, 0.03, 1.0), bs + Vector3(0, y, 0), "walnut", 0.008)
		if k == 5:
			continue
		var z := -0.47
		while z < 0.45:
			var w := rng.randf_range(0.025, 0.05)
			var hh := rng.randf_range(0.22, 0.31)
			if rng.randf() < 0.12:
				z += 0.08
				continue
			var lean := 0.0
			if rng.randf() < 0.08:
				lean = 12.0
			rbox(Vector3(0.22, hh, w), bs + Vector3(0.02, y + 0.015 + hh / 2, z + w / 2), "art1", 0.004,
				Vector3(lean, 0, 0), BOOKS[rng.randi() % BOOKS.size()].darkened(0.0 if style == "toon" else 0.25))
			z += w + 0.003
	cyl(0.06, 0.045, 0.12, bs + Vector3(0, 1.97, 0.25), "pot")
	for i in 6:
		ball(0.05, bs + Vector3(rng.randf_range(-0.05, 0.05), 2.06 + rng.randf() * 0.05, 0.25 + rng.randf_range(-0.07, 0.07)), "leaf", Vector3(1, 0.5, 1.6), Vector3(0, rng.randf() * 180, 20))
	# --- Floor lamp, right of the sofa.
	var fl := Vector3(2.45, 0, 2.1)
	cyl(0.14, 0.15, 0.025, fl + Vector3(0, 0.0125, 0), "black")
	cyl(0.012, 0.012, 1.45, fl + Vector3(0, 0.74, 0), "black")
	cyl(0.17, 0.2, 0.28, fl + Vector3(0, 1.58, 0), "shade", Vector3.ZERO, false)
	ball(0.04, fl + Vector3(0, 1.52, 0), "bulb")
	# --- Side table with a small lamp, left of the sofa.
	var st := Vector3(-1.5, 0, 2.15)
	cyl(0.22, 0.22, 0.03, st + Vector3(0, 0.55, 0), "oak")
	cyl(0.025, 0.025, 0.54, st + Vector3(0, 0.27, 0), "black")
	cyl(0.15, 0.15, 0.02, st + Vector3(0, 0.01, 0), "black")
	ball(0.09, st + Vector3(0, 0.66, 0), "ceramic", Vector3(1, 1.1, 1))
	# --- Big plant in the corner by the window.
	var pl := Vector3(2.55, 0, -2.05)
	cyl(0.2, 0.15, 0.4, pl + Vector3(0, 0.2, 0), "pot")
	cyl(0.18, 0.18, 0.02, pl + Vector3(0, 0.39, 0), "soil")
	for i in 28:
		var a := rng.randf() * TAU
		var hgt := rng.randf_range(0.6, 1.5)
		var rad := rng.randf_range(0.05, 0.35)
		var p := pl + Vector3(cos(a) * rad, hgt, sin(a) * rad)
		cyl(0.006, 0.006, hgt - 0.4, pl + Vector3(cos(a) * rad * 0.5, 0.4 + (hgt - 0.4) / 2, sin(a) * rad * 0.5), "leaf2",
			Vector3(rad * 40 * sin(a), 0, -rad * 40 * cos(a)))
		ball(0.11, p, "leaf" if i % 2 == 0 else "leaf2", Vector3(1.0, 0.18, 0.6),
			Vector3(rng.randf_range(-35, 35), rad_to_deg(-a), rng.randf_range(-25, 25)))


func _build_lights() -> void:
	var sun := DirectionalLight3D.new()
	add_child(sun)
	sun.look_at_from_position(Vector3(10, 7, 2.5), Vector3(0, 0, 0.2), Vector3.UP)
	sun.light_color = Color(1.0, 0.92, 0.8)
	sun.light_energy = 2.2 if style == "real" else 1.4
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 15.0
	sun.light_angular_distance = 0.8 if style == "real" else 0.0
	var warm := Color(1.0, 0.78, 0.55)
	for l in [[Vector3(-1.7, 1.8, -1.0), 0.9, 3.5], [Vector3(2.45, 1.52, 2.1), 0.7, 3.5],
			[Vector3(0, RY - 0.15, 0.5), 0.35, 6.0]]:
		var o := OmniLight3D.new()
		o.position = l[0]
		o.light_color = warm
		o.light_energy = l[1] * (1.0 if style == "real" else 1.3)
		o.omni_range = l[2]
		o.shadow_enabled = true
		o.light_size = 0.15 if style == "real" else 0.0
		add_child(o)


func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.75, 0.86, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	if style == "toon":
		env.ambient_light_color = Color(0.85, 0.85, 0.95)
		env.ambient_light_energy = 0.55
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		env.ssao_enabled = true
		env.ssao_intensity = 1.2
		env.ssao_radius = 0.4
	else:
		env.ambient_light_color = Color(0.9, 0.92, 1.0)
		env.ambient_light_energy = 0.3
		env.tonemap_mode = Environment.TONE_MAPPER_AGX
		env.tonemap_exposure = 1.45
		env.ssao_enabled = true
		env.ssao_radius = 0.6
		env.ssao_intensity = 1.6
		env.ssil_enabled = true
		env.sdfgi_enabled = true
		env.sdfgi_use_occlusion = true
		env.sdfgi_min_cell_size = 0.05
		env.sdfgi_energy = 1.2
		env.glow_enabled = true
		env.glow_intensity = 0.4
		env.glow_bloom = 0.05
		var probe := ReflectionProbe.new()
		probe.size = Vector3(6, 2.6, 5)
		probe.position = Vector3(0, 1.3, 0)
		probe.box_projection = true
		probe.interior = true
		add_child(probe)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


## Screen-space ink outlines from depth and normal edges: one full-screen pass.
func _add_outline(cam: Camera3D) -> void:
	var s := Shader.new()
	s.code = """
shader_type spatial;
render_mode unshaded, depth_draw_never, depth_test_disabled, cull_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D nr_tex : hint_normal_roughness_texture, filter_nearest;
uniform vec3 ink : source_color = vec3(0.16, 0.11, 0.1);
void vertex() { POSITION = vec4(VERTEX.xy, 1.0, 1.0); }
float lin(vec2 uv, mat4 inv) {
	float d = texture(depth_tex, uv).r;
	vec4 v = inv * vec4(uv * 2.0 - 1.0, d, 1.0);
	return -v.z / v.w;
}
vec3 nrm(vec2 uv) { return texture(nr_tex, uv).xyz * 2.0 - 1.0; }
void fragment() {
	vec2 px = 1.2 / VIEWPORT_SIZE;
	float c = lin(SCREEN_UV, INV_PROJECTION_MATRIX);
	float dl = lin(SCREEN_UV + vec2(-px.x, 0), INV_PROJECTION_MATRIX);
	float dr = lin(SCREEN_UV + vec2(px.x, 0), INV_PROJECTION_MATRIX);
	float du = lin(SCREEN_UV + vec2(0, -px.y), INV_PROJECTION_MATRIX);
	float dd = lin(SCREEN_UV + vec2(0, px.y), INV_PROJECTION_MATRIX);
	float de = abs(dl + dr + du + dd - 4.0 * c) / c;
	vec3 n = nrm(SCREEN_UV);
	float ne = 0.0;
	ne = max(ne, 1.0 - dot(n, nrm(SCREEN_UV + vec2(px.x, 0))));
	ne = max(ne, 1.0 - dot(n, nrm(SCREEN_UV + vec2(0, px.y))));
	float e = max(smoothstep(0.1, 0.2, de), smoothstep(0.25, 0.45, ne));
	e *= 1.0 - smoothstep(6.0, 12.0, c);
	ALBEDO = ink;
	ALPHA = e * 0.9;
}
"""
	var sm := ShaderMaterial.new()
	sm.shader = s
	var q := QuadMesh.new()
	q.size = Vector2(2, 2)
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = sm
	mi.extra_cull_margin = 16384.0
	cam.add_child(mi)
