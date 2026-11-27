class_name WaterMesh
extends RefCounted

static func height(id: int) -> float:
	return float(Blocks.water_level(id)) / 8.0

static func build(chunks: Dictionary, coord: Vector2i) -> ArrayMesh:
	var chunk: Chunk = chunks.get(coord)
	if chunk == null:
		return null
	var has_water := chunk.blocks.has(Blocks.SPRING)
	if not has_water:
		for id in range(Blocks.FLOW_FIRST, Blocks.FLOW_LAST + 1):
			if chunk.blocks.has(id):
				has_water = true
				break
	if not has_water:
		return null
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var origin := WorldConfig.chunk_origin(coord)
	for y in range(chunk.get_max_non_air_y() + 1):
		for z in range(WorldConfig.CHUNK_SIZE):
			for x in range(WorldConfig.CHUNK_SIZE):
				var local := Vector3i(x, y, z)
				var id := chunk.get_block(local)
				if not Blocks.is_water(id):
					continue
				var cell := origin + local
				var h := height(id)
				for face: Dictionary in ChunkMesher.FACES:
					var normal: Vector3i = face.normal
					var adjacent := cell + normal
					var other: Chunk = chunks.get(WorldConfig.world_to_chunk(adjacent))
					var neighbor := other.get_block(WorldConfig.local_from_world(adjacent)) if other != null else Blocks.AIR
					if Blocks.is_solid(neighbor):
						continue
					if Blocks.is_water(neighbor) and (normal.y != 0 or height(neighbor) >= h):
						continue
					var low := height(neighbor) if Blocks.is_water(neighbor) else 0.0
					for index: int in ChunkMesher.QUAD_ORDER:
						var corner: Vector3 = face.corners[index]
						corner.y = h if corner.y > 0.0 else low
						vertices.append(Vector3(cell) + corner)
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
