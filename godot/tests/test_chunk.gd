extends RefCounted
## Chunk coordinate conversion and block storage.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Coordinates")
	tf.equal(WorldConfig.world_to_chunk(Vector3i(0, 0, 0)), Vector2i(0, 0), "origin maps to chunk (0,0)")
	tf.equal(WorldConfig.world_to_chunk(Vector3i(15, 0, 15)), Vector2i(0, 0), "15 stays in chunk (0,0)")
	tf.equal(WorldConfig.world_to_chunk(Vector3i(16, 0, 16)), Vector2i(1, 1), "16 starts chunk (1,1)")
	tf.equal(WorldConfig.world_to_chunk(Vector3i(-1, 0, -1)), Vector2i(-1, -1), "negative coords floor to chunk -1")
	tf.equal(WorldConfig.world_to_chunk(Vector3i(-16, 0, -16)), Vector2i(-1, -1), "-16 is the last cell of chunk -1")
	tf.equal(WorldConfig.world_to_chunk(Vector3i(-17, 0, -17)), Vector2i(-2, -2), "-17 is chunk -2")
	tf.equal(WorldConfig.local_from_world(Vector3i(-1, 5, -17)), Vector3i(15, 5, 15), "negative locals wrap correctly")
	tf.equal(WorldConfig.chunk_origin(Vector2i(1, 2)), Vector3i(16, 0, 32), "chunk origin is derived from chunk pos")
	tf.check(
		WorldConfig.is_valid_local(Vector3i(0, 0, 0)) and not WorldConfig.is_valid_local(Vector3i(-1, 0, 0)),
		"local bounds are enforced"
	)

	tf.begin_suite("Chunk storage")
	var chunk := Chunk.new(Vector2i(2, -1))
	tf.equal(chunk.get_block(Vector3i(0, 0, 0)), Blocks.AIR, "new chunks are all air")
	tf.check(chunk.set_block(Vector3i(3, 10, 4), Blocks.STONE), "set_block reports a change")
	tf.equal(chunk.get_block(Vector3i(3, 10, 4)), Blocks.STONE, "block reads back")
	tf.check(not chunk.set_block(Vector3i(3, 10, 4), Blocks.STONE), "writing the same id is not a change")
	tf.check(chunk.modified, "chunk is flagged modified")
	tf.equal(chunk.get_non_air_count(), 1, "non-air counter tracks edits")
	tf.check(not chunk.set_block(Vector3i(16, 0, 0), Blocks.STONE), "out-of-bounds write rejected")
	tf.equal(chunk.get_block(Vector3i(-1, 0, 0)), Blocks.AIR, "out-of-bounds read is air")
	tf.equal(WorldConfig.chunk_index(Vector3i(1, 2, 3)), (2 * 16 + 3) * 16 + 1, "flat index formula")
	tf.equal(chunk.blocks.size(), WorldConfig.chunk_byte_size(), "chunk buffer is one byte per block")
