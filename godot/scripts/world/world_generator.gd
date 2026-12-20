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
## building banks. Version 9 introduced finite natural islands with the original
## Round 3 vegetation. Version 10 keeps the same terrain, woodland clustering and
## inland water but adds Round 4 tree markers and expanded ground vegetation.
## Version 11 is the current default: Round 10 generation is unchanged for
## Temperate, Tropical and Highland, while Arid islands use the palm-grove layout
## and Custom worlds can scale stone outcrops. Version 8 is the retired Round 1
## prototype and is no longer generated. Versions 1–7 retain their original
## behavior for existing saves, and version 9 saves keep regenerating their
## original plants in untouched chunks instead of acquiring the newer markers.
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
## Arid palm groves may stand closer than oaks: palms carry no ground-level
## canopy, so the one-block crawlspace rule does not apply to them.
const PALM_SPACING := 4
const GENERATION_VERSION := 7
## Retired Round 1 prototype. Saves carrying this version are rejected rather
## than regenerated with a different algorithm.
const RETIRED_PROTOTYPE_VERSION := 8
## Original finite natural world. Version 9 keeps the Round 3 vegetation and
## voxel trees so existing v9 saves regenerate unchanged terrain in untouched
## chunks. It is still selectable for old saves.
const V9_NATURAL_VERSION := 9
## Round 4 tree markers and vegetation. Kept as an explicit boundary because
## version 11 changes Arid palms and resource abundance without touching the
## marker scheme.
const V10_NATURAL_VERSION := 10
const V11_NATURAL_VERSION := 11
## Round 5 vegetation variety: dead trees, cacti, birch, willow, reeds, ferns
## and denser shrubs. Gated so earlier saves keep their original markers.
const V12_NATURAL_VERSION := 12
## Version 13 adds local freshwater wetlands using saved settings.
const V13_WETLAND_VERSION := 13
## Version 14 adds small natural cobblestone deposits near exposed rock and
## slopes. Earlier versions keep their exact original surface blocks.
const V14_COBBLESTONE_VERSION := 14
## Version 15 adds natural solid melon clusters: common in Tropical, rare in
## Temperate and absent in Arid worlds. Earlier versions stay unchanged.
const V15_MELON_VERSION := 15
const V16_INLAND_FERNS := 16
const V17_LEAF_SHRUBS := 17
const V18_FOOD_BALANCE := 18
const V19_HIGHLAND_FOOD := 19
const V20_HIGHLAND_BERRY_BOOST := 20
const NATURAL_VERSION := V20_HIGHLAND_BERRY_BOOST
const PROTOTYPE_VERSION := NATURAL_VERSION
const MELON_CHANCE_TROPICAL := 0.004
const TEMPERATE_BERRY_ALLOCATION := 0.54
const HIGHLAND_BERRY_ALLOCATION := 1.40
const HIGHLAND_BERRY_ALLOCATION_V20 := 2.20
const MELON_CHANCE_TEMPERATE := 0.001
const MELON_CLUSTER_MAX := 2
const FERN_SCATTER_FACTOR := 0.55
const ROUND5_BERRY_ALLOCATION := 0.58

## True for both finite-island versions. Round 4 markers are gated separately by
## [method uses_round4_markers] so v9 data stays byte-identical when regenerated.
static func is_natural_version(version: int) -> bool:
	return version >= V9_NATURAL_VERSION

static func uses_round4_markers(version: int) -> bool:
	return version >= V10_NATURAL_VERSION

## Round 7 vegetation balance: Arid islands use palm groves and Custom worlds
## can scale stone outcrops. Earlier versions keep their exact original layout.
static func uses_round7_balance(version: int) -> bool:
	return version >= V11_NATURAL_VERSION

static func uses_round5_vegetation(version: int) -> bool:
	return version >= V12_NATURAL_VERSION

## Round 2 cobblestone deposits. Gated so every earlier save regenerates its
## untouched chunks byte-for-byte as before.
static func uses_cobblestone_deposits(version: int) -> bool:
	return version >= V14_COBBLESTONE_VERSION

## Part 2 wild melon clusters. Gated so earlier saves regenerate unchanged.
static func uses_melon_clusters(version: int) -> bool:
	return version >= V15_MELON_VERSION
const GenSettings = preload("res://scripts/world/generation_settings.gd")
## Natural-world sea level. Ocean fills every column at or below this height and
## every map edge keeps this many cells of open water.
const V8_SEA_LEVEL := 12
const V8_OCEAN_BUFFER := 4
## A 16×16-ish core around spawn stays dry and nearly level for early building;
## the blend eases it into the surrounding lowlands instead of a square platform.
const V8_SPAWN_RADIUS := 8.0
const V8_SPAWN_BLEND := 8.0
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
static func generate(chunks: Dictionary, world_seed: int, chunks_x: int, chunks_z: int, version := GENERATION_VERSION, prototype_settings: Dictionary = {}) -> Vector3:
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
	var v8 := {}
	var v8_palette: Array = []
	var land_weights := PackedFloat32Array()
	if is_natural_version(version):
		v8 = GenSettings.normalized(prototype_settings)
		var prototype_map := _build_v8_heightmap(
			world_seed, width, depth, center_x, center_z, v8
		)
		heights = prototype_map["heights"]
		biomes = prototype_map["biomes"]
		land_weights = prototype_map["land_weights"]
		v8_palette = prototype_map["palette"]
	else:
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

	if version >= 2 and not is_natural_version(version):
		_place_rock_outcrops(chunks, heights, width, depth, center_x, center_z, world_seed, version)
	now_us = Time.get_ticks_usec()
	timings["rocks_us"] = now_us - phase_us
	phase_us = now_us
	var water_columns := {}
	var v8_water := {}
	if is_natural_version(version):
		v8_water = _place_v8_water(
			chunks, heights, biomes, land_weights, width, depth,
			center_x, center_z, world_seed, v8, water_columns
		)
	elif version >= 7:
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
	if version >= 6 and not is_natural_version(version):
		_apply_shorelines(chunks, biomes, width, depth, center_x, center_z, world_seed, water_columns)
	now_us = Time.get_ticks_usec()
	timings["shore_us"] = now_us - phase_us
	phase_us = now_us
	if is_natural_version(version):
		_apply_v8_surfaces(chunks, heights, biomes, land_weights, width, depth, world_seed, water_columns, v8_palette, v8)
	var wetland_biomes := biomes.duplicate()
	if version >= V13_WETLAND_VERSION:
		_apply_wetland_banks(chunks, heights, wetland_biomes, land_weights, width, depth,
			center_x, center_z, world_seed, v8, water_columns)
	var tree_timing := {}
	var round4 := uses_round4_markers(version)
	var round5 := uses_round5_vegetation(version)
	if is_natural_version(version):
		tree_timing = _plant_trees_v8(
			chunks, heights, wetland_biomes, width, depth, center_x, center_z,
			world_seed, v8, water_columns, round4, round5, version >= V13_WETLAND_VERSION
		)
		if round4:
			var palms := _plant_palms_v8(
				chunks, heights, width, depth, center_x, center_z, world_seed, v8,
				water_columns, uses_round7_balance(version)
			)
			tree_timing["planted"] = int(tree_timing["planted"]) + palms
		if round5:
			var cacti := _plant_cacti_v8(
				chunks, heights, wetland_biomes, width, depth, center_x, center_z,
				world_seed, water_columns, float(v8["vegetation"])
			)
			tree_timing["planted"] = int(tree_timing["planted"]) + cacti
			var reeds := _plant_reeds_ferns_v8(
				chunks, heights, wetland_biomes, width, depth, center_x, center_z,
				world_seed, water_columns, float(v8["vegetation"]), v8, version >= V16_INLAND_FERNS
			)
			tree_timing["planted"] = int(tree_timing["planted"]) + reeds
	else:
		tree_timing = _plant_trees(chunks, heights, width, depth, center_x, center_z, world_seed, version, biomes)
	now_us = Time.get_ticks_usec()
	timings["trees_us"] = now_us - phase_us
	timings["trees_plant_us"] = tree_timing["plant_us"]
	timings["trees_seal_us"] = tree_timing["seal_us"]
	timings["tree_count"] = tree_timing["planted"]
	phase_us = now_us
	if is_natural_version(version):
		_scatter_v8_vegetation(
			chunks, heights, wetland_biomes, width, depth, center_x, center_z,
			world_seed, v8, water_columns, round4, round5, version >= V17_LEAF_SHRUBS,
			version >= V18_FOOD_BALANCE and v8 == GenSettings.preset("temperate"),
			HIGHLAND_BERRY_ALLOCATION_V20 if version >= V20_HIGHLAND_BERRY_BOOST and v8 == GenSettings.preset("highland") \
			else (HIGHLAND_BERRY_ALLOCATION if version >= V19_HIGHLAND_FOOD and v8 == GenSettings.preset("highland") else 0.0)
		)
		if uses_melon_clusters(version):
			_place_melon_clusters(
				chunks, heights, wetland_biomes, width, depth, center_x, center_z,
				world_seed, water_columns, v8, version >= V18_FOOD_BALANCE
			)
	elif version >= 3:
		_scatter_vegetation(chunks, heights, width, depth, center_x, center_z, world_seed, water_columns)
	else:
		_scatter_vegetation_legacy(chunks, heights, width, depth, center_x, center_z, world_seed)
	if version >= 5 and not is_natural_version(version):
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
	if round4:
		_scatter_natural_resources(
			chunks, heights, width, depth, center_x, center_z, world_seed, water_columns,
			_resource_abundance(v8, version)
		)
		_place_natural_starter_resources(chunks, heights, width, depth, world_seed)
		if uses_cobblestone_deposits(version):
			_place_cobblestone_deposits(
				chunks, heights, width, depth, center_x, center_z, world_seed,
				water_columns, _resource_abundance(v8, version)
			)
	elif version >= 4:
		_place_deposits(chunks, heights, width, depth, world_seed)
	now_us = Time.get_ticks_usec()
	timings["vegetation_us"] = now_us - phase_us
	timings["total_us"] = now_us - started_us
	timings["version"] = version
	timings["chunks_x"] = chunks_x
	timings["chunks_z"] = chunks_z
	last_profile = timings
	var land_cells := 0
	for z in range(depth):
		for x in range(width):
			if not water_columns.has(Vector2i(x, z)) and heights[z * width + x] > V8_SEA_LEVEL:
				land_cells += 1
	var environment_data := {
		"seed": world_seed,
		"version": version,
		"width": width,
		"depth": depth,
		"biomes": biomes,
		"heights": heights,
		"water": water_columns.duplicate(),
		"settings": v8.duplicate(true),
		"palette": v8_palette.duplicate(),
		"sea_level": V8_SEA_LEVEL,
		"land_ratio": float(land_cells) / float(maxi(1, width * depth)),
		"tree_count": int(timings.get("tree_count", 0)),
	}
	environment_data.merge(v8_water, true)
	last_environment = environment_data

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

## ---------------------------------------------------------------------------
## Version 9: natural finite islands. Helper names retain their Round 1 `_v8_`
## prefix so existing diagnostics and test scripts keep working.
## ---------------------------------------------------------------------------

static func _biome_index(id: String) -> int:
	for index in range(Climate.DEFINITIONS.size()):
		if String(Climate.DEFINITIONS[index].id) == id:
			return index
	return Climate.DEFINITIONS.size() - 1

static func _v8_noise(world_seed: int, salt: int, frequency: float, octaves := 2) -> FastNoiseLite:
	var field := FastNoiseLite.new()
	field.seed = world_seed ^ salt
	field.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	field.frequency = frequency
	field.fractal_type = FastNoiseLite.FRACTAL_FBM
	field.fractal_octaves = octaves
	return field

## Builds the version 9 heightmap, biome region map and island land weight.
## The palette is chosen before any local placement, so regions are coherent
## consequences of one world-level decision rather than per-column noise picks.
static func _build_v8_heightmap(
	world_seed: int,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	settings: Dictionary
) -> Dictionary:
	var heights := PackedInt32Array()
	heights.resize(width * depth)
	var biomes := PackedByteArray()
	biomes.resize(width * depth)
	var land_weights := PackedFloat32Array()
	land_weights.resize(width * depth)

	var palette: Array = GenSettings.choose_palette(settings, world_seed)
	var primary := _biome_index(String(palette[0]))
	var secondary := primary
	if palette.size() > 1:
		secondary = _biome_index(String(palette[1]))
	var primary_def: Dictionary = Climate.DEFINITIONS[primary]
	var secondary_def: Dictionary = Climate.DEFINITIONS[secondary]

	# Each geographical layer has its own field and amplitude. The old generator
	# mixed a 12-block, high-frequency relief term into the base height, so
	# turning mountain coverage to zero still produced mountain-like oscillations.
	var coast := _v8_noise(world_seed, 0x1f31, 0.022)
	var warp := _v8_noise(world_seed, 0x2c47, 0.018)
	var broad := _v8_noise(world_seed, 0x3d59, 0.014)
	var fine := _v8_noise(world_seed, 0x4e6b, 0.048, 2)
	var mountains := _v8_noise(world_seed, 0x5f7d, 0.018)
	var region := _v8_noise(world_seed, 0x6983, 0.020)
	var shelf := _v8_noise(world_seed, 0x7a91, 0.024)

	# Island size (stored as land_coverage) sets the nominal radius. The border buffer is applied
	# afterwards, so even the highest setting keeps open water around the map.
	var coverage := clampf(float(settings["land_coverage"]), 0.0, 1.0)
	# Fit the natural coastline inside the finite map. A radius beyond the map
	# half-width made the ocean buffer clip the island, turning every shore into
	# a straight terraced cliff. The cap keeps several cells of open water.
	var radius_target := minf(0.86, sqrt(4.0 * coverage / PI))
	var aspect := 0.97 + _hash01(world_seed + 11, 7, 19) * 0.06
	var offset_x := (_hash01(world_seed + 23, 13, 23) - 0.5) * 0.12
	var offset_z := (_hash01(world_seed + 31, 17, 29) - 0.5) * 0.12
	var region_angle := _hash01(world_seed + 41, 19, 31) * TAU
	var region_direction := Vector2(cos(region_angle), sin(region_angle))
	var relief := clampf(float(settings["relief"]), 0.0, 1.0)
	var mountain_coverage := clampf(float(settings["mountains"]), 0.0, 1.0)
	var mountain_threshold := lerpf(0.78, 0.34, mountain_coverage)
	var inland_base := float(V8_SEA_LEVEL) + 2.5

	for z in range(depth):
		for x in range(width):
			var index := z * width + x
			var nx := (float(x) - center_x) / (float(width) * 0.5) + offset_x
			var nz := (float(z) - center_z) / (float(depth) * 0.5) + offset_z
			var warped_x := nx + warp.get_noise_2d(x, z) * 0.14
			var warped_z := nz + warp.get_noise_2d(x + 911, z - 733) * 0.14
			var radial := sqrt(
				(warped_x * aspect) * (warped_x * aspect)
				+ (warped_z / aspect) * (warped_z / aspect)
			)
			var edge := radius_target + coast.get_noise_2d(x, z) * 0.06
			# A broad land ramp gives the shore room to grade from seabed to beach
			# to inland instead of stacking those steps into a coastal cliff.
			var land := 1.0 - smoothstep(edge - 0.30, edge + 0.10, radial)
			var border := mini(mini(x, width - 1 - x), mini(z, depth - 1 - z))
			# The radius already leaves open water; this thin safety falloff only
			# guarantees a border of ocean if a noisy bay reaches the map edge. It
			# is deliberately shorter than the coastal ramp so it cannot flatten
			# the shore into a square retaining wall.
			if border < 2:
				land = 0.0
			else:
				land *= smoothstep(2.0, 4.0, float(border))
			land = clampf(land, 0.0, 1.0)
			land_weights[index] = land
			var spawn_distance := Vector2(float(x) - center_x, float(z) - center_z).length()

			var secondary_amount := 0.0
			if palette.size() > 1:
				var axis := nx * region_direction.x + nz * region_direction.y
				var warp_amount := region.get_noise_2d(x, z) * 0.40
				secondary_amount = smoothstep(0.14, 0.40, axis + warp_amount)
			var biome := secondary if secondary_amount > 0.5 else primary
			biomes[index] = biome

			var biome_offset := lerpf(
				float(primary_def.height_offset), float(secondary_def.height_offset), secondary_amount
			)
			var biome_roughness := lerpf(
				float(primary_def.roughness), float(secondary_def.roughness), secondary_amount
			)
			# Broad rolling relief: low frequency and bounded amplitude, so the
			# relief slider controls hills rather than a hidden mountain range.
			var inland := inland_base + broad.get_noise_2d(x, z) * relief * 14.0
			# Small-scale variation stays under a block at balanced settings and
			# biome blending only widens it slightly; it never stacks into peaks.
			inland += fine.get_noise_2d(x, z) * (0.25 + relief * 1.1) * (0.85 + biome_roughness * 0.10)
			inland += biome_offset * 1.2

			# Mountains are an independent regional feature. Zero coverage adds
			# nothing at all, and the spawn region is excluded by construction.
			if mountain_coverage > 0.0:
				var mountain_field := mountains.get_noise_2d(x, z) * 0.5 + 0.5
				var mountain_amount := smoothstep(
					mountain_threshold,
					minf(1.0, mountain_threshold + 0.16),
					mountain_field
				)
				# Reserve a broad low coastal apron even on Highland islands.
				mountain_amount *= smoothstep(0.52, 0.78, land)
				mountain_amount *= smoothstep(
					V8_SPAWN_RADIUS + V8_SPAWN_BLEND * 0.5,
					V8_SPAWN_RADIUS + V8_SPAWN_BLEND * 1.6,
					spawn_distance
				)
				inland += mountain_amount * (11.0 + fine.get_noise_2d(x + 57, z + 91) * 1.5)

			# Wide coastal shelf, narrow beach, then a gentle inland rise. The
			# transition spans many columns so no terraced cliff forms at the sea.
			var ocean_floor := float(V8_SEA_LEVEL) - 3.0 + shelf.get_noise_2d(x + 401, z - 377) * 0.8
			var beach := float(V8_SEA_LEVEL) + 1.0 + coast.get_noise_2d(x + 77, z - 51) * 0.5
			var height := lerpf(ocean_floor, beach, smoothstep(0.02, 0.28, land))
			height = lerpf(height, inland, smoothstep(0.20, 0.92, land))
			var spawn_blend := 1.0 - smoothstep(V8_SPAWN_RADIUS, V8_SPAWN_RADIUS + V8_SPAWN_BLEND, spawn_distance)
			height = lerpf(height, float(V8_SEA_LEVEL + 3), spawn_blend)
			heights[index] = clampi(roundi(height), 5, WorldConfig.WORLD_HEIGHT - 12)

	_moderate_natural_slopes(heights, land_weights, width, depth, mountain_coverage)
	return {
		"heights": heights,
		"biomes": biomes,
		"land_weights": land_weights,
		"palette": palette,
	}

## Deterministic slope moderation. A cell more than two blocks away from a
## neighbour is nudged one step toward it; two passes remove the sharp terraces
## left by the coastal ramp without flattening whole regions. Mountain settings
## allow one extra block of local difference so landmarks keep their shape.
static func _moderate_natural_slopes(
	heights: PackedInt32Array,
	land_weights: PackedFloat32Array,
	width: int,
	depth: int,
	mountain_coverage: float
) -> void:
	# Ordinary islands stay walkable without jumping, including beaches. Highland
	# keeps genuine one-block-more steps so its rocky slopes retain their shape.
	var limit := 2 if mountain_coverage > 0.0 else 1
	var spawn_center := Vector2(float(width) * 0.5, float(depth) * 0.5)
	var deltas := PackedInt32Array()
	deltas.resize(heights.size())
	for _pass in range(2):
		deltas.fill(0)
		for z in range(1, depth - 1):
			for x in range(1, width - 1):
				var index := z * width + x
				if land_weights[index] < 0.20:
					continue
				if Vector2(float(x) - spawn_center.x, float(z) - spawn_center.y).length() < V8_SPAWN_RADIUS:
					continue
				var current := heights[index]
				var delta := 0
				for dir: Vector2i in DIRS_4:
					var side := index + dir.y * width + dir.x
					var difference := current - heights[side]
					if difference > limit and delta > -1:
						delta = -1
					elif difference < -limit and delta < 1:
						delta = 1
				deltas[index] = delta
		for index in range(heights.size()):
			if deltas[index] == 0:
				continue
			heights[index] = clampi(
				heights[index] + deltas[index],
				V8_SEA_LEVEL - 3,
				WorldConfig.WORLD_HEIGHT - 12
			)

## Fills the surrounding ocean, then one deliberate inland water feature set.
static func _place_v8_water(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	land_weights: PackedFloat32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	settings: Dictionary,
	water: Dictionary
) -> Dictionary:
	for z in range(depth):
		for x in range(width):
			var index := z * width + x
			var top := heights[index]
			if top > V8_SEA_LEVEL:
				continue
			var definition: Dictionary = Climate.DEFINITIONS[biomes[index]]
			_set_block(chunks, x, top, z, int(definition.shore))
			for y in range(top + 1, V8_SEA_LEVEL + 1):
				_set_block(chunks, x, y, z, Blocks.SPRING)
			water[Vector2i(x, z)] = V8_SEA_LEVEL

	var river := {}
	var lake := {}
	var feature := String(settings["water"])
	if feature in ["river", "mixed"]:
		river = _v8_river(
			chunks, heights, biomes, land_weights, width, depth,
			center_x, center_z, world_seed, water
		)
	if feature in ["lake", "mixed"]:
		lake = _v8_lake(
			chunks, heights, biomes, land_weights, width, depth,
			center_x, center_z, world_seed, water
		)
	# Bank grading can leave a surface block directly above a carved channel.
	# That caps the water with sand and renders the feature as a dry trench, so
	# every inland water column is opened to the sky before vegetation is placed.
	for cell: Vector2i in water:
		var surface := int(water[cell])
		for y in range(surface + 1, surface + 5):
			var above := _get_block(chunks, cell.x, y, cell.y)
			if Blocks.is_solid(above) and not Blocks.is_water(above):
				_set_block(chunks, cell.x, y, cell.y, Blocks.AIR)
	return {
		"river_cells": river.size(),
		"lake_cells": lake.size(),
		"river": river,
		"lake": lake,
	}

## A narrow meandering river from a seeded inland source to a genuine coast
## outlet. Its surface only ever descends toward sea level, so water never has
## to be held up by an artificial wall.
static func _v8_river(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	land_weights: PackedFloat32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	water: Dictionary
) -> Dictionary:
	var spawn := Vector2i(width / 2, depth / 2)
	for attempt in range(8):
		var angle := TAU * _hash01(world_seed + attempt * 37, 43, 101)
		var direction := Vector2(cos(angle), sin(angle))
		var outlet := _v8_coast_outlet(land_weights, heights, width, depth, center_x, center_z, direction)
		if outlet.x < 0:
			continue
		var source := _v8_river_source(
			land_weights, heights, width, depth, center_x, center_z, direction, world_seed, attempt
		)
		if source.x < 0:
			continue
		var path := _v8_river_path(source, outlet, spawn, world_seed, attempt)
		if path.size() < 6:
			continue
		var too_close := false
		for cell: Vector2i in path:
			if Vector2(float(cell.x) - float(spawn.x), float(cell.y) - float(spawn.y)).length() < V8_SPAWN_RADIUS + 3.0:
				too_close = true
				break
		if too_close:
			continue
		return _v8_carve_river(chunks, heights, biomes, width, depth, path, world_seed, water)
	return {}

static func _v8_coast_outlet(
	land_weights: PackedFloat32Array,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	direction: Vector2
) -> Vector2i:
	var last_land := Vector2i(-1, -1)
	var max_steps := maxi(width, depth)
	for step in range(max_steps):
		var point := Vector2(center_x, center_z) + direction * float(step)
		var x := roundi(point.x)
		var z := roundi(point.y)
		if x < 1 or z < 1 or x >= width - 1 or z >= depth - 1:
			break
		if land_weights[z * width + x] >= 0.18:
			last_land = Vector2i(x, z)
		elif last_land.x >= 0 and heights[z * width + x] <= V8_SEA_LEVEL + 1:
			return Vector2i(x, z)
	return last_land

static func _v8_river_source(
	land_weights: PackedFloat32Array,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	direction: Vector2,
	world_seed: int,
	attempt: int
) -> Vector2i:
	var perpendicular := Vector2(-direction.y, direction.x)
	var base := Vector2(center_x, center_z) - direction * (float(mini(width, depth)) * 0.18)
	var side := 1.0 if _hash01(world_seed + attempt * 53, 47, 107) >= 0.5 else -1.0
	base += perpendicular * side * float(mini(width, depth)) * 0.12
	var best := Vector2i(-1, -1)
	var best_score := -1.0
	for dz in range(-7, 8):
		for dx in range(-7, 8):
			var x := clampi(roundi(base.x) + dx, 4, width - 5)
			var z := clampi(roundi(base.y) + dz, 4, depth - 5)
			var index := z * width + x
			if land_weights[index] < 0.55 or heights[index] <= V8_SEA_LEVEL + 2:
				continue
			var score := land_weights[index] + heights[index] * 0.01 - Vector2(dx, dz).length() * 0.02
			if score > best_score:
				best_score = score
				best = Vector2i(x, z)
	return best

static func _v8_river_path(
	source: Vector2i,
	outlet: Vector2i,
	spawn: Vector2i,
	world_seed: int,
	attempt: int
) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var delta := Vector2(outlet - source)
	var length := maxf(delta.length(), 1.0)
	var steps := maxi(10, roundi(length * 1.5))
	var perpendicular := Vector2(-delta.y, delta.x).normalized()
	var phase := _hash01(world_seed + attempt * 59, 61, 113) * TAU
	var amplitude := clampf(length * 0.09, 2.0, 7.0)
	# The control point bows the course away from the village plateau instead of
	# cutting straight through it. Without this every candidate was rejected by
	# the spawn-safety check and no river generated at all.
	var midpoint := Vector2(source).lerp(Vector2(outlet), 0.5)
	var side := 1.0 if (midpoint - Vector2(spawn)).dot(perpendicular) >= 0.0 else -1.0
	var control := midpoint + perpendicular * side * maxf(18.0, length * 0.80)
	var previous := source
	for step in range(steps + 1):
		var t := float(step) / float(steps)
		var point := (Vector2(source) * (1.0 - t) * (1.0 - t)
			+ control * 2.0 * (1.0 - t) * t
			+ Vector2(outlet) * t * t)
		point += perpendicular * sin(t * PI * 2.6 + phase) * amplitude * sin(t * PI)
		var cell := Vector2i(roundi(point.x), roundi(point.y))
		_append_v8_line(cells, previous, cell)
		previous = cell
	return cells

static func _append_v8_line(cells: Array[Vector2i], from: Vector2i, to: Vector2i) -> void:
	var delta := to - from
	var steps := maxi(absi(delta.x), absi(delta.y))
	if steps == 0:
		if cells.is_empty() or cells[cells.size() - 1] != to:
			cells.append(to)
		return
	for step in range(1, steps + 1):
		var point := Vector2(from).lerp(Vector2(to), float(step) / float(steps))
		cells.append(Vector2i(roundi(point.x), roundi(point.y)))

static func _v8_carve_river(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	width: int,
	depth: int,
	path: Array[Vector2i],
	world_seed: int,
	water: Dictionary
) -> Dictionary:
	var carved := {}
	var start_surface := mini(SPAWN_LEVEL, heights[path[0].y * width + path[0].x] - 1)
	start_surface = maxi(start_surface, V8_SEA_LEVEL + 1)
	var surface := start_surface
	var surfaces: Array[int] = []
	for step in range(path.size()):
		var t := float(step) / float(maxi(1, path.size() - 1))
		var terrain_cap := heights[path[step].y * width + path[step].x] - 1
		surface = mini(surface, mini(roundi(lerpf(start_surface, V8_SEA_LEVEL, t)), terrain_cap))
		surface = maxi(surface, V8_SEA_LEVEL)
		surfaces.append(surface)
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				if absi(dx) + absi(dz) > 1:
					continue
				var cell := path[step] + Vector2i(dx, dz)
				if _v8_carve_channel(chunks, heights, biomes, width, depth, cell, surface, water):
					carved[cell] = surface
	# Grade banks over three cells, limiting the rise to one block per cell.
	for step in range(path.size()):
		var center := path[step]
		var center_surface: int = surfaces[step]
		for dz in range(-3, 4):
			for dx in range(-3, 4):
				var distance := maxi(absi(dx), absi(dz))
				if distance == 0:
					continue
				var cell := center + Vector2i(dx, dz)
				if cell.x < 1 or cell.y < 1 or cell.x >= width - 1 or cell.y >= depth - 1:
					continue
				var spawn_center := Vector2i(width / 2, depth / 2)
				if Vector2(float(cell.x) - float(spawn_center.x), float(cell.y) - float(spawn_center.y)).length() < V8_SPAWN_RADIUS + 2.0:
					continue
				if water.has(cell):
					continue
				var index := cell.y * width + cell.x
				var bank := center_surface + distance
				if heights[index] <= bank:
					continue
				var definition: Dictionary = Climate.DEFINITIONS[biomes[index]]
				for y in range(bank + 1, heights[index] + 1):
					_set_block(chunks, cell.x, y, cell.y, Blocks.AIR)
				_set_block(chunks, cell.x, bank, cell.y, int(definition.surface))
				heights[index] = bank
	return carved

static func _v8_lake(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	land_weights: PackedFloat32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	water: Dictionary
) -> Dictionary:
	var best := Vector2i(-1, -1)
	var best_score := -9999.0
	for z in range(8, depth - 8, 3):
		for x in range(8, width - 8, 3):
			var index := z * width + x
			if land_weights[index] < 0.42 or heights[index] <= V8_SEA_LEVEL + 2:
				continue
			var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
			if distance < V8_SPAWN_RADIUS + 6.0:
				continue
			var slope := 0
			for dir: Vector2i in DIRS_4:
				slope = maxi(slope, absi(heights[(z + dir.y) * width + x + dir.x] - heights[index]))
			var score := float(heights[index]) * 0.2 - float(slope) + _hash01(x, z, world_seed + 701) * 1.5
			if score > best_score:
				best_score = score
				best = Vector2i(x, z)
	if best.x < 0:
		return {}

	var radius := 4 + int(_hash01(best.x, best.y, world_seed + 709) * 3.0)
	var surface := clampi(heights[best.y * width + best.x] - 1, V8_SEA_LEVEL + 1, V8_SEA_LEVEL + 8)
	var carved := {}
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			if dx * dx + dz * dz > radius * radius:
				continue
			var cell := best + Vector2i(dx, dz)
			if _v8_carve_channel(chunks, heights, biomes, width, depth, cell, surface, water):
				carved[cell] = surface
	if carved.size() < 3:
		return {}

	# A short graded bank, never a vertical retaining wall: the first ring sits
	# one block above the water and the outer ring returns to the local ground.
	for dz in range(-radius - 2, radius + 3):
		for dx in range(-radius - 2, radius + 3):
			var distance_sq := dx * dx + dz * dz
			if distance_sq <= radius * radius or distance_sq > (radius + 2) * (radius + 2):
				continue
			var cell := best + Vector2i(dx, dz)
			if cell.x < 0 or cell.y < 0 or cell.x >= width or cell.y >= depth:
				continue
			if water.has(cell):
				continue
			var index := cell.y * width + cell.x
			var target := surface + (1 if distance_sq <= (radius + 1) * (radius + 1) else 0)
			if heights[index] >= target:
				continue
			var definition: Dictionary = Climate.DEFINITIONS[biomes[index]]
			for y in range(heights[index] + 1, target + 1):
				_set_block(chunks, cell.x, y, cell.y, int(definition.shore))
			heights[index] = target
	return carved

static func _v8_carve_channel(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	width: int,
	depth: int,
	cell: Vector2i,
	surface: int,
	water: Dictionary
) -> bool:
	if cell.x < 1 or cell.y < 1 or cell.x >= width - 1 or cell.y >= depth - 1:
		return false
	var center := Vector2i(width / 2, depth / 2)
	if Vector2(float(cell.x) - float(center.x), float(cell.y) - float(center.y)).length() < V8_SPAWN_RADIUS + 3.0:
		return false
	var index := cell.y * width + cell.x
	var top := heights[index]
	# One block of water above the bed keeps inland channels shallow and
	# crossable; the bank then rises one block per cell instead of forming a
	# two-block retaining wall.
	var bed := maxi(3, surface - 1)
	var previous_surface := int(water.get(cell, surface))
	var definition: Dictionary = Climate.DEFINITIONS[biomes[index]]
	# The same cell can be carved twice as the river descends. Clear up to the
	# previous surface as well, or the first pass leaves a water block hanging
	# above the lower channel that now occupies the cell.
	for y in range(bed + 1, maxi(maxi(top, surface), previous_surface) + 2):
		_set_block(chunks, cell.x, y, cell.y, Blocks.AIR)
	_set_block(chunks, cell.x, bed, cell.y, int(definition.shore))
	for y in range(bed + 1, surface + 1):
		_set_block(chunks, cell.x, y, cell.y, Blocks.SPRING)
	heights[index] = bed
	water[cell] = surface
	return true

## Surface policy for version 8: beaches follow shore conditions, low snowy
## ground is not snow, and steep slopes expose stone. Elevation alone never
## creates a climate biome; the palette decides that before height sampling.
static func _apply_v8_surfaces(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	land_weights: PackedFloat32Array,
	width: int,
	depth: int,
	world_seed: int,
	water: Dictionary,
	palette: Array,
	settings: Dictionary
) -> void:
	var tropical_shore := (
		float(settings.get("forest", 0.0)) >= 0.45
		and float(settings.get("vegetation", 0.0)) >= 0.38
		and not (settings.get("allowed_biomes", []) as Array).has("snowy_highlands")
	)
	var shore_reach := 3 if tropical_shore else 2
	for z in range(depth):
		for x in range(width):
			var index := z * width + x
			var cell := Vector2i(x, z)
			if water.has(cell):
				continue
			var top := heights[index]
			if top < 0:
				continue
			var definition: Dictionary = Climate.DEFINITIONS[biomes[index]]
			var slope := 0
			for dir: Vector2i in DIRS_4:
				var nx := clampi(x + dir.x, 0, width - 1)
				var nz := clampi(z + dir.y, 0, depth - 1)
				slope = maxi(slope, absi(top - heights[nz * width + nx]))
			var near_water := false
			for dz in range(-shore_reach, shore_reach + 1):
				for dx in range(-shore_reach, shore_reach + 1):
					if water.has(Vector2i(x + dx, z + dz)):
						near_water = true
						break
				if near_water:
					break
			var surface_block := int(definition.surface)
			if near_water and top <= V8_SEA_LEVEL + 3:
				surface_block = int(definition.shore)
			if String(definition.id) == "snowy_highlands":
				# Snow is a climate+elevation decision. Automatic palettes never
				# contain highlands, so a tall temperate hill cannot turn white.
				if top >= V8_SEA_LEVEL + 6:
					surface_block = Blocks.SNOW
				else:
					surface_block = Blocks.STONE if slope >= 3 else Blocks.GRASS
			elif slope >= 4 and top > V8_SEA_LEVEL + 2:
				surface_block = Blocks.STONE
			if surface_block >= 0:
				_set_block(chunks, x, top, z, surface_block)

## Clustered woodland with broad clearings, plus one localized ground-cover pass.
## A single roll selects the decoration so independent scatter passes cannot
## accidentally stack density.
static func _scatter_v8_vegetation(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	settings: Dictionary,
	water: Dictionary,
	round4 := true,
	round5 := false,
	leaf_shrubs := false, temperate_balance := false, highland_berry_allocation := 0.0
) -> void:
	var vegetation := clampf(float(settings["vegetation"]), 0.0, 1.0)
	if vegetation <= 0.0:
		return
	var patch_noise := _v8_noise(world_seed, 0x71b3, 0.075)
	var meadow_noise := _v8_noise(world_seed, 0x71b4, 0.038)
	var flower_noise := _v8_noise(world_seed, 0x82c7, 0.095)
	var crop_noise := _v8_noise(world_seed, 0x82d1, 0.052)
	var stone_noise := _v8_noise(world_seed, 0x93d9, 0.065)
	for z in range(1, depth - 1):
		for x in range(1, width - 1):
			if Vector2(float(x) - center_x, float(z) - center_z).length() <= SPAWN_CLEAR_RADIUS:
				continue
			var cell := Vector2i(x, z)
			if water.has(cell):
				continue
			var top := heights[z * width + x]
			var y := top + 1
			if y + 1 >= WorldConfig.WORLD_HEIGHT:
				continue
			var ground := _get_block(chunks, x, top, z)
			var definition: Dictionary = Climate.DEFINITIONS[biomes[z * width + x]]
			var habitat := String(definition.id)
			var round5_desert_sand := round5 and habitat == "desert" and ground == Blocks.SAND
			if ground not in [Blocks.GRASS, Blocks.MUD] and not round5_desert_sand:
				continue
			if _get_block(chunks, x, y, z) != Blocks.AIR:
				continue
			var slope := 0
			for dir: Vector2i in DIRS_4:
				slope = maxi(slope, absi(top - heights[(z + dir.y) * width + x + dir.x]))
			var factor := 0.8
			match String(definition.id):
				"temperate_forest": factor = 1.0
				"wetlands": factor = 1.25
				"desert": factor = 0.60 if round5 else 0.08
				"snowy_highlands": factor = 0.28
			var patch := clampf(0.5 + patch_noise.get_noise_2d(x, z) * 0.5, 0.0, 1.0)
			# A separate low-frequency field leaves whole meadows empty instead
			# of dusting every grass column with an object.
			if meadow_noise.get_noise_2d(x, z) > (0.30 if round5 else 0.22):
				continue
			var density := vegetation * (0.10 + patch * 0.55) * factor * 0.26
			var roll := _hash01(x + 3, z + 9, world_seed + 181)
			var berry_allocation := highland_berry_allocation if highland_berry_allocation > 0.0 else (TEMPERATE_BERRY_ALLOCATION if temperate_balance else (ROUND5_BERRY_ALLOCATION if round5 else 0.055))
			var berry_cutoff := density * berry_allocation
			var shrub_cutoff := density * (0.72 if round5 else 0.11)
			var crop_cutoff := density * (0.88 if round5 else 0.18)
			var flower_cutoff := density * (0.90 if round5 else 0.38)
			if not round4:
				# Version 9 keeps the original Round 3 plant vocabulary at the
				# same deterministic positions and rolls. New IDs never appear in
				# an old save's regenerated chunks.
				if roll < density * 0.11 and patch > 0.55:
					_set_block(chunks, x, y, z, Blocks.BUSH)
				elif roll < density * 0.38 and flower_noise.get_noise_2d(x, z) > 0.05:
					var old_pick := _hash01(x + 5, z + 11, world_seed + 191)
					if old_pick < 0.4:
						_set_block(chunks, x, y, z, Blocks.FLOWER_RED)
					elif old_pick < 0.75:
						_set_block(chunks, x, y, z, Blocks.FLOWER_YELLOW)
					else:
						_set_block(chunks, x, y, z, Blocks.FLOWER_BLUE)
				elif roll < density:
					_set_block(chunks, x, y, z, Blocks.TALL_GRASS)
			elif roll < berry_cutoff and patch > (0.48 if round5 else 0.62) and (definition.id in ["temperate_forest", "plains"] or (round5 and definition.id in ["snowy_highlands", "desert"])):
				_set_block(chunks, x, y, z, Blocks.BERRY_BUSH)
			elif roll < shrub_cutoff and patch > (0.50 if round5 else 0.55):
				var shrub := Blocks.DECOR_SHRUB
				if leaf_shrubs and habitat in ["plains", "temperate_forest", "wetlands"] and _hash01(x, z, world_seed + 1883) < 0.35:
					shrub = Blocks.LEAVES
				_set_block(chunks, x, y, z, shrub)
			elif roll < crop_cutoff and crop_noise.get_noise_2d(x, z) > (0.12 if round5 else 0.18):
				var crop_pick := _hash01(x + 37, z + 43, world_seed + 197)
				if habitat == "plains" and crop_pick < 0.48:
					_set_block(chunks, x, y, z, Blocks.WILD_CARROT)
				elif habitat in ["plains", "temperate_forest"] and crop_pick < 0.78:
					_set_block(chunks, x, y, z, Blocks.WILD_POTATO)
				elif habitat != "snowy_highlands":
					_set_block(chunks, x, y, z, Blocks.WILD_TOMATO)
			elif roll < flower_cutoff:
				var flower_patch := flower_noise.get_noise_2d(x, z)
				if flower_patch > 0.05:
					var pick := _hash01(x + 5, z + 11, world_seed + 191)
					if pick < 0.4:
						_set_block(chunks, x, y, z, Blocks.FLOWER_RED)
					elif pick < 0.75:
						_set_block(chunks, x, y, z, Blocks.FLOWER_YELLOW)
					else:
						_set_block(chunks, x, y, z, Blocks.FLOWER_BLUE)
				else:
					_set_block(chunks, x, y, z, Blocks.SHORT_GRASS)
			elif roll < density:
				_set_block(chunks, x, y, z, Blocks.TALL_GRASS if patch > 0.58 else Blocks.SHORT_GRASS)
			# Stone concentrates on broken ground in a few local seams rather
			# than appearing at a low uniform chance everywhere.
			if slope >= 2 and stone_noise.get_noise_2d(x, z) > 0.15:
				if _hash01(x + 17, z + 23, world_seed + 193) < 0.12:
					if _get_block(chunks, x, y, z) == Blocks.AIR:
						_set_block(chunks, x, y, z, Blocks.LOOSE_STONE)

## Natural-world woodland: low-frequency forest field, separate clearing field and a
## small guaranteed starter grove. Density zero produces no trees at all.
static func _plant_trees_v8(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	settings: Dictionary,
	water: Dictionary,
	round4 := true,
	round5 := false,
	local_wetlands := false
) -> Dictionary:
	var planted: Array[Vector2i] = []
	var volumes: Array[AABB] = []
	var plant_started := Time.get_ticks_usec()
	var forest := clampf(float(settings["forest"]), 0.0, 1.0)
	if forest > 0.0:
		var forest_noise := _v8_noise(world_seed, 0xa1e5, 0.032)
		var clearing_noise := _v8_noise(world_seed, 0xb2f7, 0.055)
		var wooded_threshold := lerpf(0.28, -0.35, forest)
		for z in range(MIN_TREE_MARGIN, depth - MIN_TREE_MARGIN):
			for x in range(MIN_TREE_MARGIN, width - MIN_TREE_MARGIN):
				var cell := Vector2i(x, z)
				if water.has(cell):
					continue
				if Vector2(float(x) - center_x, float(z) - center_z).length() < SPAWN_CLEAR_RADIUS:
					continue
				if clearing_noise.get_noise_2d(x, z) > 0.24:
					continue
				var wooded := forest_noise.get_noise_2d(x, z) > wooded_threshold
				var chance := lerpf(0.010, 0.22, forest) * (1.70 if wooded else 0.14)
				var definition: Dictionary = Climate.DEFINITIONS[biomes[z * width + x]]
				match String(definition.id):
					"temperate_forest": chance *= 1.30
					"plains": chance *= 0.72
					"wetlands": chance *= 0.60
					"desert": chance *= 0.02
					"snowy_highlands": chance *= 0.32
				if _hash01(x, z, world_seed + 211) > chance:
					continue
				if _too_close(planted, x, z):
					continue
				if not _gentle_site(heights, width, depth, x, z):
					continue
				var base_y: int = heights[z * width + x]
				if _get_block(chunks, x, base_y, z) not in [Blocks.GRASS, Blocks.MUD, Blocks.SNOW]:
					continue
				if _get_block(chunks, x, base_y + 1, z) != Blocks.AIR:
					continue
				var variant := int(_hash01(x + 101, z + 211, world_seed) * 3.0)
				if String(definition.id) == "snowy_highlands" or bool(definition.conifer):
					variant = TREE_TALL
				elif variant == TREE_TALL:
					variant = TREE_OAK
				var trunk_height := 4 + int(_hash01(x + 17, z + 31, world_seed) * 3.0)
				if variant == TREE_TALL:
					trunk_height += 2
				elif variant == TREE_BUSHY:
					trunk_height = maxi(3, trunk_height - 1)
				if base_y + trunk_height + 5 >= WorldConfig.WORLD_HEIGHT:
					continue
				var species_override := -1
				if round5:
					var species_roll := _hash01(x + 301, z + 409, world_seed + 709)
					if String(definition.id) == "wetlands" and local_wetlands:
						species_override = Blocks.NATURAL_WILLOW
					elif String(definition.id) == "temperate_forest":
						if species_roll < 0.12:
							species_override = Blocks.NATURAL_BIRCH
						elif species_roll < 0.20:
							species_override = Blocks.NATURAL_WILLOW
						elif species_roll < 0.26:
							species_override = Blocks.NATURAL_DEAD_TREE
					elif String(definition.id) == "snowy_highlands" and species_roll < 0.12:
						species_override = Blocks.NATURAL_DEAD_TREE
				_place_tree(chunks, x, base_y, z, trunk_height, variant, round4, species_override)
				planted.append(cell)
				volumes.append(_tree_volume(x, base_y, z, trunk_height))

		# A few walkable starting logs, placed outside the clear plateau rather
		# than filling the meadow with objects.
		if planted.size() < 8:
			_plant_v8_starter_grove(
				chunks, heights, biomes, width, depth, center_x, center_z,
				world_seed, water, planted, volumes, round4
			)

	var plant_us := Time.get_ticks_usec() - plant_started
	var seal_started := Time.get_ticks_usec()
	_seal_canopies(chunks, volumes)
	return {
		"planted": planted.size(),
		"plant_us": plant_us,
		"seal_us": Time.get_ticks_usec() - seal_started,
	}

static func _plant_v8_starter_grove(
	chunks: Dictionary,
	heights: PackedInt32Array,
	biomes: PackedByteArray,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	world_seed: int,
	water: Dictionary,
	planted: Array[Vector2i],
	volumes: Array[AABB],
	round4 := true
) -> void:
	for attempt in range(3):
		var best := Vector2i(-1, -1)
		var best_score := -1.0
		for z in range(maxi(1, int(center_z) - 18), mini(depth - 1, int(center_z) + 19)):
			for x in range(maxi(1, int(center_x) - 18), mini(width - 1, int(center_x) + 19)):
				var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
				if distance < 10.0 or distance > 18.0:
					continue
				var cell := Vector2i(x, z)
				if water.has(cell) or _too_close(planted, x, z):
					continue
				if not _gentle_site(heights, width, depth, x, z):
					continue
				var base_y: int = heights[z * width + x]
				if _get_block(chunks, x, base_y, z) not in [Blocks.GRASS, Blocks.MUD, Blocks.SNOW]:
					continue
				if _get_block(chunks, x, base_y + 1, z) != Blocks.AIR:
					continue
				var score := _hash01(x, z, world_seed + 900 + attempt * 13)
				if score > best_score:
					best_score = score
					best = cell
		if best.x < 0:
			return
		var base_y: int = heights[best.y * width + best.x]
		_place_tree(chunks, best.x, base_y, best.y, 5, TREE_OAK, round4)
		planted.append(best)
		volumes.append(_tree_volume(best.x, base_y, best.y, 5))

## Palm trunks share the natural-tree marker path, but the distribution follows
## the environment rather than one global density. Tropical and temperate
## islands keep the original sparse coastal scatter; Arid islands get their own
## grove-based layout, because a desert that offers two palms per island is not
## survivable for the player and three villagers.
static func _plant_palms_v8(
	chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int,
	center_x: float, center_z: float, world_seed: int, settings: Dictionary,
	water: Dictionary, round7 := true
) -> int:
	if float(settings["mountains"]) > 0.30 or float(settings["forest"]) <= 0.0:
		return 0
	if round7 and GenSettings.is_arid(settings):
		return _plant_arid_palms(
			chunks, heights, width, depth, center_x, center_z, world_seed, water
		)
	return _plant_coastal_palms(
		chunks, heights, width, depth, center_x, center_z, world_seed, settings, water
	)

## Original sparse water-edge scatter, unchanged for non-arid presets.
static func _plant_coastal_palms(
	chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int,
	center_x: float, center_z: float, world_seed: int, settings: Dictionary,
	water: Dictionary
) -> int:
	var tropical := float(settings["forest"]) >= 0.45 and float(settings["vegetation"]) >= 0.36
	# The 0.005 desert-floor rate is only reachable by a legacy (pre-11) Arid
	# world, because current Arid worlds take the grove layout above. Keeping it
	# here is what makes version 9 and 10 Arid saves regenerate unchanged.
	var legacy_arid := float(settings["vegetation"]) <= 0.10
	var chance := 0.040 if tropical else (0.005 if legacy_arid else 0.008)
	var placed: Array[Vector2i] = []
	for z in range(3, depth - 3):
		for x in range(3, width - 3):
			var cell := Vector2i(x, z)
			if Vector2(x - center_x, z - center_z).length() < SPAWN_CLEAR_RADIUS + 2.0:
				continue
			var top := heights[z * width + x]
			var ground := _get_block(chunks, x, top, z)
			if ground not in [Blocks.SAND, Blocks.GRASS]:
				continue
			if not _palm_water_within(water, cell, 3, 0, WorldConfig.WORLD_HEIGHT):
				continue
			if _hash01(x, z, world_seed + 1601) > chance:
				continue
			if _too_close(placed, x, z) or not _gentle_site(heights, width, depth, x, z):
				continue
			if _get_block(chunks, x, top + 1, z) != Blocks.AIR:
				continue
			_place_palm(chunks, x, top, z, world_seed)
			placed.append(cell)
	return placed.size()

## Arid palm layout. Three deliberate patterns, all from position hashes:
## small coastal groves, clusters around inland water and occasional isolated
## inland palms. A low-frequency grove field groups the palms into patches, and
## a tight spacing lets a grove read as one stand instead of scattered posts.
## Open sand stays the dominant surface: even the densest result leaves most
## desert columns bare.
static func _plant_arid_palms(
	chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int,
	center_x: float, center_z: float, world_seed: int, water: Dictionary
) -> int:
	var grove := _v8_noise(world_seed, 0xc3a9, 0.085)
	var placed: Array[Vector2i] = []
	# One reachable starting grove, placed before the hash pass so the opening
	# harvest never depends on where the island's shore happens to fall.
	_plant_arid_starter_grove(
		chunks, heights, width, depth, center_x, center_z, world_seed, placed
	)
	for z in range(3, depth - 3):
		for x in range(3, width - 3):
			var cell := Vector2i(x, z)
			if Vector2(float(x) - center_x, float(z) - center_z).length() < SPAWN_CLEAR_RADIUS + 2.0:
				continue
			var top := heights[z * width + x]
			if _get_block(chunks, x, top, z) not in [Blocks.SAND, Blocks.GRASS]:
				continue
			if _get_block(chunks, x, top + 1, z) != Blocks.AIR:
				continue
			var chance := 0.0
			if _palm_water_within(water, cell, 3, 0, V8_SEA_LEVEL):
				# Coastal groves: the strongest of the three patterns.
				chance = 0.020
			elif _palm_water_within(water, cell, 4, V8_SEA_LEVEL + 1, WorldConfig.WORLD_HEIGHT):
				# Palm clusters around an inland lake or river source.
				chance = 0.030
			else:
				chance = 0.0022
			var cluster := smoothstep(-0.05, 0.42, grove.get_noise_2d(x, z))
			chance *= 0.45 + cluster * 1.65
			if _hash01(x, z, world_seed + 1601) > chance:
				continue
			if _palm_too_close(placed, x, z) or not _gentle_site(heights, width, depth, x, z):
				continue
			_place_palm(chunks, x, top, z, world_seed)
			placed.append(cell)
	return placed.size()

## A small three-palm stand near spawn so an Arid start always has harvestable
## wood. The site is the deterministic best of a fixed ring, never a random
## pick, and every palm still needs bare ground above the surface.
## Local wetland cover leaves the climate map and freshwater volumes intact.
static func _apply_wetland_banks(chunks: Dictionary, heights: PackedInt32Array,
	cover: PackedByteArray, land: PackedFloat32Array, width: int, depth: int,
	cx: float, cz: float, world_seed: int, settings: Dictionary, water: Dictionary) -> void:
	var level := String(settings.get("wetlands", "off"))
	if level == "off" or settings.get("water", "none") == "none":
		return
	var patches := _v8_noise(world_seed, 0x7e71, 0.085)
	var threshold := 0.12 if level == "occasional" else -0.12
	for z in range(3, depth - 3):
		for x in range(3, width - 3):
			var cell := Vector2i(x, z)
			var index := z * width + x
			var top := heights[index]
			if water.has(cell) or land[index] < 0.35 or top <= V8_SEA_LEVEL:
				continue
			if Vector2(x - cx, z - cz).length() <= SPAWN_CLEAR_RADIUS + 2:
				continue
			if patches.get_noise_2d(x, z) < threshold or not _gentle_site(heights, width, depth, x, z):
				continue
			var near_freshwater := false
			for dz in range(-3, 4):
				for dx in range(-3, 4):
					var neighbour := cell + Vector2i(dx, dz)
					if water.has(neighbour) and int(water[neighbour]) > V8_SEA_LEVEL and absi(top - int(water[neighbour])) <= 1:
						near_freshwater = true
			if not near_freshwater:
				continue
			var ground := _get_block(chunks, x, top, z)
			if ground not in [Blocks.GRASS, Blocks.SAND, Blocks.MUD]:
				continue
			cover[index] = _biome_index("wetlands")
			_set_block(chunks, x, top, z, Blocks.MUD)

static func _plant_cacti_v8(
	chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray,
	width: int, depth: int, center_x: float, center_z: float,
	world_seed: int, water: Dictionary, vegetation: float
) -> int:
	if vegetation <= 0.0:
		return 0
	var placed := 0
	for z in range(3, depth - 3):
		for x in range(3, width - 3):
			if Vector2(float(x) - center_x, float(z) - center_z).length() < SPAWN_CLEAR_RADIUS + 2.0:
				continue
			var cell := Vector2i(x, z)
			if water.has(cell):
				continue
			var top := heights[z * width + x]
			var ground := _get_block(chunks, x, top, z)
			var is_desert := String(Climate.DEFINITIONS[biomes[z * width + x]].id) == "desert"
			if not is_desert:
				continue
			if ground not in [Blocks.SAND, Blocks.GRASS]:
				continue
			if _get_block(chunks, x, top + 1, z) != Blocks.AIR:
				continue
			var chance := 0.035 * vegetation
			if _hash01(x, z, world_seed + 1709) > chance:
				continue
			_place_cactus(chunks, x, top, z, world_seed)
			placed += 1
	return placed

static func _place_cactus(chunks: Dictionary, x: int, top: int, z: int, world_seed: int) -> void:
	var height := 1 + int(_hash01(x + 17, z + 23, world_seed + 1711) * 2.0)
	_set_block(chunks, x, top + 1, z, Blocks.NATURAL_CACTUS)
	for i in range(1, height):
		_set_block(chunks, x, top + 1 + i, z, Blocks.NATURAL_TRUNK)

## Natural wild melons (version 15): uncommon 1-2 block clusters on grass or mud
## near grass/fern cover. Common in Tropical, rare in Temperate, absent in Arid.
static func _place_melon_clusters(
	chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray,
	width: int, depth: int, center_x: float, center_z: float,
	world_seed: int, water: Dictionary, settings: Dictionary, current_balance := true
) -> int:
	if GenSettings.is_arid(settings):
		return 0
	var vegetation := clampf(float(settings["vegetation"]), 0.0, 1.0)
	if vegetation <= 0.0:
		return 0
	var allowed: Array = settings.get("allowed_biomes", [])
	var tropical := String(settings.get("custom_base", "")) == "tropical" or (
		allowed.size() == 2 and allowed.has("plains") and allowed.has("temperate_forest"))
	var tropical_chance := MELON_CHANCE_TROPICAL if current_balance else 0.012
	var chance := (tropical_chance if tropical else MELON_CHANCE_TEMPERATE) * (0.50 + vegetation)
	var placed := 0
	for z in range(2, depth - 2):
		for x in range(2, width - 2):
			if Vector2(float(x) - center_x, float(z) - center_z).length() <= SPAWN_CLEAR_RADIUS:
				continue
			var cell := Vector2i(x, z)
			if water.has(cell):
				continue
			var habitat := String(Climate.DEFINITIONS[biomes[z * width + x]].id)
			if habitat == "desert":
				continue
			var roll := _hash01(x + 61, z + 67, world_seed + 2203)
			if roll >= chance:
				continue
			var top := heights[z * width + x]
			var ground := _get_block(chunks, x, top, z)
			if ground not in [Blocks.GRASS, Blocks.MUD]:
				continue
			if _get_block(chunks, x, top + 1, z) != Blocks.AIR:
				continue
			if not _melon_near_greenery(chunks, x, top, z, ground):
				continue
			var size := 1 + int(_hash01(x + 7, z + 13, world_seed + 2213) * float(MELON_CLUSTER_MAX))
			var cells: Array[Vector2i] = [cell]
			var first_dir := int(_hash01(x + 3, z + 5, world_seed + 2219) * 4.0) % 4
			for step in range(4):
				if cells.size() >= size:
					break
				var candidate: Vector2i = cell + DIRS_4[(first_dir + step) % 4]
				if not _melon_cell_valid(chunks, heights, water, width, depth, candidate, top):
					continue
				var duplicate := false
				for taken: Vector2i in cells:
					if taken == candidate:
						duplicate = true
						break
				if not duplicate:
					cells.append(candidate)
			for cluster_cell: Vector2i in cells:
				_set_block(chunks, cluster_cell.x, top + 1, cluster_cell.y, Blocks.MELON)
				placed += 1
	return placed

static func _melon_cell_valid(
	chunks: Dictionary, heights: PackedInt32Array, water: Dictionary,
	width: int, depth: int, cell: Vector2i, top: int
) -> bool:
	if cell.x < 1 or cell.y < 1 or cell.x >= width - 1 or cell.y >= depth - 1:
		return false
	if water.has(cell) or heights[cell.y * width + cell.x] != top:
		return false
	if _get_block(chunks, cell.x, top, cell.y) not in [Blocks.GRASS, Blocks.MUD]:
		return false
	return _get_block(chunks, cell.x, top + 1, cell.y) == Blocks.AIR

## Melons prefer grass ground; mud sites need nearby grass or fern cover.
static func _melon_near_greenery(
	chunks: Dictionary, x: int, top: int, z: int, ground: int
) -> bool:
	if ground == Blocks.GRASS:
		return true
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			if dx == 0 and dz == 0:
				continue
			var block := _get_block(chunks, x + dx, top, z + dz)
			if block == Blocks.GRASS:
				return true
			var plant := _get_block(chunks, x + dx, top + 1, z + dz)
			if plant in [Blocks.NATURAL_FERN, Blocks.TALL_GRASS, Blocks.SHORT_GRASS]:
				return true
	return false

static func _plant_reeds_ferns_v8(
	chunks: Dictionary, heights: PackedInt32Array, biomes: PackedByteArray,
	width: int, depth: int, center_x: float, center_z: float,
	world_seed: int, water: Dictionary, vegetation: float, settings: Dictionary, inland_ferns: bool
) -> int:
	if vegetation <= 0.0:
		return 0
	var allow_inland := inland_ferns and not GenSettings.is_arid(settings)
	var placed := 0
	for z in range(2, depth - 2):
		for x in range(2, width - 2):
			if Vector2(float(x) - center_x, float(z) - center_z).length() < SPAWN_CLEAR_RADIUS:
				continue
			var cell := Vector2i(x, z)
			if water.has(cell):
				continue
			# Reeds need a bank. A sparse second roll admits inland ferns.
			var near_water := false
			for dir: Vector2i in DIRS_4:
				if water.has(cell + dir) and absi(heights[z * width + x] - int(water[cell + dir])) <= 1:
					near_water = true
					break
			if not near_water and (not allow_inland or _hash01(x, z, world_seed + 1879) >= 0.035):
				continue
			var top := heights[z * width + x]
			var ground := _get_block(chunks, x, top, z)
			if ground not in [Blocks.GRASS, Blocks.MUD, Blocks.SAND]:
				continue
			if _get_block(chunks, x, top + 1, z) != Blocks.AIR:
				continue
			var roll := _hash01(x, z, world_seed + 1801)
			if near_water and roll < 0.20 * vegetation:
				_set_block(chunks, x, top + 1, z, Blocks.NATURAL_REED)
				placed += 1
			else:
				var habitat_id: String = Climate.DEFINITIONS[biomes[z * width + x]].id
				var tropical_island := String(settings.get("custom_base", "")) == "tropical"
				var fern_habitat := habitat_id in ["temperate_forest", "wetlands"] or (not near_water and habitat_id == "plains") \
					or (tropical_island and habitat_id in ["plains", "temperate_forest"])
				if roll < FERN_SCATTER_FACTOR * vegetation and ground != Blocks.SAND and fern_habitat:
					_set_block(chunks, x, top + 1, z, Blocks.NATURAL_FERN)
					placed += 1
	return placed

static func _plant_arid_starter_grove(
	chunks: Dictionary, heights: PackedInt32Array, width: int, depth: int,
	center_x: float, center_z: float, world_seed: int,
	placed: Array[Vector2i]
) -> void:
	var anchor := Vector2i(-1, -1)
	for relaxed in [false, true]:
		var best_score := -1.0
		for z in range(maxi(1, int(center_z) - 18), mini(depth - 1, int(center_z) + 19)):
			for x in range(maxi(1, int(center_x) - 18), mini(width - 1, int(center_x) + 19)):
				var distance := Vector2(float(x) - center_x, float(z) - center_z).length()
				if distance < 10.0 or distance > 17.0:
					continue
				var top := heights[z * width + x]
				if _get_block(chunks, x, top, z) not in [Blocks.SAND, Blocks.GRASS]:
					continue
				if _get_block(chunks, x, top + 1, z) != Blocks.AIR:
					continue
				if not relaxed and not _gentle_site(heights, width, depth, x, z):
					continue
				var score := _hash01(x, z, world_seed + 911)
				if score > best_score:
					best_score = score
					anchor = Vector2i(x, z)
		if anchor.x >= 0:
			break
	if anchor.x < 0:
		return
	# A compact stand: centre plus three neighbours two blocks away, which is
	# close enough to read as one grove and far enough for separate trunks.
	for offset: Vector2i in [Vector2i(0, 0), Vector2i(-2, 1), Vector2i(2, 1), Vector2i(0, 3)]:
		var cell := anchor + offset
		if cell.x < 2 or cell.y < 2 or cell.x >= width - 2 or cell.y >= depth - 2:
			continue
		var top := heights[cell.y * width + cell.x]
		if _get_block(chunks, cell.x, top, cell.y) not in [Blocks.SAND, Blocks.GRASS]:
			continue
		if _get_block(chunks, cell.x, top + 1, cell.y) != Blocks.AIR:
			continue
		if _palm_too_close(placed, cell.x, cell.y):
			continue
		_place_palm(chunks, cell.x, top, cell.y, world_seed)
		placed.append(cell)

## One palm column: a marker block at the base and a trunk of the same species
## above it, so harvesting treats the whole stand as one tree.
static func _place_palm(
	chunks: Dictionary, x: int, top: int, z: int, world_seed: int
) -> void:
	var height := 6 + int(_hash01(x + 17, z + 23, world_seed + 1603) * 3.0)
	_set_block(chunks, x, top + 1, z, Blocks.NATURAL_PALM)
	for level in range(1, height):
		_set_block(chunks, x, top + 1 + level, z, Blocks.NATURAL_TRUNK)

## True when any water column within [param radius] has a surface in the
## inclusive range. Ocean and inland water are distinguished by surface height:
## the sea sits at [constant V8_SEA_LEVEL], lakes and rivers above it.
static func _palm_water_within(
	water: Dictionary, cell: Vector2i, radius: int, minimum_surface: int, maximum_surface: int
) -> bool:
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var key := cell + Vector2i(dx, dz)
			if not water.has(key):
				continue
			var surface := int(water[key])
			if surface >= minimum_surface and surface <= maximum_surface:
				return true
	return false

## Palms are thin, crownless-at-ground trunks, so a grove can stand closer than
## the oak spacing without the canopy gaps that [constant MIN_TREE_SPACING]
## protects against.
static func _palm_too_close(planted: Array[Vector2i], x: int, z: int) -> bool:
	for other: Vector2i in planted:
		if maxi(absi(x - other.x), absi(z - other.y)) < PALM_SPACING:
			return true
	return false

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

## A small, reachable stone seam beside the spawn meadow. Other stone is left to
## slopes and explicit settings, so the starter patch is the only guaranteed one.
static func _place_natural_starter_resources(
	chunks: Dictionary,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	seed: int
) -> void:
	var center := Vector2i(width / 2, depth / 2)
	var best := Vector2i(-1, -1)
	var best_score := -1.0
	for z in range(center.y - 9, center.y + 10):
		for x in range(center.x - 9, center.x + 10):
			if x < 1 or z < 1 or x >= width - 1 or z >= depth - 1:
				continue
			var distance := Vector2(float(x) - float(center.x), float(z) - float(center.y)).length()
			if distance < 5.0 or distance > 9.0:
				continue
			var y := heights[z * width + x]
			if _get_block(chunks, x, y, z) != Blocks.GRASS:
				continue
			if _get_block(chunks, x, y + 1, z) != Blocks.AIR:
				continue
			var score := _hash01(x, z, seed + 1331)
			if score > best_score:
				best_score = score
				best = Vector2i(x, z)
	if best.x < 0:
		return
	var seam_y := heights[best.y * width + best.x]
	# Exposed surface stone can be harvested without a tool; leave the air above
	# it clear so navigation and the reachability checks see a standing spot.
	_set_block(chunks, best.x, seam_y, best.y, Blocks.STONE)
	var placed_loose := false
	for dir: Vector2i in DIRS_4:
		var side := best + dir
		var side_y := heights[side.y * width + side.x]
		if _get_block(chunks, side.x, side_y, side.y) != Blocks.GRASS:
			continue
		if _get_block(chunks, side.x, side_y + 1, side.y) != Blocks.AIR:
			continue
		_set_block(chunks, side.x, side_y + 1, side.y, Blocks.LOOSE_STONE)
		placed_loose = true
		break
	if not placed_loose:
		_set_block(chunks, best.x, seam_y + 1, best.y, Blocks.LOOSE_STONE)

## Essential loose stone is independent from decorative vegetation density.
## Widely spaced candidates form occasional low outcrops without filling open
## meadows or relying on steep slopes that gentle islands rarely contain.
## Neutral abundance is 1.0 at the schema midpoint 0.5, so standard presets and
## every pre-Round-7 save keep their original outcrop count. Only version 11 and
## later read the Custom abundance value.
static func _resource_abundance(settings: Dictionary, version: int) -> float:
	if not uses_round7_balance(version):
		return 1.0
	var value := clampf(float(settings.get("resources", 0.5)), 0.0, 1.0)
	return clampf(1.0 + (value - 0.5) * 1.6, 0.2, 1.8)

static func _scatter_natural_resources(
	chunks: Dictionary,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	seed: int,
	water: Dictionary,
	abundance := 1.0
) -> void:
	var candidates: Array[Dictionary] = []
	for z in range(2, depth - 2):
		for x in range(2, width - 2):
			var cell := Vector2i(x, z)
			if water.has(cell):
				continue
			if Vector2(float(x) - center_x, float(z) - center_z).length() < 11.0:
				continue
			var top := heights[z * width + x]
			if _get_block(chunks, x, top, z) not in [Blocks.GRASS, Blocks.SAND, Blocks.STONE, Blocks.GRAVEL]:
				continue
			if _get_block(chunks, x, top + 1, z) != Blocks.AIR:
				continue
			candidates.append({"cell": cell, "score": _hash01(x + 41, z + 67, seed + 2027)})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.score) > float(b.score))
	# Abundance scales the established target rather than replacing it, so the
	# neutral multiplier 1.0 reproduces the original 8..24 outcrops exactly at
	# every world size.
	var base_target := clampi(roundi(float(width * depth) / 420.0), 8, 24)
	var target := clampi(roundi(float(base_target) * maxf(abundance, 0.0)), 1, 48)
	var chosen: Array[Vector2i] = []
	for candidate: Dictionary in candidates:
		var cell: Vector2i = candidate.cell
		var separated := true
		for existing: Vector2i in chosen:
			if Vector2(cell - existing).length_squared() < 25.0:
				separated = false
				break
		if not separated:
			continue
		var top := heights[cell.y * width + cell.x]
		if chosen.size() % 3 == 0:
			_set_block(chunks, cell.x, top, cell.y, Blocks.STONE)
		_set_block(chunks, cell.x, top + 1, cell.y, Blocks.LOOSE_STONE)
		chosen.append(cell)
		if chosen.size() >= target:
			break

## Round 2: small coherent cobblestone patches where rock reaches the surface.
##
## A deposit is a 3-5 cell blob of surface cobble on ground that is already
## stone, steep or beside an exposed stone face. Placing it on the surface
## (never floating) keeps collision, footsteps and pickaxe harvesting valid
## without touching terrain height or existing spawn protections. Selection is
## deterministic and spaced so a walk finds patches instead of speckle. One
## patch is guaranteed within a short walk of spawn for every preset, including
## gentle islands with no cliffs.
static func _place_cobblestone_deposits(
	chunks: Dictionary,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	center_x: float,
	center_z: float,
	seed: int,
	water: Dictionary,
	abundance := 1.0
) -> void:
	var rocky: Array[Dictionary] = []
	var gentle: Array[Dictionary] = []
	for z in range(2, depth - 2):
		for x in range(2, width - 2):
			var cell := Vector2i(x, z)
			if water.has(cell):
				continue
			if Vector2(float(x) - center_x, float(z) - center_z).length() < 11.0:
				continue
			var top := heights[z * width + x]
			var surface := _get_block(chunks, x, top, z)
			if surface not in [Blocks.GRASS, Blocks.DIRT, Blocks.STONE, Blocks.SNOW, Blocks.GRAVEL, Blocks.SAND]:
				continue
			if _get_block(chunks, x, top + 1, z) != Blocks.AIR:
				continue
			var slope := 0
			var stone_neighbour := surface == Blocks.STONE
			for dir: Vector2i in DIRS_4:
				var nx := x + dir.x
				var nz := z + dir.y
				slope = maxi(slope, absi(top - heights[nz * width + nx]))
				if _get_block(chunks, nx, heights[nz * width + nx], nz) == Blocks.STONE:
					stone_neighbour = true
			var score := _hash01(x + 131, z + 197, seed + 2411)
			var entry := {"cell": cell, "score": score, "top": top}
			if stone_neighbour or slope >= 2:
				entry["score"] = float(score) + 0.4
				rocky.append(entry)
			else:
				gentle.append(entry)
	var candidates := rocky + gentle
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.score) > float(b.score))
	var target := clampi(roundi(float(width * depth) / 700.0 * maxf(abundance, 0.0)), 2, 14)
	var chosen: Array[Vector2i] = []
	for candidate: Dictionary in candidates:
		var cell: Vector2i = candidate.cell
		if Vector2(cell - Vector2i(int(center_x), int(center_z))).length() < 11.0:
			continue
		var separated := true
		for existing: Vector2i in chosen:
			if Vector2(cell - existing).length_squared() < 36.0:
				separated = false
				break
		if not separated:
			continue
		_grow_cobblestone_patch(chunks, heights, width, depth, seed, water, cell)
		chosen.append(cell)
		if chosen.size() >= target:
			break
	# Accessibility guarantee: gentle presets may offer no rocky candidate in
	# the selected set, so seed the nearest short-walk patch as well.
	var near_spawn := Vector2i(-1, -1)
	var near_distance := 30.0
	for entry: Dictionary in rocky:
		var cell: Vector2i = entry.cell
		var distance := Vector2(cell - Vector2i(int(center_x), int(center_z))).length()
		if distance < 11.0 or distance >= near_distance:
			continue
		if chosen.has(cell):
			continue
		near_distance = distance
		near_spawn = cell
	if near_spawn.x >= 0:
		_grow_cobblestone_patch(chunks, heights, width, depth, seed, water, near_spawn)
	elif chosen.is_empty() and not candidates.is_empty():
		_grow_cobblestone_patch(chunks, heights, width, depth, seed, water, candidates[0].cell)

## Replaces up to five connected surface cells with cobblestone. Only the top
## cell changes; the column below is untouched, so nothing floats and no height
## or water data is invalidated.
static func _grow_cobblestone_patch(
	chunks: Dictionary,
	heights: PackedInt32Array,
	width: int,
	depth: int,
	seed: int,
	water: Dictionary,
	origin: Vector2i
) -> void:
	var wanted := 3 + int(_hash01(origin.x + 7, origin.y + 23, seed + 2417) * 3.0)
	var queue: Array[Vector2i] = [origin]
	var seen := {origin: true}
	var placed := 0
	while not queue.is_empty() and placed < wanted:
		var cell: Vector2i = queue.pop_front()
		if cell.x < 2 or cell.y < 2 or cell.x >= width - 2 or cell.y >= depth - 2 or water.has(cell):
			continue
		var top := heights[cell.y * width + cell.x]
		var surface := _get_block(chunks, cell.x, top, cell.y)
		if surface in [Blocks.GRASS, Blocks.DIRT, Blocks.STONE, Blocks.SNOW, Blocks.GRAVEL, Blocks.SAND] and _get_block(chunks, cell.x, top + 1, cell.y) == Blocks.AIR:
			_set_block(chunks, cell.x, top, cell.y, Blocks.COBBLESTONE)
			placed += 1
		for dir: Vector2i in DIRS_4:
			var side := cell + dir
			if not seen.has(side):
				seen[side] = true
				queue.append(side)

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
	safe_branches := false,
	species_override := -1
) -> void:
	if safe_branches:
		var species := species_override if species_override != -1 else (Blocks.NATURAL_CONIFER if variant == TREE_TALL else Blocks.NATURAL_OAK)
		_set_block(chunks, x, base_y + 1, z, species)
		for i in range(1, trunk_height):
			_set_block(chunks, x, base_y + 1 + i, z, Blocks.NATURAL_TRUNK)
		return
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
