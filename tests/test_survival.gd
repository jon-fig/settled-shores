extends RefCounted

class ControllerProbe extends NpcController:
	var updates := 0

	func update(_npc: Node, _delta: float) -> void:
		updates += 1

func run(tf: TestFramework) -> void:
	_character_family(tf)
	_inventory(tf)
	_recipes(tf)
	_nutrition_values(tf)
	_time_and_needs(tf)
	_harvesting(tf)
	_water_refill(tf)
	_ground_items(tf)
	_competing_gatherers(tf)
	_resource_search(tf)
	_tasks(tf)
	_village_routine(tf)
	_hungry_farm_maintenance(tf)
	_home_return_routine(tf)
	_player_progression(tf)
	_saves(tf)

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

func _harvesting(tf: TestFramework) -> void:
	tf.begin_suite("Timed voxel harvests")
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
	npc.survival.inventory.remove("food", npc.survival.inventory.count("food"))
	npc.survival.needs.satiety = 0.0
	jobs.tick(npc, 0.1)
	for tick in range(80):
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
	tf.check(not VillagerTasks._refill_search_contains(eye, water + Vector3i.UP * 5),
		"refill stand rejects water outside the refill action's bounded source scan")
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
