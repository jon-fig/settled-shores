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
	await _sample(main, false)
	await _sample(main, true)
	print("Local task outcomes: ", outcomes)
	quit()

func _sample(main: Node, harvesting: bool) -> void:
	var samples := PackedFloat32Array()
	var world: VoxelWorld = main.world
	var cell := Vector3i(main.player.position.floor()) + Vector3i(0, 1, -2)
	var eye := Vector3(cell) + Vector3(0.5, 0.5, 1.5)
	var bag := Inventory.new(2)
	var work := HarvestAction.new()
	if harvesting:
		cell.y = ceili(main.player.position.y) + 1
		eye = Vector3(cell) + Vector3(0.5, 0.5, 1.5)
		world.remove_block(cell + Vector3i.BACK)
		world.set_block(cell + Vector3i.DOWN, Blocks.STONE)
	var next_edit := 0
	var completed := 0
	var start := Time.get_ticks_usec()
	var previous := start
	while previous - start < 20000000:
		await process_frame
		var now := Time.get_ticks_usec()
		samples.append(float(now - previous) / 1000.0)
		if harvesting and now >= next_edit:
			if world.set_block(cell, Blocks.DIRT) and work.begin(world, bag, eye, cell) == "":
				if work.advance(world, bag, eye, work.duration, true).status == "completed":
					completed += 1
			world.collect_near(Vector3(cell) + Vector3.DOWN, bag)
			if bag.count("dirt") > 0:
				bag.remove("dirt", bag.count("dirt"))
			next_edit = now + 250000
		previous = now
	samples.sort()
	var fps := samples.size() * 1000000.0 / (previous - start)
	print("medium, seed 2026, %d villagers, %s, %s" % [
		main.npc_manager.get_count(), DisplayServer.get_name(), root.get_visible_rect().size])
	print("20 s %s (%d harvests): %.1f FPS, median %.2f ms, p95 %.2f ms, worst %.2f ms" % [
		"editing" if harvesting else "stationary", completed, fps,
		samples[samples.size()/2], samples[floori(samples.size()*0.95)], samples[-1]])
