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

	tf.begin_suite("Milestone 4.2 terrain variety and materials")
	var varied_chunks := _make_chunks(4, 4)
	WorldGenerator.generate(varied_chunks, 4242, 4, 4, 3)
	tf.check(_count_block(varied_chunks, Blocks.SPRING) > 0, "new generation creates a natural pond")
	tf.check(_count_block(varied_chunks, Blocks.SAND) > 0, "pond banks include sand")
	tf.check(_count_block(varied_chunks, Blocks.GRAVEL) > 0, "pond beds or banks include gravel")
	tf.check(_count_exposed(varied_chunks, 4, 4) > 0, "new terrain keeps exposed stone accessible")
	tf.check(Blocks.is_valid(Blocks.SAND) and Blocks.is_valid(Blocks.GRAVEL), "appended shoreline block ids are registered")
	tf.check(Items.HARVEST[Blocks.SAND].item == "sand" and Items.HARVEST[Blocks.GRAVEL].item == "gravel", "shoreline blocks have survival drops")
	var min_height := WorldConfig.WORLD_HEIGHT
	var max_height := 0
	var largest_seam_step := 0
	var water_cells := _water_cells(varied_chunks)
	for z in range(4 * WorldConfig.CHUNK_SIZE):
		for x in range(4 * WorldConfig.CHUNK_SIZE):
			var height := _surface_height(varied_chunks, x, z)
			min_height = mini(min_height, height)
			max_height = maxi(max_height, height)
	for seam in range(WorldConfig.CHUNK_SIZE, 4 * WorldConfig.CHUNK_SIZE, WorldConfig.CHUNK_SIZE):
		for point in range(4 * WorldConfig.CHUNK_SIZE):
			if not _water_near(water_cells, seam, point):
				largest_seam_step = maxi(largest_seam_step, absi(_surface_height(varied_chunks, seam, point) - _surface_height(varied_chunks, seam - 1, point)))
			if not _water_near(water_cells, point, seam):
				largest_seam_step = maxi(largest_seam_step, absi(_surface_height(varied_chunks, point, seam) - _surface_height(varied_chunks, point, seam - 1)))
	tf.check(min_height >= 6 and max_height < WorldConfig.WORLD_HEIGHT - 12, "version 3 elevation stays inside height limits")
	tf.check(largest_seam_step <= 4, "heightmap stays continuous across chunk borders (largest seam step %d)" % largest_seam_step)
	var repeated_chunks := _make_chunks(4, 4)
	WorldGenerator.generate(repeated_chunks, 4242, 4, 4, 3)
	tf.check(_chunks_identical(varied_chunks, repeated_chunks), "version 3 block data is deterministic")
	var legacy_chunks := _make_chunks(4, 4)
	WorldGenerator.generate(legacy_chunks, 4242, 4, 4, 2)
	tf.equal(_count_block(legacy_chunks, Blocks.SPRING), 0, "4.1 generation version does not acquire new ponds")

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

func _make_chunks(chunks_x: int, chunks_z: int) -> Dictionary:
	var result := {}
	for x in range(chunks_x):
		for z in range(chunks_z):
			var pos := Vector2i(x, z)
			result[pos] = Chunk.new(pos)
	return result

func _count_block(chunks: Dictionary, block_id: int) -> int:
	var count := 0
	for chunk: Chunk in chunks.values():
		for block: int in chunk.blocks:
			count += int(block == block_id)
	return count

func _surface_height(chunks: Dictionary, x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		var chunk: Chunk = chunks[Vector2i(x / WorldConfig.CHUNK_SIZE, z / WorldConfig.CHUNK_SIZE)]
		var block := chunk.get_block(Vector3i(x % WorldConfig.CHUNK_SIZE, y, z % WorldConfig.CHUNK_SIZE))
		if Blocks.is_solid(block) and block not in [Blocks.LEAVES, Blocks.WOOD, Blocks.SPRING]:
			return y
	return -1

func _count_exposed(chunks: Dictionary, chunks_x: int, chunks_z: int) -> int:
	var count := 0
	for z in range(chunks_z * WorldConfig.CHUNK_SIZE):
		for x in range(chunks_x * WorldConfig.CHUNK_SIZE):
			var y := _surface_height(chunks, x, z)
			var chunk: Chunk = chunks[Vector2i(x / WorldConfig.CHUNK_SIZE, z / WorldConfig.CHUNK_SIZE)]
			count += int(chunk.get_block(Vector3i(x % WorldConfig.CHUNK_SIZE, y, z % WorldConfig.CHUNK_SIZE)) == Blocks.STONE)
	return count

func _water_cells(chunks: Dictionary) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for z in range(4 * WorldConfig.CHUNK_SIZE):
		for x in range(4 * WorldConfig.CHUNK_SIZE):
			for y in range(WorldConfig.WORLD_HEIGHT):
				if _surface_block(chunks, x, y, z) == Blocks.SPRING:
					result.append(Vector2i(x, z))
	return result

func _water_near(cells: Array[Vector2i], x: int, z: int) -> bool:
	for cell: Vector2i in cells:
		if absi(cell.x - x) <= 7 and absi(cell.y - z) <= 7:
			return true
	return false

func _surface_block(chunks: Dictionary, x: int, y: int, z: int) -> int:
	if x < 0 or z < 0 or x >= 64 or z >= 64:
		return Blocks.AIR
	var chunk: Chunk = chunks[Vector2i(x / WorldConfig.CHUNK_SIZE, z / WorldConfig.CHUNK_SIZE)]
	return chunk.get_block(Vector3i(x % WorldConfig.CHUNK_SIZE, y, z % WorldConfig.CHUNK_SIZE))

func _chunks_identical(a: Dictionary, b: Dictionary) -> bool:
	for pos: Vector2i in a.keys():
		if a[pos].blocks != b[pos].blocks:
			return false
	return true
