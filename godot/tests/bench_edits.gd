extends SceneTree
## Manual benchmark (not part of the automated suite):
##   godot --headless --path godot --script res://tests/bench_edits.gd
##
## Measures the CPU cost of the edit pipeline: mesh generation, mesh assignment
## and collision shape creation. Headless uses the dummy renderer but the
## physics server and GDScript work are real, so the numbers are representative
## for comparisons between builds.

const EDITS := 30

func _initialize() -> void:
	_run()

func _run() -> void:
	var world = load("res://scenes/world.tscn").instantiate()
	root.add_child(world)
	world.generate(2026, 4, 4)
	await process_frame

	var interior := Vector3i(8, 30, 8)
	var border := Vector3i(15, 30, 8)

	print("=== interior edits (no neighbour rebuild) ===")
	_measure(world, interior)
	print("=== border edits (neighbour rebuild) ===")
	_measure(world, border)
	print("=== decoration edit (vegetation only) ===")
	_measure_decoration(world)
	print("=== structure placement (shelter) ===")
	_measure_structure(world)
	print("=== pickup / inventory transaction ===")
	_measure_pickup(world)

	# Verify the profiler path matches the independent measurement.
	var stats: Dictionary = world.edit_profiler.get_stats()
	print("PROFILER last=%.2fms avg=%.2fms worst=%.2fms build=%.2fms assign=%.2fms collision=%.2fms veg=%.2fms chunks=%.2f pickup(last)=%.2fms" % [
		stats["last_ms"], stats["average_ms"], stats["worst_ms"],
		stats["mesh_build_ms"], stats["mesh_assign_ms"], stats["collision_ms"],
		stats["vegetation_ms"], stats["chunks"], stats["pickup_last_ms"],
	])
	quit()

func _measure(world, position: Vector3i) -> void:
	world.edit_profiler.clear()
	var worst := 0
	var total := 0
	for i in range(EDITS):
		var started := Time.get_ticks_usec()
		world.set_block(position, Blocks.STONE if i % 2 == 0 else Blocks.AIR)
		var elapsed := Time.get_ticks_usec() - started
		total += elapsed
		worst = maxi(worst, elapsed)
	var stats: Dictionary = world.edit_profiler.get_stats()
	print("  avg %.2f ms   worst %.2f ms   build %.2f ms   assign %.2f ms   collision %.2f ms   veg %.2f ms   chunks/edit %.2f" % [
		float(total) / float(EDITS) / 1000.0,
		float(worst) / 1000.0,
		stats["mesh_build_ms"], stats["mesh_assign_ms"], stats["collision_ms"],
		stats["vegetation_ms"], stats["chunks"],
	])

func _measure_decoration(world) -> void:
	var cell := Vector3i(-1, -1, -1)
	for chunk: Chunk in world.chunks.values():
		for y in range(chunk.get_max_non_air_y() + 1):
			for z in range(WorldConfig.CHUNK_SIZE):
				for x in range(WorldConfig.CHUNK_SIZE):
					if chunk.get_block(Vector3i(x, y, z)) == Blocks.BUSH:
						cell = WorldConfig.chunk_origin(chunk.chunk_pos) + Vector3i(x, y, z)
						break
				if cell.x >= 0:
					break
			if cell.x >= 0:
				break
		if cell.x >= 0:
			break
	if cell.x < 0:
		print("  no bush found")
		return
	world.edit_profiler.clear()
	var started := Time.get_ticks_usec()
	world.set_block(cell, Blocks.AIR)
	var removed_us := Time.get_ticks_usec() - started
	started = Time.get_ticks_usec()
	world.set_block(cell, Blocks.BUSH)
	var restored_us := Time.get_ticks_usec() - started
	var stats: Dictionary = world.edit_profiler.get_stats()
	print("  remove %.2f ms, restore %.2f ms; mesh chunks/edit %.1f, build %.2f ms, collision %.2f ms, vegetation last %.2f ms" % [
		float(removed_us) / 1000.0, float(restored_us) / 1000.0, stats["chunks"],
		stats["mesh_build_ms"], stats["collision_ms"], stats["last_vegetation_ms"],
	])

func _measure_structure(world) -> void:
	world.edit_profiler.clear()
	var origin := Vector3i(40, 30, 40)
	var result: Dictionary = world.place_structure("shelter", origin, 0)
	var stats: Dictionary = world.edit_profiler.get_stats()
	print("  ok=%s cells=%d   %.2f ms   build %.2f ms   assign %.2f ms   collision %.2f ms   chunks %d" % [
		str(result["ok"]), int(result.get("cells", 0)),
		stats["last_ms"], stats["last_mesh_build_ms"], stats["last_mesh_assign_ms"],
		stats["last_collision_ms"], stats["last_chunks"],
	])

func _measure_pickup(world) -> void:
	world.edit_profiler.clear()
	var cell := Vector3i(10, 40, 10)
	world.set_block(cell, Blocks.AIR)
	world.spawn_drop(cell, "dirt", 5)
	var node = world.drops.get(cell)
	if node != null:
		node.scale = Vector3.ONE
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	var started := Time.get_ticks_usec()
	world.collect_near(Vector3(cell) + Vector3(0.5, 0.0, 0.5), bag)
	var elapsed := Time.get_ticks_usec() - started
	var stats: Dictionary = world.edit_profiler.get_stats()
	print("  collect %d units in %.2f ms (profiler last %.2f ms, avg %.2f ms)" % [
		bag.count("dirt"), float(elapsed) / 1000.0,
		stats["pickup_last_ms"], stats["pickup_average_ms"],
	])
