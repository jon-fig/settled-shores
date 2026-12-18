extends SceneTree

## Windowed agriculture capture. Not part of the test suite.
##   godot --path godot --script res://tests/agri_capture.gd
## Writes ignored screenshots into .godot/agri-*.png.

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	main.save_path = "user://agri_capture_save.json"
	main.display = DisplaySettings.new("user://agri_capture_display.cfg")
	main.settings_path = "user://agri_capture_settings.cfg"
	root.add_child(main)
	main.start_new_game(4242)
	for frame in range(5):
		await process_frame

	var world: VoxelWorld = main.world
	var base := Vector3i(floori(main.player.global_position.x) + 2, 20, floori(main.player.global_position.z) + 2)
	_build_farm(world, base)
	for frame in range(10):
		await process_frame

	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	camera.fov = 60.0
	camera.position = Vector3(base) + Vector3(4.0, 8.0, 9.0)
	camera.look_at(Vector3(base) + Vector3(1.5, 0.5, 1.0))
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://.godot/agri-crops-stages.png")

	# First-person presentation of bare hands, hoe and both bucket states.
	camera.queue_free()
	await process_frame
	var bag: Inventory = main.player.survival.inventory
	bag.add("stone_hoe")
	bag.add("bucket_empty")
	bag.add("bucket_water")
	var items := ["", "stone_hoe", "bucket_empty", "bucket_water"]
	for index in range(items.size()):
		var item: String = items[index]
		if item == "":
			var empty_slot := 0
			for slot in range(Inventory.HOTBAR_SIZE):
				if bag.slot_at(slot).is_empty():
					empty_slot = slot
					break
			bag.select_hotbar(empty_slot)
		else:
			for slot in range(Inventory.HOTBAR_SIZE):
				if bag.slot_at(slot).get("item", "") == item:
					bag.select_hotbar(slot)
					break
		for frame in range(4):
			await process_frame
		await RenderingServer.frame_post_draw
		var view_name: String = item if item != "" else "bare_hands"
		root.get_texture().get_image().save_png("res://.godot/agri-view-%s.png" % view_name)

	print("Captured crop stages and four first-person views in .godot/agri-*.png")
	main.queue_free()
	await process_frame
	quit()

func _build_farm(world: VoxelWorld, base: Vector3i) -> void:
	var clear: Array = []
	for x in range(base.x - 2, base.x + 11):
		for z in range(base.z - 2, base.z + 11):
			for y in range(base.y, base.y + 6):
				clear.append({"position": Vector3i(x, y, z), "block": Blocks.AIR})
	world.set_blocks(clear)
	for x in range(base.x - 2, base.x + 11):
		for z in range(base.z - 2, base.z + 11):
			world.set_block(Vector3i(x, base.y - 1, z), Blocks.GRASS)
	var rules: Array = Crops.TYPES.values()
	var crops: Array[int] = []
	for rule: Dictionary in rules:
		crops.append(int(rule["block"]))
	var stages := [0, 1, 2, 3]
	for column in range(4):
		for stage in range(4):
			var soil := base + Vector3i(column * 2, 0, stage * 2)
			for dx in range(2):
				for dz in range(2):
					var cell := soil + Vector3i(dx, 0, dz)
					world.set_block(cell, Blocks.FARMLAND)
					world.set_block(cell + Vector3i.UP, crops[column])
					var plot: Agriculture.Plot = world.farm.plots.get(cell)
					if plot != null:
						var rule: Dictionary = Crops.TYPES[Crops.from_block(crops[column])]
						plot.growth = float(rule["minutes"]) * float(stages[stage]) / 3.0
						plot.moisture = Agriculture.MOIST_MINUTES if column % 2 == 0 else 0.0
	for frame in range(6):
		world.farm.flush_visuals(16)
