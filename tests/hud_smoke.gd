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
	await _inventory_feedback()
	await _overlay_preferences()
	await _layout()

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
	bag.add("wooden_axe")
	entries = hud.get_hotbar_entries()
	var axe_index := -1
	for index in range(entries.size()):
		if String(entries[index].item) == "wooden_axe":
			axe_index = index
			break
	tf.check(axe_index >= 0, "new tools appear on the survival hotbar")
	if axe_index >= 0:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_1 + axe_index
		key.pressed = true
		hud._unhandled_input(key)
		tf.equal(bag.equipped, "wooden_axe", "number keys equip a hotbar tool")
		entries = hud.get_hotbar_entries()
		tf.check(bool(entries[axe_index].selected), "equipped hotbar slot is highlighted")
	bag.remove("wooden_axe")

	player.set_survival_mode(false)
	await tree.process_frame
	tf.equal(hud.get_hotbar_entries().size(), Hud.CREATIVE_SLOT_COUNT, "creative mode shows the seven block slots")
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
	var ada: Villager = manager.get_by_id("villager_1")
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

func _inventory_feedback() -> void:
	tf.begin_suite("Inventory and crafting feedback")
	var bag := player.survival.inventory
	bag.add("log", 4)
	_press("inventory")
	var ui: InventoryPanel = main.inventory_ui
	tf.check(ui.visible, "inventory opens through the normal input path")
	tf.check(not hud.visible, "inventory hides the gameplay HUD")
	ui.refresh()

	var plank_index := _recipe_index(ui, "plank")
	var stone_axe_index := _recipe_index(ui, "stone_axe")
	tf.check(plank_index >= 0 and stone_axe_index >= 0, "recipe list contains every recipe")
	ui._recipes.select(plank_index)
	ui._update_recipe()
	tf.check(not ui._craft_button.disabled, "craftable recipe enables the craft button")
	tf.check(ui._cost.text.contains("Makes 4 × Plank"), "recipe preview shows the output")
	ui._craft()
	tf.equal(bag.count("plank"), 4, "craft button uses the shared recipe transaction")
	tf.check(ui._feedback.text.contains("Crafted"), "crafting reports success in the panel")
	tf.check(hud.get_notification_texts().has("Crafted 4 × Plank."), "crafting also queues a HUD notification")

	ui._recipes.select(stone_axe_index)
	ui._update_recipe()
	tf.check(ui._craft_button.disabled, "unavailable recipe disables crafting")
	tf.check(ui._cost.text.to_lower().contains("missing"), "unavailable recipe lists missing ingredients")
	var before := bag.save_data()
	ui._craft()
	tf.equal(bag.save_data(), before, "crafting an unavailable recipe spends nothing")
	tf.check(ui._feedback.text.to_lower().contains("need"), "failed crafting reports a readable reason")

	bag.add("stone_axe")
	ui.refresh()
	for index in range(ui._bag.item_count):
		if String(ui._bag.get_item_metadata(index)) == "stone_axe":
			ui._bag.select(index)
			break
	ui._refresh_detail()
	tf.check(ui._detail_name.text.contains("Stone axe"), "selected item detail shows the item name")
	tf.check(ui._detail_meta.text.contains("equipped") == false, "unequipped tool detail is accurate")
	ui._use_selected()
	tf.equal(bag.equipped, "stone_axe", "selected tool can be equipped from the panel")
	tf.check(ui._equipped_label.text.contains("Stone axe"), "panel shows the equipped tool")
	ui._refresh_detail()
	tf.check(ui._detail_meta.text.contains("equipped"), "selected tool detail marks it equipped")

	_press("inventory")
	tf.check(not ui.visible and hud.visible, "closing inventory restores the HUD")

	# Leave the bag exactly as the later survival suites expect.
	bag.remove("stone_axe")
	bag.remove("plank", bag.count("plank"))
	bag.remove("log", bag.count("log"))
	tf.equal(bag.count("plank"), 0, "HUD test leftovers are removed")

func _recipe_index(ui: InventoryPanel, recipe_id: String) -> int:
	for index in range(ui._recipes.item_count):
		if String(ui._recipes.get_item_metadata(index)) == recipe_id:
			return index
	return -1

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
