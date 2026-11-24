extends SceneTree
## Graphical pose inspection. PNGs are written under .godot/.

func _initialize() -> void:
	call_deferred("_capture")

func _capture() -> void:
	var main = preload("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	main.start_new_game(2026, false, "small")
	for frame in range(8):
		await physics_frame
	var player: Player = main.player
	var arm := player.viewmodel
	var tool := player.building_tool
	var bag := player.survival.inventory
	var world: VoxelWorld = main.world
	var cell := Vector3i(player.position.floor()) + Vector3i(0, 1, -3)
	world.set_block(cell, Blocks.WOOD)
	player.camera.look_at(Vector3(cell) + Vector3.ONE * 0.5)
	paused = true
	bag.select_hotbar(7)
	arm.play_swing()
	arm._process(Viewmodel.IMPACT_TIME)
	await _save("punch")
	bag.add("stone_axe")
	bag.equip("stone_axe")
	var eye := player.camera.global_position
	if tool.work.begin(world, bag, eye, cell) != "":
		quit(1)
		return
	arm._process(Viewmodel.EQUIP_TIME)
	tool.work.remaining -= Viewmodel.IMPACT_TIME
	arm._process(0)
	await _save("harvest")
	tool.work.advance(world, bag, eye, tool.work.remaining, true)
	arm._process(Viewmodel.SWING_DURATION)
	paused = false
	if world.drops.is_empty():
		quit(1)
		return
	var landing: Vector3i = world.drops.keys()[0]
	var pile: Sprite3D = world.drops[landing]
	while pile.scale.x < 0.99:
		await process_frame
	paused = true
	for index in range(3):
		world.spawn_drop(landing + Vector3i(index - 1, 0, -1), ["water", "food", "stone"][index])
	paused = false
	await create_timer(0.22).timeout
	paused = true
	await _save("drop")
	world.collect_near(Vector3(landing), bag)
	if world.drops.has(landing):
		quit(1)
		return
	paused = false
	await create_timer(0.04).timeout
	paused = true
	await _save("pickup")
	for id: String in ["food", "water"]:
		for slot in range(Inventory.HOTBAR_SIZE):
			if bag.slot_at(slot).get("item") == id:
				bag.select_hotbar(slot)
				break
		player.survival.needs.satiety = 30.0
		player.survival.needs.hydration = 30.0
		tool._use_active_item()
		arm._process(Viewmodel.IMPACT_TIME)
		await _save(id)
	bag.add("stone_pickaxe")
	bag.equip("stone_pickaxe")
	arm._process(Viewmodel.EQUIP_TIME)
	await _save("pickaxe")
	var workers: Array = main.npc_manager.npcs
	main.hud.hide()
	arm.hide()
	workers[2].hide()
	for index in range(2):
		var npc: Villager = workers[index]
		npc.position = player.position + Vector3(-0.8 + index * 1.6, 0, -3)
		npc.look_at(Vector3(player.position.x, npc.position.y, player.position.z))
		npc.model.show_tool(["stone_axe", "stone_pickaxe"][index])
		npc.model.animate(0.13, false, 0, ["wood", "stone"][index])
	await _save("villagers")
	quit()

func _save(label: String) -> void:
	await RenderingServer.frame_post_draw
	var path := "res://.godot/polish-%s.png" % label
	print(path, " ", root.get_texture().get_image().save_png(path))
