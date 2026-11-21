extends SceneTree
## Run with a graphical display to sample actual frame times on the medium
## world. V-Sync and the cap are disabled only in this benchmark process.

var outcomes := {"completed": 0, "failed": 0}

func _initialize() -> void:
	call_deferred("measure")

func measure() -> void:
	var main = preload("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	main.start_new_game(2026, false, "medium")
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	for npc: Villager in main.npc_manager.npcs:
		npc.tasks.finished.connect(func(result: Dictionary) -> void:
			outcomes[result.status] = int(outcomes.get(result.status, 0)) + 1)
	for _i in range(120):
		await physics_frame
	var samples := PackedFloat32Array()
	var start := Time.get_ticks_usec()
	var previous := start
	while previous - start < 20000000:
		await process_frame
		var now := Time.get_ticks_usec()
		samples.append(float(now - previous) / 1000.0)
		previous = now
	samples.sort()
	var fps := samples.size() * 1000000.0 / (previous - start)
	print("medium, seed 2026, %d villagers, %s, %s" % [
		main.npc_manager.get_count(), DisplayServer.get_name(), root.get_visible_rect().size])
	print("20 s stationary at spawn: %.1f FPS, median %.2f ms, p95 %.2f ms, worst %.2f ms" % [
		fps, samples[samples.size()/2], samples[floori(samples.size()*0.95)], samples[-1]])
	print("Local task outcomes: ", outcomes)
	# Let the SceneTree own teardown; manually freeing a live scene while the
	# renderer still references its textures produces false leak warnings.
	quit()
