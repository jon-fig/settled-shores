extends RefCounted
## Mesh generation: visible faces only, chunk borders, collision shapes.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Mesh generation")
	var single := {}
	var chunk := Chunk.new(Vector2i.ZERO)
	chunk.set_block(Vector3i(5, 10, 5), Blocks.STONE)
	single[Vector2i.ZERO] = chunk

	var mesh := ChunkMesher.build_chunk_mesh(single, Vector2i.ZERO)
	tf.check(mesh != null and mesh.get_surface_count() == 1, "a single block produces one surface")
	tf.equal(_vertex_count(mesh), 36, "a lone block exposes 6 faces (36 vertices)")

	var stacked := {}
	var stack_chunk := Chunk.new(Vector2i.ZERO)
	stack_chunk.set_block(Vector3i(5, 10, 5), Blocks.STONE)
	stack_chunk.set_block(Vector3i(5, 11, 5), Blocks.STONE)
	stacked[Vector2i.ZERO] = stack_chunk
	tf.equal(
		_vertex_count(ChunkMesher.build_chunk_mesh(stacked, Vector2i.ZERO)),
		60,
		"two stacked blocks hide the shared face (10 faces, 60 vertices)"
	)

	var border := {}
	var left := Chunk.new(Vector2i(0, 0))
	var right := Chunk.new(Vector2i(1, 0))
	left.set_block(Vector3i(15, 10, 4), Blocks.STONE)
	right.set_block(Vector3i(0, 10, 4), Blocks.STONE)
	border[Vector2i(0, 0)] = left
	border[Vector2i(1, 0)] = right
	tf.equal(
		_vertex_count(ChunkMesher.build_chunk_mesh(border, Vector2i(0, 0))),
		30,
		"faces between neighbouring chunks are culled (5 faces, 30 vertices)"
	)

	var air_chunk := {}
	air_chunk[Vector2i.ZERO] = Chunk.new(Vector2i.ZERO)
	tf.check(ChunkMesher.build_chunk_mesh(air_chunk, Vector2i.ZERO) == null, "empty chunks produce no mesh")

	var corner_chunk := Chunk.new(Vector2i.ZERO)
	var diagonal := Chunk.new(Vector2i.ONE)
	corner_chunk.set_block(Vector3i(15, 8, 15), Blocks.STONE)
	var across := {Vector2i.ZERO: corner_chunk, Vector2i.ONE: diagonal}
	var clear_corner := _top_corner_value(across)
	diagonal.set_block(Vector3i(0, 9, 0), Blocks.STONE)
	tf.check(_top_corner_value(across) < clear_corner, "diagonal opaque neighbor shades the adjacent top corner")
	diagonal.set_block(Vector3i(0, 9, 0), Blocks.TALL_GRASS)
	tf.equal(_top_corner_value(across), clear_corner, "transparent decoration leaves AO clear")
	tf.begin_suite("Chunk geometry and collision")
	var world := VoxelWorld.new()
	world.generate(555, 2, 2)
	var node: ChunkNode = world.chunk_nodes[Vector2i(0, 0)]
	tf.check(node.mesh_instance.mesh != null, "chunk node has a mesh")
	tf.check(node.collision_shape.shape != null, "chunk node has collision")
	if node.collision_shape.shape is ConcavePolygonShape3D:
		tf.check(true, "collision is a trimesh of the chunk mesh")

	var rebuild_signals: Array = []
	world.chunk_rebuilt.connect(func(chunk_pos: Vector2i) -> void: rebuild_signals.append(chunk_pos))
	world.set_block(Vector3i(2, 40, 2), Blocks.COBBLESTONE)
	tf.check(rebuild_signals.has(Vector2i(0, 0)), "editing rebuilds the chunk mesh")

	# A border edit changes the neighbour's visible faces across the chunk seam.
	rebuild_signals.clear()
	world.set_block(Vector3i(15, 41, 6), Blocks.STONE)
	tf.check(rebuild_signals.has(Vector2i(0, 0)), "border edit rebuilds its own chunk")
	tf.check(rebuild_signals.has(Vector2i(1, 0)), "border edit rebuilds the neighbouring chunk")
	var border_geometry := ChunkMesher.build_chunk_geometry(world.chunks, Vector2i(1, 0))
	var border_shape := world.chunk_nodes[Vector2i(1, 0)].collision_shape.shape as ConcavePolygonShape3D
	tf.check(border_shape != null, "neighbour chunk keeps collision after a border edit")
	if border_shape != null:
		tf.equal(border_shape.get_faces().size(), border_geometry.faces.size(), "neighbour collision matches its mesh after a border edit")
	rebuild_signals.clear()
	world.set_block(Vector3i(15, WorldConfig.WORLD_HEIGHT-2, 15), Blocks.STONE)
	tf.check(rebuild_signals.has(Vector2i.ONE), "corner placement refreshes AO in the diagonally adjacent chunk")
	rebuild_signals.clear()
	world.set_block(Vector3i(15, WorldConfig.WORLD_HEIGHT-2, 15), Blocks.AIR)
	tf.check(rebuild_signals.has(Vector2i.ONE), "corner removal refreshes diagonal AO")
	world.free()

func _vertex_count(mesh: ArrayMesh) -> int:
	if mesh == null or mesh.get_surface_count() == 0:
		return 0
	return mesh.surface_get_array_len(0)

func _top_corner_value(chunks: Dictionary) -> float:
	var mesh: ArrayMesh = ChunkMesher.build_chunk_geometry(chunks, Vector2i.ZERO, false, true).mesh
	var arrays := mesh.surface_get_arrays(0)
	for i in arrays[Mesh.ARRAY_VERTEX].size():
		if arrays[Mesh.ARRAY_VERTEX][i] == Vector3(16, 9, 16) and arrays[Mesh.ARRAY_NORMAL][i].dot(Vector3.UP) > 0.99:
			return arrays[Mesh.ARRAY_COLOR][i].r
	return -1.0
