extends RefCounted
## Live-session HUD and inventory checks. Runs inside smoke_test after a world is
## created so containers have a real viewport and the player is controllable.

var main: Node
var tree: SceneTree
var tf: TestFramework
var world: VoxelWorld
var player: Player
var hud: Hud

func run(framework: TestFramework, session: Node) -> void:
	tf = framework
	main = session
	tree = main.get_tree()
	world = main.world
	player = main.player
	hud = main.hud
	await _hud_state()
	await _social_activity()
	await _action_progress()
	await _inventory_feedback()
	await _overlay_preferences()
	await _layout()
	await _furnace_interface()

func _press(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	main._unhandled_input(event)

func _hud_state() -> void:
	tf.begin_suite("HUD state and survival indicators")
	tf.check(hud.mouse_filter == Control.MOUSE_FILTER_IGNORE, "HUD root never captures the mouse")
	tf.equal(hud.get_hotbar_slot_count(), Hud.HOTBAR_SLOT_COUNT, "hotbar exposes eight display slots")
	tf.check(hud.is_survival_panel_visible(), "survival reserves are visible in survival mode")
	tf.check(hud._hotbar.mouse_filter == Control.MOUSE_FILTER_IGNORE, "hotbar does not capture the mouse")

	var entries: Array = hud.get_hotbar_entries()
	tf.equal(entries.size(), Hud.HOTBAR_SLOT_COUNT, "survival hotbar shows all eight slots")
	tf.equal(entries[0].item, "food", "hotbar reflects the first bag stack")
	tf.equal(entries[0].count, 2, "hotbar shows the berry quantity")
	tf.equal(entries[1].item, "water", "hotbar reflects the second bag stack")

	world.clock.set_time(9, 30)
	hud.refresh_stats()
	tf.check(hud.get_clock_text().contains("DAY 1"), "clock shows the day")
	tf.check(hud.get_clock_text().contains("09:30"), "clock shows the time of day")

	player.survival.needs.satiety = 42.5
	hud.refresh_stats()
	tf.check(absf(float(hud.get_survival_values()["satiety"]) - 42.5) < 0.01, "survival bar reads authoritative needs")

	hud.set_interaction_prompt("E — Talk to Ada")
	tf.check(hud.is_prompt_visible(), "interaction prompt appears near the crosshair")
	tf.equal(hud.get_prompt_text(), "E — Talk to Ada", "prompt keeps its text")
	hud.set_interaction_prompt("")
	tf.check(not hud.is_prompt_visible(), "clearing the prompt hides it")

	hud.show_notification("Collected Wood log.", 3.0, "success")
	tf.check(hud.get_notification_texts().has("Collected Wood log."), "harvest notification is queued")

	hud.show_loading("Preparing world", "0 / 4 chunks")
	tf.check(hud.is_loading_visible(), "loading overlay can be shown")
	hud.set_loading_progress(0.5, "2 / 4 chunks")
	tf.check(absf(hud.get_loading_progress() - 0.5) < 0.01, "loading overlay reports progress")
	hud.hide_loading()
	tf.check(not hud.is_loading_visible(), "loading overlay can be hidden")

	var bag := player.survival.inventory
	bag.add("stone_axe")
	entries = hud.get_hotbar_entries()
	var axe_index := -1
	for index in range(entries.size()):
		if String(entries[index].item) == "stone_axe":
			axe_index = index
			break
	tf.check(axe_index >= 0, "new tools appear on the survival hotbar")
	if axe_index >= 0:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_1 + axe_index
		key.pressed = true
		tree.root.push_input(key)
		tf.equal(bag.equipped, "stone_axe", "number keys equip a hotbar tool")
		entries = hud.get_hotbar_entries()
		tf.check(bool(entries[axe_index].selected), "equipped hotbar slot is highlighted")
	bag.remove("stone_axe")

	player.set_survival_mode(false)
	await tree.process_frame
	tf.equal(hud.get_hotbar_entries().size(), Inventory.HOTBAR_SIZE, "terrain mode fills the eight block slots")
	tf.check(not hud.is_survival_panel_visible(), "creative mode hides survival reserves")
	tf.check(hud.get_hotbar_entries()[0].block == Blocks.PLACEABLE[0], "creative hotbar starts with grass")
	player.set_survival_mode(true)
	await tree.process_frame
	tf.check(hud.is_survival_panel_visible(), "returning to survival restores the reserve panel")

	world.clock.set_time(8, 0)
	player.survival.needs.satiety = 100.0
	hud.refresh_stats()

func _social_activity() -> void:
	tf.begin_suite("Social activity feed")
	var manager: NpcManager = main.npc_manager
	tf.check(manager != null and manager.social != null, "session owns the social pipeline")
	if manager == null or manager.social == null:
		return
	var ada: Villager = manager.get_by_id("vlg_1")
	tf.check(ada != null, "default speaker is available")
	if ada == null:
		return
	manager.social.speech_cooldown_seconds = 0.0
	var speech := manager.speak(ada.npc_id, "Hello there.")
	tf.check(bool(speech.ok), "speech is accepted in the live session")
	var expected := "Ada: \"Hello there.\""
	tf.equal(_notification_count(expected), 1, "speech appears once in the HUD activity feed")
	main._on_world_event(speech.event)
	tf.equal(_notification_count(expected), 1, "replayed event does not duplicate the feed entry")
	var task := ada.request_task({"action": "rest"})
	tf.equal(task.status, "pending", "villager task starts for feed integration")
	ada.cancel_task()
	tf.equal(_notification_count("Ada's task was cancelled."), 1, "task outcome reaches the activity feed once")

func _notification_count(text: String) -> int:
	var count := 0
	for entry: String in hud.get_notification_texts():
		if entry == text:
			count += 1
	return count

func _action_progress() -> void:
	tf.begin_suite("Action progress indicator")
	hud.show()
	var tool := player.building_tool
	tool.cancel_harvest()
	hud._refresh_action_progress()
	tf.check(not hud.is_action_progress_visible(), "the indicator is hidden while nothing is happening")
	tool.work.begin_timed(2.0, "harvest", Vector3i(1, 1, 1))
	tool.work.elapsed = 0.5
	tool._action_label = "Chopping wood"
	hud._refresh_action_progress()
	tf.check(hud.is_action_progress_visible(), "an active action shows the indicator")
	tf.check(is_equal_approx(hud.get_action_progress(), 0.25), "the indicator reads normalized progress")
	tf.equal(hud.get_action_label(), "Chopping wood", "the indicator shows a short contextual label")
	tool.cancel_harvest()
	hud._refresh_action_progress()
	tf.check(not hud.is_action_progress_visible(), "cancelling hides the indicator")
	tf.equal(hud.get_action_progress(), 0.0, "cancelling resets the displayed progress")
	# Pending nutrition shows as a secondary meter segment, never as a jump.
	var previous_satiety: float = player.survival.needs.satiety
	player.survival.needs.satiety = 40.0
	player.survival.queue_restoration("satiety", 5.0, 5.0)
	hud._refresh_live()
	tf.check(hud.get_pending_values().satiety > 0.0, "the HUD reports pending satiety restoration")
	tf.check(hud._survival_bars.satiety._meter.pending_ratio > 0.0, "the hunger meter draws the pending segment")
	player.survival.pending = {"satiety": [], "hydration": []}
	player.survival.needs.satiety = previous_satiety
	hud._refresh_live()
	tf.check(hud._survival_bars.satiety._meter.pending_ratio == 0.0, "the pending segment clears with the queue")

func _inventory_feedback() -> void:
	tf.begin_suite("Inventory and crafting feedback")
	var bag := player.survival.inventory
	bag.add("log", 4)
	_press("inventory")
	var ui: InventoryPanel = main.inventory_ui
	tf.check(ui.visible, "inventory opens through the normal input path")
	tf.check(not hud.visible, "inventory hides the gameplay HUD")
	ui.refresh()

	tf.equal(ui._recipe_buttons.size(), Recipes.DEFINITIONS.size(), "recipe book contains every recipe")
	ui.select_recipe("plank")
	tf.check(not ui._craft_button.disabled, "craftable recipe enables the craft button")
	tf.check(ui._cost.text.contains("Makes 4 × Plank"), "recipe preview shows the output")
	ui._craft()
	tf.check(ui._craft_progress.visible, "the crafting panel shows its own progress meter")
	ui.advance_craft(SurvivalBalance.craft_seconds("plank") + 0.1)
	tf.check(not ui._craft_progress.visible, "the crafting meter hides when the craft finishes")
	tf.equal(bag.count("plank"), 4, "craft button uses the shared recipe transaction")
	tf.check(ui._feedback.text.contains("Crafted"), "crafting reports success in the panel")
	tf.check(hud.get_notification_texts().has("Crafted 4 × Plank."), "crafting also queues a HUD notification")

	ui.select_recipe("stone_axe")
	tf.check(ui._craft_button.disabled, "unavailable recipe disables crafting")
	tf.check(ui._cost.text.contains("Stone   0 / 3"), "unavailable recipe lists ingredient availability")
	var before := bag.save_data()
	ui._craft()
	tf.equal(bag.save_data(), before, "crafting an unavailable recipe spends nothing")
	tf.check(ui._feedback.text.contains("Need 3") and ui._cost.text.contains("0 / 3"), "failed crafting reports missing ingredient availability")

	bag.add("stone_axe")
	ui.refresh()
	for index in range(bag.capacity):
		if bag.slot_at(index).get("item") == "stone_axe":
			ui._inspect_slot(index)
			break
	ui._refresh_detail()
	tf.check(ui._detail_name.text.contains("Stone axe"), "selected item detail shows the item name")
	tf.check(ui._detail_meta.text.contains("Equipped") == false, "unequipped tool detail is accurate")
	ui._use_selected()
	tf.equal(bag.equipped, "stone_axe", "selected tool can be equipped from the panel")
	tf.check(ui._equipped_label.text.contains("Stone axe"), "panel shows the equipped tool")
	ui._refresh_detail()
	tf.check(ui._detail_meta.text.contains("Equipped"), "selected tool detail marks it equipped")

	_press("inventory")
	tf.check(not ui.visible and hud.visible, "closing inventory restores the HUD")

	# Leave the bag exactly as the later survival suites expect.
	bag.remove("stone_axe")
	bag.remove("plank", bag.count("plank"))
	bag.remove("log", bag.count("log"))
	tf.equal(bag.count("plank"), 0, "HUD test leftovers are removed")

func _furnace_interface() -> void:
	tf.begin_suite("Furnace interface and live station")
	var ui: FurnacePanel = main.furnace_ui
	tf.check(ui != null, "the session owns a furnace window")
	if ui == null:
		return
	var cell := _free_station_cell()
	tf.check(cell != ProcessingStations.NO_CELL, "a clear placement cell exists near the player")
	if cell == ProcessingStations.NO_CELL:
		return
	tf.check(world.place_furnace(cell, 0), "the furnace places beside the player")
	var station := world.stations.get_station(cell)
	var bag := player.survival.inventory
	bag.add("log", 1)
	bag.add("stick", 1)

	tf.equal(ui.open(player, world, station), "", "the furnace interface opens")
	tf.check(ui.is_open and ui.visible, "the interface is visible while open")
	ui.select_recipe("charcoal")
	tf.equal(ui._recipe_label.text, "1 × Wood log  →  1 × Charcoal", "furnace recipe details show the full ingredient and output")
	var log_slot := _bag_slot(bag, "log")
	var log_drag := ui._drag_payload(null, "player", "", log_slot)
	tf.check(not log_drag.is_empty(), "a processing inventory stack provides drag data")
	tf.check(ui._can_drop_on_slot(null, log_drag, "station", ProcessingStation.SLOT_INPUT, 0), "a log can be dropped on furnace ingredients")
	ui._drop_on_slot(null, log_drag, "station", ProcessingStation.SLOT_INPUT, 0)
	tf.equal(station.input.count("log"), 1, "the interface inserts wood into the input slot")
	bag.add("log", 1)
	var fuel_drag := ui._drag_payload(null, "player", "", log_slot)
	tf.check(ui._can_drop_on_slot(null, fuel_drag, "station", ProcessingStation.SLOT_FUEL, 0), "a log can be explicitly dropped on furnace fuel")
	ui._drop_on_slot(null, fuel_drag, "station", ProcessingStation.SLOT_FUEL, 0)
	tf.equal(station.fuel.count("log"), 1, "dropping on fuel routes the log to fuel, not ingredients")
	tf.equal(bag.count("log"), 0, "successful drag transfers debit the source bag")

	bag.add("cobblestone", 1)
	ui.select_player_slot(_bag_slot(bag, "cobblestone"))
	tf.check(ui._insert_button.disabled, "the interface disables inserting an invalid item")
	var invalid_drag := ui._drag_payload(null, "player", "", _bag_slot(bag, "cobblestone"))
	tf.check(not ui._can_drop_on_slot(null, invalid_drag, "station", ProcessingStation.SLOT_INPUT, 0), "an incompatible item is rejected by a processing drop target")
	# The dragged log already occupies the furnace's single fuel slot.
	var bag_logs_before_take := bag.count("log")
	ui.select_station_stack(ProcessingStation.SLOT_FUEL, 0)
	ui.take_selected(1)
	tf.equal(bag.count("log"), bag_logs_before_take + 1, "selection-based Take retrieves the original dragged fuel")
	ui.select_player_slot(_bag_slot(bag, "stick"))
	ui._destination_select.select(1)
	ui._destination_select.item_selected.emit(1)
	ui.insert_selected(1)
	tf.equal(station.fuel.count("stick"), 1, "selection-based Insert routes valid fuel into the available fuel slot")

	ui.close()
	tf.check(not ui.is_open and not ui.visible, "closing the interface hides it")
	tf.check(hud.visible, "closing the furnace restores the HUD")
	# Closing must not interrupt the station: it keeps burning the stick while the
	# window is shut, and a longer fuel unit finishes the recipe.
	world.stations.advance(3.0)
	tf.equal(station.output.count("charcoal"), 0, "three seconds of stick does not finish charcoal")
	station.fuel.add("plank", 1)
	world.stations.advance(5.0)
	tf.equal(station.output.count("charcoal"), 1, "processing continues after the interface closes")

	tf.equal(ui.open(player, world, station), "", "the interface reopens during processing")
	# A direct station-to-bag drop respects the hovered player slot and updates
	# both inventories together through the same inventory transaction layer.
	var charcoal_index := _first_empty_slot(bag)
	var output_index := _bag_slot(station.output, "charcoal")
	if output_index >= 0:
		var output_drag := ui._drag_payload(null, "station", ProcessingStation.SLOT_OUTPUT, output_index)
		tf.check(ui._can_drop_on_slot(null, output_drag, "player", "", charcoal_index), "a completed output can be dropped onto an empty bag slot")
		ui._drop_on_slot(null, output_drag, "player", "", charcoal_index)
		tf.equal(bag.count("charcoal"), 1, "dragging completed charcoal retrieves it from the output slot")
	else:
		tf.check(false, "the completed charcoal is available for drag retrieval")
	tf.check(ui.get_status().has("fuel_remaining"), "the interface reports remaining fuel")
	ui.close()

	bag.remove("charcoal", bag.count("charcoal"))
	bag.remove("cobblestone", bag.count("cobblestone"))
	bag.remove("log", bag.count("log"))
	tf.equal(bag.count("log"), 0, "furnace test leftovers are removed")

	var campfire_cell := _free_station_cell()
	tf.check(campfire_cell != ProcessingStations.NO_CELL, "a clear campfire cell exists near the player")
	if campfire_cell == ProcessingStations.NO_CELL:
		return
	tf.check(world.place_campfire(campfire_cell), "the campfire places beside the player")
	var campfire_ui: FurnacePanel = main.campfire_ui
	var campfire_station: ProcessingStation = world.campfire_station(campfire_cell)
	tf.equal(campfire_ui.open(player, world, campfire_station), "", "the campfire interface opens")
	campfire_ui.select_recipe("vegetable_soup")
	tf.check(campfire_ui._recipe_label.text.contains("1 × Carrot")
		and campfire_ui._recipe_label.text.contains("1 × Tomato")
		and campfire_ui._recipe_label.text.contains("1 × Water bucket")
		and campfire_ui._recipe_label.text.contains("1 × Wooden bowl")
		and campfire_ui._recipe_label.text.contains("1 × Vegetable soup")
		and campfire_ui._recipe_label.text.contains("1 × Empty bucket"),
		"wrapped campfire details show every ingredient and returned container")
	tf.equal(campfire_ui._recipe_label.autowrap_mode, TextServer.AUTOWRAP_WORD_SMART,
		"long recipe details wrap instead of hiding quantities")
	for item: String in ["carrot", "tomato", "bucket_water", "wooden_bowl"]:
		bag.add(item, 1)
	var previous_soup_count := bag.count("vegetable_soup")
	var previous_bucket_count := bag.count("bucket_empty")
	campfire_ui.select_recipe("vegetable_soup")
	for item: String in ["carrot", "tomato", "bucket_water", "wooden_bowl"]:
		var source_index := _bag_slot(bag, item)
		var drag := campfire_ui._drag_payload(null, "player", "", source_index)
		var input_index := ["carrot", "tomato", "bucket_water", "wooden_bowl"].find(item)
		tf.check(campfire_ui._can_drop_on_slot(null, drag, "station", ProcessingStation.SLOT_INPUT, input_index), "%s can be dropped into the campfire recipe" % item)
		campfire_ui._drop_on_slot(null, drag, "station", ProcessingStation.SLOT_INPUT, input_index)
	var campfire_log_slot := _bag_slot(bag, "log")
	var campfire_invalid := campfire_ui._drag_payload(null, "player", "", campfire_log_slot)
	tf.check(not campfire_ui._can_drop_on_slot(null, campfire_invalid, "station", ProcessingStation.SLOT_INPUT, 0), "the campfire rejects furnace fuel as an ingredient")
	tf.check(world.fire_sources.ignite(campfire_cell), "the test campfire can be lit")
	campfire_station.advance(20.0)
	tf.equal(campfire_station.output.count("vegetable_soup"), 1, "the campfire completes the dragged soup recipe")
	var soup_output := _bag_slot(campfire_station.output, "vegetable_soup")
	var soup_drag := campfire_ui._drag_payload(null, "station", ProcessingStation.SLOT_OUTPUT, soup_output)
	var bag_target := _first_empty_slot(bag)
	campfire_ui._drop_on_slot(null, soup_drag, "player", "", bag_target)
	tf.equal(bag.count("vegetable_soup"), previous_soup_count + 1, "drag-and-drop retrieves the cooked campfire meal")
	var bucket_output := _bag_slot(campfire_station.output, "bucket_empty")
	var bucket_drag := campfire_ui._drag_payload(null, "station", ProcessingStation.SLOT_OUTPUT, bucket_output)
	campfire_ui._drop_on_slot(null, bucket_drag, "player", "", _first_empty_slot(bag))
	tf.equal(bag.count("bucket_empty"), previous_bucket_count + 1, "drag-and-drop retrieves the returned cooking container")
	campfire_ui.close()
	bag.add("bucket_water")
	tf.check(not world.remove_campfire(campfire_cell), "the campfire interface cannot pick up a burning fire")
	tf.equal(world.fire_sources.extinguish_with_bucket(campfire_cell, bag, _bag_slot(bag, "bucket_water")), "",
		"the campfire interface test extinguishes its temporary fire with a bucket")
	tf.check(world.remove_campfire(campfire_cell), "the campfire interface test removes its temporary fire")
	if world.drops.has(campfire_cell):
		world._take_drop(campfire_cell, 0)
	for item: String in ["vegetable_soup", "bucket_empty", "carrot", "tomato", "bucket_water", "wooden_bowl"]:
		bag.remove(item, bag.count(item))

func _bag_slot(bag: Inventory, item: String) -> int:
	for index in range(bag.capacity):
		if String(bag.slot_at(index).get("item", "")) == item:
			return index
	return -1

func _first_empty_slot(bag: Inventory) -> int:
	for index in range(bag.capacity):
		if bag.slot_at(index).is_empty():
			return index
	return -1

## A clear, supported cell a few blocks from the player for interface tests.
func _free_station_cell() -> Vector3i:
	var origin := Vector3i(player.global_position.floor())
	for radius in range(2, 6):
		for dx in range(-radius, radius + 1):
			for dz in range(-radius, radius + 1):
				for dy in range(-2, 3):
					var cell := origin + Vector3i(dx, dy, dz)
					if world.get_block(cell) != Blocks.AIR or world.get_block(cell + Vector3i.UP) != Blocks.AIR:
						continue
					if not Blocks.is_solid(world.get_block(cell + Vector3i.DOWN)):
						continue
					if world.stations.footprint.has(cell) or world.beds.footprint.has(cell) or world.drops.has(cell):
						continue
					return cell
	return ProcessingStations.NO_CELL

func _overlay_preferences() -> void:
	tf.begin_suite("Overlay preferences")
	var settings: GameSettings = main.settings
	tf.check(settings != null, "session owns a settings object")
	if settings == null:
		return
	tf.check(hud.visible, "HUD starts visible")
	tf.check(not hud.is_debug_visible(), "performance overlay starts hidden")

	var toggle := InputEventAction.new()
	toggle.action = "toggle_debug_overlay"
	toggle.pressed = true
	main._unhandled_input(toggle)
	tf.check(hud.is_debug_visible(), "F3 action shows the performance overlay")
	tf.check(settings.debug_overlay_visible, "overlay visibility is recorded")
	main._unhandled_input(toggle)
	tf.check(not hud.is_debug_visible(), "F3 action hides the overlay again")
	tf.check(not settings.debug_overlay_visible, "hidden overlay state is recorded")

	toggle.action = "toggle_hud"
	main._unhandled_input(toggle)
	tf.check(not hud.visible, "F1 action hides the HUD")
	tf.check(not settings.hud_visible, "hidden HUD state is recorded")
	main._unhandled_input(toggle)
	tf.check(hud.visible, "F1 action restores the HUD")
	tf.check(settings.hud_visible, "visible HUD state is recorded")

	var reloaded := GameSettings.new(main.settings_path, "user://test_hud_legacy_%d.cfg" % OS.get_process_id())
	tf.equal(reloaded.load_settings(), "", "session settings file reloads")
	tf.check(reloaded.hud_visible, "persisted HUD visibility survives")
	tf.check(not reloaded.debug_overlay_visible, "persisted overlay visibility survives")

func _layout() -> void:
	tf.begin_suite("HUD layout at common resolutions")
	for target: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080), Vector2(2560, 1440)]:
		var host := Control.new()
		host.size = target
		tree.root.add_child(host)
		var probe := Hud.new()
		host.add_child(probe)
		probe.size = target
		await tree.process_frame
		await tree.process_frame
		var hud_rect := probe.get_global_rect()
		var hotbar_rect: Rect2 = probe._hotbar.get_global_rect()
		var clock_rect: Rect2 = probe._clock_panel.get_global_rect()
		var survival_rect: Rect2 = probe._survival_panel.get_global_rect()
		tf.check(absf(hotbar_rect.get_center().x - hud_rect.get_center().x) < 3.0, "hotbar stays centered at %dx%d" % [int(target.x), int(target.y)])
		tf.check(hotbar_rect.end.y <= hud_rect.end.y + 0.5 and hotbar_rect.position.y >= hud_rect.position.y, "hotbar stays on screen at %dx%d" % [int(target.x), int(target.y)])
		tf.check(clock_rect.end.x <= hud_rect.end.x - 10.0 and clock_rect.position.y >= hud_rect.position.y, "clock stays in the top-right at %dx%d" % [int(target.x), int(target.y)])
		tf.check(survival_rect.position.x >= hud_rect.position.x - 0.5 and survival_rect.end.y <= hud_rect.end.y + 0.5, "survival panel stays bottom-left at %dx%d" % [int(target.x), int(target.y)])
		tf.check(not survival_rect.intersects(hotbar_rect), "survival panel does not cover the hotbar at %dx%d" % [int(target.x), int(target.y)])
		host.queue_free()
		await tree.process_frame
