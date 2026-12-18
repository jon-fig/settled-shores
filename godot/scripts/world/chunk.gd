class_name Chunk
extends RefCounted
## Voxel data for a 16 x WORLD_HEIGHT x 16 column of blocks.
##
## Blocks are stored as one byte each in a PackedByteArray, indexed with
## WorldConfig.chunk_index(): index = (y * 16 + z) * 16 + x.
## Air is id 0, so a freshly allocated chunk is 100% air and only costs its
## 16 KiB buffer — no nodes, no per-block objects.

var chunk_pos: Vector2i
var blocks: PackedByteArray
var modified := false

var _non_air_count := 0
## Number of water cells (source or flowing), maintained on every write so the
## water mesher and the world can skip water-free chunks in constant time.
var _water_count := 0
## Highest Y that contains a non-air block (-1 for an empty chunk). The mesher
## stops scanning above this, which skips most of the 64-block column.
var _max_non_air_y := -1

func _init(p_chunk_pos: Vector2i = Vector2i.ZERO) -> void:
	chunk_pos = p_chunk_pos
	blocks = PackedByteArray()
	blocks.resize(WorldConfig.chunk_byte_size())

func get_block(local: Vector3i) -> int:
	if not WorldConfig.is_valid_local(local):
		return Blocks.AIR
	return int(blocks[WorldConfig.chunk_index(local)])

## Writes one block. Returns true only when the stored id actually changed.
func set_block(local: Vector3i, block_id: int) -> bool:
	if not WorldConfig.is_valid_local(local):
		return false
	var index := WorldConfig.chunk_index(local)
	var previous := int(blocks[index])
	if previous == block_id:
		return false
	if previous == Blocks.AIR:
		_non_air_count += 1
	elif block_id == Blocks.AIR:
		_non_air_count -= 1
	var was_water := Blocks.is_water(previous)
	if was_water != Blocks.is_water(block_id):
		_water_count += -1 if was_water else 1
	blocks[index] = block_id
	if block_id != Blocks.AIR:
		_max_non_air_y = maxi(_max_non_air_y, local.y)
	elif local.y >= _max_non_air_y:
		# Removing the top block is rare; rescanning downward is cheap and
		# keeps the mesher from scanning empty sky.
		_refresh_max_y()
	modified = true
	return true

## Replaces the whole chunk payload (used by save loading).
func replace_all(data: PackedByteArray) -> bool:
	if data.size() != WorldConfig.chunk_byte_size():
		return false
	blocks = data
	recount()
	modified = true
	return true

## Recounts non-air blocks after a bulk payload swap.
func recount() -> void:
	var count := 0
	var water := 0
	for value: int in blocks:
		if value != Blocks.AIR:
			count += 1
		if Blocks.is_water(value):
			water += 1
	_non_air_count = count
	_water_count = water
	_max_non_air_y = -1
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		var layer := y * WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
		for index in range(layer, layer + WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE):
			if int(blocks[index]) != Blocks.AIR:
				_max_non_air_y = y
				return

## Highest Y containing a block, or -1 when the chunk is empty.
func get_max_non_air_y() -> int:
	return _max_non_air_y

func _refresh_max_y() -> void:
	for y in range(_max_non_air_y, -1, -1):
		var layer := y * WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
		for index in range(layer, layer + WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE):
			if int(blocks[index]) != Blocks.AIR:
				_max_non_air_y = y
				return
	_max_non_air_y = -1

func get_non_air_count() -> int:
	return _non_air_count

func get_water_count() -> int:
	return _water_count

func has_water() -> bool:
	return _water_count > 0

func is_empty() -> bool:
	return _non_air_count == 0
