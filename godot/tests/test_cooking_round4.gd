extends RefCounted
## Round 4: cooking, prepared meals, reusable wooden bowls, multi-ingredient
## processing, campfire cooking, persistence and NPC/LLM integration.
##
## Every station is stepped through simulated seconds; no check waits on a real
## frame or on the interface being open. World saves are built in memory and
## never touch a user save.

const META_FOODS := ["baked_potato", "bread", "vegetable_soup", "hearty_vegetable_stew"]

func run(tf: TestFramework) -> void:
	_food_and_bowls(tf)
	_eating(tf)
	_meal_selection(tf)
	_registry(tf)
	_explicit_transfer_destinations(tf)
	_furnace_cooking(tf)
	_recipe_switch(tf)
	_paused_progress(tf)
	_output_capacity(tf)
	_campfire_heat(tf)
	_campfire_interruption(tf)
	_streaming_independence(tf)
	_campfire_persistence(tf)
	_structure_vegetation(tf)
	_legacy_and_validation(tf)
	_removal(tf)
	_npc_cooking(tf)
	_llm_cooking(tf)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _flat_world(chunks_x := 2, chunks_z := 2) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = chunks_x
	world.chunks_z = chunks_z
	for z in range(chunks_z):
		for x in range(chunks_x):
			var chunk := Chunk.new(Vector2i(x, z))
			world.chunks[Vector2i(x, z)] = chunk
			for lx in range(WorldConfig.CHUNK_SIZE):
				for lz in range(WorldConfig.CHUNK_SIZE):
					chunk.set_block(Vector3i(lx, 10, lz), Blocks.GRASS)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	return world

func _campfire_world() -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = 1
	world.chunks_z = 1
	var chunk := Chunk.new(Vector2i.ZERO)
	world.chunks[Vector2i.ZERO] = chunk
	for x in range(WorldConfig.CHUNK_SIZE):
		for z in range(WorldConfig.CHUNK_SIZE):
			chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	return world

func _furnace_station() -> ProcessingStation:
	var station := ProcessingStation.new()
	station.setup("test_furnace", ProcessingRecipes.STATION_FURNACE, Vector3i(1, 11, 1))
	return station

func _slot_of(bag: Inventory, item: String) -> int:
	for index in range(bag.capacity):
		if String(bag.slot_at(index).get("item", "")) == item:
			return index
	return -1

func _stack_index(inventory: Inventory, item: String) -> int:
	for index in range(inventory.capacity):
		if String(inventory.slot_at(index).get("item", "")) == item:
			return index
	return -1

func _drop_counts(world: VoxelWorld) -> Dictionary:
	var result := {}
	for cell: Vector3i in world.drops:
		var node: Node = world.drops[cell]
		var item := String(node.get_meta("item"))
		result[item] = int(result.get(item, 0)) + int(node.get_meta("count"))
	return result

func _free_drops(world: VoxelWorld) -> void:
	for cell: Vector3i in world.drops.keys():
		world.drops[cell].free()
	world.drops.clear()

func _tick_task(npc: Villager, ticks := 10) -> String:
	for _tick in range(ticks):
		npc.tasks.tick(npc, 0.1)
		if String(npc.tasks.last_result.get("status", "")) == "completed":
			break
	return String(npc.tasks.last_result.get("status", ""))

# ---------------------------------------------------------------------------
# Definitions, nutrition and the wooden bowl craft
# ---------------------------------------------------------------------------

func _food_and_bowls(tf: TestFramework) -> void:
	tf.begin_suite("Prepared foods and reusable bowls")
	for id: String in META_FOODS:
		var item: Dictionary = Items.DEFINITIONS.get(id, {})
		tf.equal(String(item.get("category", "")), "food", "%s is edible" % id)
		var nutrition := SurvivalBalance.nutrition(id)
		tf.check(float(nutrition.satiety) > 0.0, "%s restores satiety" % id)
		tf.check(float(nutrition.seconds) > 0.0, "%s restores gradually" % id)
	tf.equal(SurvivalBalance.nutrition("baked_potato"), {"satiety": 34.0, "hydration": 2.0, "seconds": 8.0}, "baked potato nutrition matches the design")
	tf.equal(SurvivalBalance.nutrition("bread"), {"satiety": 42.0, "hydration": 0.0, "seconds": 10.0}, "bread nutrition matches the design")
	tf.equal(SurvivalBalance.nutrition("vegetable_soup"), {"satiety": 48.0, "hydration": 25.0, "seconds": 10.0}, "soup nutrition matches the design")
	tf.equal(SurvivalBalance.nutrition("hearty_vegetable_stew"), {"satiety": 75.0, "hydration": 30.0, "seconds": 14.0}, "stew nutrition matches the design")
	tf.equal(String(Items.DEFINITIONS.get("wooden_bowl", {}).get("category", "")), "container", "the wooden bowl is a container")
	tf.equal(int(Items.DEFINITIONS.get("wooden_bowl", {}).get("stack", 0)), 16, "wooden bowls stack")
	tf.equal(SurvivalBalance.returned_container("vegetable_soup"), "wooden_bowl", "soup returns its bowl")
	tf.equal(SurvivalBalance.returned_container("hearty_vegetable_stew"), "wooden_bowl", "stew returns its bowl")
	tf.equal(SurvivalBalance.returned_container("baked_potato"), "", "ordinary food returns no container")
	tf.equal(Recipes.DEFINITIONS["wooden_bowl"].cost, {"plank": 2}, "two planks make bowls")
	tf.equal(int(Recipes.DEFINITIONS["wooden_bowl"].yield), 2, "one bowl craft yields two")
	tf.check(is_equal_approx(SurvivalBalance.craft_seconds("wooden_bowl"), 2.0), "a bowl craft takes two seconds")
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("plank", 3)
	tf.equal(Recipes.craft(bag, "wooden_bowl"), "", "wooden bowls craft from the bag")
	tf.equal([bag.count("wooden_bowl"), bag.count("plank")], [2, 1], "one craft returns two bowls and keeps one plank")

# ---------------------------------------------------------------------------
# Eating, gradual restoration and atomic container return
# ---------------------------------------------------------------------------

func _eating(tf: TestFramework) -> void:
	tf.begin_suite("Eating prepared meals returns bowls atomically")
	var state := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	state.inventory = Inventory.new(Inventory.PLAYER_CAPACITY)
	state.inventory.add("vegetable_soup", 1)
	state.needs.satiety = 10.0
	state.needs.hydration = 20.0
	tf.equal(state.recover("eat", 0), "", "soup can be eaten")
	tf.equal(state.inventory.count("vegetable_soup"), 0, "the soup is consumed")
	tf.equal(state.inventory.count("wooden_bowl"), 1, "the bowl returns in the same transaction")
	tf.check(is_equal_approx(state.needs.satiety, 10.0), "satiety does not jump instantly")
	tf.check(state.pending_gain("satiety") > 0.0, "soup queues gradual restoration")
	state.tick_restoration(5.0)
	tf.check(state.needs.satiety > 10.0 and state.needs.satiety < 58.0, "restoration drips in over the meal period")
	state.tick_restoration(10.0)
	tf.check(is_equal_approx(state.needs.satiety, 58.0), "soup reaches its full satiety after the period")
	tf.check(is_equal_approx(state.needs.hydration, 45.0), "soup reaches its full hydration after the period")
	state.tick_restoration(30.0)
	tf.equal(state.inventory.count("wooden_bowl"), 1, "later restoration ticks cannot return another bowl")

	var potato := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	potato.inventory = Inventory.new(Inventory.PLAYER_CAPACITY)
	potato.inventory.add("baked_potato", 1)
	potato.needs.satiety = 30.0
	tf.equal(potato.recover("eat", 0), "", "baked potato can be eaten")
	tf.equal([potato.inventory.count("baked_potato"), potato.inventory.count("wooden_bowl")], [0, 0], "ordinary food returns no bowl")

	var full := SurvivalState.new(2)
	full.inventory = Inventory.new(2)
	full.needs.satiety = 10.0
	full.inventory.add("vegetable_soup", 2)
	full.inventory.add("stone", int(Items.DEFINITIONS["stone"].stack))
	var before := full.inventory.save_data()
	tf.not_equal(full.recover("eat", 0), "", "a full bag refuses the returned bowl")
	tf.equal(full.inventory.save_data(), before, "a refused meal changes nothing")
	tf.check(full.pending_gain("satiety") <= 0.0, "a refused meal queues no nutrition")

# ---------------------------------------------------------------------------
# Meal ranking
# ---------------------------------------------------------------------------

func _meal_selection(tf: TestFramework) -> void:
	tf.begin_suite("Prepared meals rank above raw ingredients")
	var state := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	state.inventory = Inventory.new(Inventory.PLAYER_CAPACITY)
	state.inventory.add("potato", 2)
	state.inventory.add("baked_potato", 1)
	state.needs.satiety = 20.0
	state.needs.hydration = 40.0
	tf.equal(state.meal_slot(), 1, "a baked potato is chosen over raw potatoes")

	var hydrated := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	hydrated.inventory = Inventory.new(Inventory.PLAYER_CAPACITY)
	hydrated.inventory.add("bread", 1)
	hydrated.inventory.add("vegetable_soup", 1)
	hydrated.needs.satiety = 40.0
	hydrated.needs.hydration = 20.0
	tf.equal(hydrated.meal_slot(), 1, "soup is chosen when hydration is the larger deficit")

# ---------------------------------------------------------------------------
# Recipe registry
# ---------------------------------------------------------------------------

func _registry(tf: TestFramework) -> void:
	tf.begin_suite("Multi-ingredient cooking recipes")
	tf.equal(",".join(ProcessingRecipes.recipes_for(ProcessingRecipes.STATION_FURNACE)), "baked_potato,bread,charcoal,hearty_vegetable_stew,vegetable_soup", "the furnace runs charcoal and every oven recipe")
	tf.equal(",".join(ProcessingRecipes.recipes_for(ProcessingRecipes.STATION_CAMPFIRE)), "baked_potato,hearty_vegetable_stew,vegetable_soup", "the campfire runs only open-fire recipes")
	tf.equal(ProcessingRecipes.inputs("vegetable_soup"), {"carrot": 1, "tomato": 1, "bucket_water": 1, "wooden_bowl": 1}, "soup lists every ingredient")
	tf.equal(ProcessingRecipes.outputs("vegetable_soup"), {"vegetable_soup": 1, "bucket_empty": 1}, "soup returns the empty bucket")
	tf.equal(ProcessingRecipes.inputs("hearty_vegetable_stew"), {"potato": 2, "carrot": 1, "tomato": 1, "bucket_water": 1, "wooden_bowl": 1}, "stew lists every ingredient")
	tf.equal(ProcessingRecipes.outputs("hearty_vegetable_stew"), {"hearty_vegetable_stew": 1, "bucket_empty": 1}, "stew returns the empty bucket")
	tf.equal(ProcessingRecipes.inputs("charcoal"), {"log": 1}, "charcoal keeps its existing single input")
	tf.equal(ProcessingRecipes.outputs("charcoal"), {"charcoal": 1}, "charcoal keeps its existing product")
	tf.check(is_equal_approx(ProcessingRecipes.seconds("baked_potato"), 10.0), "baked potato takes ten seconds")
	tf.check(is_equal_approx(ProcessingRecipes.seconds("bread"), 15.0), "bread takes fifteen seconds")
	tf.check(is_equal_approx(ProcessingRecipes.seconds("vegetable_soup"), 20.0), "soup takes twenty seconds")
	tf.check(is_equal_approx(ProcessingRecipes.seconds("hearty_vegetable_stew"), 25.0), "stew takes twenty-five seconds")
	tf.check(is_equal_approx(ProcessingRecipes.seconds("charcoal"), 8.0), "charcoal remains eight seconds")
	tf.check(ProcessingRecipes.accepts_input(ProcessingRecipes.STATION_CAMPFIRE, "wooden_bowl"), "the campfire accepts a bowl")
	tf.check(not ProcessingRecipes.accepts_input(ProcessingRecipes.STATION_CAMPFIRE, "wheat"), "the campfire cannot bake bread")
	var campfire := ProcessingStation.new()
	campfire.setup("recipe_check", ProcessingRecipes.STATION_CAMPFIRE, Vector3i.ZERO)
	tf.not_equal(campfire.select_recipe("bread"), "", "a campfire rejects a furnace-only recipe")

func _explicit_transfer_destinations(tf: TestFramework) -> void:
	tf.begin_suite("Explicit furnace ingredient and fuel destinations")
	var station := _furnace_station()
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("log", 2)
	var log_slot := _slot_of(bag, "log")
	tf.equal(station.select_recipe("baked_potato"), "", "food recipe remains selected while routing furnace fuel")
	tf.equal(station.deposit(bag, log_slot, 1, ProcessingStation.SLOT_FUEL), "", "a log can be explicitly inserted as fuel")
	tf.equal(station.fuel.count("log"), 1, "explicit fuel routing bypasses ingredient-first ambiguity")
	tf.equal(bag.count("log"), 1, "fuel transfer debits the selected player stack once")
	tf.equal(station.deposit(bag, log_slot, 1, ProcessingStation.SLOT_INPUT), "", "the remaining log can be explicitly inserted as a charcoal ingredient")
	tf.equal(station.input.count("log"), 1, "ingredient routing remains independently available")
	bag.add("log", 1)
	log_slot = _slot_of(bag, "log")
	var before := bag.count("log")
	tf.check(station.deposit(bag, log_slot, 1, ProcessingStation.SLOT_OUTPUT) != "", "invalid output destination is rejected")
	tf.equal(bag.count("log"), before, "invalid destination does not debit player inventory")
	var fire := ProcessingStation.new()
	fire.setup("test_campfire_destination", ProcessingRecipes.STATION_CAMPFIRE, Vector3i.ZERO)
	tf.check(fire.deposit(bag, log_slot, 1, ProcessingStation.SLOT_FUEL).contains("do not use fuel"),
		"campfire cannot receive a separate fuel inventory")
	tf.equal(bag.count("log"), before, "rejected campfire fuel transfer leaves the log untouched")

# ---------------------------------------------------------------------------
# Furnace recipes
# ---------------------------------------------------------------------------

func _furnace_cooking(tf: TestFramework) -> void:
	tf.begin_suite("Furnace cooks prepared meals")
	var cases := {
		"baked_potato": {"inputs": {"potato": 1}, "fuel": "log"},
		"bread": {"inputs": {"wheat": 3}, "fuel": "log"},
		"vegetable_soup": {"inputs": {"carrot": 1, "tomato": 1, "bucket_water": 1, "wooden_bowl": 1}, "fuel": "charcoal"},
		"hearty_vegetable_stew": {"inputs": {"potato": 2, "carrot": 1, "tomato": 1, "bucket_water": 1, "wooden_bowl": 1}, "fuel": "charcoal"},
	}
	for id: String in cases:
		var case: Dictionary = cases[id]
		var station := _furnace_station()
		for item: String in case.inputs:
			station.input.add(item, int(case.inputs[item]))
		station.fuel.add(String(case.fuel), 1)
		tf.equal(station.select_recipe(id), "", "%s can be selected at a furnace" % id)
		tf.equal(String(station.status().state), ProcessingStation.STATE_READY, "%s is ready with ingredients and fuel" % id)
		station.advance(ProcessingRecipes.seconds(id) + 0.5)
		tf.equal(station.output.count(id), 1, "%s completes at the furnace" % id)
		tf.equal(station.completed, 1, "%s completes exactly one cycle" % id)
		tf.equal(String(station.status().state), ProcessingStation.STATE_COMPLETE, "%s reports its finished output before the next ingredients arrive" % id)
		tf.check(String(station.status().reason).contains("ready to take"), "%s status clearly marks the completed meal" % id)
		var consumed := true
		for item: String in case.inputs:
			if station.input.count(item) != 0:
				consumed = false
		tf.check(consumed, "%s consumes every ingredient" % id)
		if ProcessingRecipes.outputs(id).has("bucket_empty"):
			tf.equal(station.output.count("bucket_empty"), 1, "%s returns the empty bucket" % id)
		station.advance(60.0)
		tf.equal(station.output.count(id), 1, "%s cannot duplicate without new ingredients" % id)

# ---------------------------------------------------------------------------
# Explicit recipe switching
# ---------------------------------------------------------------------------

func _recipe_switch(tf: TestFramework) -> void:
	tf.begin_suite("Explicit selection and recipe switching")
	var station := _furnace_station()
	for item: String in ["carrot", "tomato", "bucket_water", "wooden_bowl"]:
		station.input.add(item, 1)
	station.fuel.add("charcoal", 1)
	tf.equal(station.select_recipe("vegetable_soup"), "", "soup is selected explicitly")
	station.advance(5.0)
	tf.check(station.progress > 4.9, "the selected soup has partial progress")
	tf.equal(station.input.count("wooden_bowl"), 1, "ingredients are not consumed before completion")
	tf.equal(station.select_recipe("baked_potato"), "", "a different supported recipe can be selected")
	tf.check(station.progress <= ProcessingStation.EPSILON, "switching cancels the partial cycle")
	tf.equal(station.locked_recipe, "", "switching releases the old cycle lock")
	tf.equal(station.input.count("carrot"), 1, "switching keeps every ingredient")
	tf.equal(station.output.count("vegetable_soup"), 0, "switching produces nothing")
	tf.equal(station.select_recipe("vegetable_soup"), "", "the original recipe can be selected again")
	station.advance(20.0)
	tf.equal(station.output.count("vegetable_soup"), 1, "the restarted soup still completes")
	tf.equal(station.select_recipe("bread"), "", "bread is a valid furnace recipe")

# ---------------------------------------------------------------------------
# Pausing and progress preservation
# ---------------------------------------------------------------------------

func _paused_progress(tf: TestFramework) -> void:
	tf.begin_suite("Missing inputs pause without losing progress")
	var station := _furnace_station()
	for item: String in ["carrot", "tomato", "bucket_water", "wooden_bowl"]:
		station.input.add(item, 1)
	station.fuel.add("charcoal", 1)
	station.select_recipe("vegetable_soup")
	station.advance(5.0)
	var burn_before := station.burn_remaining
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	var carrot_index := _stack_index(station.input, "carrot")
	tf.equal(station.withdraw(bag, ProcessingStation.SLOT_INPUT, 1, carrot_index), "", "the player can take a carrot back mid-cook")
	tf.equal(String(station.status().state), ProcessingStation.STATE_MISSING, "a missing ingredient pauses the cycle")
	station.advance(20.0)
	tf.check(is_equal_approx(station.progress, 5.0), "progress survives the pause")
	tf.check(is_equal_approx(station.burn_remaining, burn_before), "a paused furnace spends no fuel")
	tf.equal(station.output.count("vegetable_soup"), 0, "nothing completes while paused")
	tf.equal(station.deposit(bag, _slot_of(bag, "carrot"), 1), "", "the carrot can be returned")
	station.advance(15.0)
	tf.equal(station.output.count("vegetable_soup"), 1, "refilling the ingredient resumes the same cycle")
	tf.equal(station.output.count("bucket_empty"), 1, "the resumed cycle returns the bucket")

# ---------------------------------------------------------------------------
# Output capacity and useful-work fuel
# ---------------------------------------------------------------------------

func _output_capacity(tf: TestFramework) -> void:
	tf.begin_suite("Full output blocks useful work")
	var station := _furnace_station()
	for item: String in ["carrot", "tomato", "bucket_water", "wooden_bowl"]:
		station.input.add(item, 1)
	station.fuel.add("charcoal", 1)
	station.select_recipe("vegetable_soup")
	var stack := int(Items.DEFINITIONS["charcoal"].stack)
	station.output.add("charcoal", stack)
	station.output.add("charcoal", stack)
	tf.equal(String(station.status().state), ProcessingStation.STATE_BLOCKED, "a full output blocks the station")
	station.advance(30.0)
	tf.equal(station.output.count("charcoal"), stack * 2, "a blocked station adds no output")
	tf.equal(station.input.count("wooden_bowl"), 1, "a blocked station consumes no ingredient")
	tf.equal(station.fuel.count("charcoal"), 1, "a blocked station keeps its fuel")
	tf.check(is_equal_approx(station.burn_remaining, 0.0), "a blocked station never lights fuel")
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	tf.equal(station.withdraw(bag, ProcessingStation.SLOT_OUTPUT, stack, 0), "", "the first output stack can be taken")
	tf.equal(String(station.status().state), ProcessingStation.STATE_BLOCKED, "one free slot cannot hold a meal and its bucket")
	tf.equal(station.withdraw(bag, ProcessingStation.SLOT_OUTPUT, stack, 1), "", "the second output stack can be taken")
	station.advance(20.0)
	tf.equal(station.output.count("vegetable_soup"), 1, "freeing both output stacks unblocks the soup")
	tf.equal(station.output.count("bucket_empty"), 1, "the unblocked soup returns the bucket")

# ---------------------------------------------------------------------------
# Campfire heat sharing
# ---------------------------------------------------------------------------

func _campfire_heat(tf: TestFramework) -> void:
	tf.begin_suite("Campfires cook from their existing fire")
	var world := _campfire_world()
	var cell := Vector3i(8, 11, 8)
	tf.check(world.place_campfire(cell), "a campfire places on clear ground")
	var station := world.campfire_station(cell)
	tf.check(station != null, "a cooking station is created for the campfire")
	if station == null:
		world.free()
		return
	tf.not_equal(station.select_recipe("bread"), "", "a campfire cannot select a furnace-only recipe")
	tf.equal(station.station_type, ProcessingRecipes.STATION_CAMPFIRE, "the station is a campfire cooking station")
	tf.check(station.uses_shared_heat(), "campfire cooking uses the shared fire state")
	tf.equal(station.slot_names(), [ProcessingStation.SLOT_INPUT, ProcessingStation.SLOT_OUTPUT], "a campfire has no separate fuel slot")
	tf.check(station.can_accept(ProcessingStation.SLOT_FUEL, "log") != "", "campfire refuses station fuel")
	station.input.add("potato", 1)
	station.select_recipe("baked_potato")
	tf.equal(String(station.status().state), ProcessingStation.STATE_EXTINGUISHED, "an unlit campfire pauses cooking")
	world.campfire_cooking.advance(30.0, world.fire_sources)
	tf.check(is_equal_approx(station.progress, 0.0), "cooking makes no progress without a burning fire")
	tf.check(world.fire_sources.ignite(cell), "the campfire ignites")
	var fire := world.fire_sources.get_state(cell)
	var burn_before := fire.burn_remaining
	world.campfire_cooking.advance(4.0, world.fire_sources)
	tf.check(station.progress > 3.9, "cooking advances while the fire burns")
	tf.check(is_equal_approx(fire.burn_remaining, burn_before), "cooking does not consume the fire's fuel")
	world.campfire_cooking.advance(6.0, world.fire_sources)
	tf.equal(station.output.count("baked_potato"), 1, "the campfire completes cooked food")
	tf.equal(station.input.count("potato"), 0, "the ingredient is consumed at completion")
	world.fire_sources.advance(10.0)
	tf.check(fire.is_burning() and is_equal_approx(fire.burn_remaining, 0.0), "the fire simulation keeps the permanent campfire lit without fuel drain")
	world.free()

# ---------------------------------------------------------------------------
# Extinguish, relight and progress
# ---------------------------------------------------------------------------

func _campfire_interruption(tf: TestFramework) -> void:
	tf.begin_suite("Extinguishing preserves campfire progress")
	var world := _campfire_world()
	var cell := Vector3i(8, 11, 8)
	world.place_campfire(cell)
	world.fire_sources.ignite(cell)
	var station := world.campfire_station(cell)
	station.input.add("potato", 1)
	station.select_recipe("baked_potato")
	world.campfire_cooking.advance(4.0, world.fire_sources)
	tf.check(station.progress > 3.9, "the potato has partial progress before extinguishing")
	tf.check(world.fire_sources.extinguish(cell), "the campfire can be extinguished mid-cook")
	tf.equal(String(station.status().state), ProcessingStation.STATE_EXTINGUISHED, "an extinguished fire pauses the station")
	world.campfire_cooking.advance(20.0, world.fire_sources)
	tf.check(is_equal_approx(station.progress, 4.0), "progress survives the extinguished period")
	tf.equal(station.output.count("baked_potato"), 0, "nothing completes while extinguished")
	tf.check(world.fire_sources.ignite(cell), "the campfire relights without requiring stored fuel")
	world.campfire_cooking.advance(6.0, world.fire_sources)
	tf.equal(station.output.count("baked_potato"), 1, "relighting resumes the same cycle")
	world.free()

# ---------------------------------------------------------------------------
# Simulation independence from visuals and the interface
# ---------------------------------------------------------------------------

func _streaming_independence(tf: TestFramework) -> void:
	tf.begin_suite("Campfire cooking continues without a visual chunk")
	var world := _campfire_world()
	var cell := Vector3i(8, 11, 8)
	world.place_campfire(cell)
	world.fire_sources.ignite(cell)
	var station := world.campfire_station(cell)
	station.input.add("potato", 1)
	station.select_recipe("baked_potato")
	world.chunks.erase(Vector2i.ZERO)
	tf.check(world.campfire_cooking.station_at(cell) == station, "cooking state survives a missing visual chunk")
	world.campfire_cooking.advance(10.0, world.fire_sources)
	tf.equal(station.output.count("baked_potato"), 1, "cooking continues while the chunk is unloaded")
	world.free()

# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

func _campfire_persistence(tf: TestFramework) -> void:
	tf.begin_suite("Campfire cooking persistence")
	var world := _campfire_world()
	var cell := Vector3i(8, 11, 8)
	world.place_campfire(cell)
	world.fire_sources.ignite(cell)
	var station := world.campfire_station(cell)
	station.select_recipe("vegetable_soup")
	for item: String in ["carrot", "tomato", "bucket_water", "wooden_bowl"]:
		station.input.add(item, 1)
	station.advance(5.0)
	tf.check(station.progress > 4.9, "the campfire is mid-cook before saving")
	var payload := world.to_save_data(Vector3(8, 11, 8), Vector2.ZERO)
	tf.equal(SaveManager.validate_payload(payload), "", "a save with campfire cooking validates")
	tf.equal((payload.campfire_cooking as Array).size(), 1, "campfire cooking is written to the save")
	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(payload, true), "", "the campfire cooking save loads")
	var loaded_exclusions: Dictionary = loaded._vegetation_exclusions()
	tf.check(loaded_exclusions.has(cell) and loaded_exclusions.has(cell + Vector3i.UP),
		"loaded campfires restore their decorative vegetation footprint")
	var restored := loaded.campfire_cooking.station_at(cell)
	tf.check(restored != null, "the cooking station returns at its saved campfire")
	if restored != null:
		tf.equal(restored.selected_recipe, "vegetable_soup", "the selected recipe survives the save")
		tf.check(is_equal_approx(restored.progress, 5.0), "cooking progress survives the save")
		tf.equal(restored.input.count("wooden_bowl"), 1, "multiple ingredients survive the save")
		tf.check(restored.heat_source == loaded.fire_sources.get_state(cell), "the restored station is bound to the restored fire")
		loaded.campfire_cooking.advance(15.0, loaded.fire_sources)
		tf.equal(restored.output.count("vegetable_soup"), 1, "the restored campfire completes the saved cycle")
		tf.equal(restored.output.count("bucket_empty"), 1, "the restored campfire returns the saved bucket")
	var empty := VoxelWorld.new()
	tf.equal(empty.apply_save_data(payload.duplicate(true), true), "", "the same save can be loaded again")
	loaded.clear()
	tf.check(not loaded._vegetation_exclusions().has(cell),
		"clearing a loaded world clears its structure vegetation footprint")
	empty.clear()
	loaded.free()
	empty.free()
	world.free()

func _structure_vegetation(tf: TestFramework) -> void:
	tf.begin_suite("Structure footprints suppress decorative vegetation")
	var world := _campfire_world()
	var cell := Vector3i(8, 11, 8)
	var initial_exclusions: Dictionary = world._vegetation_exclusions()
	var baseline := GrassCover.build_chunk_data(
		world.chunks, Vector2i.ZERO, GrassCover.QUALITY_MEDIUM, {}, initial_exclusions
	)
	tf.check(int(baseline.count) > 0, "the baseline terrain has decorative grass")

	tf.check(world.place_campfire(cell), "a campfire can be placed over decorative grass")
	var campfire_exclusions: Dictionary = world._vegetation_exclusions()
	tf.check(campfire_exclusions.has(cell) and campfire_exclusions.has(cell + Vector3i.UP),
		"campfire footprints include their occupied vertical cells")
	var campfire_grass := GrassCover.build_chunk_data(
		world.chunks, Vector2i.ZERO, GrassCover.QUALITY_MEDIUM, {}, campfire_exclusions
	)
	tf.check(int(campfire_grass.count) < int(baseline.count),
		"decorative grass is suppressed inside the campfire footprint")
	tf.check(world.remove_campfire(cell), "the placed campfire can be removed")
	var restored_campfire_grass := GrassCover.build_chunk_data(
		world.chunks, Vector2i.ZERO, GrassCover.QUALITY_MEDIUM, {}, world._vegetation_exclusions()
	)
	tf.equal(int(restored_campfire_grass.count), int(baseline.count),
		"decorative grass returns after campfire removal")
	_free_drops(world)

	tf.check(world.place_furnace(cell, 0), "a furnace can be placed over decorative grass")
	var furnace_exclusions: Dictionary = world._vegetation_exclusions()
	var furnace_grass := GrassCover.build_chunk_data(
		world.chunks, Vector2i.ZERO, GrassCover.QUALITY_MEDIUM, {}, furnace_exclusions
	)
	tf.check(int(furnace_grass.count) < int(baseline.count),
		"decorative grass is suppressed inside the furnace footprint")
	tf.check(bool(world.remove_furnace(cell).get("ok", false)), "the placed furnace can be removed")
	var restored_furnace_grass := GrassCover.build_chunk_data(
		world.chunks, Vector2i.ZERO, GrassCover.QUALITY_MEDIUM, {}, world._vegetation_exclusions()
	)
	tf.equal(int(restored_furnace_grass.count), int(baseline.count),
		"decorative grass returns after furnace removal")
	_free_drops(world)

	var plant_cell := Vector3i(5, 11, 5)
	world.chunks[Vector2i.ZERO].set_block(WorldConfig.local_from_world(plant_cell), Blocks.TALL_GRASS)
	var plant_map: Dictionary = Vegetation.build_chunk_vegetation(world.chunks, Vector2i.ZERO)
	tf.check(plant_map.has(Blocks.TALL_GRASS), "cell-based plant decorations are built normally")
	var excluded_plants: Dictionary = Vegetation.build_chunk_vegetation(
		world.chunks, Vector2i.ZERO, {plant_cell: true}
	)
	tf.check(not excluded_plants.has(Blocks.TALL_GRASS),
		"cell-based plant decorations respect footprint exclusions")
	world.free()

# ---------------------------------------------------------------------------
# Legacy save compatibility and malformed data
# ---------------------------------------------------------------------------

func _legacy_and_validation(tf: TestFramework) -> void:
	tf.begin_suite("Legacy saves and malformed cooking data")
	var world := _flat_world()
	var cell := Vector3i(4, 11, 5)
	world.place_furnace(cell, 2)
	var station := world.stations.get_station(cell)
	station.input.add("log", 2)
	station.fuel.add("stick", 1)
	station.advance(2.0)
	var payload := world.to_save_data(Vector3(8, 11, 8), Vector2.ZERO)
	var rows: Array = payload.stations
	for row: Variant in rows:
		var entry: Dictionary = row
		entry.erase("selected_recipe")
		entry.erase("locked_recipe")
	payload.erase("campfire_cooking")
	var invalid_input := payload.duplicate(true)
	var invalid_rows: Array = invalid_input.stations
	var invalid_row: Dictionary = invalid_rows[0].duplicate(true)
	invalid_row["input"] = {"stacks": [{"item": "stone", "count": 1}]}
	invalid_rows[0] = invalid_row
	invalid_input["stations"] = invalid_rows
	var invalid_loader := VoxelWorld.new()
	tf.not_equal(invalid_loader.apply_save_data(invalid_input), "", "a saved station rejects known items that are not valid ingredients")
	tf.equal(SaveManager.validate_payload(payload), "", "a legacy single-input save still validates")
	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(payload), "", "a legacy single-input save still loads")
	var restored := loaded.stations.get_station(cell)
	tf.check(restored != null, "the legacy furnace returns")
	if restored != null:
		tf.equal(restored.selected_recipe, "", "a legacy row defaults to automatic recipes")
		tf.equal(restored.input.count("log"), 2, "legacy input survives")
		tf.check(is_equal_approx(restored.progress, 2.0), "legacy progress survives")

	var victim := _campfire_world()
	var victim_cell := Vector3i(8, 11, 8)
	victim.place_campfire(victim_cell)
	victim.fire_sources.ignite(victim_cell)
	var live := victim.campfire_station(victim_cell)
	live.input.add("potato", 1)
	var bad := victim.to_save_data(Vector3(8, 11, 8), Vector2.ZERO)
	var cooking_rows: Array = bad.campfire_cooking
	(cooking_rows[0] as Dictionary)["type"] = ProcessingRecipes.STATION_FURNACE
	tf.not_equal(victim.apply_save_data(bad), "", "cooking state on the wrong station type is rejected")
	tf.check(victim.campfire_cooking.station_at(victim_cell) == live, "a rejected load keeps the live cooking station")
	tf.check(victim.fire_sources.entries.has(victim_cell), "a rejected load keeps the live fire")
	tf.equal(live.input.count("potato"), 1, "a rejected load keeps live stored items")
	var bad_fuel: Dictionary = victim.to_save_data(Vector3(8, 11, 8), Vector2.ZERO)
	var fuel_rows: Array = bad_fuel.campfire_cooking
	var fuel_row: Dictionary = fuel_rows[0].duplicate(true)
	fuel_row["fuel"] = {"stacks": [{"item": "stick", "count": 1}]}
	fuel_rows[0] = fuel_row
	bad_fuel["campfire_cooking"] = fuel_rows
	tf.not_equal(victim.apply_save_data(bad_fuel), "", "saved campfire cooking cannot own a separate fuel reserve")

	world.free()
	invalid_loader.free()
	loaded.free()
	victim.free()

# ---------------------------------------------------------------------------
# Dismantling recovers stored cooking items
# ---------------------------------------------------------------------------

func _removal(tf: TestFramework) -> void:
	tf.begin_suite("Dismantling recovers cooking contents")
	var world := _campfire_world()
	var cell := Vector3i(8, 11, 8)
	world.place_campfire(cell)
	world.fire_sources.ignite(cell)
	var station := world.campfire_station(cell)
	station.input.add("potato", 1)
	station.input.add("carrot", 1)
	station.output.add("baked_potato", 1)
	var recovery_bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	recovery_bag.add("bucket_water")
	tf.check(not world.remove_campfire(cell), "a lit campfire cannot be dismantled")
	tf.equal(world.fire_sources.extinguish_with_bucket(cell, recovery_bag, _slot_of(recovery_bag, "bucket_water")), "",
		"a water bucket extinguishes the cooking campfire")
	tf.check(world.remove_campfire(cell), "an extinguished campfire with stored cooking items can be dismantled")
	tf.equal(world.campfire_cooking.station_at(cell), null, "the cooking state is removed with the fire")
	var drops := _drop_counts(world)
	tf.equal(int(drops.get("spent_campfire", 0)), 1, "the spent campfire is recovered")
	tf.equal(int(drops.get("potato", 0)), 1, "a stored ingredient is recovered")
	tf.equal(int(drops.get("carrot", 0)), 1, "every stored ingredient is recovered")
	tf.equal(int(drops.get("baked_potato", 0)), 1, "stored cooked food is recovered")
	_free_drops(world)
	world.free()

# ---------------------------------------------------------------------------
# NPC cooking
# ---------------------------------------------------------------------------

func _npc_cooking(tf: TestFramework) -> void:
	tf.begin_suite("Villagers cook at furnaces and campfires")
	tf.equal(VillagerTasks.validate_request({"action": "tend_furnace", "recipe": "baked_potato"}), "", "an NPC accepts a furnace recipe")
	tf.equal(VillagerTasks.validate_request({"action": "tend_campfire", "recipe": "baked_potato"}), "", "an NPC accepts a campfire recipe")
	tf.not_equal(VillagerTasks.validate_request({"action": "tend_campfire", "recipe": "bread"}), "", "a campfire rejects a furnace-only recipe")
	tf.not_equal(VillagerTasks.validate_request({"action": "tend_furnace", "recipe": "unknown"}), "", "an unknown recipe is rejected")

	var world := _flat_world()
	var cell := Vector3i(4, 11, 4)
	world.place_furnace(cell, 0)
	var station := world.stations.get_station(cell)
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.position = VoxelNavigation.center_of(Vector3i(5, 11, 4))
	npc.survival.inventory.add("potato", 1)
	npc.survival.inventory.add("log", 1)
	tf.equal(String(npc.request_task({"action": "tend_furnace", "station": [4, 11, 4], "recipe": "baked_potato"}).status), "pending", "an NPC accepts a cooking task")
	_tick_task(npc)
	tf.equal(String(npc.tasks.current.get("status", "")), "running", "the NPC waits while the furnace cooks")
	tf.equal(station.selected_recipe, "baked_potato", "the NPC selects the requested recipe")
	tf.equal(station.input.count("potato"), 1, "the NPC deposits the recipe ingredient")
	tf.equal(station.fuel.count("log"), 1, "the NPC adds furnace fuel")
	station.advance(10.0)
	tf.equal(station.output.count("baked_potato"), 1, "the furnace completes the NPC's recipe")
	tf.equal(_tick_task(npc), "completed", "the NPC collects the cooked food")
	tf.equal(npc.survival.inventory.count("baked_potato"), 1, "the NPC retrieves the prepared meal")
	tf.equal(station.output.count("baked_potato"), 0, "collected food leaves the furnace")
	npc.free()
	world.free()

	var camp := _campfire_world()
	var camp_cell := Vector3i(8, 11, 8)
	camp.place_campfire(camp_cell)
	camp.fire_sources.ignite(camp_cell)
	var cook := camp.campfire_station(camp_cell)
	var cook_npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	cook_npc.world = camp
	cook_npc.position = VoxelNavigation.center_of(Vector3i(8, 11, 9))
	cook_npc.survival.inventory.add("potato", 1)
	tf.equal(String(cook_npc.request_task({"action": "tend_campfire", "fire": [8, 11, 8], "recipe": "baked_potato"}).status), "pending", "an NPC accepts a campfire cooking task")
	_tick_task(cook_npc)
	tf.equal(String(cook_npc.tasks.current.get("status", "")), "running", "the NPC waits while the campfire cooks")
	tf.equal(cook.selected_recipe, "baked_potato", "the NPC selects the campfire recipe")
	tf.equal(cook.input.count("potato"), 1, "the NPC deposits the campfire ingredient")
	var player_bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	player_bag.add("tomato", 1)
	tf.equal(cook.deposit(player_bag, _slot_of(player_bag, "tomato"), 1), "", "a player can use the campfire while the NPC's recipe is active")
	tf.equal(cook.input.count("potato") + cook.input.count("tomato"), 2, "player and NPC ingredients coexist in validated station storage")
	tf.equal(cook.withdraw(player_bag, ProcessingStation.SLOT_INPUT, 1, _stack_index(cook.input, "tomato")), "", "the player can withdraw their ingredient while the NPC uses the station")
	tf.equal(cook.input.count("tomato"), 0, "the shared transaction removes only the selected ingredient")
	camp.campfire_cooking.advance(10.0, camp.fire_sources)
	tf.equal(cook.output.count("baked_potato"), 1, "the campfire completes the NPC's food")
	tf.equal(_tick_task(cook_npc), "completed", "the NPC collects the campfire output")
	tf.equal(cook_npc.survival.inventory.count("baked_potato"), 1, "the NPC retrieves the campfire meal")
	cook_npc.free()
	camp.free()

# ---------------------------------------------------------------------------
# Bounded LLM actions and prompts
# ---------------------------------------------------------------------------

func _llm_cooking(tf: TestFramework) -> void:
	tf.begin_suite("Bounded LLM cooking actions")
	var campfire := LlmDecision.evaluate("{\"action\":\"tend_campfire\",\"fire\":[8,11,8],\"recipe\":\"baked_potato\"}", "vlg_1")
	tf.check(bool(campfire.ok), "the model can choose a campfire recipe")
	tf.equal(campfire.request.recipe, "baked_potato", "the campfire recipe reaches the task contract")
	tf.check(bool(LlmDecision.evaluate("{\"action\":\"tend_furnace\",\"recipe\":\"bread\"}", "vlg_1").ok), "the model can choose a furnace recipe")
	tf.check(not bool(LlmDecision.evaluate("{\"action\":\"tend_campfire\",\"recipe\":\"bread\"}", "vlg_1").ok), "station compatibility is enforced for model actions")
	tf.check(not bool(LlmDecision.evaluate("{\"action\":\"tend_furnace\",\"recipe\":\"unknown\"}", "vlg_1").ok), "unknown recipes are rejected before the executor")
	var prompt := LlmPrompts.system_prompt()
	tf.check(prompt.contains("wooden_bowl"), "the prompt offers the wooden bowl craft")
	tf.check(prompt.contains("vegetable_soup"), "the prompt lists cooking recipes")
	tf.check(prompt.contains("tend_campfire"), "the prompt documents campfire cooking")
