extends SceneTree
## Manual comparison capture for the default natural-world islands.
const CASES := [1111, 7777, 31337]
func _initialize() -> void:
	call_deferred("_capture")
func _capture() -> void:
	for seed in CASES:
		var world: VoxelWorld = load("res://scenes/world.tscn").instantiate()
		root.add_child(world)
		world.generation_version = WorldGenerator.NATURAL_VERSION
		world.generate(seed, 6, 6, true)
		var environment := WorldGenerator.last_environment
		var palette: Array = environment.palette
		for biome: int in environment.biomes:
			assert(String(BiomeClimate.DEFINITIONS[biome].id) in palette, "Only palette biomes appear")
		for edge in range(96):
			for cell in [Vector2i(edge, 0), Vector2i(edge, 95), Vector2i(0, edge), Vector2i(95, edge)]:
				assert(environment.water.has(cell), "Island boundary must be ocean")
		var map_path := "res://.godot/island-map-%d.svg" % seed
		BiomeMap.export_svg(WorldGenerator.last_environment, world.spawn_position, map_path)
		if DisplayServer.get_name() != "headless":
			var camera := Camera3D.new()
			root.add_child(camera)
			camera.current = true
			camera.position = Vector3(48, 90, 145)
			camera.look_at(Vector3(48, 14, 48))
			await process_frame
			await process_frame
			await RenderingServer.frame_post_draw
			var image_path := "res://.godot/island-view-%d.png" % seed
			root.get_texture().get_image().save_png(image_path)
			print("Prototype view: %s" % image_path)
			camera.queue_free()
		print("Prototype seed %d: %s" % [seed, map_path])
		world.queue_free()
		await process_frame
	quit()
