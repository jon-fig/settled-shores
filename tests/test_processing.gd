extends RefCounted
## Round 2: natural cobblestone, furnace placement, the reusable processing
## station core, fuel/charcoal behaviour, persistence, removal recovery,
## streaming independence and foundational NPC station work.
##
## All processing is stepped through simulated seconds; nothing waits on real
## frames. The suite never touches a user save.

const GenSettings := preload("res://scripts/world/generation_settings.gd")
const ToolModelScript := preload("res://scripts/player/tool_model.gd")

func run(tf: TestFramework) -> void:
	_cobblestone_generation(tf)
	_legacy_generation(tf)
	_crafting(tf)
	_fuel(tf)
	_placement(tf)
	_processing(tf)
	_interrupted(tf)
	_full_output(tf)
	_persistence(tf)
	_removal(tf)
	_streaming(tf)
	_npc_access(tf)
	_round1_preserved(tf)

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

func _generated(seed_value: int, preset: String, size: int, version: int) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.generation_version = version
	world.generation_settings = GenSettings.normalized(GenSettings.PRESETS[preset])
	world.generate(seed_value, size, size, false)
	return world

func _cobble_signature(world: VoxelWorld) -> String:
	var cells: Array[String] = []
	for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
		for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
			for y in range(1, 40):
				if world.get_block(Vector3i(x, y, z)) == Blocks.COBBLESTONE:
					cells.append("%d,%d,%d" % [x, y, z])
	cells.sort()
	return ",".join(cells)

func _slot_of(bag: Inventory, item: String) -> int:
	for index in range(bag.capacity):
		if String(bag.slot_at(index).get("item", "")) == item:
			return index
	return -1

func _drop_counts(world: VoxelWorld) -> Dictionary:
	var result := {}
	for cell: Vector3i in world.drops:
		var node: Node = world.drops[cell]
		var item := String(node.get_meta("item"))
		result[item] = int(result.get(item, 0)) + int(node.get_meta("count"))
	return result

# ---------------------------------------------------------------------------
# Cobblestone generation
# ---------------------------------------------------------------------------

func _cobblestone_generation(tf: TestFramework) -> void:
	tf.begin_suite("Natural cobblestone deposits")
	var first := _generated(4242, "temperate", 4, WorldGenerator.NATURAL_VERSION)
	var second := _generated(4242, "temperate", 4, WorldGenerator.NATURAL_VERSION)
	tf.equal(_cobble_signature(second), _cobble_signature(first), "the same seed produces the same cobblestone cells")
	tf.not_equal(_cobble_signature(_generated(99, "temperate", 4, WorldGenerator.NATURAL_VERSION)), _cobble_signature(first), "a different seed moves the deposits")

	var total := 0
	var coherent := 0
	for z in range(64):
		for x in range(64):
			for y in range(1, 40):
				var cell := Vector3i(x, y, z)
				if first.get_block(cell) != Blocks.COBBLESTONE:
					continue
				total += 1
				tf.check(Blocks.is_solid(first.get_block(cell + Vector3i.DOWN)), "cobblestone at %s is supported" % cell)
				tf.check(first.get_block(cell + Vector3i.UP) == Blocks.AIR, "cobblestone at %s is exposed" % cell)
				for dir: Vector2i in WorldGenerator.DIRS_4:
					if first.get_block(cell + Vector3i(dir.x, 0, dir.y)) == Blocks.COBBLESTONE:
						coherent += 1
						break
	tf.check(total >= 3, "temperate islands carry a usable deposit count (%d)" % total)
	tf.check(float(coherent) / maxf(1.0, float(total)) >= 0.6, "most cobblestone is in coherent patches, not isolated specks")

	for preset: String in ["temperate", "tropical", "arid", "highland"]:
		for seed_value in [4242, 2026]:
			var world := _generated(seed_value, preset, 4, WorldGenerator.NATURAL_VERSION)
			var count := 0
			var near_spawn := INF
			var origin := Vector3i(world.spawn_position.floor())
			for z in range(64):
				for x in range(64):
					for y in range(1, 40):
						if world.get_block(Vector3i(x, y, z)) != Blocks.COBBLESTONE:
							continue
						count += 1
						near_spawn = minf(near_spawn, Vector2(float(x - origin.x), float(z - origin.z)).length())
			tf.check(count >= 2, "%s seed %d has natural cobblestone (%d)" % [preset, seed_value, count])
			tf.check(near_spawn <= 40.0, "%s seed %d keeps cobblestone within a short walk of spawn (%.1f)" % [preset, seed_value, near_spawn])
			world.free()
	first.free()
	second.free()

func _legacy_generation(tf: TestFramework) -> void:
	tf.begin_suite("Legacy generation compatibility")
	var legacy := _generated(4242, "temperate", 4, WorldGenerator.V13_WETLAND_VERSION)
	var count := 0
	for z in range(64):
		for x in range(64):
			for y in range(1, 40):
				if legacy.get_block(Vector3i(x, y, z)) == Blocks.COBBLESTONE:
					count += 1
	tf.equal(count, 0, "version 13 untouched chunks gain no cobblestone")
	tf.check(WorldGenerator.uses_cobblestone_deposits(WorldGenerator.NATURAL_VERSION), "the current version opts into deposits")
	tf.check(not WorldGenerator.uses_cobblestone_deposits(WorldGenerator.V13_WETLAND_VERSION), "earlier versions stay on their original surfaces")
	legacy.free()

# ---------------------------------------------------------------------------
# Crafting and items
# ---------------------------------------------------------------------------

func _crafting(tf: TestFramework) -> void:
	tf.begin_suite("Cobblestone and furnace crafting")
	var bag := Inventory.new()
	bag.add("stone", 4)
	var error := Recipes.craft(bag, "cobblestone", 2)
	tf.equal(error, "", "two stone items craft one cobblestone")
	tf.equal(bag.count("stone"), 0, "cobblestone crafting spends the stone")
	tf.equal(bag.count("cobblestone"), 2, "two batches yield two cobblestones")
	tf.check(is_equal_approx(SurvivalBalance.craft_seconds("cobblestone"), 1.0), "cobblestone is a quick recipe")
	bag.add("cobblestone", 8)
	tf.equal(Recipes.craft(bag, "furnace"), "", "eight cobblestones craft a furnace")
	tf.equal(bag.count("cobblestone"), 2, "the furnace recipe spends exactly eight cobblestones")
	tf.equal(bag.count("furnace"), 1, "the furnace enters the bag")
	tf.check(is_equal_approx(SurvivalBalance.craft_seconds("furnace"), 5.0), "furnace crafting takes five seconds")
	tf.equal(int(Items.placeable_block("furnace")), Blocks.AIR, "a furnace is a station item, not a voxel block")
	tf.equal(String(Items.DEFINITIONS["furnace"].category), "station", "the furnace is registered as a station")
	tf.check(Fuel.is_fuel("charcoal"), "charcoal is registered as fuel")

	var furnace_icon: Texture2D = ToolModelScript.icon("furnace")
	var charcoal_icon: Texture2D = ToolModelScript.icon("charcoal")
	var cobble_icon: Texture2D = ToolModelScript.icon("cobblestone")
	tf.check(furnace_icon != null and charcoal_icon != null, "furnace and charcoal have original atlas cells")
	if furnace_icon != null and charcoal_icon != null and cobble_icon != null:
		tf.check(furnace_icon.get_image().save_png_to_buffer() != cobble_icon.get_image().save_png_to_buffer(), "the furnace icon is not the cobblestone tile")
		tf.check(charcoal_icon.get_image().save_png_to_buffer() != furnace_icon.get_image().save_png_to_buffer(), "charcoal has its own icon")

func _fuel(tf: TestFramework) -> void:
	tf.begin_suite("Fuel definitions")
	tf.equal(Fuel.burn_seconds("stick"), 3.0, "a stick burns for three seconds")
	tf.equal(Fuel.burn_seconds("plank"), 6.0, "a plank burns for six seconds")
	tf.equal(Fuel.burn_seconds("log"), 18.0, "a log burns for eighteen seconds")
	tf.equal(Fuel.burn_seconds("charcoal"), 40.0, "charcoal burns for forty seconds")
	tf.check(not Fuel.is_fuel("food"), "food is not furnace fuel")
	tf.check(not Fuel.is_fuel("stone"), "stone is not furnace fuel")
	tf.check(Fuel.burn_seconds("charcoal") > Fuel.burn_seconds("log") * 2.0, "charcoal is economically worth processing")

# ---------------------------------------------------------------------------
# Placement and aiming
# ---------------------------------------------------------------------------

func _placement(tf: TestFramework) -> void:
	tf.begin_suite("Furnace placement and aiming")
	var world := _flat_world()
	var cell := Vector3i(4, 11, 4)
	tf.check(world.place_furnace(cell, 0), "a furnace places on clear solid ground")
	var station := world.stations.get_station(cell)
	tf.check(station != null, "the registry owns the placed station")
	tf.equal(station.cell, cell, "the station keeps its cell")
	tf.check(world.stations.footprint.has(cell), "the station reserves its cell")
	tf.check(not world.place_furnace(cell, 0), "a second furnace cannot overlap the first")
	tf.check(not world.place_furnace(Vector3i(6, 13, 6), 0), "a furnace needs solid support")
	world.set_block(Vector3i(8, 11, 8), Blocks.STONE)
	tf.check(not world.place_furnace(Vector3i(8, 11, 8), 0), "a furnace cannot occupy a solid cell")
	tf.check(not world.set_block(cell, Blocks.STONE), "a block cannot be placed into a station cell")
	tf.check(not world.remove_block(cell + Vector3i.DOWN), "the supporting block cannot be dug out from under a station")
	tf.check(not world.place_bed(cell, 0), "a bed cannot share a station cell")
	var aimed := world.aimed_station(Vector3(4.5, 11.5, 8.5), Vector3(0, 0, -1), 6.0)
	tf.equal(aimed, cell, "the aim ray finds a station in an otherwise empty cell")
	tf.check(world.is_walkable(cell) == false, "station cells are not walkable")
	world.free()

# ---------------------------------------------------------------------------
# Processing core
# ---------------------------------------------------------------------------

func _processing(tf: TestFramework) -> void:
	tf.begin_suite("Processing station core")
	var world := _flat_world()
	var cell := Vector3i(4, 11, 4)
	world.place_furnace(cell, 1)
	var station := world.stations.get_station(cell)
	tf.equal(String(station.status().state), ProcessingStation.STATE_IDLE, "an empty furnace is idle")
	tf.check(String(station.status().reason) != "", "an idle furnace explains what it needs")

	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("log", 3)
	bag.add("stick", 1)
	bag.add("stone", 1)
	tf.check(station.can_accept(ProcessingStation.SLOT_INPUT, "stone") != "", "stone is not a valid input")
	tf.check(station.can_accept(ProcessingStation.SLOT_FUEL, "stone") != "", "stone is not a valid fuel")
	tf.check(station.can_accept(ProcessingStation.SLOT_OUTPUT, "charcoal") != "", "finished goods cannot be inserted")
	tf.equal(station.can_accept(ProcessingStation.SLOT_INPUT, "log"), "", "logs are a valid input")
	tf.equal(station.deposit(bag, _slot_of(bag, "stone"), 1), "The furnace does not accept that item.", "an invalid item is refused")
	tf.equal(station.deposit(bag, _slot_of(bag, "log"), 2), "", "logs enter the input slot")
	tf.equal(station.input.count("log"), 2, "the input holds the deposited logs")
	tf.equal(station.deposit(bag, _slot_of(bag, "stick"), 1), "", "a stick enters the fuel slot")
	tf.equal(station.fuel.count("stick"), 1, "the fuel slot holds the stick")
	tf.equal(station.deposit(bag, _slot_of(bag, "log"), 1), "", "the remaining log can also be deposited")
	tf.equal(bag.count("log"), 0, "the log stack is fully transferred")

	station.advance(3.0)
	tf.check(is_equal_approx(station.progress, 3.0), "three seconds of a stick advance the recipe by three seconds")
	tf.check(is_equal_approx(station.burn_remaining, 0.0), "the stick is spent")
	tf.equal(String(station.status().state), ProcessingStation.STATE_OUT_OF_FUEL, "a spent fuel unit reports out of fuel")
	tf.equal(station.output.count("charcoal"), 0, "partial progress produces no output")
	station.advance(5.0)
	tf.check(is_equal_approx(station.progress, 3.0), "no progress happens without useful fuel")

	bag.add("plank", 2)
	station.deposit(bag, _slot_of(bag, "plank"), 1)
	station.advance(5.0)
	tf.equal(station.output.count("charcoal"), 1, "a complete cycle yields one charcoal")
	tf.equal(station.input.count("log"), 2, "one log is consumed per charcoal")
	tf.check(is_equal_approx(station.burn_remaining, 1.0), "only five of the six plank seconds are consumed")
	tf.equal(station.completed, 1, "the completed cycle counter advances")
	tf.equal(String(station.status().state), ProcessingStation.STATE_READY, "a valid recipe with fuel is ready")

	station.advance(1.0)
	tf.equal(station.output.count("charcoal"), 1, "the last second alone does not finish a cycle")
	station.fuel.add("log", 1)
	station.advance(7.0)
	tf.equal(station.output.count("charcoal"), 2, "a repeated cycle processes stacked input")
	tf.equal(station.input.count("log"), 1, "each cycle consumes exactly one stacked log")

	# Taking output back to the bag is one validated transaction.
	var taken := station.withdraw(bag, ProcessingStation.SLOT_OUTPUT, 1)
	tf.equal(taken, "", "finished charcoal can be withdrawn")
	tf.equal(station.output.count("charcoal"), 1, "withdrawing removes exactly one unit")
	tf.equal(bag.count("charcoal"), 1, "the withdrawn charcoal reaches the bag")
	world.free()

func _interrupted(tf: TestFramework) -> void:
	tf.begin_suite("Interrupted and insufficient fuel")
	var world := _flat_world()
	var cell := Vector3i(5, 11, 5)
	world.place_furnace(cell, 0)
	var station := world.stations.get_station(cell)
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("log", 1)
	bag.add("stick", 1)
	station.deposit(bag, _slot_of(bag, "log"), 1)
	station.deposit(bag, _slot_of(bag, "stick"), 1)
	station.advance(30.0)
	tf.check(is_equal_approx(station.progress, 3.0), "three seconds of stick fuel advance three seconds and stop")
	tf.equal(station.output.count("charcoal"), 0, "an out-of-fuel station preserves partial progress instead of completing")
	tf.equal(String(station.status().state), ProcessingStation.STATE_OUT_OF_FUEL, "the status reports the missing fuel")
	tf.equal(station.input.count("log"), 1, "no input is consumed by a stalled cycle")
	station.fuel.add("log", 1)
	tf.equal(station.fuel.count("log"), 1, "the new log waits in the fuel slot")
	station.advance(5.0)
	tf.equal(station.output.count("charcoal"), 1, "refuelling resumes from the preserved progress")
	tf.check(is_equal_approx(station.progress, 0.0), "completion resets progress for the next cycle")
	world.free()

func _full_output(tf: TestFramework) -> void:
	tf.begin_suite("Full output handling")
	var world := _flat_world()
	var cell := Vector3i(6, 11, 6)
	world.place_furnace(cell, 0)
	var station := world.stations.get_station(cell)
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("log", 2)
	bag.add("log", 1)
	station.deposit(bag, _slot_of(bag, "log"), 1)
	station.deposit(bag, _slot_of(bag, "log"), 1)
	station.fuel.add("log", 1)
	station.advance(4.0)
	tf.equal(station.output.add("charcoal", Items.DEFINITIONS["charcoal"].stack), "", "the output slot can be filled for the test")
	tf.equal(station.output.add("charcoal", Items.DEFINITIONS["charcoal"].stack), "", "the second output stack can be filled for the test")
	var logs_before := station.input.count("log")
	var burn_before := station.burn_remaining
	var progress_before := station.progress
	tf.equal(String(station.status().state), ProcessingStation.STATE_BLOCKED, "a full output blocks the station")
	station.advance(20.0)
	tf.equal(station.output.count("charcoal"), Items.DEFINITIONS["charcoal"].stack * 2, "a blocked station adds no output")
	tf.equal(station.input.count("log"), logs_before, "a blocked station consumes no input")
	tf.check(is_equal_approx(station.burn_remaining, burn_before), "a blocked station preserves remaining fuel")
	tf.check(is_equal_approx(station.progress, progress_before), "a blocked station preserves progress")
	tf.equal(station.withdraw(bag, ProcessingStation.SLOT_OUTPUT, 1), "", "taking one output unblocks the station")
	tf.equal(station.withdraw(bag, ProcessingStation.SLOT_OUTPUT, Items.DEFINITIONS["charcoal"].stack), "", "the first output stack can be taken")
	tf.equal(station.withdraw(bag, ProcessingStation.SLOT_OUTPUT, Items.DEFINITIONS["charcoal"].stack, 1), "", "the second output stack can be taken")
	station.advance(20.0)
	tf.equal(station.output.count("charcoal"), 2, "the preserved cycle and the next stacked log both complete")
	tf.equal(String(station.status().state), ProcessingStation.STATE_IDLE, "an emptied input makes the furnace idle again")
	world.free()

# ---------------------------------------------------------------------------
# Persistence and removal
# ---------------------------------------------------------------------------

func _persistence(tf: TestFramework) -> void:
	tf.begin_suite("Active furnace persistence")
	var world := _flat_world()
	var cell := Vector3i(4, 11, 5)
	world.place_furnace(cell, 2)
	var station := world.stations.get_station(cell)
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("log", 3)
	station.deposit(bag, _slot_of(bag, "log"), station.input.space_for("log"))
	station.fuel.add("log", 1)
	station.advance(3.5)
	tf.check(station.progress > 3.4, "the furnace is mid-cycle before saving")

	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	tf.equal(int(payload.format_version), SaveManager.FORMAT_VERSION, "the save format version is unchanged")
	tf.equal(SaveManager.validate_payload(payload), "", "a save with an active furnace validates")
	tf.equal((payload.stations as Array).size(), 1, "the station is written to the save")
	tf.check(payload.chunks.has("0,0"), "the station's supporting chunk bytes are included")

	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(payload), "", "the active-furnace save loads")
	var restored := loaded.stations.get_station(cell)
	tf.check(restored != null, "the furnace returns at its saved position")
	if restored != null:
		tf.equal(restored.facing, 2, "the orientation is restored")
		tf.equal(restored.input.count("log"), station.input.count("log"), "input contents survive the save")
		tf.check(is_equal_approx(restored.fuel.count("log"), station.fuel.count("log")), "fuel contents survive the save")
		tf.check(is_equal_approx(restored.progress, station.progress), "processing progress survives the save")
		tf.check(is_equal_approx(restored.burn_remaining, station.burn_remaining), "remaining burn time survives the save")
		restored.advance(4.5)
		tf.equal(restored.output.count("charcoal"), 1, "processing completes after loading with the saved progress")

	var legacy := payload.duplicate(true)
	legacy.erase("stations")
	var legacy_world := VoxelWorld.new()
	tf.equal(legacy_world.apply_save_data(legacy), "", "older saves without furnace data still load")
	tf.equal(legacy_world.stations.count(), 0, "a save without stations restores an empty registry")

	var invalid := payload.duplicate(true)
	var rows: Array = (payload.stations as Array).duplicate(true)
	var duplicate: Dictionary = rows[0].duplicate(true)
	duplicate["id"] = "furnace_dup"
	rows.append(duplicate)
	invalid["stations"] = rows
	var invalid_world := VoxelWorld.new()
	tf.not_equal(invalid_world.apply_save_data(invalid), "", "overlapping saved furnaces are rejected before loading")
	invalid_world.free()

	var broken := payload.duplicate(true)
	broken.stations = [{"id": "x", "type": "kiln", "cell": [4, 11, 5], "facing": 0}]
	var broken_world := VoxelWorld.new()
	tf.not_equal(broken_world.apply_save_data(broken), "", "an unknown station type is rejected before loading")
	broken_world.free()
	world.free()
	loaded.free()
	legacy_world.free()

func _removal(tf: TestFramework) -> void:
	tf.begin_suite("Furnace removal and recovery")
	var world := _flat_world()
	var cell := Vector3i(7, 11, 7)
	world.place_furnace(cell, 3)
	var station := world.stations.get_station(cell)
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("log", 2)
	bag.add("stick", 1)
	station.deposit(bag, _slot_of(bag, "log"), 1)
	station.deposit(bag, _slot_of(bag, "stick"), 1)
	var result := world.remove_furnace(cell)
	tf.check(bool(result.ok), "a furnace can be dismantled")
	tf.check(world.stations.get_station(cell) == null, "the registry forgets the removed furnace")
	tf.check(not world.stations.footprint.has(cell), "the cell is free again")
	var drops := _drop_counts(world)
	tf.equal(int(drops.get("furnace", 0)), 1, "the furnace item is recovered")
	tf.equal(int(drops.get("log", 0)), 1, "the input log is recovered")
	tf.equal(int(drops.get("stick", 0)), 1, "remaining fuel items are recovered")
	tf.equal(int(drops.get("charcoal", 0)), 0, "no phantom charcoal is created")
	tf.check(not world.place_furnace(cell, 0), "a cell holding recovered ground items cannot be rebuilt yet")
	# The test world is not in the scene tree, so the pickup tween never finishes;
	# clear the piles directly to model a player collecting them.
	for drop_cell: Vector3i in world.drops.keys():
		world.drops[drop_cell].free()
	world.drops.clear()
	tf.check(world.place_furnace(cell, 0), "the freed cell accepts a new furnace once the drops are collected")
	tf.equal(world.remove_furnace(Vector3i(9, 11, 9)).ok, false, "removing an empty cell fails safely")
	world.free()

# ---------------------------------------------------------------------------
# Streaming and NPC access
# ---------------------------------------------------------------------------

func _streaming(tf: TestFramework) -> void:
	tf.begin_suite("Processing outside the visual draw distance")
	var world := _flat_world(8, 8)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	world._create_chunk_nodes()
	world.enable_streaming(true)
	world.set_draw_distance("low")
	world.set_stream_focus(world.spawn_position)
	world.step_streaming(1000000.0)
	var far_cell := Vector3i(116, 11, 116)
	var far_chunk := WorldConfig.world_to_chunk(far_cell)
	tf.check(not world.is_chunk_resident(far_chunk), "the far chunk starts unrendered")
	var station := world.stations.place(world, far_cell, 0)
	tf.check(station != null, "a furnace can be placed outside the drawn region")
	tf.check(world.stations.visual_for(far_cell) == null, "an unrendered station keeps no visual node")
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("log", 2)
	station.deposit(bag, _slot_of(bag, "log"), 2)
	station.fuel.add("log", 1)
	world.stations.advance(8.0)
	tf.equal(station.output.count("charcoal"), 1, "processing continues without a visual node")
	tf.check(world.stations.visual_for(far_cell) == null, "simulation never instantiates a distant model")
	world.set_stream_focus(Vector3(far_cell) + Vector3.ONE * 0.5)
	for _step in range(200):
		if world.is_chunk_resident(far_chunk):
			break
		if world.step_streaming(1000000.0) == 0:
			break
	tf.check(world.is_chunk_resident(far_chunk), "moving closer streams the far chunk in")
	tf.check(world.stations.visual_for(far_cell) != null, "returning to the area recreates the furnace visual")
	tf.equal(station.output.count("charcoal"), 1, "the visual reveal does not alter station contents")
	world.set_stream_focus(world.spawn_position)
	for _step in range(200):
		world.step_streaming(1000000.0)
		if not world.is_chunk_resident(far_chunk):
			break
	tf.check(world.stations.visual_for(far_cell) == null, "moving away releases the visual again")
	station.advance(8.0)
	tf.equal(station.output.count("charcoal"), 2, "the station keeps processing after its visual is released")
	world.free()

func _npc_access(tf: TestFramework) -> void:
	tf.begin_suite("Player and NPC share a furnace safely")
	var world := _flat_world()
	var cell := Vector3i(4, 11, 4)
	world.place_furnace(cell, 0)
	var station := world.stations.get_station(cell)
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.position = VoxelNavigation.center_of(Vector3i(5, 11, 4))
	npc.survival.inventory.add("log", 1)
	npc.survival.inventory.add("stick", 1)
	var requested := npc.request_task({"action": "tend_furnace", "station": [4, 11, 4]})
	tf.equal(String(requested.status), "pending", "an NPC accepts a furnace task")
	for _tick in range(10):
		npc.tasks.tick(npc, 0.1)
		if String(npc.tasks.last_result.get("status", "")) == "completed":
			break
	tf.equal(String(npc.tasks.last_result.get("status", "")), "completed", "the NPC services the furnace")
	tf.equal(station.input.count("log"), 1, "the NPC deposits its log as input")
	tf.equal(station.fuel.count("stick"), 1, "the NPC deposits its stick as fuel")

	var player_bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	player_bag.add("log", 1)
	player_bag.add("plank", 1)
	tf.equal(station.deposit(player_bag, _slot_of(player_bag, "log"), 1), "", "the player can deposit into the same furnace")
	tf.equal(station.withdraw(player_bag, ProcessingStation.SLOT_INPUT, 1), "", "the player can take input back")
	# Put the log back so both actors leave the station in a normal working state.
	tf.equal(station.deposit(player_bag, _slot_of(player_bag, "log"), 1), "", "the returned log is deposited again")
	station.advance(3.0)
	tf.equal(station.output.count("charcoal"), 0, "three seconds of stick does not finish charcoal")
	tf.equal(station.deposit(player_bag, _slot_of(player_bag, "plank"), 1), "", "the player adds a longer fuel unit")
	station.advance(5.0)
	tf.equal(station.output.count("charcoal"), 1, "shared deposits complete one charcoal")
	tf.equal(station.input.count("log"), 1, "exactly one log remains after one cycle")

	npc.survival.inventory.add("log", 1)
	requested = npc.request_task({"action": "tend_furnace", "station": [4, 11, 4]})
	tf.equal(String(requested.status), "pending", "the NPC can service the furnace again")
	for _tick in range(10):
		npc.tasks.tick(npc, 0.1)
		if String(npc.tasks.last_result.get("status", "")) == "completed":
			break
	tf.equal(npc.survival.inventory.count("charcoal"), 1, "the NPC collects the finished charcoal")
	tf.equal(station.output.count("charcoal"), 0, "collected output leaves the station")
	tf.check(station.input.count("log") >= 0 and station.fuel.count("stick") >= 0, "shared access never drives a slot negative")
	var total_logs: int = station.input.count("log") + station.fuel.count("log") + npc.survival.inventory.count("log") + player_bag.count("log")
	tf.equal(total_logs, 2, "shared access conserves every log across station, NPC and player")
	npc.free()
	world.free()

# ---------------------------------------------------------------------------
# Round 1 preservation
# ---------------------------------------------------------------------------

func _round1_preserved(tf: TestFramework) -> void:
	tf.begin_suite("Round 1 survival behaviour preserved")
	tf.check(bool(Items.HARVEST[Blocks.COBBLESTONE].get("required", false)), "cobblestone still needs a pickaxe")
	tf.check(is_equal_approx(Items.harvest_seconds(Blocks.COBBLESTONE, "stone_pickaxe"), SurvivalBalance.COBBLESTONE_PICKAXE_SECONDS), "cobblestone mining keeps its Round 1 duration")
	tf.equal(int(Items.harvest_yields(Blocks.COBBLESTONE, Vector3i(2, 2, 2), 99).get("cobblestone", 0)), 1, "a pickaxe harvest yields cobblestone")
	tf.check(Items.matching_tool(Blocks.COBBLESTONE, "stone_pickaxe"), "the pickaxe is the matching tool")
	tf.check(not Items.matching_tool(Blocks.COBBLESTONE, "stone_axe"), "the axe does not mine cobblestone")
	tf.check(is_equal_approx(SurvivalBalance.TREE_AXE_SECONDS, 3.5), "tree chopping pacing is unchanged")
	tf.check(is_equal_approx(SurvivalBalance.CROP_HARVEST_SECONDS, 0.8), "crop harvesting pacing is unchanged")
	var nutrition := SurvivalBalance.nutrition("food")
	tf.check(is_equal_approx(float(nutrition.satiety), 8.0), "berry satiety matches the updated balance")
	tf.check(is_equal_approx(float(nutrition.hydration), 5.0), "berry hydration matches the updated balance")
	var state := SurvivalState.new()
	state.needs.satiety = 50.0
	state.inventory.add("food", 1)
	state.recover("eat", 0)
	tf.check(state.needs.satiety < 58.0, "eating still restores gradually")
	state.tick_restoration(10.0)
	tf.check(is_equal_approx(state.needs.satiety, 58.0), "queued nutrition still settles to the updated value")
