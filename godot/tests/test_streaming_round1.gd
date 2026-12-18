extends RefCounted
## Round 1 streaming regressions: worker-built water during chunk activation,
## request coalescing, release/reveal bookkeeping, the shared tree marker pass,
## and collision-only chunks that never construct visual geometry.
##
## Every world here is generated headless and never enters the scene tree.

const GenSettings = preload("res://scripts/world/generation_settings.gd")

const SOLID_ROOT_IDS := [
	Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_PALM,
	Blocks.NATURAL_BIRCH, Blocks.NATURAL_WILLOW, Blocks.NATURAL_DEAD_TREE, Blocks.NATURAL_CACTUS,
]
const TREE_IDS := SOLID_ROOT_IDS + [Blocks.NATURAL_REED, Blocks.NATURAL_FERN]
const TREE_MARKER_IDS := SOLID_ROOT_IDS + [Blocks.NATURAL_TRUNK]

func run(tf: TestFramework) -> void:
	_streamed_water_is_worker_built(tf)
	_water_requests_deduplicate(tf)
	_release_discards_pending_water(tf)
	_reveal_restores_water_surface(tf)
	_tree_scan_matches_voxel_data(tf)
	_tree_harvest_survives_residency(tf)
	_collision_only_builds_only_collision(tf)
	_collision_only_becomes_visible(tf)
	_determinism_unchanged(tf)

# --- helpers ---------------------------------------------------------------

func _world(seed_value := 4242, chunks := 8) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	world.generate(seed_value, chunks, chunks, false)
	world.defer_runtime_rebuilds = true
	world.defer_water_rebuilds = true
	world.enable_streaming(true)
	world.set_draw_distance("low")
	world.set_stream_focus(world.spawn_position)
	world.begin_preparation(0)
	while world.is_preparing():
		world.step_preparation(1000000.0)
	return world

func _drain_streaming(world: VoxelWorld) -> void:
	for _step in range(400):
		if world.step_streaming(1000000.0) == 0:
			break
	world.finish_water_rebuilds()

func _teleport(world: VoxelWorld, chunk_pos: Vector2i) -> void:
	var origin := WorldConfig.chunk_origin(chunk_pos)
	world.set_stream_focus(Vector3(origin.x + 8.5, 20.0, origin.z + 8.5))

func _water_chunk(world: VoxelWorld) -> Vector2i:
	for pos: Vector2i in world.chunk_nodes.keys():
		var chunk: Chunk = world.chunks.get(pos)
		if chunk != null and chunk.has_water():
			return pos
	return Vector2i(-1, -1)

func _triangle_count(mesh: ArrayMesh) -> int:
	if mesh == null or mesh.get_surface_count() == 0:
		return 0
	var arrays: Array = mesh.surface_get_arrays(0)
	return (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3

func _count_ids(chunk: Chunk, ids: Array) -> int:
	var total := 0
	for id: int in ids:
		total += chunk.blocks.count(id)
	return total

func _tree_visual_instances(multimeshes: Dictionary) -> int:
	var total := 0
	for multimesh: MultiMesh in multimeshes.values():
		total += multimesh.instance_count
	return total

func _collision_boxes(faces: PackedVector3Array) -> int:
	return faces.size() / 36

# --- streamed water --------------------------------------------------------

func _streamed_water_is_worker_built(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 streamed water is worker built")
	var world := _world()
	world.profiler.set_enabled(true)
	world.profiler.reset()
	# A focus jump to a fresh region activates chunks synchronously inside
	# step_streaming; the water surfaces must be queued, not built inline.
	_teleport(world, Vector2i(7, 7))
	world.step_streaming(1000000.0)
	var counters: Dictionary = world.profiler.summary()["counters"]
	tf.equal(int(counters.get("synchronous_water_builds", 0)), 0,
		"streamed chunk activation does not build a water surface on the main thread")
	tf.check(int(counters.get("stream_water_requests", 0)) > 0,
		"streamed chunk activation requests worker water surfaces")
	tf.check(world.pending_water_rebuilds() > 0, "the requested surfaces are queued")
	var pending_before := world.pending_water_rebuilds()
	world.step_water_rebuilds(1000000.0)
	tf.check(int(world.profiler.summary()["counters"].get("async_water_requests", 0)) > 0,
		"queued surfaces are handed to WorkerThreadPool")
	tf.check(world.pending_water_rebuilds() <= pending_before,
		"pending water work stays bounded while jobs run")
	world.finish_water_rebuilds()
	tf.equal(world.pending_water_rebuilds(), 0, "the water queue drains")
	var pos := Vector2i(7, 7)
	tf.check(world.is_chunk_resident(pos), "the focus chunk is resident")
	var expected := WaterMesh.build(world.get_chunks(), pos,
		WorldGenerator.is_natural_version(world.generation_version))
	var applied: ArrayMesh = world.chunk_nodes[pos].water_instance.mesh
	tf.equal(_triangle_count(applied), _triangle_count(expected),
		"the worker-built surface matches the current voxels")
	tf.check(int(world.profiler.summary()["counters"].get("synchronous_water_builds", 0)) == 0,
		"no synchronous water build happened during the whole streaming step")
	world.free()

func _water_requests_deduplicate(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 water request deduplication")
	var world := _world()
	_drain_streaming(world)
	var duplicates_before := world.water_duplicate_requests
	var pos := Vector2i(-1, -1)
	for candidate: Vector2i in world.chunk_nodes.keys():
		var chunk: Chunk = world.chunks.get(candidate)
		if chunk != null and chunk.has_water() and world.is_chunk_resident(candidate):
			pos = candidate
			break
	tf.check(pos.x >= 0, "a resident chunk has water")
	world.queue_water_rebuild(pos)
	world.queue_water_rebuild(pos)
	world.queue_water_rebuild(pos)
	tf.equal(world.pending_water_rebuilds(), 1, "repeated requests coalesce into one rebuild")
	tf.check(world.water_duplicate_requests >= duplicates_before + 2,
		"duplicate requests are counted")
	world.finish_water_rebuilds()
	tf.check(world.water_duplicate_requests >= duplicates_before + 2,
		"dispatching does not create extra requests")
	world.free()

func _release_discards_pending_water(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 release while a water job is pending")
	var world := _world()
	_teleport(world, Vector2i(7, 7))
	_drain_streaming(world)
	var pos := Vector2i(7, 7)
	tf.check(world.is_chunk_resident(pos), "the water chunk starts resident")
	# An edit makes the next build genuinely necessary, then it is dispatched.
	# The chunk is released before the result is polled: a late result must not
	# restore a hidden surface.
	var origin := WorldConfig.chunk_origin(pos)
	world.set_block(Vector3i(origin.x + 1, 40, origin.z + 1), Blocks.SPRING)
	tf.check(world.pending_water_rebuilds() > 0, "the edit queues a water rebuild")
	world.step_water_rebuilds(0.0)
	var discarded_before := world.water_results_discarded
	_teleport(world, Vector2i(0, 0))
	world.step_streaming(1000000.0)
	tf.check(not world.is_chunk_resident(pos), "the teleport releases the old region")
	tf.check(not world._water_applied_revision.has(pos),
		"the released chunk no longer claims an applied water revision")
	world.finish_water_rebuilds()
	tf.equal(world.chunk_nodes[pos].water_instance.mesh, null,
		"a late worker result does not give a released chunk a water surface")
	tf.check(world.water_results_discarded > discarded_before,
		"the discarded result is counted")
	tf.check(not world._water_applied_revision.has(pos),
		"the discarded result does not mark the revision applied")
	world.free()

func _reveal_restores_water_surface(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 water surface is restored when revisiting")
	var world := _world()
	var pos := Vector2i(7, 7)
	_teleport(world, pos)
	_drain_streaming(world)
	tf.check(world.chunk_nodes[pos].water_instance.mesh != null, "the first visit renders water")
	_teleport(world, Vector2i(0, 0))
	world.step_streaming(1000000.0)
	world.finish_water_rebuilds()
	tf.equal(world.chunk_nodes[pos].water_instance.mesh, null, "the surface is released")
	_teleport(world, pos)
	_drain_streaming(world)
	var expected := WaterMesh.build(world.get_chunks(), pos,
		WorldGenerator.is_natural_version(world.generation_version))
	var applied: ArrayMesh = world.chunk_nodes[pos].water_instance.mesh
	tf.check(applied != null, "the revisit rebuilds the water surface")
	tf.equal(_triangle_count(applied), _triangle_count(expected),
		"the restored surface matches the current voxels")
	world.free()

# --- trees -----------------------------------------------------------------

func _tree_scan_matches_voxel_data(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 shared tree marker scan")
	var world := _world(4242, 6)
	var checked := 0
	for pos: Vector2i in world.chunks.keys():
		var chunk: Chunk = world.chunks[pos]
		var markers := Trees.scan(world.chunks, pos)
		var marker_cells := _count_ids(chunk, TREE_MARKER_IDS)
		var roots := _count_ids(chunk, TREE_IDS)
		tf.equal(markers.collision_cells.size(), marker_cells,
			"chunk %s discovers one collision cell per tree marker" % pos)
		var multimeshes := Trees.build_chunk_from(markers)
		tf.equal(_tree_visual_instances(multimeshes), roots,
			"chunk %s discovers one visual per tree root" % pos)
		var faces := Trees.collision_faces_from(markers)
		tf.equal(_collision_boxes(faces), marker_cells,
			"chunk %s emits one trunk box per tree marker" % pos)
		tf.equal(Trees.collision_faces(world.chunks, pos).size(), faces.size(),
			"chunk %s keeps the single-pass collision identical" % pos)
		checked += 1
	tf.check(checked > 0, "the world has chunks to verify")
	world.free()

func _tree_harvest_survives_residency(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 harvesting before and after residency")
	var world := _world()
	var pos := Vector2i(-1, -1)
	for chunk_pos: Vector2i in world.chunks.keys():
		if _count_ids(world.chunks[chunk_pos], SOLID_ROOT_IDS) > 0:
			pos = chunk_pos
			break
	tf.check(pos.x >= 0, "the world has a natural tree")
	if pos.x < 0:
		world.free()
		return
	var root := Vector3i(-1, -1, -1)
	for y in range(WorldConfig.WORLD_HEIGHT):
		for z in range(WorldConfig.CHUNK_SIZE):
			for x in range(WorldConfig.CHUNK_SIZE):
				var cell := WorldConfig.chunk_origin(pos) + Vector3i(x, y, z)
				if world.get_block(cell) in SOLID_ROOT_IDS:
					root = cell
					break
			if root.x >= 0:
				break
		if root.x >= 0:
			break
	tf.check(root.x >= 0, "the root cell is found")
	var before := _count_ids(world.chunks[pos], TREE_MARKER_IDS)
	tf.check(world.fell_tree(root), "the tree fells through the shared action path")
	tf.equal(_count_ids(world.chunks[pos], TREE_MARKER_IDS) < before, true,
		"felling removes its tree markers")
	# Force the chunk to be rebuilt through the residency path.
	_teleport(world, pos)
	_drain_streaming(world)
	var markers := Trees.scan(world.chunks, pos)
	var root_center := Vector3(root) + Vector3(0.5, 0.5, 0.5)
	var still_collidable := false
	for center: Vector3 in markers.collision_cells:
		if center.is_equal_approx(root_center):
			still_collidable = true
	tf.check(not still_collidable, "the felled trunk has no collision box after re-streaming")
	tf.equal(world.get_block(root), Blocks.AIR, "the harvest stays authoritative")
	world.free()

# --- collision-only --------------------------------------------------------

func _collision_only_builds_only_collision(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 collision-only chunks avoid visual work")
	var world := _world()
	world.profiler.set_enabled(true)
	# The player stays at the far corner so the villager ring is the only
	# reason the chunk in between holds collision.
	_teleport(world, Vector2i(0, 0))
	_drain_streaming(world)
	var villager := Vector3(7 * WorldConfig.CHUNK_SIZE + 8.5, 20.0, 7 * WorldConfig.CHUNK_SIZE + 8.5)
	world.set_stream_focus(Vector3(8.5, 20.0, 8.5), [villager])
	world.step_streaming(1000000.0)
	var far := Vector2i(6, 6)
	tf.check(world._collision_held.has(far), "the villager ring holds collision far away")
	tf.check(not world.is_chunk_resident(far), "the collision-only chunk is not rendered")
	var node: ChunkNode = world.chunk_nodes[far]
	tf.check(node.has_collision(), "the collision-only chunk has terrain collision")
	tf.check(node.tree_collision.shape != null, "the collision-only chunk has tree collision")
	tf.equal(node.mesh_instance.mesh, null, "no terrain render mesh is retained")
	tf.equal(node.water_instance.mesh, null, "no water surface is retained")
	tf.equal(node._tree_nodes.size(), 0, "no tree MultiMesh is created")
	tf.equal(node._vegetation_nodes.size(), 0, "no vegetation MultiMesh is created")
	tf.check(int(world.profiler.summary()["counters"].get("collision_chunk_builds", 0)) > 0,
		"collision-only builds are counted")
	world.free()

func _collision_only_becomes_visible(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 collision-only chunk becomes visible")
	var world := _world()
	var pos := Vector2i(6, 6)
	_teleport(world, Vector2i(0, 0))
	_drain_streaming(world)
	var villager := Vector3(7 * WorldConfig.CHUNK_SIZE + 8.5, 20.0, 7 * WorldConfig.CHUNK_SIZE + 8.5)
	world.set_stream_focus(Vector3(8.5, 20.0, 8.5), [villager])
	world.step_streaming(1000000.0)
	tf.check(world._collision_held.has(pos) and not world.is_chunk_resident(pos),
		"the chunk starts collision-only")
	# Bring the player next to the villager so the chunk becomes visual.
	_teleport(world, Vector2i(7, 7))
	_drain_streaming(world)
	tf.check(world.is_chunk_resident(pos), "the chunk becomes resident")
	var node: ChunkNode = world.chunk_nodes[pos]
	tf.check(node.mesh_instance.mesh != null, "the terrain render mesh exists")
	tf.check(node.has_collision(), "terrain collision is preserved")
	tf.check(node.tree_collision.shape != null, "tree collision is preserved")
	tf.check(node._tree_nodes.size() > 0, "tree visuals are created on reveal")
	tf.check(node.visible, "the chunk is visible")
	world.free()

# --- generation ------------------------------------------------------------

func _determinism_unchanged(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 deterministic generation unchanged")
	var first := _world()
	var second := _world()
	tf.equal(_fingerprint(second.chunks), _fingerprint(first.chunks),
		"the shared tree scan does not touch generated voxels")
	tf.equal(second.spawn_position, first.spawn_position, "spawn is unchanged")
	first.free()
	second.free()

func _fingerprint(chunks: Dictionary) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	var keys: Array = chunks.keys()
	keys.sort()
	for key: Vector2i in keys:
		context.update((chunks[key] as Chunk).blocks)
	return context.finish().hex_encode()
