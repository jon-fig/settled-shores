extends RefCounted
## Version 9 natural-world generation coverage: settings propagation, deterministic
## seed+settings output, palette limits, zero densities, safe spawn, coastline
## containment and the selected inland water feature.

const VERSION := 9
const GenSettings = preload("res://scripts/world/generation_settings.gd")
const CLIMATE = preload("res://scripts/world/biome_climate.gd")

func run(tf: TestFramework) -> void:
	_determinism(tf)
	_settings_round_trip(tf)
	_palettes(tf)
	_zero_densities(tf)
	_spawn_and_coast(tf)
	_starting_access(tf)
	_water_features(tf)
	_land_and_mountains(tf)
	_clutter(tf)

func _determinism(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 deterministic generation")
	var settings := {
		"allowed_biomes": [],
		"land_coverage": 0.66,
		"relief": 0.35,
		"mountains": 0.0,
		"forest": 0.40,
		"vegetation": 0.55,
		"water": "river",
	}
	var first := _generate(4242, 4, 4, settings)
	var second := _generate(4242, 4, 4, settings)
	tf.equal(_world_hash(second["chunks"]), _world_hash(first["chunks"]), "same seed and settings produce identical voxels")
	tf.equal(first["spawn"], second["spawn"], "same seed and settings produce the same spawn")
	tf.equal(first["env"]["palette"], second["env"]["palette"], "palette selection is deterministic")
	var other := _generate(4242, 4, 4, GenSettings.normalized(settings).merged({"forest": 0.8}, true))
	tf.not_equal(_world_hash(other["chunks"]), _world_hash(first["chunks"]), "changing one setting changes the world")
	var other_seed := _generate(99, 4, 4, settings)
	tf.not_equal(_world_hash(other_seed["chunks"]), _world_hash(first["chunks"]), "changing the seed changes the world")

func _settings_round_trip(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 settings and save metadata")
	var settings := GenSettings.normalized({
		"allowed_biomes": ["plains", "wetlands"],
		"land_coverage": 0.52,
		"relief": 0.24,
		"mountains": 0.12,
		"forest": 0.31,
		"vegetation": 0.22,
		"water": "lake",
	})
	var world := VoxelWorld.new()
	world.generation_version = VERSION
	world.generation_settings = settings
	world.generate(4242, 4, 4, false)
	var payload := world.to_save_data(Vector3(32.5, 20.0, 32.5), Vector2.ZERO)
	tf.equal(SaveManager.validate_payload(payload), "", "version 9 save validates with its settings")
	tf.equal(payload.get("generation_settings"), settings, "save records the exact normalized settings")
	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(payload), "", "version 9 save applies cleanly")
	tf.equal(loaded.generation_settings, settings, "loaded world restores its generation settings")
	tf.equal(loaded.generation_version, VERSION, "loaded world restores its generation version")
	tf.equal(_world_hash(loaded.chunks), _world_hash(world.chunks), "settings round trip reproduces the same terrain")
	tf.equal(int(loaded.get_world_state().get("generation_version", -1)), VERSION, "world state exposes the generation version")

	var invalid := payload.duplicate(true)
	invalid["generation_settings"] = settings.duplicate(true)
	invalid["generation_settings"]["water"] = "ocean"
	tf.not_equal(SaveManager.validate_payload(invalid), "", "unknown water feature is rejected")
	var missing := payload.duplicate(true)
	missing.erase("generation_settings")
	tf.not_equal(SaveManager.validate_payload(missing), "", "prototype save without generation settings is rejected clearly")
	var out_of_range := payload.duplicate(true)
	out_of_range["generation_settings"] = settings.duplicate(true)
	out_of_range["generation_settings"]["forest"] = 1.5
	tf.not_equal(SaveManager.validate_payload(out_of_range), "", "out-of-range generation value is rejected")
	world.free()
	loaded.free()

func _palettes(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 biome palette limits")
	var automatic := _generate(4242, 4, 4, {})
	var palette: Array = automatic["env"]["palette"]
	tf.check(palette.size() >= 1 and palette.size() <= 2, "automatic small world uses one dominant biome and at most one secondary")
	tf.check(String(palette[0]) in ["plains", "temperate_forest"], "automatic dominant biome is temperate")
	var allowed_biomes := _biome_ids(automatic["env"])
	for id: String in allowed_biomes:
		tf.check(palette.has(id), "generated biome '%s' is in the chosen palette" % id)

	var single := _generate(99, 4, 4, {"allowed_biomes": ["plains"]})
	tf.equal(single["env"]["palette"], ["plains"], "explicit single biome palette is respected")
	var only_plains := true
	for biome: int in single["env"]["biomes"]:
		only_plains = only_plains and String(CLIMATE.DEFINITIONS[biome].id) == "plains"
	tf.check(only_plains, "every explicit-plains column is plains")

	var excluded := _generate(99, 4, 4, {"allowed_biomes": ["wetlands", "desert"]})
	tf.check((excluded["env"]["palette"] as Array).size() <= 2, "explicit pair does not add a third biome")
	var palette_allowed := true
	for entry: String in excluded["env"]["palette"]:
		palette_allowed = palette_allowed and entry in ["wetlands", "desert"]
	tf.check(palette_allowed, "palette respects the explicit allowed list")
	var no_excluded_biome := true
	for biome: int in excluded["env"]["biomes"]:
		no_excluded_biome = no_excluded_biome and String(CLIMATE.DEFINITIONS[biome].id) in ["wetlands", "desert"]
	tf.check(no_excluded_biome, "no excluded biome appears in voxel data")

	var snow := _generate(666, 4, 4, {
		"allowed_biomes": ["plains", "snowy_highlands"],
		"mountains": 0.3,
		"relief": 0.5,
	})
	var has_snow_biome := false
	for biome: int in snow["env"]["biomes"]:
		has_snow_biome = has_snow_biome or String(CLIMATE.DEFINITIONS[biome].id) == "snowy_highlands"
	tf.check(has_snow_biome, "explicitly allowed snowy region can appear")
	tf.check(_count_block(snow["chunks"], Blocks.SNOW) > 0, "snowy region uses snow surface at eligible elevation")

func _zero_densities(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 zero densities")
	var bare := _generate(31337, 4, 4, {"forest": 0.0, "vegetation": 0.0})
	tf.equal(int(bare["env"].get("tree_count", -1)), 0, "forest density zero plants no trees")
	tf.equal(_count_block(bare["chunks"], Blocks.WOOD), 0, "forest density zero leaves no logs")
	tf.equal(_count_block(bare["chunks"], Blocks.LEAVES), 0, "forest density zero leaves no canopies")
	for id: int in [Blocks.TALL_GRASS, Blocks.FLOWER_RED, Blocks.FLOWER_YELLOW, Blocks.FLOWER_BLUE, Blocks.BUSH]:
		tf.equal(_count_block(bare["chunks"], id), 0, "ground vegetation zero removes plant id %d" % id)
	var woods_only := _generate(31337, 4, 4, {"forest": 0.0, "vegetation": 0.6})
	tf.equal(_count_block(woods_only["chunks"], Blocks.WOOD), 0, "forest zero remains zero when ground cover is on")
	tf.check(_count_block(woods_only["chunks"], Blocks.TALL_GRASS) > 0, "ground cover still generates independently")

func _spawn_and_coast(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 safe spawn and coastline")
	for seed_value in [4242, 99, 2026, 777]:
		for size in [4, 6]:
			var case := _generate(seed_value, size, size, {})
			var spawn: Vector3 = case["spawn"]
			var chunks: Dictionary = case["chunks"]
			var env: Dictionary = case["env"]
			var cell := Vector3i(floori(spawn.x), int(spawn.y), floori(spawn.z))
			tf.equal(_block_at(chunks, cell), Blocks.AIR, "seed %d size %d spawn cell is air" % [seed_value, size])
			tf.check(Blocks.is_solid(_block_at(chunks, cell + Vector3i.DOWN)), "seed %d size %d spawn is supported" % [seed_value, size])
			tf.check(not Blocks.is_water(_block_at(chunks, cell + Vector3i.DOWN)), "seed %d size %d spawn is dry" % [seed_value, size])
			var nearby_water := false
			for dz in range(-2, 3):
				for dx in range(-2, 3):
					if env["water"].has(Vector2i(cell.x + dx, cell.z + dz)):
						nearby_water = true
			tf.check(not nearby_water, "seed %d size %d spawn clearing has no water" % [seed_value, size])
			tf.check(int(env.get("tree_count", 0)) > 0, "seed %d size %d keeps starting woodland" % [seed_value, size])
			tf.check(_tree_near(chunks, spawn, 20), "seed %d size %d has a tree within starting reach" % [seed_value, size])

			var width: int = int(size) * WorldConfig.CHUNK_SIZE
			var border_dry := false
			for i in range(width):
				for edge: Vector2i in [
					Vector2i(i, 0), Vector2i(i, width - 1),
					Vector2i(0, i), Vector2i(width - 1, i),
				]:
					if not env["water"].has(edge):
						border_dry = true
			tf.check(not border_dry, "seed %d size %d map edge is ocean" % [seed_value, size])
			var outer_land := false
			for i in range(width):
				for cell2: Vector2i in [
					Vector2i(i, 2), Vector2i(i, width - 3),
					Vector2i(2, i), Vector2i(width - 3, i),
				]:
					if not env["water"].has(cell2):
						outer_land = true
			tf.check(not outer_land, "seed %d size %d keeps an ocean buffer inside the map edge" % [seed_value, size])
			tf.check(_all_water_supported(chunks, env["water"]), "seed %d size %d water columns are terrain supported" % [seed_value, size])

func _starting_access(tf: TestFramework) -> void:
	tf.begin_suite("Version 10 starting resources are reachable")
	var world := VoxelWorld.new()
	# Starter resources were added with the Round 4 markers, so this check
	# belongs to the current natural version. Version 9 regenerates its original
	# Round 3 vegetation and has no guaranteed starter seam.
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	world.generate(4242, 4, 4, false)
	var origin := Vector3i(world.spawn_position.floor())
	var tree_target := _nearest_tree_approach(world, origin)
	var stone := _nearest_block(world, origin, Blocks.LOOSE_STONE)
	tf.check(tree_target.x >= 0, "a starting tree has an adjacent standing cell")
	if tree_target.x >= 0:
		tf.check(VoxelNavigation.find_path(world, origin, tree_target).ok, "starting logs have a walkable route from spawn")
	tf.check(stone.x >= 0, "a starting loose-stone deposit exists")
	if stone.x >= 0:
		tf.check(VoxelNavigation.find_path(world, origin, stone).ok, "starting stone has a walkable route from spawn")
	var deposit := _nearest_block(world, origin, Blocks.STONE, true)
	tf.check(deposit.x >= 0, "spawn clearing exposes stone for the first pickaxe-free harvest")
	world.free()

func _nearest_tree_approach(world: VoxelWorld, origin: Vector3i) -> Vector3i:
	var best := Vector3i(-1, -1, -1)
	var best_distance := 999999
	for z in range(64):
		for x in range(0, 64):
			for y in range(1, 40):
				if world.get_block(Vector3i(x, y, z)) not in [Blocks.WOOD, Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_PALM]:
					continue
				if Blocks.is_tree(world.get_block(Vector3i(x, y - 1, z))) or world.get_block(Vector3i(x, y - 1, z)) == Blocks.WOOD:
					continue
				for dir: Vector2i in WorldGenerator.DIRS_4:
					var side := Vector3i(x + dir.x, y, z + dir.y)
					if not world.is_walkable(side):
						continue
					var distance := absi(side.x - origin.x) + absi(side.z - origin.z)
					if distance < best_distance:
						best_distance = distance
						best = side
	return best

func _nearest_block(world: VoxelWorld, origin: Vector3i, id: int, require_open := false) -> Vector3i:
	var best := Vector3i(-1, -1, -1)
	var best_distance := 999999
	for z in range(64):
		for x in range(64):
			for y in range(1, 40):
				if world.get_block(Vector3i(x, y, z)) != id:
					continue
				if require_open and world.get_block(Vector3i(x, y + 1, z)) != Blocks.AIR:
					continue
				var distance := absi(x - origin.x) + absi(z - origin.z)
				if distance < best_distance:
					best_distance = distance
					best = Vector3i(x, y, z)
	return best

func _water_features(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 inland water features")
	var none := _generate(4242, 4, 4, {"water": "none"})
	tf.equal(int(none["env"].get("river_cells", -1)), 0, "water none creates no river")
	tf.equal(int(none["env"].get("lake_cells", -1)), 0, "water none creates no lake")
	var only_sea := true
	for cell: Vector2i in none["env"]["water"]:
		if int(none["env"]["water"][cell]) != WorldGenerator.V8_SEA_LEVEL:
			only_sea = false
	tf.check(only_sea, "water none leaves only the surrounding ocean")

	var river := _generate(4242, 4, 4, {"water": "river"})
	tf.check(int(river["env"].get("river_cells", 0)) > 20, "river setting carves a substantial river")
	tf.equal(int(river["env"].get("lake_cells", 0)), 0, "river setting does not add a lake")
	tf.check(_water_reaches_border(river["env"]), "the river has a continuous outlet to the ocean")

	var lake := _generate(4242, 4, 4, {"water": "lake"})
	tf.check(int(lake["env"].get("lake_cells", 0)) > 20, "lake setting creates one contained lake")
	tf.equal(int(lake["env"].get("river_cells", 0)), 0, "lake setting does not add a river")
	var lake_max := 0
	for cell: Vector2i in lake["env"]["water"]:
		lake_max = maxi(lake_max, int(lake["env"]["water"][cell]))
	tf.check(lake_max > WorldGenerator.V8_SEA_LEVEL and lake_max <= WorldGenerator.V8_SEA_LEVEL + 8, "lake surface stays near sea level")
	tf.check(_lake_contained(lake["env"]), "lake water is contained by its banks")

	var mixed := _generate(1234, 4, 4, {"water": "mixed", "mountains": 0.5, "relief": 0.6})
	tf.check(int(mixed["env"].get("river_cells", 0)) > 20, "mixed setting includes a river")
	tf.check(int(mixed["env"].get("lake_cells", 0)) > 20, "mixed setting includes a lake")

func _land_and_mountains(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 land, relief and mountain controls")
	var low := _generate(2026, 4, 4, {"land_coverage": 0.35})
	var high := _generate(2026, 4, 4, {"land_coverage": 0.85})
	tf.check(float(low["env"]["land_ratio"]) < float(high["env"]["land_ratio"]), "land coverage raises the land fraction")
	tf.check(float(low["env"]["land_ratio"]) > 0.15, "minimum land coverage keeps a usable island")
	tf.check(float(high["env"]["land_ratio"]) < 0.95, "maximum land coverage still leaves an ocean border")
	tf.check(float(low["env"]["land_ratio"]) < 0.55, "minimum land coverage leaves substantial open water")

	var flat := _generate(2026, 4, 4, {"mountains": 0.0, "relief": 0.15})
	var rugged := _generate(2026, 4, 4, {"mountains": 0.8, "relief": 0.15})
	tf.check(_max_height(flat["env"]) <= 23, "mountain coverage zero adds no mountain relief")
	tf.check(_max_height(rugged["env"]) >= _max_height(flat["env"]) + 5, "mountain coverage creates higher landmarks")
	var gentle := _generate(2026, 4, 4, {"relief": 0.0, "mountains": 0.0})
	var rough := _generate(2026, 4, 4, {"relief": 1.0, "mountains": 0.0})
	tf.check(_height_span(rough["env"]) > _height_span(gentle["env"]), "terrain relief widens the inland height range")

func _clutter(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 restrained vegetation")
	var case := _generate(4242, 6, 6, {})
	var decorations := 0
	for id: int in [Blocks.TALL_GRASS, Blocks.FLOWER_RED, Blocks.FLOWER_YELLOW, Blocks.FLOWER_BLUE, Blocks.BUSH]:
		decorations += _count_block(case["chunks"], id)
	var land_cells := int(round(float(case["env"]["land_ratio"]) * float(6 * 16 * 6 * 16)))
	tf.check(decorations < int(land_cells * 0.10), "ground cover stays below ten percent of land cells")
	tf.check(int(case["env"].get("tree_count", 0)) < land_cells / 12, "woodland remains clustered instead of scattered")
	var sparse := _generate(4242, 6, 6, {"vegetation": 0.05, "forest": 0.1})
	var sparse_decor := 0
	for id: int in [Blocks.TALL_GRASS, Blocks.FLOWER_RED, Blocks.FLOWER_YELLOW, Blocks.FLOWER_BLUE, Blocks.BUSH]:
		sparse_decor += _count_block(sparse["chunks"], id)
	tf.check(sparse_decor < decorations, "lower ground-cover density produces less clutter")

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _generate(seed_value: int, chunks_x: int, chunks_z: int, settings: Dictionary) -> Dictionary:
	var chunks := {}
	for z in range(chunks_z):
		for x in range(chunks_x):
			chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	var normalized := GenSettings.normalized(settings)
	var spawn := WorldGenerator.generate(chunks, seed_value, chunks_x, chunks_z, VERSION, normalized)
	return {
		"chunks": chunks,
		"spawn": spawn,
		"env": WorldGenerator.last_environment,
		"settings": normalized,
	}

func _world_hash(chunks: Dictionary) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	var keys: Array = chunks.keys()
	keys.sort()
	for key: Vector2i in keys:
		context.update((chunks[key] as Chunk).blocks)
	return context.finish().hex_encode()

func _block_at(chunks: Dictionary, cell: Vector3i) -> int:
	if cell.x < 0 or cell.z < 0 or cell.y < 0 or cell.y >= WorldConfig.WORLD_HEIGHT:
		return Blocks.AIR
	var chunk: Chunk = chunks.get(Vector2i(cell.x / WorldConfig.CHUNK_SIZE, cell.z / WorldConfig.CHUNK_SIZE))
	if chunk == null:
		return Blocks.AIR
	return chunk.get_block(Vector3i(cell.x % WorldConfig.CHUNK_SIZE, cell.y, cell.z % WorldConfig.CHUNK_SIZE))

func _count_block(chunks: Dictionary, block_id: int) -> int:
	var count := 0
	for chunk: Chunk in chunks.values():
		count += chunk.blocks.count(block_id)
	return count

func _biome_ids(env: Dictionary) -> Array:
	var ids: Array = []
	for biome: int in env["biomes"]:
		var id := String(CLIMATE.DEFINITIONS[biome].id)
		if not ids.has(id):
			ids.append(id)
	return ids

func _tree_near(chunks: Dictionary, spawn: Vector3, radius: int) -> bool:
	var origin := Vector3i(spawn.floor())
	for z in range(origin.z - radius, origin.z + radius + 1):
		for x in range(origin.x - radius, origin.x + radius + 1):
			for y in range(maxi(0, origin.y - 2), mini(WorldConfig.WORLD_HEIGHT, origin.y + 14)):
				var id := _block_at(chunks, Vector3i(x, y, z))
				if id == Blocks.WOOD or Blocks.is_tree(id):
					return true
	return false

func _all_water_supported(chunks: Dictionary, water: Dictionary) -> bool:
	for cell: Vector2i in water:
		for y in range(WorldConfig.WORLD_HEIGHT):
			if not Blocks.is_water(_block_at(chunks, Vector3i(cell.x, y, cell.y))):
				continue
			var below := _block_at(chunks, Vector3i(cell.x, y - 1, cell.y))
			if not Blocks.is_solid(below) and not Blocks.is_water(below):
				return false
	return true

func _water_reaches_border(env: Dictionary) -> bool:
	var water: Dictionary = env["water"]
	var width := int(env["width"])
	var start := Vector2i(-1, -1)
	var highest := WorldGenerator.V8_SEA_LEVEL
	for cell: Vector2i in water:
		if int(water[cell]) > highest:
			highest = int(water[cell])
			start = cell
	if start.x < 0:
		return false
	var queue: Array[Vector2i] = [start]
	var seen := {start: true}
	var head := 0
	while head < queue.size():
		var cell: Vector2i = queue[head]
		head += 1
		if cell.x <= 0 or cell.y <= 0 or cell.x >= width - 1 or cell.y >= width - 1:
			return true
		for dir: Vector2i in WorldGenerator.DIRS_4:
			var side := cell + dir
			if water.has(side) and not seen.has(side):
				seen[side] = true
				queue.append(side)
	return false

func _lake_contained(env: Dictionary) -> bool:
	var water: Dictionary = env["water"]
	var heights: PackedInt32Array = env["heights"]
	var width := int(env["width"])
	var depth := int(env["depth"])
	var lake_cells: Array[Vector2i] = []
	for cell: Vector2i in water:
		if int(water[cell]) > WorldGenerator.V8_SEA_LEVEL + 1:
			lake_cells.append(cell)
	if lake_cells.is_empty():
		return false
	for cell: Vector2i in lake_cells:
		if cell.x < 3 or cell.y < 3 or cell.x >= width - 3 or cell.y >= depth - 3:
			return false
		for dir: Vector2i in WorldGenerator.DIRS_4:
			var side := cell + dir
			if water.has(side):
				continue
			if heights[side.y * width + side.x] < int(water[cell]) - 1:
				return false
	return true

func _max_height(env: Dictionary) -> int:
	var value := 0
	for height: int in env["heights"]:
		value = maxi(value, height)
	return value

func _height_span(env: Dictionary) -> int:
	var low := 999
	var high := -999
	for height: int in env["heights"]:
		low = mini(low, height)
		high = maxi(high, height)
	return high - low
