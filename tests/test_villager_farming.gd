extends RefCounted
## Work-position regression from a played world: the plot sat on level ground,
## so only the cells beside it at the soil's walking height were usable.

func run(tf: TestFramework) -> void:
	var world := _world()
	var soil := Vector3i(10, 11, 10)
	world.set_block(soil, Blocks.FARMLAND)
	world.set_block(soil + Vector3i.UP, Blocks.WHEAT)
	var stands := VillagerFarming.work_stands(world, soil, FarmActions.target(world, soil), Vector3i(13, 12, 13))
	tf.begin_suite("Agriculture: villager work positions beside a field")
	tf.check(stands.has(Vector3i(11, 12, 10)), "level ground beside the plot is a valid work position")
	tf.check(not stands.has(soil + Vector3i.UP), "the planting target is never chosen as a work position")
	tf.check(stands.size() <= 16, "the approach search stays bounded")
	world.free()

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
	return world
