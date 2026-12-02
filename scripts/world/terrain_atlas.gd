class_name TerrainAtlas
extends RefCounted
## Scalable terrain texture atlas.
##
## The sheet is a fixed grid of square material tiles. Every tile sits in a cell
## with half a tile of padding on each edge, so bilinear taps and mip levels can
## never reach a neighbouring material. Resolution is a *tier*, not a constant:
## the original hand-painted 16 px atlas stays as the lightweight fallback and
## the 64 px tier is painted here from the documented palette. A 128 px or
## 256 px tier only needs an entry in TIER_PIXELS: UVs, padding, generation and
## material assignment all read the effective tile size from this file.
##
## The whole sheet is one texture shared by one material, so raising fidelity
## adds no draw calls and no per-block material instances. Every chunk still
## renders its terrain in a single surface. Padding also scales with the tile,
## which keeps normalised UVs identical across tiers: switching quality rebinds
## one texture and rebuilds no chunk mesh.

enum Tier { LEGACY, DETAILED }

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
const TILE_COUNT := 16
const TILE_COLUMNS := 4

## Half a tile of padding on every edge (8 px at 16 px, 32 px at 64 px). The
## padding is edge-replicated, so the highest mip levels fade into themselves
## instead of into the neighbouring material.
const PADDING_RATIO := 0.5
const LEGACY_PATH := "res://assets/blocks/terrain.png"

const TIER_PIXELS := {
	Tier.LEGACY: 16,
	Tier.DETAILED: 64,
}

# --- Palette -----------------------------------------------------------------
## Warm, muted natural materials. Large surfaces stay inside a narrow value
## range; small highlights and shadows carry the contrast.
const GRASS_DARK := Color("33632f")
const GRASS_BASE := Color("4f8f3f")
const GRASS_LIGHT := Color("6aa84f")
const GRASS_DRY := Color("93a85c")
const GRASS_EDGE := Color("4c7a3a")
const GRASS_ALT_BASE := Color("56843c")
const DIRT_DARK := Color("57402a")
const DIRT_BASE := Color("78593b")
const DIRT_LIGHT := Color("8d6d4a")
const DIRT_PEBBLE := Color("a6906d")
const STONE_DARK := Color("64656b")
const STONE_BASE := Color("85868c")
const STONE_LIGHT := Color("9c9ba0")
const STONE_CRACK := Color("4b4c52")
const SAND_DARK := Color("a89463")
const SAND_BASE := Color("c9b47a")
const SAND_LIGHT := Color("ded0a0")
const SNOW_SHADE := Color("d8e4f2")
const SNOW_BASE := Color("f2f7fc")
const SNOW_SPARK := Color("ffffff")
const BARK_DARK := Color("4a341d")
const BARK_BASE := Color("6b4c2b")
const BARK_LIGHT := Color("87613b")
const GRAIN_DARK := Color("7a5b35")
const GRAIN_BASE := Color("a07c4c")
const GRAIN_LIGHT := Color("b7935e")
const LEAF_DARK := Color("274c2c")
const LEAF_BASE := Color("3a673c")
const LEAF_LIGHT := Color("4f8449")
const LEAF_ALT_BASE := Color("56753a")
const BOARD_SEAM := Color("6b4a28")
const BOARD_DARK := Color("8a6538")
const BOARD_BASE := Color("b78b52")
const BOARD_LIGHT := Color("c99d61")
const COBBLE_MORTAR := Color("4e4f54")
const WATER_DARK := Color("15597f")
const WATER_BASE := Color("1f7fae")
const WATER_LIGHT := Color("62bcd4")
const TABLE_FRAME := Color("6e4a24")

static var _field_cache := {}

# --- Layout ------------------------------------------------------------------

static func tile_px(tier: int) -> int:
	return int(TIER_PIXELS.get(tier, TIER_PIXELS[Tier.DETAILED]))

static func padding_px(tier: int) -> int:
	return int(round(float(tile_px(tier)) * PADDING_RATIO))

static func cell_px(tier: int) -> int:
	return tile_px(tier) + padding_px(tier) * 2

static func atlas_px(tier: int) -> int:
	return cell_px(tier) * TILE_COLUMNS

## Top-left pixel of the *artwork* (not the padded cell) inside the atlas.
static func cell_origin(index: int, tier: int) -> Vector2i:
	var column := index % TILE_COLUMNS
	var row := index / TILE_COLUMNS
	return Vector2i(
		column * cell_px(tier) + padding_px(tier),
		row * cell_px(tier) + padding_px(tier)
	)

static func uv_rect(index: int, tier: int) -> Rect2:
	var atlas := float(atlas_px(tier))
	return Rect2(
		Vector2(cell_origin(index, tier)) / atlas,
		Vector2.ONE * (float(tile_px(tier)) / atlas)
	)

## Rough VRAM cost of the sheet with its mip chain, used by benchmarks and the
## graphics presets to document why the detailed tier stays affordable.
static func estimated_bytes(tier: int) -> int:
	var side := atlas_px(tier)
	return side * side * 4 * 4 / 3

static func has_texture(tier: int) -> bool:
	return TIER_PIXELS.has(tier)

# --- Building ----------------------------------------------------------------

static func build(tier: int) -> ImageTexture:
	var image := _legacy_image() if tier == Tier.LEGACY else _detailed_image()
	return ImageTexture.create_from_image(image)

## The original 16 px sheet, normalised once: the hand-painted grass tops get
## their yellow cast removed and the snow and sand cells get their stable grain.
## This path is unchanged from the previous lightweight renderer, so Low still
## looks exactly as it did.
static func _legacy_image() -> Image:
	var atlas := preload("res://assets/blocks/terrain.png").get_image()
	if atlas.is_compressed():
		atlas.decompress()
	for tile_origin: Vector2i in [Vector2i(0, 0), Vector2i(32, 96)]:
		for y in range(32):
			for x in range(32):
				var source := atlas.get_pixel(tile_origin.x + x, tile_origin.y + y)
				var shade := clampf(source.get_luminance(), 0.25, 0.85)
				atlas.set_pixel(
					tile_origin.x + x,
					tile_origin.y + y,
					Color(0.20 + shade * 0.18, 0.37 + shade * 0.27, 0.20 + shade * 0.13, source.a)
				)
	# On grass sides only green pixels shift; the warm soil pixels stay intact.
	for y in range(32):
		for x in range(32):
			var source := atlas.get_pixel(32 + x, y)
			if source.g > source.r * 1.04:
				var shade := clampf(source.get_luminance(), 0.25, 0.85)
				atlas.set_pixel(32 + x, y, Color(0.20 + shade * 0.17, 0.34 + shade * 0.25, 0.18 + shade * 0.13, source.a))
	for y in range(32):
		for x in range(32):
			var px := clampi(x - 8, 0, 15)
			var py := clampi(y - 8, 0, 15)
			var grain := (px * 37 + py * 71 + px * py * 13) % 23
			var shade := float(grain) / 23.0
			atlas.set_pixel(64 + x, 96 + y, Color(0.88 + shade * 0.09, 0.94 + shade * 0.05, 0.99))
	for y in range(32):
		for x in range(32):
			var px := clampi(x - 8, 0, 15)
			var py := clampi(y - 8, 0, 15)
			var grain := float((px * 19 + py * 31 + px * py * 7) % 17) / 17.0
			atlas.set_pixel(96 + x, 96 + y, Color(0.73 + grain * 0.05, 0.65 + grain * 0.05, 0.47 + grain * 0.05))
	atlas.generate_mipmaps()
	return atlas

## Paints every tile of the detailed tier, pads it and commits one sheet. The
## padding is replicated before mipmaps are generated so no neighbouring
## material can bleed into a tile at distance.
static func _detailed_image() -> Image:
	var size := tile_px(Tier.DETAILED)
	var pad := padding_px(Tier.DETAILED)
	var total := atlas_px(Tier.DETAILED)
	var atlas := Image.create(total, total, false, Image.FORMAT_RGBA8)
	for index in range(TILE_COUNT):
		var tile := Image.create(size, size, false, Image.FORMAT_RGBA8)
		_paint(index, size, tile)
		var padded := _padded(tile, pad)
		atlas.blit_rect(
			padded,
			Rect2i(0, 0, size + pad * 2, size + pad * 2),
			cell_origin(index, Tier.DETAILED) - Vector2i(pad, pad)
		)
	atlas.generate_mipmaps()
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
## Painters work in tile-local pixels at whatever size the tier uses. Structure
## is deliberate: banded fields, then hand-placed tufts, pebbles, cracks, seams
## and knots. Nothing here is an upscale of the original 16 px art.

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
	match index:
		GRASS_TOP:
			_paint_grass(image, size, broad, fine, false)
		GRASS_TOP_ALT:
			_paint_grass(image, size, broad, fine, true)
		GRASS_SIDE:
			_paint_grass_side(image, size, broad, fine)
		DIRT:
			_paint_dirt(image, size, broad, fine)
		STONE:
			_paint_stone(image, size, broad, fine)
		BARK:
			_paint_bark(image, size, broad, fine)
		END_GRAIN:
			_paint_end_grain(image, size, fine)
		LEAVES:
			_paint_leaves(image, size, broad, fine, false)
		LEAVES_ALT:
			_paint_leaves(image, size, broad, fine, true)
		BOARDS:
			_paint_boards(image, size, broad, fine)
		COBBLE:
			_paint_cobble(image, size, broad, fine)
		WATER:
			_paint_water(image, size, broad, fine)
		TABLE_TOP:
			_paint_table_top(image, size, broad, fine)
		TABLE_SIDE:
			_paint_table_side(image, size, broad, fine)
		SNOW:
			_paint_snow(image, size, broad, fine)
		SAND:
			_paint_sand(image, size, broad, fine)

## Two shared smooth fields give every material large-scale variation without
## per-pixel noise. Bands, strokes and blocks are added on top.
static func _fields(size: int) -> Array:
	if _field_cache.has(size):
		return _field_cache[size]
	var broad := _make_field(size, 16, 3, 11)
	var fine := _make_field(size, 32, 6, 37)
	_field_cache[size] = [broad, fine]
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

## Rectangular stroke, used for pebbles, leaf clusters, knots and nails. Voxel
## art wants blocky marks, not round blobs.
static func _block(image: Image, size: int, cx: int, cy: int, width: int, height: int, color: Color, strength: float) -> void:
	for dy in range(height):
		for dx in range(width):
			var px := cx + dx
			var py := cy + dy
			if px < 0 or py < 0 or px >= size or py >= size:
				continue
			image.set_pixel(px, py, image.get_pixel(px, py).lerp(color, strength))

static func _paint_grass(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, alternate: bool) -> void:
	var base := GRASS_ALT_BASE if alternate else GRASS_BASE
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var amount := _banded(broad[index] * 0.4 + fine[index] * 0.6, 5, x, y)
			image.set_pixel(x, y, _mix3(GRASS_DARK, base, GRASS_LIGHT, amount))
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xA11CF if alternate else 0xA11CE
	# Tufts: two or three blades, wider at the base, light and dark green.
	for _tuft in range(maxi(12, size / 2)):
		var tx := rng.randi_range(0, size - 1)
		var ty := rng.randi_range(1, size - 4)
		var height := rng.randi_range(2, 3)
		var light := rng.randf() > 0.45
		for dy in range(height):
			for dx in range(1 if dy < height - 1 else 2):
				var px := clampi(tx + dx, 0, size - 1)
				var py := clampi(ty + dy, 0, size - 1)
				var shade := GRASS_LIGHT if light else GRASS_DARK
				image.set_pixel(px, py, image.get_pixel(px, py).lerp(shade, 0.5))
		_block(image, size, tx, ty + height, 2, 1, GRASS_DARK, 0.35)
	# Dry tips catch the light without turning the field yellow.
	for _tip in range(maxi(3, size / 10)):
		var px := rng.randi_range(0, size - 1)
		var py := rng.randi_range(0, size - 1)
		image.set_pixel(px, py, image.get_pixel(px, py).lerp(GRASS_DRY, 0.45))

static func _paint_grass_side(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	var fringes := PackedFloat32Array()
	fringes.resize(size)
	for x in range(size):
		# Snap the fringe to whole pixels so the edge steps instead of sloping.
		fringes[x] = (floorf((0.26 + _banded(fine[x], 4, x, 0) * 0.12) * float(size)) + 0.5) / float(size)
	for y in range(size):
		var v := (float(y) + 0.5) / float(size)
		for x in range(size):
			var index := y * size + x
			var fringe := fringes[x]
			# A few columns drip one or two pixels down the soil face.
			if fine[index] > 0.62:
				fringe += 0.04
			var color: Color
			if v < fringe:
				color = _mix3(
					GRASS_EDGE.darkened(0.16),
					GRASS_EDGE,
					GRASS_LIGHT,
					_banded(fine[index] * 0.6 + broad[index] * 0.4, 4, x, y)
				)
				if v > fringe - 0.05:
					color = color.darkened(0.12)
			else:
				color = _dirt_pixel(broad[index], fine[index], x, y)
			image.set_pixel(x, y, color)

static func _dirt_pixel(broad: float, fine: float, x: int, y: int) -> Color:
	var color := _mix3(DIRT_DARK, DIRT_BASE, DIRT_LIGHT, _banded(broad * 0.5 + fine * 0.5, 4, x, y))
	# Broken horizontal strata instead of lines all the way across the face.
	if (y % 8) == 0 and _hash01(x / 4, y, 13) > 0.35:
		color = color.lerp(DIRT_DARK, 0.13)
	var speck := _hash01(x, y, 71)
	if speck > 0.972:
		color = color.lerp(DIRT_PEBBLE, 0.5)
	elif speck < 0.028:
		color = color.lerp(DIRT_DARK, 0.45)
	return color

static func _paint_dirt(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			image.set_pixel(x, y, _dirt_pixel(broad[index], fine[index], x, y))
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xD12F
	for _pebble in range(maxi(4, size / 6)):
		var cx := rng.randi_range(0, size - 3)
		var cy := rng.randi_range(0, size - 3)
		var width := rng.randi_range(1, maxi(1, size / 32) + 2)
		var height := rng.randi_range(1, 2)
		_block(image, size, cx, cy, width, height, DIRT_PEBBLE, 0.55)
		_block(image, size, cx, cy + height, width, 1, DIRT_DARK, 0.30)

static func _paint_stone(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var color := _mix3(STONE_DARK, STONE_BASE, STONE_LIGHT, _banded(broad[index] * 0.55 + fine[index] * 0.45, 4, x, y))
			# A warm glow toward the upper left keeps the grey next to the warm
			# palette instead of reading cold blue.
			color = color.lightened((1.0 - (float(x) + float(y)) / float(size * 2)) * 0.06)
			var speck := _hash01(x, y, 131)
			if speck > 0.985:
				color = color.lerp(STONE_LIGHT, 0.40)
			elif speck < 0.015:
				color = color.lerp(STONE_CRACK, 0.40)
			image.set_pixel(x, y, color)
	# Hairline cracks: short jagged one-pixel steps, not one long diagonal.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5709
	for _crack in range(maxi(2, size / 21)):
		var px := rng.randi_range(0, size - 1)
		var py := rng.randi_range(0, size - 1)
		for _step in range(size / 4):
			image.set_pixel(px, py, image.get_pixel(px, py).lerp(STONE_CRACK, 0.50))
			py = posmod(py + 1, size)
			px = posmod(px + (1 if rng.randf() > 0.55 else 0), size)

static func _paint_bark(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	var break_rows := maxi(6, size / 4)
	for x in range(size):
		var u := (float(x) + 0.5) / float(size)
		var ridge := sin(u * TAU * 6.0) * 0.5 + 0.5
		var groove := fmod(u * 6.0, 1.0) < 0.14
		for y in range(size):
			var index := y * size + x
			var color := _mix3(
				BARK_DARK,
				BARK_BASE,
				BARK_LIGHT,
				_banded(ridge * 0.60 + fine[index] * 0.25 + broad[index] * 0.15, 4, x, y)
			)
			if groove:
				color = color.lerp(BARK_DARK, 0.40)
			if (y % break_rows) == 0:
				color = color.lerp(BARK_DARK, 0.18)
			image.set_pixel(x, y, color)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xBA4C
	for _knot in range(maxi(2, size / 21)):
		var cx := rng.randi_range(1, size - 4)
		var cy := rng.randi_range(1, size - 5)
		_block(image, size, cx - 1, cy - 1, 4, 5, BARK_DARK, 0.35)
		_block(image, size, cx, cy, 2, 3, BARK_LIGHT, 0.40)

static func _paint_end_grain(image: Image, size: int, fine: PackedFloat32Array) -> void:
	var center := float(size) * 0.5
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var dx := (float(x) + 0.5 - center) / center
			var dy := (float(y) + 0.5 - center) / center
			var radius := sqrt(dx * dx + dy * dy)
			var rings := sin((radius + fine[index] * 0.12) * TAU * 2.5) * 0.5 + 0.5
			image.set_pixel(x, y, _mix3(
				GRAIN_DARK,
				GRAIN_BASE,
				GRAIN_LIGHT,
				_banded(rings * 0.75 + (1.0 - radius) * 0.2, 5, x, y)
			))
	# Radial checks from the heart outward.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xE4D6
	for _check in range(3):
		var angle := rng.randf() * TAU
		for step in range(size / 2):
			var dist := float(step) / float(size / 2)
			var px := clampi(int(center + cos(angle) * dist * center), 0, size - 1)
			var py := clampi(int(center + sin(angle) * dist * center), 0, size - 1)
			image.set_pixel(px, py, image.get_pixel(px, py).lerp(GRAIN_DARK, 0.40))

static func _paint_leaves(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array, alternate: bool) -> void:
	var base := LEAF_ALT_BASE if alternate else LEAF_BASE
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			image.set_pixel(x, y, _mix3(LEAF_DARK, base, LEAF_LIGHT, _banded(broad[index] * 0.5 + fine[index] * 0.5, 4, x, y)))
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x1EAF if not alternate else 0x1EA0
	# Clumps of leaves with darker gaps between them.
	for _cluster in range(maxi(6, size / 4)):
		var cx := rng.randi_range(0, size - 2)
		var cy := rng.randi_range(0, size - 2)
		var light := rng.randf() > 0.40
		_block(image, size, cx, cy, 2, 2, LEAF_LIGHT if light else LEAF_DARK, 0.40)
	for _gap in range(maxi(4, size / 8)):
		var cx := rng.randi_range(0, size - 1)
		var cy := rng.randi_range(0, size - 3)
		_block(image, size, cx, cy, 1, 2, LEAF_DARK, 0.45)

static func _paint_boards(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	var planks := maxi(4, size / 16)
	var rows := maxi(1, size / planks)
	var seam_rows := maxi(1, size / 64)
	for y in range(size):
		var row := y / rows
		var shift := _hash01(row, 3, 17) * 0.25
		var seam := (y % rows) < seam_rows
		for x in range(size):
			var index := y * size + x
			if seam:
				image.set_pixel(x, y, BOARD_SEAM)
				continue
			var grain := sin((float(x) / float(size) + shift) * TAU * 3.0 + fine[index] * 1.5) * 0.5 + 0.5
			var color := _mix3(BOARD_DARK, BOARD_BASE, BOARD_LIGHT, _banded(grain * 0.55 + broad[index] * 0.30 + fine[index] * 0.15, 4, x, y))
			if (x % maxi(8, size / 4)) == 0 and _hash01(x / maxi(1, size / 16), row, 29) > 0.60:
				color = color.lerp(BOARD_SEAM, 0.35)
			image.set_pixel(x, y, color)
	# Nails at the plank ends.
	for row in range(planks):
		var py := row * rows + rows / 2
		for px: int in [2, size - 3]:
			_block(image, size, px, py, 1, 1, BOARD_SEAM, 0.70)

static func _paint_cobble(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	# Jittered cells: the distance to the nearest and second-nearest centre
	# gives rounded stones and the mortar line between them.
	var cells := maxi(3, size / 16)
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
			if second - best < 0.05:
				color = COBBLE_MORTAR
			else:
				color = _mix3(
					STONE_DARK,
					STONE_BASE,
					STONE_LIGHT,
					_banded(0.35 + shade * 0.40 + broad[index] * 0.15 + fine[index] * 0.10, 4, x, y)
				)
				if second - best < 0.10:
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
	# Sparse foam glints, never a dense sparkle field.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x0CEA
	for _glint in range(maxi(2, size / 6)):
		var px := rng.randi_range(0, size - 2)
		var py := rng.randi_range(0, size - 1)
		_block(image, size, px, py, 2, 1, WATER_LIGHT.lightened(0.25), 0.35)

static func _paint_table_top(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	var frame := maxi(2, size / 16)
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
			image.set_pixel(x, y, color)

static func _paint_table_side(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	_paint_boards(image, size, broad, fine)
	for y in range(maxi(1, size / 6)):
		for x in range(size):
			image.set_pixel(x, y, image.get_pixel(x, y).lerp(TABLE_FRAME, 0.55))

static func _paint_snow(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var color := SNOW_SHADE.lerp(SNOW_BASE, 0.55 + _banded(broad[index] * 0.5 + fine[index] * 0.5, 4, x, y) * 0.45)
			var speck := _hash01(x, y, 211)
			if speck > 0.985:
				color = SNOW_SPARK
			elif speck < 0.02:
				color = color.lerp(SNOW_SHADE, 0.5)
			image.set_pixel(x, y, color)

static func _paint_sand(image: Image, size: int, broad: PackedFloat32Array, fine: PackedFloat32Array) -> void:
	var ripple_rows := maxi(4, size / 8)
	for y in range(size):
		for x in range(size):
			var index := y * size + x
			var u := (float(x) + 0.5) / float(size)
			var v := (float(y) + 0.5) / float(size)
			var ripple := sin(v * TAU * 4.0 + broad[index] * 5.0 + u * 1.5) * 0.5 + 0.5
			var color := _mix3(SAND_DARK, SAND_BASE, SAND_LIGHT, _banded(ripple * 0.6 + fine[index] * 0.4, 4, x, y))
			if (y % ripple_rows) == 0 and _hash01(x / 4, y, 43) > 0.25:
				color = color.lerp(SAND_LIGHT, 0.22)
			var speck := _hash01(x, y, 313)
			if speck > 0.976:
				color = color.lerp(SAND_LIGHT.lightened(0.10), 0.5)
			elif speck < 0.024:
				color = color.lerp(SAND_DARK, 0.45)
			image.set_pixel(x, y, color)
