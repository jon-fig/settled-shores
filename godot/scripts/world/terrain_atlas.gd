class_name TerrainAtlas
extends RefCounted
## Scalable terrain texture atlas.
##
## The sheet is a fixed grid of square material tiles. Every tile sits in a cell
## with half a tile of padding on each edge, so bilinear taps and mip levels can
## never reach a neighbouring material. Resolution is a *tier*, not a constant:
## the original hand-painted 16 px atlas stays as the lightweight fallback and
## higher tiers (64 px, 128 px, experimental 256 px) are painted from the
## documented palette with resolution-appropriate material detail.
##
## The whole sheet is one texture shared by one material, so raising fidelity
## adds no draw calls and no per-block material instances. Padding scales with
## the tile, keeping normalised UVs identical across tiers so switching quality
## rebinds one texture and rebuilds no chunk mesh.

enum Tier { LEGACY, DETAILED, HIGH, ULTRA }

## Bump whenever painter output changes so disk-cached atlases invalidate cleanly.
const PAINTER_VERSION := 8

## Tile order, which must match Blocks.Tile. Values are atlas indices, not
## block ids, so this file never depends on the block registry.
const GRASS_TOP := 0
const GRASS_SIDE := 1
const DIRT := 2
const STONE := 3
const BARK := 4
const END_GRAIN := 5
const LEAVES := 6
const LEAVES_ALT := 7
const BOARDS := 8
const COBBLE := 9
const WATER := 10
const TABLE_TOP := 11
const TABLE_SIDE := 12
const GRASS_TOP_ALT := 13
const SNOW := 14
const SAND := 15
const MELON_RIND := 16
const MELON_STRIPE := 17
const TILE_COUNT := 18
const TILE_COLUMNS := 4
const TILE_ROWS := 5

## Half a tile of padding on every edge (8 px at 16 px, 32 px at 64 px, 64 px
## at 128 px, 128 px at 256 px). The padding is edge-replicated, so the highest
## mip levels fade into themselves instead of into the neighbouring material.
const PADDING_RATIO := 0.5
const LEGACY_PATH := "res://assets/blocks/terrain.png"
const CACHE_DIR := "user://cache"

const TIER_PIXELS := {
	Tier.LEGACY: 16,
	Tier.DETAILED: 64,
	Tier.HIGH: 128,
	Tier.ULTRA: 256,
}

# --- Palette -----------------------------------------------------------------
## Warm, muted natural materials. Large surfaces stay inside a narrow value
## range; small highlights and shadows carry the contrast.
## These are painted as direct albedo values, so they read brighter in the
## rendered world than the hex codes suggest. The natural-world tone pass keeps
## them close to the documented muted anchors: olive grass, dark earth and
## warm grey stone. Sand stays brighter than soil without becoming yellow.
const GRASS_DARK := Color("293e1d")
const GRASS_BASE := Color("3f5827")
const GRASS_LIGHT := Color("547034")
const GRASS_DRY := Color("6e7338")
const GRASS_EDGE := Color("374f26")
const GRASS_ALT_BASE := Color("465c2c")
const DIRT_DARK := Color("35251a")
const DIRT_BASE := Color("523a27")
const DIRT_LIGHT := Color("6b5037")
const DIRT_PEBBLE := Color("7d6c55")
const STONE_DARK := Color("4a484f")
const STONE_BASE := Color("65636b")
const STONE_LIGHT := Color("807e86")
const STONE_CRACK := Color("35333a")
const SAND_DARK := Color("9f9274")
const SAND_BASE := Color("c2b493")
const SAND_LIGHT := Color("d8ccb0")
const SNOW_SHADE := Color("b9c9db")
const SNOW_BASE := Color("e9f0f7")
const SNOW_SPARK := Color("ffffff")
const BARK_DARK := Color("372616")
const BARK_BASE := Color("543a21")
const BARK_LIGHT := Color("6b4a2c")
const GRAIN_DARK := Color("64482b")
const GRAIN_BASE := Color("85653f")
const GRAIN_LIGHT := Color("9a794e")
const LEAF_DARK := Color("223d26")
const LEAF_BASE := Color("305632")
const LEAF_LIGHT := Color("42683e")
const LEAF_ALT_BASE := Color("3d5530")
const BOARD_SEAM := Color("6b4a28")
const BOARD_DARK := Color("8a6538")
const BOARD_BASE := Color("b78b52")
const BOARD_LIGHT := Color("c99d61")
const COBBLE_MORTAR := Color("34323a")
const WATER_DARK := Color("244f5c")
const WATER_BASE := Color("397d80")
const WATER_LIGHT := Color("83b7ad")
const TABLE_FRAME := Color("6e4a24")
# Muted green melon rind and carved stripes, matching the olive foliage family.
const MELON_RIND_DARK := Color("30452a")
const MELON_RIND_BASE := Color("4d6b3a")
const MELON_RIND_LIGHT := Color("6c8549")
const MELON_RIND_FLECK := Color("8b995f")
const MELON_STRIPE_DARK := Color("263a24")
const MELON_STRIPE_BASE := Color("3f5c32")
const MELON_STRIPE_LIGHT := Color("597740")

static var _field_cache := {}
static var last_build_stats := {"tier": -1, "cache_hit": false, "build_ms": 0.0}

# --- Layout ------------------------------------------------------------------

static func tile_px(tier: int) -> int:
	return int(TIER_PIXELS.get(tier, TIER_PIXELS[Tier.DETAILED]))

static func padding_px(tier: int) -> int:
	return int(round(float(tile_px(tier)) * PADDING_RATIO))

static func cell_px(tier: int) -> int:
	return tile_px(tier) + padding_px(tier) * 2

static func atlas_width_px(tier: int) -> int:
	return cell_px(tier) * TILE_COLUMNS

static func atlas_height_px(tier: int) -> int:
	return cell_px(tier) * TILE_ROWS

static func atlas_px(tier: int) -> int:
	return atlas_width_px(tier)

## Top-left pixel of the *artwork* (not the padded cell) inside the atlas.
static func cell_origin(index: int, tier: int) -> Vector2i:
	var column := index % TILE_COLUMNS
	var row := index / TILE_COLUMNS
	return Vector2i(
		column * cell_px(tier) + padding_px(tier),
		row * cell_px(tier) + padding_px(tier)
	)

static func uv_rect(index: int, tier: int) -> Rect2:
	var width := float(atlas_width_px(tier))
	var height := float(atlas_height_px(tier))
	var origin := cell_origin(index, tier)
	return Rect2(
		Vector2(float(origin.x) / width, float(origin.y) / height),
		Vector2(float(tile_px(tier)) / width, float(tile_px(tier)) / height)
	)

## Rough VRAM cost of the sheet with its mip chain.
static func estimated_bytes(tier: int) -> int:
	return atlas_width_px(tier) * atlas_height_px(tier) * 4 * 4 / 3

static func has_texture(tier: int) -> bool:
	return TIER_PIXELS.has(tier)

static func cache_path(tier: int) -> String:
	return "%s/terrain_atlas_v%d_t%d_%d.png" % [CACHE_DIR, PAINTER_VERSION, tier, tile_px(tier)]

# --- Building ----------------------------------------------------------------

static func build(tier: int, use_cache := true) -> ImageTexture:
	var started := Time.get_ticks_usec()
	if tier == Tier.LEGACY:
		var legacy := _legacy_image()
		last_build_stats = {
			"tier": tier, "cache_hit": false,
			"build_ms": float(Time.get_ticks_usec() - started) / 1000.0,
		}
		return ImageTexture.create_from_image(legacy)

	var effective_tier := tier if has_texture(tier) else Tier.DETAILED
	var path := cache_path(effective_tier)
	var expected_width := atlas_width_px(effective_tier)
	var expected_height := atlas_height_px(effective_tier)
	if use_cache and FileAccess.file_exists(path):
		var cached := Image.load_from_file(path)
		if cached != null and cached.get_width() == expected_width and cached.get_height() == expected_height:
			if cached.get_format() != Image.FORMAT_RGBA8:
				cached.convert(Image.FORMAT_RGBA8)
			cached.generate_mipmaps()
			last_build_stats = {
				"tier": effective_tier, "cache_hit": true,
				"build_ms": float(Time.get_ticks_usec() - started) / 1000.0,
			}
			return ImageTexture.create_from_image(cached)

	var image := _build_tier_image(effective_tier)
	if use_cache:
		_save_cached(path, image)
	image.generate_mipmaps()
	_field_cache.clear()
	last_build_stats = {
		"tier": effective_tier, "cache_hit": false,
		"build_ms": float(Time.get_ticks_usec() - started) / 1000.0,
	}
	return ImageTexture.create_from_image(image)

static func _save_cached(path: String, image: Image) -> void:
	if DirAccess.make_dir_recursive_absolute(CACHE_DIR) != OK:
		return
	var temp_path := path + ".tmp.png"
	if image.save_png(temp_path) == OK:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		DirAccess.rename_absolute(temp_path, path)

## The original 16 px sheet, normalised once to the same natural-world tones as
## the procedural tiers. Grass, soil and stone follow the current palette while
## snow and sand keep their stable grain. The layout and UVs stay
## exactly where the previous lightweight renderer put them.
static func _legacy_image() -> Image:
	var legacy_source := preload("res://assets/blocks/terrain.png").get_image()
	if legacy_source.is_compressed():
		legacy_source.decompress()
	var atlas := Image.create(atlas_width_px(Tier.LEGACY), atlas_height_px(Tier.LEGACY), false, Image.FORMAT_RGBA8)
	atlas.blit_rect(legacy_source, Rect2i(0, 0, legacy_source.get_width(), legacy_source.get_height()), Vector2i.ZERO)
	for tile_origin: Vector2i in [Vector2i(0, 0), Vector2i(32, 96)]:
		for y in range(32):
			for x in range(32):
				var source := atlas.get_pixel(tile_origin.x + x, tile_origin.y + y)
				var shade := clampf(source.get_luminance(), 0.25, 0.85)
				atlas.set_pixel(
					tile_origin.x + x,
					tile_origin.y + y,
					Color(0.10 + shade * 0.28, 0.17 + shade * 0.30, 0.08 + shade * 0.14, source.a)
				)
	# On grass sides only green pixels shift; the warm soil pixels get their own
	# darker earth ramp so a Minimum-quality cliff matches the detailed tiers.
	for y in range(32):
		for x in range(32):
			var source := atlas.get_pixel(32 + x, y)
			var shade := clampf(source.get_luminance(), 0.25, 0.85)
			if source.g > source.r * 1.04:
				atlas.set_pixel(32 + x, y, Color(0.12 + shade * 0.26, 0.20 + shade * 0.31, 0.10 + shade * 0.14, source.a))
			else:
				atlas.set_pixel(32 + x, y, Color(0.11 + shade * 0.22, 0.08 + shade * 0.15, 0.05 + shade * 0.11, source.a))
	for y in range(32):
		for x in range(32):
			var source := atlas.get_pixel(64 + x, y)
			var shade := clampf(source.get_luminance(), 0.20, 0.80)
			atlas.set_pixel(64 + x, y, Color(0.11 + shade * 0.30, 0.08 + shade * 0.21, 0.05 + shade * 0.15, source.a))
	for y in range(32):
		for x in range(32):
			var source := atlas.get_pixel(96 + x, y)
			var shade := clampf(source.get_luminance(), 0.20, 0.80)
			atlas.set_pixel(96 + x, y, Color(0.16 + shade * 0.32, 0.15 + shade * 0.31, 0.17 + shade * 0.33, source.a))
	for y in range(32):
		for x in range(32):
			var px := clampi(x - 8, 0, 15)
			var py := clampi(y - 8, 0, 15)
			var grain := (px * 37 + py * 71 + px * py * 13) % 23
			var shade := float(grain) / 23.0
			atlas.set_pixel(64 + x, 96 + y, Color(0.88 + shade * 0.09, 0.94 + shade * 0.05, 0.99))
	# Keep the legacy water cell in the same blue-green family as the higher
	# quality atlases; preserve its original hand-painted light/dark pattern.
	for y in range(32):
		for x in range(32):
			var source := atlas.get_pixel(64 + x, 64 + y)
			var shade := clampf(source.get_luminance(), 0.20, 0.85)
			atlas.set_pixel(64 + x, 64 + y,
				Color(0.10 + shade * 0.23, 0.20 + shade * 0.39, 0.22 + shade * 0.36, source.a))
	for y in range(32):
		for x in range(32):
			var px := clampi(x - 8, 0, 15)
			var py := clampi(y - 8, 0, 15)
			var grain := float((px * 19 + py * 31 + px * py * 7) % 17) / 17.0
			atlas.set_pixel(96 + x, 96 + y, Color(0.68 + grain * 0.06, 0.63 + grain * 0.06, 0.52 + grain * 0.06))
	for index: int in [MELON_RIND, MELON_STRIPE]:
		var legacy_size := tile_px(Tier.LEGACY)
		var tile := Image.create(legacy_size, legacy_size, false, Image.FORMAT_RGBA8)
		_paint(index, legacy_size, tile)
		atlas.blit_rect(tile, Rect2i(0, 0, legacy_size, legacy_size), cell_origin(index, Tier.LEGACY))
	atlas.generate_mipmaps()
	return atlas

## Paints every tile of a procedural tier and pads it before mipmap generation.
static func _build_tier_image(tier: int) -> Image:
	var size := tile_px(tier)
	var pad := padding_px(tier)
	var total_width := atlas_width_px(tier)
	var total_height := atlas_height_px(tier)
	var atlas := Image.create(total_width, total_height, false, Image.FORMAT_RGBA8)
	for index in range(TILE_COUNT):
		var tile := Image.create(size, size, false, Image.FORMAT_RGBA8)
		_paint(index, size, tile)
		var padded := _padded(tile, pad)
		atlas.blit_rect(
			padded,
			Rect2i(0, 0, size + pad * 2, size + pad * 2),
			cell_origin(index, tier) - Vector2i(pad, pad)
		)
	return atlas

static func _padded(tile: Image, pad: int) -> Image:
	var size := tile.get_width()
	var cell := size + pad * 2
	var padded := Image.create(cell, cell, false, Image.FORMAT_RGBA8)
	padded.blit_rect(tile, Rect2i(0, 0, size, size), Vector2i(pad, pad))
	var top := tile.get_region(Rect2i(0, 0, size, 1))
	var bottom := tile.get_region(Rect2i(0, size - 1, size, 1))
	for i in range(pad):
		padded.blit_rect(top, Rect2i(0, 0, size, 1), Vector2i(pad, i))
		padded.blit_rect(bottom, Rect2i(0, 0, size, 1), Vector2i(pad, pad + size + i))
	var left := padded.get_region(Rect2i(pad, 0, 1, cell))
	var right := padded.get_region(Rect2i(pad + size - 1, 0, 1, cell))
	for i in range(pad):
		padded.blit_rect(left, Rect2i(0, 0, 1, cell), Vector2i(i, 0))
		padded.blit_rect(right, Rect2i(0, 0, 1, cell), Vector2i(pad + size + i, 0))
	return padded

# --- Tile painting -----------------------------------------------------------
## Painters work in tile-local pixels at whatever size the tier uses (64, 128,
## or 256 px). Higher tiers add genuine multi-scale detail: curved blade tufts,
## overhanging grass fringes, layered rock fractures, bark grain, and wood bevels.

## Ordered 4x4 Bayer threshold. Banding a smooth field with it turns a gradient
## into crisp pixel clusters instead of a blurred ramp.
const BAYER := [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

static func _banded(amount: float, bands: int, x: int, y: int) -> float:
	var scaled := clampf(amount, 0.0, 0.9999) * float(bands)
	var threshold := float(BAYER[(y & 3) * 4 + (x & 3)]) / 16.0
	var level := floori(scaled + threshold)
	return clampf(float(level) / float(bands - 1), 0.0, 1.0)

static func _paint(index: int, size: int, image: Image) -> void:
	var fields := _fields(size)
	var broad: PackedFloat32Array = fields[0]
	var fine: PackedFloat32Array = fields[1]
	var micro: PackedFloat32Array = fields[2]
	match index:
		GRASS_TOP:
			_paint_grass(image, size, broad, fine, micro, false)
		GRASS_TOP_ALT:
			_paint_grass(image, size, broad, fine, micro, true)
		GRASS_SIDE:
			_paint_grass_side(image, size, broad, fine, micro)
		DIRT:
			_paint_dirt(image, size, broad, fine, micro)
		STONE:
			_paint_stone(image, size, broad, fine, micro)
		BARK:
			_paint_bark(image, size, broad, fine, micro)
		END_GRAIN:
			_paint_end_grain(image, size, fine, micro)
		LEAVES:
			_paint_leaves(image, size, broad, fine, micro, false)
		LEAVES_ALT:
			_paint_leaves(image, size, broad, fine, micro, true)
		BOARDS:
			_paint_boards(image, size, broad, fine, micro)
		COBBLE:
			_paint_cobble(image, size, broad, fine, micro)
		WATER:
			_paint_water(image, size, broad, fine)
		TABLE_TOP:
			_paint_table_top(image, size, broad, fine)
		TABLE_SIDE:
			_paint_table_side(image, size, broad, fine, micro)
		SNOW:
			_paint_snow(image, size, broad, fine, micro)
		SAND:
			_paint_sand(image, size, broad, fine, micro)
		MELON_RIND:
			_paint_melon_rind(image, size, broad, fine, micro)
		MELON_STRIPE:
			_paint_melon_stripe(image, size, broad, fine, micro)

## Shared periodic fields give every material multi-scale variation without
## per-pixel random noise. Higher resolutions add a finer micro-octave lattice.
static func _fields(size: int) -> Array:
	if _field_cache.has(size):
		return _field_cache[size]
	var broad := _make_field(size, 16, 3, 11)
	var fine := _make_field(size, 32, 6, 37)
	var micro_res := mini(size, maxi(32, size / 2))
	var micro_period := 12 if size >= 128 else 6
	var micro := _make_field(size, micro_res, micro_period, 89)
	_field_cache[size] = [broad, fine, micro]
	return _field_cache[size]

static func _make_field(size: int, resolution: int, period: int, salt: int) -> PackedFloat32Array:
	var lattice := PackedFloat32Array()
	lattice.resize(resolution * resolution)
	for y in range(resolution):
		for x in range(resolution):
			lattice[y * resolution + x] = _wrapped_noise(
				(float(x) + 0.5) / float(resolution),
				(float(y) + 0.5) / float(resolution),
				period,
				salt
			)
	var values := PackedFloat32Array()
	values.resize(size * size)
	for y in range(size):
		for x in range(size):
			values[y * size + x] = _sample(
				lattice,
				resolution,
				(float(x) + 0.5) / float(size),
				(float(y) + 0.5) / float(size)
			)
	return values

static func _sample(values: PackedFloat32Array, resolution: int, u: float, v: float) -> float:
	var fx := u * resolution - 0.5
	var fy := v * resolution - 0.5
	var x0 := floori(fx)
	var y0 := floori(fy)
	var tx := fx - x0
	var ty := fy - y0
	var xa := posmod(x0, resolution)
	var ya := posmod(y0, resolution)
	var xb := posmod(x0 + 1, resolution)
	var yb := posmod(y0 + 1, resolution)
	return lerpf(
		lerpf(values[ya * resolution + xa], values[ya * resolution + xb], tx),
		lerpf(values[yb * resolution + xa], values[yb * resolution + xb], tx),
		ty
	)

static func _wrapped_noise(u: float, v: float, period: int, salt: int) -> float:
	var fx := u * period
	var fy := v * period
	var x0 := floori(fx)
	var y0 := floori(fy)
	var tx := _smooth(fx - x0)
	var ty := _smooth(fy - y0)
	return lerpf(
		lerpf(_hash01(posmod(x0, period), posmod(y0, period), salt), _hash01(posmod(x0 + 1, period), posmod(y0, period), salt), tx),
		lerpf(_hash01(posmod(x0, period), posmod(y0 + 1, period), salt), _hash01(posmod(x0 + 1, period), posmod(y0 + 1, period), salt), tx),
		ty
	)

static func _smooth(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)

static func _hash01(x: int, y: int, salt: int) -> float:
	var h := (x * 374761393 + y * 668265263 + salt * 1442695041) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = h ^ (h >> 16)
	return float(h & 0xffff) / 65535.0

## Three-stop ramp: below 0.5 it runs dark->base, above it base->light.
static func _mix3(dark: Color, base: Color, light: Color, amount: float) -> Color:
	var t := clampf(amount, 0.0, 1.0)
	if t < 0.5:
		return dark.lerp(base, t * 2.0)
	return base.lerp(light, (t - 0.5) * 2.0)

static func _blend_wrapped(image: Image, size: int, px: int, py: int, color: Color, strength: float) -> void:
	var wx := posmod(px, size)
	var wy := posmod(py, size)
	image.set_pixel(wx, wy, image.get_pixel(wx, wy).lerp(color, strength))

## Rectangular stroke, clamped inside tile bounds.
static func _block(image: Image, size: int, cx: int, cy: int, width: int, height: int, color: Color, strength: float) -> void:
	for dy in range(height):
		for dx in range(width):
			var px := cx + dx
			var py := cy + dy
			if px < 0 or py < 0 or px >= size or py >= size:
				continue
			image.set_pixel(px, py, image.get_pixel(px, py).lerp(color, strength))

## Wrapped rectangular stroke for seamless rotatable top faces.
static func _block_wrapped(image: Image, size: int, cx: int, cy: int, width: int, height: int, color: Color, strength: float) -> void:
	for dy in range(height):
		for dx in range(width):
			_blend_wrapped(image, size, cx + dx, cy + dy, color, strength)

static func _paint_grass(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array, alternate: bool) -> void:
	var base := GRASS_ALT_BASE if alternate else GRASS_BASE
	var bands := 6 if size >= 128 else 5
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var blend := broad[index] * 0.34 + fine[index] * 0.44 + micro[index] * 0.22
			var amount := _banded(blend, bands, x, y)
			image.set_pixel(x, y, _mix3(GRASS_DARK, base, GRASS_LIGHT, amount))
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xA11CF if alternate else 0xA11CE
	var scale := maxi(1, size / 64)
	# Multi-blade tufts: curved strokes at 128/256 px, compact tufts at 64 px.
	var tuft_count := maxi(16, (size * 3) / 4)
	for _tuft in range(tuft_count):
		var tx := rng.randi_range(0, size - 1)
		var ty := rng.randi_range(0, size - 1)
		var blades := rng.randi_range(2, 3) if scale == 1 else rng.randi_range(3, 5)
		for _b in range(blades):
			var bx := tx + rng.randi_range(-scale, scale)
			var by := ty + rng.randi_range(0, scale)
			var h := rng.randi_range(2 * scale, 4 * scale + 1)
			var lean := rng.randi_range(-1, 1)
			var light := rng.randf() > 0.42
			var shade := GRASS_LIGHT if light else GRASS_DARK
			_blend_wrapped(image, size, bx, by + 1, GRASS_DARK, 0.42)
			for dy in range(h):
				var t := float(dy) / float(maxi(1, h - 1))
				var sx := bx + roundi(float(lean) * t * float(scale))
				var sy := by - dy
				var w := 2 if (dy == 0 and scale > 1) else 1
				for dx in range(w):
					_blend_wrapped(image, size, sx + dx, sy, shade, 0.48 - t * 0.12)
				if dy == h - 1 and light and rng.randf() > 0.68:
					_blend_wrapped(image, size, sx, sy, GRASS_DRY, 0.50)
	if scale >= 2:
		# Subtle clover and tiny soil flecks at 128/256 px.
		for _fleck in range(size / 2):
			var fx := rng.randi_range(0, size - 1)
			var fy := rng.randi_range(0, size - 1)
			if rng.randf() > 0.30:
				_block_wrapped(image, size, fx, fy, scale, scale, GRASS_LIGHT.lightened(0.08), 0.32)
			else:
				_block_wrapped(image, size, fx, fy, 1, 1, DIRT_DARK, 0.28)
	# Dry tips catch the light without turning the field yellow.
	for _tip in range(maxi(4, size / 8)):
		var px := rng.randi_range(0, size - 1)
		var py := rng.randi_range(0, size - 1)
		_blend_wrapped(image, size, px, py, GRASS_DRY, 0.45)

static func _paint_grass_side(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var scale := maxi(1, size / 64)
	var fringes := PackedFloat32Array()
	fringes.resize(size)
	for x in range(size):
		# Snap the fringe to whole pixels so the edge steps cleanly, with finer
		# hanging blades at higher resolutions.
		var wave := fine[x] * 0.65 + micro[x] * 0.35
		fringes[x] = (floorf((0.24 + _banded(wave, 5 if scale > 1 else 4, x, 0) * 0.14) * float(size)) + 0.5) / float(size)
	var overhang_px := 1.5 / float(size) * float(scale)
	for y in range(size):
		var v := (float(y) + 0.5) / float(size)
		for x in range(size):
			var index := y * size + x
			var fringe := fringes[x]
			if fine[index] > 0.62:
				fringe += 0.04
			if scale >= 2 and micro[x] > 0.72:
				fringe += 0.03
			var color: Color
			if v < fringe:
				color = _mix3(
					GRASS_EDGE.darkened(0.16),
					GRASS_EDGE,
					GRASS_LIGHT,
					_banded(fine[index] * 0.5 + broad[index] * 0.3 + micro[index] * 0.2, 5 if scale > 1 else 4, x, y)
				)
				if v > fringe - 0.05:
					color = color.darkened(0.14)
			else:
				color = _dirt_pixel(broad[index], fine[index], micro[index], x, y, size)
				# Contact shadow directly beneath the overhanging grass fringe.
				if v < fringe + overhang_px:
					color = color.lerp(DIRT_DARK, 0.48)
			image.set_pixel(x, y, color)

static func _dirt_pixel(broad: float, fine: float, micro: float, x: int, y: int, size: int) -> Color:
	var strata_step := maxi(6, size / 8)
	var color := _mix3(DIRT_DARK, DIRT_BASE, DIRT_LIGHT, _banded(broad * 0.42 + fine * 0.38 + micro * 0.20, 5 if size >= 128 else 4, x, y))
	if (y % strata_step) == 0 and _hash01(x / maxi(2, size / 16), y, 13) > 0.32:
		color = color.lerp(DIRT_DARK, 0.15)
	var speck := _hash01(x, y, 71)
	if speck > 0.970:
		color = color.lerp(DIRT_PEBBLE, 0.52)
	elif speck < 0.030:
		color = color.lerp(DIRT_DARK, 0.45)
	return color

static func _paint_dirt(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			image.set_pixel(x, y, _dirt_pixel(broad[index], fine[index], micro[index], x, y, size))
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xD12F
	var scale := maxi(1, size / 64)
	for _pebble in range(maxi(6, size / 4)):
		var cx := rng.randi_range(0, size - 1)
		var cy := rng.randi_range(0, size - 1)
		var width := rng.randi_range(1 * scale, 3 * scale + 1)
		var height := rng.randi_range(1 * scale, 2 * scale)
		_block_wrapped(image, size, cx, cy, width, height, DIRT_PEBBLE, 0.52)
		if scale >= 2:
			_block_wrapped(image, size, cx, cy, width, 1, DIRT_PEBBLE.lightened(0.14), 0.35)
		_block_wrapped(image, size, cx, cy + height, width, maxi(1, scale), DIRT_DARK, 0.34)

static func _paint_stone(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var scale := maxi(1, size / 64)
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var tone := broad[index] * 0.46 + fine[index] * 0.34 + micro[index] * 0.20
			var color := _mix3(STONE_DARK, STONE_BASE, STONE_LIGHT, _banded(tone, 5 if scale > 1 else 4, x, y))
			# Subtle warm mineral variation keeps grey aligned with the warm palette.
			color = color.lightened(broad[index] * 0.05)
			var speck := _hash01(x, y, 131)
			if speck > 0.984:
				color = color.lerp(STONE_LIGHT, 0.42)
			elif speck < 0.016:
				color = color.lerp(STONE_CRACK, 0.42)
			image.set_pixel(x, y, color)
	# Layered rock fractures: crisp stepped hairline cracks with subtle light rim.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5709
	for _crack in range(maxi(2, size / 20)):
		var px := rng.randi_range(0, size - 1)
		var py := rng.randi_range(0, size - 1)
		var steps := size / 3
		for _step in range(steps):
			_blend_wrapped(image, size, px, py, STONE_CRACK, 0.56)
			if scale >= 2:
				_blend_wrapped(image, size, px, py - 1, STONE_LIGHT.lightened(0.08), 0.25)
			py = posmod(py + 1, size)
			px = posmod(px + (1 if rng.randf() > 0.52 else 0), size)

static func _paint_bark(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var scale := maxi(1, size / 64)
	var break_rows := maxi(6, size / 4)
	var ridge_freq := 6.0 if scale == 1 else 8.0
	for x in range(size):
		var u := (float(x) + 0.5) / float(size)
		var ridge := sin(u * TAU * ridge_freq) * 0.5 + 0.5
		var groove := fmod(u * ridge_freq, 1.0) < 0.15
		for y in range(size):
			var index := y * size + x
			var val := ridge * 0.52 + fine[index] * 0.24 + broad[index] * 0.14 + micro[index] * 0.10
			var color := _mix3(BARK_DARK, BARK_BASE, BARK_LIGHT, _banded(val, 5 if scale > 1 else 4, x, y))
			if groove:
				color = color.lerp(BARK_DARK, 0.42)
			if (y % break_rows) == 0 and _hash01(x / maxi(2, size / 16), y, 53) > 0.28:
				color = color.lerp(BARK_DARK, 0.24)
			image.set_pixel(x, y, color)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xBA4C
	for _knot in range(maxi(2, size / 21)):
		var cx := rng.randi_range(2 * scale, size - 4 * scale)
		var cy := rng.randi_range(2 * scale, size - 5 * scale)
		_block(image, size, cx - scale, cy - scale, 4 * scale, 5 * scale, BARK_DARK, 0.40)
		_block(image, size, cx, cy, 2 * scale, 3 * scale, BARK_LIGHT, 0.42)
		if scale >= 2:
			_block(image, size, cx + 1, cy + 1, scale, scale + 1, BARK_DARK, 0.55)

static func _paint_end_grain(image: Image, size: int, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var center := float(size) * 0.5
	var ring_freq := 3.5 if size >= 128 else 2.5
	var bands := 6 if size >= 128 else 5
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var dx := (float(x) + 0.5 - center) / center
			var dy := (float(y) + 0.5 - center) / center
			var radius := sqrt(dx * dx + dy * dy)
			var rings := sin((radius + fine[index] * 0.10 + micro[index] * 0.04) * TAU * ring_freq) * 0.5 + 0.5
			var heart := (1.0 - radius) * 0.24
			image.set_pixel(x, y, _mix3(
				GRAIN_DARK,
				GRAIN_BASE,
				GRAIN_LIGHT,
				_banded(rings * 0.76 + heart, bands, x, y)
			))
	# Radial checks from the heart outward.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xE4D6
	var checks := 4 if size >= 128 else 3
	for _check in range(checks):
		var angle := rng.randf() * TAU
		for step in range(size / 2):
			var dist := float(step) / float(size / 2)
			var px := clampi(int(center + cos(angle) * dist * center), 0, size - 1)
			var py := clampi(int(center + sin(angle) * dist * center), 0, size - 1)
			image.set_pixel(px, py, image.get_pixel(px, py).lerp(GRAIN_DARK, 0.45))

static func _paint_leaves(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array, alternate: bool) -> void:
	var base := LEAF_ALT_BASE if alternate else LEAF_BASE
	var scale := maxi(1, size / 64)
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var blend := broad[index] * 0.42 + fine[index] * 0.38 + micro[index] * 0.20
			image.set_pixel(x, y, _mix3(LEAF_DARK, base, LEAF_LIGHT, _banded(blend, 5 if scale > 1 else 4, x, y)))
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x1EAF if not alternate else 0x1EA0
	# Stylized overlapping leaf clusters with sunlit edge and shaded gaps.
	for _cluster in range(maxi(8, size / 3)):
		var cx := rng.randi_range(0, size - 1)
		var cy := rng.randi_range(0, size - 1)
		var light := rng.randf() > 0.38
		var w := 2 * scale
		_block_wrapped(image, size, cx, cy, w, w, LEAF_LIGHT if light else LEAF_DARK, 0.44)
		if scale >= 2 and light:
			_block_wrapped(image, size, cx, cy, w, 1, LEAF_LIGHT.lightened(0.10), 0.35)
	for _gap in range(maxi(6, size / 6)):
		var cx := rng.randi_range(0, size - 1)
		var cy := rng.randi_range(0, size - 1)
		_block_wrapped(image, size, cx, cy, scale, 2 * scale, LEAF_DARK, 0.48)

static func _paint_boards(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var scale := maxi(1, size / 64)
	var planks := 4
	var rows := maxi(1, size / planks)
	var seam_rows := maxi(1, size / 64)
	for y in range(size):
		var row := y / rows
		var local_y := y % rows
		var shift := _hash01(row, 3, 17) * 0.30
		var seam := local_y < seam_rows
		var bevel_top := local_y == seam_rows
		var bevel_bot := local_y == rows - 1
		var split_x := int(_hash01(row, 11, 41) * float(size))
		for x in range(size):
			var index := y * size + x
			if seam or (scale >= 2 and absi(x - split_x) < seam_rows):
				image.set_pixel(x, y, BOARD_SEAM)
				continue
			var grain := sin((float(x) / float(size) + shift) * TAU * 3.0 + fine[index] * 1.4 + micro[index] * 0.5) * 0.5 + 0.5
			var color := _mix3(BOARD_DARK, BOARD_BASE, BOARD_LIGHT, _banded(grain * 0.52 + broad[index] * 0.28 + micro[index] * 0.20, 5 if scale > 1 else 4, x, y))
			if bevel_top:
				color = color.lightened(0.08)
			elif bevel_bot:
				color = color.darkened(0.08)
			if (x % maxi(8, size / 4)) == 0 and _hash01(x / maxi(1, size / 16), row, 29) > 0.60:
				color = color.lerp(BOARD_SEAM, 0.35)
			image.set_pixel(x, y, color)
	# Nails at the plank ends.
	for row in range(planks):
		var py := row * rows + rows / 2
		for px: int in [2 * scale, size - 3 * scale]:
			_block(image, size, px, py, scale, scale, BOARD_SEAM, 0.72)

static func _paint_cobble(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var scale := maxi(1, size / 64)
	var cells := 4
	var points := PackedVector2Array()
	var shades := PackedFloat32Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xC0BB
	for _cell in range(cells * cells):
		points.append(Vector2(rng.randf_range(-0.28, 0.28), rng.randf_range(-0.28, 0.28)))
		shades.append(rng.randf())
	for y in range(size):
		for x in range(size):
			var u := (float(x) + 0.5) / float(size)
			var v := (float(y) + 0.5) / float(size)
			var cell_x := floori(u * cells)
			var cell_y := floori(v * cells)
			var best := 999.0
			var second := 999.0
			var shade := 0.5
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var cx := posmod(cell_x + dx, cells)
					var cy := posmod(cell_y + dy, cells)
					var center := Vector2(float(cell_x + dx), float(cell_y + dy)) + points[cy * cells + cx]
					var distance := center.distance_to(Vector2(u, v) * float(cells))
					if distance < best:
						second = best
						best = distance
						shade = shades[cy * cells + cx]
					elif distance < second:
						second = distance
			var index := y * size + x
			var color: Color
			if second - best < 0.055:
				color = COBBLE_MORTAR
			else:
				color = _mix3(
					STONE_DARK,
					STONE_BASE,
					STONE_LIGHT,
					_banded(0.32 + shade * 0.38 + broad[index] * 0.14 + fine[index] * 0.10 + micro[index] * 0.06, 5 if scale > 1 else 4, x, y)
				)
				if second - best < 0.105:
					color = color.lightened(0.08)
			image.set_pixel(x, y, color)

static func _paint_water(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	var crest_rows := maxi(4, size / 4)
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var u := (float(x) + 0.5) / float(size)
			var v := (float(y) + 0.5) / float(size)
			var wave := sin(v * TAU * 3.0 + u * TAU + fine[index] * 2.0) * 0.5 + 0.5
			var depth := clampf(v * 0.35 + broad[index] * 0.25, 0.0, 1.0)
			var color := WATER_DARK.lerp(WATER_BASE, 0.45 + _banded(wave, 4, x, y) * 0.40)
			color = color.lerp(WATER_LIGHT, wave * 0.25 * (1.0 - depth))
			if (y % crest_rows) == 0:
				color = color.lerp(WATER_LIGHT, 0.12)
			image.set_pixel(x, y, color)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x0CEA
	var scale := maxi(1, size / 64)
	for _glint in range(maxi(2, size / 6)):
		var px := rng.randi_range(0, size - 2 * scale)
		var py := rng.randi_range(0, size - 1)
		_block(image, size, px, py, 2 * scale, scale, WATER_LIGHT.lightened(0.25), 0.35)

static func _paint_table_top(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	var frame := maxi(2, size / 16)
	var half := size / 2
	var scale := maxi(1, size / 64)
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var grain := sin((float(x) / float(size)) * TAU * 3.0 + fine[index] * 1.5) * 0.5 + 0.5
			var color := _mix3(
				BOARD_DARK,
				BOARD_BASE,
				BOARD_LIGHT,
				_banded(grain * 0.50 + broad[index] * 0.30 + fine[index] * 0.20, 4, x, y)
			)
			var border := mini(mini(x, y), mini(size - 1 - x, size - 1 - y))
			if border < frame:
				color = TABLE_FRAME
			elif border < frame * 2:
				color = color.darkened(0.18)
			elif border < frame * 3:
				color = color.lightened(0.06)
			elif scale >= 2 and (absi(x - half) < scale or absi(y - half) < scale):
				color = color.lerp(BOARD_SEAM, 0.28)
			image.set_pixel(x, y, color)

static func _paint_table_side(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	_paint_boards(image, size, broad, fine, micro)
	for y in range(maxi(1, size / 6)):
		for x in range(size):
			image.set_pixel(x, y, image.get_pixel(x, y).lerp(TABLE_FRAME, 0.55))

static func _paint_snow(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var bands := 6 if size >= 128 else 5
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var u := (float(x) + 0.5) / float(size)
			var v := (float(y) + 0.5) / float(size)
			var drift := broad[index] * 0.48 + fine[index] * 0.37 + micro[index] * 0.15
			# Wind-combed, shallow ridges bend with the broad drift field. They are
			# quieter than sand ripples and avoid a regular checkerboard at a distance.
			var ridge := sin((v * 3.0 + u * 0.65 + broad[index] * 0.45) * TAU)
			var tone := clampf(0.25 + _banded(drift, bands, x, y) * 0.62 + ridge * 0.075, 0.0, 1.0)
			var color := SNOW_SHADE.lerp(SNOW_BASE, tone)
			var speck := _hash01(x, y, 211)
			if speck > 0.992:
				color = color.lerp(SNOW_SPARK, 0.35)
			elif speck < 0.02:
				color = color.lerp(SNOW_SHADE, 0.25)
			image.set_pixel(x, y, color)

static func _paint_sand(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var ripple_rows := maxi(4, size / 8)
	var bands := 5 if size >= 128 else 4
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var u := (float(x) + 0.5) / float(size)
			var v := (float(y) + 0.5) / float(size)
			var ripple := sin(v * TAU * 4.0 + broad[index] * 5.0 + u * 1.5) * 0.5 + 0.5
			var color := _mix3(SAND_DARK, SAND_BASE, SAND_LIGHT, _banded(ripple * 0.54 + fine[index] * 0.32 + micro[index] * 0.14, bands, x, y))
			if (y % ripple_rows) == 0 and _hash01(x / maxi(2, size / 16), y, 43) > 0.25:
				color = color.lerp(SAND_LIGHT, 0.24)
			var speck := _hash01(x, y, 313)
			if speck > 0.976:
				color = color.lerp(SAND_LIGHT.lightened(0.10), 0.5)
			elif speck < 0.024:
				color = color.lerp(SAND_DARK, 0.45)
			image.set_pixel(x, y, color)

static func _paint_melon_rind(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var bands := 5 if size >= 128 else 4
	var scale := maxi(1, size / 64)
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var blend := broad[index] * 0.40 + fine[index] * 0.38 + micro[index] * 0.22
			var color := _mix3(MELON_RIND_DARK, MELON_RIND_BASE, MELON_RIND_LIGHT, _banded(blend, bands, x, y))
			var speck := _hash01(x, y, 419)
			if speck > 0.972:
				color = color.lerp(MELON_RIND_FLECK, 0.46)
			elif speck < 0.028:
				color = color.lerp(MELON_RIND_DARK, 0.42)
			image.set_pixel(x, y, color)
	# Soft pale mottling reads as a natural rind rather than a flat green cube.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x4E10
	for _fleck in range(maxi(5, size / 7)):
		var cx := rng.randi_range(0, size - 1)
		var cy := rng.randi_range(0, size - 1)
		var w := rng.randi_range(scale, 3 * scale)
		_block_wrapped(image, size, cx, cy, w, maxi(1, scale), MELON_RIND_FLECK, 0.30)

static func _paint_melon_stripe(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, micro: PackedFloat32Array) -> void:
	var bands := 5 if size >= 128 else 4
	var scale := maxi(1, size / 64)
	var ridge := maxi(1, scale * 2)
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var wave := sin((float(x) / float(size)) * TAU * 4.0 + fine[index] * 1.3) * 0.5 + 0.5
			var blend := wave * 0.48 + broad[index] * 0.28 + micro[index] * 0.24
			var color := _mix3(MELON_STRIPE_DARK, MELON_STRIPE_BASE, MELON_STRIPE_LIGHT, _banded(blend, bands, x, y))
			if wave < 0.24:
				color = color.lerp(MELON_STRIPE_DARK, 0.42)
			elif wave > 0.78:
				color = color.lerp(MELON_RIND_FLECK, 0.28)
			if (y % ridge) == 0 and _hash01(x, y, 467) > 0.35:
				color = color.lerp(MELON_STRIPE_LIGHT, 0.16)
			image.set_pixel(x, y, color)
