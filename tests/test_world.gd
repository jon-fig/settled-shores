extends RefCounted
## Terrain generation, block edits, neighbour rebuilds and ray casting.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Terrain generation")
	var world := VoxelWorld.new()
	world.generate(4242, 2, 2)
	tf.equal(world.chunks.size(), 4, "2x2 chunks generated")
	tf.equal(world.get_active_chunk_count(), 4, "2x2 chunk nodes created")

	var spawn: Vector3 = world.spawn_position
	var spawn_cell := Vector3i(floori(spawn.x), int(spawn.y), floori(spawn.z))
	tf.equal(world.get_block(spawn_cell), Blocks.AIR, "spawn cell is air")
	tf.equal(world.get_block(spawn_cell + Vector3i.DOWN), Blocks.GRASS, "spawn stands on grass")
	tf.check(world.is_walkable(spawn_cell), "spawn cell is walkable")

	var spawn_surface := world.get_block(Vector3i(floori(spawn.x) + 6, int(spawn.y) - 1, floori(spawn.z)))
	tf.equal(spawn_surface, Blocks.GRASS, "spawn plateau is flat and grass covered")

	var same := VoxelWorld.new()
	same.generate(4242, 2, 2)
	tf.check(_identical(world, same), "same seed produces identical terrain")

	var other := VoxelWorld.new()
	other.generate(99, 2, 2)
	tf.check(not _identical(world, other), "different seed produces different terrain")

	tf.check(_has_block(world, Blocks.LEAVES), "trees are generated")

	tf.begin_suite("World edits")
	var rebuilds: Array = []
	world.chunk_rebuilt.connect(func(chunk_pos: Vector2i) -> void: rebuilds.append(chunk_pos))

	var test_pos := Vector3i(6, 34, 6)
	tf.check(world.set_block(test_pos, Blocks.PLANKS), "place a block")
	tf.equal(world.get_block(test_pos), Blocks.PLANKS, "placed block is stored")
	tf.check(not world.set_block(Vector3i(-1, 5, 0), Blocks.STONE), "out-of-world placement rejected")
	tf.check(not world.set_block(test_pos, 200), "unknown block id rejected")
	tf.check(world.set_blocks([]) == false, "empty batch is rejected")

	world.set_block(test_pos, Blocks.AIR)
	tf.equal(world.get_block(test_pos), Blocks.AIR, "block removed")
	tf.check(not world.remove_block(test_pos), "removing air is a no-op")

	rebuilds.clear()
	tf.check(world.set_block(Vector3i(15, 34, 5), Blocks.STONE), "place a block on a chunk border")
	tf.check(rebuilds.has(Vector2i(0, 0)), "edited chunk rebuilt")
	tf.check(rebuilds.has(Vector2i(1, 0)), "neighbour chunk rebuilt after border edit")

	tf.begin_suite("Ray casting")
	world.set_block(Vector3i(6, 40, 6), Blocks.STONE)
	var hit := world.raycast_blocks(Vector3(6.5, 45.0, 6.5), Vector3.DOWN, 10.0)
	tf.check(not hit.is_empty(), "ray hits a block")
	if not hit.is_empty():
		tf.equal(hit["position"], Vector3i(6, 40, 6), "ray reports the hit block")
		tf.equal(hit["normal"], Vector3i(0, 1, 0), "ray reports the face normal")
	var miss := world.raycast_blocks(Vector3(-100.0, 200.0, -100.0), Vector3.UP, 4.0)
	tf.check(miss.is_empty(), "ray into empty sky reports no hit")
	tf.check(world.raycast_blocks(Vector3(6.5, 45.0, 6.5), Vector3.ZERO, 5.0).is_empty(), "zero direction is rejected")

	world.free()
	same.free()
	other.free()

func _identical(a: VoxelWorld, b: VoxelWorld) -> bool:
	if a.chunks.size() != b.chunks.size():
		return false
	for chunk_pos: Vector2i in a.chunks.keys():
		var chunk_a: Chunk = a.chunks[chunk_pos]
		var chunk_b: Chunk = b.chunks[chunk_pos]
		if chunk_a == null or chunk_b == null:
			return false
		if chunk_a.blocks != chunk_b.blocks:
			return false
	return true

func _has_block(world: VoxelWorld, block_id: int) -> bool:
	for chunk: Chunk in world.chunks.values():
		for value: int in chunk.blocks:
			if value == block_id:
				return true
	return false
