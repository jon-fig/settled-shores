class_name WaterMesh
extends RefCounted
## Builds a chunk's water surface mesh.
##
## Every edit rebuilds the water mesh of the touched chunks on the main thread,
## so this path is allocation-light: face normals and corner offsets live in
## static packed tables, neighbour blocks are read through direct index math,
## and the eight surrounding chunk payloads are fetched once per build.
##
## A cell's flow level stays the authoritative value in voxel data. The mesh
## gives a cell an effective height for drawing: water with water directly above
## it reads as a full block, so a falling column draws one continuous face from
## lip to floor instead of one short shelf per level.
##
## Surface corners are shared two ways. Within a layer they take one height
## averaged from the water cells touching that corner. When the neighbouring
## column's surface sits one block higher or lower, the corner also considers
## that column, so a stream cascading down terrain steps reads as a ramp instead
## of a staircase. Flat lakes stay flat, and neighbouring tiles always share the
## exact same corner. Cells with water above keep layer-only corners so the
## falling curtain never gets pulled down by a lower neighbour.
##
## Faces are emitted only where they can be seen: against non-water, non-solid
## space. Water-to-water seams need no face because the shared corner heights
## already form a continuous surface. A face never extends below its own cell.

const QUAD_ORDER := ChunkMesher.QUAD_ORDER

static var _tables_ready := false
static var _normals: Array[Vector3i] = []
static var _corners: Array[PackedVector3Array] = []

## Flow level as a fraction of a block. Gameplay queries (swimming, boats, the
## water-cell console command) use this; it deliberately ignores what is above
## the cell so a query about one cell never needs its neighbours.
static func height(id: int) -> float:
	return float(Blocks.water_level(id)) / 8.0

static func build(chunks: Dictionary, coord: Vector2i) -> ArrayMesh:
	var chunk: Chunk = chunks.get(coord)
	if chunk == null or not chunk.has_water():
		return null
	_ensure_tables()

	var size := WorldConfig.CHUNK_SIZE
	var stride := size * size
	var source := _Source.new()
	source.center = chunk.blocks
	source.size = size
	source.stride = stride
	# Chunk rows advance along +Z, so a chunk's y coordinate maps to world Z.
	source.right = _chunk_blocks(chunks, coord + Vector2i.RIGHT)
	source.left = _chunk_blocks(chunks, coord + Vector2i.LEFT)
	source.front = _chunk_blocks(chunks, coord + Vector2i.DOWN)
	source.back = _chunk_blocks(chunks, coord + Vector2i.UP)
	source.right_front = _chunk_blocks(chunks, coord + Vector2i(1, 1))
	source.right_back = _chunk_blocks(chunks, coord + Vector2i(1, -1))
	source.left_front = _chunk_blocks(chunks, coord + Vector2i(-1, 1))
	source.left_back = _chunk_blocks(chunks, coord + Vector2i(-1, -1))

	var max_y := chunk.get_max_non_air_y()
	if max_y < 0:
		return null
	var origin_vector := Vector3(WorldConfig.chunk_origin(coord))
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()

	# Padded -1..size grids, with one layer held either side of every water
	# layer so a corner can compare neighbouring columns one block up or down.
	var padded := size + 3
	var layer_cells := padded * padded
	var layer_count := max_y + 2
	var flags := PackedByteArray()
	flags.resize(layer_cells * layer_count)
	var effective := PackedFloat32Array()
	effective.resize(layer_cells * layer_count)
	var layer_has_water := PackedByteArray()
	layer_has_water.resize(layer_count)
	var needed := PackedByteArray()
	needed.resize(layer_count)
	_find_water_layers(chunk, max_y, size, stride, layer_has_water, needed)
	_fill_layers(source, needed, padded, layer_cells, flags, effective)

	var side := size + 1
	var layer_corners := PackedFloat32Array()
	layer_corners.resize(side * side)
	var smooth_corners := PackedFloat32Array()
	smooth_corners.resize(side * side)

	for y in range(max_y + 1):
		# Only layers with water in this chunk emit faces; neighbouring layers
		# are still read by the corner pass but need no corners of their own.
		if layer_has_water[y] != 1:
			continue
		var base := y * layer_cells
		_fill_layer_corners(base, padded, side, flags, effective, layer_corners)
		_fill_smooth_corners(y, max_y, layer_cells, padded, side, flags, effective, smooth_corners)

		for z in range(size):
			for x in range(size):
				var center_index := y * stride + z * size + x
				if not Blocks.is_water(source.center[center_index]):
					continue
				var slot: int = base + (z + 1) * padded + (x + 1)
				var has_above := flags[slot + layer_cells] == 1
				var cell := origin_vector + Vector3(float(x), float(y), float(z))
				for face_index in range(6):
					var normal: Vector3i = _normals[face_index]
					var neighbor := source.block(x + normal.x, y + normal.y, z + normal.z)
					if Blocks.is_solid(neighbor) or Blocks.is_water(neighbor):
						continue
					var face_corners: PackedVector3Array = _corners[face_index]
					for corner_index: int in QUAD_ORDER:
						var corner := face_corners[corner_index]
						if corner.y > 0.0:
							var gx := x + int(corner.x)
							var gz := z + int(corner.z)
							var corner_slot := gz * side + gx
							if has_above:
								# A falling or submerged cell must meet the cell
								# above at the top of its block, whatever the
								# lower neighbouring columns are doing.
								corner.y = layer_corners[corner_slot]
							else:
								# Smoothed corners are absolute world heights;
								# turn them back into an offset from this cell.
								corner.y = maxf(smooth_corners[corner_slot] - float(y), 0.0)
						else:
							corner.y = 0.0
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

## Effective height of one cell: a full block when water sits above it, else the
## cell's own flow level. Reading the cell above is what connects a falling
## stream; the flow level itself is untouched so reach on landing is unchanged.
static func _effective_height(source: _Source, x: int, y: int, z: int, id: int) -> float:
	if Blocks.is_water(source.block(x, y + 1, z)):
		return 1.0
	return height(id)

## Marks the layers that actually hold water and the one above and below them.
## Only those layers need padded data; scanning the chunk's own bytes is much
## cheaper than mapping every padded cell of an empty layer.
static func _find_water_layers(chunk: Chunk, max_y: int, size: int, stride: int,
		layer_has_water: PackedByteArray, needed: PackedByteArray) -> void:
	var data := chunk.blocks
	for y in range(max_y + 1):
		var base := y * stride
		var found := false
		for z in range(size):
			var row := base + z * size
			for x in range(size):
				if Blocks.is_water(data[row + x]):
					found = true
					break
			if found:
				break
		if found:
			layer_has_water[y] = 1
			needed[y] = 1
			if y > 0:
				needed[y - 1] = 1
			if y + 1 < needed.size():
				needed[y + 1] = 1

static func _fill_layers(source: _Source, needed: PackedByteArray, padded: int,
		layer_cells: int, flags: PackedByteArray, effective: PackedFloat32Array) -> void:
	var size := source.size
	for y in range(needed.size()):
		if needed[y] != 1:
			continue
		var base := y * layer_cells
		for z in range(-1, size + 1):
			for x in range(-1, size + 1):
				var slot: int = base + (z + 1) * padded + (x + 1)
				var id := source.block(x, y, z)
				if Blocks.is_water(id):
					flags[slot] = 1
					effective[slot] = _effective_height(source, x, y, z, id)

## Corners for one layer only, used by cells that have water above them. Those
## cells must keep the full-height curtain even when an adjacent column steps
## down, so their corners are not smoothed across layers.
static func _fill_layer_corners(base: int, padded: int, side: int,
		flags: PackedByteArray, effective: PackedFloat32Array,
		out: PackedFloat32Array) -> void:
	for gz in range(side):
		for gx in range(side):
			var sum := 0.0
			var count := 0
			for dz: int in [-1, 0]:
				for dx: int in [-1, 0]:
					var slot: int = base + (gz + dz + 1) * padded + (gx + dx + 1)
					if flags[slot] == 1:
						sum += effective[slot]
						count += 1
			out[gz * side + gx] = sum / float(count) if count > 0 else 0.0

## Surface corners for level tiles. Each of the four columns around a corner
## contributes the surface height of its nearest water cell, looking one layer
## up and one layer down. Averaging those heights turns a one-block cascade into
## a slope shared by both tiles. Comparing against the mid-block height keeps
## the current layer's own surface when a deeper column is far below it.
static func _fill_smooth_corners(y: int, max_y: int, layer_cells: int, padded: int,
		side: int, flags: PackedByteArray, effective: PackedFloat32Array,
		out: PackedFloat32Array) -> void:
	var target := float(y) + 0.5
	for gz in range(side):
		for gx in range(side):
			var sum := 0.0
			var count := 0
			for dz: int in [-1, 0]:
				for dx: int in [-1, 0]:
					var local: int = (gz + dz + 1) * padded + (gx + dx + 1)
					var best := -1.0
					var best_distance := INF
					for dy: int in [-1, 0, 1]:
						var layer := y + dy
						if layer < 0 or layer > max_y + 1:
							continue
						var slot: int = layer * layer_cells + local
						if flags[slot] != 1:
							continue
						var surface := float(layer) + effective[slot]
						var distance := absf(surface - target)
						if distance < best_distance:
							best_distance = distance
							best = surface
					if best >= 0.0:
						sum += best
						count += 1
			out[gz * side + gx] = sum / float(count) if count > 0 else 0.0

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

## The chunk's own bytes plus the eight neighbours needed for a one-cell border
## around it. Reads use local x/z in -1..size and map out-of-range coordinates
## to the matching chunk, so chunk seams never fall back to air.
class _Source:
	var center: PackedByteArray
	var right: PackedByteArray
	var left: PackedByteArray
	var front: PackedByteArray
	var back: PackedByteArray
	var right_front: PackedByteArray
	var right_back: PackedByteArray
	var left_front: PackedByteArray
	var left_back: PackedByteArray
	var size: int
	var stride: int

	func _array(dx: int, dz: int) -> PackedByteArray:
		if dx == 0 and dz == 0:
			return center
		if dx == 1 and dz == 0:
			return right
		if dx == -1 and dz == 0:
			return left
		if dx == 0 and dz == 1:
			return front
		if dx == 0 and dz == -1:
			return back
		if dx == 1 and dz == 1:
			return right_front
		if dx == 1 and dz == -1:
			return right_back
		if dx == -1 and dz == 1:
			return left_front
		return left_back

	func block(x: int, y: int, z: int) -> int:
		# The overwhelming majority of reads are inside this chunk; those go
		# straight to the byte buffer instead of mapping a neighbour chunk.
		if x >= 0 and x < size and z >= 0 and z < size:
			var local_index: int = y * stride + z * size + x
			if local_index >= 0 and local_index < center.size():
				return int(center[local_index])
			return Blocks.AIR
		var dx := 0
		var dz := 0
		var lx := x
		var lz := z
		if lx < 0:
			dx = -1
			lx += size
		elif lx >= size:
			dx = 1
			lx -= size
		if lz < 0:
			dz = -1
			lz += size
		elif lz >= size:
			dz = 1
			lz -= size
		var source := _array(dx, dz)
		var index := y * stride + lz * size + lx
		if index < 0 or index >= source.size():
			return Blocks.AIR
		return int(source[index])
