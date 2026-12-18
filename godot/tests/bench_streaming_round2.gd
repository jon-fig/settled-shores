extends SceneTree
## Round 2 streaming benchmark: main-thread cost of a physics-frame's streaming
## work, with the asynchronous terrain scheduler on or off.
##
##   godot --headless --path godot --script res://tests/bench_streaming_round2.gd
##
## Each step emulates one `VoxelWorld._physics_process` frame in a gameplay
## session: the streamer runs with its normal budget, then the deferred water
## queue runs. Headless runs have no rendered frames, so every number here is
## main-thread CPU cost, never a rendered frame interval.
##
## Scenarios:
##   walk_<preset>      normal 4.3 m/s walking diagonally across the island
##   teleport_<preset>  one focus jump to a far unprepared region
##   villager_<preset>  player stationary, one off-screen villager focus walking
##   idle_<preset>      stationary control (no focus movement)
##
## Output is line-oriented so before/after runs can be compared directly.

const GenSettings = preload("res://scripts/world/generation_settings.gd")
const WALK_BLOCKS_PER_FRAME := 4.3 / 60.0

const CASES := [
	{"name": "medium", "chunks": 8},
	{"name": "large", "chunks": 16},
	{"name": "huge", "chunks": 32},
]

func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()

func _run() -> void:
	InputActions.setup()
	print("=== Round 2 streaming benchmark; paced at 60 frames/s; CPU costs, not GPU frame times ===")
	for entry: Dictionary in CASES:
		var name := String(entry["name"])
		var chunks := int(entry["chunks"])
		if "--quick" in OS.get_cmdline_user_args() and chunks != 8:
			continue
		await _scenario("walk_%s" % name, chunks, "walk")
		await _scenario("teleport_%s" % name, chunks, "teleport")
		await _scenario("villager_%s" % name, chunks, "villager")
		await _scenario("idle_%s" % name, chunks, "idle")
	print("")
	await _stress()
	print("static memory: %.1f MiB" % (float(OS.get_static_memory_usage()) / 1048576.0))
	quit()

func _world(chunks: int) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	world.generate(4242 + chunks * 17, chunks, chunks, false)
	# The same runtime configuration `main.gd` uses for a gameplay session.
	world.async_terrain = not "--sync" in OS.get_cmdline_user_args()
	world.terrain_jobs.limit = 2 if world.async_terrain else 3
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--jobs="):
			world.terrain_jobs.limit = clampi(argument.trim_prefix("--jobs=").to_int(), 1, 4)
	world.defer_runtime_rebuilds = true
	world.defer_water_rebuilds = true
	world.enable_streaming(true)
	world.set_draw_distance("medium")
	world.set_stream_focus(world.spawn_position)
	world.begin_preparation(DrawDistance.INITIAL_CHUNKS)
	while world.is_preparing():
		world.step_preparation(1000000.0)
	return world

func _scenario(name: String, chunks: int, mode: String) -> void:
	var world := _world(chunks)
	world.profiler.set_enabled(true)
	world.profiler.reset()
	var span := chunks * WorldConfig.CHUNK_SIZE
	var samples: Array[float] = []
	var stream_samples: Array[float] = []
	var water_step_samples: Array[float] = []
	var built_total := 0
	var collision_total := 0
	var water_applied_total := 0
	var max_built_per_step := 0
	var max_collision_per_step := 0
	var max_water_pending := 0
	var steps := 0
	var built_before := int(world.chunk_streaming_state()["stream_built"])
	var collision_before := int(world.chunk_streaming_state()["stream_collision_built"])
	var focus := world.spawn_position
	var extra: Array[Vector3] = []
	var villager := Vector3(float(span) - 8.5, 20.0, float(span) - 8.5)
	if mode == "teleport":
		focus = Vector3(float(span) - 8.5, 20.0, float(span) - 8.5)
	if mode == "villager":
		extra = [villager]
	var walk_steps := 0 if mode != "walk" and mode != "villager" else int(span / WALK_BLOCKS_PER_FRAME)
	if mode == "teleport" or mode == "idle":
		walk_steps = 240
	if "--quick" in OS.get_cmdline_user_args():
		walk_steps = mini(walk_steps, 120)
	var wall_started := Time.get_ticks_msec()
	var readiness_point := villager if mode == "villager" else focus
	var initial_ready_ms := 0 if world._collision_held.has(world._chunk_of(readiness_point)) else -1
	var initial_queue_drain_ms := -1
	var terrain_queue_peak := 0
	var memory_peak := OS.get_static_memory_usage()
	for step in range(walk_steps):
		await process_frame
		var offset := float(step) * WALK_BLOCKS_PER_FRAME
		if mode == "walk":
			focus = world.spawn_position + Vector3(offset, 0.0, offset)
		elif mode == "villager":
			villager -= Vector3(WALK_BLOCKS_PER_FRAME, 0.0, WALK_BLOCKS_PER_FRAME)
			extra = [villager]
		world.set_stream_focus(focus, extra)
		var started := Time.get_ticks_usec()
		world.step_streaming(4.0)
		var stream_us := Time.get_ticks_usec() - started
		var water_started := Time.get_ticks_usec()
		water_applied_total += world.step_water_rebuilds(3.0)
		var water_us := Time.get_ticks_usec() - water_started
		var total_us := Time.get_ticks_usec() - started
		if initial_queue_drain_ms < 0 and world._stream_queue.is_empty() and world.terrain_jobs.pending.is_empty() and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty() and world.pending_water_rebuilds() == 0:
			initial_queue_drain_ms = Time.get_ticks_msec() - wall_started
		if initial_ready_ms < 0 and world.collision_ready_for_motion(readiness_point, Vector3.ZERO):
			initial_ready_ms = Time.get_ticks_msec() - wall_started
		terrain_queue_peak = maxi(terrain_queue_peak, world.terrain_jobs.pending.size() + world.terrain_jobs.active.size() + world.terrain_jobs.ready.size())
		memory_peak = maxi(memory_peak, OS.get_static_memory_usage())
		samples.append(float(total_us) / 1000.0)
		stream_samples.append(float(stream_us) / 1000.0)
		water_step_samples.append(float(water_us) / 1000.0)
		var state := world.chunk_streaming_state()
		var built := int(state["stream_built"]) - built_before
		var collision_built := int(state["stream_collision_built"]) - collision_before
		built_before = int(state["stream_built"])
		collision_before = int(state["stream_collision_built"])
		built_total += built
		collision_total += collision_built
		max_built_per_step = maxi(max_built_per_step, built)
		max_collision_per_step = maxi(max_collision_per_step, collision_built)
		max_water_pending = maxi(max_water_pending, world.pending_water_rebuilds())
		steps += 1
		if step % 600 == 0:
			print("  %s step %d: wall %d ms, built %d, resident %d, water_pending %d" % [
				name, step, Time.get_ticks_msec(), built,
				int(state["chunks_resident"]), world.pending_water_rebuilds(),
			])
	var drain_started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - drain_started < 30000:
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		memory_peak = maxi(memory_peak, OS.get_static_memory_usage())
		if world._stream_queue.is_empty() and world.terrain_jobs.pending.is_empty() and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty() and world.pending_water_rebuilds() == 0:
			break
		await process_frame
	print("MEMORY %s sampled_peak_mib=%.1f end_mib=%.1f" % [name, memory_peak / 1048576.0, OS.get_static_memory_usage() / 1048576.0])
	print("READINESS %s initial_focus_ms=%d first_queue_drain_ms=%d terrain_queue_peak=%d" % [name, initial_ready_ms, initial_queue_drain_ms, terrain_queue_peak])
	print("DRAIN %s latency_ms=%d wall_ms=%d simulated_ms=%.1f terrain_pending=%d active=%d ready=%d water_pending=%d" % [name, Time.get_ticks_msec() - drain_started, Time.get_ticks_msec() - wall_started, walk_steps * 1000.0 / 60.0, world.terrain_jobs.pending.size(), world.terrain_jobs.active.size(), world.terrain_jobs.ready.size(), world.pending_water_rebuilds()])

	samples.sort()
	stream_samples.sort()
	water_step_samples.sort()
	var state := world.chunk_streaming_state()
	print("BENCH %s chunks=%d steps=%d mean=%.2f p50=%.2f p95=%.2f p99=%.2f max=%.2f over33=%.3f over50=%.3f over100=%.3f" % [
		name, chunks, steps,
		_mean(samples), _percentile(samples, 0.50), _percentile(samples, 0.95),
		_percentile(samples, 0.99), samples[samples.size() - 1] if not samples.is_empty() else 0.0,
		_ratio_over(samples, 33.3), _ratio_over(samples, 50.0), _ratio_over(samples, 100.0),
	])
	print("  stream_only mean=%.2f p99=%.2f max=%.2f | water_step mean=%.2f p99=%.2f max=%.2f" % [
		_mean(stream_samples), _percentile(stream_samples, 0.99),
		stream_samples[stream_samples.size() - 1] if not stream_samples.is_empty() else 0.0,
		_mean(water_step_samples), _percentile(water_step_samples, 0.99),
		water_step_samples[water_step_samples.size() - 1] if not water_step_samples.is_empty() else 0.0,
	])
	print("  built=%d collision_built=%d max_built_step=%d max_collision_step=%d max_water_pending=%d water_applied=%d resident=%d" % [
		built_total, collision_total, max_built_per_step, max_collision_per_step,
		max_water_pending, water_applied_total, int(state["chunks_resident"]),
	])
	var stats: Dictionary = world.profiler.summary()
	var sections: Dictionary = stats["sections"]
	for section: String in [
		"terrain_queue", "terrain_shape_construct", "terrain_shape_attach",
		"terrain_mesh_construct", "terrain_mesh_attach",
		"terrain_snapshot", "terrain_worker", "terrain_apply", "terrain_collision_apply",
		"terrain_mesh_construct_assign", "terrain_apply_step",
		"water_mesh", "water_mesh_build", "water_worker_prepare", "water_result_apply",
		"terrain_mesh", "terrain_mesh_assign", "collision", "chunk_rebuild",
		"tree_scan", "tree_visuals", "tree_collision", "vegetation",
		"stream_step", "stream_region", "guarantee_ring", "villager_ring",
		"collision_only", "release", "preparation",
	]:
		if not sections.has(section):
			continue
		var entry: Dictionary = sections[section]
		print("  SECTION %s count=%d avg=%.2f worst=%.2f" % [
			section, int(entry["count"]), float(entry["average_ms"]), float(entry["worst_ms"]),
		])
	for gauge: String in ["terrain_pending", "terrain_active", "terrain_ready", "terrain_stale", "terrain_discarded", "terrain_failures", "collision_pending", "water_pending_chunks", "water_active_builds", "stream_pending", "resident_chunks"]:
		print("  GAUGE %s=%d" % [gauge, int(stats["gauges"].get(gauge, 0))])
	world.free()

func _mean(sorted_samples: Array[float]) -> float:
	if sorted_samples.is_empty():
		return 0.0
	var total := 0.0
	for sample: float in sorted_samples:
		total += sample
	return total / float(sorted_samples.size())

func _percentile(sorted_samples: Array[float], fraction: float) -> float:
	if sorted_samples.is_empty():
		return 0.0
	var index := clampi(roundi(float(sorted_samples.size() - 1) * fraction), 0, sorted_samples.size() - 1)
	return sorted_samples[index]

func _ratio_over(sorted_samples: Array[float], threshold: float) -> float:
	if sorted_samples.is_empty():
		return 0.0
	var count := 0
	for sample: float in sorted_samples:
		if sample > threshold:
			count += 1
	return float(count) / float(sorted_samples.size())

func _stress() -> void:
	var world := _world(8)
	var started := Time.get_ticks_msec()
	var peak := 0
	var memory_peak := OS.get_static_memory_usage()
	for step in range(180):
		var focus := Vector3(8.5, 30, 8.5) if (step / 15) % 2 == 0 else Vector3(110, 30, 110)
		world.set_stream_focus(focus, [Vector3(63 + step % 4, 30, 63), Vector3(79 + step % 4, 30, 79)])
		world.set_block(Vector3i(63, 60, 63), Blocks.STONE if step % 2 else Blocks.AIR)
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		peak = maxi(peak, world.terrain_jobs.pending.size())
		memory_peak = maxi(memory_peak, OS.get_static_memory_usage())
		await process_frame
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		world.step_streaming(4.0)
		world.step_water_rebuilds(3.0)
		memory_peak = maxi(memory_peak, OS.get_static_memory_usage())
		if world._stream_queue.is_empty() and world.terrain_jobs.pending.is_empty() and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty() and world.pending_water_rebuilds() == 0:
			break
		await process_frame
	print("STRESS_MEMORY sampled_peak_mib=%.1f end_mib=%.1f" % [memory_peak / 1048576.0, OS.get_static_memory_usage() / 1048576.0])
	print("STRESS wall_ms=%d simulated_ms=3000 pending_peak=%d stale=%d discarded=%d remaining=%d" % [Time.get_ticks_msec() - started, peak, world.terrain_jobs.stale, world.terrain_jobs.discarded, world.terrain_jobs.pending.size() + world.terrain_jobs.active.size() + world.terrain_jobs.ready.size() + world.pending_water_rebuilds()])
	for transition in range(3):
		world.clear()
		world.generate(4242 + transition, 4, 4, false)
		world.set_stream_focus(world.spawn_position)
		world.step_streaming(4.0)
		await process_frame
	world.clear()
	world.free()
