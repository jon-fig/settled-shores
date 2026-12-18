extends RefCounted
## Regression from a played world: a seedling planted on dry soil never grew
## and looked like bare farmland, yet it blocked every planting attempt.

const SOIL := Vector3i(8, 11, 8)

func run(tf: TestFramework) -> void:
	_replant_seedling(tf)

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

func _replant_seedling(tf: TestFramework) -> void:
	tf.begin_suite("Agriculture: replacing a stunted seedling")
	var world := _world()
	var bag := _bag()
	world.set_block(SOIL, Blocks.FARMLAND)
	bag.add("wheat_seed", 2)
	bag.add("carrot_seeds", 2)
	tf.equal(FarmActions.perform(world, bag, _eye(SOIL), "plant", SOIL, "wheat"), "",
		"the first seedling is planted")
	var plot: Agriculture.Plot = world.farm.plots[SOIL]
	tf.equal(plot.growth, 0.0, "the new seedling has not grown yet")
	tf.equal(FarmActions.perform(world, bag, _eye(SOIL), "plant", SOIL, "carrot"), "",
		"a stage-zero seedling can be replaced on soil that looks empty")
	tf.equal(world.get_block(SOIL + Vector3i.UP), Blocks.CARROT, "the replacement crop is planted")
	tf.equal(plot.crop, "carrot", "the plot index follows the replacement")
	world.set_block(SOIL + Vector3i(2, 0, 0), Blocks.SPRING)
	world.farm.advance(60.0)
	world.farm.settle(plot)
	tf.check(plot.growth > 0.0, "the replacement grows once water is available")
	var error := FarmActions.validate(world, bag, "plant", SOIL, "wheat")
	tf.check(error.contains("already growing"), "a growing crop reports why planting is refused (%s)" % error)
	world.free()
