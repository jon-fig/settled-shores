extends SceneTree
## Headless performance check: three villagers on a real medium world.
## Run with: godot --headless --path godot --script res://tests/bench_npcs.gd

func _array_average(values: Array[float]) -> float:
	var total := 0.0
	for value: float in values:
		total += value
	return total / maxf(1.0, float(values.size()))

func _initialize() -> void:
	InputActions.setup()
	var world := VoxelWorld.new()
	root.add_child(world)
	world.generate(2026, 6, 6)
	var manager := NpcManager.new()
	root.add_child(manager)
	manager.setup(world)
	manager.spawn_default_villagers()
	print("villagers: %d" % manager.get_count())

	# Pure planning cost: 120 reachable destinations around the spawn plateau.
	var start_cell := VoxelNavigation.cell_of(world.spawn_position)
	var samples: Array[float] = []
	var found := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	for index in range(120):
		var goal := start_cell + Vector3i(rng.randi_range(-11, 11), 0, rng.randi_range(-11, 11))
		var began := Time.get_ticks_usec()
		var result := VoxelNavigation.find_path(world, start_cell, goal)
		samples.append(float(Time.get_ticks_usec() - began) / 1000.0)
		if bool(result["ok"]):
			found += 1
	samples.sort()
	var total := 0.0
	for value: float in samples:
		total += value
	print("planning: %d/120 reachable, avg %.3f ms, median %.3f ms, worst %.3f ms" % [
		found, total / samples.size(), samples[samples.size() / 2], samples[samples.size() - 1],
	])

	# Simulated play: 600 physics ticks (10 s of game time) with controllers on.
	var frame_samples: Array[float] = []
	var idle_samples: Array[float] = []
	var started := Time.get_ticks_usec()
	for tick in range(600):
		await physics_frame
		frame_samples.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		idle_samples.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
	var wall_ms := float(Time.get_ticks_usec() - started) / 1000.0
	frame_samples.sort()
	idle_samples.sort()
	print("600 ticks (10 s game time): wall %.1f ms" % wall_ms)
	print("physics CPU: avg %.3f ms, p95 %.3f ms, worst %.3f ms" % [
		_array_average(frame_samples), frame_samples[int(frame_samples.size() * 0.95)], frame_samples[frame_samples.size() - 1],
	])
	print("idle/_process CPU: avg %.3f ms, p95 %.3f ms, worst %.3f ms" % [
		_array_average(idle_samples), idle_samples[int(idle_samples.size() * 0.95)], idle_samples[idle_samples.size() - 1],
	])
	var requests := 0
	var failures := 0
	var failures_total := 0
	for villager: Villager in manager.npcs:
		var controller: WanderController = villager.controller
		if controller != null:
			requests += controller.request_count
			failures += controller.failure_count
		if villager.last_failure != "":
			failures_total += 1
		print("  %s: state=%s pos=(%.1f, %.1f, %.1f) replans=%d last_failure=%s" % [
			villager.display_name, villager.get_state_name(),
			villager.global_position.x, villager.global_position.y, villager.global_position.z,
			villager.replan_count, villager.last_failure,
		])
	print("controller requests: %d, failed destinations: %d, villagers with failures: %d" % [
		requests, failures, failures_total,
	])

	manager.free()
	world.free()
	quit(0)
