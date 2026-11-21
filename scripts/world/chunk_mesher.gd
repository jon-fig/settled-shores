class_name ChunkMesher
extends RefCounted
## Builds a single combined mesh for a chunk from its voxel data.
##
## Only faces that touch a non-opaque neighbour are emitted, so internal faces
## between solid blocks never reach the GPU. Corners in FACES are listed
## counter-clockwise as seen from outside, with matching outward normals. Face
## brightness is baked into vertex colors (the chunk material is unshaded), which
## avoids lights entirely; the material is double-sided so the terrain stays
## watertight at block corners regardless of winding conventions.
##
## Performance notes: the chunk mesh is rebuilt on every block edit, so this
## path is deliberately allocation-light. Vertices/normals/colors are written
## into PackedArrays and committed once with ArrayMesh.add_surface_from_arrays()
## instead of calling SurfaceTool per vertex; only layers up to the chunk's
## highest non-air block are scanned; fully buried blocks are skipped before any
## color work; and block properties come from precomputed tables rather than
## dictionary lookups. The same vertex list is handed to the collision shape so
## it is not extracted from the mesh a second time.

const FACES := [
	{
		"normal": Vector3i(1, 0, 0),
		"corners": [Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(1, 0, 1)],
		"brightness": 0.80,
	},
	{
		"normal": Vector3i(-1, 0, 0),
		"corners": [Vector3(0, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 1), Vector3(0, 1, 0)],
		"brightness": 0.80,
	},
	{
		"normal": Vector3i(0, 1, 0),
		"corners": [Vector3(0, 1, 0), Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(1, 1, 0)],
		"brightness": 1.00,
	},
	{
		"normal": Vector3i(0, -1, 0),
		"corners": [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1)],
		"brightness": 0.58,
	},
	{
		"normal": Vector3i(0, 0, 1),
		"corners": [Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(1, 1, 1), Vector3(0, 1, 1)],
		"brightness": 0.90,
	},
	{
		"normal": Vector3i(0, 0, -1),
		"corners": [Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 0, 0)],
		"brightness": 0.70,
	},
]

## Godot uses clockwise front faces for both drawing and one-sided collision.
const QUAD_ORDER := [0, 2, 1, 0, 3, 2]

static var _tables_ready := false
static var _opaque_lookup := PackedByteArray()
static var _decoration_lookup := PackedByteArray()
static var _block_colors := PackedColorArray()
static var _corner_table: Array[PackedVector3Array] = []
static var _normal_table := PackedVector3Array()
static var _brightness_table := PackedFloat32Array()

## Returns the chunk mesh, or null when the chunk is empty (all air).
static func build_chunk_mesh(chunks: Dictionary, chunk_pos: Vector2i, solid_only := false) -> ArrayMesh:
	return build_chunk_geometry(chunks, chunk_pos, solid_only)["mesh"]

## Builds the render mesh plus the triangle list used for collision.
## Returns {mesh: ArrayMesh|null, faces: PackedVector3Array, face_count: int}.
static func build_chunk_geometry(chunks: Dictionary, chunk_pos: Vector2i, solid_only := false) -> Dictionary:
	var chunk: Chunk = chunks.get(chunk_pos)
	if chunk == null:
		return _empty_geometry()
	var max_y := chunk.get_max_non_air_y()
	if max_y < 0:
		return _empty_geometry()
	_ensure_tables()

	var data := chunk.blocks
	var origin := Vector3(WorldConfig.chunk_origin(chunk_pos))

	# Neighbour chunks (empty when at the world edge): one block past the border
	# is all the mesher ever needs.
	var right := _chunk_blocks(chunks, chunk_pos + Vector2i.RIGHT)
	var left := _chunk_blocks(chunks, chunk_pos + Vector2i.LEFT)
	var front := _chunk_blocks(chunks, chunk_pos + Vector2i.DOWN)
	var back := _chunk_blocks(chunks, chunk_pos + Vector2i.UP)

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var face_count := 0

	var size := WorldConfig.CHUNK_SIZE
	var layer_stride := size * size
	var height := WorldConfig.WORLD_HEIGHT
	var opaque := _opaque_lookup
	var decoration := _decoration_lookup
	var block_colors := _block_colors
	var corners_table := _corner_table
	var normal_table := _normal_table
	var brightness_table := _brightness_table
	var grass_id := Blocks.GRASS
	var grass_top := Blocks.GRASS_TOP_COLOR
	var grass_side := Blocks.GRASS_SIDE_COLOR
	var dirt_color := Blocks.get_color(Blocks.DIRT)

	for y in range(max_y + 1):
		var layer := y * layer_stride
		for z in range(size):
			var row := layer + z * size
			for x in range(size):
				var index := row + x
				var block_id := int(data[index])
				if block_id == Blocks.AIR:
					continue
				# Decorations are drawn as instanced quads and never collide.
				if decoration[block_id] == 1:
					continue
				if solid_only and not Blocks.is_solid(block_id):
					continue

				# Neighbour ids in FACES order: +X, -X, +Y, -Y, +Z, -Z.
				var n_xp := int(data[index + 1]) if x + 1 < size else _at(right, index + 1 - size)
				var n_xn := int(data[index - 1]) if x > 0 else _at(left, index + size - 1)
				var n_yp := int(data[index + layer_stride]) if y + 1 < height else Blocks.AIR
				var n_yn := int(data[index - layer_stride]) if y > 0 else Blocks.AIR
				var n_zp := int(data[index + size]) if z + 1 < size else _at(front, index + size - layer_stride)
				var n_zn := int(data[index - size]) if z > 0 else _at(back, index - size + layer_stride)

				# Buried blocks contribute nothing at all; skip them before any
				# color or vertex work.
				if (
					opaque[n_xp] == 1 and opaque[n_xn] == 1 and opaque[n_yp] == 1
					and opaque[n_yn] == 1 and opaque[n_zp] == 1 and opaque[n_zn] == 1
				):
					continue

				var position := origin + Vector3(float(x), float(y), float(z))
				var tint := 0.94 + _variation(position) * 0.12
				# Foliage gets a slightly wider deterministic tint range so large
				# canopies read as several leaf clumps instead of one flat colour.
				if block_id == Blocks.LEAVES:
					tint = 0.88 + _variation(position + Vector3(7.0, 3.0, 11.0)) * 0.22
				var base_color := block_colors[block_id]

				for face_index in range(6):
					var neighbor_id: int
					match face_index:
						0:
							neighbor_id = n_xp
						1:
							neighbor_id = n_xn
						2:
							neighbor_id = n_yp
						3:
							neighbor_id = n_yn
						4:
							neighbor_id = n_zp
						_:
							neighbor_id = n_zn
					if opaque[neighbor_id] == 1:
						continue
					var color := base_color
					if block_id == grass_id:
						# Grass keeps a green top, dirt-ish sides and a dirt bottom.
						if face_index == 2:
							color = grass_top
						elif face_index == 3:
							color = dirt_color
						else:
							color = grass_side
					elif block_id == Blocks.CRAFTING_TABLE and face_index == 2:
						color = Blocks.TABLE_TOP_COLOR
					color *= brightness_table[face_index] * tint

					var corners := corners_table[face_index]
					var normal := normal_table[face_index]
					for corner_index: int in QUAD_ORDER:
						vertices.append(position + corners[corner_index])
						normals.append(normal)
						colors.append(color)
					face_count += 1

	if face_count == 0:
		return _empty_geometry()

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return {"mesh": mesh, "faces": vertices, "face_count": face_count}

static func _empty_geometry() -> Dictionary:
	return {"mesh": null, "faces": PackedVector3Array(), "face_count": 0}

static func _chunk_blocks(chunks: Dictionary, chunk_pos: Vector2i) -> PackedByteArray:
	var chunk: Chunk = chunks.get(chunk_pos)
	if chunk == null:
		return PackedByteArray()
	return chunk.blocks

static func _at(blocks: PackedByteArray, index: int) -> int:
	if index < 0 or index >= blocks.size():
		return Blocks.AIR
	return int(blocks[index])

## Builds the static block/geometry tables ahead of an incremental rebuild so
## the first prepared chunk does not carry the one-time table cost.
static func warm_up() -> void:
	_ensure_tables()

## Builds the id-indexed tables once (block registry and face geometry are
## static for the lifetime of the process).
static func _ensure_tables() -> void:
	if _tables_ready:
		return
	_tables_ready = true

	_opaque_lookup.resize(256)
	_decoration_lookup.resize(256)
	_block_colors.resize(256)
	for key: int in Blocks.DEFINITIONS.keys():
		if bool(Blocks.DEFINITIONS[key]["opaque"]):
			_opaque_lookup[key] = 1
		if bool(Blocks.DEFINITIONS[key].get("decoration", false)):
			_decoration_lookup[key] = 1
		_block_colors[key] = Blocks.get_color(key)

	_corner_table.clear()
	_normal_table.resize(FACES.size())
	_brightness_table.resize(FACES.size())
	for face_index in range(FACES.size()):
		var corners := PackedVector3Array()
		for corner: Vector3 in FACES[face_index]["corners"]:
			corners.append(corner)
		_corner_table.append(corners)
		_normal_table[face_index] = Vector3(FACES[face_index]["normal"])
		_brightness_table[face_index] = float(FACES[face_index]["brightness"])

static func _is_opaque(block_id: int) -> bool:
	_ensure_tables()
	return block_id > 0 and block_id < 256 and _opaque_lookup[block_id] == 1

## Visible faces of a structure template, used for the placement preview.
static func build_structure_mesh(blocks: Array) -> ArrayMesh:
	var lookup := {}
	for entry: Dictionary in blocks:
		lookup[entry["offset"]] = entry["block"]

	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var face_count := 0
	for entry: Dictionary in blocks:
		var offset: Vector3i = entry["offset"]
		var block_id: int = entry["block"]
		for face_index in range(FACES.size()):
			var normal: Vector3i = FACES[face_index]["normal"]
			if lookup.has(offset + normal):
				continue
			_add_face(surface, Vector3(offset), FACES[face_index], block_id)
			face_count += 1

	if face_count == 0:
		return null
	return surface.commit()

static func _add_face(surface: SurfaceTool, offset: Vector3, face: Dictionary, block_id: int) -> void:
	var normal: Vector3i = face["normal"]
	var brightness: float = face["brightness"]
	var base_color := Blocks.get_face_color(block_id, normal)
	var tint := 0.94 + _variation(offset) * 0.12
	var color := base_color * brightness * tint
	var corners: Array = face["corners"]
	# Use the same outward-facing winding as terrain.
	for index: int in QUAD_ORDER:
		surface.set_normal(Vector3(normal))
		surface.set_color(color)
		surface.add_vertex(offset + corners[index])

## Cheap deterministic per-block tint so flat colors still read as blocks.
static func _variation(offset: Vector3) -> float:
	var h: int = int(offset.x) * 73856093 ^ int(offset.y) * 19349663 ^ int(offset.z) * 83492791
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0xFF) / 255.0
