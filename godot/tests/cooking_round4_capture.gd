extends SceneTree
## Windowed Round 5 walkthrough and bounded Compatibility timing sample.
## Run: godot --path godot --resolution 1280x720 --windowed --script res://tests/cooking_round4_capture.gd

const OUT_BASE := "res://.godot/final-stabilization"
const WARMUP_FRAMES := 120
const SAMPLE_FRAMES := 180

var main
var _shots: Array[String] = []
var _capture_size := Vector2i.ZERO
var _out_dir := ""
var _save_path := ""
var _settings_path := ""
var _shutting_down := false

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		_fail("This capture requires a windowed Compatibility renderer.")
		return
	var fullscreen := OS.get_cmdline_user_args().has("--capture-fullscreen")
	if fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	else:
		DisplayServer.window_set_position(Vector2i.ZERO)
	_out_dir = OUT_BASE.path_join("fullscreen" if fullscreen else "windowed")
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out_dir))
	print("CAPTURE_OUTPUT %s" % ProjectSettings.globalize_path(_out_dir))
	_save_path = "user://round5_capture_save_%d.json" % OS.get_process_id()
	_settings_path = "user://round5_capture_settings_%d.cfg" % OS.get_process_id()
	main = preload("res://scenes/main.tscn").instantiate()
	main.save_path = _save_path
	main.settings_path = _settings_path
	root.add_child(main)
	await process_frame
	main.start_new_game(2026, false, "small")
	var waited := 0
	while waited < 1200:
		if (main.world != null and main.player != null and not main.world.is_preparing()
			and main.player.controls_active):
			break
		await process_frame
		waited += 1
	var world: VoxelWorld = main.world
	var player: Player = main.player
	if world == null or player == null or world.is_preparing() or not player.controls_active:
		_fail("The game session did not become ready.")
		return
	await _frames(30)
	var bag: Inventory = player.survival.inventory
	if not await _walkthrough_exchange(player, bag):
		return
	bag.add("plank", 2)
	await _press_key(KEY_I)
	if not main.inventory_ui.visible:
		_fail("The inventory did not open through its player key.")
		return
	await _click_inventory_recipe("wooden_bowl")
	await _click_control(main.inventory_ui._craft_button)
	await _frames(2)
	await _capture("01_bowl_crafting.png")
	await _wait_seconds(5.0)
	if bag.count("wooden_bowl") != 2:
		_fail("The inventory crafting path did not produce two bowls.")
		return
	await _press_key(KEY_I)

	var furnace_cell: Vector3i = _free_cell(world, player, [])
	if furnace_cell == Vector3i(-1, -1, -1):
		_fail("Could not place a furnace for the walkthrough.")
		return
	if bag.add("furnace", 1) != "":
		_fail("Could not prepare the furnace item for the player placement walkthrough.")
		return
	var furnace_item_slot := _find_inventory_slot(bag, "furnace")
	if furnace_item_slot < 0:
		_fail("The placed furnace item could not be found in the player inventory.")
		return
	if furnace_item_slot >= Inventory.HOTBAR_SIZE:
		var empty_hotbar := -1
		for index in range(Inventory.HOTBAR_SIZE):
			if bag.slot_at(index).is_empty():
				empty_hotbar = index
				break
		if empty_hotbar < 0:
			_fail("No hotbar slot is available for the furnace placement.")
			return
		bag.click_slot(furnace_item_slot)
		bag.click_slot(empty_hotbar)
		furnace_item_slot = empty_hotbar
	bag.select_hotbar(furnace_item_slot)
	player.set_mouse_captured(true)
	player.camera.look_at(Vector3(furnace_cell) + Vector3(0.5, -0.12, 0.5))
	await _frames(2)
	var place_hit := world.raycast_blocks(player.camera.global_position, -player.camera.global_basis.z, 6.0, true)
	if place_hit.get("position", Vector3i(-1, -1, -1)) != furnace_cell + Vector3i.DOWN or place_hit.get("normal") != Vector3i.UP:
		_fail("The Compatibility walkthrough could not aim at the first furnace support cell: %s" % place_hit)
		return
	world.profiler.set_enabled(true)
	var cold_start_us := Time.get_ticks_usec()
	var place_click := InputEventMouseButton.new()
	place_click.button_index = MOUSE_BUTTON_RIGHT
	place_click.pressed = true
	Input.parse_input_event(place_click)
	await process_frame
	var cold_until_next_frame_us := Time.get_ticks_usec() - cold_start_us
	place_click.pressed = false
	Input.parse_input_event(place_click)
	await process_frame
	if not world.stations.has_station(furnace_cell) or bag.count("furnace") != 0:
		_fail("Could not place a furnace for the walkthrough.")
		return
	var cold_stats: Dictionary = world.profiler.summary().sections
	print("STABILIZATION_FURNACE pid=%d first_process_api_ms=%.3f placement_to_next_frame_ms=%.3f frame_worst_ms=%.3f sections=%s" % [
		OS.get_process_id(),
		float(cold_stats.get("furnace_place", {}).get("last_ms", 0.0)),
		float(cold_until_next_frame_us) / 1000.0,
		world.profiler.summary().worst_frame_ms,
		JSON.stringify({
			"validate": world.profiler.section_stats("placement_validate"),
			"registry": world.profiler.section_stats("placement_registry"),
			"visual": world.profiler.section_stats("placement_visual"),
			"model_init": world.profiler.section_stats("structure_model_init"),
			"visual_attach": world.profiler.section_stats("structure_visual_attach"),
			"vegetation_queue": world.profiler.section_stats("structure_vegetation_queue"),
		}),
	])
	var warm_cell: Vector3i = _free_cell(world, player, [furnace_cell])
	var warm_start_us := Time.get_ticks_usec()
	var warm_placed := warm_cell != Vector3i(-1, -1, -1) and world.place_furnace(warm_cell, 0)
	var warm_call_us := Time.get_ticks_usec() - warm_start_us
	if warm_placed:
		await process_frame
		print("STABILIZATION_FURNACE repeated_api_ms=%.3f placement_to_next_frame_ms=%.3f frame_worst_ms=%.3f" % [
			float(warm_call_us) / 1000.0,
			float(Time.get_ticks_usec() - warm_start_us) / 1000.0,
			world.profiler.summary().worst_frame_ms,
		])
		world.remove_furnace(warm_cell)
	world.profiler.set_enabled(false)
	player.camera.look_at(Vector3(furnace_cell) + Vector3(0.5, 0.45, 0.5))
	bag.add("log", 2)
	await _press_key(KEY_E)
	if not main.furnace_ui.is_open:
		_fail("The furnace interface did not open through E.")
		return
	await _frames(2)
	var furnace_ui: FurnacePanel = main.furnace_ui
	var furnace: ProcessingStation = world.stations.get_station(furnace_cell)
	print("STABILIZATION_DRAG_LAYOUT player=%s fuel=%s panel=%s viewport=%s" % [
		str(furnace_ui._player_slots[0].get_global_rect()),
		str(furnace_ui._station_slots[ProcessingStation.SLOT_FUEL][0].get_global_rect()),
		str(furnace_ui.get_global_rect()), str(root.get_visible_rect()),
	])
	await _capture("00_furnace_panel_open.png")
	var cancel_log_slot := _find_inventory_slot(bag, "log")
	if cancel_log_slot >= 0:
		var cancel_count := bag.count("log")
		await _cancel_drag(furnace_ui._player_slots[cancel_log_slot])
		if bag.count("log") != cancel_count or furnace.input.count("log") != 0 or furnace.fuel.count("log") != 0:
			_fail("Cancelling a live processing drag changed an inventory.")
			return
		await _capture("00_processing_drag_cancelled.png")
	await _choose_recipe(furnace_ui, "baked_potato")
	if not await _insert(furnace_ui, bag, "log", ProcessingStation.SLOT_FUEL, true):
		return
	await _choose_recipe(furnace_ui, "charcoal")
	if not await _insert(furnace_ui, bag, "log", ProcessingStation.SLOT_INPUT, true):
		return
	if furnace.input.count("log") != 1 or furnace.burn_remaining <= ProcessingStation.EPSILON:
		_fail("The GUI did not route the ingredient log and keep the furnace fueled.")
		return
	await _wait_seconds(4.0)
	await _capture("02_furnace_charcoal_progress.png")
	await _wait_seconds(5.0)
	if furnace.output.count("charcoal") != 1:
		_fail("The furnace did not produce charcoal from the player-routed log.")
		return
	await _capture("03_furnace_charcoal_ready.png")
	await _take(furnace_ui, ProcessingStation.SLOT_OUTPUT, _find_station_slot(furnace.output, "charcoal"))
	if bag.count("charcoal") != 1:
		_fail("The player could not retrieve the finished charcoal through the interface.")
		return
	bag.add("potato", 1)
	await _choose_recipe(furnace_ui, "baked_potato")
	if not await _insert(furnace_ui, bag, "potato", ProcessingStation.SLOT_INPUT):
		return
	if not await _insert(furnace_ui, bag, "charcoal", ProcessingStation.SLOT_FUEL):
		return
	await _wait_seconds(10.5)
	if furnace.output.count("baked_potato") != 1:
		_fail("The furnace did not cook the prepared potato.")
		return
	await _capture("04_furnace_baked_potato_ready.png")
	await _take(furnace_ui, ProcessingStation.SLOT_OUTPUT, _find_station_slot(furnace.output, "baked_potato"))
	furnace_ui.close()
	# Exercise the existing hold-left-click recovery using the real structure
	# ray target. Release early once to prove cancellation leaves it in place.
	player.camera.look_at(Vector3(furnace_cell) + Vector3(0.5, 0.45, 0.5))
	await _frames(2)
	if world.aimed_station(player.camera.global_position, -player.camera.global_basis.z, 6.0) != furnace_cell:
		_fail("The dismantling walkthrough could not target the furnace structure.")
		return
	var dismantle := InputEventMouseButton.new()
	dismantle.button_index = MOUSE_BUTTON_LEFT
	dismantle.pressed = true
	Input.parse_input_event(dismantle)
	await _frames(15)
	dismantle.pressed = false
	Input.parse_input_event(dismantle)
	await _frames(2)
	if not world.stations.has_station(furnace_cell):
		_fail("Cancelling the furnace dismantle removed the structure.")
		return
	dismantle.pressed = true
	Input.parse_input_event(dismantle)
	await _frames(75)
	dismantle.pressed = false
	Input.parse_input_event(dismantle)
	await _frames(3)
	if world.stations.has_station(furnace_cell):
		_fail("Holding the targeted dismantle did not remove the furnace.")
		return
	var recovered_furnace := bag.count("furnace") > 0
	if not recovered_furnace:
		for drop_cell: Vector3i in world.drops:
			var pile: Node = world.drops[drop_cell]
			if String(pile.get_meta("item", "")) == "furnace":
				recovered_furnace = true
				break
	if not recovered_furnace:
		_fail("Dismantling did not return the furnace to inventory or a world drop.")
		return
	await _capture("05_furnace_dismantled.png")

	var used: Array[Vector3i] = [furnace_cell]
	var hearth_cell: Vector3i = _free_cell(world, player, used)
	if hearth_cell == Vector3i(-1, -1, -1):
		_fail("Could not find a clear cell for the hearth placement timing sample.")
		return
	if not await _profile_placement("hearth", world.place_settlement_hearth.bind(hearth_cell)):
		return
	if not world.remove_settlement_hearth(hearth_cell):
		_fail("Could not clean up the settlement hearth timing sample.")
		return
	var campfire_cell: Vector3i = _free_cell(world, player, used)
	if campfire_cell == Vector3i(-1, -1, -1):
		_fail("Could not place a campfire for the walkthrough.")
		return
	if not await _profile_placement("campfire", world.place_campfire.bind(campfire_cell)):
		return
	used.append(campfire_cell)
	player.camera.look_at(Vector3(campfire_cell) + Vector3(0.5, 0.4, 0.5))
	bag.add("carrot", 1)
	bag.add("tomato", 1)
	bag.add("bucket_water", 1)
	bag.add("torch", 1)
	var camp_station: ProcessingStation = world.campfire_station(campfire_cell)
	await _press_key(KEY_F)
	if not main.campfire_ui.is_open:
		_fail("The campfire cooking interface did not open through F.")
		return
	await _frames(2)
	var camp_ui: FurnacePanel = main.campfire_ui
	await _choose_recipe(camp_ui, "vegetable_soup")
	if _find_inventory_slot(bag, "log") < 0:
		bag.add("log", 1)
	var invalid_log_slot := _find_inventory_slot(bag, "log")
	if invalid_log_slot >= 0:
		var invalid_log_count := bag.count("log")
		await _drag_controls(bag_panel_slot(camp_ui, invalid_log_slot), camp_ui._station_slots[ProcessingStation.SLOT_INPUT][0])
		if bag.count("log") != invalid_log_count or camp_station.input.count("log") != 0:
			_fail("The campfire accepted a furnace fuel item as a cooking ingredient.")
			return
	for item: String in ["carrot", "tomato", "bucket_water", "wooden_bowl"]:
		if not await _insert(camp_ui, bag, item):
			return
	if camp_station.input.count("carrot") != 1 or camp_station.input.count("bucket_water") != 1:
		_fail("Campfire UI did not accept multiple soup ingredients.")
		return
	await _capture("05_campfire_recipe_unlit.png")
	await _press_key(KEY_F)
	await _frames(2)
	player.camera.look_at(Vector3(campfire_cell) + Vector3(0.5, 0.4, 0.5))
	if bag.add("log", 1) != "":
		_fail("Could not prepare a log for campfire refueling.")
		return
	var refuel_slot := _find_inventory_slot(bag, "log")
	if refuel_slot < 0:
		_fail("The campfire refueling walkthrough could not find its log.")
		return
	if refuel_slot >= Inventory.HOTBAR_SIZE:
		var empty_hotbar := -1
		for index in range(Inventory.HOTBAR_SIZE):
			if bag.slot_at(index).is_empty():
				empty_hotbar = index
				break
		if empty_hotbar < 0:
			var free_backpack := -1
			for index in range(Inventory.HOTBAR_SIZE, bag.capacity):
				if bag.slot_at(index).is_empty():
					free_backpack = index
					break
			var displaced_slot := -1
			if free_backpack >= 0:
				for index in range(Inventory.HOTBAR_SIZE - 1, -1, -1):
					if not bag.slot_at(index).is_empty():
						displaced_slot = index
						break
			if free_backpack < 0 or displaced_slot < 0:
				_fail("The campfire refueling walkthrough has no room to equip its log.")
				return
			await _press_key(KEY_I)
			await _click_control(main.inventory_ui._slots[displaced_slot])
			await _click_control(main.inventory_ui._slots[free_backpack])
			if bag.slot_at(free_backpack).is_empty():
				_fail("The inventory could not clear a hotbar slot for the log.")
				return
			await _click_control(main.inventory_ui._slots[refuel_slot])
			await _click_control(main.inventory_ui._slots[displaced_slot])
			if bag.slot_at(displaced_slot).get("item", "") != "log":
				_fail("The inventory did not move the refueling log to the hotbar.")
				return
			await _press_key(KEY_I)
			refuel_slot = displaced_slot
		else:
			await _press_key(KEY_I)
			await _click_control(main.inventory_ui._slots[refuel_slot])
			await _click_control(main.inventory_ui._slots[empty_hotbar])
			if bag.slot_at(empty_hotbar).get("item", "") != "log":
				_fail("The inventory did not move the refueling log to the hotbar.")
				return
			await _press_key(KEY_I)
			refuel_slot = empty_hotbar
	bag.select_hotbar(refuel_slot)
	var fire_state: FireState = world.fire_sources.get_state(campfire_cell)
	var fuel_before: float = fire_state.stored_fuel
	var logs_before_refuel := bag.count("log")
	await _right_click()
	if bag.count("log") != logs_before_refuel - 1 or fire_state.stored_fuel <= fuel_before:
		_fail("Right-click did not transfer a hotbar log into campfire fuel.")
		return
	await _capture("05b_campfire_refueled.png")
	if (not await _hold_key(
		KEY_E, FireBalance.CAMPFIRE_IGNITION_SECONDS + 0.2, "first campfire ignition", campfire_cell
	)
		or not world.fire_sources.is_burning(campfire_cell)):
		_fail("The campfire could not be lit through the held interaction.")
		return
	await _press_key(KEY_F)
	if not camp_ui.is_open:
		_fail("The campfire interface did not reopen through F.")
		return
	await _frames(2)
	await _wait_seconds(5.0)
	await _press_key(KEY_F)
	if (not await _press_key(KEY_E, "first campfire extinguish")
		or world.fire_sources.is_burning(campfire_cell)):
		_fail("The campfire could not be extinguished mid-cook.")
		return
	await _press_key(KEY_F)
	camp_ui._refresh()
	await _frames(2)
	await _capture("06_campfire_interrupted.png")
	await _press_key(KEY_F)
	await _frames(2)
	if (not await _hold_key(
		KEY_E, FireBalance.CAMPFIRE_IGNITION_SECONDS + 0.2, "campfire relight", campfire_cell
	)
		or not world.fire_sources.is_burning(campfire_cell)):
		_fail("The campfire could not be relit through the held interaction.")
		return
	await _wait_seconds(16.0)
	await _press_key(KEY_F)
	await _frames(2)
	camp_ui._refresh()
	if camp_station.output.count("vegetable_soup") != 1 or camp_station.output.count("bucket_empty") != 1:
		_fail("Campfire soup or the returned bucket is missing.")
		return
	await _capture("07_soup_ready_after_closed_cook.png")
	await _press_key(KEY_F)
	await _frames(2)
	await _press_key(KEY_F)
	if not camp_ui.is_open:
		_fail("The campfire interface did not reopen after cooking.")
		return
	await _frames(2)
	await _capture("08_campfire_reopened.png")
	for item: String in ["vegetable_soup", "bucket_empty"]:
		var output_index := _find_station_slot(camp_station.output, item)
		if output_index < 0:
			_fail("Missing %s in campfire output." % item)
			return
		await _take(camp_ui, ProcessingStation.SLOT_OUTPUT, output_index)
		if bag.count(item) < 1:
			_fail("Missing %s after campfire output transfer." % item)
			return
	await _press_key(KEY_F)
	bag.add("baked_potato", 1)
	await _press_key(KEY_I)
	if not main.inventory_ui.visible:
		_fail("The inventory did not reopen through its player key.")
		return
	var soup_slot := _find_inventory_slot(bag, "vegetable_soup")
	await _click_control(main.inventory_ui._slots[soup_slot])
	await _click_control(main.inventory_ui._slots[soup_slot])
	await _frames(2)
	await _capture("09_prepared_food_inventory.png")
	player.survival.needs.satiety = 10.0
	player.survival.needs.hydration = 10.0
	await _click_control(main.inventory_ui._use_button)
	if bag.count("wooden_bowl") != 1 or player.survival.pending_gain("satiety") <= 0.0:
		_fail("Eating soup did not return the bowl and queue restoration.")
		return
	await _press_key(KEY_I)
	player.survival.tick_restoration(3.0)
	main.hud.refresh_stats()
	await _frames(2)
	await _capture("10_gradual_restoration.png")
	player.survival.tick_restoration(20.0)
	main.hud.refresh_stats()
	await _frames(2)
	await _capture("11_restoration_complete.png")
	world.fire_sources.extinguish(campfire_cell)
	var torch_cell: Vector3i = _free_cell(world, player, used)
	if torch_cell == Vector3i(-1, -1, -1):
		_fail("Could not place an unlit torch for the held-torch walkthrough.")
		return
	if not await _profile_placement("torch", world.place_torch.bind(torch_cell, 0, false, 5.0)):
		return
	player.camera.look_at(Vector3(torch_cell) + Vector3(0.5, 0.48, 0.5))
	await _capture("12_placed_torch_unlit.png")

	# Matched static-camera samples. Each stage uses the same seed, resolution,
	# preset, camera and uncapped renderer after a fixed warmup.
	await _sample("no_active_fires")
	world.fire_sources.ignite(campfire_cell)
	await _sample("one_active_campfire")
	var torch_slot := _find_inventory_slot(bag, "torch")
	if torch_slot < 0:
		bag.add("torch", 1)
		torch_slot = _find_inventory_slot(bag, "torch")
	if torch_slot >= Inventory.HOTBAR_SIZE:
		await _press_key(KEY_I)
		if not main.inventory_ui.visible:
			_fail("The inventory did not open to equip the torch.")
			return
		var target_slot := -1
		for index in range(Inventory.HOTBAR_SIZE):
			if bag.slot_at(index).is_empty():
				target_slot = index
				break
		if target_slot < 0:
			target_slot = bag.selected_slot
		await _click_control(main.inventory_ui._slots[torch_slot])
		await _click_control(main.inventory_ui._slots[target_slot])
		if not bag.cursor_stack().is_empty():
			await _click_control(main.inventory_ui._slots[torch_slot])
		if bag.slot_at(target_slot).get("item", "") != "torch":
			_fail("The inventory did not move the torch to the hotbar.")
			return
		await _press_key(KEY_I)
		torch_slot = target_slot
	world.fire_sources.ignite(campfire_cell)
	player.camera.look_at(Vector3(campfire_cell) + Vector3(0.5, 0.4, 0.5))
	bag.select_hotbar(torch_slot)
	await _frames(2)
	if (not await _hold_key(
		KEY_E, FireBalance.TORCH_IGNITION_SECONDS + 0.2, "first held torch ignition",
		FireSources.NO_CELL, "lit_torch"
	)
		or bag.active_item() != "lit_torch"):
		_fail("The held torch could not be lit through the interaction.")
		return
	await _capture("13_held_torch_flame.png")
	await _sample("one_held_torch")
	var extra_cells: Array[Vector3i] = []
	for index in range(3):
		var extra: Vector3i = _free_cell(world, player, used + extra_cells)
		if extra == Vector3i(-1, -1, -1) or not world.place_campfire(extra):
			break
		extra_cells.append(extra)
		world.fire_sources.ignite(extra)
	await _sample("multiple_nearby_fire_sources")
	for index in range(extra_cells.size()):
		var cooking: ProcessingStation = world.campfire_station(extra_cells[index])
		cooking.input.add("potato", 1)
		cooking.select_recipe("baked_potato")
	world.campfire_cooking.advance(1.0, world.fire_sources)
	await _sample("several_active_cooking_stations")
	if world.fire_sources.is_burning(torch_cell):
		_fail("The placed torch unexpectedly ignited before the held-torch transfer.")
		return
	player.camera.look_at(Vector3(torch_cell) + Vector3(0.5, 0.48, 0.5))
	await _frames(2)
	if (not await _press_key(KEY_E, "placed torch ignition", torch_cell)
		or not world.fire_sources.is_burning(torch_cell)):
		_fail("The placed torch could not be ignited from the held torch.")
		return
	await _capture("14_placed_torch_flame.png")
	# Verify the shared timed dismantle path also recovers a lit placed torch.
	var torch_items_before := {
		"lit_torch": bag.count("lit_torch"),
		"used_torch": bag.count("used_torch"),
		"spent_torch": bag.count("spent_torch"),
	}
	var left_click := InputEventMouseButton.new()
	left_click.button_index = MOUSE_BUTTON_LEFT
	left_click.pressed = true
	Input.parse_input_event(left_click)
	await _frames(15)
	left_click.pressed = false
	Input.parse_input_event(left_click)
	await _frames(2)
	if not world.fire_sources.entries.has(torch_cell):
		_fail("Cancelling the placed torch dismantle removed it early.")
		return
	left_click.pressed = true
	Input.parse_input_event(left_click)
	await _frames(75)
	left_click.pressed = false
	Input.parse_input_event(left_click)
	await _frames(3)
	if world.fire_sources.entries.has(torch_cell):
		_fail("The held dismantle did not remove the aimed placed torch.")
		return
	var torch_recovered := false
	for item: String in torch_items_before:
		if bag.count(item) > int(torch_items_before[item]):
			torch_recovered = true
	for pile: Node in world.drops.values():
		if String(pile.get_meta("item", "")) in ["lit_torch", "used_torch", "spent_torch"]:
			torch_recovered = true
	if not torch_recovered:
		_fail("Dismantling the placed torch did not recover its remaining torch state.")
		return
	await _capture("15_placed_torch_dismantled.png")
	if not await _walkthrough_simulation(player):
		return
	print("CAPTURE_ADAPTER %s" % RenderingServer.get_video_adapter_name())
	print("CAPTURE_SEED 2026 PRESET small RESOLUTION %dx%d" % [
		_capture_size.x, _capture_size.y,
	])
	print("CAPTURE_SHOTS %s" % ",".join(_shots))
	await _shutdown(0)

func _choose_recipe(panel: FurnacePanel, recipe: String) -> void:
	await _choose_option(panel._recipe_select, panel._recipe_ids.find(recipe) + 1)

func _click_inventory_recipe(recipe: String) -> void:
	var row: Dictionary = main.inventory_ui._recipe_buttons.get(recipe, {})
	var button := row.get("button") as Button
	if button == null:
		_fail("The inventory recipe %s is unavailable." % recipe)
		return
	var scroll := button.get_parent().get_parent() as ScrollContainer
	if scroll == null:
		_fail("The inventory recipe list has no scroll container.")
		return
	var row_top := button.position.y
	var row_bottom := row_top + button.size.y
	if row_top < scroll.scroll_vertical:
		scroll.scroll_vertical = int(row_top)
	elif row_bottom > scroll.scroll_vertical + scroll.size.y:
		scroll.scroll_vertical = int(row_bottom - scroll.size.y)
	await _frames(1)
	await _click_control(button)

func _insert(
	panel: FurnacePanel,
	bag: Inventory,
	item: String,
	destination := ProcessingStation.SLOT_INPUT,
	one_item := false
) -> bool:
	var index := _find_inventory_slot(bag, item)
	if index < 0:
		_fail("The player inventory does not contain %s." % item)
		return false
	var before := bag.count(item)
	var target_inventory := panel.station.slot(destination)
	var target_index := -1
	for slot_index in range(target_inventory.capacity):
		var stack := target_inventory.slot_at(slot_index)
		if stack.is_empty() or String(stack.get("item", "")) == item:
			target_index = slot_index
			break
	if target_index < 0:
		_fail("No compatible %s slot is available." % destination)
		return false
	var target_before := target_inventory.count(item)
	var target_room := int(Items.DEFINITIONS.get(item, {}).get("stack", 1)) - target_before
	var expected_transfer := mini(1 if one_item else before, target_room)
	await _drag_controls(panel._player_slots[index], panel._station_slots[destination][target_index],
		item == "log" and destination == ProcessingStation.SLOT_INPUT and panel.station.station_type == ProcessingRecipes.STATION_FURNACE,
		one_item)
	print("STABILIZATION_DRAG_RESULT item=%s target=%s input=%s fuel=%s bag=%d" % [
		item, destination, str(panel.station.input.stacks()), str(panel.station.fuel.stacks()), bag.count(item),
	])
	if target_inventory.count(item) != target_before + expected_transfer:
		_fail("The GUI did not place the expected quantity of %s in %s." % [Items.label(item), destination])
		return false
	if bag.count(item) != before - expected_transfer:
		_fail("Player-facing insertion did not transfer the expected %s quantity." % Items.label(item))
		return false
	return true

func _walkthrough_exchange(player: Player, bag: Inventory) -> bool:
	if main.npc_manager == null or main.npc_manager.npcs.is_empty():
		_fail("No villager is available for the exchange walkthrough.")
		return false
	var villager: Villager = main.npc_manager.npcs[0]
	var npc_bag: Inventory = villager.survival.inventory
	if bag.add("cobblestone", 2) != "" or npc_bag.add("plank", 2) != "":
		_fail("Could not prepare the two exchange directions.")
		return false
	player.set_flying(true)
	player.apply_saved_transform(villager.get_world_position() + Vector3(1.0, 0.0, 0.0), [0.0, 0.0])
	player.camera.look_at(villager.global_position + Vector3.UP * 1.2)
	await _frames(2)
	await _press_key(KEY_E)
	if not main.dialogue.is_open:
		_fail("E did not open the nearby villager conversation.")
		return false
	await _capture("15_npc_dialogue.png")
	var trade_button := _find_button(main.dialogue, "Trade items…")
	if trade_button == null:
		_fail("The dialogue does not expose its Trade items button.")
		return false
	await _click_control(trade_button)
	var ui: NpcExchangeUi = main.npc_exchange
	if not ui.is_open:
		_fail("The dialogue Trade button did not open the exchange.")
		return false
	var player_slot := _find_inventory_slot(bag, "cobblestone")
	if player_slot < 0:
		_fail("The player's cobblestone stack is missing from the exchange.")
		return false
	await _click_control(ui._player_slots[player_slot])
	ui._quantity.value = 1
	await _click_control(ui._give_button)
	if bag.count("cobblestone") != 1 or npc_bag.count("cobblestone") < 1:
		_fail("Mouse-driven Give did not transfer cobblestone to the villager.")
		return false
	if ui._feedback.text != "You gave %s 1 × Cobblestone." % villager.display_name:
		_fail("Give feedback does not match the actual transfer.")
		return false
	await _capture("16_npc_give_cobblestone.png")
	var npc_slot := _find_inventory_slot(npc_bag, "plank")
	if npc_slot < 0:
		_fail("The villager's plank stack is missing from the exchange.")
		return false
	await _click_control(ui._npc_slots[npc_slot])
	ui._quantity.value = 1
	await _click_control(ui._request_button)
	if npc_bag.count("plank") != 1 or bag.count("plank") < 1:
		_fail("Mouse-driven Request did not transfer a plank to the player.")
		return false
	if ui._feedback.text != "%s gave you 1 × Plank." % villager.display_name:
		_fail("Request feedback does not match the actual transfer.")
		return false
	await _capture("17_npc_request_plank.png")
	await _press_key(KEY_ESCAPE)
	if ui.is_open or not player.controls_active:
		_fail("Closing the exchange did not restore player controls.")
		return false
	return true

func _walkthrough_simulation(player: Player) -> bool:
	var world: VoxelWorld = main.world
	var clock_before: float = float(world.clock.total_minutes)
	await _press_key(KEY_I)
	if not main.inventory_ui.visible:
		_fail("I did not open the inventory.")
		return false
	await _wait_seconds(2.0)
	if world.clock.total_minutes <= clock_before:
		_fail("The world clock did not advance while the inventory was open.")
		return false
	await _capture("18_inventory_world_continues.png")
	await _press_key(KEY_I)

	await _press_key(KEY_ESCAPE)
	if not main.pause_menu.visible:
		_fail("Escape did not open the in-world menu.")
		return false
	clock_before = float(world.clock.total_minutes)
	await _wait_seconds(2.0)
	if world.clock.total_minutes <= clock_before:
		_fail("The world clock did not advance while the Escape menu was open.")
		return false
	await _capture("19_escape_world_continues.png")
	var save_button := _find_button(main.pause_menu, "Save Game")
	if save_button == null:
		_fail("The Escape menu has no Save Game button.")
		return false
	await _click_control(save_button)
	if main.pause_menu._status.text != "World saved.":
		_fail("The Save Game button did not report a successful save.")
		return false
	await _capture("20_pause_menu_saved.png")
	var bag: Inventory = player.survival.inventory
	var expected_cobblestone := bag.count("cobblestone")
	if expected_cobblestone < 1:
		_fail("The exchange walkthrough left no inventory state to persist.")
		return false
	var resume_button := _find_button(main.pause_menu, "Resume")
	if resume_button == null:
		_fail("The Escape menu has no Resume button.")
		return false
	await _click_control(resume_button)
	if main.pause_menu.visible or not player.controls_active:
		_fail("Resume did not restore active gameplay controls.")
		return false
	var remove_error := bag.remove("cobblestone", 1)
	if remove_error != "" or bag.count("cobblestone") != expected_cobblestone - 1:
		_fail("The saved inventory could not be changed before reload.")
		return false
	await _press_key(KEY_F9)
	var waited := 0
	while waited < 1200:
		if not main.world.is_preparing() and main.player.controls_active:
			break
		await process_frame
		waited += 1
	if (main.world.is_preparing() or not main.player.controls_active
		or main.player.survival.inventory.count("cobblestone") != expected_cobblestone):
		_fail("Reload did not restore the saved inventory after the F9 input.")
		return false
	await _capture("21_save_reload_persisted.png")

	await _press_key(KEY_QUOTELEFT)
	if not main.dev_console.is_open:
		_fail("Backtick did not open the developer console.")
		return false
	var live_world: VoxelWorld = main.world
	await _type_console_command("sim_pause")
	if not live_world.simulation_paused:
		_fail("The console did not pause simulation through typed input.")
		return false
	var paused_clock: float = float(live_world.clock.total_minutes)
	await _wait_seconds(1.0)
	if live_world.clock.total_minutes != paused_clock:
		_fail("The clock advanced during explicit console pause.")
		return false
	await _type_console_command("sim_status")
	if not main.dev_console.get_output_text().contains("Simulation paused at"):
		_fail("sim_status did not describe the paused world in the console.")
		return false
	await _capture("22_console_simulation_paused.png")
	await _type_console_command("sim_resume")
	if live_world.simulation_paused:
		_fail("The console did not resume simulation through typed input.")
		return false
	await _wait_seconds(1.0)
	if live_world.clock.total_minutes <= paused_clock:
		_fail("The world clock did not resume after the console command.")
		return false
	await _capture("23_console_simulation_resumed.png")
	await _press_key(KEY_QUOTELEFT)
	if main.dev_console.is_open:
		_fail("Backtick did not close the developer console.")
		return false
	return true

func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for child: Node in node.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null

func _take(panel: FurnacePanel, slot_name: String, slot_index: int, amount := 1) -> void:
	if slot_index < 0:
		_fail("Could not find output in %s." % slot_name)
		return
	var slots: Array = panel._station_slots[slot_name]
	var item := String(panel.station.slot(slot_name).slot_at(slot_index).get("item", ""))
	var bag_index := _find_inventory_slot(panel._bag, item)
	if bag_index < 0:
		bag_index = _first_empty_inventory_slot(panel._bag)
	if bag_index < 0:
		_fail("No player inventory slot is available for %s." % item)
		return
	await _drag_controls(slots[slot_index], panel._player_slots[bag_index])
	if panel._bag.count(item) < amount:
		_fail("The player could not retrieve %s by dragging it into the bag." % item)

func _drag_controls(source: Control, target: Control, capture_preview := false, one_item := false) -> void:
	var from := source.get_global_rect().get_center()
	var to := target.get_global_rect().get_center()
	var alt := InputEventKey.new()
	alt.keycode = KEY_ALT
	alt.physical_keycode = KEY_ALT
	alt.pressed = true
	if one_item:
		Input.parse_input_event(alt)
	var press := InputEventMouseButton.new()
	press.position = from
	press.global_position = from
	press.button_index = MOUSE_BUTTON_LEFT
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	press.pressed = true
	root.push_input(press, true)
	await process_frame
	var motion := InputEventMouseMotion.new()
	motion.position = to
	motion.global_position = to
	motion.relative = to - from
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(motion, true)
	await _frames(2)
	var hovered := root.gui_get_hovered_control()
	print("STABILIZATION_DRAG active=%s from=%s to=%s hover=%s target=%s" % [
		str(root.gui_is_dragging()), str(from), str(to),
		str(hovered.get_path() if hovered != null else "<none>"), str(target.get_path()),
	])
	if capture_preview:
		if not root.gui_is_dragging():
			_fail("The processing stack did not show an active drag preview.")
		else:
			await _capture("00_processing_drag_preview.png")
	var release := InputEventMouseButton.new()
	release.position = to
	release.global_position = to
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.button_mask = 0
	root.push_input(release, true)
	await _frames(2)
	if one_item:
		alt.pressed = false
		Input.parse_input_event(alt)

func _cancel_drag(source: Control) -> void:
	var from := source.get_global_rect().get_center()
	var press := InputEventMouseButton.new()
	press.position = from
	press.global_position = from
	press.button_index = MOUSE_BUTTON_LEFT
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	press.pressed = true
	root.push_input(press, true)
	await process_frame
	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(1200.0, 680.0)
	motion.global_position = motion.position
	motion.relative = motion.position - from
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(motion, true)
	await _frames(2)
	if not root.gui_is_dragging():
		_fail("The inventory did not enter drag mode before cancellation.")
		return
	var release := InputEventMouseButton.new()
	release.position = motion.position
	release.global_position = motion.position
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	root.push_input(release, true)
	await _frames(2)

func bag_panel_slot(panel: FurnacePanel, index: int) -> Control:
	return panel._player_slots[index]

func _first_empty_inventory_slot(bag: Inventory) -> int:
	for index in range(bag.capacity):
		if bag.slot_at(index).is_empty():
			return index
	return -1

func _choose_option(option: OptionButton, index: int) -> void:
	await _click_control(option)
	var popup := option.get_popup()
	if not popup.visible or index < 0 or index >= popup.item_count:
		_fail("The option menu did not open or the requested item is invalid.")
		return
	var row_height := float(popup.size.y) / float(popup.item_count)
	var event := InputEventMouseButton.new()
	event.position = Vector2(popup.position) + Vector2(
		popup.size.x * 0.5,
		row_height * (index + 0.5)
	)
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event, true)
	await process_frame
	event.pressed = false
	root.push_input(event, true)
	await _frames(1)
	if option.selected != index:
		_fail("The option menu did not select item %d (selected %d)." % [index, option.selected])

func _press_key(
	keycode: int,
	profile_label := "",
	watch_cell := FireSources.NO_CELL
) -> bool:
	var samples: Array[float] = []
	var event_frame := -1
	var previous := Time.get_ticks_usec()
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	Input.parse_input_event(event)
	await process_frame
	var current := Time.get_ticks_usec()
	samples.append(float(current - previous) / 1000.0)
	if (watch_cell != FireSources.NO_CELL and main.world != null
		and main.world.fire_sources.is_burning(watch_cell)):
		event_frame = 0
	previous = current
	event.pressed = false
	Input.parse_input_event(event)
	await process_frame
	current = Time.get_ticks_usec()
	samples.append(float(current - previous) / 1000.0)
	if profile_label != "":
		_report_transition(profile_label, samples, event_frame)
	return true

func _right_click() -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.pressed = true
	Input.parse_input_event(event)
	await process_frame
	event.pressed = false
	Input.parse_input_event(event)
	await process_frame

func _type_console_command(command: String) -> void:
	for index in range(command.length()):
		var codepoint := command.unicode_at(index)
		var keycode := KEY_MINUS if codepoint == 95 else KEY_A + codepoint - 97
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.unicode = codepoint
		event.shift_pressed = codepoint == 95
		event.pressed = true
		Input.parse_input_event(event)
		await process_frame
		event.pressed = false
		Input.parse_input_event(event)
		await process_frame
	await _press_key(KEY_ENTER)

func _click_control(
	control: Control,
	profile_label := "",
	watch_station: ProcessingStation = null
) -> void:
	var samples: Array[float] = []
	var active_before := watch_station != null and watch_station.is_active()
	var event_frame := -1
	var previous := Time.get_ticks_usec()
	var event := InputEventMouseButton.new()
	event.position = control.get_global_rect().get_center()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event, true)
	await process_frame
	var current := Time.get_ticks_usec()
	samples.append(float(current - previous) / 1000.0)
	if not active_before and watch_station != null and watch_station.is_active():
		event_frame = 0
	previous = current
	event.pressed = false
	root.push_input(event, true)
	await process_frame
	current = Time.get_ticks_usec()
	samples.append(float(current - previous) / 1000.0)
	if event_frame < 0 and not active_before and watch_station != null and watch_station.is_active():
		event_frame = 1
	if profile_label != "":
		_report_transition(profile_label, samples, event_frame)

func _hold_key(
	keycode: int,
	seconds: float,
	profile_label := "",
	watch_cell := FireSources.NO_CELL,
	watch_item := ""
) -> bool:
	var samples: Array[float] = []
	var event_frame := -1
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	Input.parse_input_event(event)
	var previous := Time.get_ticks_usec()
	var deadline := previous + int(seconds * 1_000_000.0)
	while Time.get_ticks_usec() < deadline:
		await process_frame
		var current := Time.get_ticks_usec()
		samples.append(float(current - previous) / 1000.0)
		previous = current
		if event_frame < 0:
			if (watch_cell != FireSources.NO_CELL and main.world != null
				and main.world.fire_sources.is_burning(watch_cell)):
				event_frame = samples.size() - 1
			elif (watch_item != "" and main.player != null
				and main.player.survival.inventory.active_item() == watch_item):
				event_frame = samples.size() - 1
	event.pressed = false
	Input.parse_input_event(event)
	await process_frame
	var current := Time.get_ticks_usec()
	samples.append(float(current - previous) / 1000.0)
	if profile_label != "":
		_report_transition(profile_label, samples, event_frame)
	return true

func _report_transition(label: String, samples: Array[float], event_frame := -1) -> void:
	if samples.is_empty():
		return
	var sorted := samples.duplicate()
	sorted.sort()
	var p95: float = sorted[mini(sorted.size() - 1, ceili(sorted.size() * 0.95) - 1)]
	var p99: float = sorted[mini(sorted.size() - 1, ceili(sorted.size() * 0.99) - 1)]
	var over_budget := 0
	for sample: float in samples:
		if sample > 33.3:
			over_budget += 1
	print("CAPTURE_TRANSITION %s frames=%d p95_ms=%.3f p99_ms=%.3f max_ms=%.3f over_33_3ms=%d" % [
		label, samples.size(), p95, p99, sorted[-1], over_budget,
	])
	if event_frame >= 0:
		var first := maxi(0, event_frame - 5)
		var last := mini(samples.size() - 1, event_frame + 5)
		var window: Array[float] = []
		for index in range(first, last + 1):
			window.append(snappedf(samples[index], 0.001))
		var window_sorted := window.duplicate()
		window_sorted.sort()
		var window_p95: float = window_sorted[mini(
			window_sorted.size() - 1, ceili(window_sorted.size() * 0.95) - 1
		)]
		var window_p99: float = window_sorted[mini(
			window_sorted.size() - 1, ceili(window_sorted.size() * 0.99) - 1
		)]
		var window_over_budget := 0
		for sample: float in window:
			if sample > 33.3:
				window_over_budget += 1
		print("CAPTURE_TRANSITION_WINDOW %s event_frame=%d start_frame=%d p95_ms=%.3f p99_ms=%.3f max_ms=%.3f over_33_3ms=%d samples_ms=%s" % [
			label, event_frame, first, window_p95, window_p99, window_sorted[-1],
			window_over_budget, JSON.stringify(window),
		])

func _wait_seconds(seconds: float) -> void:
	var end := Time.get_ticks_usec() + int(seconds * 1_000_000.0)
	while Time.get_ticks_usec() < end:
		await process_frame

func _find_inventory_slot(bag: Inventory, item: String) -> int:
	for index in range(bag.capacity):
		if String(bag.slot_at(index).get("item", "")) == item:
			return index
	return -1

func _find_station_slot(inventory: Inventory, item: String) -> int:
	for index in range(inventory.capacity):
		if String(inventory.slot_at(index).get("item", "")) == item:
			return index
	return -1

func _free_cell(world: VoxelWorld, player: Player, excluded: Array[Vector3i]) -> Vector3i:
	var origin := Vector3i(player.global_position.floor())
	for distance in range(2, 8):
		for dx in range(-3, 4):
			for dy in range(-1, 2):
				var cell := origin + Vector3i(dx, dy, -distance)
				if player.global_position.distance_to(Vector3(cell) + Vector3(0.5, 0.5, 0.5)) > 3.2:
					continue
				if excluded.has(cell) or world.get_block(cell) != Blocks.AIR or world.get_block(cell + Vector3i.UP) != Blocks.AIR:
					continue
				if not Blocks.is_solid(world.get_block(cell + Vector3i.DOWN)):
					continue
				if world.stations.footprint.has(cell) or world.fire_sources.footprint.has(cell) or world.beds.footprint.has(cell) or world.drops.has(cell):
					continue
				return cell
	return Vector3i(-1, -1, -1)

func _capture(filename: String) -> void:
	for _frame in range(2):
		await process_frame
	var image := root.get_texture().get_image()
	_capture_size = Vector2i(image.get_width(), image.get_height())
	var path := _out_dir.path_join(filename)
	var error := image.save_png(ProjectSettings.globalize_path(path))
	if error != OK:
		_fail("Could not save capture %s (error %d)." % [filename, error])
		return
	_shots.append(filename)
	print("CAPTURE_SHOT %s %dx%d" % [filename, image.get_width(), image.get_height()])

func _sample(label: String) -> void:
	var samples: Array[float] = []
	var draws: Array[float] = []
	var previous := Time.get_ticks_usec()
	for frame in range(WARMUP_FRAMES + SAMPLE_FRAMES):
		await process_frame
		var current := Time.get_ticks_usec()
		var frame_ms := float(current - previous) / 1000.0
		previous = current
		if frame < WARMUP_FRAMES:
			continue
		samples.append(frame_ms)
		draws.append(float(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
	samples.sort()
	draws.sort()
	var over_33 := 0
	var over_50 := 0
	for value: float in samples:
		if value > 33.3:
			over_33 += 1
		if value > 50.0:
			over_50 += 1
	print("CAPTURE_PERF %s frames=%d median_ms=%.3f p95_ms=%.3f p99_ms=%.3f max_ms=%.3f over_33_3ms=%d over_50ms=%d avg_draw_calls=%.1f active_lights=%d" % [
		label, samples.size(), samples[samples.size() / 2],
		samples[mini(samples.size() - 1, ceili(samples.size() * 0.95) - 1)],
		samples[mini(samples.size() - 1, ceili(samples.size() * 0.99) - 1)],
		samples[-1], over_33, over_50,
		_average(draws), main.world.get_node("FireLighting").active_count(),
	])

func _profile_placement(label: String, operation: Callable) -> bool:
	main.world.profiler.set_enabled(true)
	var started := Time.get_ticks_usec()
	var placed := bool(operation.call())
	var call_us := Time.get_ticks_usec() - started
	if not placed:
		main.world.profiler.set_enabled(false)
		_fail("The %s placement timing sample failed its placement validation." % label)
		return false
	await process_frame
	var next_frame_us := Time.get_ticks_usec() - started
	var summary: Dictionary = main.world.profiler.summary().sections
	print("STABILIZATION_PLACEMENT type=%s api_ms=%.3f placement_to_next_frame_ms=%.3f frame_worst_ms=%.3f sections=%s" % [
		label, float(call_us) / 1000.0, float(next_frame_us) / 1000.0,
		main.world.profiler.summary().worst_frame_ms,
		JSON.stringify({
			"validate": main.world.profiler.section_stats("placement_validate"),
			"registry": main.world.profiler.section_stats("placement_registry"),
			"visual": main.world.profiler.section_stats("placement_visual"),
			"model_init": main.world.profiler.section_stats("structure_model_init"),
			"vegetation_queue": main.world.profiler.section_stats("structure_vegetation_queue"),
			"fire_model_init": main.world.profiler.section_stats("fire_model_init"),
			"fire_visual_attach": main.world.profiler.section_stats("fire_visual_attach"),
			"type": summary.get("%s_place" % label, {}),
		}),
	])
	main.world.profiler.set_enabled(false)
	return true

func _average(values: Array[float]) -> float:
	var total := 0.0
	for value: float in values:
		total += value
	return total / float(maxi(1, values.size()))

func _frames(count: int) -> void:
	for _frame in range(count):
		await process_frame

func _fail(message: String) -> void:
	printerr("COOKING_CAPTURE_FAIL: %s" % message)
	if _shutting_down:
		return
	_shutting_down = true
	call_deferred("_shutdown", 1)

func _shutdown(exit_code: int) -> void:
	_shutting_down = true
	if main != null and is_instance_valid(main):
		main._teardown_session()
		main.queue_free()
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	for path: String in [
		_save_path, _save_path + ".bak", _save_path + ".tmp", _settings_path,
	]:
		var absolute := ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(absolute):
			DirAccess.remove_absolute(absolute)
	quit(exit_code)
