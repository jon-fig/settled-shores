extends SceneTree
## Round 7 world-scale, residency and traversal benchmark.
##
##   godot --headless --path godot --script res://tests/bench_round7_worlds.gd
##
## These are measured data-generation, mesh/collision and streaming-step costs on
## this machine under the Compatibility renderer. Headless runs have no rendered
## frames, so every timing here is a CPU cost, never a rendered frame time.

const GenSettings = preload("res://scripts/world/generation_settings.gd")
const CASES := [
	{"name": "small", "chunks": 4},
	{"name": "medium", "chunks": 8},
	{"name": "large", "chunks": 16},
	{"name": "huge", "chunks": 32},
]

func _initialize() -> void:
	InputActions.setup()
	print("=== Round 7 world scale ===")
	print("preset,chunks,blocks,data_ms,per_chunk_ms,land_ratio,trees")
	for entry: Dictionary in CASES:
		_data_case(String(entry["name"]), int(entry["chunks"]))
	print("")
	print("=== Initial preparation (mesh + collision) ===")
	for entry: Dictionary in CASES:
		if int(entry["chunks"]) > 16:
			# Huge is measured for data only: its preparation cost is reported as
			# an estimate because building 1024 chunks is minutes, not seconds.
			print("%s: preparation not measured (estimate follows)" % entry["name"])
			continue
		_preparation_case(String(entry["name"]), int(entry["chunks"]))
	print("")
	print("=== Large-world traversal (256x256, medium draw distance) ===")
	_traversal_case("large", 16, "medium")
	print("")
	print("=== Memory (static, after teardown) ===")
	print("static memory: %.1f MiB" % (float(OS.get_static_memory_usage()) / 1048576.0))
	quit()

func _data_case(name: String, chunks: int) -> void:
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	var started := Time.get_ticks_usec()
	world.generate(_seed_for(chunks), chunks, chunks, false)
	var data_us := Time.get_ticks_usec() - started
	var profile: Dictionary = WorldGenerator.last_profile
	var env: Dictionary = WorldGenerator.last_environment
	print("%s,%d,%d,%.1f,%.2f,%.3f,%d" % [
		name, chunks, chunks * chunks * WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE,
		float(data_us) / 1000.0, float(data_us) / 1000.0 / float(chunks * chunks),
		float(env.get("land_ratio", 0.0)), int(env.get("tree_count", 0)),
	])
	print("  phases: heightmap %.1f ms, columns %.1f ms, water %.1f ms, trees %.1f ms, vegetation %.1f ms" % [
		float(profile.get("heightmap_us", 0)) / 1000.0,
		float(profile.get("columns_us", 0)) / 1000.0,
		float(profile.get("water_us", 0)) / 1000.0,
		float(profile.get("trees_us", 0)) / 1000.0,
		float(profile.get("vegetation_us", 0)) / 1000.0,
	])
	world.free()

func _preparation_case(name: String, chunks: int) -> void:
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	world.generate(_seed_for(chunks), chunks, chunks, false)
	var started := Time.get_ticks_usec()
	world.rebuild_all()
	var prepare_us := Time.get_ticks_usec() - started
	print("%s: %d chunks mesh+collision %.1f ms (%.1f ms per visible chunk)" % [
		name, chunks * chunks, float(prepare_us) / 1000.0,
		float(prepare_us) / 1000.0 / float(chunks * chunks),
	])
	world.free()

## Walks the player focus across the island one block at a time, stepping the
## residency streamer with its normal 4 ms budget and recording how long each
## step actually takes. This is the closest headless proxy for traversal stalls.
func _traversal_case(name: String, chunks: int, distance: String) -> void:
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	world.generate(_seed_for(chunks), chunks, chunks, false)
	world.enable_streaming(true)
	world.set_draw_distance(distance)
	world.set_stream_focus(world.spawn_position)
	world.begin_preparation(DrawDistance.INITIAL_CHUNKS)
	while world.is_preparing():
		world.step_preparation(1000000.0)
	var span := chunks * WorldConfig.CHUNK_SIZE
	var samples: Array[float] = []
	var peak := 0.0
	var peak_at := 0
	var steps := 0
	# Simulated 60 fps walking at 4.3 m/s, one streamer step per frame. Moving a
	# whole block per frame would be roughly 14x sprint speed and would measure
	# the queue falling behind rather than ordinary traversal.
	const WALK_BLOCKS_PER_FRAME := 4.3 / 60.0
	var offset: float = float(clampi(roundi(world.spawn_position.x), 0, span - 4))
	var traversal_started := Time.get_ticks_msec()
	while offset < float(span - 4):
		offset += WALK_BLOCKS_PER_FRAME
		world.set_stream_focus(Vector3(offset + 0.5, 20.0, offset + 0.5))
		var started := Time.get_ticks_usec()
		world.step_streaming(4.0)
		var elapsed := float(Time.get_ticks_usec() - started) / 1000.0
		if steps % 600 == 0:
			var progress := world.chunk_streaming_state()
			print("  step %d at %.0f blocks: wall %d ms, built %d, resident %d, pending %d" % [
				steps, offset, Time.get_ticks_msec() - traversal_started,
				int(progress["stream_built"]), int(progress["chunks_resident"]),
				int(progress["stream_pending"]),
			])
		samples.append(elapsed)
		steps += 1
		if elapsed > peak:
			peak = elapsed
			peak_at = int(offset)
	samples.sort()
	var total := 0.0
	for sample: float in samples:
		total += sample
	var state := world.chunk_streaming_state()
	print("%s draw=%s steps=%d mean=%.2f ms median=%.2f ms p95=%.2f ms p99=%.2f ms peak=%.2f ms at x=%d" % [
		name, distance, steps, total / float(maxi(1, samples.size())),
		_percentile(samples, 0.50), _percentile(samples, 0.95), _percentile(samples, 0.99), peak, peak_at,
	])
	print("  resident=%d/%d collision=%d pending=%d fog=%.0f..%.0f blocks" % [
		int(state.get("chunks_resident", 0)), int(state.get("chunks_total", 0)),
		int(state.get("chunks_collision", 0)), int(state.get("stream_pending", 0)),
		DrawDistance.fog_start(distance), DrawDistance.fog_end(distance),
	])
	print("  resident memory: %.1f MiB static" % (float(OS.get_static_memory_usage()) / 1048576.0))
	world.free()

func _percentile(sorted_samples: Array[float], fraction: float) -> float:
	if sorted_samples.is_empty():
		return 0.0
	var index := clampi(roundi(float(sorted_samples.size() - 1) * fraction), 0, sorted_samples.size() - 1)
	return sorted_samples[index]

func _seed_for(chunks: int) -> int:
	return 4242 + chunks * 17
