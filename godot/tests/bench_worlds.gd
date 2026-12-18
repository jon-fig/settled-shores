extends SceneTree
## Manual benchmark (not part of the suite):
##   godot --headless --path godot --script res://tests/bench_worlds.gd
##
## Measures generation, mesh/collision building and save/load cost for each
## world-size preset, plus decoration counts.

func _initialize() -> void:
	WorldGenerator.profile_enabled = true
	_run()

func _run() -> void:
	for key: String in WorldConfig.PRESET_ORDER:
		var dims := WorldConfig.preset_chunks(key)
		var started := Time.get_ticks_msec()
		var world = load("res://scenes/world.tscn").instantiate()
		root.add_child(world)
		world.generate(2026, dims.x, dims.y)
		var generated_ms := Time.get_ticks_msec() - started

		var state: Dictionary = world.get_world_state()
		var decorations := 0
		for chunk: Chunk in world.chunks.values():
			for value: int in chunk.blocks:
				if Blocks.is_decoration(value):
					decorations += 1

		var save_started := Time.get_ticks_usec()
		var payload: Dictionary = world.to_save_data(world.spawn_position, Vector2.ZERO)
		var payload_ms := float(Time.get_ticks_usec() - save_started) / 1000.0

		var reload_ms := 0
		if key == "medium":
			var reload_started := Time.get_ticks_msec()
			world.apply_save_data(payload)
			reload_ms = Time.get_ticks_msec() - reload_started

		print(
			"%-6s %dx%d chunks: generate %4d ms | %5d blocks, %4d plants | payload %.2f ms | reload %d ms" % [
				key, dims.x, dims.y, generated_ms, int(state["non_air_blocks"]), decorations,
				payload_ms, reload_ms,
			]
		)
		var phases: Dictionary = WorldGenerator.last_profile
		print("       phases: heightmap %d ms, columns %d ms, rocks %d ms, water %d ms, trees %d ms (plant %d, seal %d, %d trees), vegetation %d ms (data %d ms)" % [
			int(phases.get("heightmap_us", 0)) / 1000, int(phases.get("columns_us", 0)) / 1000,
			int(phases.get("rocks_us", 0)) / 1000, int(phases.get("water_us", 0)) / 1000,
			int(phases.get("trees_us", 0)) / 1000, int(phases.get("trees_plant_us", 0)) / 1000,
			int(phases.get("trees_seal_us", 0)) / 1000, int(phases.get("tree_count", 0)),
			int(phases.get("vegetation_us", 0)) / 1000,
			int(phases.get("total_us", 0)) / 1000,
		])
		root.remove_child(world)
		world.free()
	quit()
