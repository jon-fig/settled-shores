class_name WorldGenerator
extends RefCounted
## Deterministic, finite terrain generation.
##
## Fills a fixed grid of chunks from a seed: gentle hills, dirt under grass,
## stone deeper down, sparse trees in three deterministic shapes, low decorative
## vegetation and a flat spawn plateau kept clear for the village.
## Version 5 adds continuous climate biomes; version 6 settles generated
## lakes into their connected basins, supports lake edges with retaining banks
## and adds narrow sandy shores; version 7 keeps the same lake seeds but fills
## each basin to its natural spill elevation and carves a shallow bed instead of
## building banks. Versions 1–6 retain their original behavior.
##
## Every placement decision comes from a position+seed hash (never from engine
## RNG state), so the same seed and world dimensions always produce the same
## terrain, plants included.
##
## Canopy safety (Milestone 2): a 1.7 m player capsule needs two blocks of
## clearance, so a canopy that hovers exactly one block above rising terrain is
## a crawlspace the capsule can wedge itself into. Trees are therefore kept a
## minimum distance apart and every canopy volume is sealed afterwards: one-block
## gaps under leaves are filled, and one-wide shafts/pockets inside canopies are
## closed. Foliage stays solid; this only removes spaces a player cannot legally
## stand in.

const BASE_HEIGHT := 18
const HILL_HEIGHT := 8.0
const RIDGE_HEIGHT := 3.0
const SPAWN_LEVEL := 18
const FLAT_RADIUS := 8.0
const FLAT_BLEND := 6.0
const NOISE_FREQUENCY := 0.035
const MIN_TREE_MARGIN := 3
const SPAWN_CLEAR_RADIUS := 9.0
## Trunks are kept at least this far apart (Chebyshev) so neighbouring canopies
## cannot merge into sealed one-block gaps.
const MIN_TREE_SPACING := 5
const GENERATION_VERSION := 7
## Versions 6 and 7: how far generated lake water may settle into connected
## eligible low ground, and the width of the deterministic sandy shore band.
const SETTLE_STEPS := 3
const SHORE_BAND := 2
## Version 7 only: the tallest containment a generated lake may build above its
## natural spill elevation, and the height of each graded bank step.
const LAKE_MAX_BANK := 3
const LAKE_BANK_STEP := 1
const Climate = preload("res://scripts/world/biome_climate.gd")

## Optional phase timings for the diagnostics/benchmark scripts. Off by default
## so ordinary generation pays only a handful of clock reads.
static var profile_enabled := false
static var last_profile: Dictionary = {}
const WATER_LEVEL := 19
static var last_environment: Dictionary = {}

## Tree shapes, chosen deterministically per tree.
const TREE_OAK := 0
const TREE_TALL := 1
const TREE_BUSHY := 2

const DIRS_4 := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

## Fills [param chunks] and returns the player spawn position (feet height).
static func generate(chunks: Dictionary, world_seed: int, chunks_x: int, chunks_z: int, version := GENERATION_VERSION) -> Vector3:
	var width := chunks_x * WorldConfig.CHUNK_SIZE
	var depth := chunks_z * WorldConfig.CHUNK_SIZE
	var center_x := float(width) * 0.5
	var center_z := float(depth) * 0.5

	var noise := FastNoiseLite.new()
	noise.seed = world_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = NOISE_FREQUENCY
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	noise.fractal_gain = 0.5
	var broad := FastNoiseLite.new()
	broad.seed = world_seed ^ 0x5f3759df
	broad.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	broad.frequency = 0.022
	broad.fractal_type = FastNoiseLite.FRACTAL_FBM
	broad.fractal_octaves = 2
	var ridges := FastNoiseLite.new()
	ridges.seed = world_seed ^ 0x16c23b7
	ridges.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	ridges.frequency = 0.065
	ridges.fractal_type = FastNoiseLite.FRACTAL_FBM
	ridges.fractal_octaves = 2

	var climate := Climate.new(world_seed)
	var biomes := PackedByteArray()
	biomes.resize(width * depth)
	var heights := PackedInt32Array()
	heights.resize(width * depth)
	var started_us := Time.get_ticks_usec()
	var phase_us := started_us

	for z in range(depth):
		for x in range(width):
			var height := _height_at(noise, x, z, center_x, center_z)
			if version >= 3 and version < 5:
				var broad_height := float(BASE_HEIGHT) + broad.get_noise_2d(x, z) * 10.5 + noise.get_noise_2d(x, z) * 3.0 + absf(ridges.get_noise_2d(x, z)) * RIDGE_HEIGHT
				var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
				var flatten := 1.0 - clampf((distance - FLAT_RADIUS) / FLAT_BLEND, 0.0, 1.0)
				height = clampi(roundi(lerpf(broad_height, SPAWN_LEVEL, flatten)), 6, WorldConfig.WORLD_HEIGHT - 12)
			if version >= 5:
				var environment: Vector3 = climate.sample(x, z)
				biomes[z * width + x] = Climate.classify(environment)
				var distance := Vector2(x - center_x, z - center_z).length()
				var blend := smoothstep(FLAT_RADIUS, FLAT_RADIUS + FLAT_BLEND, distance)
				var parameters: Vector2 = Climate.terrain_parameters(environment)
				var elevation := 13.0 + environment.z * 15.0 + parameters.x + noise.get_noise_2d(x, z) * parameters.y
				height = clampi(roundi(lerpf(SPAWN_LEVEL, elevation, blend)), 6, WorldConfig.WORLD_HEIGHT - 12)
			heights[z * width + x] = height
	var now_us := Time.get_ticks_usec()
	var timings := {"heightmap_us": now_us - phase_us}
	phase_us = now_us

	for z in range(depth):
		for x in range(width):
			_fill_column(chunks, x, z, heights[z * width + x])
			if version >= 5 and Vector2(x - center_x, z - center_z).length() > FLAT_RADIUS + FLAT_BLEND:
				var definition: Dictionary = Climate.DEFINITIONS[biomes[z * width + x]]
				var top := heights[z * width + x]
				_set_block(chunks, x, top, z, int(definition.surface))
				for y in range(top - 3, top):
					_set_block(chunks, x, y, z, int(definition.subsurface))
	now_us = Time.get_ticks_usec()
	timings["columns_us"] = now_us - phase_us
	phase_us = now_us

	if version >= 2:
		_place_rock_outcrops(chunks, heights, width, depth, center_x, center_z, world_seed, version)
	now_us = Time.get_ticks_usec()
	timings["rocks_us"] = now_us - phase_us
	phase_us = now_us
	var water_columns := {}
	if version >= 7:
		_place_biome_water_natural(chunks, heights, biomes, width, depth, center_x, center_z, water_columns)
	elif version >= 6:
		_place_biome_water_settled(chunks, heights, biomes, width, depth, center_x, center_z, water_columns)
	elif version >= 5:
		_place_biome_water(chunks, heights, biomes, width, depth, center_x, center_z, water_columns)
	elif version >= 3:
		_place_water_features(chunks, heights, width, depth, center_x, center_z, world_seed, water_columns)
	now_us = Time.get_ticks_usec()
	timings["water_us"] = now_us - phase_us
	phase_us = now_us
	if version >= 6:
		_apply_shorelines(chunks, biomes, width, depth, center_x, center_z, world_seed, water_columns)
	now_us = Time.get_ticks_usec()
	timings["shore_us"] = now_us - phase_us
	phase_us = now_us
	var tree_timing := _plant_trees(chunks, heights, width, depth, center_x, center_z, world_seed, version, biomes)
	now_us = Time.get_ticks_usec()
	timings["trees_us"] = now_us - phase_us
	timings["trees_plant_us"] = tree_timing["plant_us"]
	timings["trees_seal_us"] = tree_timing["seal_us"]
	timings["tree_count"] = tree_timing["planted"]
	phase_us = now_us
	if version >= 3:
		_scatter_vegetation(chunks, heights, width, depth, center_x, center_z, world_seed, water_columns)
	else:
		_scatter_vegetation_legacy(chunks, heights, width, depth, center_x, center_z, world_seed)
	if version >= 5:
		for z in range(depth):
			for x in range(width):
				var top := heights[z * width + x]
				var definition: Dictionary = Climate.DEFINITIONS[biomes[z * width + x]]
				if Vector2(x - center_x, z - center_z).length() <= SPAWN_CLEAR_RADIUS:
					continue
				if _get_block(chunks, x, top + 1, z) == Blocks.AIR and not water_columns.has(Vector2i(x, z)) and _hash01(x, z, world_seed + 6521) < float(definition.plant_chance):
					_set_block(chunks, x, top + 1, z, int(definition.plant))
				if _get_block(chunks, x, top + 1, z) == Blocks.AIR and _hash01(x, z, world_seed + 6527) < float(definition.stone_chance):
					_set_block(chunks, x, top + 1, z, Blocks.LOOSE_STONE)
	if version >= 4:
		_place_deposits(chunks, heights, width, depth, world_seed)
	now_us = Time.get_ticks_usec()
	timings["vegetation_us"] = now_us - phase_us
	timings["total_us"] = now_us - started_us
	timings["version"] = version
	timings["chunks_x"] = chunks_x
	timings["chunks_z"] = chunks_z
	last_profile = timings
	last_environment = {"seed": world_seed, "version": version, "width": width, "depth": depth, "biomes": biomes, "heights": heights, "water": water_columns.duplicate()}

	var spawn_x := width / 2
	var spawn_z := depth / 2
	var spawn_height := heights[spawn_z * width + spawn_x]
	return Vector3(float(spawn_x) + 0.5, float(spawn_height) + 1.0, float(spawn_z) + 0.5)

## Fill connected low ground without excavating cliffs. Water remains the existing
## solid spring block, so actors walk on its surface rather than falling in pits.
static func _place_biome_water(chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray, width: int, depth: int, cx: float, cz: float, water: Dictionary) -> void:
	var eligible := {}
	for z in range(depth):
		for x in range(width):
			var index := z * width + x
			if Vector2(x - cx, z - cz).length() <= FLAT_RADIUS + FLAT_BLEND + 2.0:
				continue
			if not bool(Climate.DEFINITIONS[biomes[index]].water) or heights[index] >= WATER_LEVEL:
				continue
			eligible[Vector2i(x, z)] = true
	for cell: Vector2i in eligible:
		var neighbors := 0
		for dir: Vector2i in DIRS_4:
			if eligible.has(cell + dir):
				neighbors += 1
		if neighbors < 2:
			continue
		var top := heights[cell.y * width + cell.x]
		var bed := int(Climate.DEFINITIONS[biomes[cell.y * width + cell.x]].shore)
		_set_block(chunks, cell.x, top, cell.y, bed)
		for y in range(top + 1, WATER_LEVEL + 1):
			_set_block(chunks, cell.x, y, cell.y, Blocks.SPRING)
		water[cell] = WATER_LEVEL
	for cell: Vector2i in water:
		for dir: Vector2i in DIRS_4:
			var shore := cell + dir
			if shore.x < 0 or shore.y < 0 or shore.x >= width or shore.y >= depth or water.has(shore):
				continue
			var top := heights[shore.y * width + shore.x]
			if top <= WATER_LEVEL + 1:
				_set_block(chunks, shore.x, top, shore.y, int(Climate.DEFINITIONS[biomes[shore.y * width + shore.x]].shore))

## Version 6 generation: keep the version 5 lake seeds, settle connected
## eligible low ground into the same basin, then retain every lake edge with
## solid bank material so no water column hangs above open air. This fixes the
## abrupt vertical water walls reported on seed 4242 without a global flood.
static func _place_biome_water_settled(chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray, width: int, depth: int, cx: float, cz: float, water: Dictionary) -> void:
	var eligible := {}
	var seeds: Array[Vector2i] = []
	for z in range(depth):
		for x in range(width):
			var index := z * width + x
			if Vector2(float(x) - cx, float(z) - cz).length() <= FLAT_RADIUS + FLAT_BLEND + 2.0:
				continue
			if not bool(Climate.DEFINITIONS[biomes[index]].water) or heights[index] >= WATER_LEVEL:
				continue
			var cell := Vector2i(x, z)
			eligible[cell] = true
	for cell: Vector2i in eligible:
		var neighbors := 0
		for dir: Vector2i in DIRS_4:
			if eligible.has(cell + dir):
				neighbors += 1
		if neighbors >= 2:
			seeds.append(cell)

	# Bounded breadth-first settling: only cells reachable from an original lake
	# seed within SETTLE_STEPS, so a small pond cannot creep across a whole
	# biome. Every filled cell already satisfies the per-biome water rule.
	var reached := {}
	var frontier := seeds.duplicate()
	for _step in range(SETTLE_STEPS):
		var next: Array[Vector2i] = []
		for cell: Vector2i in frontier:
			for dir: Vector2i in DIRS_4:
				var side := cell + dir
				if not eligible.has(side) or reached.has(side) or water.has(side):
					continue
				reached[side] = true
				next.append(side)
		frontier = next
	for cell: Vector2i in reached:
		if not water.has(cell):
			water[cell] = WATER_LEVEL
	for cell: Vector2i in seeds:
		if not water.has(cell):
			water[cell] = WATER_LEVEL
	for cell: Vector2i in water:
		_fill_water_column(chunks, heights, biomes, cell, width)

	_support_water_edges(chunks, heights, biomes, width, depth, cx, cz, water)

## Version 7 generation: keep the version 6 lake seeds and bounded settling,
## but place the water surface at the basin's natural spill elevation — the
## lowest terrain top touching the basin — allowing at most
## [constant LAKE_MAX_BANK] blocks of containment above it. The bank is built in
## two graded steps, and a second ring is raised a further step outward, so the
## sheer seven-block dams of version 6 cannot occur. Because the surface is
## within a known distance of every rim column, the lip is short by
## construction and no water can hang above open air.
static func _place_biome_water_natural(chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray, width: int, depth: int, cx: float, cz: float, water: Dictionary) -> void:
	var eligible := {}
	var seeds: Array[Vector2i] = []
	for z in range(depth):
		for x in range(width):
			var index := z * width + x
			if Vector2(float(x) - cx, float(z) - cz).length() <= FLAT_RADIUS + FLAT_BLEND + 2.0:
				continue
			if not bool(Climate.DEFINITIONS[biomes[index]].water) or heights[index] >= WATER_LEVEL:
				continue
			var cell := Vector2i(x, z)
			eligible[cell] = true
	for cell: Vector2i in eligible:
		var neighbors := 0
		for dir: Vector2i in DIRS_4:
			if eligible.has(cell + dir):
				neighbors += 1
		if neighbors >= 2:
			seeds.append(cell)

	# The basin is the whole connected eligible low ground, not a fixed number of
	# steps from a seed. Version 6 truncated the low ground after SETTLE_STEPS and
	# then walled the cut edge, which is what produced the artificial dams: the
	# farmost cells it left out were the same flat plain at the same height, not a
	# real rim. Flooding the connected area means the rim is genuine terrain.
	var basin := {}
	var flood_queue: Array[Vector2i] = []
	for cell: Vector2i in seeds:
		if basin.has(cell):
			continue
		basin[cell] = true
		flood_queue.append(cell)
	var flood_head := 0
	while flood_head < flood_queue.size():
		var cell: Vector2i = flood_queue[flood_head]
		flood_head += 1
		for dir: Vector2i in DIRS_4:
			var side := cell + dir
			if not eligible.has(side) or basin.has(side):
				continue
			basin[side] = true
			flood_queue.append(side)

	# Fill each connected basin independently so one region's low rim cannot
	# drain an unrelated lake elsewhere.
	var visited := {}
	for start: Vector2i in basin:
		if visited.has(start):
			continue
		var region: Array[Vector2i] = []
		var queue: Array[Vector2i] = [start]
		visited[start] = true
		var head := 0
		while head < queue.size():
			var cell: Vector2i = queue[head]
			head += 1
			region.append(cell)
			for dir: Vector2i in DIRS_4:
				var side := cell + dir
				if not basin.has(side) or visited.has(side):
					continue
				visited[side] = true
				queue.append(side)
		_fill_natural_basin(chunks, heights, biomes, width, depth, region, water)

## Fills one connected basin up to its spill elevation. Returns the number of
## water columns created (0 when the basin cannot hold water).
static func _fill_natural_basin(chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray, width: int, depth: int, region: Array[Vector2i], water: Dictionary) -> int:
	var members := {}
	var min_bed := WorldConfig.WORLD_HEIGHT
	for cell: Vector2i in region:
		members[cell] = true
		min_bed = mini(min_bed, heights[cell.y * width + cell.x])
	if region.size() < 3:
		return 0

	var rim := WorldConfig.WORLD_HEIGHT
	for cell: Vector2i in region:
		for dir: Vector2i in DIRS_4:
			var side := cell + dir
			if side.x < 0 or side.y < 0 or side.x >= width or side.y >= depth:
				continue
			if members.has(side):
				continue
			rim = mini(rim, _surface_y(chunks, side.x, side.y))
	# Never above sea level and never more than LAKE_MAX_BANK above the spill
	# point: that bound is what keeps every retaining bank short.
	var surface := mini(mini(rim + LAKE_MAX_BANK, WATER_LEVEL), WorldConfig.WORLD_HEIGHT - 2)
	if surface <= min_bed:
		return 0

	var filled := 0
	for cell: Vector2i in region:
		var top := heights[cell.y * width + cell.x]
		if top >= surface:
			continue
		var definition: Dictionary = Climate.DEFINITIONS[biomes[cell.y * width + cell.x]]
		_set_block(chunks, cell.x, top, cell.y, int(definition.shore))
		for y in range(top + 1, surface + 1):
			_set_block(chunks, cell.x, y, cell.y, Blocks.SPRING)
		water[cell] = surface
		filled += 1

	if filled == 0:
		return 0
	# Containment, in two graded steps instead of one sheer face: the first ring
	# reaches the water line, then one outer ring follows a step behind it.
	var banked := {}
	for cell: Vector2i in region:
		for dir: Vector2i in DIRS_4:
			var side := cell + dir
			if members.has(side) or side.x < 0 or side.y < 0 or side.x >= width or side.y >= depth:
				continue
			var top := _surface_y(chunks, side.x, side.y)
			if top < 0 or top >= surface:
				continue
			var material: int = int(Climate.DEFINITIONS[biomes[side.y * width + side.x]].shore)
			for y in range(top + 1, surface + 1):
				_set_block(chunks, side.x, y, side.y, material)
			banked[side] = true
	for cell: Vector2i in banked.keys():
		for dir: Vector2i in DIRS_4:
			var side := cell + dir
			if members.has(side) or banked.has(side) or side.x < 0 or side.y < 0 or side.x >= width or side.y >= depth:
				continue
			var top := _surface_y(chunks, side.x, side.y)
			var target := surface - LAKE_BANK_STEP
			if top < 0 or top >= target:
				continue
			var material: int = int(Climate.DEFINITIONS[biomes[side.y * width + side.x]].shore)
			for y in range(top + 1, target + 1):
				_set_block(chunks, side.x, y, side.y, material)
	return filled

## Carves one lake column to the current water level using its biome bed.
static func _fill_water_column(chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray, cell: Vector2i, width: int) -> void:
	var top := heights[cell.y * width + cell.x]
	var definition: Dictionary = Climate.DEFINITIONS[biomes[cell.y * width + cell.x]]
	_set_block(chunks, cell.x, top, cell.y, int(definition.shore))
	for y in range(top + 1, WATER_LEVEL + 1):
		_set_block(chunks, cell.x, y, cell.y, Blocks.SPRING)

## Fills the column between each lake edge and the water base with the local
## biome bank material. This is what removes unsupported vertical water faces
## against lower desert, plains or spawn-blend terrain.
static func _support_water_edges(chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray, width: int, depth: int, cx: float, cz: float, water: Dictionary) -> void:
	for cell: Vector2i in water.keys():
		for dir: Vector2i in DIRS_4:
			var side := cell + dir
			if side.x < 0 or side.y < 0 or side.x >= width or side.y >= depth or water.has(side):
				continue
			if Vector2(float(side.x) - cx, float(side.y) - cz).length() <= SPAWN_CLEAR_RADIUS:
				continue
			var top := _column_top(chunks, side.x, side.y)
			if top >= WATER_LEVEL:
				continue
			var definition: Dictionary = Climate.DEFINITIONS[biomes[side.y * width + side.x]]
			var material: int = int(definition.shore)
			for y in range(top + 1, WATER_LEVEL + 1):
				_set_block(chunks, side.x, y, side.y, material)

## Highest non-air cell in a generated column, or -1 for an empty column.
static func _column_top(chunks: Dictionary, x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		if _get_block(chunks, x, y, z) != Blocks.AIR:
			return y
	return -1

## Deterministic, narrow sandy shore band. Only low banks in plains and
## temperate forest are converted; wetlands keep mud, deserts are already
## sandy and snowy highlands keep their snow and gravel banks.
static func _apply_shorelines(chunks: Dictionary, biomes: PackedByteArray, width: int, depth: int, cx: float, cz: float, world_seed: int, water: Dictionary) -> void:
	for cell: Vector2i in water:
		for dz in range(-SHORE_BAND, SHORE_BAND + 1):
			for dx in range(-SHORE_BAND, SHORE_BAND + 1):
				var side := Vector2i(cell.x + dx, cell.y + dz)
				if (dx == 0 and dz == 0) or water.has(side):
					continue
				if side.x < 0 or side.y < 0 or side.x >= width or side.y >= depth:
					continue
				if Vector2(float(side.x) - cx, float(side.y) - cz).length() <= SPAWN_CLEAR_RADIUS:
					continue
				var definition: Dictionary = Climate.DEFINITIONS[biomes[side.y * width + side.x]]
				if String(definition.id) not in ["plains", "temperate_forest"]:
					continue
				var y := _surface_y(chunks, side.x, side.y)
				if y < 0 or y > WATER_LEVEL:
					continue
				if _get_block(chunks, side.x, y, side.y) not in [Blocks.GRASS, Blocks.DIRT]:
					continue
				var distance := maxi(absi(dx), absi(dz))
				var chance := 0.72 if distance == 1 else 0.34
				if _hash01(side.x, side.y, world_seed + 7717) > chance:
					continue
				_set_block(chunks, side.x, y, side.y, Blocks.SAND)
				if _hash01(side.x + 5, side.y + 11, world_seed + 7723) < 0.35:
					_set_block(chunks, side.x, y - 1, side.y, Blocks.SAND)

## Highest ground block, ignoring canopies and decorative plants.
static func _surface_y(chunks: Dictionary, x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		var id := _get_block(chunks, x, y, z)
		if id == Blocks.AIR or id == Blocks.LEAVES or id == Blocks.WOOD or Blocks.is_decoration(id):
			continue
		return y
	return -1

## Seed a small exposed seam near spawn, then scatter clusters on outcrops.
static func _place_deposits(chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int, seed: int) -> void:
	var center := Vector2i(width / 2, depth / 2)
	var start := int(_hash01(center.x, center.y, seed) * 4) % 4
	var placed := 0
	for i in range(16):
		var radius := 7 - floori(i / 4.0)
		var pos := center + Vector2i(DIRS_4[(start + i) % 4]) * radius
		var y := heights[pos.y * width + pos.x]
		if _get_block(chunks, pos.x, y, pos.y) == Blocks.GRASS and _get_block(chunks, pos.x, y + 1, pos.y) == Blocks.AIR:
			_set_block(chunks, pos.x, y, pos.y, Blocks.STONE)
			_set_block(chunks, pos.x, y + 1, pos.y, Blocks.LOOSE_STONE)
			placed += 1
			if placed == 2:
				break
	for z in range(1, depth - 1):
		for x in range(1, width - 1):
			var y := heights[z * width + x] + 1
			if _get_block(chunks, x, y, z) == Blocks.STONE and _get_block(chunks, x, y + 1, z) == Blocks.AIR and _hash01(x, z, seed + 89) < 0.3:
				_set_block(chunks, x, y + 1, z, Blocks.LOOSE_STONE)

## Seeded shallow basins. Candidate centers are spaced widely enough to avoid
## puddles; each bowl is carved below its surrounding terrain and receives a
## sand/gravel bank. The spawn clearing is excluded.
static func _place_water_features(chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int, cx: float, cz: float, seed: int, water_columns := {}) -> void:
	var candidates: Array[Vector2i] = []
	for gz in range(8, depth - 8, 16):
		for gx in range(8, width - 8, 16):
			var x := clampi(gx + int(_hash01(gx, gz, seed + 1201) * 9.0) - 4, 7, width - 8)
			var z := clampi(gz + int(_hash01(gx + 31, gz + 17, seed + 1207) * 9.0) - 4, 7, depth - 8)
			if Vector2(float(x) - cx, float(z) - cz).length() < SPAWN_CLEAR_RADIUS + 10.0:
				continue
			candidates.append(Vector2i(x, z))
	if candidates.is_empty():
		return
	var guaranteed := int(_hash01(seed, seed + 61, seed + 1231) * candidates.size())
	for index in range(candidates.size()):
		var center := candidates[index]
		if index != guaranteed and _hash01(center.x, center.y, seed + 1213) > 0.38:
			continue
		_carve_pond(chunks, heights, width, depth, center.x, center.y, seed, water_columns)

static func _carve_pond(chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int, x: int, z: int, seed: int, water_columns := {}) -> void:
	var radius := 3 + int(_hash01(x + 5, z + 9, seed + 1217) * 3.0)
	# Keep the waterline just below the candidate ground and shape a shallow
	# basin around it. Choosing the minimum terrain point here made tall, steep
	# bowl walls on rolling hills.
	var water_y: int = heights[z * width + x] - 1
	if water_y < 6:
		return
	for dz in range(-radius - 1, radius + 2):
		for dx in range(-radius - 1, radius + 2):
			var px := x + dx
			var pz := z + dz
			if px < 1 or pz < 1 or px >= width - 1 or pz >= depth - 1:
				continue
			var d2 := dx * dx + dz * dz
			if d2 <= radius * radius:
				var ground_y: int = heights[pz * width + px]
				if ground_y < water_y - 2:
					for y in range(ground_y + 1, water_y - 2):
						_set_block(chunks, px, y, pz, Blocks.DIRT)
				for y in range(water_y - 1, heights[pz * width + px] + 2):
					_set_block(chunks, px, y, pz, Blocks.AIR)
				_set_block(chunks, px, water_y - 2, pz, Blocks.GRAVEL if _hash01(px, pz, seed + 1223) < 0.2 else Blocks.DIRT)
				_set_block(chunks, px, water_y - 1, pz, Blocks.SPRING)
				water_columns[Vector2i(px, pz)] = water_y - 1
			elif d2 <= (radius + 1) * (radius + 1):
				var bank_y: int = heights[pz * width + px]
				if bank_y < water_y:
					for y in range(bank_y + 1, water_y + 1):
						_set_block(chunks, px, y, pz, Blocks.DIRT)
					bank_y = water_y
				if _get_block(chunks, px, bank_y, pz) == Blocks.GRASS or bank_y == water_y:
					_set_block(chunks, px, bank_y, pz, Blocks.SAND if _hash01(px, pz, seed + 1229) < 0.7 else Blocks.GRAVEL)

## Small coherent deposits on exposed terrain. Candidate cells must sit on a
## slope, keeping flat grass readable while making stone discoverable away from
## the spawn spring. Every choice is coordinate-hash based.
static func _place_rock_outcrops(chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int, center_x: float, center_z: float, seed: int, version: int) -> void:
	var chance := 0.045 if version == 2 else 0.12
	for z in range(2, depth - 2):
		for x in range(2, width - 2):
			if Vector2(float(x) - center_x, float(z) - center_z).length() < SPAWN_CLEAR_RADIUS + 4.0:
				continue
			var top: int = heights[z * width + x]
			var high := 0
			for dir: Vector2i in DIRS_4:
				high = maxi(high, heights[(z + dir.y) * width + x + dir.x] - top)
			if high < 2 or _hash01(x + 71, z + 113, seed + 19) > chance:
				continue
			var size := 1 + int(_hash01(x + 17, z + 29, seed + 23) * 3.0)
			for i in range(size):
				var dx := int(_hash01(x + i * 13, z + i * 7, seed + 31) * 3.0) - 1
				var dz := int(_hash01(x + i * 19, z + i * 11, seed + 37) * 3.0) - 1
				var px := x + dx
				var pz := z + dz
				var py: int = heights[pz * width + px] + 1
				if _get_block(chunks, px, py, pz) == Blocks.AIR:
					_set_block(chunks, px, py, pz, Blocks.STONE)

static func _height_at(noise: FastNoiseLite, x: int, z: int, center_x: float, center_z: float) -> int:
	var value := noise.get_noise_2d(float(x), float(z))
	var height := float(BASE_HEIGHT) + value * HILL_HEIGHT
	var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
	var flatten := 1.0 - clampf((distance - FLAT_RADIUS) / FLAT_BLEND, 0.0, 1.0)
	height = lerpf(height, float(SPAWN_LEVEL), flatten)
	return clampi(int(round(height)), 6, WorldConfig.WORLD_HEIGHT - 12)

static func _fill_column(chunks: Dictionary, x: int, z: int, height: int) -> void:
	# Initial fill runs before any decoration or pond exists, so the column can
	# be written straight into the chunk buffer instead of going through the
	# validated per-block setter. Counts are updated exactly as set_block() does.
	var chunk_pos := Vector2i(x / WorldConfig.CHUNK_SIZE, z / WorldConfig.CHUNK_SIZE)
	var chunk: Chunk = chunks.get(chunk_pos)
	if chunk == null:
		return
	var local_x := x % WorldConfig.CHUNK_SIZE
	var local_z := z % WorldConfig.CHUNK_SIZE
	var layer_stride := WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
	var data := chunk.blocks
	for y in range(height + 1):
		var block_id := Blocks.STONE
		if y == height:
			block_id = Blocks.GRASS
		elif y >= height - 3:
			block_id = Blocks.DIRT
		data[y * layer_stride + local_z * WorldConfig.CHUNK_SIZE + local_x] = block_id
	chunk.blocks = data
	chunk._non_air_count += height + 1
	chunk._max_non_air_y = maxi(chunk._max_non_air_y, height)
	chunk.modified = true

# ---------------------------------------------------------------------------
# Trees
# ---------------------------------------------------------------------------

static func _plant_trees(
	chunks: Dictionary,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	version: int,
	biomes := PackedByteArray()
) -> Dictionary:
	var planted: Array[Vector2i] = []
	var volumes: Array[AABB] = []
	var plant_started := Time.get_ticks_usec()

	for z in range(MIN_TREE_MARGIN, depth - MIN_TREE_MARGIN):
		for x in range(MIN_TREE_MARGIN, width - MIN_TREE_MARGIN):
			var tree_chance := WorldConfig.TREE_CHANCE
			if version >= 5:
				tree_chance = float(Climate.DEFINITIONS[biomes[z * width + x]].trees)
			if _hash01(x, z, world_seed) > tree_chance:
				continue
			var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
			if distance < FLAT_RADIUS + 3.0:
				continue
			if _too_close(planted, x, z):
				continue
			if version >= 3 and not _gentle_site(heights, width, depth, x, z):
				continue

			var base_y: int = heights[z * width + x]
			if version >= 3 and _get_block(chunks, x, base_y, z) not in ([Blocks.GRASS, Blocks.SNOW, Blocks.MUD] if version >= 5 else [Blocks.GRASS]):
				continue
			if version >= 5 and _get_block(chunks, x, base_y + 1, z) != Blocks.AIR:
				continue
			# Height of the ground where the trunk stands; canopies may overhang
			# steeper neighbours, which the sealing pass below handles.
			var variant := int(_hash01(x + 101, z + 211, world_seed) * 3.0)
			if version >= 5 and bool(Climate.DEFINITIONS[biomes[z * width + x]].conifer):
				variant = TREE_TALL
			var trunk_height := 4 + int(_hash01(x + 17, z + 31, world_seed) * 3.0)
			match variant:
				TREE_TALL:
					trunk_height += 2
				TREE_BUSHY:
					trunk_height = maxi(3, trunk_height - 1)
			if base_y + trunk_height + 5 >= WorldConfig.WORLD_HEIGHT:
				continue

			_place_tree(chunks, x, base_y, z, trunk_height, variant, version >= 5)
			planted.append(Vector2i(x, z))
			volumes.append(_tree_volume(x, base_y, z, trunk_height))

	# Small worlds (and unlucky seeds) can have every candidate inside the clear
	# spawn area. Guarantee at least one tree so the biome never generates bare.
	if planted.is_empty():
		var fallback := _plant_fallback_tree(chunks, heights, width, depth, center_x, center_z, world_seed, version)
		if fallback.has_volume():
			volumes.append(fallback)

	var plant_us := Time.get_ticks_usec() - plant_started
	var seal_started := Time.get_ticks_usec()
	_seal_canopies(chunks, volumes)
	return {
		"planted": planted.size(),
		"plant_us": plant_us,
		"seal_us": Time.get_ticks_usec() - seal_started,
	}

## Plants a single oak on the highest-hash valid cell outside the spawn plateau.
## Returns its canopy volume, or an empty AABB when the world has no room.
static func _plant_fallback_tree(
	chunks: Dictionary,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	version: int
) -> AABB:
	var best := Vector2i(-1, -1)
	var best_score := -1.0
	for z in range(MIN_TREE_MARGIN, depth - MIN_TREE_MARGIN):
		for x in range(MIN_TREE_MARGIN, width - MIN_TREE_MARGIN):
			var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
			if distance < FLAT_RADIUS + 1.0:
				continue
			var base_y: int = heights[z * width + x]
			if version >= 3 and (_get_block(chunks, x, base_y, z) != Blocks.GRASS or not _gentle_site(heights, width, depth, x, z)):
				continue
			if base_y + 11 >= WorldConfig.WORLD_HEIGHT:
				continue
			var score := _hash01(x + 3, z + 5, world_seed)
			if score > best_score:
				best_score = score
				best = Vector2i(x, z)
	if best.x < 0:
		return AABB()
	var base_y: int = heights[best.y * width + best.x]
	_place_tree(chunks, best.x, base_y, best.y, 5, TREE_OAK)
	return _tree_volume(best.x, base_y, best.y, 5)

static func _too_close(planted: Array[Vector2i], x: int, z: int) -> bool:
	for other: Vector2i in planted:
		if maxi(absi(x - other.x), absi(z - other.y)) < MIN_TREE_SPACING:
			return true
	return false

static func _gentle_site(heights: PackedInt32Array, width: int, depth: int, x: int, z: int) -> bool:
	var base: int = heights[z * width + x]
	for dir: Vector2i in DIRS_4:
		if abs(heights[(z + dir.y) * width + x + dir.x] - base) > 1:
			return false
	return true

static func _tree_volume(x: int, base_y: int, z: int, trunk_height: int) -> AABB:
	# Canopy max radius 2 plus a lean/prune margin, widened by one cell so the
	# seal pass also closes one-wide slots between two neighbouring canopies.
	# The volume reaches below the trunk because a canopy on a hillside overhangs
	# terrain notches that must be sealed too.
	var extents := Vector3(12.0, float(trunk_height + 12), 12.0)
	return AABB(Vector3(float(x) - 6.0, float(base_y - 4), float(z) - 6.0), extents)

## Places one deterministic tree. The caller guarantees the trunk column's
## ground height; the canopy is centred on the trunk with a small computed lean
## so two trees of the same variant still differ.
static func _place_tree(
	chunks: Dictionary,
	x: int,
	base_y: int,
	z: int,
	trunk_height: int,
	variant: int,
	safe_branches := false
) -> void:
	for i in range(trunk_height):
		_set_block(chunks, x, base_y + 1 + i, z, Blocks.WOOD)

	var top := base_y + trunk_height
	var salt := x * 92837111 ^ z * 689287499 ^ variant * 283923481
	var lean_x := 0 if variant == TREE_TALL else int(_hash01(x + 5, z + 7, 91) * 3.0) - 1
	var lean_z := 0 if variant == TREE_TALL else int(_hash01(x + 11, z + 13, 93) * 3.0) - 1
	var center_x := x + lean_x
	var center_z := z + lean_z

	# Short visible branches under the crown, so foliage does not float above the
	# trunk. They are placed first and leaves only fill air, so the wood survives.
	var branch_count := 1 + int(_hash01(x + 23, z + 29, 97) * 2.0)
	for index in range(branch_count):
		var dir: Vector2i = DIRS_4[int(_hash01(x + index * 7, z + index * 11, 101) * 4.0) % 4]
		var branch_y := top - 2 + (index % 2)
		if safe_branches:
			continue
		_set_block(chunks, x + dir.x, branch_y, z + dir.y, Blocks.WOOD, true)
		_set_block(chunks, x + dir.x * 2, branch_y, z + dir.y * 2, Blocks.WOOD, true)

	match variant:
		TREE_TALL:
			# Narrow, conical five-layer crown with a small tip.
			_crown_layer(chunks, center_x, top - 2, center_z, 2, salt + 1, 0.10)
			_crown_layer(chunks, center_x, top - 1, center_z, 2, salt + 2, 0.14)
			_crown_layer(chunks, center_x, top, center_z, 1, salt + 3, 0.06)
			_crown_layer(chunks, center_x, top + 1, center_z, 1, salt + 4, 0.12)
			_crown_layer(chunks, center_x, top + 2, center_z, 0, salt + 5, 0.0)
		TREE_BUSHY:
			# Wide, rounded crown that sits low on a short trunk.
			_crown_layer(chunks, center_x, top - 2, center_z, 2, salt + 1, 0.12)
			_crown_layer(chunks, center_x, top - 1, center_z, 2, salt + 2, 0.18)
			_crown_layer(chunks, center_x, top, center_z, 2, salt + 3, 0.24)
			_crown_layer(chunks, center_x, top + 1, center_z, 1, salt + 4, 0.16)
			_crown_layer(chunks, center_x, top + 2, center_z, 1, salt + 5, 0.20)
		_:
			# Oak: broad layered crown with a rounded top.
			_crown_layer(chunks, center_x, top - 1, center_z, 2, salt + 1, 0.10)
			_crown_layer(chunks, center_x, top, center_z, 2, salt + 2, 0.16)
			_crown_layer(chunks, center_x, top + 1, center_z, 1, salt + 3, 0.08)
			_crown_layer(chunks, center_x, top + 2, center_z, 0, salt + 4, 0.0)

## One horizontal canopy slice. Corners are dropped for radii above one, and a
## deterministic fraction of the edge cells are pruned so silhouettes are not
## identical rectangles.
static func _crown_layer(
	chunks: Dictionary,
	cx: int,
	y: int,
	cz: int,
	radius: int,
	salt: int,
	prune_chance := 0.0
) -> void:
	for dx in range(-radius, radius + 1):
		for dz in range(-radius, radius + 1):
			if radius >= 2 and absi(dx) == radius and absi(dz) == radius:
				continue
			var on_edge := absi(dx) == radius or absi(dz) == radius
			if on_edge and prune_chance > 0.0 and _hash01(cx + dx * 13, cz + dz * 17, salt) < prune_chance:
				continue
			_set_block(chunks, cx + dx, y, cz + dz, Blocks.LEAVES, true)

## Closes canopy spaces that a player capsule can enter but not escape.
## Two rules, both only inside the bounding volume of a generated tree:
##   1. An air cell with a leaf above and solid ground below is a one-block-high
##      crawlspace under an overhanging canopy: fill it.
##   2. An air cell with solid sides on all four axes, solid ground below and a
##      solid ceiling within three blocks is a one-wide shaft/pocket: fill it.
static func _seal_canopies(chunks: Dictionary, volumes: Array[AABB]) -> void:
	var width := 0
	var depth := 0
	for chunk_pos: Vector2i in chunks.keys():
		width = maxi(width, (chunk_pos.x + 1) * WorldConfig.CHUNK_SIZE)
		depth = maxi(depth, (chunk_pos.y + 1) * WorldConfig.CHUNK_SIZE)

	# A skirt fill can create the fourth wall of a neighbouring shaft, so repeat
	# until a pass changes nothing (three passes is plenty for these shapes).
	for _pass in range(3):
		var fills := 0
		for volume: AABB in volumes:
			var min_x := maxi(0, int(volume.position.x))
			var max_x := mini(width - 1, int(volume.end.x))
			var min_z := maxi(0, int(volume.position.z))
			var max_z := mini(depth - 1, int(volume.end.z))
			var min_y := maxi(1, int(volume.position.y))
			var max_y := mini(WorldConfig.WORLD_HEIGHT - 2, int(volume.end.y))

			# Resolve each column's chunk once per volume (including a one-cell
			# margin) instead of doing a world->chunk lookup for every neighbour
			# test. The scan order and fill rules are unchanged, so the sealed
			# terrain is byte-identical.
			var col_x0 := maxi(0, min_x - 1)
			var col_x1 := mini(width - 1, max_x + 1)
			var col_z0 := maxi(0, min_z - 1)
			var col_z1 := mini(depth - 1, max_z + 1)
			var col_w := col_x1 - col_x0 + 1
			var col_chunks: Array[Chunk] = []
			var col_base := PackedInt32Array()
			for z in range(col_z0, col_z1 + 1):
				for x in range(col_x0, col_x1 + 1):
					col_chunks.append(chunks.get(Vector2i(x / WorldConfig.CHUNK_SIZE, z / WorldConfig.CHUNK_SIZE)))
					col_base.append((z % WorldConfig.CHUNK_SIZE) * WorldConfig.CHUNK_SIZE + (x % WorldConfig.CHUNK_SIZE))

			# Bottom-up so a cell filled as a skirt can act as support for the next.
			for y in range(min_y, max_y + 1):
				for z in range(min_z, max_z + 1):
					var row := (z - col_z0) * col_w
					for x in range(min_x, max_x + 1):
						var column := row + (x - col_x0)
						var chunk: Chunk = col_chunks[column]
						if chunk == null:
							continue
						var index := y * 256 + col_base[column]
						if int(chunk.blocks[index]) != Blocks.AIR:
							continue
						var above := _cached_block(col_chunks, col_base, column, y + 1) if y + 1 < WorldConfig.WORLD_HEIGHT else Blocks.AIR
						var below := _cached_block(col_chunks, col_base, column, y - 1) if y > 0 else Blocks.AIR
						if above == Blocks.LEAVES and Blocks.is_solid(below) and not Blocks.is_decoration(below):
							_fill_canopy_cell(chunk, index, y)
							fills += 1
							continue
						if not Blocks.is_solid(below):
							continue
						var sides := 0
						if x > 0 and Blocks.is_solid(_cached_block(col_chunks, col_base, column - 1, y)):
							sides += 1
						if x < width - 1 and Blocks.is_solid(_cached_block(col_chunks, col_base, column + 1, y)):
							sides += 1
						if z > 0 and Blocks.is_solid(_cached_block(col_chunks, col_base, column - col_w, y)):
							sides += 1
						if z < depth - 1 and Blocks.is_solid(_cached_block(col_chunks, col_base, column + col_w, y)):
							sides += 1
						if sides < 4:
							continue
						if _has_ceiling(chunk, index, y, 3):
							_fill_canopy_cell(chunk, index, y)
							fills += 1
		if fills == 0:
			break

static func _cached_block(col_chunks: Array[Chunk], col_base: PackedInt32Array, column: int, y: int) -> int:
	if column < 0 or column >= col_chunks.size() or y < 0 or y >= WorldConfig.WORLD_HEIGHT:
		return Blocks.AIR
	var chunk: Chunk = col_chunks[column]
	if chunk == null:
		return Blocks.AIR
	return int(chunk.blocks[y * 256 + col_base[column]])

## Writes a sealing leaf and keeps the chunk's cached counters in sync.
static func _fill_canopy_cell(chunk: Chunk, index: int, y: int) -> void:
	var data := chunk.blocks
	data[index] = Blocks.LEAVES
	chunk.blocks = data
	chunk._non_air_count += 1
	chunk._max_non_air_y = maxi(chunk._max_non_air_y, y)
	chunk.modified = true

static func _has_ceiling(chunk: Chunk, index: int, y: int, distance: int) -> bool:
	for offset in range(1, distance + 1):
		if y + offset >= WorldConfig.WORLD_HEIGHT:
			return false
		if Blocks.is_solid(int(chunk.blocks[(y + offset) * 256 + index % 256])):
			return true
	return false

# ---------------------------------------------------------------------------
# Decorative vegetation
# ---------------------------------------------------------------------------

## Sparse grass tufts, flowers and bushes on grass columns that have clear air
## above them (so plants never replace trunks or leaves). The spawn plateau is
## deliberately kept free of bushes so the starting area stays open.
static func _scatter_vegetation(
	chunks: Dictionary,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	water_columns: Dictionary
) -> void:
	for z in range(depth):
		for x in range(width):
			var top: int = heights[z * width + x]
			var y := top + 1
			if y + 1 >= WorldConfig.WORLD_HEIGHT:
				continue
			var chunk: Chunk = chunks.get(Vector2i(x / WorldConfig.CHUNK_SIZE, z / WorldConfig.CHUNK_SIZE))
			if chunk == null:
				continue
			var local_x := x % WorldConfig.CHUNK_SIZE
			var local_z := z % WorldConfig.CHUNK_SIZE
			if int(chunk.blocks[top * 256 + local_z * WorldConfig.CHUNK_SIZE + local_x]) not in [Blocks.GRASS, Blocks.MUD]:
				continue
			if int(chunk.blocks[y * 256 + local_z * WorldConfig.CHUNK_SIZE + local_x]) != Blocks.AIR:
				continue
			var roll := _hash01(x * 3 + 7, z * 5 + 13, world_seed + 5)
			var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
			var slope := 0
			for dir: Vector2i in DIRS_4:
				var nx := clampi(x + dir.x, 0, width - 1)
				var nz := clampi(z + dir.y, 0, depth - 1)
				slope = maxi(slope, absi(top - heights[nz * width + nx]))
			var shore := _near_water(water_columns, x, top, z)
			var density := 0.28 if shore else (0.55 if slope >= 3 else (1.12 if slope <= 1 else 0.8))
			if roll < WorldConfig.BUSH_CHANCE * density and distance > SPAWN_CLEAR_RADIUS:
				chunk.set_block(Vector3i(local_x, y, local_z), Blocks.BUSH)
			elif roll < (WorldConfig.BUSH_CHANCE + WorldConfig.FLOWER_CHANCE) * density:
				var pick := _hash01(x + 3, z + 9, world_seed + 1)
				if pick < 0.4:
					chunk.set_block(Vector3i(local_x, y, local_z), Blocks.FLOWER_RED)
				elif pick < 0.75:
					chunk.set_block(Vector3i(local_x, y, local_z), Blocks.FLOWER_YELLOW)
				else:
					chunk.set_block(Vector3i(local_x, y, local_z), Blocks.FLOWER_BLUE)
			elif roll < (WorldConfig.BUSH_CHANCE + WorldConfig.FLOWER_CHANCE + WorldConfig.GRASS_CHANCE) * density:
				chunk.set_block(Vector3i(local_x, y, local_z), Blocks.TALL_GRASS)

## Kept byte-for-byte in behavior for version 1 and 2 save regeneration.
static func _scatter_vegetation_legacy(chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int, center_x: float, center_z: float, world_seed: int) -> void:
	for z in range(depth):
		for x in range(width):
			var top: int = heights[z * width + x]
			var y := top + 1
			if y + 1 >= WorldConfig.WORLD_HEIGHT or _get_block(chunks, x, y, z) != Blocks.AIR:
				continue
			var roll := _hash01(x * 3 + 7, z * 5 + 13, world_seed + 5)
			var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
			if roll < WorldConfig.BUSH_CHANCE and distance > SPAWN_CLEAR_RADIUS:
				_set_block(chunks, x, y, z, Blocks.BUSH)
			elif roll < WorldConfig.BUSH_CHANCE + WorldConfig.FLOWER_CHANCE:
				var pick := _hash01(x + 3, z + 9, world_seed + 1)
				if pick < 0.4:
					_set_block(chunks, x, y, z, Blocks.FLOWER_RED)
				elif pick < 0.75:
					_set_block(chunks, x, y, z, Blocks.FLOWER_YELLOW)
				else:
					_set_block(chunks, x, y, z, Blocks.FLOWER_BLUE)
			elif roll < WorldConfig.BUSH_CHANCE + WorldConfig.FLOWER_CHANCE + WorldConfig.GRASS_CHANCE:
				_set_block(chunks, x, y, z, Blocks.TALL_GRASS)

## Water proximity from the pond carve pass instead of probing 100 voxels per
## grass column. water_columns maps a column to its water surface Y; the
## original test accepted water two cells below to one above the column top.
static func _near_water(water_columns: Dictionary, x: int, y: int, z: int) -> bool:
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var water_y: Variant = water_columns.get(Vector2i(x + dx, z + dz))
			if water_y == null:
				continue
			var level := int(water_y)
			if level >= y - 2 and level <= y + 1:
				return true
	return false

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func _get_block(chunks: Dictionary, world_x: int, y: int, world_z: int) -> int:
	if y < 0 or y >= WorldConfig.WORLD_HEIGHT:
		return Blocks.AIR
	var chunk: Chunk = chunks.get(WorldConfig.world_to_chunk(Vector3i(world_x, y, world_z)))
	if chunk == null:
		return Blocks.AIR
	return chunk.get_block(Vector3i(
		posmod(world_x, WorldConfig.CHUNK_SIZE),
		y,
		posmod(world_z, WorldConfig.CHUNK_SIZE)
	))

static func _set_block(
	chunks: Dictionary,
	world_x: int,
	y: int,
	world_z: int,
	block_id: int,
	only_if_air := false
) -> void:
	if y < 0 or y >= WorldConfig.WORLD_HEIGHT:
		return
	var chunk_pos := WorldConfig.world_to_chunk(Vector3i(world_x, y, world_z))
	var chunk: Chunk = chunks.get(chunk_pos)
	if chunk == null:
		return
	var local := Vector3i(
		posmod(world_x, WorldConfig.CHUNK_SIZE),
		y,
		posmod(world_z, WorldConfig.CHUNK_SIZE)
	)
	if only_if_air and chunk.get_block(local) != Blocks.AIR:
		return
	chunk.set_block(local, block_id)

## Stable 0..1 hash used for placement (independent of engine RNG state).
static func _hash01(x: int, z: int, world_seed: int) -> float:
	var h: int = x * 73856093 ^ z * 19349663 ^ world_seed * 83492791
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0x7FFFFFFF) / float(0x7FFFFFFF)
