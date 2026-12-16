class_name MapTextures
extends RefCounted
## Procedural surface textures for the detailed maps: wood floor planks, wood grain,
## plaster, fabric and wool, each an albedo (grey, tinted by the material colour, except the
## floor), a normal map and for the floor a roughness map. Seamless, so they tile.
## Made once by the map baker and stored compressed in res://maps/textures/<key>[_n|_r].res.
## Photo-scanned textures can replace them later under the same names.


static func make_all(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var grain := _noise(512, 0.01, 3, 4)
	var fine := _noise(512, 0.08, 5, 2)
	var blotch := _noise(256, 0.006, 9, 3)
	_planks(dir, grain, fine, rng)
	_grain(dir, grain, fine)
	_gray(dir, "plaster", blotch, fine, 0.04, 0.02, 2.0)
	_fabric(dir, fine)
	_gray(dir, "wool", fine, fine, 0.0, 0.25, 2.0)


static func _noise(size: int, freq: float, seed_: int, octaves: int) -> Image:
	var n := FastNoiseLite.new()
	n.seed = seed_
	n.frequency = freq
	n.fractal_octaves = octaves
	var img := n.get_seamless_image(size, size)
	img.convert(Image.FORMAT_RGB8)
	return img


static func _save(img: Image, path: String, normal := false) -> void:
	img.generate_mipmaps()
	img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL if normal else Image.COMPRESS_SOURCE_GENERIC)
	ResourceSaver.save(ImageTexture.create_from_image(img), path)


static func _normal(h: Image, strength: float) -> Image:
	var n := h.duplicate() as Image
	n.bump_map_to_normal_map(strength)
	n.convert(Image.FORMAT_RGB8)
	return n


## Oak planks 16 cm wide, one joint per row, each board its own tone.
static func _planks(dir: String, g: Image, f: Image, rng: RandomNumberGenerator) -> void:
	var size := 1024
	var rows := 8
	var rh := size / rows
	var alb := Image.create(size, size, false, Image.FORMAT_RGB8)
	var h := Image.create(size, size, false, Image.FORMAT_RGB8)
	var rough := Image.create(size, size, false, Image.FORMAT_RGB8)
	var light := Color(0.72, 0.52, 0.33)
	var dark := Color(0.52, 0.34, 0.2)
	var joints := []
	var tints := []
	for r in rows:
		joints.append(rng.randi_range(0, size - 1))
		tints.append([rng.randf(), rng.randf()])
	for y in size:
		var r := y / rh
		var yy := y % rh
		for x in size:
			var t: float = tints[r][1 if x > joints[r] else 0]
			var base := light.lerp(dark, t * 0.8)
			var gv := g.get_pixel(x % 512, (y * 6 + r * 37) % 512).r
			var fv := f.get_pixel(x % 512, (y * 3) % 512).r
			var edge: bool = yy < 2 or absi(x - joints[r]) < 2
			var c := base * (0.78 + 0.22 * (0.5 + 0.5 * sin(gv * 60.0))) * (0.92 + 0.16 * fv)
			c.a = 1.0
			if edge:
				c = c.darkened(0.55)
			alb.set_pixel(x, y, c)
			var hv := 0.0 if edge else 0.5 + 0.06 * gv
			h.set_pixel(x, y, Color(hv, hv, hv))
			var rv := 0.35 + 0.25 * fv + (0.3 if edge else 0.0)
			rough.set_pixel(x, y, Color(rv, rv, rv))
	_save(alb, dir + "planks.res")
	_save(_normal(h, 6.0), dir + "planks_n.res", true)
	_save(rough, dir + "planks_r.res")


static func _grain(dir: String, g: Image, f: Image) -> void:
	var size := 512
	var alb := Image.create(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var gv := g.get_pixel(x, (y * 8) % 512).r
			var v := 0.8 + 0.2 * (0.5 + 0.5 * sin(gv * 50.0)) * (0.9 + 0.1 * f.get_pixel(x, y).r)
			alb.set_pixel(x, y, Color(v, v, v))
	_save(_normal(alb, 1.5), dir + "grain_n.res", true)
	_save(alb, dir + "grain.res")


static func _gray(dir: String, key: String, lo: Image, hi: Image, lo_amp: float, hi_amp: float, strength: float) -> void:
	var size := lo.get_width()
	var hs := hi.get_width()
	var alb := Image.create(size, size, false, Image.FORMAT_RGB8)
	var h := Image.create(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var hv := hi.get_pixel(x % hs, y % hs).r
			var a := 1.0 - lo_amp * lo.get_pixel(x, y).r - hi_amp * hv
			alb.set_pixel(x, y, Color(a, a, a))
			h.set_pixel(x, y, Color(hv, hv, hv))
	_save(alb, dir + key + ".res")
	_save(_normal(h, strength), dir + key + "_n.res", true)


static func _fabric(dir: String, f: Image) -> void:
	var size := 256
	var alb := Image.create(size, size, false, Image.FORMAT_RGB8)
	var h := Image.create(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var weave := 0.5 + 0.25 * sin(x * PI / 2.0) * sin(y * PI / 2.0)
			var n := f.get_pixel(x, y).r
			var a := 1.0 - 0.12 * n
			alb.set_pixel(x, y, Color(a, a, a))
			var hv := weave * 0.6 + n * 0.4
			h.set_pixel(x, y, Color(hv, hv, hv))
	_save(alb, dir + "fabric.res")
	_save(_normal(h, 3.0), dir + "fabric_n.res", true)
