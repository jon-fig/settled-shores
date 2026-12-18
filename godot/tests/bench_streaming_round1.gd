extends SceneTree
## Round 1 streaming benchmark: main-thread cost of a physics-frame's streaming
## work, before and after the asynchronous-water/tree/collision changes.
##
##   godot --headless --path godot --script res://tests/bench_streaming_round1.gd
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
	InputActions.setup()
	print("=== Round 1 streaming benchmark (headless, CPU cost per physics frame) ===")
	for entry: Dictionary in CASES:
		var name := String(entry["name"])
		var chunks := int(entry["chunks"])
		_scenario("walk_%s" % name, chunks, "walk")
		_scenario("teleport_%s" % name, chunks, "teleport")
		_scenario("villager_%s" % name, chunks, "villager")
		_scenario("idle_%s" % name, chunks, "idle")
	print("")
	print("static memory: %.1f MiB" % (float(OS.get_static_memory_usage()) / 1048576.0))
	quit()

func _world(chunks: int) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	world.generate(4242 + chunks * 17, chunks, chunks, false)
	# The same runtime configuration `main.gd` uses for a gameplay session.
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
	for step in range(walk_steps):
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
	world.finish_water_rebuilds()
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
	for gauge: String in ["water_pending_chunks", "water_active_builds", "stream_pending", "resident_chunks"]:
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
