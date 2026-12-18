extends RefCounted

func run(tf: TestFramework, main: Node) -> void:
	tf.begin_suite("Inventory crafting, legacy table and format migration")
	main.start_new_game(313)
	var tree := main.get_tree()
	var player: Player = main.player
	var world: VoxelWorld = main.world
	var ui: InventoryPanel = main.inventory_ui
	var bag := player.survival.inventory
	tf.equal(bag.capacity, 24, "player has eight hotbar and sixteen backpack slots")
	_wheel(tree, MOUSE_BUTTON_WHEEL_UP)
	tf.equal(bag.selected_slot, 7, "wheel up wraps from slot one to slot eight")
	_wheel(tree, MOUSE_BUTTON_WHEEL_DOWN)
	tf.equal(bag.selected_slot, 0, "wheel down wraps from slot eight to slot one")
	_key(tree, KEY_8)
	tf.equal(bag.active_item(), "", "number key selects an empty slot")
	var clock_before := world.clock.total_minutes
	_key(tree, KEY_I)
	await tree.process_frame
	await tree.process_frame
	tf.check(ui.visible and not player.is_controlling(), "inventory takes input ownership")
	tf.check(world.clock.total_minutes > clock_before, "world clock advances while the inventory is open")
	_wheel(tree, MOUSE_BUTTON_WHEEL_DOWN)
	_key(tree, KEY_1)
	tf.equal(bag.selected_slot, 7, "inventory isolates wheel and key selection")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	click.position = ui._slots[0].get_global_rect().get_center()
	click.global_position = click.position
	click.button_mask = MOUSE_BUTTON_MASK_RIGHT
	if DisplayServer.get_name() != "headless":
		# The Windows GUI hit test uses the platform pointer position.
		await tree.create_timer(0.15).timeout
		tree.root.warp_mouse(click.position)
		await tree.create_timer(0.05).timeout
	var motion := InputEventMouseMotion.new()
	motion.position = click.position
	tree.root.push_input(motion, true)
	var release := click.duplicate() as InputEventMouseButton
	release.pressed = false
	release.button_mask = 0
	tree.root.push_input(release, true)
	if DisplayServer.get_name() != "headless":
		await tree.process_frame
	tree.root.push_input(click, true)
	if DisplayServer.get_name() != "headless" and bag.cursor_stack().is_empty():
		# Allow the viewport to finish updating GUI focus after the injected motion.
		await tree.process_frame
		tree.root.push_input(click, true)
	tree.root.push_input(release, true)
	tf.equal(bag.cursor_stack().get("count"), 1, "mouse click on a real grid slot picks up half")
	_key(tree, KEY_ESCAPE)
	tf.equal([bag.count("food"), bag.cursor_stack().is_empty(), player.is_controlling()], [2, true, true], "closing inventory returns held item and restores gameplay")

	_key(tree, KEY_ESCAPE)
	_wheel(tree, MOUSE_BUTTON_WHEEL_DOWN)
	tf.equal(bag.selected_slot, 7, "wheel is ignored while paused")
	_key(tree, KEY_ESCAPE)

	bag.add("stone", 7)
	bag.add("stick", 2)
	_key(tree, KEY_I)
	ui.select_recipe("stone_pickaxe")
	tf.check(not ui._craft_button.disabled, "inventory recipe book enables tool crafting without a table")
	ui._craft()
	ui.advance_craft(SurvivalBalance.craft_seconds("stone_pickaxe") + 0.1)
	tf.equal(bag.count("stone_pickaxe"), 1, "tool recipe crafts directly in the inventory")
	ui.close()
	bag.add("crafting_table") # legacy inventory fixture; no longer a recipe

	var table_slot := -1
	for index in range(Inventory.HOTBAR_SIZE):
		if bag.slot_at(index).get("item") == "crafting_table":
			table_slot = index
			break
	_key(tree, KEY_1 + table_slot)
	var support := Vector3i(10, 42, 10)
	var table_cell := support + Vector3i.BACK
	world.set_block(support, Blocks.DIRT)
	player.apply_saved_transform(Vector3(10.5, 42.55 - player.camera.position.y, 13.5), [])
	var use := InputEventMouseButton.new()
	use.button_index = MOUSE_BUTTON_RIGHT
	use.pressed = true
	tree.root.push_input(use)
	tf.equal([world.get_block(table_cell), bag.count("crafting_table")], [Blocks.CRAFTING_TABLE, 0], "table placement consumes the selected item")
	bag.add("stone", 3)
	bag.add("stick", 2)
	_key(tree, KEY_E)
	tf.check(not ui.visible, "legacy placed table no longer opens a crafting station")
	_key(tree, KEY_I)
	ui.select_recipe("stone_pickaxe")
	tf.check(not ui._craft_button.disabled, "crafting remains available without targeting a table")
	ui._craft()
	ui.advance_craft(SurvivalBalance.craft_seconds("stone_pickaxe") + 0.1)
	tf.equal(bag.count("stone_pickaxe"), 2, "inventory crafting spends ingredients and adds a tool")
	bag.click_slot(0)
	tf.equal(main.save_world(), "", "save while holding a stack snapshots the complete layout")
	ui.close()
	tf.equal(main.reload_world(), "", "ordered inventory and placed table round trip")
	bag = player.survival.inventory
	tf.equal([bag.count("food"), bag.count("stone_pickaxe"), world.get_block(table_cell), bag.count("crafting_table")], [2, 2, Blocks.CRAFTING_TABLE, 0], "reload retains inventory, legacy table item use and placed block")
	tf.check(bag.cursor_stack().is_empty(), "reload starts with the cursor settled")

	player.apply_saved_transform(Vector3(10.5, 42.55 - player.camera.position.y, 13.5), [])
	_key(tree, KEY_E)
	_key(tree, KEY_I)
	bag.add("stone", 3)
	bag.add("stick", 2)
	ui.select_recipe("stone_axe")
	tf.check(not ui._craft_button.disabled, "reloaded inventory recipes remain directly craftable")
	world.remove_block(table_cell)
	tf.check(not ui._craft_button.disabled, "removing the legacy table does not affect crafting")
	var before := bag.save_data()
	ui._craft()
	ui.advance_craft(SurvivalBalance.craft_seconds("stone_axe") + 0.1)
	tf.check(bag.save_data() != before, "inventory recipe crafts without any station")
	ui.close()

	var legacy := world.to_save_data(player.position, player.get_look_angles(), player.survival)
	legacy.format_version = 3
	legacy.player.survival.inventory = {
		"stacks": [{"item": "food", "count": 9}, {"item": "stone_axe", "count": 1}],
		"equipped": "stone_axe",
	}
	legacy.player.hotbar = ["", "", "", "", "", "", "food", "stone_axe"]
	tf.equal(SaveManager.write_payload(legacy, main.save_path), "", "write isolated format three fixture")
	tf.equal(main.reload_world(), "", "normal reload accepts the format three fixture")
	bag = player.survival.inventory
	tf.equal([bag.slot_at(6).count, bag.selected_slot, bag.equipped], [9, 7, "stone_axe"], "legacy quantities and tool migrate to assigned real slots")
	tf.equal(main.save_world(), "", "migrated session writes the current format")
	tf.equal(SaveManager.load_file(main.save_path).data.format_version, 4, "migrated save advances to format four")

func _key(tree: SceneTree, key: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.pressed = true
	tree.root.push_input(event)
	event = InputEventKey.new()
	event.physical_keycode = key
	tree.root.push_input(event)

func _wheel(tree: SceneTree, button: MouseButton) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = true
	tree.root.push_input(event)
