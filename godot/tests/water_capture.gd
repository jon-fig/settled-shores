extends SceneTree
## Windowed visual evidence; output stays in the ignored Godot cache.
func _initialize() -> void:
	call_deferred("capture")

func capture() -> void:
	var world: VoxelWorld = load("res://scenes/world.tscn").instantiate()
	root.add_child(world)
	world.generate(4242, 4, 4, true)
	world.simulation_paused = true
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	for id in [Blocks.SPRING, Blocks.SNOW]:
		var target := Vector3.ZERO
		for chunk: Chunk in world.chunks.values():
			for i in range(chunk.blocks.size()):
				if chunk.blocks[i] == id:
					var local := Vector3i(i % 16, i / 256, (i / 16) % 16)
					var cell := WorldConfig.chunk_origin(chunk.chunk_pos) + local
					if cell.x > 8 and cell.x < 56 and cell.z > 8 and cell.z < 56 and world.get_block(cell + Vector3i.UP) == Blocks.AIR:
						target = Vector3(cell) + Vector3.ONE * 0.5
						break
			if target != Vector3.ZERO:
				break
		camera.position = target + Vector3(5, 6, 7)
		camera.look_at(target)
		await process_frame
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/water-review-%d.png" % id)
		print("Captured block %d at %s" % [id, target])
	var started := Time.get_ticks_usec()
	for frame in range(120):
		await process_frame
	print("Stationary capture: %.2f ms/frame" % (float(Time.get_ticks_usec() - started) / 120000.0))
	world.queue_free()
	camera.queue_free()
	await process_frame
	quit()
