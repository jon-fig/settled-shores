extends RefCounted
## Water-only rebuild queue: coalescing, worker snapshots, stale results and
## world replacement. These are headless checks of scheduling and geometry; they
## do not measure rendered frames.

func run(tf: TestFramework) -> void:
	_queue_and_dedup(tf)
	_stale_result_is_rebuilt(tf)
	_world_switch_drops_pending_work(tf)
	_sustained_edits_keep_backlog_bounded(tf)

func _world() -> VoxelWorld:
	var world := VoxelWorld.new()
	world.generate(4242, 2, 2)
	world.defer_water_rebuilds = true
	world.defer_runtime_rebuilds = true
	return world

func _triangle_count(mesh: ArrayMesh) -> int:
	if mesh == null or mesh.get_surface_count() == 0:
		return 0
	var arrays: Array = mesh.surface_get_arrays(0)
	return (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3

func _queue_and_dedup(tf: TestFramework) -> void:
	tf.begin_suite("Water rebuild queue: coalescing")
	var world := _world()
	var cell := Vector3i(8, 40, 8)
	world.set_block(cell - Vector3i.UP, Blocks.STONE)
	world.finish_runtime_rebuilds()
	tf.check(world.set_block(cell, Blocks.SPRING), "a pour writes the authoritative voxel immediately")
	tf.equal(world.pending_water_rebuilds(), 1, "one pour queues one water rebuild")
	tf.equal(world.pending_runtime_rebuilds(), 0, "a water-only edit does not queue terrain rebuilds")
	world.set_block(cell, Blocks.AIR)
	world.set_block(cell, Blocks.SPRING)
	tf.equal(world.pending_water_rebuilds(), 1, "repeated edits to one chunk coalesce")
	world.step_water_rebuilds(0.0)
	world.finish_water_rebuilds()
	tf.equal(world.pending_water_rebuilds(), 0, "the queue drains")
	tf.equal(world.water_stale_results, 0, "an uncontended build is applied, not discarded")
	var expected := WaterMesh.build(world.get_chunks(), Vector2i.ZERO)
	var applied: ArrayMesh = world.chunk_nodes[Vector2i.ZERO].water_instance.mesh
	tf.equal(_triangle_count(applied), _triangle_count(expected), "the applied surface matches current voxels")

	# A corner edit must include the diagonal neighbour's shared corner.
	var corner := Vector3i(15, 40, 15)
	world.set_block(corner - Vector3i.UP, Blocks.STONE)
	world.set_block(corner, Blocks.SPRING)
	tf.equal(world.pending_water_rebuilds(), 4, "a chunk-corner pour queues the centre, two sides and the diagonal")
	world.finish_water_rebuilds()
	world.free()

func _stale_result_is_rebuilt(tf: TestFramework) -> void:
	tf.begin_suite("Water rebuild queue: stale worker result")
	var world := _world()
	world.profiler.set_enabled(true)
	var cell := Vector3i(8, 40, 8)
	world.set_block(cell - Vector3i.UP, Blocks.STONE)
	world.set_block(cell, Blocks.SPRING)
	world.step_water_rebuilds(1000000000.0)
	tf.check(world.pending_water_rebuilds() > 0, "the snapshot is handed to a worker")
	# A second edit lands while the first build is in flight; water remains so
	# a fresh build must actually be applied, not just a null mesh assigned.
	world.set_block(cell, Blocks.FLOW_FIRST + 4 - 1)
	var stale_before := world.water_stale_results
	world.finish_water_rebuilds()
	tf.check(world.water_stale_results > stale_before, "the result built from stale bytes is discarded")
	tf.equal(world.pending_water_rebuilds(), 0, "a fresh build replaces the stale one")
	var expected := WaterMesh.build(world.get_chunks(), Vector2i.ZERO)
	var applied: ArrayMesh = world.chunk_nodes[Vector2i.ZERO].water_instance.mesh
	tf.equal(_triangle_count(applied), _triangle_count(expected), "only geometry matching current voxels is applied")
	var stats: Dictionary = world.profiler.summary()
	tf.check(stats["sections"].has("water_mesh") and stats["sections"].has("water_mesh_build"),
		"the profiler records both worker construction and main-thread application")
	world.free()

func _world_switch_drops_pending_work(tf: TestFramework) -> void:
	tf.begin_suite("Water rebuild queue: world replacement")
	var world := _world()
	var cell := Vector3i(8, 40, 8)
	world.set_block(cell - Vector3i.UP, Blocks.STONE)
	world.set_block(cell, Blocks.SPRING)
	world.step_water_rebuilds(0.0)
	var generation := world.water_generation
	world.generate(99, 2, 2)
	tf.check(world.water_generation > generation, "loading a new world invalidates in-flight builds")
	tf.equal(world.pending_water_rebuilds(), 0, "pending water work is cancelled on load")
	var expected := WaterMesh.build(world.get_chunks(), Vector2i.ZERO)
	var applied: ArrayMesh = world.chunk_nodes[Vector2i.ZERO].water_instance.mesh
	tf.equal(_triangle_count(applied), _triangle_count(expected), "the new world keeps its own water surface")
	world.free()

func _sustained_edits_keep_backlog_bounded(tf: TestFramework) -> void:
	tf.begin_suite("Water rebuild queue: sustained edits")
	var world := _world()
	var cells := [Vector3i(4, 40, 4), Vector3i(20, 40, 4), Vector3i(4, 40, 20), Vector3i(20, 40, 20)]
	for cell: Vector3i in cells:
		world.set_block(cell - Vector3i.UP, Blocks.STONE)
	world.finish_runtime_rebuilds()
	for iteration in range(30):
		for cell: Vector3i in cells:
			world.set_block(cell, Blocks.SPRING if iteration % 2 == 0 else Blocks.FLOW_FIRST)
		# Interleave dispatch and new edits so some snapshots go stale.
		world.step_water_rebuilds(0.0)
		tf.check(world.pending_water_rebuilds() <= cells.size(),
			"repeated edits coalesce instead of growing an unbounded queue")
	world.finish_water_rebuilds()
	tf.equal(world.pending_water_rebuilds(), 0, "continuous edits eventually settle")
	tf.check(world.water_stale_results <= cells.size() * 30,
		"stale results stay bounded by the number of edits (%d)" % world.water_stale_results)
	world.free()
