class_name ChunkMesher
extends RefCounted
## Builds a single combined mesh for a chunk from its voxel data.
##
## Only faces that touch a non-opaque neighbour are emitted, so internal faces
## between solid blocks never reach the GPU. Corners in FACES are listed
## counter-clockwise as seen from outside, with matching outward normals. Face
## brightness is baked into vertex colors. Medium and High also use the face
## normals for daylight. The material is double-sided so the terrain stays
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
		"brightness": 0.84,
	},
	{
		"normal": Vector3i(-1, 0, 0),
		"corners": [Vector3(0, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 1), Vector3(0, 1, 0)],
		"brightness": 0.78,
	},
	{
		"normal": Vector3i(0, 1, 0),
		"corners": [Vector3(0, 1, 0), Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(1, 1, 0)],
		"brightness": 1.00,
	},
	{
		"normal": Vector3i(0, -1, 0),
		"corners": [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1)],
		"brightness": 0.66,
	},
	{
		"normal": Vector3i(0, 0, 1),
		"corners": [Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(1, 1, 1), Vector3(0, 1, 1)],
		"brightness": 0.90,
	},
	{
		"normal": Vector3i(0, 0, -1),
		"corners": [Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 0, 0)],
		"brightness": 0.72,
	},
]

## A gentle warm/cool bias per face. The sun sits to the upper right of the
## world, so the sunward faces warm up by a hair and the shaded faces drift
## cool. This is a tint on top of face brightness, not a second light.
const FACE_TINTS := [
	Color(1.03, 1.00, 0.96),
	Color(0.96, 0.99, 1.04),
	Color(1.00, 1.00, 1.00),
	Color(0.98, 0.99, 1.02),
	Color(1.02, 1.00, 0.98),
	Color(0.97, 0.99, 1.03),
]

## Baked AO levels. Shallow contact stays light and only enclosed corners
## fall into a deeper shade, so grass tops and dirt edges never turn into black
## pits. CONTACT_DARKEN shades the two top corners an adjoining higher block
## touches.
const AO_DARKEN := [0.0, 0.045, 0.095, 0.155]
const CONTACT_DARKEN := 0.10

## Godot uses clockwise front faces for both drawing and one-sided collision.
const QUAD_ORDER := [0, 2, 1, 0, 3, 2]

const FLIPPED_QUAD_ORDER := [1, 0, 3, 1, 3, 2]
## First occurrence of each corner in the cached six-vertex UV array.
const CORNER_UV_INDEX := [0, 2, 1, 4]

static var _tables_ready := false
static var _opaque_lookup := PackedByteArray()
static var _decoration_lookup := PackedByteArray()
static var _face_uvs: Array[PackedVector2Array] = []
static var _corner_table: Array[PackedVector3Array] = []
static var _normal_table := PackedVector3Array()
static var _brightness_table := PackedFloat32Array()
static var _face_tint_table := PackedColorArray()

## A worker owns these private byte copies. Never pass live Chunk objects to it.
class Job extends RefCounted:
	var chunks: Dictionary = {}
	var coord: Vector2i
	var ao := false
	var grass_quality := GrassCover.QUALITY_OFF
	var biome_env: Dictionary = {}
	var excluded_cells: Dictionary = {}
	var bed_revision := 0
	var footprint_revision := 0
	var geometry: Dictionary = {}
	var grass_data: Dictionary = {}
	var elapsed_us := 0
	var completed := false

	func build() -> void:
		var started := Time.get_ticks_usec()
		geometry = ChunkMesher.build_chunk_geometry(chunks, coord, false, ao, false)
		if grass_quality != GrassCover.QUALITY_OFF:
			grass_data = GrassCover.build_chunk_data(chunks, coord, grass_quality, biome_env, excluded_cells)
		else:
			grass_data = {}
		chunks.clear()
		elapsed_us = Time.get_ticks_usec() - started
		completed = true

static func snapshot(chunks: Dictionary, coord: Vector2i) -> Dictionary:
	var copies := {}
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var pos := coord + Vector2i(dx, dz)
			var source: Chunk = chunks.get(pos)
			if source == null:
				continue
			var copy := Chunk.new(pos)
			copy.blocks = source.blocks.duplicate()
			copy._max_non_air_y = source.get_max_non_air_y()
			copies[pos] = copy
	return copies

static func mesh_from_geometry(geometry: Dictionary) -> ArrayMesh:
	if int(geometry.get("face_count", 0)) == 0:
		return null
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, geometry["arrays"])
	return mesh

## Returns the chunk mesh, or null when the chunk is empty (all air).
static func build_chunk_mesh(chunks: Dictionary, chunk_pos: Vector2i, solid_only := false) -> ArrayMesh:
	return build_chunk_geometry(chunks, chunk_pos, solid_only)["mesh"]

## Builds the render mesh plus the triangle list used for collision.
## Returns {mesh: ArrayMesh|null, faces: PackedVector3Array, face_count: int}.
static func build_chunk_geometry(chunks: Dictionary, chunk_pos: Vector2i, solid_only := false, ao := false, create_mesh := true) -> Dictionary:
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
	var uvs := PackedVector2Array()
	var face_count := 0

	var size := WorldConfig.CHUNK_SIZE
	var layer_stride := size * size
	var height := WorldConfig.WORLD_HEIGHT
	var opaque := _opaque_lookup
	var decoration := _decoration_lookup
	var corners_table := _corner_table
	var normal_table := _normal_table
	var brightness_table := _brightness_table
	var tint_table := _face_tint_table

	var padded := size + 2
	var stride := padded * padded
	var occupancy := PackedByteArray()
	var offsets := []
	if ao:
		occupancy.resize((max_y + 4) * stride)
		for z in range(-1, size + 1):
			for x in range(-1, size + 1):
				var pos := Vector3i(origin) + Vector3i(x, 0, z)
				var source: Chunk = chunks.get(WorldConfig.world_to_chunk(pos))
				if source == null:
					continue
				var src := WorldConfig.chunk_index(WorldConfig.local_from_world(pos))
				var dst := stride + (z + 1) * padded + x + 1
				for h in range(mini(max_y + 2, height)):
					occupancy[dst] = opaque[source.blocks[src]]
					src += layer_stride
					dst += stride
		for face: Dictionary in FACES:
			var sides := PackedInt32Array()
			var n: Vector3i = face.normal
			for corner: Vector3 in face.corners:
				if n.x == 0:
					sides.append(int(corner.x) * 2 - 1)
				if n.y == 0:
					sides.append((int(corner.y) * 2 - 1) * stride)
				if n.z == 0:
					sides.append((int(corner.z) * 2 - 1) * padded)
			offsets.append(sides)

	for y in range(max_y + 1):
		var layer := y * layer_stride
		for z in range(size):
			var row := layer + z * size
			for x in range(size):
				var index := row + x
				var block_id := int(data[index])
				if block_id == Blocks.AIR or Blocks.is_water(block_id) or Blocks.is_tree(block_id):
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
				var variation := _variation(position)
				var tint := 0.985 + variation * 0.03
				var rot := (int(position.x) * 73856093 ^ int(position.z) * 19349663) & 3
				var uv_base := (block_id * 8 + (4 if variation > 0.5 else 0) + rot) * 6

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
					var value := brightness_table[face_index] * tint
					# Snow's pale atlas colours were pushed into white by direct light,
					# erasing the drift detail. Keep this material's response local.
					if block_id == Blocks.SNOW:
						value *= 0.83
					var face_tint := tint_table[face_index]
					var color := Color(value * face_tint.r, value * face_tint.g, value * face_tint.b)
					var smooth_macro := face_index == 2 and block_id in [
						Blocks.GRASS, Blocks.DIRT, Blocks.MUD, Blocks.SAND,
						Blocks.STONE, Blocks.GRAVEL, Blocks.SNOW, Blocks.LEAVES,
					]
					if not smooth_macro and face_index != 2 and block_id in [Blocks.DIRT, Blocks.MUD, Blocks.SAND, Blocks.STONE, Blocks.GRAVEL, Blocks.SNOW, Blocks.LEAVES]:
						var side_macro := TerrainMacro.surface_tint(block_id, position.x + 0.5, position.z + 0.5, false)
						color = Color(color.r * side_macro.r, color.g * side_macro.g, color.b * side_macro.b)

					var corners := corners_table[face_index]
					var normal := normal_table[face_index]
					if ao:
						var levels := PackedByteArray()
						var outside := (y + 1) * stride + (z + 1) * padded + x + 1
						outside += int(normal.x) + int(normal.z) * padded + int(normal.y) * stride
						var steps: PackedInt32Array = offsets[face_index]
						for k in range(4):
							var a := steps[k * 2]
							var b := steps[k * 2 + 1]
							var sides := occupancy[outside + a] + occupancy[outside + b]
							levels.append(3 if sides == 2 else sides + occupancy[outside + a + b])
						var order := FLIPPED_QUAD_ORDER if levels[0] + levels[2] > levels[1] + levels[3] else QUAD_ORDER
						var atlas_uv := _face_uvs[uv_base + face_index]
						for k: int in order:
							vertices.append(position + corners[k])
							normals.append(normal)
							var vc := color.darkened(AO_DARKEN[levels[k]])
							if smooth_macro:
								var mt := TerrainMacro.surface_tint(block_id, position.x + corners[k].x, position.z + corners[k].z, true)
								vc = Color(vc.r * mt.r, vc.g * mt.g, vc.b * mt.b)
							colors.append(vc)
							uvs.append(atlas_uv[CORNER_UV_INDEX[k]])
						face_count += 1
						continue
					uvs.append_array(_face_uvs[uv_base + face_index])
					for corner_index: int in QUAD_ORDER:
						vertices.append(position + corners[corner_index])
						normals.append(normal)
					if face_index == 2 and y + 1 < height:
						# An adjoining higher block shades just the two top corners it touches.
						# Only cardinal neighbours contribute, including across chunk seams.
						var above := index + layer_stride
						var east := opaque[data[above + 1] if x + 1 < size else _at(right, above + 1 - size)]
						var west := opaque[data[above - 1] if x > 0 else _at(left, above + size - 1)]
						var south := opaque[data[above + size] if z + 1 < size else _at(front, above + size - layer_stride)]
						var north := opaque[data[above - size] if z > 0 else _at(back, above - size + layer_stride)]
						var corner_ao := [north + west, south + west, south + east, north + east]
						for k: int in QUAD_ORDER:
							var vc := color.darkened(CONTACT_DARKEN * corner_ao[k])
							if smooth_macro:
								var mt := TerrainMacro.surface_tint(block_id, position.x + corners[k].x, position.z + corners[k].z, true)
								vc = Color(vc.r * mt.r, vc.g * mt.g, vc.b * mt.b)
							colors.append(vc)
					elif smooth_macro:
						for k: int in QUAD_ORDER:
							var mt := TerrainMacro.surface_tint(block_id, position.x + corners[k].x, position.z + corners[k].z, true)
							colors.append(Color(color.r * mt.r, color.g * mt.g, color.b * mt.b))
					else:
						for _corner in range(6):
							colors.append(color)
					face_count += 1

	if face_count == 0:
		return _empty_geometry()

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var geometry := {"mesh": null, "arrays": arrays, "faces": vertices, "face_count": face_count}
	if create_mesh:
		geometry["mesh"] = mesh_from_geometry(geometry)
	return geometry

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
	_face_uvs.resize(256 * 8 * 6)
	for key: int in Blocks.DEFINITIONS.keys():
		if bool(Blocks.DEFINITIONS[key]["opaque"]):
			_opaque_lookup[key] = 1
		if bool(Blocks.DEFINITIONS[key].get("decoration", false)):
			_decoration_lookup[key] = 1
		for variant in range(2):
			for rot in range(4):
				for face_index in range(6):
					var face: Dictionary = FACES[face_index]
					var rect := Blocks.face_uv_rect(key, face.normal, variant == 1)
					var effective_rot := rot if _rotatable_face(key, face_index) else 0
					var uvs := PackedVector2Array()
					for index: int in QUAD_ORDER:
						var local_uv := _rotate_uv(face_uv(face.corners[index], face.normal), effective_rot)
						uvs.append(rect.position + local_uv * rect.size)
					_face_uvs[(key * 8 + variant * 4 + rot) * 6 + face_index] = uvs

	_corner_table.clear()
	_normal_table.resize(FACES.size())
	_brightness_table.resize(FACES.size())
	_face_tint_table.resize(FACES.size())
	for face_index in range(FACES.size()):
		var corners := PackedVector3Array()
		for corner: Vector3 in FACES[face_index]["corners"]:
			corners.append(corner)
		_corner_table.append(corners)
		_normal_table[face_index] = Vector3(FACES[face_index]["normal"])
		_brightness_table[face_index] = float(FACES[face_index]["brightness"])
		_face_tint_table[face_index] = FACE_TINTS[face_index]

static func _is_opaque(block_id: int) -> bool:
	_ensure_tables()
	return block_id > 0 and block_id < 256 and _opaque_lookup[block_id] == 1

## Face-local texture coordinates, with V increasing down every vertical face.
static func face_uv(corner: Vector3, normal: Vector3i) -> Vector2:
	if normal.y != 0:
		return Vector2(corner.x, corner.z if normal.y > 0 else 1.0 - corner.z)
	if normal.x != 0:
		return Vector2(1.0 - corner.z if normal.x > 0 else corner.z, 1.0 - corner.y)
	return Vector2(corner.x if normal.z > 0 else 1.0 - corner.x, 1.0 - corner.y)

static func _rotatable_face(block_id: int, face_index: int) -> bool:
	if block_id == Blocks.GRASS:
		return face_index == 2
	return block_id in [
		Blocks.DIRT, Blocks.MUD, Blocks.STONE, Blocks.LEAVES,
		Blocks.SNOW, Blocks.GRAVEL,
	]

static func _rotate_uv(uv: Vector2, rot: int) -> Vector2:
	match rot & 3:
		1:
			return Vector2(1.0 - uv.y, uv.x)
		2:
			return Vector2(1.0 - uv.x, 1.0 - uv.y)
		3:
			return Vector2(uv.y, 1.0 - uv.x)
		_:
			return uv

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
