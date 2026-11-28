class_name WaterMesh
extends RefCounted
## Builds a chunk's water surface mesh.
##
## Every edit rebuilds the water mesh of the touched chunks on the main thread,
## so this path is allocation-light: face normals and corner offsets live in
## static packed tables, chunk bytes are read through direct index math instead
## of `get_block()`, the four neighbouring chunk payloads are fetched once per
## build rather than once per face, and a chunk with no water cells exits
## immediately thanks to `Chunk.has_water()`.
##
## Faces are emitted only where they can be seen: against non-water, or where a
## lower water neighbour's level is exposed. Equal-height seams between two water
## cells (including across chunk borders) produce no geometry, and a face is
## never drawn below its own cell.

const QUAD_ORDER := ChunkMesher.QUAD_ORDER

static var _tables_ready := false
static var _normals: Array[Vector3i] = []
static var _corners: Array[PackedVector3Array] = []

static func height(id: int) -> float:
	return float(Blocks.water_level(id)) / 8.0

static func build(chunks: Dictionary, coord: Vector2i) -> ArrayMesh:
	var chunk: Chunk = chunks.get(coord)
	if chunk == null or not chunk.has_water():
		return null
	_ensure_tables()

	var data := chunk.blocks
	var max_y := chunk.get_max_non_air_y()
	if max_y < 0:
		return null
	var size := WorldConfig.CHUNK_SIZE
	var layer_stride := size * size
	var height := WorldConfig.WORLD_HEIGHT
	var origin := WorldConfig.chunk_origin(coord)
	var right := _chunk_blocks(chunks, coord + Vector2i.RIGHT)
	var left := _chunk_blocks(chunks, coord + Vector2i.LEFT)
	var front := _chunk_blocks(chunks, coord + Vector2i.DOWN)
	var back := _chunk_blocks(chunks, coord + Vector2i.UP)

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var origin_vector := Vector3(origin)

	for y in range(max_y + 1):
		var layer := y * layer_stride
		for z in range(size):
			var row := layer + z * size
			for x in range(size):
				var index := row + x
				var id := int(data[index])
				if not Blocks.is_water(id):
					continue
				var h := height(id)
				# Neighbour ids in FACES order: +X, -X, +Y, -Y, +Z, -Z.
				var neighbours := PackedInt32Array()
				neighbours.resize(6)
				neighbours[0] = int(data[index + 1]) if x + 1 < size else _at(right, index + 1 - size)
				neighbours[1] = int(data[index - 1]) if x > 0 else _at(left, index + size - 1)
				neighbours[2] = int(data[index + layer_stride]) if y + 1 < height else Blocks.AIR
				neighbours[3] = int(data[index - layer_stride]) if y > 0 else Blocks.AIR
				neighbours[4] = int(data[index + size]) if z + 1 < size else _at(front, index + size - layer_stride)
				neighbours[5] = int(data[index - size]) if z > 0 else _at(back, index - size + layer_stride)
				for face_index in range(6):
					var neighbor := neighbours[face_index]
					if Blocks.is_solid(neighbor):
						continue
					var normal: Vector3i = _normals[face_index]
					if Blocks.is_water(neighbor) and (normal.y != 0 or height(neighbor) >= h):
						continue
					var low := height(neighbor) if Blocks.is_water(neighbor) else 0.0
					var corners: PackedVector3Array = _corners[face_index]
					var cell := origin_vector + Vector3(float(x), float(y), float(z))
					for corner_index: int in QUAD_ORDER:
						var corner := corners[corner_index]
						if corner.y > 0.0:
							corner.y = h
						else:
							corner.y = low
						vertices.append(cell + corner)
						normals.append(Vector3(normal))

	if vertices.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _ensure_tables() -> void:
	if _tables_ready:
		return
	_tables_ready = true
	_normals.clear()
	_corners.clear()
	for face: Dictionary in ChunkMesher.FACES:
		_normals.append(face["normal"])
		var corners := PackedVector3Array()
		for corner: Vector3 in face["corners"]:
			corners.append(corner)
		_corners.append(corners)

## Builds the face tables ahead of the first chunk so the first water edit does
## not carry the one-time setup cost.
static func warm_up() -> void:
	_ensure_tables()

static func _chunk_blocks(chunks: Dictionary, coord: Vector2i) -> PackedByteArray:
	var chunk: Chunk = chunks.get(coord)
	if chunk == null:
		return PackedByteArray()
	return chunk.blocks

static func _at(blocks: PackedByteArray, index: int) -> int:
	if index < 0 or index >= blocks.size():
		return Blocks.AIR
	return int(blocks[index])
