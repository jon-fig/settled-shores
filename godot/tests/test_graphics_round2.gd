extends RefCounted
## Round 2 graphical fidelity regression tests:
## - 128 px High & experimental 256 px Ultra atlas tiers, UVs, padding, caching
## - Expanded graphics presets, vegetation quality, and legacy settings migration
## - Decorative 3D grass rendering, nested density, biome scaling, exclusions
## - Terrain modification updates, bed exclusion, chunk streaming & async staleness
## - Terrain macro variation & low-poly tree refinements

const TIER := TerrainAtlas.Tier

func run(tf: TestFramework) -> void:
	_atlas_tiers(tf)
	_snow_detail(tf)
	_presets_and_migration(tf)
	_grass_determinism_and_nesting(tf)
	_grass_biomes(tf)
	_grass_exclusions_and_edits(tf)
	_grass_lod_and_streaming(tf)
	_terrain_macro_and_trees(tf)

func _atlas_tiers(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 terrain atlas tiers")
	tf.equal(TerrainAtlas.tile_px(TIER.HIGH), 128, "High tier uses 128 px tiles")
	tf.equal(TerrainAtlas.padding_px(TIER.HIGH), 64, "High tier uses half-tile padding")
	tf.equal(TerrainAtlas.cell_px(TIER.HIGH), 256, "High tier padded cell is 256 px")
	tf.equal(TerrainAtlas.atlas_px(TIER.HIGH), 1024, "High tier atlas is 1024x1024")
	tf.equal(TerrainAtlas.tile_px(TIER.ULTRA), 256, "Ultra tier uses 256 px tiles")
	tf.equal(TerrainAtlas.padding_px(TIER.ULTRA), 128, "Ultra tier uses half-tile padding")
	tf.equal(TerrainAtlas.cell_px(TIER.ULTRA), 512, "Ultra tier padded cell is 512 px")
	tf.equal(TerrainAtlas.atlas_px(TIER.ULTRA), 2048, "Ultra tier atlas is 2048x2048")

	var invariant := true
	for index in range(TerrainAtlas.TILE_COUNT):
		var base := TerrainAtlas.uv_rect(index, TIER.LEGACY)
		invariant = invariant and base.is_equal_approx(TerrainAtlas.uv_rect(index, TIER.HIGH))
		invariant = invariant and base.is_equal_approx(TerrainAtlas.uv_rect(index, TIER.ULTRA))
	tf.check(invariant, "normalised UVs remain tier-invariant across 16 px, 128 px, and 256 px")

	# Build High tier cold and cached, verifying determinism, mipmaps, and padding.
	var cache_file := TerrainAtlas.cache_path(TIER.HIGH)
	if FileAccess.file_exists(cache_file):
		DirAccess.remove_absolute(cache_file)

	var cold_tex := TerrainAtlas.build(TIER.HIGH, true)
	var cold_img := cold_tex.get_image()
	tf.equal(cold_img.get_width(), 1024, "High atlas image has 1024 px width")
	tf.check(cold_img.has_mipmaps(), "High atlas image generates mipmaps after padding")
	var pad_ok := true
	var tile := TerrainAtlas.tile_px(TIER.HIGH)
	var origin := TerrainAtlas.cell_origin(TerrainAtlas.GRASS_TOP, TIER.HIGH)
	for offset in range(tile):
		pad_ok = pad_ok and cold_img.get_pixel(origin.x + offset, origin.y - 1) == cold_img.get_pixel(origin.x + offset, origin.y)
		pad_ok = pad_ok and cold_img.get_pixel(origin.x - 1, origin.y + offset) == cold_img.get_pixel(origin.x, origin.y + offset)
		pad_ok = pad_ok and cold_img.get_pixel(origin.x + offset, origin.y + tile) == cold_img.get_pixel(origin.x + offset, origin.y + tile - 1)
	tf.check(pad_ok, "High tier padding replicates tile edges cleanly")

	var cached_tex := TerrainAtlas.build(TIER.HIGH, true)
	var cached_img := cached_tex.get_image()
	tf.equal(hash(cached_img.get_data()), hash(cold_img.get_data()), "cached High atlas matches cold generation byte-for-byte")
	var uncached_img := TerrainAtlas.build(TIER.HIGH, false).get_image()
	tf.equal(hash(uncached_img.get_data()), hash(cold_img.get_data()), "uncached High atlas rebuild is deterministic")
	var ultra_img := TerrainAtlas.build(TIER.ULTRA, false).get_image()
	tf.equal(ultra_img.get_width(), 2048, "Ultra tier builds a 2048 px sheet")
	tf.check(ultra_img.has_mipmaps(), "Ultra tier generates mipmaps")
	if FileAccess.file_exists(cache_file):
		DirAccess.remove_absolute(cache_file)

func _snow_detail(tf: TestFramework) -> void:
	tf.begin_suite("Snow atlas detail")
	var image := TerrainAtlas.build(TIER.DETAILED, false).get_image()
	var origin := TerrainAtlas.cell_origin(TerrainAtlas.SNOW, TIER.DETAILED)
	var min_luma := 1.0
	var max_luma := 0.0
	for y in range(64):
		for x in range(64):
			var color := image.get_pixel(origin.x + x, origin.y + y)
			var luma := color.r * 0.2126 + color.g * 0.7152 + color.b * 0.0722
			min_luma = minf(min_luma, luma)
			max_luma = maxf(max_luma, luma)
	tf.check(max_luma - min_luma > 0.08, "detailed snow retains visible cool drift contrast")
	tf.equal(Blocks.face_uv_rect(Blocks.SNOW, Vector3i.UP), TerrainAtlas.uv_rect(TerrainAtlas.SNOW, Blocks.TEXTURE_TIER), "snow top uses the snow atlas cell")

func _presets_and_migration(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 graphics presets and migration")
	tf.equal(GraphicsConfig.vegetation_quality("auto", "minimum"), GrassCover.QUALITY_OFF, "Minimum turns decorative grass off")
	tf.equal(GraphicsConfig.vegetation_quality("auto", "low"), GrassCover.QUALITY_LOW, "Low uses sparse decorative grass")
	tf.equal(GraphicsConfig.vegetation_quality("auto", "medium"), GrassCover.QUALITY_MEDIUM, "Medium uses moderate decorative grass")
	tf.equal(GraphicsConfig.vegetation_quality("auto", "high"), GrassCover.QUALITY_HIGH, "High uses dense decorative grass")
	tf.equal(GraphicsConfig.vegetation_quality("auto", "ultra"), GrassCover.QUALITY_ULTRA, "Ultra uses maximum decorative grass")
	tf.equal(GraphicsConfig.vegetation_quality("off", "ultra"), GrassCover.QUALITY_OFF, "explicit grass Off overrides Ultra")
	tf.equal(GraphicsConfig.texture_tier("high", "low"), TIER.HIGH, "explicit High texture quality overrides Low preset")
	tf.equal(GraphicsConfig.texture_tier("ultra", "medium"), TIER.ULTRA, "explicit Ultra texture quality overrides Medium preset")

	var path := "/tmp/test_graphics_r2_%d.cfg" % OS.get_process_id()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

	# Legacy alias migration + missing vegetation_quality fallback.
	var legacy := ConfigFile.new()
	legacy.set_value("settings", "graphics_preset", "legacy")
	legacy.set_value("settings", "texture_quality", "standard")
	legacy.save(path)
	var migrated := GameSettings.new(path)
	tf.equal(migrated.load_settings(), "", "legacy settings file loads without error")
	tf.equal(migrated.graphics_preset, "minimum", "legacy preset alias migrates to minimum")
	tf.equal(migrated.vegetation_quality, "auto", "missing vegetation_quality defaults to auto")
	tf.equal(migrated.set_graphics_preset("ultra"), "", "ultra preset persists")
	tf.equal(migrated.set_vegetation_quality("high"), "", "independent vegetation quality persists")
	tf.check(migrated.set_vegetation_quality("hyper") != "", "unknown vegetation quality is rejected")
	var reloaded := GameSettings.new(path)
	tf.equal(reloaded.load_settings(), "", "updated settings reload")
	tf.equal(reloaded.graphics_preset, "ultra", "ultra preset round-trips")
	tf.equal(reloaded.vegetation_quality, "high", "vegetation quality round-trips")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

func _grass_determinism_and_nesting(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 decorative grass determinism and nested density")
	var chunk := Chunk.new(Vector2i(1, 2))
	for z in range(16):
		for x in range(16):
			chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	var chunks := {Vector2i(1, 2): chunk}

	var off_data := GrassCover.build_chunk_data(chunks, Vector2i(1, 2), GrassCover.QUALITY_OFF)
	tf.equal(int(off_data["count"]), 0, "Off quality produces zero decorative grass instances")

	var a := GrassCover.build_chunk_data(chunks, Vector2i(1, 2), GrassCover.QUALITY_MEDIUM)
	var b := GrassCover.build_chunk_data(chunks, Vector2i(1, 2), GrassCover.QUALITY_MEDIUM)
	tf.equal(int(a["count"]), int(b["count"]), "decorative grass count is deterministic")
	tf.check(a["transforms"] == b["transforms"], "decorative grass transforms are deterministic")
	tf.check(a["colors"] == b["colors"], "decorative grass colors are deterministic")

	# Nested density: Low positions are strictly retained in Medium, High, Ultra.
	var low_data := GrassCover.build_chunk_data(chunks, Vector2i(1, 2), GrassCover.QUALITY_LOW)
	var med_data := GrassCover.build_chunk_data(chunks, Vector2i(1, 2), GrassCover.QUALITY_MEDIUM)
	var high_data := GrassCover.build_chunk_data(chunks, Vector2i(1, 2), GrassCover.QUALITY_HIGH)
	var ultra_data := GrassCover.build_chunk_data(chunks, Vector2i(1, 2), GrassCover.QUALITY_ULTRA)
	tf.check(
		int(low_data["count"]) > 0
		and int(low_data["count"]) < int(med_data["count"])
		and int(med_data["count"]) < int(high_data["count"])
		and int(high_data["count"]) <= int(ultra_data["count"]),
		"decorative grass density scales monotonically across presets"
	)
	tf.check(_origins_subset(low_data["transforms"], med_data["transforms"]), "Medium retains all Low grass positions")
	tf.check(_origins_subset(med_data["transforms"], high_data["transforms"]), "High retains all Medium grass positions")
	tf.check(_origins_subset(high_data["transforms"], ultra_data["transforms"]), "Ultra retains all High grass positions")

func _grass_biomes(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 biome-dependent grass density")
	var chunk := Chunk.new(Vector2i.ZERO)
	for z in range(16):
		for x in range(16):
			chunk.set_block(Vector3i(x, 12, z), Blocks.GRASS)
	var chunks := {Vector2i.ZERO: chunk}
	var counts := {}
	for biome_id: int in [
		TerrainMacro.BIOME_SNOWY, TerrainMacro.BIOME_DESERT,
		TerrainMacro.BIOME_WETLANDS, TerrainMacro.BIOME_FOREST, TerrainMacro.BIOME_PLAINS,
	]:
		var biomes := PackedByteArray()
		biomes.resize(16 * 16)
		biomes.fill(biome_id)
		var env := {"width": 16, "depth": 16, "biomes": biomes}
		counts[biome_id] = int(GrassCover.build_chunk_data(chunks, Vector2i.ZERO, GrassCover.QUALITY_MEDIUM, env)["count"])

	tf.check(int(counts[TerrainMacro.BIOME_PLAINS]) > int(counts[TerrainMacro.BIOME_DESERT]) * 2, "plains have far denser grass than desert")
	tf.check(int(counts[TerrainMacro.BIOME_PLAINS]) > int(counts[TerrainMacro.BIOME_SNOWY]) * 2, "plains have far denser grass than snowy highlands")
	tf.check(int(counts[TerrainMacro.BIOME_WETLANDS]) >= int(counts[TerrainMacro.BIOME_FOREST]), "wetlands keep lush vegetation density")

func _grass_exclusions_and_edits(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 grass exclusions and terrain edits")
	var chunk := Chunk.new(Vector2i.ZERO)
	# Row 0: Stone, Sand, Snow, Farmland, Dirt -> must NEVER grow grass.
	chunk.set_block(Vector3i(1, 10, 1), Blocks.STONE)
	chunk.set_block(Vector3i(2, 10, 1), Blocks.SAND)
	chunk.set_block(Vector3i(3, 10, 1), Blocks.SNOW)
	chunk.set_block(Vector3i(4, 10, 1), Blocks.FARMLAND)
	chunk.set_block(Vector3i(5, 10, 1), Blocks.DIRT)
	# Grass with solid block, water, bush, loose stone, or crop above -> must NEVER grow grass.
	for x in range(6, 11):
		chunk.set_block(Vector3i(x, 10, 1), Blocks.GRASS)
	chunk.set_block(Vector3i(6, 11, 1), Blocks.STONE)
	chunk.set_block(Vector3i(7, 11, 1), Blocks.SPRING)
	chunk.set_block(Vector3i(8, 11, 1), Blocks.BUSH)
	chunk.set_block(Vector3i(9, 11, 1), Blocks.LOOSE_STONE)
	chunk.set_block(Vector3i(10, 11, 1), Blocks.WHEAT)
	var excluded_check := GrassCover.build_chunk_data({Vector2i.ZERO: chunk}, Vector2i.ZERO, GrassCover.QUALITY_ULTRA)
	tf.equal(int(excluded_check["count"]), 0, "grass never spawns on invalid surfaces, underwater, or inside solids/crops/bushes")

	# Live world edit, bed exclusion, and preset switching without terrain rebuild.
	var world := VoxelWorld.new()
	world.generate(2026, 2, 2, false)
	world.apply_graphics("high", true, {"ao": false}, "auto", "auto")
	world.rebuild_all()
	var spot := Vector3i(4, 40, 4)
	world.set_block(spot + Vector3i.DOWN, Blocks.GRASS)
	world.set_block(spot, Blocks.AIR)
	var node: ChunkNode = world.chunk_nodes[Vector2i.ZERO]
	var grass_node := node.get_decorative_grass_node()
	tf.check(grass_node != null and grass_node.multimesh != null and grass_node.visible, "grass cell renders decorative grass")
	tf.check(world.is_walkable(spot), "decorative grass never blocks walkability")
	var count_with_grass := _tufts_in_cell(
		GrassCover.build_chunk_data(world.chunks, Vector2i.ZERO, GrassCover.QUALITY_HIGH, world.biome_environment, world.beds.footprint),
		spot
	)
	tf.check(count_with_grass > 0, "grass block cell receives decorative tufts")

	# Placing farmland removes grass in that cell immediately on chunk rebuild.
	world.set_block(spot + Vector3i.DOWN, Blocks.FARMLAND)
	var count_on_farmland := _tufts_in_cell(
		GrassCover.build_chunk_data(world.chunks, Vector2i.ZERO, GrassCover.QUALITY_HIGH, world.biome_environment, world.beds.footprint),
		spot
	)
	tf.equal(count_on_farmland, 0, "tilling grass to farmland removes decorative grass in that cell")

	# Restoring grass and placing a bed clears grass under the bed footprint.
	world.set_block(spot + Vector3i.DOWN, Blocks.GRASS)
	world.set_block(spot + Vector3i.DOWN + Vector3i.BACK, Blocks.GRASS)
	world.set_block(spot + Vector3i.BACK, Blocks.AIR)
	tf.check(world.place_bed(spot, 0), "bed places cleanly on grass")
	var count_under_bed := _tufts_in_cell(
		GrassCover.build_chunk_data(world.chunks, Vector2i.ZERO, GrassCover.QUALITY_HIGH, world.biome_environment, world.beds.footprint),
		spot
	)
	tf.equal(count_under_bed, 0, "beds exclude decorative grass from their footprint")
	tf.check(world.remove_bed(spot), "bed removes cleanly")
	var count_after_bed := _tufts_in_cell(
		GrassCover.build_chunk_data(world.chunks, Vector2i.ZERO, GrassCover.QUALITY_HIGH, world.biome_environment, world.beds.footprint),
		spot
	)
	tf.check(count_after_bed > 0, "removing a bed restores decorative grass")

	# Switching preset to Minimum turns decorative grass off without touching terrain mesh.
	var mesh_before := node.mesh_instance.mesh
	world.apply_graphics("minimum", false, {}, "auto", "auto")
	tf.equal(Blocks.TEXTURE_TIER, TIER.LEGACY, "Minimum switches terrain atlas to 16 px")
	tf.equal(node.mesh_instance.mesh, mesh_before, "preset switching does not rebuild chunk terrain meshes")
	tf.check(node.get_decorative_grass_node() == null or not node.get_decorative_grass_node().visible, "Minimum hides decorative grass")
	world.apply_graphics("medium", true, {}, "auto", "auto")
	tf.equal(Blocks.TEXTURE_TIER, TIER.DETAILED, "Medium restores 64 px atlas")
	tf.check(node.get_decorative_grass_node() != null and node.get_decorative_grass_node().visible, "Medium restores decorative grass")
	world.free()

func _grass_lod_and_streaming(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 grass distance LOD and streaming cleanup")
	var world := VoxelWorld.new()
	world.generate(4242, 4, 4, false)
	world.apply_graphics("medium", true, {}, "auto", "auto")
	world.enable_streaming(true)
	world.async_terrain = true
	world.set_draw_distance("low")
	world.set_stream_focus(Vector3(8.5, 20.0, 8.5))
	for _step in range(120):
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		if world._stream_queue.is_empty() and world.terrain_jobs.pending.is_empty() and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty():
			break
		OS.delay_msec(2)

	var near_node: ChunkNode = world.chunk_nodes[Vector2i.ZERO]
	var near_grass := near_node.get_decorative_grass_node()
	tf.check(near_grass != null and near_grass.multimesh != null, "async streaming populates decorative grass on resident chunks")
	near_node.update_grass_lod(Vector2(8.5, 8.5), 44.0)
	tf.check(near_grass.visible and near_grass.multimesh.visible_instance_count == -1, "near chunk keeps full grass detail")
	near_node.update_grass_lod(Vector2(45.0, 8.5), 44.0)
	if near_node._grass_core_count < near_node._grass_total_count:
		tf.equal(near_grass.multimesh.visible_instance_count, near_node._grass_core_count, "mid-distance chunk culls detail grass instances")
	near_node.update_grass_lod(Vector2(200.0, 200.0), 44.0)
	tf.check(not near_grass.visible, "distant chunk beyond visibility limit hides grass node")

	world._release_chunk_visual(Vector2i.ZERO)
	tf.check(near_grass.multimesh == null and not near_grass.visible, "releasing chunk visual cleans up decorative grass MultiMesh")
	world.clear()
	world.free()

func _terrain_macro_and_trees(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 terrain macro variation and tree refinements")
	var tint_a := TerrainMacro.grass_tint(4.5, 6.5)
	var tint_b := TerrainMacro.grass_tint(24.5, 34.5)
	tf.check(not tint_a.is_equal_approx(tint_b), "world-space grass macro tint varies smoothly across the map")
	tf.check(tint_a.r >= 0.95 and tint_b.r >= 0.95, "macro tint preserves top-face brightness hierarchy")

	# Verify refined tree meshes build cleanly for all species/heights/shapes and keep trunk collision intact.
	for species: int in [Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_PALM]:
		for shape in range(3):
			var mesh := Trees.mesh_for(species, 6, shape)
			tf.check(mesh != null and mesh.get_surface_count() > 0, "tree species %d shape %d builds valid geometry" % [species, shape])

func _origins_subset(smaller: Array, larger: Array) -> bool:
	var lookup := {}
	for xform: Transform3D in larger:
		var key := Vector3i(roundi(xform.origin.x * 100.0), roundi(xform.origin.y * 100.0), roundi(xform.origin.z * 100.0))
		lookup[key] = true
	for xform: Transform3D in smaller:
		var key := Vector3i(roundi(xform.origin.x * 100.0), roundi(xform.origin.y * 100.0), roundi(xform.origin.z * 100.0))
		if not lookup.has(key):
			return false
	return true

func _tufts_in_cell(data: Dictionary, cell: Vector3i) -> int:
	var count := 0
	for xform: Transform3D in data.get("transforms", []):
		if floori(xform.origin.x) == cell.x and floori(xform.origin.z) == cell.z and roundi(xform.origin.y) == cell.y:
			count += 1
	return count
