extends RefCounted
## Round 3: dispatch ordering, draw-distance transition lifecycle and the
## per-frame attribution that made the transition stall diagnosable.

func run(tf: TestFramework) -> void:
	_ordering(tf)
	_transition(tf)
	_frame_attribution(tf)

## The bucket ordering must reproduce the comparator's priority order without
## recomputing it per comparison.
func _ordering(tf: TestFramework) -> void:
	tf.begin_suite("Round 3 dispatch ordering")
	var world := VoxelWorld.new()
	world.generate(4283, 4, 4, false)
	world.enable_streaming(true)
	world.async_terrain = true
	world.set_draw_distance("low")
	world.set_stream_focus(Vector3(8.5, 30.0, 8.5))
	tf.equal(world._ordered_by_priority({}).size(), 0, "an empty queue stays empty")
	var single := {Vector2i(2, 2): true}
	tf.check(world._ordered_by_priority(single) == single, "a single queued chunk is returned unchanged")
	var entries := {
		Vector2i(3, 3): true, Vector2i(1, 0): true, Vector2i(0, 2): true,
		Vector2i(2, 1): true, Vector2i(0, 0): true,
	}
	# Already collision-held chunks go after chunks that still need collision.
	world._collision_held[Vector2i(1, 0)] = true
	var ordered: Dictionary = world._ordered_by_priority(entries)
	var keys := ordered.keys()
	tf.equal(keys.size(), entries.size(), "reordering keeps every queued chunk")
	tf.equal(keys[0], Vector2i(0, 0), "the nearest chunk is dispatched first")
	tf.equal(keys[keys.size() - 1], Vector2i(1, 0), "collision-held chunks sort after safety work")
	var previous := -1
	var monotonic := true
	for pos: Vector2i in keys:
		var priority := world._terrain_priority(pos)
		monotonic = monotonic and priority >= previous
		previous = priority
	tf.check(monotonic, "dispatch priority never decreases along the queue")
	# A point outside the player radius must still be ordered by the nearest
	# focus, because villagers keep their own collision rings.
	world.set_stream_focus(Vector3(56.5, 30.0, 56.5), [Vector3(8.5, 30.0, 8.5)])
	var villager_order: Dictionary = world._ordered_by_priority(entries)
	tf.equal(villager_order.keys()[0], Vector2i(3, 3), "the nearest extra focus owns the first slot")
	world.clear()
	world.free()

func _transition(tf: TestFramework) -> void:
	tf.begin_suite("Round 3 draw-distance transitions")
	var world := VoxelWorld.new()
	world.generate(4297, 8, 8, false)
	world.enable_streaming(true)
	world.async_terrain = true
	world.defer_water_rebuilds = true
	world.set_draw_distance("low")
	world.set_stream_focus(Vector3(64.5, 30.0, 64.5))
	tf.check(_drain(world), "the low draw distance drains before the transition")
	var low_visuals := world._resident.size()
	tf.check(low_visuals > 0, "the low draw distance has resident visuals")

	world.set_draw_distance("very_high")
	tf.equal(world.draw_distance_chunks(), 12, "very high selects the twelve-chunk radius")
	world.step_streaming(4.0)
	world.step_water_rebuilds(3.0)
	var queued := world._stream_queue.size() + world.terrain_jobs.pending.size() \
		+ world.terrain_jobs.active.size() + world.terrain_jobs.ready.size()
	tf.check(queued > 0, "raising the draw distance requests the wider region")

	# Change the setting again while workers are mid-flight: the shrink must
	# not let an in-flight result from the wider region resurrect a chunk.
	# Decorative grass is built on the worker with the terrain. Give the first
	# widened-region result time to finish before checking residency progress.
	for _step in range(120):
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		if world._resident.size() > low_visuals:
			break
		OS.delay_msec(1)
	tf.check(world._resident.size() > low_visuals, "the wider region starts filling in")
	world.set_draw_distance("low")
	tf.check(_drain(world), "shrinking mid-transition drains")
	var radius := world.draw_distance_chunks()
	var margin := radius + DrawDistance.RELEASE_MARGIN_CHUNKS
	var focus := world._focus_chunk()
	var outside := 0
	for pos: Vector2i in world._resident:
		outside += int(world._chunk_distance(pos, focus) > margin)
	tf.equal(outside, 0, "no chunk outside the release margin stays resident")
	tf.check(world.terrain_jobs.pending.is_empty() and world.terrain_jobs.active.is_empty()
		and world.terrain_jobs.ready.is_empty(), "terrain workers are idle after the shrink")
	tf.equal(world.pending_water_rebuilds(), 0, "water rebuilds are idle after the shrink")
	var resident_after_shrink := world._resident.size()
	# An off-screen villager keeps a collision ring far outside the rendered
	# region. Those chunks must never allocate a rendered surface.
	world.set_stream_focus(Vector3(64.5, 30.0, 64.5), [Vector3(8.5, 30.0, 8.5)])
	tf.check(_drain(world), "the off-screen villager focus drains")
	var collision_only := 0
	var visual_leak := 0
	var villager_chunk := world._chunk_of(Vector3(8.5, 30.0, 8.5))
	var covers_villager := false
	for pos: Vector2i in world._collision_held:
		if world._resident.has(pos):
			continue
		collision_only += 1
		covers_villager = covers_villager or world._chunk_distance(pos, villager_chunk) <= 2
		var node: ChunkNode = world.chunk_nodes[pos]
		visual_leak += int(node.mesh_instance.mesh != null or node.water_instance.mesh != null)
	tf.check(collision_only > 0, "collision residency extends past the visual radius")
	tf.equal(visual_leak, 0, "collision-only chunks hold no rendered surface")
	tf.check(covers_villager, "the off-screen villager keeps local collision outside the view")

	# Revisit: the region is rebuilt from current voxel data, with collision for
	# the chunk under the player and no visuals beyond the radius.
	world.set_draw_distance("very_high")
	tf.check(_drain(world), "raising the draw distance again drains")
	tf.check(world._resident.size() > resident_after_shrink, "the revisited region regains visuals")
	tf.check(world._collision_held.has(world._focus_chunk()), "the focus chunk keeps collision")
	world.clear()
	world.free()

func _frame_attribution(tf: TestFramework) -> void:
	tf.begin_suite("Round 3 slow-frame attribution")
	var profiler := PerfProfiler.new()
	profiler.set_enabled(true)
	tf.equal(profiler.frame_spikes.size(), 0, "a fresh profiler has no captured frames")
	profiler.record("terrain_apply", 5000)
	profiler.record_frame(25000)
	tf.equal(profiler.frame_spikes.size(), 1, "a frame over the threshold is captured")
	if profiler.frame_spikes.size() == 1:
		var spike: Dictionary = profiler.frame_spikes[0]
		tf.equal(float(spike["sections"].get("terrain_apply", 0.0)), 5.0, "the capture keeps the frame's sections")
		tf.check(spike["monitors"].has("physics_ms") and spike["monitors"].has("primitives"),
			"the capture keeps engine monitors for the same frame")
		profiler.record("terrain_apply", 1000)
		profiler.record_frame(16000)
		tf.equal(profiler.frame_spikes.size(), 1, "ordinary frames are not captured")
		tf.equal(float(profiler.frame_spikes[0]["sections"].get("terrain_apply", 0.0)), 5.0,
			"an ordinary frame does not rewrite the previous capture")
		profiler.record("water_mesh", 30000)
		profiler.record_frame(31000)
		tf.equal(profiler.frame_spikes.size(), 2, "the next slow frame is captured too")
		tf.check(not profiler.frame_spikes[1]["sections"].has("terrain_apply"),
			"each capture only contains its own frame")
	for _repeat in range(40):
		profiler.record_frame(100000)
	tf.equal(profiler.frame_spikes.size(), PerfProfiler.MAX_FRAME_SPIKES, "the capture buffer is bounded")
	tf.check(profiler.frame_spikes.back()["ms"] >= 100.0, "the newest capture survives trimming")
	profiler.reset()
	tf.equal(profiler.frame_spikes.size(), 0, "resetting the profiler clears captures")
	profiler.set_enabled(false)
	profiler.record("terrain_apply", 5000)
	profiler.record_frame(50000)
	tf.equal(profiler.frame_spikes.size(), 0, "a disabled profiler captures nothing")

func _drain(world: VoxelWorld, timeout_ms := 15000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		if world._stream_queue.is_empty() and world.terrain_jobs.pending.is_empty() \
				and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty() \
				and world.pending_water_rebuilds() == 0:
			return true
		OS.delay_msec(1)
	return false
