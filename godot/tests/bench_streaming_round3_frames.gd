extends SceneTree
## Round 3 windowed benchmark. One scenario per process so runs stay isolated.
##
##   godot --path godot --rendering-method gl_compatibility --resolution 1280x720 \
##     --script res://tests/bench_streaming_round3_frames.gd -- \
##     --world=large --distance=medium --scenario=walk --seconds=60
##
## Scenarios: walk, sprint, fly, idle, villagers_offscreen, teleport,
## transition, soak. Every interval printed here is a rendered frame interval
## measured around `process_frame`; the profiler sections are main-thread CPU
## costs in the same window and are not GPU timings. Settings, save and display
## files live in /tmp so a run never touches the developer's real preferences.
##
## `--scenario=transition` walks low -> medium -> high -> very_high -> low and
## reports each leg separately; `--moving=0` keeps the player still, `1` walks.

const RESOLUTION := Vector2i(1280, 720)
const FPS_CAP := 60
const SPIKE_MS := 33.3

var main: Node
var world: VoxelWorld
var player: Player
var options := {
	"world": "large",
	"distance": "medium",
	"scenario": "walk",
	"seconds": 60.0,
	"seed": 4786,
	"moving": 1,
}

var _directions := [
	["move_forward", "move_right"],
	["move_forward", "move_left"],
	["move_back", "move_left"],
	["move_back", "move_right"],
]
var _direction_index := 0
var _pressed: Array[String] = []
var _phases: Dictionary = {}
var _phase := ""
var _teleport_targets: Array[Vector3] = []
var _teleport_index := 0
var _teleport_waits: Array[int] = []
var _teleport_pending := -1
var _spikes: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_parse_args()
	var scenario := String(options["scenario"])
	InputActions.setup()
	Engine.max_fps = FPS_CAP
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	root.size = RESOLUTION
	main = load("res://scenes/main.tscn").instantiate()
	var tag := "%s-%s-%s" % [options["world"], options["distance"], scenario]
	main.settings_path = "/tmp/round3-%s-settings.cfg" % tag
	main.display = DisplaySettings.new("/tmp/round3-%s-display.cfg" % tag)
	main.save_path = "/tmp/round3-%s-save.json" % tag
	for path: String in [main.settings_path, main.save_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	root.add_child(main)
	main.settings.graphics_preset = "medium"
	main.settings.draw_distance = String(options["distance"])
	main.settings.shadows_enabled = true
	main.settings.effects = {}
	main.settings.set_vsync(false)
	main.settings.set_fps_limit(FPS_CAP)
	var preparation_started := Time.get_ticks_msec()
	await main.start_new_game_prepared(int(options["seed"]), false, String(options["world"]))
	root.mode = Window.MODE_WINDOWED
	root.size = RESOLUTION
	Engine.max_fps = FPS_CAP
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	world = main.world
	player = main.player
	world.async_terrain = true
	world.terrain_jobs.limit = 2
	world.set_draw_distance(String(options["distance"]))
	world.set_stream_focus(player.global_position, main._stream_extras())
	await _drain(90000)
	_hold_session()
	var preparation_ms := Time.get_ticks_msec() - preparation_started
	print("R3_RUN world=%s distance=%s scenario=%s seconds=%.1f seed=%d moving=%d resolution=%s vsync=%d fps_cap=%d workers=%d async=%s" % [
		options["world"], options["distance"], scenario, options["seconds"], options["seed"],
		options["moving"], RESOLUTION, DisplayServer.window_get_vsync_mode(), Engine.max_fps,
		world.terrain_jobs.limit, world.async_terrain,
	])
	print("R3_PREP ms=%d resident=%d collision=%d" % [preparation_ms, world._resident.size(), world._collision_held.size()])
	world.clock.set_time(8, 0)
	world.update_daylight()
	player.apply_saved_transform(player.global_position, [0.0, 0.0])
	_setup_scenario(scenario)
	for _warmup in range(5):
		await process_frame
	world.profiler.set_enabled(true)
	world.profiler.reset()
	var origin: Vector3 = player.global_position
	var frames: Array[float] = []
	var started := Time.get_ticks_usec()
	var previous := started
	var next_sample := started + 5000000
	var queue_peak := 0
	var ready_peak := 0
	var water_peak := 0
	var visual_peak: int = world._resident.size()
	var collision_peak: int = world._collision_held.size()
	var memory_peak := OS.get_static_memory_usage()
	var vram_peak := 0.0
	var next_transition := started
	var transition_index := -1
	var last_move_check := origin
	var check_time := started
	var next_teleport := started
	while Time.get_ticks_usec() - started < int(float(options["seconds"]) * 1000000.0):
		if scenario == "teleport" and Time.get_ticks_usec() >= next_teleport:
			_teleport_step()
			next_teleport = Time.get_ticks_usec() + 4000000
		if scenario == "transition" and Time.get_ticks_usec() >= next_transition:
			transition_index += 1
			_begin_phase(transition_index)
			next_transition = Time.get_ticks_usec() + 9000000
		await process_frame
		var now := Time.get_ticks_usec()
		var interval := float(now - previous) / 1000.0
		previous = now
		frames.append(interval)
		if _phase != "":
			if not _phases.has(_phase):
				_phases[_phase] = []
			_phases[_phase].append(interval)
		var pending: int = world.terrain_jobs.pending.size() + world.terrain_jobs.active.size() + world.terrain_jobs.ready.size()
		queue_peak = maxi(queue_peak, pending)
		ready_peak = maxi(ready_peak, world.terrain_jobs.ready.size())
		water_peak = maxi(water_peak, world.pending_water_rebuilds())
		visual_peak = maxi(visual_peak, world._resident.size())
		collision_peak = maxi(collision_peak, world._collision_held.size())
		memory_peak = maxi(memory_peak, OS.get_static_memory_usage())
		vram_peak = maxf(vram_peak, Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0)
		if _teleport_pending >= 0 and not player.collision_preparing:
			_teleport_waits.append(_teleport_pending)
			_teleport_pending = -1
		elif _teleport_pending >= 0:
			_teleport_pending += 1
		if interval > SPIKE_MS and _spikes.size() < 20:
			_spikes.append(_describe_spike(interval, pending))
		if now >= next_sample:
			_hold_session()
			print("R3_SAMPLE t=%.1fs pos=%s fps=%.1f pending=%d resident=%d collision=%d memory_mib=%.1f vram_mib=%.1f" % [
				float(now - started) / 1000000.0, player.global_position,
				1000.0 / maxf(0.001, _average(frames.slice(-180))),
				pending, world._resident.size(), world._collision_held.size(),
				OS.get_static_memory_usage() / 1048576.0,
				Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
			])
			next_sample += 5000000
		if scenario in ["walk", "sprint", "fly", "soak"] and now - check_time >= 2000000:
			if player.global_position.distance_to(last_move_check) < 1.0:
				_next_direction()
			last_move_check = player.global_position
			check_time = now
	_release_input()
	var elapsed := float(Time.get_ticks_usec() - started) / 1000000.0
	_report(frames, elapsed, queue_peak, ready_peak, water_peak, visual_peak, collision_peak, memory_peak, vram_peak, origin)
	for label: String in _phases:
		_report_phase(label, _phases[label])
	if not _teleport_waits.is_empty():
		var waits := _teleport_waits.duplicate()
		waits.sort()
		print("R3_TELEPORT count=%d max_gate_frames=%d median_gate_frames=%d" % [
			waits.size(), waits.back(), waits[waits.size() / 2],
		])
	for line: String in _spikes:
		print(line)
	world.profiler.set_enabled(false)
	main.queue_free()
	await process_frame
	quit()

func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--") or not arg.contains("="):
			continue
		var parts := arg.substr(2).split("=", true, 1)
		var key := parts[0]
		var value := parts[1]
		if options.has(key):
			if typeof(options[key]) == TYPE_FLOAT:
				options[key] = float(value)
			elif typeof(options[key]) == TYPE_INT:
				options[key] = int(value)
			else:
				options[key] = value

## The session pauses the simulation whenever the window loses mouse capture.
## A scripted run has no user clicking the window, so it must hold the capture
## itself or the scenario would measure a frozen world.
var reasserted_pauses := 0

func _hold_session() -> void:
	player.set_mouse_captured(true)
	if world.simulation_paused:
		reasserted_pauses += 1
	world.simulation_paused = false

func _drain(timeout_ms: int) -> void:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if world.simulation_paused:
			_hold_session()
		if world._stream_queue.is_empty() and world.terrain_jobs.pending.is_empty() \
				and world.terrain_jobs.active.is_empty() and world.terrain_jobs.ready.is_empty() \
				and world.pending_water_rebuilds() == 0:
			return
		await process_frame
	print("R3_WARN preparation drain timed out")

func _setup_scenario(scenario: String) -> void:
	match scenario:
		"walk", "soak":
			_press(_directions[0])
		"sprint":
			# Creative mode keeps sprinting available without draining needs.
			player.set_survival_mode(false)
			_press(["move_forward", "move_right", "sprint"])
		"fly":
			player.set_survival_mode(false)
			player.set_flying(true)
			player.global_position += Vector3(0, 18, 0)
			_press(["move_forward", "move_right", "sprint"])
		"idle":
			pass
		"villagers_offscreen":
			_spawn_distant_villagers()
		"teleport":
			_build_teleport_targets()
		"transition":
			_press(_directions[0])
		_:
			print("R3_WARN unknown scenario %s" % scenario)
			_press(_directions[0])
	if scenario == "transition":
		var moving := int(options["moving"]) == 1
		if not moving:
			_release_input()

func _press(actions: Array) -> void:
	for action: String in actions:
		if not _pressed.has(action):
			Input.action_press(action)
			_pressed.append(action)

func _release_input() -> void:
	for action: String in _pressed:
		Input.action_release(action)
	_pressed.clear()

func _next_direction() -> void:
	_release_input()
	_direction_index = (_direction_index + 1) % _directions.size()
	var actions: Array = _directions[_direction_index].duplicate()
	if String(options["scenario"]) in ["sprint", "fly"]:
		actions.append("sprint")
	_press(actions)

func _spawn_distant_villagers() -> void:
	if main.npc_manager == null:
		return
	var base: Vector3 = world.spawn_position
	var offsets := [Vector3(112, 0, 112), Vector3(-112, 0, -112), Vector3(112, 0, -112)]
	for offset: Vector3 in offsets:
		var result: Dictionary = main.npc_manager.spawn_extra(base + offset)
		print("R3_VILLAGER target=%s ok=%s error=%s" % [
			base + offset, str(result.get("ok", false)), str(result.get("error", "")),
		])

## Teleports cross the island on a diagonal, so every target is snapped to the
## first solid column instead of a fixed height. Ocean columns are skipped.
func _build_teleport_targets() -> void:
	var size := WorldConfig.CHUNK_SIZE * world.chunks_x
	for step in range(8):
		var fraction := (float(step) + 1.0) / 9.0
		var x := int(lerpf(16.0, float(size - 16), fraction))
		var z := int(lerpf(float(size - 16), 16.0, fraction))
		var feet := _ground_position(x, z)
		if feet == Vector3.INF:
			continue
		var resolved := PlayerSafety.resolve_teleport(world, feet, player.get_body_size())
		if bool(resolved.get("ok", false)):
			_teleport_targets.append(resolved["position"])
	print("R3_TELEPORT_TARGETS count=%d" % _teleport_targets.size())

func _ground_position(x: int, z: int) -> Vector3:
	for y in range(WorldConfig.WORLD_HEIGHT - 2, 2, -1):
		var block := world.get_block(Vector3i(x, y, z))
		if Blocks.is_water(block):
			return Vector3.INF
		if Blocks.is_solid(block):
			return Vector3(float(x) + 0.5, float(y + 1), float(z) + 0.5)
	return Vector3.INF

func _teleport_step() -> void:
	if _teleport_targets.is_empty():
		return
	var target: Vector3 = _teleport_targets[_teleport_index % _teleport_targets.size()]
	_teleport_index += 1
	player.teleport_to(target)
	world.set_stream_focus(target, main._stream_extras())
	# Frames the readiness gate holds movement after the jump; 0 means the
	# destination was already safe.
	_teleport_pending = 0 if player.collision_preparing else -1

func _begin_phase(index: int) -> void:
	var keys := ["low", "medium", "high", "very_high", "low"]
	if index >= keys.size():
		_phase = ""
		return
	var key: String = keys[index]
	world.set_draw_distance(key)
	_phase = "%d_%s" % [index, key]
	print("R3_PHASE_BEGIN t=%.1fs key=%s resident=%d collision=%d" % [
		Time.get_ticks_msec() / 1000.0, key, world._resident.size(), world._collision_held.size(),
	])

func _describe_spike(interval: float, pending: int) -> String:
	var monitors := "phys=%.1f process=%.1f draws=%d prim=%d vram_mib=%.1f" % [
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
	]
	var detail := "no profiler snapshot"
	var captured: Array = world.profiler.frame_spikes
	if not captured.is_empty():
		var last: Dictionary = captured.back()
		var sections: Dictionary = last["sections"]
		var keys := sections.keys()
		keys.sort_custom(func(a: String, b: String) -> bool: return float(sections[a]) > float(sections[b]))
		var parts: Array[String] = []
		for name: String in keys.slice(0, 5):
			parts.append("%s=%.1f" % [name, sections[name]])
		detail = "frame=%d sections: %s" % [int(last["frame"]), " ".join(parts)]
	return "R3_SPIKE ms=%.1f pending=%d %s | %s" % [interval, pending, monitors, detail]

func _report(frames: Array[float], elapsed: float, queue_peak: int, ready_peak: int,
		water_peak: int, visual_peak: int, collision_peak: int, memory_peak: int,
		vram_peak: float, origin: Vector3) -> void:
	var sorted := frames.duplicate()
	sorted.sort()
	var over16 := 0
	var over33 := 0
	var over50 := 0
	var over100 := 0
	for value: float in sorted:
		over16 += int(value > 16.7)
		over33 += int(value > 33.3)
		over50 += int(value > 50.0)
		over100 += int(value > 100.0)
	var count := sorted.size()
	var summary: Dictionary = world.profiler.summary()
	var sections: Dictionary = summary["sections"]
	print("R3_FRAMES n=%d elapsed_s=%.2f avg_fps=%.1f median=%.2f p95=%.2f p99=%.2f p999=%.2f max=%.2f over16_7=%d over33_3=%d over50=%d over100=%d" % [
		count, elapsed, float(count) / maxf(0.001, elapsed),
		sorted[count / 2], sorted[int(count * 0.95)], sorted[int(count * 0.99)],
		sorted[mini(count - 1, int(count * 0.999))], sorted[count - 1],
		over16, over33, over50, over100,
	])
	# Main-thread streaming cost, completed-job application cost and off-thread
	# worker duration are reported separately; they are CPU timers, not GPU ones.
	print("R3_STREAM main_avg=%.2f main_worst=%.2f apply_avg=%.2f apply_worst=%.2f worker_avg=%.2f worker_worst=%.2f queue_avg=%.2f" % [
		_section(sections, "terrain_apply_step", "average_ms"), _section(sections, "terrain_apply_step", "worst_ms"),
		_section(sections, "terrain_apply", "average_ms"), _section(sections, "terrain_apply", "worst_ms"),
		_section(sections, "terrain_worker", "average_ms"), _section(sections, "terrain_worker", "worst_ms"),
		_section(sections, "terrain_queue", "average_ms"),
	])
	print("R3_QUEUE pending_peak=%d ready_peak=%d water_peak=%d pending_end=%d" % [
		queue_peak, ready_peak, water_peak,
		world.terrain_jobs.pending.size() + world.terrain_jobs.active.size() + world.terrain_jobs.ready.size(),
	])
	print("R3_RESIDENCY visual_peak=%d visual_end=%d collision_peak=%d collision_end=%d released=%d built=%d" % [
		visual_peak, world._resident.size(), collision_peak, world._collision_held.size(),
		world._stream_released, world._stream_built,
	])
	print("R3_MEMORY static_end_mib=%.1f sampled_peak_mib=%.1f vram_peak_mib=%.1f vram_end_mib=%.1f objects=%d" % [
		OS.get_static_memory_usage() / 1048576.0, float(memory_peak) / 1048576.0, vram_peak,
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		int(Performance.get_monitor(Performance.OBJECT_COUNT)),
	])
	print("R3_MOVE start=%s end=%s distance=%.1f" % [origin, player.global_position, origin.distance_to(player.global_position)])
	print("R3_SESSION reasserted_pauses=%d paused=%s preparing=%s" % [
		reasserted_pauses, world.simulation_paused, world.is_preparing(),
	])

func _report_phase(label: String, frames: Array) -> void:
	var values: Array[float] = []
	for value: float in frames:
		values.append(value)
	values.sort()
	var over33 := 0
	for value: float in values:
		over33 += int(value > 33.3)
	print("R3_PHASE label=%s frames=%d median=%.2f p95=%.2f max=%.2f over33_3=%d" % [
		label, values.size(), values[values.size() / 2], values[int(values.size() * 0.95)],
		values.back(), over33,
	])

func _section(sections: Dictionary, name: String, field: String) -> float:
	if not sections.has(name):
		return 0.0
	return float(sections[name].get(field, 0.0))

func _average(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for value: float in values:
		total += value
	return total / float(values.size())
