extends RefCounted
## Data, voxel and persistence coverage for the agriculture system. Growth is
## driven by calendar minutes in these tests; scene-tree gameplay is covered by
## the developer-tooling smoke tests.

const SOIL := Vector3i(8, 11, 8)
const ToolModelScript := preload("res://scripts/player/tool_model.gd")

func run(tf: TestFramework) -> void:
	_definitions(tf)
	_till_plant_harvest(tf)
	_invalid_interactions(tf)
	_irrigation(tf)
	_growth_and_regrow(tf)
	_persistence(tf)
	_sim_speed_reset(tf)
	_hoe_model_and_icon(tf)

func _world() -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = 2
	world.chunks_z = 2
	world.generation_version = WorldGenerator.GENERATION_VERSION
	var chunks: Dictionary = {}
	for cx in range(2):
		for cz in range(2):
			chunks[Vector2i(cx, cz)] = Chunk.new(Vector2i(cx, cz))
	world.chunks = chunks
	for x in range(32):
		for z in range(32):
			var chunk: Chunk = chunks[Vector2i(x / 16, z / 16)]
			chunk.set_block(Vector3i(x % 16, 11, z % 16), Blocks.GRASS)
			chunk.set_block(Vector3i(x % 16, 12, z % 16), Blocks.AIR)
	world.spawn_position = Vector3(4.5, 12.0, 4.5)
	return world

func _bag() -> Inventory:
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	bag.add("stone_hoe")
	bag.equip("stone_hoe")
	return bag

func _eye(cell: Vector3i) -> Vector3:
	return Vector3(cell) + Vector3(0.5, 3.0, 2.0)

func _hoe_model_and_icon(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: hoe presentation")
	tf.check(ToolModelScript.has_model("stone_hoe"), "the hoe has a first-person model")
	var hoe_icon := ToolModelScript.icon("stone_hoe")
	var axe_icon := ToolModelScript.icon("stone_axe")
	tf.check(hoe_icon != null and axe_icon != null, "hoe and axe atlas cells exist")
	if hoe_icon != null and axe_icon != null:
		tf.check(hoe_icon.get_image().save_png_to_buffer() != axe_icon.get_image().save_png_to_buffer(),
			"the hoe inventory icon is not the axe artwork")
	var hoe := ToolModelScript.new()
	var axe := ToolModelScript.new()
	hoe.equip("stone_hoe")
	axe.equip("stone_axe")
	var hoe_mesh: ArrayMesh = hoe.mesh
	var axe_mesh: ArrayMesh = axe.mesh
	tf.check(hoe_mesh != null and axe_mesh != null, "both equippable tools build meshes")
	if hoe_mesh != null and axe_mesh != null:
		tf.check(hoe_mesh.get_aabb().size != axe_mesh.get_aabb().size,
			"the hoe silhouette differs from the axe")
		tf.check(hoe_mesh.get_aabb().size.y > axe_mesh.get_aabb().size.y,
			"the hoe has its own flat blade rather than a stone axe head")
	var viewed := ToolModelScript.new()
	viewed.first_person = true
	viewed.equip("stone_hoe")
	var fp_mesh: ArrayMesh = viewed.mesh
	tf.check(fp_mesh != null and fp_mesh == hoe_mesh, "the viewmodel and world hoe use the same transverse mesh")
	if fp_mesh != null:
		tf.check(fp_mesh.get_aabb().size.x > fp_mesh.get_aabb().size.z,
			"the hoe blade extends sideways across the handle rather than toward the camera")

func _sim_speed_reset(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: observation speed is session-only")
	var world := _world()
	world.sim_speed = 8
	world.last_sim_steps = 8
	world.clear()
	tf.equal(world.sim_speed, 1, "replacing the world resets observation speed")
	tf.equal(world.last_sim_steps, 1, "step counts restart with the new world")
	var payload := world.to_save_data(Vector3.ZERO, Vector2.ZERO)
	tf.check(not payload.has("sim_speed"), "observation speed is never saved")
	world.free()

func _definitions(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: crop definitions")
	tf.equal(Crops.TYPES.size(), 4, "four crop definitions exist")
	tf.equal(int(Crops.TYPES["wheat"]["minutes"]), 3 * Crops.DAY, "wheat matures in three days")
	tf.equal(int(Crops.TYPES["carrot"]["minutes"]), 2 * Crops.DAY, "carrots mature in two days")
	tf.equal(int(Crops.TYPES["potato"]["minutes"]), 3 * Crops.DAY, "potatoes mature in three days")
	tf.equal(int(Crops.TYPES["tomato"]["minutes"]), 4 * Crops.DAY, "tomatoes take four days first")
	tf.equal(int(Crops.TYPES["tomato"]["regrow_stage"]), 2, "tomatoes regrow from stage two")
	tf.equal(Crops.from_seed("wheat_seed"), "wheat", "wheat seeds map to wheat")
	tf.equal(Crops.from_seed("tomato_seed"), "tomato", "tomato seeds map to tomatoes")
	tf.equal(Crops.from_seed("carrot_seeds"), "carrot", "carrot seeds map to carrots")
	tf.equal(Crops.from_seed("potato_seeds"), "potato", "potato seeds map to potatoes")
	tf.equal(Crops.from_seed("carrot"), "", "edible carrots are not planting material")
	tf.equal(Crops.from_seed("potato"), "", "edible potatoes are not planting material")
	tf.check(Recipes.DEFINITIONS.has("stone_hoe"), "the stone hoe has a recipe")
	tf.check(Items.DEFINITIONS.has("wheat_seed") and Items.DEFINITIONS.has("tomato_seeds")
		and Items.DEFINITIONS.has("carrot_seeds") and Items.DEFINITIONS.has("potato_seeds"),
		"seed items are registered")

func _till_plant_harvest(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: till, plant and harvest")
	var world := _world()
	var bag := _bag()
	tf.equal(FarmActions.perform(world, bag, _eye(SOIL), "till", SOIL), "", "tilling is accepted")
	tf.equal(world.get_block(SOIL), Blocks.FARMLAND, "tilling writes the farmland voxel")
	tf.check(world.farm.plots.has(SOIL), "a plot index is created")
	bag.add("wheat_seed", 2)
	tf.equal(FarmActions.perform(world, bag, _eye(SOIL), "plant", SOIL, "wheat"), "", "planting is accepted")
	tf.equal(bag.count("wheat_seed"), 1, "one seed is consumed")
	tf.equal(world.get_block(SOIL + Vector3i.UP), Blocks.WHEAT, "the crop voxel is placed")
	var plot: Agriculture.Plot = world.farm.plots[SOIL]
	# Passive irrigation keeps the soil wet for the whole growth period; a
	# single manual watering only supplies MOIST_MINUTES of growth.
	world.set_block(SOIL + Vector3i(2, 0, 0), Blocks.SPRING)
	world.farm.advance(float(Crops.TYPES["wheat"]["minutes"]))
	world.farm.settle(plot)
	tf.check(plot.mature(), "the crop matures after enough wet calendar minutes")
	tf.equal(FarmActions.perform(world, bag, _eye(SOIL), "harvest", SOIL), "", "harvest is accepted")
	tf.equal(world.get_block(SOIL + Vector3i.UP), Blocks.AIR, "wheat harvest removes the plant")
	tf.equal(bag.count("wheat"), int(Crops.TYPES["wheat"]["yield"]["wheat"]), "wheat yield is granted")
	tf.equal(bag.count("wheat_seed"), int(Crops.TYPES["wheat"]["yield"]["wheat_seed"]) + 1,
		"harvest seeds plus the unspent seed are kept")
	world.free()

func _invalid_interactions(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: invalid interactions")
	var world := _world()
	var bare := Inventory.new(Inventory.PLAYER_CAPACITY)
	tf.check(FarmActions.validate(world, bare, "till", SOIL).contains("hoe"), "tilling needs a hoe")
	var bag := _bag()
	world.set_block(SOIL + Vector3i.UP, Blocks.STONE)
	tf.check(FarmActions.validate(world, bag, "till", SOIL).contains("clear"), "an occupied cell cannot be tilled")
	world.set_block(SOIL + Vector3i.UP, Blocks.AIR)
	tf.check(FarmActions.validate(world, bag, "plant", SOIL).contains("farmland"), "planting requires farmland")
	world.set_block(SOIL, Blocks.FARMLAND)
	tf.check(FarmActions.validate(world, bag, "plant", SOIL, "wheat") != "",
		"planting requires the crop's seed")
	tf.check(FarmActions.validate(world, bag, "water", SOIL).contains("bucket"), "watering requires a water bucket")
	world.free()

func _irrigation(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: passive irrigation")
	var world := _world()
	world.set_block(SOIL, Blocks.FARMLAND)
	var plot: Agriculture.Plot = world.farm.plots[SOIL]
	tf.check(not plot.irrigated, "farmland starts dry")
	world.set_block(SOIL + Vector3i(2, 0, 0), Blocks.SPRING)
	tf.check(plot.irrigated, "water within three blocks irrigates the plot")
	tf.equal(int(plot.moisture), int(Agriculture.MOIST_MINUTES), "irrigation fills moisture")
	world.farm.advance(float(Crops.TYPES["wheat"]["minutes"]))
	world.farm.settle(plot)
	tf.check(plot.moisture > 0, "irrigated soil stays moist")
	world.set_block(SOIL + Vector3i(2, 0, 0), Blocks.AIR)
	tf.check(not plot.irrigated, "removing the water stops irrigation")
	world.farm.advance(Agriculture.MOIST_MINUTES + 1.0)
	world.farm.settle(plot)
	tf.equal(int(plot.moisture), 0, "unirrigated soil dries out")
	world.set_block(SOIL + Vector3i(2, 0, 0), Blocks.SPRING)
	tf.check(plot.irrigated and plot.moisture > 0, "dry farmland becomes moist again")
	world.free()

func _growth_and_regrow(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: staged growth and tomato regrowth")
	var world := _world()
	world.set_block(SOIL, Blocks.FARMLAND)
	var plot: Agriculture.Plot = world.farm.plots[SOIL]
	world.set_block(SOIL + Vector3i.UP, Blocks.TOMATO)
	world.farm.settle(plot)
	tf.equal(plot.crop, "tomato", "the planted crop is indexed")
	tf.equal(plot.stage(), 0, "a new plant starts at the seedling stage")
	world.set_block(SOIL + Vector3i(2, 0, 0), Blocks.SPRING)
	world.farm.advance(float(Crops.TYPES["tomato"]["minutes"]) * 0.5)
	world.farm.settle(plot)
	tf.check(plot.stage() > 0 and not plot.mature(), "growth advances through stages")
	world.farm.advance(float(Crops.TYPES["tomato"]["minutes"]))
	world.farm.settle(plot)
	tf.check(plot.mature(), "tomatoes reach maturity")
	tf.check(world.farm.harvest(plot), "harvest succeeds")
	tf.check(not plot.mature(), "tomatoes are no longer mature after harvest")
	tf.check(plot.growth > 0.0 and plot.crop == "tomato", "tomatoes regrow from an earlier stage")
	var first_left := float(Crops.TYPES["tomato"]["minutes"]) - plot.growth
	world.farm.advance(first_left)
	world.farm.settle(plot)
	tf.check(plot.mature(), "the second harvest takes less time than the first")
	world.free()

func _persistence(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: persistence and older saves")
	var world := VoxelWorld.new()
	world.generate(4242, 2, 2)
	# Find a clear supported grass cell above the generated terrain.
	var cell := Vector3i(-1, -1, -1)
	for x in range(4, 12):
		for z in range(4, 12):
			for y in range(10, 24):
				if world.get_block(Vector3i(x, y, z)) == Blocks.GRASS and world.get_block(Vector3i(x, y + 1, z)) == Blocks.AIR:
					cell = Vector3i(x, y, z)
					break
			if cell.x >= 0:
				break
		if cell.x >= 0:
			break
	tf.check(cell.x >= 0, "a generated grass surface cell is available")
	if cell.x < 0:
		world.free()
		return
	world.set_block(cell, Blocks.FARMLAND)
	world.set_block(cell + Vector3i.UP, Blocks.WHEAT)
	var plot: Agriculture.Plot = world.farm.plots[cell]
	world.farm.water_plot(plot)
	world.farm.advance(3 * Crops.DAY / 2.0)
	world.farm.settle(plot)
	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	tf.check(payload.has("agriculture"), "the save contains agriculture data")
	var reloaded := VoxelWorld.new()
	tf.equal(reloaded.apply_save_data(payload), "", "the farm save loads")
	var restored: Agriculture.Plot = reloaded.farm.plots[cell]
	tf.check(restored != null, "the plot is restored")
	if restored != null:
		tf.check(absf(restored.growth - plot.growth) < 0.01, "growth progress survives reload")
		tf.check(absf(restored.moisture - plot.moisture) < 0.01, "moisture survives reload")
	# A genuine older save has neither farmland voxels nor an agriculture key.
	var legacy_world := VoxelWorld.new()
	legacy_world.generate(4242, 2, 2)
	var older := legacy_world.to_save_data(legacy_world.spawn_position, Vector2.ZERO)
	older.erase("agriculture")
	var third := VoxelWorld.new()
	tf.equal(third.apply_save_data(older), "", "a save without agriculture data still loads")
	legacy_world.free()
	third.free()
	reloaded.free()
	world.free()
