extends RefCounted
## Incremental render preparation is main-thread only, so these checks need no
## async scene pumping: step_preparation() is the same call the game loop uses.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Incremental world preparation")
	var world := VoxelWorld.new()
	world.generate(4242, 2, 2, false)
	tf.equal(world.chunks.size(), 4, "deferred generation creates all chunk data")
	tf.check(not world.is_preparing(), "a fresh deferred world is not preparing")
	var unbuilt := 0
	for node: ChunkNode in world.chunk_nodes.values():
		if node.mesh_instance.mesh == null:
			unbuilt += 1
	tf.equal(unbuilt, 4, "deferred generation commits no chunk geometry")

	tf.check(world.begin_preparation(), "preparation queue starts")
	var state := world.get_preparation_progress()
	tf.equal(int(state["total"]), 4, "queue covers every chunk")
	state = world.step_preparation(0.0)
	tf.check(int(state["completed"]) >= 1, "a zero-budget step still builds one chunk")
	tf.check(world.is_preparing(), "preparation continues while work remains")
	tf.check(float(state["progress"]) > 0.0 and float(state["progress"]) < 1.0, "progress advances")
	var built := 0
	for node: ChunkNode in world.chunk_nodes.values():
		if node.mesh_instance.mesh != null:
			built += 1
	tf.check(built >= 1, "at least one chunk has geometry after a step")

	var rendered_before := built
	world.cancel_preparation()
	tf.check(not world.is_preparing(), "cancellation stops the queue")
	state = world.step_preparation(5.0)
	tf.equal(int(state["completed"]), 0, "cancelled preparation clears its reported queue")
	tf.check(not bool(state["preparing"]), "cancelled state reports done")
	built = 0
	for node: ChunkNode in world.chunk_nodes.values():
		if node.mesh_instance.mesh != null:
			built += 1
	tf.equal(built, rendered_before, "cancelled preparation commits no further chunks")

	tf.check(world.begin_preparation(), "preparation can restart after cancellation")
	world.finish_preparation()
	tf.check(not world.is_preparing(), "finish drains the queue")
	tf.check(is_equal_approx(float(world.get_preparation_progress()["progress"]), 1.0), "finished preparation reports full progress")
	var missing := 0
	for node: ChunkNode in world.chunk_nodes.values():
		if node.mesh_instance.mesh == null or node.collision_shape.shape == null:
			missing += 1
	tf.equal(missing, 0, "every chunk has mesh and collision after preparation")

	# Collision must remain identical to the visible triangle list.
	var one_pos := Vector2i(0, 0)
	var geometry := ChunkMesher.build_chunk_geometry(world.chunks, one_pos)
	var shape := world.chunk_nodes[one_pos].collision_shape.shape as ConcavePolygonShape3D
	tf.check(shape != null, "prepared chunk uses a concave collision shape")
	if shape != null:
		tf.equal(shape.get_faces().size(), geometry.faces.size(), "collision triangles match visible geometry")

	# An edit during preparation must not race the queued chunks.
	var edited := VoxelWorld.new()
	edited.generate(2222, 2, 2, false)
	edited.begin_preparation()
	edited.step_preparation(0.0)
	var edit_cell := Vector3i(4, 40, 4)
	edited.set_block(edit_cell, Blocks.STONE)
	tf.check(not edited.is_preparing(), "an edit drains preparation before writing")
	tf.equal(edited.get_block(edit_cell), Blocks.STONE, "edit lands in authoritative data")
	missing = 0
	for node: ChunkNode in edited.chunk_nodes.values():
		if node.mesh_instance.mesh == null:
			missing += 1
	tf.equal(missing, 0, "all chunks are rendered after the edit")

	# Save/load while prepared rendering is still running.
	edited.set_block(Vector3i(5, 40, 5), Blocks.COBBLESTONE)
	var payload := edited.to_save_data(edited.spawn_position, Vector2.ZERO)
	edited.begin_preparation()
	edited.step_preparation(0.0)
	tf.check(edited.is_preparing(), "world is preparing before load")
	var error := edited.apply_save_data(payload, true)
	tf.equal(error, "", "save data applies during preparation")
	tf.check(edited.is_preparing(), "deferred load starts a fresh preparation")
	edited.finish_preparation()
	tf.equal(edited.get_block(Vector3i(5, 40, 5)), Blocks.COBBLESTONE, "loaded edits survive incremental build")

	# A rejected load leaves the active preparation queue untouched.
	edited.begin_preparation()
	edited.step_preparation(0.0)
	var damaged := payload.duplicate(true)
	damaged.clock.day_seconds = 0
	tf.check(edited.apply_save_data(damaged) != "", "invalid save rejected before touching the world")
	tf.check(edited.is_preparing(), "rejected load leaves the queue running")
	edited.cancel_preparation()

	world.free()
	edited.free()
