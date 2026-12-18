extends SceneTree
## Round 5 windowed benchmark harness (Compatibility renderer).
##
##   godot --path godot --resolution 1366x768 --windowed \
##     --script res://tests/round5_bench.gd -- <plan.json>
##
## The plan describes one run:
##
##   {"seed": 4242, "size": "large", "preset": "medium",
##    "draw_distance": "medium", "scenario": "walk", "seconds": 20,
##    "warmup": 6, "fps_limit": 0, "time": "22:00", "height": 26.0,
##    "out": "res://.godot/round5_benchmarks/a.json"}
##
## "time" sets the simulation clock before warm-up (any "HH:MM"), and
## "height" overrides the eye height above the surface (elevated views).
##
## Scenarios: "static", "walk", "sprint", "fly". Movement is a straight
## terrain-following traverse along +X so every run covers the same ground at
## the same speed. It is a rendering benchmark, not a physics benchmark, so the
## camera keeps a fixed eye height instead of colliding with terrain.
##
## The output JSON holds per-frame samples plus summary percentiles. GPU and CPU
## utilization are not visible to Godot and are sampled by the external
## benchmark driver.

const EYE_HEIGHT := 1.62
const SPEEDS := {"static": 0.0, "walk": 4.3, "sprint": 6.4, "fly": 18.0}
const FLY_HEIGHT := 26.0

var _main: Node = null
var _deltas: Array[float] = []
var _draw_calls: Array[int] = []
var _primitives: Array[int] = []
var _video_mem: Array[float] = []
var _objects: Array[int] = []
var _frames_over_33 := 0
var _frames_over_50 := 0
var _chunk_builds := 0
var _max_objects := 0

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("Round 5 benchmark needs a windowed Godot run; headless renders no frames.")
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("Usage: --script res://tests/round5_bench.gd -- <plan.json>")
		quit(1)
		return
	var plan: Variant = JSON.parse_string(FileAccess.get_file_as_string(String(args[0])))
	if not plan is Dictionary:
		printerr("Benchmark plan is not a JSON object.")
		quit(1)
		return

	_main = load("res://scenes/main.tscn").instantiate()
	_main.save_path = "user://saves/round5_bench.json"
	_main.settings_path = "user://round5_bench_settings.cfg"
	root.add_child(_main)
	await process_frame
	await process_frame
	_main.settings.graphics_preset = String(plan.get("preset", "medium"))
	_main.settings.draw_distance = String(plan.get("draw_distance", "medium"))
	_main.settings.texture_quality = String(plan.get("texture", "auto"))
	_main.settings.vegetation_quality = String(plan.get("vegetation", "auto"))
	_main.settings.shadows_enabled = bool(plan.get("shadows", true))
	_main.settings.hud_visible = false
	_main.settings.vsync_enabled = false
	_main.settings.fps_limit = int(plan.get("fps_limit", 0))
	_main.settings.ai_enabled = false
	_main.settings.save_settings()
	_main.settings.apply_engine_preferences()
	Engine.max_fps = int(plan.get("fps_limit", 0))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_main.start_new_game(int(plan.get("seed", 4242)), false, String(plan.get("size", "large")), {})
	if _main.world == null or _main.player == null:
		printerr("Benchmark could not start the world.")
		quit(1)
		return
	_main.hud.visible = false
	_main.world.simulation_paused = false
	_main.player.viewmodel.visible = false
	var waited := 0
	while (_main.world.is_preparing() or not _main.player.controls_active) and waited < 4000:
		await process_frame
		waited += 1

	var scenario := String(plan.get("scenario", "walk"))
	var speed := float(SPEEDS.get(scenario, 4.3))
	var x := float(plan.get("x", 64.0))
	var z := float(plan.get("z", 64.0))
	var height := float(plan.get("height", FLY_HEIGHT if scenario == "fly" else EYE_HEIGHT))
	var clock_text := String(plan.get("time", ""))
	if clock_text != "":
		var parts := clock_text.split(":")
		_main.world.clock.set_time(int(parts[0]), int(parts[1]) if parts.size() > 1 else 0)
		_main.world.simulation_paused = false
	_main.player.set_flying(true)
	_main.player.apply_saved_transform(Vector3(x, _surface(x, z) + height, z), [0.0, deg_to_rad(-6.0)])
	_main.world.set_stream_focus(_main.player.global_position)
	for _i in range(180):
		await process_frame

	var fps_limit := int(plan.get("fps_limit", 0))
	# Warm-up: traverse the same way the measurement will, so streaming,
	# shader compilation and material first-use are already paid for.
	var warmup := float(plan.get("warmup", 6.0))
	await _run_phase(warmup, speed, false)
	await RenderingServer.frame_post_draw
	var resident_before: int = _main.world._resident.size()

	var seconds := float(plan.get("seconds", 20.0))
	await _run_phase(seconds, speed, true)
	await RenderingServer.frame_post_draw
	var resident_delta: int = _main.world._resident.size() - resident_before

	var summary := _summarise(seconds)
	summary.merge({
		"scenario": scenario,
		"seed": int(plan.get("seed", 4242)),
		"size": String(plan.get("size", "large")),
		"preset": String(plan.get("preset", "medium")),
		"draw_distance": String(plan.get("draw_distance", "medium")),
		"clock": _main.world.clock.label(),
		"eye_height": height,
		"fps_limit": fps_limit,
		"resolution": [root.get_visible_rect().size.x, root.get_visible_rect().size.y],
		"world_chunks": [_main.world.chunks_x, _main.world.chunks_z],
		"villagers": _main.npc_manager.npcs.size() if _main.npc_manager != null else 0,
		"resident_chunks": _main.world._resident.size(),
		"resident_delta": resident_delta,
		"end_position": [_main.player.global_position.x, _main.player.global_position.z],
		"renderer": RenderingServer.get_video_adapter_name(),
	}, true)
	var out_path := String(plan.get("out", "res://.godot/round5_benchmarks/run.json"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_path.get_base_dir()))
	var file := FileAccess.open(out_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"summary": summary, "deltas_ms": _deltas}, " "))
		file.close()
	print("BENCH %s" % JSON.stringify(summary))
	_main.free()
	quit()

func _surface(x: float, z: float) -> float:
	var cell := Vector3i(floori(x), 0, floori(z))
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		cell.y = y
		var block: int = _main.world.get_block(cell)
		if block != Blocks.AIR and Blocks.is_solid(block):
			return float(y + 1)
	return 1.0

func _run_phase(seconds: float, speed: float, record: bool) -> void:
	var started := Time.get_ticks_usec()
	var last := started
	while float(Time.get_ticks_usec() - started) / 1000000.0 < seconds:
		await process_frame
		var now := Time.get_ticks_usec()
		var delta_ms := float(now - last) / 1000.0
		last = now
		if speed > 0.0:
			var position: Vector3 = _main.player.global_position
			position.x += speed * (delta_ms / 1000.0)
			position.x = fmod(position.x, float(_main.world.chunks_x * WorldConfig.CHUNK_SIZE) - 8.0)
			position.y = _surface(position.x, position.z) + (FLY_HEIGHT if speed > 10.0 else EYE_HEIGHT)
			_main.player.apply_saved_transform(position, [0.0, deg_to_rad(-6.0)])
		if not record:
			continue
		_deltas.append(delta_ms)
		if delta_ms > 33.3:
			_frames_over_33 += 1
		if delta_ms > 50.0:
			_frames_over_50 += 1
		_draw_calls.append(int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		_primitives.append(int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))
		_video_mem.append(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))
		var objects := int(Performance.get_monitor(Performance.OBJECT_COUNT))
		_objects.append(objects)
		_max_objects = maxi(_max_objects, objects)

func _summarise(seconds: float) -> Dictionary:
	if _deltas.is_empty():
		return {"ok": false, "error": "no frames recorded"}
	var sorted := _deltas.duplicate()
	sorted.sort()
	var percentile := func(count: int) -> float:
		return float(sorted[clampi(count, 0, sorted.size() - 1)])
	var total := 0.0
	for value: float in _deltas:
		total += value
	var average_ms := total / _deltas.size()
	return {
		"ok": true,
		"frames": _deltas.size(),
		"seconds": snappedf(seconds, 0.01),
		"average_fps": snappedf(1000.0 / average_ms, 0.01) if average_ms > 0.0 else 0.0,
		"median_fps": snappedf(1000.0 / percentile.call(sorted.size() / 2), 0.01),
		"median_ms": snappedf(percentile.call(sorted.size() / 2), 0.01),
		"p95_ms": snappedf(percentile.call(floori(sorted.size() * 0.95)), 0.01),
		"p99_ms": snappedf(percentile.call(floori(sorted.size() * 0.99)), 0.01),
		"max_ms": snappedf(sorted[sorted.size() - 1], 0.01),
		"min_ms": snappedf(sorted[0], 0.01),
		"frames_over_33_3ms": _frames_over_33,
		"frames_over_50ms": _frames_over_50,
		"average_draw_calls": snappedf(_average(_draw_calls), 0.1),
		"max_draw_calls": _maximum(_draw_calls),
		"average_primitives": snappedf(_average(_primitives), 0.1),
		"max_primitives": _maximum(_primitives),
		"peak_video_mem_mb": snappedf(_max_float(_video_mem) / 1048576.0, 0.1),
		"max_objects": _max_objects,
	}

func _average(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for value: float in values:
		total += value
	return total / values.size()

func _maximum(values: Array) -> int:
	var best := 0
	for value: int in values:
		best = maxi(best, value)
	return best

func _max_float(values: Array) -> float:
	var best := 0.0
	for value: float in values:
		best = maxf(best, value)
	return best
