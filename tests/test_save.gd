extends RefCounted
## Save/load round trips, selective chunk storage and corrupt save handling.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Save and load")
	var path := "user://test_world_save.json"
	_cleanup([path, path + ".bak", path + ".tmp"])

	var world := VoxelWorld.new()
	world.generate(2026, 2, 2)
	world.set_block(Vector3i(4, 40, 4), Blocks.COBBLESTONE)
	world.set_block(Vector3i(20, 40, 4), Blocks.PLANKS) # chunk (1,0)

	var payload := world.to_save_data(Vector3(4.5, 41.0, 4.5), Vector2(0.5, -0.2))
	tf.equal(payload.generation_version, 3, "new saves record the terrain generation version")
	tf.equal(SaveManager.write_payload(payload, path), "", "save file written")
	tf.check(FileAccess.file_exists(path), "save file exists on disk")
	tf.equal((payload["chunks"] as Dictionary).size(), 2, "only modified chunks are stored")

	var loaded := SaveManager.load_file(path)
	tf.check(loaded["ok"], "save file loads (error: %s)" % String(loaded["error"]))
	if loaded["ok"]:
		var world_loaded := VoxelWorld.new()
		var apply_error: String = world_loaded.apply_save_data(loaded["data"])
		tf.equal(apply_error, "", "save data applies cleanly")
		tf.equal(world_loaded.world_seed, 2026, "seed restored")
		tf.equal(world_loaded.get_block(Vector3i(4, 40, 4)), Blocks.COBBLESTONE, "first edit restored")
		tf.equal(world_loaded.get_block(Vector3i(20, 40, 4)), Blocks.PLANKS, "second chunk edit restored")
		tf.equal(
			world_loaded.get_block(Vector3i(30, 20, 30)),
			world.get_block(Vector3i(30, 20, 30)),
			"unmodified terrain matches the regenerated world"
		)
		tf.check(world_loaded.chunks[Vector2i(1, 0)].modified, "loaded chunks stay marked modified")
		world_loaded.free()

	var old_world := VoxelWorld.new()
	old_world.generation_version = 2
	old_world.generate(2026, 2, 2)
	old_world.set_block(Vector3i(4, 40, 4), Blocks.COBBLESTONE)
	var old_payload := old_world.to_save_data(Vector3(4.5, 41.0, 4.5), Vector2.ZERO)
	var old_loaded := VoxelWorld.new()
	tf.equal(old_loaded.apply_save_data(old_payload), "", "4.1 generation version loads")
	tf.equal(old_loaded.generation_version, 2, "4.1 generation metadata selects its original algorithm")
	tf.check(_same_chunks(old_world.chunks, old_loaded.chunks), "4.1 terrain and player edits survive versioned regeneration")
	var missing_generation := old_payload.duplicate(true)
	missing_generation.erase("generation_version")
	var legacy_loaded := VoxelWorld.new()
	tf.equal(legacy_loaded.apply_save_data(missing_generation), "", "save without generation metadata loads")
	tf.equal(legacy_loaded.generation_version, 1, "legacy save selects the pre-outcrop generator")
	old_world.free()
	old_loaded.free()
	legacy_loaded.free()

	tf.begin_suite("Corrupt and incompatible saves")
	var corrupt_path := "user://test_world_corrupt.json"
	_cleanup([corrupt_path])
	var file := FileAccess.open(corrupt_path, FileAccess.WRITE)
	file.store_string("{ this is not json")
	file.close()
	var corrupt := SaveManager.load_file(corrupt_path)
	tf.check(not corrupt["ok"], "corrupt JSON is rejected")
	tf.check(String(corrupt["error"]) != "", "corrupt JSON reports an error")

	var world_b := VoxelWorld.new()
	world_b.generate(77, 2, 2)
	world_b.set_block(Vector3i(5, 40, 5), Blocks.STONE)
	var before := world_b.get_block(Vector3i(5, 40, 5))
	tf.check(world_b.apply_save_data({"format_version": 1}) != "", "incomplete payload rejected")
	tf.equal(world_b.get_block(Vector3i(5, 40, 5)), before, "rejected payload leaves the world untouched")

	var future := payload.duplicate(true)
	future["format_version"] = 999
	tf.check(SaveManager.validate_payload(future) != "", "newer format version rejected")

	var missing := SaveManager.load_file("user://definitely_missing_save.json")
	tf.check(not missing["ok"] and String(missing["error"]) != "", "missing save is handled gracefully")

	tf.begin_suite("Atomic save safety")
	var second_payload := world.to_save_data(Vector3(1.5, 41.0, 1.5), Vector2.ZERO)
	tf.equal(SaveManager.write_payload(second_payload, path), "", "second save written")
	tf.check(FileAccess.file_exists(path + ".bak"), "previous save kept as .bak")
	tf.check(SaveManager.load_file(path)["ok"], "save still readable after overwrite")

	world.free()
	world_b.free()
	_cleanup([path, path + ".bak", path + ".tmp", corrupt_path])

func _cleanup(paths: Array) -> void:
	for path: String in paths:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

func _same_chunks(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for pos: Vector2i in a:
		if not b.has(pos) or a[pos].blocks != b[pos].blocks:
			return false
	return true
