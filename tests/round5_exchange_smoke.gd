extends RefCounted
## Round 5: registry-driven item commands, NPC inventory exchange and the
## persistence of exchanged items. Runs inside smoke_test against a live world.

func run(tf: TestFramework, main: Node) -> void:
	_registry(tf)
	var tree: SceneTree = main.get_tree()
	await _item_commands(tf, main)
	await _exchange(tf, main, tree)
	await _persistence(tf, main)
	await _search_report(tf, main)

# ---------------------------------------------------------------------------
# Item registry
# ---------------------------------------------------------------------------

func _registry(tf: TestFramework) -> void:
	tf.begin_suite("Item registry groups")
	tf.check(Items.is_known_group("tools"), "tools is a known group")
	tf.check(Items.is_known_group("materials"), "materials is a known group")
	tf.check(Items.is_known_group("consumables"), "consumables is a known group")
	tf.check(Items.is_known_group("all"), "all is a known group")
	tf.check(Items.is_known_group("seed"), "a raw item category is a known group")
	tf.check(not Items.is_known_group("nonsense"), "an unknown group is rejected")
	tf.check(Items.ids_for_group("nonsense").is_empty(), "unknown groups have no ids")

	var tools := Items.ids_for_group("tools")
	var materials := Items.ids_for_group("materials")
	var consumables := Items.ids_for_group("consumables")
	tf.check(not tools.is_empty() and not materials.is_empty() and not consumables.is_empty(), "every group has items")
	tf.check("stone_axe" in tools, "stone_axe is a tool")
	tf.check("stone_axe" not in materials, "tools are not materials")
	tf.check("log" in materials, "log is a material")
	tf.check("food" in consumables and "water" in consumables, "food and drink are consumables")
	tf.check("stone_hoe" in tools, "the hoe is registered as a tool")
	tf.equal(Items.ids_for_group("all").size(), Items.DEFINITIONS.size(), "all covers every registered item")
	tf.equal(Items.default_bulk_quantity("tools"), 1, "bulk tools default to one each")
	tf.equal(Items.default_bulk_quantity("consumables"), 8, "bulk consumables default to eight")
	tf.equal(Items.default_bulk_quantity("materials"), 16, "bulk materials default to sixteen")

	# Every registered item must be reachable through its group without a
	# hardcoded command table: a new definition is enough.
	var missing: Array[String] = []
	for id: String in Items.DEFINITIONS:
		var category := String(Items.DEFINITIONS[id].get("category", ""))
		var group := "tools" if category == "tool" else ("materials" if category == "material" else ("consumables" if category in ["food", "drink"] else category))
		if not id in Items.ids_for_group(group):
			missing.append(id)
	tf.check(missing.is_empty(), "every item is listed by its group or raw category")

# ---------------------------------------------------------------------------
# Console commands
# ---------------------------------------------------------------------------

func _bag(main: Node) -> Inventory:
	return main.player.survival.inventory

func _count(bag: Inventory, id: String) -> int:
	return bag.count(id)

func _item_commands(tf: TestFramework, main: Node) -> void:
	tf.begin_suite("Developer item commands")
	var console: DevConsole = main.dev_console
	var bag := _bag(main)

	var listing := console.execute("items")
	tf.check(listing.contains("stone_axe") and listing.contains("food"), "items lists registered identifiers")
	tf.check(listing.contains("Groups:"), "items documents the available groups")
	var tools := console.execute("items tools")
	tf.check(tools.contains("stone_axe") and not tools.contains("log —"), "items tools filters to tools")
	tf.check(console.execute("items consumables").contains("water"), "items consumables lists the flask")
	tf.check(console.execute("items materials").contains("log"), "items materials lists resources")
	tf.check(console.execute("items nonsense").begins_with("Error"), "items rejects unknown groups")

	var axe_before := _count(bag, "stone_axe")
	var given := console.execute("give stone_axe 2")
	tf.check(given.begins_with("Gave 2"), "give reports the granted quantity")
	tf.equal(_count(bag, "stone_axe"), axe_before + 2, "give adds the requested quantity")
	tf.check(console.execute("give stone_pickaxe").begins_with("Gave 1"), "give defaults to one")
	tf.check(console.execute("give missing_item 1").begins_with("Error"), "give rejects unknown identifiers")
	tf.equal(_count(bag, "stone_axe"), axe_before + 2, "a rejected identifier changes nothing")

	var food_before := _count(bag, "food")
	tf.check(console.execute("give food 0").begins_with("Error"), "give rejects zero")
	tf.check(console.execute("give food -4").begins_with("Error"), "give rejects negative quantities")
	tf.check(console.execute("give food 1.5").begins_with("Error"), "give rejects fractional quantities")
	tf.check(console.execute("give food 999999").begins_with("Error"), "give rejects absurd allocations")
	tf.equal(_count(bag, "food"), food_before, "invalid quantities change nothing")

	var material_before := _count(bag, "stone")
	var bulk := console.execute("give_all materials 2")
	tf.check(bulk.begins_with("give_all materials"), "give_all reports its summary")
	tf.check(_count(bag, "stone") == material_before + 2 or bulk.contains("stone (Inventory is full.)"),
		"give_all adds each material or explains that it could not")
	tf.check(console.execute("give_all nope").begins_with("Error"), "give_all rejects unknown groups")
	tf.check(console.execute("help give").contains("Usage: give"), "give is part of the help system")

	# Stack limits are respected by the inventory, not bypassed by the command.
	var plank_before := _count(bag, "plank")
	console.execute("give plank 40")
	var plank_gained := _count(bag, "plank") - plank_before
	tf.check(plank_gained == 40 or plank_gained == 0, "a large grant either fits entirely or is refused atomically")

# ---------------------------------------------------------------------------
# Exchange
# ---------------------------------------------------------------------------

func _slot_with(bag: Inventory, id: String) -> int:
	for index in range(bag.capacity):
		if String(bag.slot_at(index).get("item", "")) == id:
			return index
	return -1

func _near(main: Node, villager: Villager) -> void:
	var target: Vector3 = villager.get_world_position() + Vector3(1.0, 0.0, 0.0)
	main.player.set_flying(true)
	main.player.apply_saved_transform(target, [0.0, 0.0])

func _exchange(tf: TestFramework, main: Node, tree: SceneTree) -> void:
	tf.begin_suite("NPC inventory exchange")
	var villager: Villager = main.npc_manager.npcs[0]
	var player_bag: Inventory = main.player.survival.inventory
	var npc_bag: Inventory = villager.survival.inventory
	_near(main, villager)
	tf.equal(player_bag.add("log", 5), "", "the test can seed the player bag")
	tf.equal(npc_bag.add("plank", 3), "", "the test can seed the villager bag")
	var ui: NpcExchangeUi = main.npc_exchange
	tf.check(ui != null, "the exchange interface exists")
	main._open_npc_exchange(villager)
	await tree.process_frame
	tf.check(ui.is_open and ui.visible, "the exchange opens")
	tf.check(not main.player.is_controlling(), "the exchange takes input ownership")
	tf.check(player_bag.changed.is_connected(ui._refresh), "inventory changes refresh the window live")
	var clock_before: float = float(main.world.clock.total_minutes)
	await _frames(tree, 4)
	tf.check(main.world.clock.total_minutes > clock_before, "world clock advances while the exchange is open")

	var log_slot := _slot_with(player_bag, "log")
	tf.check(log_slot >= 0, "the player's log stack is found")
	await _click(tree, ui._player_slots[log_slot])
	tf.equal(String(ui._selected_stack().get("item", "")), "log", "selecting a slot selects its item")
	var player_before_wrong_direction := player_bag.count("log")
	var npc_before_wrong_direction := npc_bag.count("log")
	tf.check(ui._request_button.disabled, "Request is disabled for an item selected from the player's side")
	ui._request()
	tf.equal([player_bag.count("log"), npc_bag.count("log")], [player_before_wrong_direction, npc_before_wrong_direction],
		"Request cannot transfer an item selected from the player's side")
	tf.check(ui._feedback.text.contains("%s's inventory" % villager.display_name), "invalid transfer direction explains which side to select")
	ui._quantity.value = 3
	var player_before := player_bag.count("log")
	var npc_before := npc_bag.count("log")
	await _click(tree, ui._give_button)
	tf.equal(player_bag.count("log"), player_before - 3, "Give removes from the player")
	tf.equal(npc_bag.count("log"), npc_before + 3, "Give credits the villager")
	tf.equal(ui._feedback.text, "You gave %s 3 × %s." % [
		villager.display_name, Items.label("log"),
	], "Give reports the correct direction, name and quantity")

	var npc_log_slot := _slot_with(npc_bag, "log")
	await _click(tree, ui._npc_slots[npc_log_slot])
	ui._quantity.value = 1
	var npc_mid := npc_bag.count("log")
	var player_mid := player_bag.count("log")
	await _click(tree, ui._request_button)
	tf.equal(npc_bag.count("log"), npc_mid - 1, "Request removes from the villager")
	tf.equal(player_bag.count("log"), player_mid + 1, "Request credits the player")
	tf.equal(ui._feedback.text, "%s gave you 1 × %s." % [
		villager.display_name, Items.label("log"),
	], "Request reports the correct direction, name and quantity")
	tf.equal(player_bag.count("log") + npc_bag.count("log"), player_mid + npc_mid,
		"a transfer conserves the total item count")

	# Atomic model-level guarantee for a transfer larger than the source.
	var total_logs := player_bag.count("log") + npc_bag.count("log")
	var refused := player_bag.transfer(npc_bag, "log", player_bag.count("log") + 99)
	tf.check(refused != "", "a transfer larger than the source is refused")
	tf.equal(player_bag.count("log") + npc_bag.count("log"), total_logs,
		"a refused transfer removes nothing from the source")

	# Live change: emptying the selected stack clears the selection instead of
	# letting Give act on a stale snapshot.
	ui._on_slot_activated(0, false, false, "player", _slot_with(player_bag, "log"))
	player_bag.remove("log", player_bag.count("log"))
	await tree.process_frame
	tf.check(ui._selection_side == "", "losing the selected stack clears the selection")
	tf.check(ui._give_button.disabled, "no Give button is offered without a selection")

	# Full destination: nothing may be silently discarded.
	var npc_planks_before := npc_bag.count("plank")
	tf.equal(player_bag.add("plank", 4), "", "the test can seed planks")
	ui._on_slot_activated(0, false, false, "player", _slot_with(player_bag, "plank"))
	for index in range(npc_bag.capacity):
		if npc_bag.count("stone") < npc_bag.capacity * 32:
			npc_bag.add("stone", 32)
	var player_planks := player_bag.count("plank")
	ui._quantity.value = 1
	ui._give()
	if npc_bag.space_for("plank") <= 0:
		tf.equal(player_bag.count("plank"), player_planks, "a full destination never loses the source item")
	else:
		tf.check(player_bag.count("plank") <= player_planks, "a partial destination never duplicates items")
	tf.check(npc_bag.count("plank") >= npc_planks_before, "the villager never loses items to a failed Give")

	# Walking away invalidates the window and blocks any later transfer.
	main.player.apply_saved_transform(villager.get_world_position() + Vector3(30.0, 0.0, 0.0), [0.0, 0.0])
	ui._give()
	tf.check(not ui.is_open, "leaving range closes the exchange")
	tf.check(main.player.is_controlling(), "closing returns input to the player")
	tf.check(villager.state != Villager.STATE_INTERACTING, "the villager is not left stuck interacting")

func _persistence(tf: TestFramework, main: Node) -> void:
	tf.begin_suite("NPC exchange persistence")
	var villager: Villager = main.npc_manager.npcs[0]
	var npc_id := villager.npc_id
	villager.survival.inventory.add("plank", 3)
	var expected := villager.survival.inventory.count("plank")
	var console: DevConsole = main.dev_console
	tf.check(console.execute("save").contains("saved"), "a world with exchanged items saves")
	var reload := console.execute("load")
	tf.check(reload.contains("reload"), "the saved world reloads")
	await main.get_tree().process_frame
	var restored: Villager = main.npc_manager.get_by_id(npc_id)
	tf.check(restored != null, "the villager is restored")
	if restored != null:
		tf.equal(restored.survival.inventory.count("plank"), expected,
			"an exchanged villager stack survives save and reload")

# ---------------------------------------------------------------------------
# Search diagnostics
# ---------------------------------------------------------------------------

func _search_report(tf: TestFramework, main: Node) -> void:
	tf.begin_suite("NPC search diagnostics")
	var report: Dictionary = ResourceSearch.new(Vector3i.ZERO).diagnostics()
	tf.check(report.has("area_complete"), "search diagnostics expose whether the area was fully checked")
	tf.check(report.has("budget_exhausted"), "search diagnostics expose the budget flag")
	var villager: Villager = main.npc_manager.npcs[0]
	villager.tasks.last_result = {"diagnostics": {
		"code": "SEARCH_BUDGET_EXHAUSTED", "resource": Blocks.WOOD,
		"candidates": 2, "valid_stands": 1, "path_probes": 8, "cells": 900,
		"area_complete": false, "budget_exhausted": true,
	}}
	var line: String = main.npc_manager.search_diagnostics(villager)
	tf.check(line.contains("SEARCH_BUDGET_EXHAUSTED") and line.contains("budget_exhausted=true"),
		"npc_info surfaces the exhausted search budget")
	tf.check(line.contains("area_complete=false"), "npc_info shows the search was inconclusive")

func _click(tree: SceneTree, control: Control) -> void:
	var position := control.get_global_rect().get_center()
	var event := InputEventMouseButton.new()
	event.position = position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	tree.root.push_input(event, true)
	await tree.process_frame
	event.pressed = false
	tree.root.push_input(event, true)
	await tree.process_frame

func _frames(tree: SceneTree, count: int) -> void:
	for _frame in range(count):
		await tree.process_frame
