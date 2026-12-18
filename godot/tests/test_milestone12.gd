extends RefCounted
## Milestone 1.2: edit timings, rebuild skipping, configurable world sizes,
## vegetation generation/removal and save compatibility.

const BODY_SIZE := Vector3(0.7, 1.7, 0.7)

func run(tf: TestFramework) -> void:
	_profiler_tests(tf)
	_rebuild_skipping_tests(tf)
	_world_size_tests(tf)
	_vegetation_tests(tf)
	_tree_variation_tests(tf)

func _profiler_tests(tf: TestFramework) -> void:
	tf.begin_suite("Edit profiling")
	var profiler := EditProfiler.new()
	tf.check(profiler.report().contains("No block edits"), "empty profiler reports no edits")

	profiler.record(10_000, 6_000, 3_000, 1)
	profiler.record(20_000, 10_000, 8_000, 2)
	var stats := profiler.get_stats()
	tf.equal(int(stats["count"]), 2, "profiler counts samples")
	tf.check(absf(float(stats["average_ms"]) - 15.0) < 0.01, "profiler averages total time")
	tf.check(absf(float(stats["worst_ms"]) - 20.0) < 0.01, "profiler tracks worst case")
	tf.check(absf(float(stats["mesh_ms"]) - 8.0) < 0.01, "profiler averages mesh time")
	tf.check(absf(float(stats["collision_ms"]) - 5.5) < 0.01, "profiler averages collision time")
	tf.check(absf(float(stats["chunks"]) - 1.5) < 0.01, "profiler averages chunk count")
	tf.check(profiler.report().contains("Average"), "report shows averages")

	profiler.clear()
	tf.check(profiler.get_stats()["count"] == 0, "profiler can be cleared")

	var world := VoxelWorld.new()
	world.generate(4242, 2, 2)
	world.set_block(Vector3i(6, 40, 6), Blocks.STONE)
	var edit_stats := world.edit_profiler.get_stats()
	tf.check(int(edit_stats["count"]) >= 1, "real edits are recorded")
	tf.check(float(edit_stats["last_ms"]) > 0.0, "recorded edits take measurable time")
	tf.check(int(edit_stats["last_chunks"]) >= 1, "recorded edits report chunk count")
	world.free()

func _rebuild_skipping_tests(tf: TestFramework) -> void:
	tf.begin_suite("Selective chunk rebuilds")
	var world := VoxelWorld.new()
	world.generate(777, 2, 2)
	var rebuilds: Array = []
	world.chunk_rebuilt.connect(func(chunk_pos: Vector2i) -> void: rebuilds.append(chunk_pos))

	var border := Vector3i(15, 40, 5)
	tf.check(world.set_block(border, Blocks.PLANKS), "border block placed")
	tf.check(rebuilds.has(Vector2i(0, 0)), "edited chunk rebuilds")
	tf.check(rebuilds.has(Vector2i(1, 0)), "opacity change on a border rebuilds the neighbour")

	rebuilds.clear()
	tf.check(world.set_block(border, Blocks.COBBLESTONE), "border block replaced")
	tf.check(rebuilds.has(Vector2i(0, 0)), "edited chunk rebuilds for a colour change")
	tf.check(not rebuilds.has(Vector2i(1, 0)), "colour-only border edit skips the neighbour")
	world.free()

	var chunk := Chunk.new(Vector2i.ZERO)
	chunk.set_block(Vector3i(1, 50, 1), Blocks.STONE)
	tf.equal(chunk.get_max_non_air_y(), 50, "chunk tracks its highest block")
	chunk.set_block(Vector3i(1, 50, 1), Blocks.AIR)
	tf.equal(chunk.get_max_non_air_y(), -1, "highest block drops when the top is removed")

func _world_size_tests(tf: TestFramework) -> void:
	tf.begin_suite("World size presets")
	tf.check(WorldConfig.preset_chunks("small") == Vector2i(4, 4), "small preset is 4x4 chunks")
	tf.check(WorldConfig.preset_chunks("medium") == Vector2i(8, 8), "medium preset is 8x8 chunks")
	tf.check(WorldConfig.preset_chunks("large") == Vector2i(16, 16), "large preset is 16x16 chunks")
	tf.check(WorldConfig.preset_chunks("huge") == Vector2i(32, 32), "huge preset is 32x32 chunks")
	tf.check(
		WorldConfig.preset_chunks("nonsense") == WorldConfig.preset_chunks(WorldConfig.DEFAULT_PRESET),
		"unknown preset falls back to the default"
	)
	tf.equal(WorldConfig.preset_key_for(8, 8), "medium", "preset key is derived from dimensions")
	tf.equal(WorldConfig.preset_key_for(6, 6), "custom", "a superseded 6x6 grid loads as a custom size")

	var generated := {}
	# Playable presets are generated here. Huge is mapping-checked above but not
	# generated in the regression suite: its data pass is quadratic and belongs
	# in the dedicated benchmark, not in every test run.
	for key: String in ["small", "medium", "large"]:
		var dims := WorldConfig.preset_chunks(key)
		var world := VoxelWorld.new()
		var started := Time.get_ticks_msec()
		world.generate(2026, dims.x, dims.y)
		var elapsed := Time.get_ticks_msec() - started
		print("  [preset] %s %dx%d chunks generated in %d ms" % [key, dims.x, dims.y, elapsed])
		tf.equal(world.chunks.size(), dims.x * dims.y, "%s preset generates every chunk" % key)
		tf.check(world.chunks_x == dims.x and world.chunks_z == dims.y, "%s dimensions are stored" % key)
		tf.check(
			PlayerSafety.is_safe_standing_position(world, world.spawn_position, BODY_SIZE),
			"%s spawn is safe" % key
		)
		tf.check(world.is_inside(Vector3i(dims.x * WorldConfig.CHUNK_SIZE - 1, 20, 4)), "%s bounds accepted" % key)
		tf.check(
			not world.is_inside(Vector3i(dims.x * WorldConfig.CHUNK_SIZE, 20, 4)),
			"%s bounds rejected past the edge" % key
		)
		generated[key] = world

	var regenerated := _regenerate(2026, 8, 8)
	tf.check(_identical(generated["medium"], regenerated), "terrain is deterministic per size")
	regenerated.free()
	tf.check(not _identical(generated["medium"], generated["large"]), "different sizes produce different worlds")

	var path := "user://test_size_save.json"
	_cleanup([path, path + ".bak", path + ".tmp"])
	var medium: VoxelWorld = generated["medium"]
	medium.set_block(Vector3i(70, 40, 70), Blocks.COBBLESTONE)
	var payload := medium.to_save_data(medium.spawn_position, Vector2.ZERO)
	tf.equal(int(payload["chunks_x"]), 8, "save metadata stores the world width")
	tf.equal(int(payload["chunks_z"]), 8, "save metadata stores the world depth")
	tf.equal(SaveManager.write_payload(payload, path), "", "sized world saves")

	var restored := VoxelWorld.new()
	var apply_error: String = restored.apply_save_data(SaveManager.load_file(path)["data"])
	tf.equal(apply_error, "", "sized save loads")
	tf.check(restored.chunks_x == 8 and restored.chunks_z == 8, "loaded world keeps its size")
	tf.equal(restored.chunks.size(), 64, "loaded world has every chunk")
	tf.equal(restored.get_block(Vector3i(70, 40, 70)), Blocks.COBBLESTONE, "edits in a sized world are restored")
	tf.check(
		PlayerSafety.is_safe_standing_position(restored, restored.spawn_position, BODY_SIZE),
		"loaded spawn is safe"
	)
	restored.free()
	_cleanup([path, path + ".bak", path + ".tmp"])

	for world: VoxelWorld in generated.values():
		world.free()

func _vegetation_tests(tf: TestFramework) -> void:
	tf.begin_suite("Vegetation")
	tf.check(Blocks.is_decoration(Blocks.TALL_GRASS), "tall grass is a decoration")
	tf.check(not Blocks.is_solid(Blocks.TALL_GRASS), "decorations are not solid")
	tf.check(not Blocks.is_opaque(Blocks.TALL_GRASS), "decorations are not opaque")
	tf.check(Blocks.is_passable(Blocks.TALL_GRASS), "decorations are walk-through")

	var chunks := {}
	var chunk := Chunk.new(Vector2i.ZERO)
	chunk.set_block(Vector3i(2, 10, 2), Blocks.TALL_GRASS)
	chunks[Vector2i.ZERO] = chunk
	tf.check(ChunkMesher.build_chunk_mesh(chunks, Vector2i.ZERO) == null, "decorations create no cube geometry")
	tf.equal(
		ChunkMesher.build_chunk_geometry(chunks, Vector2i.ZERO)["face_count"], 0,
		"decorations add no collision faces"
	)

	var batches := Vegetation.build_chunk_vegetation(chunks, Vector2i.ZERO)
	tf.equal(batches.size(), 1, "a decoration produces one instanced batch")
	if batches.has(Blocks.TALL_GRASS):
		tf.equal(batches[Blocks.TALL_GRASS].instance_count, 1, "the batch has one instance")

	var world := VoxelWorld.new()
	world.generate(2026, 2, 2)
	tf.check(_count_decorations(world) > 0, "generated terrain contains decorations")

	var spot := Vector3i(4, 40, 4)
	world.set_block(spot + Vector3i.DOWN, Blocks.GRASS)
	world.set_block(spot, Blocks.TALL_GRASS)
	var node: ChunkNode = world.chunk_nodes[Vector2i(0, 0)]
	var veg_node: MultiMeshInstance3D = node.get_vegetation_node(Blocks.TALL_GRASS)
	tf.check(veg_node != null and veg_node.multimesh != null, "placed decoration becomes instanced vegetation")
	if veg_node != null:
		tf.check(veg_node.visible, "vegetation node is visible")
		tf.check(veg_node.multimesh.instance_count >= 1, "vegetation batch holds the plant")

	var batch_before := Vegetation.build_chunk_vegetation(world.chunks, Vector2i(0, 0))
	var count_before := 0
	if batch_before.has(Blocks.TALL_GRASS):
		count_before = batch_before[Blocks.TALL_GRASS].instance_count

	tf.check(world.is_walkable(spot), "decorated cells are walkable")
	tf.check(world.set_block(spot + Vector3i.DOWN, Blocks.AIR), "support block removed")
	tf.equal(world.get_block(spot), Blocks.AIR, "removing support removes the plant")

	var batch_after := Vegetation.build_chunk_vegetation(world.chunks, Vector2i(0, 0))
	var count_after := 0
	if batch_after.has(Blocks.TALL_GRASS):
		count_after = batch_after[Blocks.TALL_GRASS].instance_count
	tf.equal(count_after, count_before - 1, "removed plant leaves the vegetation batch")
	tf.check(
		veg_node == null or veg_node.multimesh == null or veg_node.multimesh.instance_count == count_after,
		"chunk vegetation matches the world data"
	)

	# Decorations inside a saved chunk round-trip.
	var save_chunk := Vector3i(6, 41, 6)
	world.set_block(save_chunk + Vector3i.DOWN, Blocks.GRASS)
	world.set_block(save_chunk, Blocks.FLOWER_RED)
	var world_payload := world.to_save_data(Vector3.ONE, Vector2.ZERO)
	var loaded_world := VoxelWorld.new()
	tf.equal(loaded_world.apply_save_data(world_payload), "", "vegetation world loads")
	tf.equal(loaded_world.get_block(save_chunk), Blocks.FLOWER_RED, "decorations are saved and restored")
	loaded_world.free()
	world.free()

func _tree_variation_tests(tf: TestFramework) -> void:
	tf.begin_suite("Tree variations")
	var leaf_counts := {}
	var top_heights := {}
	for variant: int in [WorldGenerator.TREE_OAK, WorldGenerator.TREE_TALL, WorldGenerator.TREE_BUSHY]:
		var chunk := Chunk.new(Vector2i.ZERO)
		var chunks := {Vector2i.ZERO: chunk}
		WorldGenerator._place_tree(chunks, 8, 10, 8, 5, variant)
		leaf_counts[variant] = _count_block(chunk, Blocks.LEAVES)
		top_heights[variant] = chunk.get_max_non_air_y()

	tf.check(int(leaf_counts[WorldGenerator.TREE_TALL]) != int(leaf_counts[WorldGenerator.TREE_OAK]), "tall trees differ from oak trees")
	tf.check(int(leaf_counts[WorldGenerator.TREE_BUSHY]) != int(leaf_counts[WorldGenerator.TREE_OAK]), "bushy trees differ from oak trees")
	tf.check(int(leaf_counts[WorldGenerator.TREE_OAK]) > 0, "oak trees grow leaves")

	# Same seed and size must generate byte-identical vegetation.
	var first := VoxelWorld.new()
	var second := VoxelWorld.new()
	first.generate(31337, 4, 4)
	second.generate(31337, 4, 4)
	tf.check(_identical(first, second), "vegetation generation is deterministic")
	first.free()
	second.free()

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _regenerate(world_seed: int, chunks_x: int, chunks_z: int) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.generate(world_seed, chunks_x, chunks_z)
	return world

func _identical(a: VoxelWorld, b: VoxelWorld) -> bool:
	if a == null or b == null or a.chunks.size() != b.chunks.size():
		return false
	for chunk_pos: Vector2i in a.chunks.keys():
		var chunk_a: Chunk = a.chunks[chunk_pos]
		var chunk_b: Chunk = b.chunks.get(chunk_pos)
		if chunk_a == null or chunk_b == null or chunk_a.blocks != chunk_b.blocks:
			return false
	return true

func _count_decorations(world: VoxelWorld) -> int:
	var count := 0
	for chunk: Chunk in world.chunks.values():
		for value: int in chunk.blocks:
			if Blocks.is_decoration(value):
				count += 1
	return count

func _count_block(chunk: Chunk, block_id: int) -> int:
	var count := 0
	for value: int in chunk.blocks:
		if value == block_id:
			count += 1
	return count

func _cleanup(paths: Array) -> void:
	for path: String in paths:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
