extends SceneTree
## Windowed Compatibility frame intervals. Run with -- --sync for control.
func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	InputActions.setup()
	Engine.max_fps = 60
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	root.size = Vector2i(1280, 720)
	var main = load("res://scenes/main.tscn").instantiate()
	main.settings_path = "/tmp/round2-frames-settings.cfg"
	main.display = DisplaySettings.new("/tmp/round2-frames-display.cfg")
	main.save_path = "/tmp/round2-frames-save.json"
	root.add_child(main)
	main.settings.graphics_preset = "medium"
	main.settings.draw_distance = "medium"
	main.settings.shadows_enabled = true
	main.settings.effects = {}
	# The main scene applies GameSettings to the engine during _ready, so set
	# the harness preferences before start and reassert them afterwards.
	main.settings.set_vsync(false)
	main.settings.set_fps_limit(60)
	await main.start_new_game_prepared(4786, false, "huge")
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(1280, 720)
	Engine.max_fps = 60
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	print("FRAME_CONFIG resolution=%s vsync=%d fps_cap=%d" % [root.size, DisplayServer.window_get_vsync_mode(), Engine.max_fps])
	main.world.async_terrain = not "--sync" in OS.get_cmdline_user_args()
	main.world.terrain_jobs.limit = 2 if main.world.async_terrain else 3
	if not main.world.async_terrain:
		main.world.terrain_jobs.cancel()
	main.world.set_stream_focus(main.player.global_position, main._stream_extras())
	main.world.step_streaming(4.0)
	var preparation_deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < preparation_deadline:
		if main.world._stream_queue.is_empty() and main.world.terrain_jobs.pending.is_empty() and main.world.terrain_jobs.active.is_empty() and main.world.terrain_jobs.ready.is_empty() and main.world.pending_water_rebuilds() == 0:
			break
		await process_frame
	print("FRAME_PREPARATION pending=%d water=%d" % [main.world._stream_queue.size() + main.world.terrain_jobs.pending.size() + main.world.terrain_jobs.active.size() + main.world.terrain_jobs.ready.size(), main.world.pending_water_rebuilds()])
	main.player.apply_saved_transform(main.player.global_position, [0.0, 0.0])
	main.world.clock.set_time(8, 0)
	main.world.update_daylight()
	for warmup in range(3):
		await process_frame
	main.world.profiler.set_enabled(true)
	var values: Array[float] = []
	var above33 := 0
	var above50 := 0
	var above100 := 0
	var previous := Time.get_ticks_usec()
	var started := previous
	var queue_peak := 0
	var memory_peak := OS.get_static_memory_usage()
	var origin: Vector3 = main.player.global_position
	var next_sample := started + 5000000
	# Natural terrain can block a fixed diagonal. Cycle diagonals on a stall so
	# the measurement window keeps exercising real movement and streaming.
	var directions := [
		["move_forward", "move_right"], ["move_forward", "move_left"],
		["move_back", "move_left"], ["move_back", "move_right"],
	]
	var direction_index := 0
	var last_check := origin
	var check_time := started
	Input.action_press(directions[0][0])
	Input.action_press(directions[0][1])
	while Time.get_ticks_usec() - started < 20000000:
		await process_frame
		var now := Time.get_ticks_usec()
		var interval := float(now - previous) / 1000.0
		previous = now
		values.append(interval)
		memory_peak = maxi(memory_peak, OS.get_static_memory_usage())
		above33 += int(interval > 33.3)
		above50 += int(interval > 50.0)
		above100 += int(interval > 100.0)
		queue_peak = maxi(queue_peak, main.world.terrain_jobs.pending.size() + main.world.terrain_jobs.active.size() + main.world.terrain_jobs.ready.size() + main.world.pending_water_rebuilds())
		if now >= next_sample:
			print("TRAVERSAL_SAMPLE t=%.1fs pos=%s" % [float(now - started) / 1000000.0, main.player.global_position])
			next_sample += 5000000
		if now - check_time >= 2000000:
			if main.player.global_position.distance_to(last_check) < 1.0:
				Input.action_release(directions[direction_index][0])
				Input.action_release(directions[direction_index][1])
				direction_index = (direction_index + 1) % directions.size()
				Input.action_press(directions[direction_index][0])
				Input.action_press(directions[direction_index][1])
				print("TRAVERSAL_TURN t=%.1fs direction=%d pos=%s" % [
					float(now - started) / 1000000.0, direction_index, main.player.global_position,
				])
			last_check = main.player.global_position
			check_time = now
	Input.action_release(directions[direction_index][0])
	Input.action_release(directions[direction_index][1])
	values.sort()
	print("FRAMES async=%s n=%d median=%.2f p95=%.2f p99=%.2f max=%.2f over33=%d over50=%d over100=%d queue_peak=%d memory_mib=%.1f" % [main.world.async_terrain, values.size(), values[values.size()/2], values[int(values.size()*0.95)], values[int(values.size()*0.99)], values.back(), above33, above50, above100, queue_peak, OS.get_static_memory_usage()/1048576.0])
	print("FRAME_MEMORY sampled_peak_mib=%.1f" % (memory_peak / 1048576.0))
	print("TRAVERSAL displacement=%.2f start=%s end=%s" % [origin.distance_to(main.player.global_position), origin, main.player.global_position])
	print(main.world.profiler.report())
	main.queue_free()
	await process_frame
	quit()
