extends SceneTree
## Windowed, repeatable sorting/flow capture. Not part of the test suite.
##   godot --path godot --script res://tests/water_sort_capture.gd
##
## Builds a waterfall in front of a pool, a second sheet behind it and a chunk
## boundary through the overlap, then orbits the scene at three heights. Frames
## land in the ignored .godot cache so they can be turned into a camera sweep.
## A fixed view is also captured over time to check shader animation.

const CENTER := Vector3(16.5, 15.0, 10.5)

func _initialize() -> void:
	call_deferred("capture")

func capture() -> void:
	var world: VoxelWorld = load("res://scenes/world.tscn").instantiate()
	root.add_child(world)
	world.generate(1, 2, 2, true)
	world.simulation_paused = true
	_build_scene(world)
	world.rebuild_all()

	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	camera.fov = 65.0

	var heights := [13.0, 18.0, 24.0]
	var index := 0
	for height: float in heights:
		for step in range(8):
			var angle := TAU * float(step) / 8.0
			var offset := Vector3(cos(angle), 0.0, sin(angle)) * 10.0
			camera.position = CENTER + offset + Vector3.UP * (height - CENTER.y)
			camera.look_at(CENTER)
			await process_frame
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("res://.godot/water-sort-%02d.png" % index)
			index += 1

	# Fixed view over time: six frames spaced 400 ms apart show surface motion.
	camera.position = CENTER + Vector3(-8.0, 3.0, 9.0)
	camera.look_at(CENTER + Vector3.UP * 0.5)
	await process_frame
	for step in range(6):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/water-motion-%02d.png" % step)
		for frame in range(24):
			await process_frame

	# Wide view: report rendered frame intervals for the overlap.
	camera.position = CENTER + Vector3(12.0, 5.0, 12.0)
	camera.look_at(CENTER)
	await process_frame
	var started := Time.get_ticks_usec()
	for frame in range(120):
		await process_frame
	var elapsed := Time.get_ticks_usec() - started
	print("Wide water view: %.2f ms/frame over 120 frames" % (float(elapsed) / 120000.0))
	print("Captured %d orbit views and 6 motion frames in .godot/" % index)
	world.queue_free()
	camera.queue_free()
	await process_frame
	quit()

func _build_scene(world: VoxelWorld) -> void:
	var edits: Array = []
	# Open a clear volume so the scene is visible instead of embedded in hills.
	var width := world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth := world.chunks_z * WorldConfig.CHUNK_SIZE
	for x in range(width):
		for z in range(depth):
			for y in range(13, WorldConfig.WORLD_HEIGHT):
				edits.append({"position": Vector3i(x, y, z), "block": Blocks.AIR})
	var full := Blocks.flowing_water_id(8)
	# Stone basin with a lip at the chunk boundary x = 16.
	for x in range(4, 28):
		for z in range(4, 18):
			edits.append({"position": Vector3i(x, 11, z), "block": Blocks.STONE})
			edits.append({"position": Vector3i(x, 12, z), "block": Blocks.STONE})
	# Receiving pool in front of the fall.
	for x in range(6, 15):
		for z in range(7, 16):
			edits.append({"position": Vector3i(x, 13, z), "block": Blocks.SPRING})
	# Curtain over the lip, crossing x = 16, with a source at the top.
	for y in range(14, 19):
		for x in range(15, 18):
			for z in range(9, 13):
				edits.append({"position": Vector3i(x, y, z), "block": full})
	for z in range(9, 13):
		edits.append({"position": Vector3i(16, 19, z), "block": Blocks.SPRING})
	# A second sheet behind the fall, also crossing the chunk boundary.
	for y in range(15, 18):
		for z in range(5, 8):
			edits.append({"position": Vector3i(20, y, z), "block": full})
	for z in range(5, 8):
		edits.append({"position": Vector3i(20, 18, z), "block": Blocks.SPRING})
	if not world.set_blocks(edits):
		push_warning("capture scene edits were rejected")
