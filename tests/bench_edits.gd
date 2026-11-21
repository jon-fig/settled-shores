extends SceneTree
## Manual benchmark (not part of the automated suite):
##   godot --headless --path . --script res://tests/bench_edits.gd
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
	print("=== structure placement (shelter) ===")
	_measure_structure(world)

	# Verify the profiler path matches the independent measurement.
	var stats: Dictionary = world.edit_profiler.get_stats()
	print("PROFILER last=%.2fms avg=%.2fms worst=%.2fms mesh=%.2fms collision=%.2fms chunks=%.2f" % [
		stats["last_ms"], stats["average_ms"], stats["worst_ms"],
		stats["mesh_ms"], stats["collision_ms"], stats["chunks"],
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
	print("  avg %.2f ms   worst %.2f ms   mesh %.2f ms   collision %.2f ms   chunks/edit %.2f" % [
		float(total) / float(EDITS) / 1000.0,
		float(worst) / 1000.0,
		stats["mesh_ms"], stats["collision_ms"], stats["chunks"],
	])

func _measure_structure(world) -> void:
	world.edit_profiler.clear()
	var origin := Vector3i(40, 30, 40)
	var result: Dictionary = world.place_structure("shelter", origin, 0)
	var stats: Dictionary = world.edit_profiler.get_stats()
	print("  ok=%s cells=%d   %.2f ms   mesh %.2f ms   collision %.2f ms   chunks %d" % [
		str(result["ok"]), int(result.get("cells", 0)),
		stats["last_ms"], stats["last_mesh_ms"], stats["last_collision_ms"], stats["last_chunks"],
	])
