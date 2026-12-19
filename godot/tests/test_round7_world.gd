extends RefCounted
## Round 7 coverage: Arid resource balance, the Custom island preset, its safe
## extremes, Custom save/load, legacy generation preservation and larger-world
## residency.
##
## Every world here is generated headless and never enters the scene tree, so
## the assertions describe deterministic data rather than frame timing.

const GenSettings = preload("res://scripts/world/generation_settings.gd")
const CLIMATE = preload("res://scripts/world/biome_climate.gd")
const DECORATION_IDS := [
	Blocks.TALL_GRASS, Blocks.FLOWER_RED, Blocks.FLOWER_YELLOW,
	Blocks.FLOWER_BLUE, Blocks.BUSH,
]

func run(tf: TestFramework) -> void:
	_wetlands(tf)
	_arid_palms(tf)
	_arid_starting_adequacy(tf)
	_standard_presets_preserved(tf)
	_custom_configuration_isolation(tf)
	_custom_controls(tf)
	_custom_safeguards(tf)
	_custom_determinism(tf)
	_custom_save_load(tf)
	_legacy_generation(tf)
	_large_world_residency(tf)
	_hidden_water_edit(tf)
	_harvested_tree_persistence(tf)
	_fog_presentation(tf)

# --- Arid balance ----------------------------------------------------------

func _arid_palms(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 Arid palm availability")
	var arid := GenSettings.preset("arid")
	for seed_value in [4242, 2026, 777]:
		var small := _generate(seed_value, 4, 4, arid)
		var palms := _count(small["chunks"], Blocks.NATURAL_PALM)
		tf.check(palms >= 8, "Arid small seed %d has a usable palm stand (%d)" % [seed_value, palms])
		tf.check(palms <= 30, "Arid small seed %d stays sparse (%d palms)" % [seed_value, palms])
		tf.check(_palms_near_water(small), "Arid small seed %d palms sit beside water" % seed_value)
		tf.check(_palm_ground_open(small), "Arid small seed %d palms stand on open sand" % seed_value)
		var coverage := float(palms) / maxf(1.0, float(_land_cells(small)))
		tf.check(coverage < 0.03, "Arid seed %d keeps open desert identity (%.3f palm coverage)" % [seed_value, coverage])

	var medium := _generate(4242, 8, 8, arid)
	tf.check(
		_count(medium["chunks"], Blocks.NATURAL_PALM) >= 20,
		"Arid medium has substantially more palms than a small island"
	)

func _arid_starting_adequacy(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 Arid starting resources")
	for seed_value in [4242, 2026, 777]:
		var world := _world(seed_value, 4, 4, GenSettings.preset("arid"))
		var origin := Vector3i(world.spawn_position.floor())
		var tree := _nearest_tree_approach(world, origin)
		tf.check(tree.distance >= 0, "Arid seed %d has harvestable wood" % seed_value)
		tf.check(
			tree.distance <= 28,
			"Arid seed %d wood is within a short walk of spawn (%d)" % [seed_value, tree.distance]
		)
		tf.check(bool(tree.ok), "Arid seed %d starting wood is reachable from spawn" % seed_value)
		var stone := _nearest_block(world, origin, [Blocks.LOOSE_STONE, Blocks.STONE], true)
		tf.check(bool(stone.ok), "Arid seed %d exposed starting stone is reachable" % seed_value)
		tf.check(_spawn_supported(world), "Arid seed %d spawn is dry and supported" % seed_value)
		world.free()

# --- Preset preservation ---------------------------------------------------

func _standard_presets_preserved(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 standard preset preservation")
	for preset: String in ["temperate", "tropical", "highland"]:
		for seed_value in [4242, 2026]:
			var legacy := _generate_version(seed_value, 4, 4, GenSettings.preset(preset), 10)
			var current := _generate_version(seed_value, 4, 4, GenSettings.preset(preset), 11)
			tf.equal(
				_fingerprint(current["chunks"]),
				_fingerprint(legacy["chunks"]),
				"%s seed %d is unchanged by the Round 7 balance" % [preset, seed_value]
			)
	var arid_legacy := _generate_version(4242, 4, 4, GenSettings.preset("arid"), 10)
	var arid_current := _generate_version(4242, 4, 4, GenSettings.preset("arid"), 11)
	tf.not_equal(
		_fingerprint(arid_current["chunks"]),
		_fingerprint(arid_legacy["chunks"]),
		"Arid terrain deliberately changes with the new palm layout"
	)
	tf.check(
		_count(arid_current["chunks"], Blocks.NATURAL_PALM)
			> _count(arid_legacy["chunks"], Blocks.NATURAL_PALM),
		"Arid gains palms without any other preset changing"
	)

# --- Custom configuration --------------------------------------------------

func _custom_configuration_isolation(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 Custom configuration isolation")
	var first := GenSettings.custom_from_base("temperate")
	var second := GenSettings.custom_from_base("temperate")
	tf.check(not first.is_empty() and not second.is_empty(), "a Custom copy can be created")
	first["forest"] = 0.70
	first["land_coverage"] = 0.80
	tf.equal(float(second["forest"]), 0.28, "each Custom copy is its own dictionary")
	tf.equal(float(second["land_coverage"]), 0.62, "a second copy keeps its own land coverage")
	tf.equal(
		float(GenSettings.PRESETS["temperate"]["forest"]),
		float(GenSettings.preset("temperate")["forest"]),
		"editing a Custom copy never mutates the standard preset"
	)
	var fresh := GenSettings.custom_from_base("temperate")
	tf.equal(float(fresh["forest"]), 0.28, "a fresh Custom copy starts from the base value")
	tf.equal(String(fresh["custom_base"]), "temperate", "a Custom copy records its base environment")

	# Standard presets stay readable after arbitrary Custom edits, and every
	# returned dictionary is independent.
	var standard_a := GenSettings.preset("arid")
	standard_a["forest"] = 0.9
	tf.equal(float(GenSettings.preset("arid")["forest"]), 0.06, "standard presets are immutable")
	tf.equal(String(GenSettings.preset("arid")["custom_base"]), "", "standard presets have no Custom base")

	var reset := GenSettings.clamp_custom(GenSettings.custom_from_base("arid"))
	var expected := GenSettings.preset("arid")
	for key: String in ["land_coverage", "relief", "mountains", "forest", "vegetation", "resources"]:
		tf.equal(float(reset[key]), float(expected[key]), "reset restores the '%s' base value" % key)
	tf.equal(String(reset["water"]), String(expected["water"]), "reset restores the base water feature")
	tf.check(not GenSettings.is_customized(reset), "a reset Custom island reports no edits")
	reset["forest"] = 0.4
	tf.check(GenSettings.is_customized(reset), "an edited Custom island reports its edits")

func _custom_controls(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 Custom control effects")
	var base := GenSettings.custom_from_base("temperate")
	var low_land := GenSettings.clamp_custom(base.merged({"land_coverage": 0.30}, true))
	var high_land := GenSettings.clamp_custom(base.merged({"land_coverage": 0.85}, true))
	var low_case := _generate(1234, 4, 4, low_land)
	var high_case := _generate(1234, 4, 4, high_land)
	tf.check(
		float(low_case["env"]["land_ratio"]) < float(high_case["env"]["land_ratio"]),
		"land coverage changes the island area"
	)

	var flat := GenSettings.clamp_custom(base.merged({"relief": 0.0}, true))
	var hilly := GenSettings.clamp_custom(base.merged({"relief": 0.70}, true))
	tf.check(
		_height_span(_generate(1234, 4, 4, hilly)["env"]) > _height_span(_generate(1234, 4, 4, flat)["env"]),
		"terrain elevation widens the height range"
	)

	var smooth := GenSettings.clamp_custom(base.merged({"mountains": 0.0}, true))
	var rugged := GenSettings.clamp_custom(base.merged({"mountains": 0.70}, true))
	tf.check(
		_max_height(_generate(1234, 4, 4, rugged)["env"]) > _max_height(_generate(1234, 4, 4, smooth)["env"]),
		"rocky terrain raises landmarks"
	)

	var barren := GenSettings.clamp_custom(base.merged({"forest": 0.05}, true))
	var woods := GenSettings.clamp_custom(base.merged({"forest": 0.75}, true))
	tf.check(
		int(_generate(1234, 4, 4, woods)["env"]["tree_count"]) > int(_generate(1234, 4, 4, barren)["env"]["tree_count"]),
		"tree cover changes the woodland count"
	)

	var bare := GenSettings.clamp_custom(base.merged({"vegetation": 0.05}, true))
	var lush := GenSettings.clamp_custom(base.merged({"vegetation": 1.0}, true))
	tf.check(
		_decoration_count(_generate(1234, 4, 4, lush)["chunks"])
			> _decoration_count(_generate(1234, 4, 4, bare)["chunks"]),
		"ground vegetation changes the ground cover"
	)

	var scarce := GenSettings.clamp_custom(base.merged({"resources": 0.0}, true))
	var plentiful := GenSettings.clamp_custom(base.merged({"resources": 1.0}, true))
	tf.check(
		_count(_generate(1234, 4, 4, plentiful)["chunks"], Blocks.LOOSE_STONE)
			> _count(_generate(1234, 4, 4, scarce)["chunks"], Blocks.LOOSE_STONE),
		"stone abundance changes the exposed outcrops"
	)

	var dry := GenSettings.clamp_custom(base.merged({"water": "none"}, true))
	var wet := GenSettings.clamp_custom(base.merged({"water": "mixed"}, true))
	tf.check(
		int(_generate(1234, 4, 4, wet)["env"].get("river_cells", 0)) > 0,
		"abundant inland water adds a river"
	)
	tf.equal(
		int(_generate(1234, 4, 4, dry)["env"].get("river_cells", 0)) + int(_generate(1234, 4, 4, dry)["env"].get("lake_cells", 0)),
		0,
		"no inland water leaves only the ocean"
	)

func _custom_safeguards(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 Custom safeguards")
	var base := GenSettings.custom_from_base("temperate")
	var minimum := GenSettings.clamp_custom({
		"custom_base": "temperate",
		"land_coverage": 0.0,
		"relief": 0.0,
		"mountains": 0.0,
		"forest": 0.0,
		"vegetation": 0.0,
		"resources": 0.0,
		"water": "none",
	})
	tf.equal(float(minimum["land_coverage"]), 0.30, "minimum land coverage is clamped to the safe range")
	tf.equal(float(minimum["forest"]), 0.05, "minimum tree cover stays above barren")
	var low_case := _generate(77, 4, 4, minimum)
	tf.check(float(low_case["env"]["land_ratio"]) > 0.15, "a minimum island keeps usable land")
	tf.check(int(low_case["env"]["tree_count"]) > 0, "a minimum island still has starting wood")
	tf.check(_spawn_valid(low_case), "a minimum island keeps a valid spawn")

	var maximum := GenSettings.clamp_custom({
		"custom_base": "temperate",
		"land_coverage": 1.0,
		"relief": 1.0,
		"mountains": 1.0,
		"forest": 1.0,
		"vegetation": 1.0,
		"resources": 1.0,
		"water": "mixed",
	})
	tf.equal(float(maximum["land_coverage"]), 0.85, "maximum land coverage is clamped to the safe range")
	tf.equal(float(maximum["mountains"]), 0.70, "maximum rocky terrain is clamped to the safe range")
	var high_case := _generate(77, 4, 4, maximum)
	tf.check(float(high_case["env"]["land_ratio"]) < 0.95, "a maximum island still leaves an ocean border")
	tf.check(_spawn_valid(high_case), "a maximum island keeps a valid spawn")
	tf.check(_all_water_supported(high_case["chunks"], high_case["env"]["water"]), "a maximum island keeps water supported")

	# An out-of-range raw dictionary is clamped rather than rejected; the
	# generator never receives a value the UI cannot produce.
	var clamped := GenSettings.clamp_custom({"land_coverage": 5.0, "forest": -2.0})
	tf.check(float(clamped["land_coverage"]) <= 0.85, "an out-of-range land value is clamped down")
	tf.check(float(clamped["forest"]) >= 0.05, "an out-of-range forest value is clamped up")
	tf.equal(GenSettings.validate(clamped), "", "clamped Custom settings validate")

func _custom_determinism(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 deterministic Custom generation")
	var settings := GenSettings.clamp_custom({
		"custom_base": "tropical",
		"land_coverage": 0.55,
		"relief": 0.40,
		"mountains": 0.25,
		"forest": 0.35,
		"vegetation": 0.60,
		"resources": 0.30,
		"water": "mixed",
	})
	var first := _generate(9090, 4, 4, settings)
	var second := _generate(9090, 4, 4, settings)
	tf.equal(_fingerprint(second["chunks"]), _fingerprint(first["chunks"]), "identical Custom settings reproduce identical voxels")
	tf.equal(second["spawn"], first["spawn"], "identical Custom settings reproduce the same spawn")
	var other := _generate(9091, 4, 4, settings)
	tf.not_equal(_fingerprint(other["chunks"]), _fingerprint(first["chunks"]), "a different seed changes the Custom world")

func _custom_save_load(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 Custom save compatibility")
	var settings := GenSettings.clamp_custom({
		"custom_base": "arid",
		"land_coverage": 0.52,
		"relief": 0.25,
		"mountains": 0.05,
		"forest": 0.10,
		"vegetation": 0.15,
		"resources": 0.70,
		"wetlands": "common",
		"water": "lake",
	})
	var world := _world(31337, 4, 4, settings)
	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	tf.equal(SaveManager.validate_payload(payload), "", "a Custom save validates")
	tf.equal(String(payload["generation_settings"].get("custom_base", "")), "arid", "a Custom save records its base environment")
	tf.equal(float(payload["generation_settings"]["resources"]), 0.70, "a Custom save records its resolved resource abundance")

	tf.equal(payload["generation_settings"]["wetlands"], "common", "save records wetland choice")
	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(payload), "", "a Custom save applies cleanly")
	tf.equal(_fingerprint(loaded.chunks), _fingerprint(world.chunks), "a Custom save reproduces the same terrain")
	tf.equal(
		float(loaded.generation_settings["land_coverage"]),
		0.52,
		"a Custom world loads its own resolved settings, not the base preset defaults"
	)
	# Changing the current preset defaults must not affect a stored Custom world.
	var altered_defaults := GenSettings.preset("arid")
	tf.equal(float(altered_defaults["land_coverage"]), 0.68, "the Arid preset itself is untouched")
	loaded.free()
	world.free()

# --- Legacy and world scale ------------------------------------------------

func _legacy_generation(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 legacy generation preservation")
	# Pinned fingerprint from the pre-Round-7 build. A version 10 save must keep
	# generating its original Arid vegetation.
	var legacy := _generate_version(4242, 4, 4, GenSettings.preset("arid"), 10)
	tf.equal(_short_hash(legacy["chunks"]), "8a4ce27284ef", "version 10 Arid generation is byte-for-byte preserved")
	tf.equal(_count(legacy["chunks"], Blocks.NATURAL_PALM), 2, "version 10 Arid keeps its original two palms")
	tf.check(
		WorldGenerator.uses_round4_markers(WorldGenerator.V10_NATURAL_VERSION),
		"version 10 keeps the Round 4 tree markers"
	)
	tf.check(
		WorldGenerator.uses_round7_balance(WorldGenerator.NATURAL_VERSION)
			and not WorldGenerator.uses_round7_balance(WorldGenerator.V10_NATURAL_VERSION),
		"the Round 7 balance is gated to the new version"
	)
	tf.equal(WorldGenerator.V11_NATURAL_VERSION, 11, "Round 7 worlds retain version 11")
	tf.equal(WorldGenerator.NATURAL_VERSION, 17, "new worlds generate harvestable leaf shrubs")
	tf.check(WorldGenerator.uses_cobblestone_deposits(WorldGenerator.NATURAL_VERSION)
			and not WorldGenerator.uses_cobblestone_deposits(WorldGenerator.V13_WETLAND_VERSION),
		"cobblestone deposits are gated to version 14")
	tf.check(WorldGenerator.uses_melon_clusters(WorldGenerator.NATURAL_VERSION)
			and not WorldGenerator.uses_melon_clusters(WorldGenerator.V14_COBBLESTONE_VERSION),
		"wild melon clusters are gated to version 15")
	tf.check(not WorldGenerator.uses_round5_vegetation(11), "v11 retains its planting rules")
	var cactus_case := _generate_version(4242, 4, 4, GenSettings.preset("arid"), 12)
	tf.check(_count(cactus_case.chunks, Blocks.NATURAL_CACTUS) > 0, "Arid vegetation includes cacti")
	for plant in [Blocks.NATURAL_CACTUS, Blocks.NATURAL_REED, Blocks.NATURAL_FERN]:
		tf.check(not Items.yields_logs(plant), "wood gatherers ignore plant %d" % plant)
	var old_style := GenSettings.normalized({"format_version": 3})
	tf.equal(int(old_style["format_version"]), 5, "format 3 settings upgrade on load")
	tf.equal(GenSettings.validate(old_style), "", "upgraded settings still validate")

func _large_world_residency(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 larger-world residency")
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	world.generate(4242, 16, 16, false)
	tf.equal(world.chunks.size(), 256, "a large world holds all 256 authoritative chunks")
	world.enable_streaming(true)
	world.set_draw_distance("low")
	world.set_stream_focus(world.spawn_position)
	tf.check(world.begin_preparation(), "large-world preparation starts")
	var guard := 0
	while world.is_preparing() and guard < 400:
		world.step_preparation(1000000.0)
		guard += 1
	var resident_after_prepare := int(world.chunk_streaming_state()["chunks_resident"])
	tf.check(resident_after_prepare > 0, "the initial region is rendered")
	tf.check(resident_after_prepare < 256, "not every chunk is rendered before gameplay")
	world.step_streaming(1000000.0)
	for _step in range(60):
		if world.step_streaming(4.0) == 0:
			break
	var state := world.chunk_streaming_state()
	tf.check(int(state["chunks_resident"]) < 256, "the low preset never renders the whole large world")
	tf.check(int(state["chunks_total"]) == 256, "streaming keeps every chunk as data")
	var far := Vector2i(15, 15)
	tf.check(not world.is_chunk_resident(far), "a far corner stays unrendered")
	tf.check(
		world.get_chunk(far).get_max_non_air_y() >= 0,
		"the unrendered corner still has authoritative terrain"
	)
	world.free()

func _hidden_water_edit(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 hidden water modifications")
	var world := _world(4242, 8, 8, GenSettings.defaults())
	world.enable_streaming(true)
	world.set_draw_distance("low")
	world.set_stream_focus(Vector3(8.5, 20.0, 8.5))
	for _step in range(400):
		if world.step_streaming(1000000.0) == 0:
			break
	var hidden := Vector2i(7, 7)
	tf.check(not world.is_chunk_resident(hidden), "the far chunk is outside the draw distance")
	var cell := WorldConfig.chunk_origin(hidden) + Vector3i(6, 20, 6)
	tf.check(world.set_block(cell, Blocks.SPRING), "a hidden water modification succeeds")
	tf.equal(world.get_block(cell), Blocks.SPRING, "the hidden water block is authoritative")
	world.set_draw_distance("very_high")
	for _step in range(400):
		if world.step_streaming(1000000.0) == 0:
			break
	tf.check(world.is_chunk_resident(hidden), "the chunk renders when the radius grows")
	tf.equal(world.get_block(cell), Blocks.SPRING, "the hidden water modification survives the reveal")
	world.free()

func _harvested_tree_persistence(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 harvested tree persistence")
	var world := _world(4242, 4, 4, GenSettings.preset("arid"))
	var root := _first_tree_root(world)
	tf.check(root.x >= 0, "an Arid world has a natural palm to fell")
	if root.x < 0:
		world.free()
		return
	tf.check(world.fell_tree(root), "the palm fells through the shared action path")
	tf.equal(world.get_block(root), Blocks.AIR, "the tree markers are removed immediately")
	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	tf.equal(SaveManager.validate_payload(payload), "", "the harvested save validates")
	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(payload), "", "the harvested save loads")
	tf.equal(loaded.get_block(root), Blocks.AIR, "the harvested tree stays gone after loading")
	tf.equal(_fingerprint(loaded.chunks), _fingerprint(world.chunks), "the harvested world round trips exactly")
	loaded.free()
	world.free()

func _fog_presentation(tf: TestFramework) -> void:
	tf.begin_suite("Round 7 fog presentation")
	for key: String in DrawDistance.ORDER:
		var radius := DrawDistance.blocks(key)
		tf.check(
			DrawDistance.fog_start(key) >= radius * 0.5,
			"%s fog leaves the near field clear" % key
		)
		tf.check(
			DrawDistance.fog_end(key) <= radius and DrawDistance.fog_end(key) > DrawDistance.fog_start(key),
			"%s fog still conceals the rendered boundary" % key
		)
	tf.check(
		is_equal_approx(DrawDistance.fog_start("medium"), 49.92),
		"medium fog begins just inside half the draw distance"
	)

# --- helpers ---------------------------------------------------------------

func _generate(seed_value: int, chunks_x: int, chunks_z: int, settings: Dictionary) -> Dictionary:
	return _generate_version(seed_value, chunks_x, chunks_z, settings, WorldGenerator.NATURAL_VERSION)

func _generate_version(
	seed_value: int, chunks_x: int, chunks_z: int, settings: Dictionary, version: int
) -> Dictionary:
	var chunks := {}
	for z in range(chunks_z):
		for x in range(chunks_x):
			chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	var normalized := GenSettings.normalized(settings)
	var spawn := WorldGenerator.generate(chunks, seed_value, chunks_x, chunks_z, version, normalized)
	return {"chunks": chunks, "spawn": spawn, "env": WorldGenerator.last_environment, "settings": normalized}

func _world(seed_value: int, chunks_x: int, chunks_z: int, settings: Dictionary) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.normalized(settings)
	world.generate(seed_value, chunks_x, chunks_z, false)
	return world

func _fingerprint(chunks: Dictionary) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	var keys: Array = chunks.keys()
	keys.sort()
	for key: Vector2i in keys:
		context.update((chunks[key] as Chunk).blocks)
	return context.finish().hex_encode()

func _short_hash(chunks: Dictionary) -> String:
	return _fingerprint(chunks).substr(0, 12)

func _count(chunks: Dictionary, id: int) -> int:
	var total := 0
	for chunk: Chunk in chunks.values():
		total += chunk.blocks.count(id)
	return total

func _decoration_count(chunks: Dictionary) -> int:
	var total := 0
	for id: int in DECORATION_IDS:
		total += _count(chunks, id)
	return total

func _land_cells(case: Dictionary) -> int:
	var env: Dictionary = case["env"]
	return int(round(float(env["land_ratio"]) * float(int(env["width"]) * int(env["depth"]))))

func _palms_near_water(case: Dictionary) -> bool:
	var chunks: Dictionary = case["chunks"]
	var water: Dictionary = case["env"]["water"]
	var width := int(case["env"]["width"])
	var depth := int(case["env"]["depth"])
	for z in range(depth):
		for x in range(width):
			if _block_at(chunks, Vector3i(x, _surface(chunks, x, z), z)) != Blocks.NATURAL_PALM:
				continue
			var near := false
			for dz in range(-3, 4):
				for dx in range(-3, 4):
					if water.has(Vector2i(x + dx, z + dz)):
						near = true
			if near:
				return true
	return false

func _palm_ground_open(case: Dictionary) -> bool:
	var chunks: Dictionary = case["chunks"]
	var width := int(case["env"]["width"])
	var depth := int(case["env"]["depth"])
	for z in range(depth):
		for x in range(width):
			var top := _surface(chunks, x, z)
			if _block_at(chunks, Vector3i(x, top, z)) != Blocks.NATURAL_PALM:
				continue
			var below := _block_at(chunks, Vector3i(x, top - 1, z))
			if below not in [Blocks.SAND, Blocks.GRASS]:
				return false
	return true

func _surface(chunks: Dictionary, x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		if _block_at(chunks, Vector3i(x, y, z)) == Blocks.NATURAL_PALM:
			return y
	return 0

func _block_at(chunks: Dictionary, cell: Vector3i) -> int:
	if cell.x < 0 or cell.z < 0 or cell.y < 0 or cell.y >= WorldConfig.WORLD_HEIGHT:
		return Blocks.AIR
	var chunk: Chunk = chunks.get(Vector2i(cell.x / WorldConfig.CHUNK_SIZE, cell.z / WorldConfig.CHUNK_SIZE))
	if chunk == null:
		return Blocks.AIR
	return chunk.get_block(Vector3i(cell.x % WorldConfig.CHUNK_SIZE, cell.y, cell.z % WorldConfig.CHUNK_SIZE))

func _spawn_valid(case: Dictionary) -> bool:
	var spawn: Vector3 = case["spawn"]
	var cell := Vector3i(floori(spawn.x), int(spawn.y), floori(spawn.z))
	var chunks: Dictionary = case["chunks"]
	if _block_at(chunks, cell) != Blocks.AIR:
		return false
	var below := _block_at(chunks, cell + Vector3i.DOWN)
	return Blocks.is_solid(below) and not Blocks.is_water(below)

func _spawn_supported(world: VoxelWorld) -> bool:
	var cell := Vector3i(world.spawn_position.floor())
	var below := world.get_block(cell + Vector3i.DOWN)
	return world.get_block(cell) == Blocks.AIR and Blocks.is_solid(below) and not Blocks.is_water(below)

func _all_water_supported(chunks: Dictionary, water: Dictionary) -> bool:
	for cell: Vector2i in water:
		for y in range(WorldConfig.WORLD_HEIGHT):
			if not Blocks.is_water(_block_at(chunks, Vector3i(cell.x, y, cell.y))):
				continue
			var below := _block_at(chunks, Vector3i(cell.x, y - 1, cell.y))
			if not Blocks.is_solid(below) and not Blocks.is_water(below):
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

func _nearest_tree_approach(world: VoxelWorld, origin: Vector3i) -> Dictionary:
	var best := 999999
	var reachable := false
	for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
		for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
			for y in range(1, 48):
				var cell := Vector3i(x, y, z)
				if world.get_block(cell) not in [
					Blocks.WOOD, Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_PALM,
				]:
					continue
				if Blocks.is_tree(world.get_block(cell + Vector3i.DOWN)):
					continue
				for dir: Vector2i in WorldGenerator.DIRS_4:
					var side := cell + Vector3i(dir.x, 0, dir.y)
					if not world.is_walkable(side):
						continue
					var distance := absi(side.x - origin.x) + absi(side.z - origin.z)
					if distance >= best:
						continue
					best = distance
					reachable = VoxelNavigation.find_path(world, origin, side).ok
	return {"distance": best if best < 999999 else -1, "ok": reachable}

## Nearest resource a player can actually work from: buried stone under the
## spawn does not count, only an exposed block with a walkable standing cell
## above or beside it.
func _nearest_block(world: VoxelWorld, origin: Vector3i, ids: Array, exposed := false) -> Dictionary:
	var best := 999999
	var best_approach := Vector3i(-1, -1, -1)
	var best_path := false
	for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
		for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
			for y in range(1, 48):
				var cell := Vector3i(x, y, z)
				if not ids.has(world.get_block(cell)):
					continue
				if exposed and world.get_block(cell + Vector3i.UP) != Blocks.AIR:
					continue
				var distance := absi(x - origin.x) + absi(z - origin.z)
				if distance >= best:
					continue
				var approach := _approach_cell(world, cell)
				if approach.x < 0:
					continue
				best = distance
				best_approach = approach
				best_path = VoxelNavigation.find_path(world, origin, approach).ok
	if best_approach.x < 0:
		return {"distance": -1, "ok": false}
	return {"distance": best, "ok": best_path}

func _approach_cell(world: VoxelWorld, cell: Vector3i) -> Vector3i:
	if world.is_walkable(cell + Vector3i.UP):
		return cell + Vector3i.UP
	for dir: Vector2i in WorldGenerator.DIRS_4:
		var side := cell + Vector3i(dir.x, 0, dir.y)
		if world.is_walkable(side):
			return side
	return Vector3i(-1, -1, -1)

func _first_tree_root(world: VoxelWorld) -> Vector3i:
	for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
		for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
			for y in range(1, 48):
				if world.get_block(Vector3i(x, y, z)) == Blocks.NATURAL_PALM:
					return Vector3i(x, y, z)
	return Vector3i(-1, -1, -1)


func _wetlands(tf: TestFramework) -> void:
	tf.begin_suite("Local freshwater wetlands")
	tf.equal(GenSettings.preset("temperate").wetlands, "occasional", "Temperate has occasional wetlands")
	tf.equal(GenSettings.preset("tropical").wetlands, "common", "Tropical has common wetlands")
	for base in ["arid", "highland"]:
		tf.equal(GenSettings.preset(base).wetlands, "off", "%s wetlands default off" % base)
	var settings := GenSettings.preset("tropical")
	settings["wetlands"] = "off"
	var dry := _generate(4242, 4, 4, settings)
	settings["wetlands"] = "common"
	var wet := _generate(4242, 4, 4, settings)
	tf.check(_count(wet.chunks, Blocks.MUD) > _count(dry.chunks, Blocks.MUD), "freshwater banks acquire wetland mud")
	tf.equal(_count(wet.chunks, Blocks.SPRING), _count(dry.chunks, Blocks.SPRING), "wetlands preserve water volumes")
	settings["water"] = "none"
	var no_water := _generate(4242, 4, 4, settings)
	settings["wetlands"] = "off"
	var disabled := _generate(4242, 4, 4, settings)
	tf.equal(_fingerprint(no_water.chunks), _fingerprint(disabled.chunks), "ocean-only worlds have no local wetlands")
	var invalid := GenSettings.normalized(settings)
	invalid["wetlands"] = "unknown"
	tf.not_equal(GenSettings.validate(invalid), "", "unknown wetland settings are rejected")
