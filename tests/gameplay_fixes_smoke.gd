extends RefCounted

func run(tf: TestFramework, main: Node) -> void:
	tf.begin_suite("Gameplay fixes and pause menu")
	if DisplayServer.get_name() != "headless":
		await _render_occlusion(tf, main.get_tree())
	main.start_new_game(312)
	var tree := main.get_tree()
	var player: Player = main.player
	var world: VoxelWorld = main.world
	var hud: Hud = main.hud
	await _sprint_checks(tf, main, tree, player)
	var bag := player.survival.inventory
	bag.add("stone_axe")
	var axe_slot := _item_slot(bag, "stone_axe")
	_press_key(tree, KEY_1 + axe_slot)
	await tree.process_frame
	await tree.process_frame
	tf.equal(bag.equipped, "stone_axe", "number key equips the axe")
	tf.check(player.viewmodel._held != null and player.viewmodel._held.visible, "equipped axe is rendered")
	_check_work_poses(tf, player)
	for item: String in ["food", "water"]:
		var need := "satiety" if item == "food" else "hydration"
		var slot := _item_slot(bag, item)
		bag.select_hotbar(slot)
		player.viewmodel._process(0.3)
		var count_before := bag.count(item)
		player.survival.needs[need] = 100.0
		player.building_tool._use_active_item()
		tf.check(player.viewmodel._swing_time == 0 and bag.count(item) == count_before, "full reserve rejects use without feedback for " + item)
		player.survival.needs[need] = 30.0
		player.building_tool._use_active_item()
		player.viewmodel._process(0.05)
		var expected := "eat" if item == "food" else "drink"
		tf.check(player.viewmodel.stance == expected and player.viewmodel._equipped == item and bag.count(item) == count_before - 1, "one successful use animates the original held " + item)
	bag.select_hotbar(axe_slot)
	_press_key(tree, KEY_I)
	tf.check(main.inventory_ui.visible and player.is_viewmodel_visible(), "inventory freezes input while keeping the arm")
	main.inventory_ui.close()
	player.set_survival_mode(false)
	await tree.process_frame
	await tree.process_frame
	tf.check(player.is_viewmodel_visible() and (player.viewmodel._held == null or not player.viewmodel._held.visible), "creative keeps the arm and hides the survival tool")
	player.set_survival_mode(true)
	player.set_body_height(Player.CROUCH_HEIGHT)
	player.play_viewmodel_swing()
	await tree.process_frame
	await tree.process_frame
	tf.check(player.is_viewmodel_visible() and player.viewmodel._held != null and player.viewmodel._held.visible, "arm and axe survive mode changes and a crouching swing")

	hud.clear_notifications()
	for index in range(20):
		hud.show_notification("Equip a pickaxe first.", 0.1)
	tf.equal(hud._toast_stack.get_child_count(), 1, "repeat feedback creates exactly one card")
	hud.hide()
	hud._process(0.2)
	tf.equal(hud._toast_stack.get_child_count(), 0, "feedback expires even while HUD is hidden")
	hud.show_notification("Equip a pickaxe first.", 0.1)
	tf.equal(hud._toast_stack.get_child_count(), 0, "expired feedback is throttled")
	hud.show()
	for index in range(10):
		hud.show_notification("Message %d" % index)
	tf.equal(hud._toast_stack.get_child_count(), Hud.TOAST_LIMIT, "burst feedback obeys the rendered card limit")

	var cell := Vector3i(10, 43, 10)
	var target := cell + Vector3i.BACK
	world.set_block(cell, Blocks.DIRT)
	player.apply_saved_transform(Vector3(10.5, 43.66 - player.camera.position.y, 13.5), [])
	var eye := player.camera.global_position
	var work := HarvestAction.new()
	tf.equal(work.begin(world, bag, eye, cell), "", "dirt is harvestable")
	tf.equal(work.advance(world, bag, eye, work.duration).item, "dirt", "a dirt voxel grants one normal inventory item")
	world.set_block(cell, Blocks.DIRT)
	var full := Inventory.new(1)
	full.add("dirt", Items.DEFINITIONS.dirt.stack)
	work.begin(world, full, eye, cell)
	tf.equal(work.advance(world, full, eye, work.duration).reason, "Inventory is full.", "a full dirt stack respects bag capacity")
	tf.equal(world.get_block(cell), Blocks.DIRT, "full inventory leaves the resource in the world")
	var edit_error := bag.exchange_with_edit(
		{"dirt": 1}, {}, world.set_block.bind(Vector3i(-1, 0, 0), Blocks.DIRT, true, true)
	)
	tf.check(edit_error != "" and bag.count("dirt") == 1, "failed voxel write rolls back the bag debit")
	_press_key(tree, KEY_I)
	var inventory_ui: InventoryPanel = main.inventory_ui
	inventory_ui._slots[_item_slot(bag, "dirt")].activated.emit(_item_slot(bag, "dirt"), false, false)
	inventory_ui._slots[7].activated.emit(7, false, false)
	tf.equal(bag.slot_at(7).get("item"), "dirt", "inventory moves the stack to the chosen hotbar slot")
	inventory_ui.close()
	_press_key(tree, KEY_8)
	tf.equal(bag.active_item(), "dirt", "building item is selected by its hotbar number")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	var villager: Villager = main.npc_manager.npcs[0]
	var villager_position := villager.global_position
	villager.global_position = Vector3(target) + Vector3(0.5, 0, 0.5)
	tree.root.push_input(click)
	tf.equal([world.get_block(target), bag.count("dirt")], [Blocks.AIR, 1], "villager overlap leaves the bag and voxel intact")
	villager.global_position = villager_position
	player.apply_saved_transform(Vector3(10.5, 43.66 - player.camera.position.y, 11.5), [])
	tree.root.push_input(click)
	tf.equal([world.get_block(target), bag.count("dirt")], [Blocks.AIR, 1], "player overlap leaves the bag and voxel intact")
	player.apply_saved_transform(Vector3(10.5, 43.66 - player.camera.position.y, 13.5), [])
	tree.root.push_input(click)
	tf.equal([world.get_block(target), bag.count("dirt")], [Blocks.DIRT, 0], "right click places and spends exactly one item")
	tf.check(world.placed_resources.has(target) and not world.placed_resources[target], "paid placement is marked as recoverable")
	var free_cell := cell + Vector3i(2, 0, 0)
	world.set_block(free_cell, Blocks.DIRT, true)

	_press_key(tree, KEY_1 + axe_slot)
	var clock_before := world.clock.total_minutes
	var villager_before := villager.global_position
	var needs := player.survival.needs.duplicate()
	player.resting_on_ground = true
	_press_key(tree, KEY_ESCAPE)
	tf.check(tree.paused and main.pause_menu.visible and not player.mouse_captured, "Escape pauses the scene tree and releases the mouse")
	await tree.create_timer(0.15).timeout
	tf.equal(world.clock.total_minutes, clock_before, "world clock stops while paused")
	tf.equal(villager.global_position, villager_before, "villager physics stops while paused")
	tf.equal(player.survival.needs, needs, "needs stop while paused")
	tf.check(player.resting_on_ground, "ground rest stays suspended while paused")
	_graphics_checks(tf, main, world)
	main.pause_menu.preference_changed.emit("fps_limit", 60)
	main.pause_menu.preference_changed.emit("debug_overlay_visible", true)
	var persisted := GameSettings.new(main.settings_path)
	tf.equal(persisted.load_settings(), "", "pause settings can be reloaded")
	tf.equal([Engine.max_fps, persisted.fps_limit, persisted.debug_overlay_visible], [60, 60, true], "pause settings apply and persist")
	main.pause_menu.save_requested.emit()
	tf.check(main.pause_menu._status.text == "World saved.", "Save Game works with the tree paused")
	main.pause_menu.preference_changed.emit("fps_limit", 0)
	_press_key(tree, KEY_ESCAPE)
	tf.check(not tree.paused and not main.pause_menu.visible and player.mouse_captured, "Escape resumes and restores capture")
	tf.equal(main.reload_world(), "", "reload restores the paused save")
	tf.equal(player.survival.inventory.selected_slot, axe_slot, "active hotbar index survives save and load")
	await tree.process_frame
	tf.check(player.is_viewmodel_visible() and player.viewmodel._held != null and player.viewmodel._held.visible, "reload keeps the camera arm and equipped axe")
	bag = player.survival.inventory
	tf.equal(work.begin(world, bag, eye, target), "", "paid voxel can be harvested after reload")
	tf.equal(work.advance(world, bag, eye, work.duration).item, "dirt", "paid voxel returns the original item")
	var free_eye := eye + Vector3(2, 0, 0)
	tf.equal(work.begin(world, bag, free_eye, free_cell), "", "free creative voxel can be cleared")
	tf.equal(work.advance(world, bag, free_eye, work.duration).item, "", "free creative voxel yields no item after reload")
	tf.equal(bag.count("dirt"), 1, "mode switching and reload grant no duplicate blocks")
	_press_key(tree, KEY_ESCAPE)
	main.pause_menu.leave_requested.emit(false)
	tf.check(not tree.paused and not main.is_playing() and main.menu.visible, "return to main menu tears down the session and unpauses")

func _check_work_poses(tf: TestFramework, player: Player) -> void:
	var arm := player.viewmodel
	var work := player.building_tool.work
	var bag := player.survival.inventory
	bag.add("stone_pickaxe")
	for id: String in ["stone_axe", "stone_pickaxe", ""]:
		bag.equip(id)
		work.tool = bag.equipped
		work.duration = 2.0
		work.elapsed = 0.0
		work.active = true
		arm._process(0.016)
		# Let the hotbar-swap dip settle so the harvest beat is sampled alone.
		for _frame in range(16):
			arm._process(0.016)
		var start := arm.position
		work.elapsed += Viewmodel.HARVEST_PERIOD * 0.5
		arm._process(0.016)
		tf.check(arm.position.distance_to(start) > 0.15, "harvest advances through a visible strike with " + id)
		var cuff_end := arm._arm.to_global(Vector3.BACK * arm._arm.mesh.get_aabb().end.z)
		var camera := player.get_camera()
		tf.check(camera.unproject_position(cuff_end).y > camera.get_viewport().get_visible_rect().end.y, "sleeve continues out of frame at impact with " + id)
		var strike := arm.position
		work.elapsed += Viewmodel.HARVEST_PERIOD
		arm._process(0.016)
		tf.check(arm.position.is_equal_approx(strike), "strike repeats during the same work unit")
		player.building_tool.cancel_harvest()
		arm._process(0.016)
		tf.check(arm.position.distance_to(start) > 0.05, "release preserves strike recovery")
		arm._process(Viewmodel.SWING_DURATION)
		arm._process(0.016)
		tf.check(arm.stance not in ["mine", "chop", "punch"], "completed recovery releases the pose")
	bag.equip("stone_axe")
	bag.remove("stone_pickaxe", 1)

func _render_occlusion(tf: TestFramework, tree: SceneTree) -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(320, 180)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	tree.root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 75
	camera.near = 0.05
	viewport.add_child(camera)
	var arm := Viewmodel.new()
	camera.add_child(arm)
	arm._show_tool("stone_axe")
	arm.set_process(false)

	var wall := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(4, 4, 0.1)
	wall.mesh = box
	wall.position.z = -0.36
	var terrain := StandardMaterial3D.new()
	terrain.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	terrain.albedo_color = Color.MAGENTA
	wall.material_override = terrain
	viewport.add_child(wall)

	arm.hide()
	await RenderingServer.frame_post_draw
	var wall_only := viewport.get_texture().get_image().get_data()
	arm.show()
	await RenderingServer.frame_post_draw
	var foreground := viewport.get_texture().get_image().get_data()
	tf.check(foreground != wall_only, "arm and axe remain visible with terrain filling the camera")
	for node: Node in arm.find_children("*", "MeshInstance3D", true, false):
		var ordinary_material := terrain.duplicate() as StandardMaterial3D
		ordinary_material.albedo_color = Color.AQUA
		(node as MeshInstance3D).material_override = ordinary_material
	await RenderingServer.frame_post_draw
	tf.equal(viewport.get_texture().get_image().get_data() == wall_only, true, "ordinary world depth reproduces complete viewmodel occlusion")
	viewport.queue_free()

func _item_slot(bag: Inventory, id: String) -> int:
	for index in range(bag.capacity):
		if bag.slot_at(index).get("item") == id:
			return index
	return -1

func _sprint_checks(tf: TestFramework, main: Node, tree: SceneTree, player: Player) -> void:
	player.set_flying(true)
	Input.action_press("move_forward")
	_shift(true)
	for i in range(3):
		await tree.physics_frame
	tf.check(is_equal_approx(Vector2(player.velocity.x, player.velocity.z).length(), Player.SPRINT_SPEED), "physical Shift press produces sprint speed")
	_shift(true, true)
	OS.delay_msec(80)
	_shift(false)
	for i in range(3):
		await tree.physics_frame
	tf.check(is_equal_approx(Vector2(player.velocity.x, player.velocity.z).length(), Player.WALK_SPEED), "Shift key-up after repeat and a stalled frame restores walk speed")
	_shift(true)
	_press_key(tree, KEY_I)
	tf.check(main.inventory_ui.visible, "inventory can interrupt a held sprint")
	_shift(false)
	main.inventory_ui.close()
	for i in range(3):
		await tree.physics_frame
	tf.check(is_equal_approx(Vector2(player.velocity.x, player.velocity.z).length(), Player.WALK_SPEED), "Shift release while inventory owns focus restores walk speed")
	Input.action_release("move_forward")
	player.set_flying(false)

func _shift(pressed: bool, repeated := false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = KEY_SHIFT
	event.keycode = KEY_SHIFT
	event.shift_pressed = pressed
	event.pressed = pressed
	event.echo = repeated
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _graphics_checks(tf: TestFramework, main: Node, world: VoxelWorld) -> void:
	var clock_before := world.clock.total_minutes
	var sun := world.get_node("Sun") as DirectionalLight3D
	world.clock.set_time(15, 0)
	world.update_daylight()
	main.pause_menu._graphics.select(GameSettings.GRAPHICS_PRESETS.find("low"))
	main.pause_menu._graphics.item_selected.emit(main.pause_menu._graphics.selected)
	tf.check(not sun.visible and not sun.shadow_enabled and main.pause_menu._shadows.disabled, "Low disables scene sunlight and shadows immediately")
	main.pause_menu._graphics.select(GameSettings.GRAPHICS_PRESETS.find("medium"))
	main.pause_menu._graphics.item_selected.emit(main.pause_menu._graphics.selected)
	tf.check(sun.visible and sun.shadow_enabled and not main.pause_menu._shadows.disabled, "Medium lights and shadows apply in the paused scene")
	var env := world._environment_node.environment
	var sky := env.sky.sky_material as ShaderMaterial
	tf.check(sky != null and env.fog_enabled, "Medium creates a celestial sky and enables distance fog")
	main.pause_menu._effect_buttons["wind"].button_pressed = false
	tf.equal(world._plant_material.get_shader_parameter("wind_strength"), 0.0, "wind toggle anchors all vegetation vertices")
	main.pause_menu._effect_buttons["wind"].button_pressed = true
	main.pause_menu._effect_buttons["clouds"].button_pressed = false
	tf.check(sky.get_shader_parameter("cloud_cover") < 0.0, "cloud override clears the sky layer")
	main.pause_menu._effect_buttons["clouds"].button_pressed = true
	var medium_distance := sun.directional_shadow_max_distance
	main.pause_menu._graphics.select(GameSettings.GRAPHICS_PRESETS.find("high"))
	main.pause_menu._graphics.item_selected.emit(main.pause_menu._graphics.selected)
	tf.check(sun.directional_shadow_max_distance > medium_distance, "High extends the directional shadow range")
	main.pause_menu._shadows.button_pressed = false
	tf.check(sun.visible and not sun.shadow_enabled, "shadow override preserves direct sunlight")
	main.pause_menu._shadows.button_pressed = true
	var afternoon_rotation := sun.rotation
	var afternoon_color := sun.light_color
	world.clock.set_time(17, 25)
	world.update_daylight()
	tf.check(sun.rotation != afternoon_rotation and sun.light_color.r > sun.light_color.b and sun.light_color.b < afternoon_color.b, "sun moves and warms toward sunset")
	world.clock.set_time(0, 0)
	world.update_daylight()
	tf.check(not sun.visible and not sun.shadow_enabled and world._environment_node.environment.ambient_light_energy > 0.0, "night retains ambient light and stops drawing shadows")
	tf.check(sky.get_shader_parameter("daylight") == 0.0, "midnight exposes stars and moon")
	world.clock.total_minutes = clock_before
	world.update_daylight()
	main.pause_menu._graphics.select(GameSettings.GRAPHICS_PRESETS.find("medium"))
	main.pause_menu._graphics.item_selected.emit(main.pause_menu._graphics.selected)

func _press_key(tree: SceneTree, key: int) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.pressed = true
	tree.root.push_input(event)
	event = InputEventKey.new()
	event.physical_keycode = key
	tree.root.push_input(event)
