extends RefCounted

const GenSettings = preload("res://scripts/world/generation_settings.gd")

class ControllerProbe extends NpcController:
	var updates := 0

	func update(_npc: Node, _delta: float) -> void:
		updates += 1

class ConsoleMainProbe extends Node:
	var player: Player
	var world: VoxelWorld

	func is_playing() -> bool:
		return true

class SpectatorMainProbe extends Node:
	var npc_manager: NpcManager
	var player: Player
	var hud: Hud

func run(tf: TestFramework) -> void:
	_character_family(tf)
	_inventory(tf)
	_seed_items(tf)
	_highland_berry_generation(tf)
	_recipes(tf)
	_nutrition_values(tf)
	_time_and_needs(tf)
	_death_and_state_logging(tf)
	_area_need_search_suppression(tf)
	_critical_hydrating_food_fallback(tf)
	_seeded_replant_priority(tf)
	_wheat_seed_fallback(tf)
	_rain_weather(tf)
	_foraging_part2(tf)
	_wild_food_fallback_and_dev_commands(tf)
	_campfire_permanent(tf)
	_autonomous_campfire_cooking(tf)
	_activity_event_logger(tf)
	_harvesting(tf)
	_water_refill(tf)
	_inventory_dropping(tf)
	_ground_items(tf)
	_station_icons(tf)
	_competing_gatherers(tf)
	_resource_search(tf)
	_tasks(tf)
	_utility_crafting_tasks(tf)
	_village_routine(tf)
	_fallback_gather_soft_caps(tf)
	_spectate_showcase(tf)
	_hungry_farm_maintenance(tf)
	_home_return_routine(tf)
	_player_progression(tf)
	_saves(tf)

func _activity_event_logger(tf: TestFramework) -> void:
	tf.begin_suite("Timestamped activity log")
	var path := RecordingPaths.recording_dir().path_join("test_activity_log_%d.jsonl" % OS.get_process_id())
	var clock := SimulationClock.new()
	clock.total_minutes = 1445.0
	var logger := ActivityEventLogger.new()
	tf.equal(logger.start(path, clock), "", "activity logger opens an opted-in JSONL path")
	var record := logger.record("thought", "vlg_1", "Ada", "llm", "I should check the crops.", {"action":"inspect"})
	tf.check(record.has("wall_elapsed_sec") and record.has("wall_iso"), "activity record has wall timestamps")
	tf.equal(record.get("sim_day"), 2, "activity record has simulated day")
	tf.equal(record.get("sim_minute"), 5, "activity record has simulated minute")
	tf.equal(record.get("actor_name"), "Ada", "activity record has actor name")
	tf.equal(record.get("event_type"), "thought", "activity record has event type")
	tf.equal(record.get("text"), "I should check the crops.", "activity record preserves exact text")
	logger.close()
	var lines := FileAccess.get_file_as_string(path).strip_edges().split("\n")
	var parsed: Variant = JSON.parse_string(lines[0])
	tf.check(parsed is Dictionary and parsed.get("metadata", {}).get("action") == "inspect",
		"flushed JSONL line preserves metadata")
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute)

func _seed_items(tf: TestFramework) -> void:
	tf.begin_suite("Separate crop seeds and edible produce")
	for crop: String in ["carrot", "potato", "tomato"]:
		var seed := String(Crops.TYPES[crop].seed)
		tf.equal(Items.DEFINITIONS[seed].category, "seed", crop + " has a dedicated seed item")
		tf.equal(Crops.from_seed(seed), crop, crop + " seed maps to its crop")
		tf.check(VoxelWorld.PickupArt.icon(seed) != null, crop + " seed has inventory artwork")
		tf.check(VillagerTasks.validate_request({"action": "plant", "crop": crop, "soil": [1, 1, 1]}) == "",
			crop + " remains an accepted planting task")
	tf.equal(Crops.from_seed("carrot"), "", "edible carrots are not planting material")
	tf.equal(Crops.from_seed("potato"), "", "edible potatoes are not planting material")
	tf.equal(Crops.from_seed("tomato_seed"), "tomato", "legacy tomato seeds remain plantable")
	var state := SurvivalState.new(8)
	state.inventory.add("carrot_seeds")
	state.inventory.add("carrot")
	state.needs.satiety = 0.0
	tf.equal(state.inventory.slot_at(state.meal_slot()).get("item", ""), "carrot",
		"a villager can eat a carrot while retaining separate seeds")
	var world := _small_world()
	var soil := Vector3i(6, 10, 6)
	world.set_block(soil, Blocks.FARMLAND)
	state.inventory.remove("carrot_seeds")
	tf.check(FarmActions.validate(world, state.inventory, "plant", soil, "carrot") != "",
		"edible carrots alone cannot satisfy a carrot planting prerequisite")
	state.inventory.add("carrot_seeds")
	tf.equal(FarmActions.validate(world, state.inventory, "plant", soil, "carrot"), "",
		"dedicated carrot seeds satisfy the planting prerequisite")
	world.free()
	for crop: String in ["carrot", "potato", "tomato"]:
		var output := Crops.harvest_yield(crop, Vector3i(17, 11, 23), 3297930436)
		var seeds := String(Crops.TYPES[crop].seed)
		tf.check(int(output.get(seeds, 0)) in [1, 2], crop + " crop harvest returns one or two seeds")
		tf.equal(output, Crops.harvest_yield(crop, Vector3i(17, 11, 23), 3297930436),
			crop + " seed yield is stable for its plot and world seed")
		tf.equal(int(output.get(crop, 0)), 3, crop + " keeps its existing edible harvest yield")
	for entry: Array in [[Blocks.WILD_CARROT, "carrot", "carrot_seeds"],
		[Blocks.WILD_POTATO, "potato", "potato_seeds"], [Blocks.WILD_TOMATO, "tomato", "tomato_seeds"]]:
		var output := Items.harvest_yields(int(entry[0]), Vector3i(5, 11, 7), 99)
		tf.check(int(output.get(String(entry[1]), 0)) >= 1, "wild plant returns edible " + String(entry[1]))
		tf.check(int(output.get(String(entry[2]), 0)) >= 1, "wild plant returns its dedicated seeds")

func _inventory(tf: TestFramework) -> void:
	tf.begin_suite("Inventory transactions")
	var bag := Inventory.new(2)
	tf.equal(bag.add("log", 17), "", "logs split across two slots")
	tf.equal(bag.stacks(), [{"item":"log","count":16}, {"item":"log","count":1}], "each stack respects its limit")
	var before := bag.save_data()
	tf.check(bag.add("stone") != "", "distinct item requires a free slot")
	tf.check(bag.remove("log", 18) != "", "failed removal reports insufficient items")
	tf.check(bag.add("missing") != "" and bag.add("stone", -1) != "", "unknown and negative additions fail")
	tf.check(bag.remove("log", 1.5) != "", "fractional removal is rejected without truncating")
	tf.equal(bag.save_data(), before, "failed transactions leave every stack intact")
	var other := Inventory.new(1)
	other.add("stone", 16)
	tf.check(bag.transfer(other, "log", 16) != "", "full destination rejects transfer")
	tf.equal(bag.count("log"), 17, "rejected transfer keeps source")
	tf.equal(other.count("stone"), 16, "rejected transfer keeps destination")
	other.remove("stone", 16)
	tf.equal(bag.transfer(other, "log", 10), "", "transfer succeeds")
	tf.equal([bag.count("log"), other.count("log")], [7,10], "transfer conserves items")
	tf.check(bag.transfer(bag, "log", 1) != "", "self transfer rejected")
	tf.check(bag.equip("stone_axe") != "", "cannot equip unowned tool")
	bag.add("stone_axe")
	tf.equal(bag.equip("stone_axe"), "", "owned tool can be equipped")
	bag.remove("stone_axe")
	tf.equal(bag.equipped, "", "removing last equipped tool clears selection")
	before = bag.save_data()
	for bad: Variant in [
		{"stacks":[{"item":"log","count":1.5}]}, {"stacks":[{"item":"log","count":17}]},
		{"stacks":[{"item":"stone","count":0}]}, {"stacks":[{"item":"???","count":1}]},
		{"stacks":[],"equipped":"stone_axe"}, {"stacks":[{}, {}, {}]}, null]:
		tf.check(bag.restore(bad) != "", "invalid saved stack or tool rejected")
	tf.equal(bag.save_data(), before, "invalid load keeps the live inventory")

func _recipes(tf: TestFramework) -> void:
	tf.begin_suite("Shared crafting")
	for obsolete: String in ["wooden_axe", "wooden_pickaxe"]:
		tf.check(not Items.DEFINITIONS.has(obsolete) and not Recipes.DEFINITIONS.has(obsolete), "retired tool unavailable: " + obsolete)
	var bag := Inventory.new()
	bag.add("log", 4)
	tf.equal(Recipes.craft(bag, "plank", 4), "", "craft four batches of planks")
	tf.equal(bag.count("plank"), 16, "recipe output scales by batch")
	tf.equal(bag.count("log"), 0, "all four ingredients consumed")
	Recipes.craft(bag, "stick", 2)
	bag.add("stone", 6)
	for tool: String in ["stone_axe", "stone_pickaxe"]:
		tf.equal(Recipes.craft(bag, tool, 1, Recipes.Access.WORKBENCH), "", "craft " + tool)
		tf.equal(bag.count(tool), 1, "one finished " + tool)
	var before := bag.save_data()
	var preview := Recipes.preview(bag, "stone_axe", 1, Recipes.Access.WORKBENCH)
	tf.check(not bool(preview["ok"]), "recipe preview reports an unavailable recipe")
	tf.check((preview["missing"] as Dictionary).has("stone"), "recipe preview lists the missing ingredient")
	tf.equal(preview["output"], 1, "recipe preview reports the batch output")
	tf.equal(bag.save_data(), before, "recipe preview never spends ingredients")
	tf.check(bool(Recipes.preview(bag, "stick")["ok"]), "recipe preview detects a craftable recipe")
	tf.check(Recipes.craft(bag, "stone_axe", 1, Recipes.Access.WORKBENCH) != "", "missing ingredients reject recipe")
	tf.check(Recipes.craft(bag, "unknown") != "" and Recipes.craft(bag, "plank", 0) != "", "unknown recipe or invalid batch rejected")
	tf.check(Recipes.craft(bag, "plank", 1.5) != "", "fractional crafting batch rejected")
	tf.equal(bag.save_data(), before, "failed recipes spend nothing")
	var small := Inventory.new(1)
	small.add("log", 2)
	tf.check(Recipes.craft(small, "plank") != "", "output cannot displace remaining ingredients")
	tf.equal(small.count("log"), 2, "no ingredient lost to overflow")
	tf.equal(Recipes.craft(small, "plank", 2), "", "batch can use the slot its ingredients free")

func _nutrition_values(tf: TestFramework) -> void:
	tf.begin_suite("Round 2A tiered nutrition values")
	var expected := {
		"food": {"satiety": 8.0, "hydration": 5.0, "seconds": 5.0},
		"wheat": {"satiety": 6.0, "hydration": 0.0, "seconds": 5.0},
		"apple": {"satiety": 10.0, "hydration": 0.0, "seconds": 5.0},
		"melon_slice": {"satiety": 16.0, "hydration": 12.0, "seconds": 6.0},
		"tomato": {"satiety": 14.0, "hydration": 10.0, "seconds": 6.0},
		"carrot": {"satiety": 18.0, "hydration": 4.0, "seconds": 6.0},
		"potato": {"satiety": 20.0, "hydration": 2.0, "seconds": 7.0},
		"coconut": {"satiety": 24.0, "hydration": 28.0, "seconds": 8.0},
		"baked_potato": {"satiety": 34.0, "hydration": 2.0, "seconds": 8.0},
		"bread": {"satiety": 42.0, "hydration": 0.0, "seconds": 10.0},
		"vegetable_soup": {"satiety": 48.0, "hydration": 25.0, "seconds": 10.0},
		"hearty_vegetable_stew": {"satiety": 75.0, "hydration": 30.0, "seconds": 14.0},
		"water": {"satiety": 0.0, "hydration": 30.0, "seconds": 4.0},
	}
	for item: String in expected:
		tf.equal(SurvivalBalance.nutrition(item), expected[item], item + " nutrition matches Round 2A")

func _time_and_needs(tf: TestFramework) -> void:
	tf.begin_suite("Clock and survival reserves")
	var clock := SimulationClock.new()
	clock.day_seconds = 240
	clock.set_time(23, 50)
	tf.equal(clock.advance(5, true), 0.0, "paused clock advances no minutes")
	tf.equal(clock.minute_of_day(), 1430, "paused time stays fixed")
	tf.equal(clock.advance(5), 30.0, "configured day length drives time")
	tf.equal(clock.label(), "Day 2   00:20", "midnight increments the day")
	tf.check(not clock.set_time(24, 0), "invalid hour rejected")
	var copy := SimulationClock.new()
	tf.equal(copy.restore(clock.save_data()), "", "clock round-trip validates")
	tf.equal(copy.save_data(), clock.save_data(), "clock keeps day fraction and duration")
	var actor := SurvivalState.new()
	tf.check(actor.can_sprint(), "full reserves allow sprinting")
	var split := SurvivalState.new()
	actor.advance(120)
	for _i in range(12):
		split.advance(10)
	for key: String in SurvivalState.RATES:
		tf.check(is_equal_approx(actor.needs[key], split.needs[key]), "step-independent " + key)
	actor.advance(1e6)
	tf.equal(actor.needs.energy, 0.0, "depletion clamps at zero")
	tf.check(not actor.can_sprint(), "critical reserves limit exertion")
	tf.equal(actor.recover("eat"), "", "eating consumes berries")
	tf.equal(actor.inventory.count("food"), 1, "food debited exactly once")
	tf.equal(actor.needs.satiety, 0.0, "eating does not fill the meter instantly")
	tf.check(actor.pending_gain("satiety") > 0.0, "eating queues gradual satiety restoration")
	tf.equal(actor.recover("drink"), "", "drinking uses a filled container")
	tf.equal([actor.inventory.count("water"), actor.inventory.count("empty_flask")], [0,1], "empty flask is retained")
	var prior: float = actor.needs.hydration
	tf.check(actor.recover("drink") != "" and actor.needs.hydration == prior, "empty flask cannot restore thirst")
	actor.tick_restoration(30.0)
	tf.equal(actor.needs.satiety, 8.0, "berries restore eight satiety over their period")
	tf.equal(actor.needs.hydration, 35.0, "water and berries restore their hydration")
	tf.equal(actor.pending_total(), 0.0, "a finished restoration leaves nothing pending")
	actor.advance(180.0, 0.0, SurvivalState.GROUND_GAIN_PER_HOUR)
	tf.equal(actor.needs.energy, 18.0, "ground rest restores six energy per simulated hour")
	tf.check(not actor.can_sprint(), "one berry does not restore sprint on its own")
	actor.needs.satiety = 60.0
	actor.needs.hydration = 60.0
	tf.check(actor.can_sprint(), "eating, drinking and resting restore sprint")
	actor.advance(600.0, 0.0, SurvivalState.BED_GAIN_PER_HOUR)
	tf.equal(actor.needs.energy, 100.0, "recovery clamps at 100")

func _death_and_state_logging(tf: TestFramework) -> void:
	tf.begin_suite("Real death, needs freeze, NPC state log and invalid-water retry")
	tf.equal(VillagerTasks.route_timeout_for_steps(1), VillagerTasks.TIMEOUT,
		"short task routes retain the existing active-time deadline")
	tf.equal(VillagerTasks.route_timeout_for_steps(100), 178.5,
		"long validated routes receive a bounded path-length allowance")
	tf.equal(VillagerTasks.route_timeout_for_steps(1000), VillagerTasks.MAX_ROUTE_TIMEOUT,
		"route-derived task time remains capped")
	var needs := SurvivalState.new()
	needs.needs.satiety = 0.0
	needs.needs.hydration = 10.0
	needs.advance(60.0)
	tf.check(is_equal_approx(needs.needs.hydration, 6.4), "empty satiety accelerates hydration drain by 1.5x")
	tf.check(not needs.is_dead(), "zero satiety alone is not lethal")
	needs.needs.energy = 0.0
	tf.check(not needs.is_dead(), "zero energy remains non-lethal")
	needs.needs.hydration = 0.0
	tf.check(needs.is_dead(), "zero hydration is lethal regardless of energy")

	var player := Player.new()
	player.building_tool = BuildingTool.new()
	player.survival_mode = false
	player.survival.needs.satiety = 50.0
	player.survival.needs.hydration = 50.0
	player.advance_needs(60.0)
	tf.equal(player.survival.needs, {"satiety":50.0,"hydration":50.0,"energy":100.0}, "creative mode freezes all player needs")
	player.survival_mode = true
	player.needs_frozen = true
	player.advance_needs(60.0)
	tf.equal(player.survival.needs.satiety, 50.0, "freeze_needs override pauses player reserves in survival")
	var command_owner := ConsoleMainProbe.new()
	command_owner.player = player
	var console := DevConsole.new()
	console.setup(command_owner)
	console._register_commands()
	tf.equal(console.execute("freeze_needs off"), "Player needs unfrozen.", "freeze_needs console command switches the override off")
	tf.check(not player.needs_frozen, "console command updates player state")
	console.free()
	command_owner.free()

	var player_death_signal: Array[String] = []
	player.died.connect(func(cause: String) -> void: player_death_signal.append(cause))
	player.survival.needs.hydration = 0.01
	player.advance_needs(60.0)
	tf.check(player.is_dead and player_death_signal == ["dehydration"] and not player.controls_active, "player dehydration emits the death signal and disables controls")
	var main_script: Script = load("res://scripts/main.gd")
	var main: Variant = main_script.new()
	var menu_signal: Array[String] = []
	main.player_death_screen_requested.connect(func(cause: String) -> void: menu_signal.append(cause))
	main.call("_on_player_died", "dehydration")
	tf.equal(menu_signal, ["dehydration"], "player death requests the death screen/menu flow instead of reloading a save")
	main.free()
	player.building_tool.free()
	player.free()

	var world := _small_world()
	var manager := NpcManager.new()
	manager.world = world
	var npc := Villager.new()
	npc.npc_id = "vlg_1"
	npc.display_name = "Ada"
	npc.world = world
	npc.position = Vector3(6.5, 11.0, 6.5)
	npc.survival.inventory.add("log", 3)
	npc.tasks.current = {"request":{"action":"gather","resource":"wood"},"status":"running","retries":0,"collected":0,"remaining":60.0,"maintenance":false,"task_id":"vlg_1:1"}
	npc.tasks.suspended = {"request":{"action":"drink"},"status":"suspended","retries":0,"collected":0,"remaining":45.0,"maintenance":false,"task_id":"vlg_1:2"}
	var death_task_ids: Array[String] = []
	npc.tasks.finished.connect(func(result: Dictionary) -> void:
		if result.get("status", "") == "cancelled":
			death_task_ids.append(String(result.get("task_id", ""))))
	manager.npcs.append(npc)
	npc.survival.needs.satiety = 0.0
	npc.survival.needs.hydration = 10.0
	var llm_observation := LlmObservationBuilder.new(manager, npc).build()
	tf.check(String(llm_observation.get("survival_warning", "")).contains("hydration drains 1.5x faster"),
		"LLM villager context warns that zero satiety accelerates dehydration")
	var death_notice: Array[String] = []
	manager.villager_died.connect(func(dead: Villager, details: Dictionary) -> void:
		if dead == npc and details.get("cause", "") == "dehydration":
			death_notice.append(dead.npc_id))
	tf.check(manager.kill_villager(npc), "manager applies a villager death exactly once")
	tf.check(death_task_ids.has("vlg_1:1") and death_task_ids.has("vlg_1:2") and death_task_ids.size() == 2,
		"death terminalizes both the active and suspended task exactly once")
	tf.check(npc.is_dead and npc.tasks.current.is_empty() and npc.request_task({"action":"rest"}).status == "failed", "dead villager has no task and rejects further AI work")
	tf.equal(npc.survival.inventory.count("log"), 0, "death clears inventory after dropping it")
	var complete_loot_found := false
	for drop: Node in world.drops.values():
		if drop.get_meta("item", "") == "log" and int(drop.get_meta("count", 0)) == 3:
			complete_loot_found = true
	tf.check(death_notice == ["vlg_1"] and complete_loot_found, "death announces and drops the complete inventory stack")
	var dead_entry := npc.to_save_entry()
	tf.equal(SaveManager.validate_npcs([dead_entry], true), "", "dead villager death state and body timer validate in saves")
	var restored_corpse := Villager.new()
	restored_corpse.npc_id = "vlg_1"
	restored_corpse.world = world
	manager._restore_dead_state(restored_corpse, dead_entry)
	tf.check(restored_corpse.is_dead and restored_corpse.death_expires_minutes == npc.death_expires_minutes,
		"restoring a saved corpse does not revive it or reset its persistence timer")
	restored_corpse.free()
	world.clock.total_minutes = npc.death_started_minutes + 359.0
	manager.advance_dead_bodies()
	tf.check(manager.npcs.has(npc), "dead body persists before six in-game hours")
	world.clock.total_minutes = npc.death_started_minutes + 360.0
	manager.advance_dead_bodies()
	tf.check(manager.npcs.is_empty(), "dead body is removed after six in-game hours")
	manager.free()
	var edge_npc := Villager.new()
	edge_npc.world = world
	edge_npc.position = Vector3(6.5, 11.0, 6.5)
	edge_npc._last_safe_position = edge_npc.position
	edge_npc.tasks.current = {"request":{"action":"drink"},"status":"running","retries":0,"collected":0,"remaining":60.0,"maintenance":true,"task_id":"edge:1"}
	edge_npc.tasks.suspended = {"request":{"action":"gather","resource":"food"},"status":"suspended","retries":0,"collected":0,"remaining":45.0,"maintenance":false,"task_id":"edge:2"}
	var edge_terminal_results: Array[Dictionary] = []
	edge_npc.tasks.finished.connect(func(result: Dictionary) -> void: edge_terminal_results.append(result))
	edge_npc.position = Vector3(200.0, -2.0, 6.5)
	tf.check(edge_npc._recover_from_world_bounds(), "villager leaving finite terrain returns to its last safe grounded position")
	tf.equal(edge_npc.position, Vector3(6.5, 11.0, 6.5), "world-edge recovery restores a valid walkable position")
	tf.check(edge_npc.tasks.current.is_empty() and edge_npc.tasks.suspended.is_empty() and edge_terminal_results.size() == 2,
		"world-edge recovery cancels both the active need and suspended job cleanly")
	edge_npc.free()
	world.free()

	var log_path := RecordingPaths.recording_dir().path_join("test_npc_state_%d.jsonl" % OS.get_process_id())
	var log_world := _small_world()
	var logger := NpcStateLogger.new()
	tf.equal(logger.start(log_path), "", "NPC state log accepts one opt-in path")
	var logged_npc := Villager.new()
	logged_npc.npc_id = "vlg_2"
	logged_npc.display_name = "Milo"
	logged_npc.world = log_world
	logged_npc.survival.inventory.add("carrot_seeds", 2)
	var log_clock := SimulationClock.new()
	log_clock.total_minutes = 75.0
	logger.record_snapshot(logged_npc, log_clock)
	logged_npc.is_dead = true
	logged_npc.death_cause = "dehydration"
	logged_npc.death_controller_mode = "llm"
	logged_npc.death_started_minutes = 75.0
	logged_npc.death_expires_minutes = 435.0
	logger.record_snapshot(logged_npc, log_clock, "death")
	logger.close()
	var log_lines := FileAccess.get_file_as_string(log_path).strip_edges().split("\n")
	var log_record: Variant = JSON.parse_string(log_lines[0])
	var death_record: Variant = JSON.parse_string(log_lines[1]) if log_lines.size() > 1 else null
	tf.check(log_lines.size() == 2 and log_record is Dictionary and log_record.get("actor_name", "") == "Milo" and log_record.get("sim_day", 0) == 1 and log_record.get("sim_minute", -1) == 75, "NPC state logger writes compact interval snapshots as JSONL")
	tf.check(log_record is Dictionary and log_record.get("inventory", {}).get("carrot_seeds", 0) == 2 and log_record.has("current_task") and log_record.has("dehydration_accelerated"), "NPC state snapshot includes task, seed inventory and needs metadata")
	tf.check(death_record is Dictionary and death_record.get("event_type", "") == "death" and death_record.get("alive", true) == false and death_record.get("cause", "") == "dehydration" and death_record.get("controller_mode", "") == "llm", "NPC death snapshot keeps cause, dead state and original controller mode")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(log_path))
	logged_npc.free()
	log_world.free()

	var water_world := _small_world()
	var water_cell := Vector3i(8, 11, 8)
	water_world.set_block(water_cell, Blocks.SPRING)
	var water_npc := Villager.new()
	water_npc.world = water_world
	water_npc.position = Vector3(7.5, 11.0, 8.5)
	# Feet just below the walkable surface, as seen on the Arid bank.
	var physical_start := Vector3i(3, 10, 8)
	var route_search := ResourceSearch.new(physical_start)
	var route := route_search.step(water_world, Blocks.SPRING, {})
	for step_index in 256:
		if route.status != "searching":
			break
		route = route_search.step(water_world, Blocks.SPRING, {})
	tf.check(route_search.matches_origin(physical_start), "water discovery remains anchored to the stationary actor")
	tf.check(route.get("status") == "found" and route.get("start") == VoxelNavigation.snap_to_walkable(water_world, physical_start).cell, "water route advertises its walkable starting cell")
	var replacement_stand := water_npc.tasks._water_refill_stand(water_npc, water_cell)
	tf.check(replacement_stand != Vector3i.ZERO and replacement_stand != water_npc.get_cell(), "invalid current water stand is excluded while selecting a replacement")
	var second_water_stand := water_npc.tasks._water_refill_stand(water_npc, water_cell, replacement_stand)
	tf.check(second_water_stand == Vector3i.ZERO or second_water_stand != replacement_stand,
		"failed water reach validation can select a different adjacent stand")
	water_npc.remember_resource(water_cell, "water", Blocks.SPRING, replacement_stand, 0.0)
	water_npc.tasks.current = {"request":{"action":"drink"},"status":"running","retries":0}
	water_npc.tasks._target = water_cell
	water_npc.tasks._target_stand = replacement_stand
	water_npc.tasks.current["route_timeout_applied"] = true
	tf.check(water_npc.tasks._move_to_alternate_water_stand(water_npc),
		"failed actual-position water reach redirects to another adjacent stand")
	tf.check(not bool(water_npc.tasks.current.get("route_timeout_applied", true)),
		"water stand redirect starts a fresh bounded route timeout")
	water_npc.tasks._memory_active = true
	water_npc.tasks._retry(water_npc, "No reachable stand beside water.")
	var water_memory := water_npc.resource_candidates("water", water_npc.get_cell(), 48.0)
	var still_available := false
	for entry: Dictionary in water_memory:
		if ResourceMemory.cell_of(entry) == water_cell and bool(entry.get("available", false)):
			still_available = true
	tf.check(not still_available, "invalidated drink source is retired from memory before the next retry")
	tf.equal(float(water_npc.tasks._timed_out_water_sources.get(water_cell, 0.0)), water_world.clock.total_minutes + VillagerTasks.WATER_APPROACH_TIMEOUT_BACKOFF_MINUTES,
		"invalidated drink approach stores a short source-specific backoff")
	var timeout_tasks := VillagerTasks.new()
	timeout_tasks._start(water_npc, {"action":"drink"}, true)
	timeout_tasks._target = water_cell
	timeout_tasks._target_stand = replacement_stand
	timeout_tasks._memory_active = true
	timeout_tasks._finish(water_npc, "failed", "Task timed out.")
	tf.check(float(timeout_tasks._timed_out_water_sources.get(water_cell, 0.0)) == water_world.clock.total_minutes + VillagerTasks.WATER_APPROACH_TIMEOUT_BACKOFF_MINUTES,
		"timed-out water approach stores a short source-specific backoff")
	timeout_tasks._start(water_npc, {"action":"drink"}, true)
	tf.check(timeout_tasks._skip.has(water_cell), "the next drink task skips the recently timed-out water source")
	water_world.clock.total_minutes += VillagerTasks.WATER_APPROACH_TIMEOUT_BACKOFF_MINUTES + 1.0
	timeout_tasks._start(water_npc, {"action":"drink"}, true)
	tf.check(not timeout_tasks._skip.has(water_cell), "water source becomes eligible again after the short backoff")
	var food_timeout_tasks := VillagerTasks.new()
	food_timeout_tasks._start(water_npc, {"action":"eat"}, true)
	food_timeout_tasks._search = ResourceSearch.new(water_npc.get_cell())
	food_timeout_tasks._search.status = "searching"
	food_timeout_tasks._finish(water_npc, "failed", "Task timed out.")
	tf.check(float(food_timeout_tasks._food_search_timeout_backoffs.get(Blocks.BUSH, 0.0))
		== water_world.clock.total_minutes + VillagerTasks.FOOD_SEARCH_TIMEOUT_BACKOFF_MINUTES,
		"timed-out food discovery temporarily backs off its current candidate")
	food_timeout_tasks._start(water_npc, {"action":"eat"}, true)
	tf.equal(food_timeout_tasks._food_fallback_block(water_npc), Blocks.NATURAL_PALM,
		"the next hungry search advances to another wild-food candidate after a timeout")
	water_world.clock.total_minutes += VillagerTasks.FOOD_SEARCH_TIMEOUT_BACKOFF_MINUTES + 1.0
	food_timeout_tasks._start(water_npc, {"action":"eat"}, true)
	tf.equal(food_timeout_tasks._food_fallback_block(water_npc), Blocks.BUSH,
		"timed-out wild-food candidates become searchable again after the bounded backoff")
	for direction: Vector2i in VoxelNavigation.DIRS_4:
		var nearby_stand := water_cell + Vector3i(direction.x, 0, direction.y)
		if nearby_stand != water_npc.get_cell():
			water_world.set_block(nearby_stand, Blocks.STONE)
	var shoreline_stand := water_npc.tasks._water_refill_stand(water_npc, water_cell)
	tf.check(shoreline_stand != Vector3i.ZERO and shoreline_stand.distance_to(water_cell) > 1.0,
		"water search finds an interactable stand when every direct shoreline cell is blocked")
	water_npc.free()
	water_world.free()

func _small_world() -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = 1
	world.chunks_z = 1
	var chunk := Chunk.new(Vector2i.ZERO)
	world.chunks[Vector2i.ZERO] = chunk
	for x in range(16):
		for z in range(16):
			chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	return world

func _campfire_permanent(tf: TestFramework) -> void:
	tf.begin_suite("Permanent campfire and water-bucket pickup gate")
	var world := _small_world()
	var cell := Vector3i(6, 11, 6)
	tf.check(world.place_campfire(cell, 0, 0.0), "campfire places without fuel")
	var state := world.fire_sources.get_state(cell)
	tf.check(state != null and not state.is_burning() and is_equal_approx(state.stored_fuel, 0.0), "new permanent campfire has no fuel reserve")
	tf.check(world.fire_sources.ignite(cell), "permanent campfire can be lit")
	world.fire_sources.advance(1e6)
	tf.check(world.fire_sources.is_burning(cell) and is_equal_approx(state.burn_remaining, 0.0), "lit campfire burns indefinitely without fuel drain")
	tf.check(not world.remove_campfire(cell), "lit campfire cannot be picked up")
	var bag := Inventory.new()
	bag.add("bucket_water")
	var slot := -1
	for index in range(bag.capacity):
		if bag.slot_at(index).item == "bucket_water":
			slot = index
			break
	tf.equal(world.fire_sources.extinguish_with_bucket(cell, bag, slot), "", "water bucket extinguishes campfire transactionally")
	tf.equal([bag.count("bucket_water"), bag.count("bucket_empty")], [0, 1], "extinguishing returns an empty bucket")
	tf.check(world.remove_campfire(cell), "extinguished campfire can be picked up")
	world.clear()

func _area_need_search_suppression(tf: TestFramework) -> void:
	tf.begin_suite("Area-scoped survival search suppression")
	var world := _small_world()
	var npc := Villager.new()
	npc.world = world
	npc.npc_id = "search_probe"
	npc.home_cell = Vector3i(8, 11, 8)
	npc.position = Vector3(8.5, 11.0, 8.5)
	var jobs := npc.tasks
	tf.equal(jobs._need_threshold(npc, "satiety"), VillagerTasks.PREVENTIVE_SATIETY,
		"empty-handed villager starts food discovery at the preventive threshold")
	npc.survival.inventory.add("food")
	tf.equal(jobs._need_threshold(npc, "satiety"), jobs.preventive_threshold,
		"carried food keeps its existing preventive consumption threshold")
	npc.survival.inventory.remove("food", 1)
	jobs.current = {"maintenance": true}
	jobs._record_area_need_suppression(npc, {
		"action": "eat", "status": "failed",
		"diagnostics": {"code": "RESOURCE_NOT_FOUND", "resource": Blocks.BUSH, "search_origin": [8, 11, 8]},
	})
	tf.check(jobs._area_need_search_suppressed(npc, "food"), "conclusive food absence suppresses an immediate repeat in the same area")
	npc.remember_resource(Vector3i(9, 11, 8), "berry", Blocks.BERRY_BUSH, Vector3i(8, 11, 8), 0.0, "test")
	tf.check(not jobs._area_need_search_suppressed(npc, "food"), "new food knowledge reopens discovery immediately")
	jobs._record_area_need_suppression(npc, {
		"action": "eat", "status": "failed",
		"diagnostics": {"code": "RESOURCE_NOT_FOUND", "resource": Blocks.BUSH, "search_origin": [8, 11, 8]},
	})
	npc.position = Vector3(40.5, 11.0, 8.5)
	tf.check(jobs._area_need_search_suppressed(npc, "food"), "ordinary movement within the settlement area does not reopen a blind food search")
	npc.position = Vector3(140.5, 11.0, 8.5)
	tf.check(not jobs._area_need_search_suppressed(npc, "food"), "moving into a new area reopens food discovery")
	npc.position = Vector3(8.5, 11.0, 8.5)
	jobs._record_area_need_suppression(npc, {
		"action": "drink", "status": "failed",
		"diagnostics": {"code": "SEARCH_BUDGET_EXHAUSTED", "resource": Blocks.SPRING, "search_origin": [8, 11, 8]},
	})
	tf.check(jobs._area_need_search_suppressed(npc, "water"), "budget-exhausted water search suppresses an immediate repeat")
	npc.remember_resource(Vector3i(10, 11, 8), "water", Blocks.SPRING, Vector3i(9, 11, 8), 0.0, "test")
	tf.check(not jobs._area_need_search_suppressed(npc, "water"), "new remembered water reopens source routing immediately")
	jobs._record_area_need_suppression(npc, {
		"action": "drink", "status": "failed",
		"diagnostics": {"code": "SEARCH_BUDGET_EXHAUSTED", "resource": Blocks.SPRING, "search_origin": [8, 11, 8]},
	})
	world.clock.total_minutes += VillagerTasks.WATER_SEARCH_BACKOFF_MINUTES
	tf.check(not jobs._area_need_search_suppressed(npc, "water"), "water discovery becomes eligible after the bounded backoff")
	npc.free()
	world.clear()

func _critical_hydrating_food_fallback(tf: TestFramework) -> void:
	tf.begin_suite("Critical hydration uses carried hydrating food")
	var world := _small_world()
	var npc := Villager.new()
	npc.world = world
	npc.npc_id = "hydration_probe"
	npc.position = world.spawn_position
	npc.survival.inventory.restore({"stacks": [], "equipped": ""})
	npc.survival.inventory.add("coconut")
	npc.survival.needs.satiety = 60.0
	npc.survival.needs.hydration = SurvivalState.CRITICAL_RESERVE - 10.0
	npc.survival.queue_restoration("hydration", 3.0, 8.0)
	var water_source := Vector3i(9, 11, 8)
	world.set_block(water_source, Blocks.SPRING)
	var jobs := VillagerTasks.new()
	jobs.active_objective = {"kind":"water", "phase":"resolve_prereq", "target_pos":Vector3i.ZERO,
		"target_id":"", "started_at":0.0, "attempt_sig":"", "failure_count":0}
	jobs._start(npc, {"action":"drink"}, true)
	jobs._target = water_source
	jobs._phase = "approaching"
	jobs._check_needs(npc, 0.1)
	tf.equal(jobs.current.get("request", {}).get("action", ""), "eat",
		"critical dehydration cancels a maintenance water retry when carried food restores hydration")
	tf.equal(jobs.last_need_result.get("status", ""), "cancelled",
		"displaced water attempt receives a terminal cancellation result")
	tf.check(jobs._water_source_timed_out(water_source, world.clock.total_minutes),
		"emergency interruption backs off its currently approached water source")
	jobs.tick(npc, 0.1)
	tf.equal(jobs.last_need_result.get("status", ""), "completed",
		"authoritative eat action consumes the hydrating meal")
	tf.equal(npc.survival.inventory.count("coconut"), 0, "one carried coconut is consumed")
	tf.check(npc.survival.pending_gain("hydration") > 0.0,
		"coconut queues hydration restoration before the next water approach")
	jobs._start(npc, {"action":"drink"}, true)
	tf.check(jobs._skip.has(water_source),
		"the next water discovery skips the interrupted source during its backoff")
	jobs.cancel(npc)
	var buffered := VillagerTasks.new()
	npc.survival.inventory.add("coconut")
	npc.survival.needs.hydration = 10.0
	npc.survival.pending.hydration.clear()
	npc.survival.queue_restoration("hydration", 15.0, 8.0)
	buffered.active_objective = {"kind":"water", "phase":"resolve_prereq", "target_pos":Vector3i.ZERO,
		"target_id":"", "started_at":0.0, "attempt_sig":"", "failure_count":0}
	buffered._start(npc, {"action":"drink"}, true)
	buffered._check_needs(npc, 0.1)
	tf.equal(buffered.current.get("request", {}).get("action", ""), "drink",
		"pending hydration above critical preserves the current water attempt")
	npc.free()
	world.clear()

func _seeded_replant_priority(tf: TestFramework) -> void:
	tf.begin_suite("Replanting seeded settlement plots")
	var world := _small_world()
	var npc := Villager.new()
	npc.world = world
	npc.home_cell = Vector3i(8, 11, 8)
	npc.position = Vector3(8.5, 11.0, 8.5)
	npc.survival.inventory.restore({"stacks": [], "equipped": ""})
	npc.survival.inventory.add("carrot_seeds")
	var dry_soil := Vector3i(8, 10, 9)
	var empty_soil := Vector3i(9, 10, 8)
	world.set_block(dry_soil, Blocks.FARMLAND)
	world.set_block(dry_soil + Vector3i.UP, Blocks.CARROT)
	world.farm.plots[dry_soil].growth = 20.0
	world.farm.plots[dry_soil].moisture = 0.0
	world.set_block(empty_soil, Blocks.FARMLAND)
	var job := VillagerFarming.next_job(npc, BedSites.NONE)
	tf.equal(job.get("action", ""), "plant", "a carried seed is replanted before noncritical crop watering")
	tf.equal(job.get("soil", []), VillagerRest.coordinates(empty_soil), "replant work selects the nearest empty settlement plot")
	npc.free()
	world.clear()

func _wheat_seed_fallback(tf: TestFramework) -> void:
	tf.begin_suite("Biome-compatible first farm seed")
	var world := _small_world()
	var npc := Villager.new()
	npc.world = world
	npc.home_cell = Vector3i(8, 11, 8)
	npc.position = Vector3(8.5, 11.0, 8.5)
	npc.survival.inventory.restore({"stacks": [], "equipped": ""})
	var soil := Vector3i(8, 10, 9)
	world.set_block(soil, Blocks.FARMLAND)
	var job := VillagerFarming.next_job(npc, BedSites.NONE)
	tf.equal([job.get("action", ""), job.get("resource", "")], ["gather", "wheat_seed"],
		"an unseeded first plot requests the tall-grass seed before biome-specific rare seeds")
	npc.free()
	world.clear()

func _rain_weather(tf: TestFramework) -> void:
	tf.begin_suite("Lightweight rain weather, farm moisture and watering")
	var expected := {
		"tropical": [1440.0, 2880.0, 180.0, 360.0],
		"temperate": [2880.0, 4320.0, 180.0, 300.0],
		"highland": [2880.0, 4320.0, 180.0, 300.0],
		"arid": [11520.0, 14400.0, 120.0, 180.0],
	}
	for biome: String in expected:
		var profile: Dictionary = VoxelWorld.RAIN_PROFILES[biome]
		tf.equal([
			profile["min_interval_minutes"], profile["max_interval_minutes"],
			profile["min_duration_minutes"], profile["max_duration_minutes"],
		], expected[biome], biome + " rain interval and duration bounds match")
	var world := _small_world()
	world.generation_settings = GenerationSettings.preset("tropical")
	tf.equal(world.weather_biome(), "tropical", "tropical preset selects the tropical rain profile")
	world.generation_settings = GenerationSettings.preset("arid")
	tf.equal(world.weather_biome(), "arid", "arid preset selects the arid rain profile")
	world.generation_settings = GenerationSettings.preset("highland")
	tf.equal(world.weather_biome(), "highland", "highland preset selects the highland rain profile")
	world.generation_settings = GenerationSettings.preset("tropical")
	world.is_raining = false
	world.rain_remaining_minutes = 0.0
	world.next_rain_minutes = 10.0
	world.advance_weather(4.0)
	tf.check(not world.is_raining and is_equal_approx(world.next_rain_minutes, 6.0), "dry weather counts down only by simulated minutes")
	world.advance_weather(6.0)
	tf.check(world.is_raining, "rain starts when the dry countdown elapses")
	tf.check(world.rain_remaining_minutes >= 180.0 and world.rain_remaining_minutes <= 360.0,
		"tropical rain lasts three to six in-game hours")
	var remaining := world.rain_remaining_minutes
	world.advance_weather(30.0)
	tf.check(world.is_raining and is_equal_approx(world.rain_remaining_minutes, remaining - 30.0),
		"active rain counts down by simulated minutes")
	world.advance_weather(world.rain_remaining_minutes)
	tf.check(not world.is_raining and world.rain_remaining_minutes == 0.0, "rain ends when its remaining minutes elapse")
	tf.check(world.next_rain_minutes >= 1440.0 and world.next_rain_minutes <= 2880.0,
		"the next tropical shower waits one to two in-game days")
	world.is_raining = true
	world.rain_remaining_minutes = 123.5
	world.next_rain_minutes = 0.0
	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	tf.check(payload.has("weather"), "weather is written to the save payload")
	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(payload), "", "weather save loads")
	tf.check(loaded.is_raining and is_equal_approx(loaded.rain_remaining_minutes, 123.5),
		"active rain state persists across save and load")
	world.is_raining = false
	world.rain_remaining_minutes = 0.0
	world.next_rain_minutes = 987.0
	var dry_payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	tf.equal(loaded.apply_save_data(dry_payload), "", "dry weather save loads")
	tf.check(not loaded.is_raining and is_equal_approx(loaded.next_rain_minutes, 987.0),
		"dry countdown persists across save and load")
	var legacy := dry_payload.duplicate(true)
	legacy.erase("weather")
	tf.equal(loaded.apply_save_data(legacy), "", "older saves without weather still load")
	tf.check(not loaded.is_raining and loaded.next_rain_minutes > 0.0,
		"older saves receive a safe dry weather default")
	loaded.free()
	world.free()

	var farm_world := _small_world()
	var soil := Vector3i(8, 10, 9)
	farm_world.set_block(soil, Blocks.FARMLAND)
	farm_world.set_block(soil + Vector3i.UP, Blocks.CARROT)
	var plot: Agriculture.Plot = farm_world.farm.plots[soil]
	tf.check(plot != null and not plot.irrigated, "rain fixture plot is non-irrigated")
	plot.moisture = 0.0
	farm_world.is_raining = true
	farm_world.farm.advance(Agriculture.UPDATE_MINUTES)
	tf.check(plot.moisture > 0.0 and plot.moisture <= Agriculture.MOIST_MINUTES,
		"rain adds moisture to non-irrigated farmland on the farm tick")
	plot.moisture = Agriculture.MOIST_MINUTES - 5.0
	farm_world.farm.advance(Agriculture.UPDATE_MINUTES)
	tf.equal(plot.moisture, Agriculture.MOIST_MINUTES, "rain moisture never exceeds MOIST_MINUTES")
	farm_world.free()

	var npc_world := _small_world()
	var npc_soil := Vector3i(8, 10, 9)
	npc_world.set_block(npc_soil, Blocks.FARMLAND)
	npc_world.set_block(npc_soil + Vector3i.UP, Blocks.CARROT)
	var npc_plot: Agriculture.Plot = npc_world.farm.plots[npc_soil]
	npc_plot.growth = 20.0
	npc_plot.moisture = 0.0
	var npc := Villager.new()
	npc.world = npc_world
	npc.home_cell = Vector3i(8, 11, 8)
	npc.position = Vector3(8.5, 11.0, 8.5)
	npc.survival.inventory.restore({"stacks": [], "equipped": ""})
	npc.survival.inventory.add("bucket_water")
	npc_world.is_raining = false
	var dry_job := VillagerFarming.next_job(npc, BedSites.NONE)
	tf.equal(dry_job.get("action", ""), "water", "dry non-irrigated crop requests bucket watering")
	npc_world.is_raining = true
	var wet_job := VillagerFarming.next_job(npc, BedSites.NONE)
	tf.check(wet_job.get("action", "") != "water" and wet_job.get("action", "") != "fill_bucket",
		"rain suppresses redundant NPC bucket watering jobs")
	npc.free()
	npc_world.free()

	tf.check(AudioLibrary.AMBIENCE.has("lake") and AudioLibrary.AMBIENCE.has("rain"),
		"lake and rain ambience beds are mapped")
	tf.check(AudioLibrary.LOOPING_AMBIENCE.has("lake") and AudioLibrary.LOOPING_AMBIENCE.has("rain"),
		"lake and rain ambience beds loop")
	var audio_world := _small_world()
	audio_world.biome_environment = {"sea_level": 12}
	tf.check(
		AmbienceController.is_ocean_cell(audio_world, Vector3i(4, 12, 4))
		and not AmbienceController.is_ocean_cell(audio_world, Vector3i(4, 13, 4)),
		"sea-level water uses ocean ambience and inland water above it uses lake ambience"
	)
	audio_world.free()

func _autonomous_campfire_cooking(tf: TestFramework) -> void:
	tf.begin_suite("Village controller establishes a campfire and cooks")
	var world := _small_world()
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.home_cell = Vector3i(8, 11, 8)
	npc.position = world.spawn_position
	var controller := VillageController.new()
	controller.setup(1234, npc.home_cell)
	npc.set_controller(controller)
	var bag := npc.survival.inventory
	bag.add("campfire")
	bag.add("potato")
	npc.survival.needs.satiety = 80.0
	var fire_cell := controller._campfire_spot(npc)
	tf.check(fire_cell != FireSources.NO_CELL, "controller finds a bounded valid settlement campfire site")
	if fire_cell == FireSources.NO_CELL:
		npc.free()
		world.free()
		return
	var stands := world.fire_sources.interaction_cells(world, fire_cell)
	tf.check(not stands.is_empty(), "campfire site has a validated adjacent stand")
	if stands.is_empty():
		npc.free()
		world.free()
		return
	npc.position = Vector3(stands[0]) + Vector3(0.5, 0.0, 0.5)
	controller._work_in = 0.0
	controller.update(npc, 1.0)
	tf.equal(npc.tasks.current.request.get("action", ""), "place_campfire", "controller generates campfire placement when cookable food is carried")
	npc.tasks.tick(npc, 0.1)
	tf.check(world.fire_sources.is_burning(fire_cell) and bag.count("campfire") == 0, "villager places and lights a permanent campfire")
	controller._work_in = 0.0
	controller.update(npc, 1.0)
	tf.equal(npc.tasks.current.request.get("action", ""), "tend_campfire", "controller generates a baked-potato cooking candidate")
	npc.tasks.tick(npc, 0.1)
	tf.equal(bag.count("potato"), 0, "auto_service deposits raw potato at the station")
	var station := world.campfire_station(fire_cell)
	tf.equal([station.input.count("potato"), station.recipe(), world.fire_sources.is_burning(fire_cell)], [1, "baked_potato", true], "auto_service leaves the recipe cooking over a lit fire")
	world.campfire_cooking.advance(ProcessingRecipes.seconds("baked_potato"), world.fire_sources)
	tf.equal(station.output.count("baked_potato"), 1, "the active campfire station completes its selected recipe")
	tf.equal(controller._ready_output_recipe(station), "baked_potato", "controller recognizes the completed recipe output")
	tf.equal(npc.tasks.current.request.get("action", ""), "tend_campfire", "cooking task stays active while the recipe processes")
	npc.tasks.tick(npc, 0.1)
	tf.equal(bag.count("baked_potato"), 1, "villager collects the cooked meal through auto_service")
	npc.survival.needs.satiety = 0.0
	npc.tasks._cooldowns["eat"] = 0.0
	for _tick in range(3):
		npc.tasks.tick(npc, 0.1)
	tf.equal(npc.tasks.last_need_result.get("action", ""), "eat", "hungry villager transitions from cooking to eating")
	tf.check(npc.survival.pending_gain("satiety") > 0.0, "collected cooked food restores satiety through the survival transaction")
	npc.free()
	world.clear()

func _highland_berry_generation(tf: TestFramework) -> void:
	tf.begin_suite("Highland berry generation balance")
	var settings := GenSettings.preset("highland")
	var old_count := _generated_berry_count(3297930436, WorldGenerator.V18_FOOD_BALANCE, settings)
	var version_19_count := _generated_berry_count(3297930436, WorldGenerator.V19_HIGHLAND_FOOD, settings)
	var new_count := _generated_berry_count(3297930436, WorldGenerator.NATURAL_VERSION, settings)
	tf.equal(WorldGenerator.NATURAL_VERSION, 20, "highland food tuning uses a new generator version")
	tf.check(version_19_count > old_count, "version 19 increases Highland berry patches")
	tf.check(new_count > version_19_count, "version 20 further increases Highland berry patches")
	var temperate_old := _generated_berry_count(3297930436, WorldGenerator.V18_FOOD_BALANCE, GenSettings.preset("temperate"))
	var temperate_new := _generated_berry_count(3297930436, WorldGenerator.NATURAL_VERSION, GenSettings.preset("temperate"))
	tf.equal(temperate_new, temperate_old, "Highland berry tuning leaves Temperate generation unchanged")

func _generated_berry_count(seed_value: int, version: int, settings: Dictionary) -> int:
	var chunks := {}
	for z in range(8):
		for x in range(8):
			chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	WorldGenerator.generate(chunks, seed_value, 8, 8, version, settings)
	var count := 0
	for chunk: Chunk in chunks.values():
		count += chunk.blocks.count(Blocks.BUSH) + chunk.blocks.count(Blocks.BERRY_BUSH)
	return count

func _harvesting(tf: TestFramework) -> void:
	tf.begin_suite("Timed voxel harvests")
	tf.equal(Items.harvest_yields(Blocks.BUSH, Vector3i(1, 11, 1), 3297930436).get("food", 0), 4,
		"wild berry bushes yield four edible berries per harvest")
	tf.equal(Items.harvest_yields(Blocks.BERRY_BUSH, Vector3i(2, 11, 1), 3297930436).get("food", 0), 4,
		"modern berry bushes use the same four-berry yield")
	var world := _small_world()
	var bag := Inventory.new()
	var work := HarvestAction.new()
	var cell := Vector3i(5,11,5)
	var eye := Vector3(5.5, 12.4, 7.5)
	var adjacent := cell + Vector3i.LEFT
	world.set_block(cell, Blocks.WOOD)
	world.set_block(adjacent, Blocks.WOOD, true)
	tf.equal(work.begin(world, bag, eye, cell), "", "hand chopping bootstraps survival")
	var hand_time := work.duration
	tf.equal(work.advance(world, bag, eye, 0.2).status, "running", "an unfinished swing produces no drop")
	tf.equal([bag.count("log"), world.get_block(cell)], [0, Blocks.WOOD], "world and bag agree during a swing")
	world.set_block(cell, Blocks.STONE)
	tf.equal(work.advance(world, bag, eye, 2).status, "failed", "replacement during work invalidates target")
	tf.check(work.begin(world, bag, eye, cell) != "", "stone requires a pickaxe")
	world.set_block(cell, Blocks.WOOD)
	bag.add("stone_axe")
	bag.equip("stone_axe")
	tf.equal(work.begin(world, bag, eye, cell), "", "axe can chop wood")
	tf.check(work.duration < hand_time, "equipping axe shortens action time")
	tf.equal(work.advance(world, bag, eye, work.duration).status, "completed", "completed swing collects output")
	tf.equal(work.advance(world, bag, eye, work.duration).status, "failed", "finished swing cannot be replayed")
	tf.equal([bag.count("log"), world.get_block(cell), world.get_block(adjacent)], [1, Blocks.AIR, Blocks.WOOD], "one log collected and neighbouring construction preserved")
	tf.check(work.begin(world, bag, eye, adjacent, true) != "", "autonomous gathering protects builder-placed wood")
	world.set_block(cell, Blocks.STONE)
	bag.add("stone_pickaxe")
	bag.equip("stone_pickaxe")
	tf.equal(work.begin(world, bag, eye, cell), "", "stone pickaxe can mine stone")
	tf.equal(work.advance(world, bag, eye, work.duration).item, "stone", "stone block explicitly maps to stone item")
	world.set_block(cell, Blocks.WOOD)
	var full := Inventory.new(1)
	full.add("stone", 16)
	work.begin(world, full, eye, cell)
	tf.equal(work.advance(world, full, eye, work.duration).status, "failed", "full bag rejects completed harvest")
	tf.equal(world.get_block(cell), Blocks.WOOD, "resource stays in world when bag is full")
	tf.check(work.begin(world, bag, eye + Vector3(8,0,0), cell) != "", "distant harvest rejected")
	world.set_block(cell + Vector3i.BACK + Vector3i.UP, Blocks.STONE)
	world.set_block(cell + Vector3i.BACK, Blocks.STONE)
	tf.check(work.begin(world, bag, eye, cell) != "", "mining through wall rejected")
	var post := Vector3i(2, 13, 2)
	world.set_block(post, Blocks.WOOD)
	world.set_blocks([{"position":post,"block":Blocks.WOOD}, {"position":post + Vector3i.UP,"block":Blocks.PLANKS}], true)
	tf.check(world.placed_resources.has(post), "building protects a natural log incorporated into a structure")
	var plant := Vector3i(3,11,4)
	world.set_block(plant, Blocks.BUSH, true)
	world.remove_block(plant + Vector3i.DOWN)
	tf.check(not world.placed_resources.has(plant), "removing support clears ownership of the uprooted bush")
	world.free()

func _foraging_part2(tf: TestFramework) -> void:
	tf.begin_suite("Part 2 ferns, apples, melons and berry rebalance")
	# Ferns keep a shared plant shape and now yield wild seeds plus a small
	# chance at an apple.
	tf.check(Vegetation.SHAPES.has(Blocks.NATURAL_FERN), "fern has a Vegetation shape entry")
	tf.check(Vegetation.mesh_for(Blocks.NATURAL_FERN) != null, "fern builds a valid shared plant mesh")
	var fern_rule: Dictionary = Items.HARVEST.get(Blocks.NATURAL_FERN, {})
	tf.check(bool(Vegetation.SHAPES.has(Blocks.NATURAL_FERN)) and not fern_rule.is_empty(), "fern has a harvest rule")
	tf.equal(String(fern_rule.get("item", "")), "wheat_seed", "fern drops wild seeds")
	tf.equal(String(fern_rule.get("bonus_item", "")), "apple", "fern has a small apple bonus")
	tf.check(float(fern_rule.get("bonus_chance", 0.0)) > 0.0 and float(fern_rule.get("bonus_chance", 0.0)) < 0.5,
		"fern apple chance is small")
	# Apple and melon slice nutrition and item registrations.
	tf.equal(Items.DEFINITIONS.get("apple", {}).get("category", ""), "food", "apple is a registered food item")
	tf.equal(SurvivalBalance.nutrition("apple"), {"satiety": 10.0, "hydration": 0.0, "seconds": 5.0}, "apple nutrition matches spec")
	tf.equal(Items.DEFINITIONS.get("melon_slice", {}).get("category", ""), "food", "melon slice is a registered food item")
	tf.equal(SurvivalBalance.nutrition("melon_slice"), {"satiety": 16.0, "hydration": 12.0, "seconds": 6.0}, "melon slice nutrition matches spec")
	tf.equal(Items.DEFINITIONS.get("melon_seeds", {}).get("category", ""), "seed", "melon seeds are a registered seed item")
	for icon_id: String in ["apple", "melon_slice", "melon_seeds"]:
		tf.check(VoxelWorld.PickupArt.icon(icon_id) != null, icon_id + " has inventory artwork")
	# Melon block, atlas faces, harvest rule and crop registration.
	var melon_definition: Dictionary = Blocks.DEFINITIONS.get(Blocks.MELON, {})
	tf.check(bool(melon_definition.get("solid", false)) and bool(melon_definition.get("opaque", false)) and bool(melon_definition.get("placeable", false)),
		"melon is a solid, opaque, placeable block")
	tf.check(Blocks.face_uv_rect(Blocks.MELON, Vector3i.UP) != Blocks.face_uv_rect(Blocks.MELON, Vector3i.RIGHT),
		"melon top and side use different atlas tiles")
	var melon_rule: Dictionary = Items.HARVEST.get(Blocks.MELON, {})
	tf.equal(String(melon_rule.get("item", "")), "melon_slice", "melon block harvests into slices")
	tf.equal([int(melon_rule.get("quantity_min", 0)), int(melon_rule.get("quantity_max", 0))], [3, 5], "melon drops a 3 to 5 slice range")
	tf.equal(String(melon_rule.get("bonus_item", "")), "melon_seeds", "melon has a seed bonus")
	for sample in range(12):
		var melon_yield := Items.harvest_yields(Blocks.MELON, Vector3i(sample, 11, 7), 99)
		var slices := int(melon_yield.get("melon_slice", 0))
		tf.check(slices >= 3 and slices <= 5, "melon harvest slice count stays inside the 3 to 5 range")
		tf.equal(melon_yield, Items.harvest_yields(Blocks.MELON, Vector3i(sample, 11, 7), 99), "melon yield is stable for its cell")
	tf.equal(Crops.from_seed("melon_seeds"), "melon", "melon seeds map to the melon crop")
	tf.equal(Crops.from_block(Blocks.MELON), "melon", "melon block maps to the melon crop")
	tf.check(Crops.TYPES.has("melon") and int(Crops.TYPES["melon"].block) == Blocks.MELON, "melon crop is registered")
	tf.equal(String(Crops.TYPES["melon"].seed), "melon_seeds", "melon crop uses melon seeds")
	var melon_output := Crops.harvest_yield("melon", Vector3i(17, 11, 23), 3297930436)
	tf.equal(int(melon_output.get("melon_slice", 0)), 3, "melon crop harvest returns three slices")
	tf.check(int(melon_output.get("melon_seeds", 0)) in [1, 2], "melon crop harvest returns one or two seeds")
	# Villagers classify and gather the new food sources.
	tf.equal(ResourceKinds.category_for_block(Blocks.NATURAL_FERN), "apple", "NPCs classify ferns as apples")
	tf.equal(ResourceKinds.category_for_block(Blocks.MELON), "melon", "NPCs classify wild melons as melons")
	tf.equal(ResourceKinds.category_for_block(Blocks.NATURAL_PALM), "coconut", "NPCs classify palms as coconuts")
	tf.check(VillagerTasks.RESOURCES.has("apple") and VillagerTasks.RESOURCES.has("melon") and VillagerTasks.RESOURCES.has("melon_seeds"),
		"NPC gather resources include apple and melon")
	tf.equal(int(VillagerTasks.RESOURCES.get("coconut", Blocks.AIR)), Blocks.NATURAL_PALM,
		"NPC gather resources include coconuts from palms")
	tf.equal(ResourceKinds.category_for_task_resource("melon_seeds"), "melon", "NPC melon seed requests map to melon memory")
	tf.equal(ResourceKinds.category_for_task_resource("coconut"), "coconut", "NPC coconut searches share coconut memory")
	# Version gating for wild clusters.
	tf.check(WorldGenerator.uses_melon_clusters(15) and not WorldGenerator.uses_melon_clusters(14),
		"natural melon clusters are gated to version 15")
	tf.equal(WorldGenerator.MELON_CLUSTER_MAX, 2, "wild melon clusters contain at most two blocks")
	tf.equal(WorldGenerator.MELON_CHANCE_TROPICAL, 0.004, "tropical melon cluster chance is reduced")
	tf.equal(WorldGenerator.MELON_CHANCE_TEMPERATE, 0.001, "temperate melon cluster chance remains rare")
	tf.equal(WorldGenerator.ROUND5_BERRY_ALLOCATION, 0.58, "berry bush allocation is slightly reduced")
	tf.equal(WorldGenerator.FERN_SCATTER_FACTOR, 0.55, "fern scatter allocation is raised for visibility")
	tf.equal(Items.harvest_seconds(Blocks.MELON, ""), 5.0, "wild melon takes five seconds to break")
	var fern_mesh := Trees.mesh_for(Blocks.NATURAL_FERN, 4)
	tf.check(fern_mesh != null and fern_mesh.get_surface_count() > 0,
		"fern marker builds a visible low-poly tree mesh")

func _wild_food_fallback_and_dev_commands(tf: TestFramework) -> void:
	tf.begin_suite("Wild-food maintenance fallback and weather dev command")
	var world := _small_world()
	var npc := Villager.new()
	npc.world = world
	npc.npc_id = "melon_eater_probe"
	npc.position = Vector3(8.5, 11.0, 8.5)
	_clear_food_inventory(npc.survival.inventory)
	npc.survival.needs.satiety = 0.0
	var melon := Vector3i(9, 11, 8)
	var melon_set := world.set_block(melon, Blocks.MELON)
	tf.check(melon_set and world.get_block(melon) == Blocks.MELON,
		"wild melon is accepted above grass instead of being removed as an unsupported farm crop")
	var tasks := npc.tasks
	tasks._start(npc, {"action": "eat"}, true)
	for _step in range(2200):
		if tasks.current.is_empty():
			break
		tasks.tick(npc, 0.25)
	tf.equal(tasks.last_need_result.get("status", ""), "completed",
		"empty-handed hungry villager finds and eats a nearby wild melon")
	tf.check(npc.survival.inventory.count("melon_slice") in [2, 3, 4],
		"wild melon harvest supplies slices and immediately consumes one")
	tf.check(npc.survival.pending.satiety.size() > 0,
		"eating the wild melon begins satiety restoration")
	_clear_food_inventory(npc.survival.inventory)
	npc.survival.pending.satiety.clear()
	npc.survival.needs.satiety = 0.0
	tf.check(world.set_block(melon, Blocks.NATURAL_PALM), "test palm is placed as a wild coconut source")
	tasks._start(npc, {"action": "eat"}, true)
	for _step in range(2200):
		if tasks.current.is_empty():
			break
		tasks.tick(npc, 0.25)
	tf.equal(tasks.last_need_result.get("status", ""), "completed",
		"empty-handed hungry villager finds and eats a coconut from a nearby palm")
	tf.equal(npc.survival.inventory.count("coconut"), 2,
		"palm harvest leaves two coconuts after eating one")
	tf.equal(npc.survival.inventory.count("log"), 5,
		"coconut search preserves the palm's authoritative log drops")

	var farmed_melon := melon + Vector3i(0, 1, 0)
	world.set_block(melon, Blocks.FARMLAND)
	world.set_block(farmed_melon, Blocks.MELON)
	tasks.current = {"request": {"action": "gather", "resource": "melon"}}
	tf.check(tasks._is_excluded_farmed_melon(npc, Blocks.MELON, farmed_melon),
		"generic melon gathering excludes melons planted above farmland")
	world.set_block(farmed_melon, Blocks.AIR)
	world.set_block(melon, Blocks.GRASS)
	tf.check(not tasks._is_excluded_farmed_melon(npc, Blocks.MELON, farmed_melon),
		"generic melon gathering still accepts wild melons")
	npc.free()
	world.free()

	var empty_world := _small_world()
	var gatherer := Villager.new()
	gatherer.world = empty_world
	gatherer.npc_id = "absent_melon_probe"
	gatherer.position = empty_world.spawn_position
	var gather_tasks := gatherer.tasks
	var inventory_before := gatherer.survival.inventory.save_data()
	gather_tasks._start(gatherer, {"action": "gather", "resource": "melon"}, false)
	for _step in range(2200):
		if gather_tasks.current.is_empty():
			break
		gather_tasks.tick(gatherer, 0.25)
	tf.equal(gather_tasks.last_result.get("status", ""), "failed",
		"searching an empty world for wild melon fails cleanly")
	tf.equal(gatherer.survival.inventory.save_data(), inventory_before,
		"failed melon search leaves inventory unchanged")
	gatherer.free()
	empty_world.free()

	var console_world := _small_world()
	var owner := ConsoleMainProbe.new()
	owner.world = console_world
	owner.player = Player.new()
	var console := DevConsole.new()
	console.setup(owner)
	console._register_commands()
	tf.check(console.registry.has_command("rain"), "rain toggle command is registered")
	tf.equal(console.execute("rain on"), "Rain enabled.", "rain command enables rain immediately")
	tf.check(console_world.is_raining, "rain command updates authoritative weather state")
	tf.equal(console.execute("rain off"), "Rain disabled.", "rain command disables rain immediately")
	var all_result := console.execute("give_all consumables 1")
	tf.check(all_result.contains("apple ×1") and all_result.contains("melon_slice ×1")
		and all_result.contains("melon_seeds ×1"),
		"give_all consumables includes apples, melon slices and melon seeds")
	console.free()
	owner.free()
	console_world.free()

func _clear_food_inventory(bag: Inventory) -> void:
	for item: String in Items.ids_for_group("consumables"):
		if String(Items.DEFINITIONS[item].get("category", "")) == "food":
			bag.remove(item, bag.count(item))

func _water_refill(tf: TestFramework) -> void:
	tf.begin_suite("Refilling at natural water")
	var world := _small_world()
	for x in range(7, 10):
		for z in range(7, 10):
			world.set_block(Vector3i(x, 11, z), Blocks.SPRING)
	var bag := Inventory.new()
	bag.add("empty_flask")
	var error := HarvestAction.refill(world, bag, Vector3(8.5, 12.5, 10.5))
	tf.equal(error, "", "a reachable natural water body accepts the existing refill action")
	tf.equal([bag.count("water"), bag.count("empty_flask")], [1, 0], "water refill exchanges the flask atomically")
	var before := bag.save_data()
	error = HarvestAction.refill(world, bag, Vector3(8.5, 12.5, 14.5))
	tf.check(error != "" and bag.save_data() == before, "out-of-reach water cannot refill or change inventory")
	world.free()

func _inventory_dropping(tf: TestFramework) -> void:
	tf.begin_suite("Player inventory drop transactions")
	var world := _small_world()
	var player := Player.new()
	player.world = world
	player.position = world.spawn_position
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	player.survival.inventory = bag
	bag.add("log", 4)
	var panel := InventoryPanel.new()
	panel._build()
	panel.player = player
	panel.world = world
	panel._bag = bag
	var notices: Array[String] = []
	panel.action_feedback.connect(func(text: String, _kind: String) -> void: notices.append(text))
	bag.click_slot(0)
	panel._drop_selected(false)
	tf.equal(bag.count("log"), 3, "Drop 1 debits the held source stack")
	tf.equal(world.drops.size(), 1, "Drop 1 spawns exactly one world pile")
	var cell: Vector3i = world.drops.keys()[0]
	tf.check(world.is_walkable(cell) and cell.z < player.position.z - 1.5,
		"dropped item lands on clear supported ground in front of the player")
	tf.equal(world.drops[cell].get_meta("count"), 1, "world pile holds the debited count")
	tf.check(not notices.is_empty() and notices[0].contains("Dropped"), "player drop announces activity feedback")
	panel._drop_selected(true)
	tf.equal(bag.count("log"), 0, "Drop stack debits the remaining selected stack")
	var total := 0
	for node: Node in world.drops.values():
		total += int(node.get_meta("count"))
	tf.equal(total, 4, "single and stack drops conserve all items")
	bag.add("stone", 2)
	bag.click_slot(0, true)
	var before := bag.save_data()
	var held := bag.cursor_stack()
	tf.check(bag.drop_slot_with_edit(0, 1, func(_stack: Dictionary) -> bool: return false) != "",
		"rejected world edit rejects inventory debit")
	tf.equal([bag.save_data(), bag.cursor_stack()], [before, held], "failed drop preserves inventory and held cursor")
	bag.settle_cursor()
	player.position = Vector3(-10, 11, -10)
	tf.check(player.drop_inventory_item(0, 1) != "" and bag.count("stone") == 2,
		"no supported nearby landing rejects drop without losing items")
	player.position = world.spawn_position
	bag.add_torch_instance("used_torch", 123.0, func() -> bool: return true)
	var torch_slot := -1
	for index in range(bag.capacity):
		if bag.slot_at(index).get("item") == "used_torch":
			torch_slot = index
	tf.equal(player.drop_inventory_item(torch_slot, 1), "", "torch instance can be dropped")
	var torches: Array = world.drops.values().filter(func(node: Node) -> bool: return node.get_meta("item") == "used_torch")
	tf.check(torches.size() == 1 and float(torches[0].get_meta("burn_remaining")) == 123.0,
		"dropped torch retains its remaining burn time")
	panel.free()
	player.free()
	world.free()

func _ground_items(tf: TestFramework) -> void:
	tf.begin_suite("Ground item transactions")
	var world := _small_world()
	var bag := Inventory.new(1)
	var cell := Vector3i(8,11,8)
	var eye := Vector3(8.5,12.4,10.5)
	var work := HarvestAction.new()
	world.set_block(cell, Blocks.WOOD)
	work.begin(world, bag, eye, cell)
	tf.equal(work.advance(world, bag, eye, work.duration, true).status, "completed", "player harvest makes a world drop")
	tf.equal(bag.count("log"), 0, "harvest does not also credit the bag")
	world.spawn_drop(cell, "log", 2)
	bag.add("log", 15)
	world.collect_near(Vector3(cell), bag)
	world.collect_near(Vector3(cell), bag)
	tf.equal([bag.count("log"), world.drops[cell].get_meta("count")], [16, 2], "full bag preserves partial pickup remainder")
	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	tf.equal(world.apply_save_data(payload), "", "ground pile reloads")
	tf.equal(world.apply_save_data(payload), "", "reloading the same pile replaces the old session")
	# Water is allowed to share a cell with a pickup so saved drops do not
	# become invalid after the flow simulation reaches them.
	world.set_block(cell, Blocks.FLOW_FIRST)
	var submerged_payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	tf.equal(world.apply_save_data(submerged_payload), "", "ground pile submerged by water reloads")
	tf.check(world.drops.has(cell), "submerged ground pile is preserved")
	tf.equal(world.get_block(cell), Blocks.FLOW_FIRST, "water remains under a submerged ground pile")
	bag.remove("log", 2)
	world.collect_near(Vector3(cell), bag)
	tf.check(world.drops.is_empty() and bag.count("log") == 16, "remaining items collected exactly once")
	world.spawn_drop(cell, "log")
	world.clear()
	tf.check(world.drops.is_empty(), "reset clears ground items")
	world.free()

func _tasks(tf: TestFramework) -> void:
	tf.begin_suite("Local task execution")
	var world := _small_world()
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.position = world.spawn_position
	# Keep this task-executor fixture focused on the explicit jobs below; recipe
	# ingredients are covered by the dedicated cooking checks.
	for ingredient: String in ["potato", "wheat", "carrot", "tomato", "water_bucket", "wooden_bowl"]:
		npc.survival.inventory.remove(ingredient, npc.survival.inventory.count(ingredient))
	var jobs := npc.tasks
	tf.equal(npc.request_task(["gather"]).status, "failed", "controller endpoint rejects a non-object request")
	for invalid: Variant in [{}, {"action":"console","text":"tp 0 0 0"},
		{"action":"gather","resource":"wood","quantity":-1}, {"action":"move","destination":[0,20.5,0]},
		{"action":"craft","recipe":"house"}, {"action":"rest","code":"anything"}]:
		tf.check(VillagerTasks.validate_request(invalid) != "", "malformed or unregistered intention rejected")
	var request := {"action":"gather","resource":"wood","quantity":2}
	world.set_block(Vector3i(9,11,8), Blocks.WOOD)
	world.set_block(Vector3i(8,11,9), Blocks.WOOD)
	tf.equal(jobs.submit(npc, request).status, "pending", "valid intention queued")
	tf.equal(jobs.submit(npc, request).status, "failed", "second request cannot replace active work")
	# Bare-handed tree work is a sustained ten-second action.
	jobs.tick(npc, SurvivalBalance.TREE_HAND_SECONDS + 0.5)
	tf.equal(jobs.current.collected, 1, "partial gather tracks committed units")
	npc.survival.needs.satiety = 20.0
	jobs.tick(npc, 0.1)
	tf.equal(jobs.visual_activity(), "wood", "executor exposes chopping only during resource work")
	tf.equal(jobs.current.request.action, "gather", "moderate hunger allows work to continue")
	npc.survival.needs.satiety = 4.0
	jobs.tick(npc, 0.1)
	tf.equal(jobs.visual_activity(), "", "need interruption clears the previous work pose")
	tf.equal(jobs.last_need_result.get("action"), "eat", "critical hunger triggers a local meal")
	tf.equal(jobs.current.collected, 1, "suspended job resumes with committed progress")
	jobs.tick(npc, SurvivalBalance.TREE_HAND_SECONDS + 0.5)
	tf.equal(jobs.visual_activity(), "", "completed task releases work pose")
	tf.equal(jobs.last_result.get("status"), "completed", "resumed gather completes")
	tf.equal(npc.survival.inventory.count("log"), 2, "interruption never duplicates a log")
	npc.survival.tick_restoration(10.0)
	tf.check(npc.survival.needs.satiety > 4.0, "the meal restores satiety gradually after the interruption")
	# Crafting is checked on its own; a starving actor would correctly interrupt it.
	npc.survival.needs.satiety = 100.0
	npc.survival.needs.hydration = 100.0
	jobs.submit(npc, {"action":"craft","recipe":"plank","quantity":2})
	jobs.tick(npc, 0.1)
	tf.equal(npc.survival.inventory.count("plank"), 0, "crafting spends nothing until its timer completes")
	jobs.tick(npc, SurvivalBalance.craft_seconds("plank") + 0.1)
	tf.equal(npc.survival.inventory.count("plank"), 8, "NPC uses the same recipe transaction")
	jobs.submit(npc, {"action":"craft","recipe":"stick"})
	jobs.tick(npc, 0.1)
	jobs.tick(npc, SurvivalBalance.craft_seconds("stick") + 0.1)
	var seam := Vector3i(9,11,8)
	world.set_block(seam, Blocks.LOOSE_STONE)
	jobs.submit(npc, {"action":"gather","resource":"stone"})
	jobs.tick(npc, 2.0)
	tf.equal(npc.survival.inventory.count("stone"), 3, "bare hands collect the whole deposit")
	jobs.submit(npc, {"action":"craft","recipe":"stone_pickaxe"})
	jobs.tick(npc, 0.1)
	jobs.tick(npc, SurvivalBalance.craft_seconds("stone_pickaxe") + 0.1)
	world.set_block(seam, Blocks.STONE)
	jobs.submit(npc, {"action":"gather","resource":"stone"})
	jobs.tick(npc, SurvivalBalance.STONE_PICKAXE_SECONDS + 0.5)
	tf.equal(npc.survival.inventory.count("stone"), 1, "crafted pickaxe mines stone")
	# No food is available, so the meal task has to search and fail.
	_clear_food_inventory(npc.survival.inventory)
	npc.survival.needs.satiety = 0.0
	jobs._need_latched.erase("satiety")
	jobs._need_suppressed_signatures.erase("food")
	jobs._area_need_suppressions.clear()
	jobs._cooldowns["eat"] = 0.0
	jobs.tick(npc, 0.1)
	for tick in range(2200):
		jobs.tick(npc, 0.1)
		if jobs.current.is_empty():
			break
	tf.equal(jobs.last_need_result.get("status"), "failed", "unavailable food yields a result")
	npc.survival.inventory.add("food")
	jobs.tick(npc, 1.0)
	tf.equal([jobs.last_need_result.get("status", ""), npc.survival.inventory.count("food")], ["completed", 0],
		"new food inventory permits an immediate retry after a failed need")
	jobs.submit(npc, request)
	for _i in range(80):
		jobs.tick(npc, 0.1)
	tf.check(jobs.last_result.get("reason", "").contains("search area"), "exhausted local resource search stops")
	npc.survival.needs.satiety = 100.0
	jobs.submit(npc, request)
	jobs.tick(npc, VillagerTasks.TIMEOUT + 1)
	tf.equal(jobs.last_result.get("reason"), "Task timed out.", "timeout stops pending work")
	jobs.submit(npc, request)
	npc._navigation_request = NavigationSearch.new(world, npc.get_cell(), npc.get_cell() + Vector3i(4, 0, 0),
		NavigationPolicy.STANDARD_NODES, VoxelNavigation.MAX_DROP)
	jobs._phase = "approaching"
	jobs.tick(npc, VillagerTasks.TIMEOUT + 1)
	tf.equal(jobs.last_result.get("reason"), "Task timed out.", "pending navigation consumes the bounded task timeout")
	tf.check(jobs.current.is_empty() and npc._navigation_request == null,
		"a stalled navigation request releases the villager to choose a fresh need task")
	jobs.current = {"request":{"action":"drink"}}
	jobs.rest.phase = "grounded"
	tf.check(not jobs._should_pause_task_timeout(npc), "grounded rest state never pauses an active drink timeout")
	jobs.current.request.action = "rest"
	jobs.rest.phase = "sleeping"
	tf.check(jobs._should_pause_task_timeout(npc), "a villager sleeping during an actual rest task pauses its active timeout")
	jobs.current = {}
	jobs.rest.reset(npc)
	jobs.submit(npc, request)
	tf.equal(jobs.cancel(npc).status, "cancelled", "cancellation yields a terminal result")
	tf.check(jobs.current.is_empty() and npc.path.is_empty(), "cancel clears movement and unfinished work")
	var first := Vector3i(9,11,8)
	var alternate := Vector3i(8,11,9)
	world.set_block(first, Blocks.WOOD)
	world.set_block(alternate, Blocks.WOOD)
	npc.request_task({"action":"gather","resource":"wood"})
	jobs.tick(npc, 0.1)
	world.remove_block(first)
	jobs.tick(npc, 0.1)
	# The edit invalidates the active target and consumes one bounded task retry.
	# Discovery resumes on the following tick, with the vanished cell excluded.
	tf.check(jobs._skip.has(first), "vanished work target is excluded from the retry search")
	jobs.tick(npc, 0.1)
	tf.equal(jobs._target, alternate, "vanished work target is not reused")
	jobs.tick(npc, SurvivalBalance.TREE_HAND_SECONDS + 0.5)
	tf.check(jobs.last_result.get("status") == "completed" and world.get_block(alternate) == Blocks.AIR, "NPC retargets and collects only the remaining resource")
	npc.request_task(request)
	npc.survival.inventory.exchange({"water":1}, {"empty_flask":1})
	npc.survival.tick_restoration(20.0)
	npc.survival.needs.hydration = 2.0
	jobs.tick(npc, 0.1)
	tf.equal(jobs.suspended.get("status"), "suspended", "a multi-tick critical need suspends active work")
	var checkpoint := jobs.save_data()
	tf.equal(VillagerTasks.validate_checkpoint(checkpoint), "", "suspended and active tasks form a valid checkpoint")
	var resumed := VillagerTasks.new()
	tf.equal(resumed.restore(checkpoint), "", "interrupted task checkpoint restores")
	for _i in range(80):
		resumed.tick(npc, 0.1)
		if not resumed.last_need_result.is_empty():
			break
	tf.equal(resumed.last_need_result.get("status"), "failed", "no reachable water source yields a bounded result")
	tf.equal(resumed.current.get("request"), request, "work resumes after an unavailable critical supply")
	var hungry := VillagerTasks.new()
	npc.survival.needs.hydration = 100
	npc.survival.needs.satiety = 4
	npc.survival.inventory.remove("food", npc.survival.inventory.count("food"))
	world.set_block(alternate, Blocks.BUSH)
	hungry.tick(npc, 1.0)
	npc.survival.tick_restoration(6.0)
	tf.check(hungry.last_need_result.get("status") == "completed" and npc.survival.needs.satiety > 4, "critical hunger harvests a reachable bush and eats")
	var interruption := VillagerTasks.new()
	var interrupted_outcomes: Array[Dictionary] = []
	var interruption_starts: Array[Dictionary] = []
	interruption.finished.connect(func(result: Dictionary) -> void: interrupted_outcomes.append(result))
	interruption.started.connect(func(task: Dictionary) -> void: interruption_starts.append(task))
	npc.survival.needs = {"satiety": 100.0, "hydration": 100.0, "energy": 2.0}
	npc.survival.inventory.add("food")
	interruption.tick(npc, 0.1)
	tf.check(interruption.current.get("maintenance", false) and interruption.current.get("request", {}).get("action", "") == "rest", "critical energy starts maintenance rest")
	npc.survival.needs.satiety = 0.0
	interruption.tick(npc, 0.1)
	tf.check(not interrupted_outcomes.is_empty() and interrupted_outcomes[0].get("status", "") == "cancelled", "urgent need gives interrupted maintenance task a terminal cancellation")
	tf.check(interruption_starts.size() >= 2 and interruption_starts.back().get("request", {}).get("action", "") == "eat", "urgent meal starts after maintenance rest cancellation")
	var bad := checkpoint.duplicate(true)
	bad.suspended.retries = 500
	tf.check(resumed.restore(bad) != "", "malformed checkpoint rejected before replacing the live job")
	npc.free()
	world.free()

func _utility_crafting_tasks(tf: TestFramework) -> void:
	tf.begin_suite("Utility crafting through NPC task executor")
	var world := _small_world()
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.position = world.spawn_position
	for recipe: String in ["torch", "wooden_bowl", "bucket_empty", "campfire"]:
		var definition: Dictionary = Recipes.DEFINITIONS[recipe]
		for item: String in definition.cost:
			npc.survival.inventory.add(item, int(definition.cost[item]))
		var raw := JSON.stringify({"action":"craft", "recipe":recipe})
		var decision := LlmDecision.evaluate(raw, npc.npc_id)
		tf.check(bool(decision.ok), "LLM action validates utility recipe " + recipe)
		var submitted := npc.request_task(decision.request)
		tf.equal(submitted.status, "pending", "NPC task executor accepts utility recipe " + recipe)
		npc.tasks.tick(npc, 0.1)
		npc.tasks.tick(npc, SurvivalBalance.craft_seconds(recipe) + 0.2)
		tf.check(npc.survival.inventory.count(recipe) >= int(definition.yield),
			"shared authoritative crafting produces " + recipe)
	npc.free()
	world.free()

func _saves(tf: TestFramework) -> void:
	tf.begin_suite("Survival save validation")
	var world := _small_world()
	var state := SurvivalState.new()
	state.inventory.add("stone_pickaxe")
	state.inventory.equip("stone_pickaxe")
	state.advance(180)
	world.clock.advance(236)
	var data := world.to_save_data(world.spawn_position, Vector2.ZERO, state, true, true)
	tf.equal(data.format_version, 4, "current format is version four")
	tf.equal(SaveManager.validate_payload(data), "", "complete survival snapshot validates")
	var damaged := data.duplicate(true)
	damaged.player.survival.needs.energy = NAN
	tf.check(world.apply_save_data(damaged) != "", "non-finite needs rejected before terrain changes")
	damaged = data.duplicate(true)
	damaged.player.survival.inventory.slots[0].count = -1
	tf.check(world.apply_save_data(damaged) != "", "corrupt player stack rejected")
	damaged = data.duplicate(true)
	damaged.clock.day_seconds = 0
	tf.check(world.apply_save_data(damaged) != "", "zero day length rejected")
	damaged = data.duplicate(true)
	damaged.placed_resources = [[-1, 1, 2]]
	tf.check(world.apply_save_data(damaged) != "", "out-of-world ownership rejected")
	tf.equal(world.clock.save_data(), data.clock, "rejected loads preserve prior simulation")
	for version in [1,2]:
		var legacy := data.duplicate(true)
		legacy.format_version = version
		legacy.erase("clock")
		legacy.erase("placed_resources")
		for key: String in ["survival", "mode", "crouched"]:
			legacy.player.erase(key)
		tf.equal(SaveManager.validate_payload(legacy), "", "genuine v%d shape still validates" % version)
	world.free()

func _search_result(world: VoxelWorld, origin: Vector3i, block: int) -> Dictionary:
	var search := ResourceSearch.new(origin)
	for tick in range(100):
		var result := search.step(world, block, {})
		if result.status != "searching":
			return result
	return {"status": "timeout"}

func _resource_search(tf: TestFramework) -> void:
	var world := VoxelWorld.new()
	world.chunks_x = 4
	world.chunks_z = 4
	for cx in range(4):
		for cz in range(4):
			var key := Vector2i(cx, cz)
			var chunk := Chunk.new(key)
			world.chunks[key] = chunk
			for x in range(16):
				for z in range(16):
					chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	var origin := Vector3i(24, 11, 24)
	var stone := origin + Vector3i(29, -1, 0)
	world.set_block(stone, Blocks.STONE)
	var result := _search_result(world, origin, Blocks.STONE)
	tf.equal(result.get("cell"), stone, "exposed stone beyond the standing-cell flood has a work site")
	tf.equal(_search_result(world, origin, Blocks.STONE), result, "repeated searches select the same work site")
	world.remove_block(stone)
	# Round 5 correction: removing the only stone leaves a complete 65x65 area
	# scan with zero candidates. The walkable flood still truncates at its cell
	# limit, but that says nothing about whether stone exists, so the result must
	# be a conclusive RESOURCE_NOT_FOUND rather than a misleading budget report.
	var removed := _search_result(world, origin, Blocks.STONE)
	tf.equal(removed.get("code"), "RESOURCE_NOT_FOUND", "removing the only resource reports it is absent, not an exhausted budget")
	tf.check(bool(removed.get("area_complete", false)), "the search area scan completed before reporting absence")
	tf.check(not bool(removed.get("budget_exhausted", true)), "a complete scan is not reported as a budget exhaustion")
	tf.check(String(removed.get("reason", "")).contains("No matching resource"), "the failure reason states the resource is absent")
	var absent := _search_result(world, origin, Blocks.SNOW)
	tf.equal(absent.get("code"), "RESOURCE_NOT_FOUND", "a resource that never existed is reported absent")
	tf.check(not bool(absent.get("budget_exhausted", true)), "absence of an unregistered resource is not a budget report")
	world.set_block(origin + Vector3i.UP * 4, Blocks.WOOD)
	var perch := origin + Vector3i.UP * 5
	for dir in VoxelNavigation.DIRS_4:
		world.set_block(perch + Vector3i(dir.x, 0, dir.y), Blocks.LEAVES)
	tf.check(VoxelNavigation.neighbours(world, perch, VoxelNavigation.MAX_DROP, {}).all(func(edge): return edge.cell.y >= perch.y), "enclosed elevated log has no safe downward step")
	world.free()
func _competing_gatherers(tf: TestFramework) -> void:
	var world := _small_world()
	var a: Villager = preload("res://scenes/villager.tscn").instantiate()
	var b: Villager = preload("res://scenes/villager.tscn").instantiate()
	var first := Vector3i(9, 11, 8)
	var second := Vector3i(8, 11, 9)
	world.set_block(first, Blocks.LOOSE_STONE)
	world.set_block(second, Blocks.LOOSE_STONE)
	for npc in [a, b]:
		npc.world = world
		npc.position = world.spawn_position
		npc.request_task({"action": "gather", "resource": "stone"})
		npc.tasks.tick(npc, 0.05)
	for turn in range(5):
		for npc in [a, b]:
			npc.tasks.tick(npc, 2.0)
	tf.equal([a.survival.inventory.count("stone"), b.survival.inventory.count("stone")], [3, 3], "competing gatherers retarget without duplicating loose stone")
	a.free()
	b.free()
	world.free()

func _village_routine(tf: TestFramework) -> void:
	var world := _small_world()
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.position = world.spawn_position
	var bag := npc.survival.inventory
	tf.equal(bag.stacks().size(), 2, "villager starts with provisions only")
	world.set_block(Vector3i(9,11,8), Blocks.WOOD)
	world.set_block(Vector3i(8,11,9), Blocks.WOOD)
	world.set_block(Vector3i(7,11,8), Blocks.LOOSE_STONE)
	var seam := Vector3i(8,11,7)
	world.set_block(seam, Blocks.STONE)
	var routine := VillageController.new()
	routine.setup(2026, npc.get_cell())
	for turn in range(32):
		if npc.tasks.current.is_empty():
			routine.update(npc, 17.0)
		npc.tasks.tick(npc, 2.0)
		if world.get_block(seam) == Blocks.AIR:
			break
	tf.equal(bag.count("stone_pickaxe"), 1, "village routine independently crafts a pickaxe")
	tf.equal(bag.count("stone"), 1, "village routine then mines ordinary stone")
	npc.free()
	world.free()

func _fallback_gather_soft_caps(tf: TestFramework) -> void:
	tf.begin_suite("Fallback gathering respects carried material soft caps")
	var inventory := Inventory.new()
	inventory.add("log", 24)
	inventory.add("stone", 24)
	var candidates: Array[Dictionary] = []
	VillageController.new()._append_fallback_candidates(candidates, inventory)
	var resources: Array[String] = []
	for candidate: Dictionary in candidates:
		resources.append(String(candidate.get("resource", "")))
	tf.check(not resources.has("wood"), "fallback wood search stops at its 24 unit soft cap")
	tf.check(not resources.has("stone"), "fallback stone search stops at its 24 unit soft cap")
	tf.check(resources.has("food"), "urgent fallback food search remains available at the material caps")
	inventory.add("food", 24)
	candidates.clear()
	VillageController.new()._append_fallback_candidates(candidates, inventory)
	tf.check(not candidates.any(func(job: Dictionary) -> bool: return job.get("resource") == "food"),
		"surplus berry foraging stops at 24 carried food units")
	inventory.remove("food", 1)
	candidates.clear()
	VillageController.new()._append_fallback_candidates(candidates, inventory)
	tf.check(candidates.any(func(job: Dictionary) -> bool: return job.get("resource") == "food"),
		"food foraging resumes below the reserve cap")
	var hungry := Villager.new()
	hungry.world = _small_world()
	hungry.position = Vector3(6.5, 11, 6.5)
	hungry.survival.inventory = Inventory.new()
	hungry.survival.inventory.add("food", 24)
	hungry.survival.needs.satiety = 1.0
	tf.equal(hungry.request_task({"action": "eat"}).get("status"), "pending",
		"capped food inventory never blocks an urgent meal")
	hungry.tasks.cancel(hungry)
	hungry.survival.inventory.remove("food", 24)
	tf.equal(hungry.request_task({"action": "gather", "resource": "food"}).get("status"), "pending",
		"hungry empty-inventory villager can still request food gathering")
	hungry.tasks.cancel(hungry)
	hungry.world.free()
	hungry.free()
	var prerequisite_inventory := Inventory.new()
	prerequisite_inventory.add("log", 24)
	prerequisite_inventory.add("stone", 2)
	var prerequisite: Array[Dictionary] = []
	VillageController.new()._append_fallback_candidates(prerequisite, prerequisite_inventory)
	tf.check(prerequisite.any(func(candidate: Dictionary) -> bool:
		return String(candidate.get("resource", "")) == "stone"),
		"stone remains available below the soft cap while a tool prerequisite needs it")

func _spectate_showcase(tf: TestFramework) -> void:
	tf.begin_suite("Spectator showcase and shuffle lifecycle")
	var fixture := SpectatorMainProbe.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(fixture)
	fixture.npc_manager = NpcManager.new()
	fixture.add_child(fixture.npc_manager)
	fixture.hud = Hud.new()
	# The full suite calls synchronous fixtures from SceneTree._initialize,
	# before deferred child _ready callbacks. Build the display tree explicitly
	# without attaching this probe HUD, so it never creates an extra camera/UI
	# lifecycle that can leak into later suites.
	fixture.hud._build()
	var world := _small_world()
	var player := Player.new()
	player.camera = Camera3D.new()
	player.camera.current = true
	player.set_controls_enabled(true)
	fixture.player = player
	fixture.hud.world = world
	fixture.hud.player = player
	fixture.hud.set_interaction_prompt("E — Talk")
	for index in 4:
		var npc := Villager.new()
		npc.npc_id = "vlg_%d" % (index + 1)
		npc.display_name = "Viewer %d" % index
		npc.is_dead = index == 1
		fixture.add_child(npc)
		npc._ensure_model()
		fixture.npc_manager.npcs.append(npc)
	var first: Villager = fixture.npc_manager.npcs[0]
	first.tasks.current = {"request": {"action": "gather", "resource": "food"}}
	first.survival.needs.satiety = 42.0
	first.survival.inventory = Inventory.new()
	first.survival.inventory.add("food", 3)
	var spectator := NpcSpectator.new()
	fixture.add_child(spectator)
	spectator.setup(fixture)
	tf.check(spectator.start_shuffle(2.0).ok, "shuffle starts with living villagers")
	tf.equal(spectator.npc_id, first.npc_id, "shuffle gently prefers a working villager")
	tf.equal(fixture.hud._survival_header.text, "VIEWER 0", "showcase uses the NPC name")
	tf.equal(fixture.hud._survival_values.satiety, 42.0, "showcase binds NPC needs")
	tf.equal(fixture.hud._spectate_task.text, "Gathering berries", "showcase has readable task text")
	tf.equal(fixture.hud._spectate_inventory.text, "Food: 3", "showcase summarizes food")
	tf.check(not fixture.hud._hotbar.visible and not fixture.hud._mode_label.visible
		and not fixture.hud._crosshair.visible, "showcase hides player controls and reticle")
	tf.check(not first.model._name_label.visible, "followed NPC nametag is hidden")
	tf.check(not player.controls_active and not player.camera.current, "spectator freezes player input and switches camera")
	tf.check(not fixture.hud.is_prompt_visible() and fixture.hud._clock_panel.visible,
		"showcase hides interaction prompt while preserving clock")
	var visited: Array[String] = [spectator.npc_id]
	for index in 2:
		spectator._next_shuffle_msec = 0
		spectator._process(0.0)
		visited.append(spectator.npc_id)
	tf.equal(visited, ["vlg_1", "vlg_3", "vlg_4"], "living villagers cycle in stable order")
	tf.check(not visited.has("vlg_2") and visited.has("vlg_3") and visited.has("vlg_4"),
		"shuffle skips dead villagers and includes idle living villagers each round")
	tf.check(first.model._name_label.visible, "switching target restores the previous nametag")
	spectator.reset()
	tf.check(not spectator.shuffle_enabled and spectator.npc_id == "" and spectator.camera.target == null,
		"reset clears shuffle timer and camera target")
	tf.check(fixture.hud._hotbar.visible and fixture.hud._mode_label.visible
		and fixture.hud._crosshair.visible and fixture.hud._survival_header.text == "SURVIVAL",
		"reset restores player HUD")
	tf.check(player.controls_active and player.camera.current and fixture.hud.is_prompt_visible(),
		"reset restores player camera, input and interaction prompt")
	tf.check(not spectator.start_shuffle(0).ok, "nonpositive shuffle interval rejected")
	spectator.start_shuffle()
	for npc: Villager in fixture.npc_manager.npcs:
		npc.is_dead = true
	spectator.advance_shuffle()
	tf.check(not spectator.shuffle_enabled and spectator.npc_id == "", "no living villagers cleanly stops shuffle")
	fixture.free()
	player.free()
	world.free()

func _home_return_routine(tf: TestFramework) -> void:
	tf.begin_suite("Home return does not restart local wandering at night")
	var world := _small_world()
	var hearth := Vector3i(8, 11, 8)
	tf.check(world.place_settlement_hearth(hearth), "fixture settlement hearth is placed")
	var settlement := world.settlement_at_cell(hearth)
	var npc := Villager.new()
	var home_target := SettlementRegistry.home_target_cell(world, settlement, "home_probe")
	npc.position = Vector3(home_target + Vector3i(1, 0, 0))
	world.add_child(npc)
	npc.setup(world, "home_probe", "Home Probe", {}, 7, npc.get_cell())
	world.assign_villager_home(npc.npc_id, String(settlement.get("id", "")))
	var probe := ControllerProbe.new()
	npc.set_controller(probe)
	world.clock.set_time(0, 0)
	npc._maybe_return_home()
	tf.equal(npc._home_returning, true, "night routine remains active after arrival at home")
	npc._update_idle_controller(1.0)
	tf.equal(probe.updates, 0, "controller cannot send a villager away during its home routine")
	var village := VillageController.new()
	village.setup(7, npc.get_cell())
	village._work_in = 0.0
	npc.set_controller(village)
	var held_cell := npc.get_cell()
	npc._update_idle_controller(1.0)
	tf.equal(npc.get_cell(), held_cell, "home-bound village controller does not wander away")
	if not npc.tasks.current.is_empty():
		npc.tasks.cancel(npc)
	npc.set_controller(probe)
	var destination := npc.get_cell() + Vector3i(3, 0, 0)
	var explicit := npc.request_task({"action":"move", "destination":[destination.x, destination.y, destination.z]})
	tf.equal(explicit.get("status", ""), "pending", "home routine does not reject an explicit movement request")
	tf.equal(npc.tasks.cancel(npc).get("status", ""), "cancelled", "explicit movement still cancels through the task executor")
	npc._maybe_return_home()
	world.clock.set_time(12, 0)
	npc._maybe_return_home()
	tf.equal(npc._home_returning, false, "the morning routine releases the home hold")
	npc._update_idle_controller(1.0)
	tf.equal(probe.updates, 1, "local activity resumes when the home routine ends")
	npc.free()
	world.free()

func _hungry_farm_maintenance(tf: TestFramework) -> void:
	tf.begin_suite("Hungry gardeners can maintain existing crops")
	var world := _small_world()
	var soil := Vector3i(8, 11, 9)
	world.set_block(soil, Blocks.FARMLAND)
	world.set_block(soil + Vector3i.UP, Blocks.CARROT)
	var plot: Agriculture.Plot = world.farm.plots[soil]
	plot.growth = 120.0
	plot.moisture = 100.0
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.npc_id = "vlg_1"
	npc.home_cell = Vector3i(8, 12, 8)
	npc.position = Vector3(8.5, 12.0, 8.5)
	npc.survival.inventory.restore({"stacks":[],"equipped":""})
	npc.survival.inventory.add("bucket_empty")
	npc.survival.needs.satiety = 0.0
	var empty_plot := soil + Vector3i(0, 0, -1)
	world.set_block(empty_plot, Blocks.FARMLAND)
	var maintenance_job := VillagerFarming.next_job(npc, BedSites.NONE)
	tf.equal(maintenance_job.get("action", ""), "fill_bucket",
		"existing crop maintenance takes priority over a closer empty plot")
	tf.equal(maintenance_job.get("soil", []), VillagerRest.coordinates(soil),
		"maintenance prerequisite remains attached to the existing crop")
	npc.survival.inventory.add("food")
	var meal_tasks := VillagerTasks.new()
	meal_tasks.tick(npc, 0.1)
	tf.equal(meal_tasks.last_need_result.get("status", ""), "completed", "hungry villager consumes carried food immediately")
	npc.survival.pending.satiety.clear()
	npc.survival.pending.hydration.clear()
	npc.survival.inventory.restore({"stacks": [], "equipped": ""})
	plot.growth = float(Crops.TYPES["carrot"].minutes)
	plot.moisture = Agriculture.MOIST_MINUTES
	var hungry_tasks := VillagerTasks.new()
	hungry_tasks.tick(npc, 0.1)
	tf.equal(hungry_tasks.current.get("request", {}).get("action", ""), "harvest", "empty-handed hungry villager selects a mature settlement crop")
	tf.equal(hungry_tasks.active_objective.get("kind", ""), "food", "crop acquisition retains the food objective")
	# Resolve the acquisition through the same terminal task boundary after
	# crediting its authoritative crop yield, then let maintenance start eating.
	npc.survival.inventory.add("carrot", 3)
	hungry_tasks._finish(npc, "completed")
	tf.equal(hungry_tasks.active_objective.get("phase", ""), "execute", "crop acquisition advances the retained objective to eating")
	hungry_tasks.tick(npc, 0.1)
	tf.equal(hungry_tasks.last_need_result.get("status", ""), "completed", "retained crop objective executes the authoritative eat action")
	world.set_block(soil + Vector3i.UP, Blocks.CARROT)
	plot = world.farm.plots[soil]
	plot.growth = 120.0
	plot.moisture = 100.0
	var acquiring := VillagerTasks.new()
	npc.survival.inventory.restore({"stacks": [], "equipped": ""})
	npc.survival.pending.satiety.clear()
	npc.survival.pending.hydration.clear()
	npc.survival.needs.satiety = SurvivalState.CRITICAL_RESERVE
	world.set_block(Vector3i(9, 11, 8), Blocks.BUSH)
	acquiring.submit(npc, {"action": "gather", "resource": "food"})
	acquiring.tick(npc, 0.1)
	acquiring._check_needs(npc, 0.1)
	tf.equal(acquiring.current.get("request", {}).get("action", ""), "gather", "critical hunger does not preempt an active food acquisition")
	tf.equal(acquiring.active_objective.get("kind", ""), "food", "active food gathering retains its high-level objective")
	tf.check(acquiring.suspended.is_empty(), "food acquisition is not incorrectly suspended")
	if not acquiring.current.is_empty():
		acquiring.cancel(npc)
	var suppressed := VillagerTasks.new()
	npc.survival.needs.satiety = 0.0
	npc.survival.inventory.restore({"stacks": [], "equipped": ""})
	npc.survival.pending.satiety.clear()
	npc.survival.pending.hydration.clear()
	suppressed.active_objective.kind = "food"
	suppressed.active_objective.failure_count = 1
	suppressed.active_objective.attempt_sig = suppressed._objective_signature(npc)
	suppressed._need_suppressed_signatures["food"] = suppressed.active_objective.attempt_sig
	suppressed._need_latched.satiety = true
	var unchanged_failure_signature: String = suppressed.active_objective.attempt_sig
	suppressed._check_needs(npc, 0.1)
	tf.check(suppressed.current.is_empty(), "unchanged failed food objective is suppressed")
	npc.position += Vector3.RIGHT
	tf.equal(suppressed._objective_signature(npc), unchanged_failure_signature,
		"walking within the same local area does not bypass failed objective suppression")
	npc.remember_resource(Vector3i(7, 11, 8), "berry", Blocks.BUSH, Vector3i(7, 12, 8), 0.0, "search")
	tf.check(suppressed.active_objective.attempt_sig != suppressed._objective_signature(npc), "new remembered resource changes the retry signature")
	suppressed._check_needs(npc, 0.1)
	tf.check(not suppressed.current.is_empty(), "changed resource knowledge allows an immediate retry")
	suppressed.cancel(npc)
	var known_carrot := npc.get_cell()
	npc.remember_resource(known_carrot, "carrot", Blocks.WILD_CARROT,
		known_carrot + Vector3i.UP, npc.world.clock.total_minutes, "search")
	tf.equal(VillagerTasks.new()._remembered_food_request(npc), {"action": "gather", "resource": "carrot"},
		"food objective selects a remembered edible wild carrot")
	npc.survival.needs.satiety = 0.0
	npc.survival.inventory.restore({"stacks": [], "equipped": ""})
	npc.survival.inventory.add("bucket_empty")
	var controller := VillageController.new()
	controller.setup(11, npc.home_cell)
	controller.update(npc, 20.0)
	tf.equal(npc.tasks.current.get("request", {}).get("action", ""), "fill_bucket",
		"a hungry gardener can refill water for an existing dry crop")
	tf.equal(npc.tasks.active_objective.get("kind", ""), "farm", "bucket refill retains the target plot objective")
	tf.equal(npc.tasks.active_objective.get("target_pos", Vector3i.ZERO), soil, "farm objective keeps the same plot through refill")
	npc.tasks.cancel(npc)
	npc.survival.inventory.restore({"stacks":[],"equipped":""})
	npc.survival.inventory.add("bucket_water")
	controller.update(npc, 20.0)
	tf.equal(npc.tasks.current.get("request", {}).get("action", ""), "water",
		"a hungry gardener can water an existing crop")
	tf.equal(npc.tasks.active_objective.get("target_pos", Vector3i.ZERO), soil, "watering resumes at the retained plot")
	var other: Villager = preload("res://scenes/villager.tscn").instantiate()
	other.world = world
	world.farm.reservations[soil] = weakref(other)
	npc.tasks.cancel(npc)
	controller.update(npc, 20.0)
	tf.check(npc.tasks.active_objective.get("kind", "") != "farm", "plot claim by another villager invalidates the retained objective")
	other.free()
	npc.position = world.spawn_position
	var eye := npc.get_world_position() + Vector3.UP * 1.35
	var source := Vector3i(roundi(eye.x), roundi(eye.y), roundi(eye.z))
	var water := npc.get_cell() + Vector3i.RIGHT
	world.set_block(npc.get_cell(), Blocks.AIR)
	world.set_block(npc.get_cell() + Vector3i.UP, Blocks.AIR)
	world.set_block(npc.get_cell() + Vector3i.DOWN, Blocks.DIRT)
	world.set_block(water, Blocks.SPRING)
	var water_tasks := VillagerTasks.new()
	water_tasks._target_stand = npc.get_cell()
	tf.check(water_tasks._valid_water_stand(npc, eye, water),
		"refill execution accepts a reachable adjacent standing cell")
	tf.check(not VillagerTasks._refill_search_contains(eye, water + Vector3i.UP * 6),
		"refill stand rejects water outside the refill action's bounded source scan")
	tf.check(VillagerTasks._refill_search_contains(eye, water + Vector3i.DOWN * 3),
		"refill stand retains reachable water three cells below the rounded eye position")
	water_tasks._target_stand = npc.get_cell() + Vector3i.RIGHT
	tf.check(not water_tasks._valid_water_stand(npc, eye, water),
		"refill execution rejects a villager outside its validated stand cell")
	npc.free()
	world.free()

func _player_progression(tf: TestFramework) -> void:
	var world := _small_world()
	var bag := SurvivalState.new(24).inventory
	for id: String in Items.DEFINITIONS:
		tf.check(VoxelWorld.PickupArt.icon(id) != null, "registered item has artwork: " + id)
	var work := HarvestAction.new()
	var eye := world.spawn_position + Vector3.UP * 1.35
	var cell := Vector3i(9, 11, 8)
	for block: int in [Blocks.WOOD, Blocks.LOOSE_STONE, Blocks.STONE]:
		world.set_block(cell, block)
		tf.equal(work.begin(world, bag, eye, cell), "", "player can start harvesting " + Blocks.get_display_name(block))
		tf.equal(work.advance(world, bag, eye, work.duration, true).status, "completed", "player completes timed harvest")
		var pile: Sprite3D = world.drops[world.drops.keys()[0]]
		tf.equal(pile.texture, VoxelWorld.PickupArt.icon(pile.get_meta("item")), "pickup uses inventory artwork")
		world.collect_near(Vector3(cell), bag)
		if block == Blocks.WOOD:
			tf.equal(Recipes.craft(bag, "plank"), "", "player crafts planks from gathered log")
			tf.equal(Recipes.craft(bag, "stick"), "", "player crafts sticks")
			tf.equal(bag.count("stick"), 4, "two planks yield four sticks")
		elif block == Blocks.LOOSE_STONE:
			tf.equal(Recipes.craft(bag, "stone_pickaxe"), "", "player crafts first pickaxe from collected stone")
			bag.equip("stone_pickaxe")
	tf.equal(bag.count("stone"), 1, "player collects mined stone")
	world.free()

func _character_family(tf: TestFramework) -> void:
	tf.begin_suite("Faceted character family")
	var appearance := preload("res://scripts/npc/villager_appearance.gd")
	var seen := []
	for index in range(1, 9):
		var id := "vlg_%d" % index
		tf.equal(NpcDefinition.canonical_id("villager_%d" % index), id, "legacy alias resolves " + id)
		var model := VillagerModel.new()
		model.set_appearance({}, id)
		tf.equal(model._look, appearance.LOOKS[id], "authored appearance selected for " + id)
		tf.check(not seen.has(model._look), "appearance is distinct for " + id)
		seen.append(model._look)
		var face := model.get_node("Head/Face") as MeshInstance3D
		var awake := model.get_node("Head/OpenEyes") as MeshInstance3D
		var asleep := model.get_node("Head/ClosedEyes") as MeshInstance3D
		model.show_tool("stone_axe")
		model.animate(0.13, false, 0.0, "wood")
		tf.check(face.get_parent() == model._head and model.tool.get_parent() == model._arm_right, "head and grip track their pivots for " + id)
		model.set_sleeping_indicator(true)
		tf.check(asleep.visible and not awake.visible, "closed eyes shown for " + id)
		model.set_sleeping_indicator(false)
		tf.check(awake.visible and not asleep.visible, "awake eyes restored for " + id)
		model.free()
	var world := _small_world()
	var manager := NpcManager.new()
	manager.setup(world)
	var old := {"id": "villager_8", "name": "Fern", "position": [8.5, 11.0, 8.5]}
	manager.apply_save_array([old])
	var leo := manager.get_by_id("vlg_8")
	tf.check(leo != null and leo == manager.get_by_id("villager_8"), "old save ID resolves alongside canonical ID")
	if leo != null:
		tf.equal(leo.display_name, "Leo", "Fern migrates to Leo")
	var saved := manager.to_save_array()
	if not saved.is_empty():
		tf.equal(saved[0].id, "vlg_8", "new save writes canonical identity")
	manager.free()
	world.free()

func _station_icons(tf: TestFramework) -> void:
	tf.begin_suite("Station inventory icons")
	for item: String in ["settlement_hearth", "campfire", "furnace"]:
		var icon: Texture2D = ItemIcon.ToolModel.icon(item)
		tf.check(icon != null and icon.get_image().get_used_rect().has_area(), item + " icon resolves to nontransparent existing atlas art")
