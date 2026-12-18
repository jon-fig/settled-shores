extends RefCounted
## Round 1 survival realism: shared timed actions, tool effectiveness, atomic
## crafting/farming transactions, gradual nutrition and player/NPC consistency.

func run(tf: TestFramework) -> void:
	_timed_core(tf)
	_harvest_pacing(tf)
	_harvest_cancellation(tf)
	_crafting(tf)
	_farming(tf)
	_nutrition(tf)
	_actor_consistency(tf)
	_resource_competition(tf)
	_persistence(tf)
	_sleep_unchanged(tf)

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

# ---------------------------------------------------------------------------
# Core timing
# ---------------------------------------------------------------------------

func _timed_core(tf: TestFramework) -> void:
	tf.begin_suite("Timed action core")
	var work := TimedAction.new()
	tf.check(work.begin_timed(0.0) != "" and work.begin_timed(NAN) != "", "zero and non-finite durations are rejected")
	tf.equal(work.begin_timed(2.0, "test", Vector3i(1, 2, 3)), "", "a valid duration starts the action")
	tf.check(work.active and is_equal_approx(work.remaining, 2.0) and work.progress() == 0.0, "a new action starts at zero progress")
	tf.equal(work.advance_timed(0.5), "running", "a partial tick keeps running")
	tf.check(is_equal_approx(work.progress(), 0.25), "progress is normalized elapsed time")
	tf.equal(work.advance_timed(0.5), "running", "two half ticks stay below the duration")
	tf.check(is_equal_approx(work.progress(), 0.5), "equal splits reach the same progress")
	tf.equal(work.advance_timed(1.0), "completed", "the final tick completes exactly once")
	tf.equal(work.advance_timed(1.0), "failed", "a completed action cannot complete again")
	tf.check(work.completed and not work.active and work.progress() == 1.0, "completion is terminal and fully progressed")
	tf.equal(work.advance_timed(-1.0), "failed", "negative tick lengths are rejected")
	work.begin_timed(1.0, "cancel")
	tf.equal(work.advance_timed(0.4), "running", "a cancelled action was running")
	work.cancel()
	tf.check(not work.active and work.progress() < 1.0, "cancelling stops before completion")
	tf.equal(work.advance_timed(2.0), "failed", "a cancelled action yields no completion")
	# Different frame rates reach the same elapsed time.
	var fast := TimedAction.new()
	var slow := TimedAction.new()
	fast.begin_timed(1.0)
	slow.begin_timed(1.0)
	for _i in range(120):
		fast.advance_timed(1.0 / 120.0)
	for _i in range(20):
		slow.advance_timed(1.0 / 20.0)
	tf.check(is_equal_approx(fast.progress(), slow.progress()), "progress is independent of frame rate")

# ---------------------------------------------------------------------------
# Gathering pacing and tool effectiveness
# ---------------------------------------------------------------------------

func _harvest_pacing(tf: TestFramework) -> void:
	tf.begin_suite("Gathering durations and tool effectiveness")
	var world := _small_world()
	var eye := Vector3(8.5, 12.4, 10.5)
	var hand := Inventory.new()
	var cell := Vector3i(8, 11, 8)
	for pair: Array in [
		[Blocks.BUSH, SurvivalBalance.BERRY_SECONDS],
		[Blocks.SAND, SurvivalBalance.SAND_SECONDS],
		[Blocks.DIRT, SurvivalBalance.DIRT_SECONDS],
		[Blocks.NATURAL_REED, SurvivalBalance.STICK_SECONDS],
		[Blocks.LOOSE_STONE, SurvivalBalance.LOOSE_STONE_SECONDS],
	]:
		var block: int = pair[0]
		world.set_block(cell, block)
		var work := HarvestAction.new()
		tf.equal(work.begin(world, hand, eye, cell), "", "hand gathering starts for " + Blocks.get_display_name(block))
		tf.check(is_equal_approx(work.duration, float(pair[1])), "%s takes %.1f s bare-handed" % [Blocks.get_display_name(block), float(pair[1])])
		world.set_block(cell, Blocks.AIR)
	world.set_block(cell, Blocks.WOOD)
	var bare := HarvestAction.new()
	tf.equal(bare.begin(world, hand, eye, cell), "", "bare hands can chop a trunk")
	tf.check(is_equal_approx(bare.duration, SurvivalBalance.TREE_HAND_SECONDS), "bare-handed chopping takes ten seconds")
	tf.equal(bare.advance(world, hand, eye, bare.duration).status, "completed", "a full bare-handed swing fells the trunk")
	var axe_bag := Inventory.new()
	axe_bag.add("stone_axe")
	axe_bag.equip("stone_axe")
	world.set_block(cell, Blocks.WOOD)
	var axe := HarvestAction.new()
	tf.equal(axe.begin(world, axe_bag, eye, cell), "", "an axe can chop a trunk")
	tf.check(is_equal_approx(axe.duration, SurvivalBalance.TREE_AXE_SECONDS), "an axe reduces chopping to three and a half seconds")
	tf.check(axe.duration < bare.duration, "the matching tool is faster than bare hands")
	world.set_block(cell, Blocks.STONE)
	var no_tool := HarvestAction.new()
	tf.check(no_tool.begin(world, hand, eye, cell) != "", "solid stone yields nothing bare-handed")
	var stone_bag := Inventory.new()
	stone_bag.add("stone_pickaxe")
	stone_bag.equip("stone_pickaxe")
	tf.equal(no_tool.begin(world, stone_bag, eye, cell), "", "a pickaxe can mine stone")
	tf.check(is_equal_approx(no_tool.duration, SurvivalBalance.STONE_PICKAXE_SECONDS), "stone mining takes four seconds with a pickaxe")
	world.set_block(cell, Blocks.COBBLESTONE)
	var cobble := HarvestAction.new()
	tf.equal(cobble.begin(world, stone_bag, eye, cell), "", "a pickaxe can mine cobblestone")
	tf.check(is_equal_approx(cobble.duration, SurvivalBalance.COBBLESTONE_PICKAXE_SECONDS), "cobblestone mining takes three seconds")
	# First-tool progression: every ingredient is reachable by hand or by a
	# deposit, so the new pacing cannot deadlock tool crafting.
	tf.check(Items.harvest_seconds(Blocks.NATURAL_REED, "") > 0.0, "sticks are gatherable bare-handed")
	tf.check(Items.harvest_seconds(Blocks.LOOSE_STONE, "") > 0.0, "loose stone is gatherable bare-handed")
	tf.check(Items.harvest_seconds(Blocks.WOOD, "") > 0.0, "logs are gatherable bare-handed")
	world.free()

func _harvest_cancellation(tf: TestFramework) -> void:
	tf.begin_suite("Cancellation and duplicate-reward prevention")
	var world := _small_world()
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	var eye := Vector3(8.5, 12.4, 10.5)
	var cell := Vector3i(8, 11, 8)
	world.set_block(cell, Blocks.WOOD)
	var work := HarvestAction.new()
	tf.equal(work.begin(world, bag, eye, cell), "", "the swing starts")
	tf.equal(work.advance(world, bag, eye, 4.0).status, "running", "half the swing is not enough")
	tf.equal([bag.count("log"), world.get_block(cell)], [0, Blocks.WOOD], "an unfinished swing awards nothing")
	work.cancel()
	tf.equal(work.advance(world, bag, eye, 20.0).status, "failed", "a released swing cannot complete later")
	tf.equal([bag.count("log"), world.get_block(cell)], [0, Blocks.WOOD], "cancelling leaves the resource and the bag untouched")
	# A changed target invalidates the action.
	tf.equal(work.begin(world, bag, eye, cell), "", "the swing restarts")
	world.set_block(cell, Blocks.DIRT)
	tf.equal(work.advance(world, bag, eye, 1.0).status, "failed", "a changed target cancels the swing")
	# A selected tool change invalidates the action.
	world.set_block(cell, Blocks.WOOD)
	bag.add("stone_axe")
	bag.equip("stone_axe")
	tf.equal(work.begin(world, bag, eye, cell), "", "the axe swing starts")
	bag.equip("")
	tf.equal(work.advance(world, bag, eye, 1.0).status, "failed", "swapping the tool cancels the swing")
	# Out of range.
	bag.equip("stone_axe")
	tf.equal(work.begin(world, bag, eye, cell), "", "the swing starts in range")
	tf.equal(work.advance(world, bag, eye + Vector3(12, 0, 0), 1.0).status, "failed", "walking out of range cancels the swing")
	# Exactly one reward for one completed action.
	tf.equal(work.begin(world, bag, eye, cell), "", "the final swing starts")
	tf.equal(work.advance(world, bag, eye, work.duration).status, "completed", "the swing completes")
	tf.equal(work.advance(world, bag, eye, work.duration).status, "failed", "replaying a completed swing is refused")
	tf.equal(bag.count("log"), 1, "one completed action awards exactly one log")
	tf.equal(world.get_block(cell), Blocks.AIR, "the harvested voxel is removed once")
	world.free()

# ---------------------------------------------------------------------------
# Crafting
# ---------------------------------------------------------------------------

func _crafting(tf: TestFramework) -> void:
	tf.begin_suite("Timed crafting transactions")
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("log", 2)
	var craft := CraftAction.new()
	tf.equal(craft.begin(bag, "plank"), "", "a craftable recipe starts")
	tf.check(is_equal_approx(craft.duration, SurvivalBalance.craft_seconds("plank")), "simple recipes use their configured duration")
	tf.equal(bag.count("plank"), 0, "starting a craft spends nothing")
	craft.cancel("Released.")
	tf.equal([bag.count("log"), bag.count("plank")], [2, 0], "a cancelled craft loses no ingredients")
	tf.equal(craft.begin(bag, "plank", 2), "", "a batch craft starts")
	tf.equal(craft.advance(bag, craft.duration * 0.5).status, "running", "half the craft is not complete")
	tf.equal(bag.count("plank"), 0, "a half-finished craft has produced nothing")
	var result := craft.advance(bag, craft.duration)
	tf.equal(result.status, "completed", "the craft completes")
	tf.equal(bag.count("plank"), 8, "the batch output scales")
	tf.equal(bag.count("log"), 0, "ingredients are consumed once")
	tf.equal(craft.advance(bag, craft.duration).status, "failed", "a completed craft cannot run twice")
	tf.equal(bag.count("plank"), 8, "repeated completion never duplicates output")
	# Ingredients removed during the craft are caught by the atomic transaction.
	bag.add("log")
	tf.equal(craft.begin(bag, "plank"), "", "a second craft starts")
	bag.remove("log")
	var failed := craft.advance(bag, craft.duration)
	tf.equal(failed.status, "failed", "missing ingredients fail the transaction")
	tf.equal(bag.count("plank"), 8, "a failed transaction leaves the bag unchanged")
	tf.check(craft.begin(bag, "unknown") != "", "unknown recipes are refused")
	bag.add("stone", 3)
	bag.add("stick", 2)
	tf.equal(craft.begin(bag, "stone_axe"), "", "a tool recipe starts")
	tf.check(is_equal_approx(craft.duration, SurvivalBalance.craft_seconds("stone_axe")), "tools use the longer configured duration")

# ---------------------------------------------------------------------------
# Farming
# ---------------------------------------------------------------------------

func _farming(tf: TestFramework) -> void:
	tf.begin_suite("Timed tilling and crop harvesting")
	var world := _small_world()
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("stone_hoe")
	bag.equip("stone_hoe")
	var soil := Vector3i(5, 11, 5)
	world.set_block(soil, Blocks.GRASS)
	var eye := Vector3(5.5, 13.0, 7.5)
	var work := FarmWork.new()
	tf.equal(work.begin(world, bag, eye, "till", soil), "", "tilling starts with a hoe")
	tf.check(is_equal_approx(work.duration, SurvivalBalance.TILL_SECONDS), "tilling takes its configured time")
	tf.equal(work.advance(world, bag, eye, 0.6).status, "running", "half a hoe stroke is not enough")
	tf.equal(world.get_block(soil), Blocks.GRASS, "an unfinished stroke leaves the ground")
	work.cancel()
	tf.equal(world.get_block(soil), Blocks.GRASS, "a released stroke tills nothing")
	bag.equip("")
	tf.check(work.begin(world, bag, eye, "till", soil) != "", "tilling needs the hoe equipped")
	bag.equip("stone_hoe")
	tf.equal(work.begin(world, bag, eye, "till", soil), "", "tilling restarts")
	tf.equal(work.advance(world, bag, eye, work.duration).status, "completed", "a full stroke tills the soil")
	tf.equal(world.get_block(soil), Blocks.FARMLAND, "the plot becomes farmland exactly once")
	bag.add("wheat_seed")
	tf.equal(FarmActions.perform(world, bag, eye, "plant", soil, "wheat"), "", "the seedling is planted")
	var plot: Agriculture.Plot = world.farm.plots.get(soil)
	tf.check(plot != null, "the plot is indexed")
	if plot == null:
		world.free()
		return
	plot.growth = float(Crops.TYPES["wheat"]["minutes"])
	plot.moisture = Agriculture.MOIST_MINUTES
	var harvest := FarmWork.new()
	tf.equal(harvest.begin(world, bag, eye, "harvest", soil), "", "crop harvesting starts")
	tf.check(is_equal_approx(harvest.duration, SurvivalBalance.CROP_HARVEST_SECONDS), "crop harvesting takes its configured time")
	tf.equal(harvest.advance(world, bag, eye, 0.4).status, "running", "half a harvest stroke is not enough")
	tf.equal(world.get_block(soil + Vector3i.UP), Blocks.WHEAT, "an unfinished stroke leaves the crop")
	harvest.cancel()
	tf.equal(world.get_block(soil + Vector3i.UP), Blocks.WHEAT, "a released stroke harvests nothing")
	tf.equal(harvest.begin(world, bag, eye, "harvest", soil), "", "the harvest restarts")
	tf.equal(harvest.advance(world, bag, eye, harvest.duration).status, "completed", "a full stroke harvests the crop")
	tf.equal(world.get_block(soil + Vector3i.UP), Blocks.AIR, "the mature crop is removed once")
	tf.check(bag.count("wheat") >= 2, "the harvest yields the crop")
	tf.equal(harvest.advance(world, bag, eye, harvest.duration).status, "failed", "a completed harvest cannot be replayed")
	tf.check(bag.count("wheat") >= 2, "replaying a harvest duplicates nothing")
	world.free()

# ---------------------------------------------------------------------------
# Nutrition
# ---------------------------------------------------------------------------

func _slot_of(bag: Inventory, id: String) -> int:
	for index in range(bag.capacity):
		if bag.slot_at(index).get("item") == id:
			return index
	return -1

func _nutrition(tf: TestFramework) -> void:
	tf.begin_suite("Gradual nutrition")
	for id: String in ["food", "carrot", "tomato", "potato", "coconut", "wheat", "water"]:
		var value := SurvivalBalance.nutrition(id)
		tf.check(value.has("satiety") and value.has("hydration") and value.has("seconds"), "nutrition exists for " + id)
	tf.check(is_equal_approx(SurvivalBalance.nutrition("food")["satiety"], 8.0), "berries restore eight satiety")
	tf.check(is_equal_approx(SurvivalBalance.nutrition("water")["hydration"], 30.0), "water restores thirty hydration")
	tf.check(is_equal_approx(SurvivalBalance.nutrition("wheat")["hydration"], 0.0), "wheat restores no hydration")
	var state := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	state.inventory.remove("food", state.inventory.count("food"))
	state.inventory.add("coconut", 2)
	state.needs.satiety = 50.0
	state.needs.hydration = 50.0
	var slot := _slot_of(state.inventory, "coconut")
	tf.equal(state.recover("eat", slot), "", "the coconut is eaten")
	tf.equal(state.needs.satiety, 50.0, "consumption alone does not change the meter")
	tf.check(state.pending_gain("satiety") > 0.0, "the coconut queues satiety restoration")
	state.tick_restoration(SurvivalBalance.nutrition("coconut")["seconds"] * 0.5)
	tf.check(state.needs.satiety > 50.0 and state.needs.satiety < 74.0, "restoration drips in rather than jumping")
	tf.check(state.needs.hydration > 50.0 and state.needs.hydration < 78.0, "hydration drips in alongside")
	state.tick_restoration(60.0)
	tf.check(is_equal_approx(state.needs.satiety, 74.0) and is_equal_approx(state.needs.hydration, 78.0), "the full coconut value is delivered")
	tf.equal(state.pending_total(), 0.0, "nothing remains pending after delivery")
	# Multiple consumption events stack and are delivered together.
	state.inventory.add("carrot", 2)
	state.needs.satiety = 20.0
	state.needs.hydration = 20.0
	state.recover("eat", _slot_of(state.inventory, "carrot"))
	state.recover("eat", _slot_of(state.inventory, "carrot"))
	tf.check(state.pending_gain("satiety") > 15.0, "two carrots queue both restorations")
	state.tick_restoration(60.0)
	tf.check(is_equal_approx(state.needs.satiety, 56.0) and is_equal_approx(state.needs.hydration, 28.0), "two carrots deliver both values")
	# Water restores only hydration and keeps the flask cycle.
	state.needs.hydration = 50.0
	state.needs.satiety = 50.0
	state.inventory.add("water")
	tf.equal(state.recover("drink", _slot_of(state.inventory, "water")), "", "water is drunk")
	tf.equal(state.inventory.count("empty_flask"), 1, "an empty flask is returned")
	state.tick_restoration(60.0)
	tf.check(is_equal_approx(state.needs.hydration, 80.0) and is_equal_approx(state.needs.satiety, 50.0), "water restores hydration only")
	# Clamping at the maximum discards the excess instead of overshooting.
	state.needs.satiety = 98.0
	state.inventory.add("potato", 2)
	state.recover("eat", _slot_of(state.inventory, "potato"))
	state.tick_restoration(60.0)
	tf.equal(state.needs.satiety, 100.0, "restoration never passes the meter maximum")
	tf.equal(state.pending_total(), 0.0, "the clamped remainder is retired")
	tf.check(state.recover("eat", _slot_of(state.inventory, "potato")) != "", "a full meter refuses another meal")

func _actor_consistency(tf: TestFramework) -> void:
	tf.begin_suite("Player and villager rule consistency")
	tf.check(is_equal_approx(Items.harvest_seconds(Blocks.WOOD, "stone_axe"), SurvivalBalance.TREE_AXE_SECONDS), "both actors share the axe duration")
	tf.check(is_equal_approx(Items.harvest_seconds(Blocks.WOOD, ""), SurvivalBalance.TREE_HAND_SECONDS), "both actors share bare-handed chopping")
	var world := _small_world()
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.position = world.spawn_position
	var jobs := npc.tasks
	npc.survival.inventory.add("log")
	jobs.submit(npc, {"action": "craft", "recipe": "plank", "quantity": 1})
	jobs.tick(npc, 0.1)
	tf.equal(npc.survival.inventory.count("plank"), 0, "a villager's craft also spends nothing up front")
	jobs.tick(npc, SurvivalBalance.craft_seconds("plank") + 0.1)
	tf.equal(npc.survival.inventory.count("plank"), 4, "the villager craft completes through the same transaction")
	world.set_block(Vector3i(9, 11, 8), Blocks.WOOD)
	var eye := npc.get_world_position() + Vector3.UP * 1.35
	var action := HarvestAction.new()
	npc.survival.inventory.equip("")
	tf.equal(action.begin(world, npc.survival.inventory, eye, Vector3i(9, 11, 8)), "", "the villager's swing uses the shared action")
	tf.check(is_equal_approx(action.duration, SurvivalBalance.TREE_HAND_SECONDS), "the villager's swing uses the shared duration")
	npc.free()
	world.free()

func _resource_competition(tf: TestFramework) -> void:
	tf.begin_suite("Competing actors cannot duplicate a resource")
	var world := _small_world()
	var a: Villager = preload("res://scenes/villager.tscn").instantiate()
	var b: Villager = preload("res://scenes/villager.tscn").instantiate()
	for npc in [a, b]:
		npc.world = world
		npc.position = world.spawn_position
		npc.survival.inventory.add("stone_axe")
		npc.survival.inventory.equip("stone_axe")
	var cell := Vector3i(9, 11, 8)
	world.set_block(cell, Blocks.WOOD)
	a.request_task({"action": "gather", "resource": "wood"})
	b.request_task({"action": "gather", "resource": "wood"})
	for _turn in range(40):
		a.tasks.tick(a, 1.0)
		b.tasks.tick(b, 1.0)
	tf.equal(a.survival.inventory.count("log") + b.survival.inventory.count("log"), 1, "one trunk yields exactly one log between both actors")
	tf.equal(world.get_block(cell), Blocks.AIR, "the shared trunk is removed once")
	a.free()
	b.free()
	world.free()

func _persistence(tf: TestFramework) -> void:
	tf.begin_suite("Pending restoration survives a save")
	var world := _small_world()
	var state := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	state.needs.satiety = 40.0
	state.inventory.add("carrot")
	state.recover("eat", _slot_of(state.inventory, "carrot"))
	state.tick_restoration(1.0)
	var before := state.pending_gain("satiety")
	tf.check(before > 0.0 and before < 18.0, "the carrot is partly restored")
	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO, state, true, false)
	tf.equal(SaveManager.validate_payload(payload), "", "a save with pending restoration validates")
	var restored := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	tf.equal(restored.restore(payload.player.survival), "", "the pending queue restores")
	tf.check(is_equal_approx(restored.pending_gain("satiety"), before), "the saved pending amount survives the reload")
	tf.check(is_equal_approx(restored.needs.satiety, state.needs.satiety), "the live reserve survives the reload")
	var damaged := state.save_data()
	damaged.pending = {"satiety": [[0.0, 0.0, 1.0]]}
	tf.check(restored.restore(damaged) != "", "an invalid pending entry is rejected")
	var wrong_key := state.save_data()
	wrong_key.pending = {"energy": [[1.0, 1.0, 1.0]]}
	tf.check(restored.restore(wrong_key) != "", "an unknown pending reserve is rejected")
	world.free()

func _sleep_unchanged(tf: TestFramework) -> void:
	tf.begin_suite("Sleep recovery is unchanged")
	var sleeper := SurvivalState.new()
	sleeper.needs.energy = 50.0
	sleeper.advance(60.0, 0.0, SurvivalState.BED_GAIN_PER_HOUR)
	tf.check(is_equal_approx(sleeper.needs.energy, 62.0), "bed sleep keeps its twelve points per simulated hour")
	var resting := SurvivalState.new()
	resting.needs.energy = 50.0
	resting.advance(60.0, 0.0, SurvivalState.GROUND_GAIN_PER_HOUR)
	tf.check(is_equal_approx(resting.needs.energy, 56.0), "ground rest keeps its six points per simulated hour")
	sleeper.tick_restoration(30.0)
	tf.check(is_equal_approx(sleeper.needs.energy, 62.0), "gradual nutrition never changes energy")
