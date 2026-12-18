extends SceneTree
## Manual benchmark for the gameplay runtime rebuild queue:
##   godot --headless --path godot --script res://tests/bench_runtime_rebuilds.gd

const EDITS := 30

func _initialize() -> void:
	var world := load("res://scenes/world.tscn").instantiate() as VoxelWorld
	root.add_child(world)
	world.generate(2026, 4, 4)
	world.defer_runtime_rebuilds = true
	await process_frame

	_measure(world, Vector3i(8, 30, 8), "interior")
	world.finish_runtime_rebuilds()
	_measure(world, Vector3i(15, 30, 8), "border")
	world.finish_runtime_rebuilds()
	quit()

func _measure(world: VoxelWorld, position: Vector3i, label: String) -> void:
	var samples: Array[int] = []
	var worst := 0
	var total := 0
	for index in range(EDITS):
		var started := Time.get_ticks_usec()
		world.set_block(position, Blocks.STONE if index % 2 == 0 else Blocks.AIR)
		var elapsed := Time.get_ticks_usec() - started
		samples.append(elapsed)
		total += elapsed
		worst = maxi(worst, elapsed)
	samples.sort()
	var pending := world.pending_runtime_rebuilds()
	var settle_started := Time.get_ticks_usec()
	world.finish_runtime_rebuilds()
	var settle_us := Time.get_ticks_usec() - settle_started
	var p95_index := mini(samples.size() - 1, ceili(samples.size() * 0.95) - 1)
	print("%s edits: avg=%.3fms p95=%.3fms worst=%.3fms pending=%d settle=%.3fms" % [
		label, float(total) / EDITS / 1000.0, float(samples[p95_index]) / 1000.0,
		float(worst) / 1000.0, pending, float(settle_us) / 1000.0,
	])
