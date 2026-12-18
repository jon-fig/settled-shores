extends RefCounted
## Early Round 2 worker contract: copied voxels, equivalent AO and no worker mesh.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 terrain worker snapshot")
	var center := Chunk.new(Vector2i.ZERO)
	var east := Chunk.new(Vector2i.RIGHT)
	var diagonal := Chunk.new(Vector2i.ONE)
	center.set_block(Vector3i(15, 1, 8), Blocks.STONE)
	center.set_block(Vector3i(15, 2, 8), Blocks.STONE)
	east.set_block(Vector3i(0, 1, 8), Blocks.STONE)
	center.set_block(Vector3i(15, 1, 15), Blocks.STONE)
	diagonal.set_block(Vector3i(0, 2, 0), Blocks.STONE)
	var source := {Vector2i.ZERO: center, Vector2i.RIGHT: east, Vector2i.ONE: diagonal}
	ChunkMesher.warm_up()
	var expected := ChunkMesher.build_chunk_geometry(source, Vector2i.ZERO, false, true)
	var job := ChunkMesher.Job.new()
	job.chunks = ChunkMesher.snapshot(source, Vector2i.ZERO)
	job.coord = Vector2i.ZERO
	job.ao = true
	center.set_block(Vector3i(15, 1, 8), Blocks.AIR)
	east.set_block(Vector3i(0, 1, 8), Blocks.AIR)
	diagonal.set_block(Vector3i(0, 2, 0), Blocks.AIR)
	var task_id := WorkerThreadPool.add_task(Callable(job, "build"), false, "terrain_test")
	var deadline := Time.get_ticks_msec() + 5000
	while not WorkerThreadPool.is_task_completed(task_id) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
	# Always join the task, including on timeout, before reading or releasing job.
	var finished := WorkerThreadPool.is_task_completed(task_id)
	WorkerThreadPool.wait_for_task_completion(task_id)
	tf.check(finished, "terrain worker finishes within five seconds")
	tf.equal(job.geometry.get("mesh"), null, "worker creates no ArrayMesh")
	tf.equal(job.geometry.get("face_count"), expected["face_count"], "snapshot retains original boundary faces")
	for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV]:
		tf.check(job.geometry["arrays"][slot] == expected["arrays"][slot], "worker array %d matches synchronous AO" % slot)
	tf.check(job.geometry["faces"] == expected["faces"], "worker collision triangles match synchronous geometry")
	var mesh := ChunkMesher.mesh_from_geometry(job.geometry)
	tf.check(mesh != null and mesh.get_surface_count() == 1, "main thread creates the terrain mesh")

	tf.begin_suite("Round 2 bounded terrain scheduler")
	var scheduler := TerrainJobs.new()
	var revisions := {Vector2i.ZERO: 0, Vector2i.RIGHT: 0}
	for repeat in range(20):
		scheduler.request(Vector2i.ZERO)
	tf.equal(scheduler.pending.size(), 1, "duplicate terrain requests coalesce")
	scheduler.dispatch(source, revisions, true, 2)
	tf.equal(scheduler.active.size(), 0, "shared worker limit reserves capacity for water")
	scheduler.dispatch(source, revisions, true, 0)
	tf.equal(scheduler.active.size(), 1, "terrain dispatch starts a real worker")
	scheduler.request(Vector2i.ZERO)
	tf.check(scheduler.pending.is_empty(), "readiness polls never invalidate an active build")
	revisions[Vector2i.RIGHT] = 1
	deadline = Time.get_ticks_msec() + 5000
	while not scheduler.active.is_empty() and Time.get_ticks_msec() < deadline:
		scheduler.collect(revisions)
		OS.delay_msec(1)
	tf.equal(scheduler.stale, 1, "neighbour edit rejects completed terrain")
	tf.check(scheduler.ready.is_empty(), "stale geometry cannot become ready")
	tf.check(scheduler.pending.has(Vector2i.ZERO), "stale terrain requests fresh bytes")
	scheduler.dispatch(source, revisions, true, 0)
	deadline = Time.get_ticks_msec() + 5000
	while not scheduler.active.is_empty() and Time.get_ticks_msec() < deadline:
		scheduler.collect(revisions)
		OS.delay_msec(1)
	tf.check(scheduler.ready.has(Vector2i.ZERO), "fresh result enters explicit ready state")
	if scheduler.ready.has(Vector2i.ZERO):
		var completed: Dictionary = scheduler.ready[Vector2i.ZERO]
		scheduler.invalidate(Vector2i.ZERO)
		tf.check(not scheduler.matches(completed, revisions), "residency ticket rejects a result after release")
		tf.check(scheduler.ready.is_empty(), "release removes ready result")
	scheduler.request(Vector2i.ZERO)
	scheduler.dispatch(source, revisions, true, 0)
	scheduler.cancel()
	tf.check(scheduler.active.is_empty() and scheduler.pending.is_empty() and scheduler.ready.is_empty(),
		"shutdown joins workers and clears all states")

	var swept := VoxelWorld.new()
	swept.async_terrain = true
	swept.streaming_enabled = true
	for pos: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
		swept.chunks[pos] = Chunk.new(pos)
	swept._collision_held[Vector2i.ZERO] = true
	swept._collision_held[Vector2i.ONE] = true
	tf.check(not swept.collision_ready_for_motion(Vector3(15, 10, 15), Vector3(2, 0, 2)),
		"diagonal swept footprint detects missing side chunks between ready endpoints")
	tf.check(not swept.collision_ready_for_motion(Vector3(8, 10, 15.4), Vector3(2, 0, 0)),
		"collision readiness includes possible sideways sliding beyond the input ray")
	swept.clear()
	swept.free()
	_async_world(tf)
	_residency(tf)

func _async_world(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 asynchronous streaming integration")
	var world := VoxelWorld.new()
	world.generate(4242, 4, 4, false)
	world.enable_streaming(true)
	world.async_terrain = true
	world.defer_water_rebuilds = true
	world.set_draw_distance("low")
	world.set_stream_focus(world.spawn_position)
	tf.check(not world.collision_ready_for_motion(world.spawn_position, Vector3.ZERO),
		"unprepared destination blocks actor movement")
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		if world._stream_queue.is_empty() and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty():
			break
		OS.delay_msec(1)
	tf.check(world._stream_queue.is_empty(), "real workers drain the visual region within deadline")
	tf.check(world.collision_ready_for_motion(world.spawn_position, Vector3.ZERO),
		"prepared destination releases actor movement")
	tf.check(world.is_chunk_resident(world._chunk_of(world.spawn_position)), "worker result makes spawn visible")
	tf.check(world.terrain_jobs.active.size() + world.terrain_jobs.ready.size() + world._water_jobs.size() <= 2,
		"terrain and water share the two-job cap")
	world.defer_runtime_rebuilds = true
	var coord := world._chunk_of(world.spawn_position)
	var edit := Vector3i(world.spawn_position) + Vector3i(0, 5, 0)
	world.set_block(edit, Blocks.STONE)
	tf.check(world.terrain_jobs.pending.has(coord), "resident edit enters terrain worker queue")
	world.step_streaming(4.0)
	world.set_block(edit, Blocks.AIR)
	deadline = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		if world.terrain_jobs.pending.is_empty() and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty():
			break
		OS.delay_msec(1)
	tf.check(world.terrain_jobs.pending.is_empty() and world.terrain_jobs.active.is_empty(),
		"edits during real worker execution settle")
	var expected := ChunkMesher.build_chunk_geometry(world.chunks, coord, false, world._ao)
	var node: ChunkNode = world.chunk_nodes[coord]
	var actual: Array = node.mesh_instance.mesh.surface_get_arrays(0)
	var reference: Array = expected["mesh"].surface_get_arrays(0)
	tf.check(actual[Mesh.ARRAY_VERTEX] == reference[Mesh.ARRAY_VERTEX],
		"newer edited geometry wins over an in-flight snapshot")
	world.finish_water_rebuilds()
	world.set_block(edit, Blocks.STONE)
	world.terrain_jobs.dispatch(world.chunks, world._chunk_revisions, world._ao, 0)
	deadline = Time.get_ticks_msec() + 5000
	while not world.terrain_jobs.active.is_empty() and Time.get_ticks_msec() < deadline:
		world.terrain_jobs.collect(world._chunk_revisions)
		OS.delay_msec(1)
	tf.check(world.terrain_jobs.ready.has(coord), "edited geometry reaches ready before application")
	world.set_block(edit, Blocks.AIR)
	tf.check(_drain(world), "editing a ready result requeues and drains current geometry")
	actual = node.mesh_instance.mesh.surface_get_arrays(0)
	tf.check(actual[Mesh.ARRAY_VERTEX] == reference[Mesh.ARRAY_VERTEX],
		"ready result cannot overwrite a newer edit")
	_fairness(tf, world, coord)
	world.clear()
	tf.check(world.terrain_jobs.active.is_empty(), "world clear joins terrain workers")
	world.free()

func _drain(world: VoxelWorld, timeout_ms := 10000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		if world._stream_queue.is_empty() and world.terrain_jobs.pending.is_empty() and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty() and world.pending_water_rebuilds() == 0:
			return true
		OS.delay_msec(1)
	return false

func _residency(tf: TestFramework) -> void:
	tf.begin_suite("Round 2 residency and simultaneous focus points")
	var world := VoxelWorld.new()
	world.generate(4259, 8, 8, false)
	world.enable_streaming(true)
	world.async_terrain = true
	world.defer_water_rebuilds = true
	world.set_draw_distance("low")
	world.set_stream_focus(Vector3(8.5, 30, 8.5), [Vector3(110, 30, 110), Vector3(110, 30, 80)])
	tf.check(_drain(world), "player and simultaneous distant NPC collision requests drain")
	tf.check(world.collision_ready_for_motion(Vector3(110, 30, 110), Vector3(1, 0, 0)), "first off-screen NPC has collision")
	tf.check(world.collision_ready_for_motion(Vector3(110, 30, 80), Vector3(1, 0, 0)), "second off-screen NPC has collision")
	tf.check(not world.is_chunk_resident(Vector2i(6, 6)), "off-screen collision creates no resident visuals")
	world.defer_runtime_rebuilds = true
	var edited := Vector3i(8, 60, 8)
	world.set_block(edited, Blocks.STONE)
	tf.check(_drain(world), "edited source chunk has physical collision before release")
	world.set_block(edited, Blocks.AIR)
	tf.check(world._collision_held.has(Vector2i.ZERO) and world._collision_dirty.has(Vector2i.ZERO),
		"pending replacement retains collision residency separately from readiness")
	world.set_stream_focus(Vector3(120, 30, 120))
	tf.check(_drain(world), "teleport destination drains after release")
	tf.check(not world.chunk_nodes[Vector2i.ZERO].has_collision() and not world._collision_dirty.has(Vector2i.ZERO),
		"dirty collision releases without leaking an unregistered shape")
	tf.check(not world.is_chunk_resident(Vector2i.ZERO), "distant old visuals are released")
	world.set_stream_focus(Vector3(8.5, 30, 8.5))
	tf.check(_drain(world), "revisit drains without stale results restoring released surfaces")
	tf.check(world.is_chunk_resident(Vector2i.ZERO), "revisited chunk regains visuals")
	world.clear()
	world.free()

func _fairness(tf: TestFramework, world: VoxelWorld, coord: Vector2i) -> void:
	tf.begin_suite("Round 2 shared terrain/water fairness")
	var wet := Vector2i(-1, -1)
	for pos: Vector2i in world.chunks:
		if world.chunks[pos].has_water() and world.is_chunk_resident(pos):
			wet = pos
			break
	tf.check(wet.x >= 0, "fairness fixture has resident water")
	for worker_limit in [1, 2]:
		world.terrain_jobs.limit = worker_limit
		world.profiler.set_enabled(true)
		world.profiler.reset()
		var deadline := Time.get_ticks_msec() + 5000
		var bounded := true
		while Time.get_ticks_msec() < deadline:
			if worker_limit == 2:
				for queued: Vector2i in world._resident:
					world.terrain_jobs.request(queued)
			else:
				world.terrain_jobs.request(coord)
			world._water_applied_revision.erase(wet)
			world.queue_water_rebuild(wet)
			world.step_streaming(4.0)
			world.step_water_rebuilds(3.0)
			bounded = bounded and world.terrain_jobs.active.size() + world.terrain_jobs.ready.size() + world._water_jobs.size() <= worker_limit
			var counters: Dictionary = world.profiler.summary()["counters"]
			if counters.get("visual_chunk_builds", 0) >= 2 and counters.get("water_chunks_built", 0) >= 2:
				break
			OS.delay_msec(1)
		var counters: Dictionary = world.profiler.summary()["counters"]
		tf.check(counters.get("visual_chunk_builds", 0) >= 2, "continuous water requests cannot starve terrain")
		tf.check(counters.get("water_chunks_built", 0) >= 2, "continuous terrain requests cannot starve water")
		tf.check(bounded, "shared capacity bounds active and ready terrain plus water")
	world.terrain_jobs.limit = 2
	tf.check(_drain(world), "both queues settle after the fairness stress")
