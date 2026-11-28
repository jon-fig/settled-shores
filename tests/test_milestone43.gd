extends RefCounted
## Milestone 4.3 regressions: deterministic generation, diagnostics, resource
## accessibility, pond/slope navigation, save-generation preservation and the
## edit-profiler/decoration-rebuild behavior introduced in this milestone.

const Diagnostics = preload("res://scripts/world/world_diagnostics.gd")

## SHA-256 of the concatenated chunk data for seed 4242, Small preset. These
## fixtures pin the block output of every supported generation version.
const FIXTURES := {
	1: "5314eacbfeb477c36a0ed2a3fab0c586379f7dc21371df417bfd3748ae40c314",
	2: "8c3d81038d4caeaa53072762bf78a34fe9b17e0ffe8e89711cafca91805af147",
	3: "33a398aacba4200c6e89b9c96143542c775701c9113c6935bfde41a6c242868f",
}

func run(tf: TestFramework) -> void:
	_generation_determinism(tf)
	_diagnostics(tf)
	_accessibility(tf)
	_navigation(tf)
	_save_versions(tf)
	_edit_profiling(tf)
	_runtime_rebuild_queue(tf)

func _generation_determinism(tf: TestFramework) -> void:
	tf.begin_suite("Milestone 4.3 deterministic generation")
	WorldGenerator.profile_enabled = true
	for version in [1, 2, 3]:
		var first := _data_world(4242, "small", version)
		var hash_a := _world_hash(first)
		var second := _data_world(4242, "small", version)
		tf.equal(_world_hash(second), hash_a, "version %d world is deterministic" % version)
		tf.equal(hash_a, FIXTURES[version], "version %d block hash matches the 4.3 fixture" % version)
		tf.check(int(WorldGenerator.last_profile.get("total_us", 0)) > 0, "version %d records generation phase timings" % version)
		first.free()
		second.free()

	var started := Time.get_ticks_usec()
	var timed := _data_world(2026, "small", 3)
	var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
	tf.check(elapsed_ms < 5000.0, "small data generation stays under a 5 s regression guard (%.0f ms)" % elapsed_ms)
	tf.check(int(WorldGenerator.last_profile.get("tree_count", 0)) > 0, "profile reports tree count")
	timed.free()
	WorldGenerator.profile_enabled = false

func _diagnostics(tf: TestFramework) -> void:
	tf.begin_suite("World diagnostics")
	var world := _data_world(1111, "small", 3)
	var before := _world_hash(world)
	var stats: Dictionary = Diagnostics.analyze(world, true)
	var total_columns := world.chunks_x * WorldConfig.CHUNK_SIZE * world.chunks_z * WorldConfig.CHUNK_SIZE
	tf.equal(int(stats["seed"]), 1111, "diagnostics reports the world seed")
	tf.equal(int(stats["generation_version"]), 3, "diagnostics reports the generation version")
	tf.equal(String(stats["preset"]), "small", "diagnostics reports the size preset")
	var elevation: Dictionary = stats["elevation"]
	tf.check(int(elevation["min"]) <= int(elevation["max"]), "elevation range is ordered")
	tf.check(float(elevation["average"]) >= float(elevation["min"]) and float(elevation["average"]) <= float(elevation["max"]), "average elevation is inside the range")
	var distributed := 0
	var distribution: Dictionary = elevation["distribution"]
	for count: Variant in distribution.values():
		distributed += int(count)
	tf.equal(distributed, total_columns, "elevation distribution covers every column")
	var surfaced := 0
	var materials: Dictionary = stats["surface_materials"]
	for count: Variant in materials.values():
		surfaced += int(count)
	tf.equal(surfaced, total_columns, "surface materials cover every column")
	var water: Dictionary = stats["water"]
	var body_total := 0
	for area: int in water["body_areas"]:
		body_total += area
	tf.equal(body_total, int(water["cells"]), "water body areas add up to the water cell count")
	tf.check(int(water["bodies"]) >= 1, "new terrain contains at least one water body")
	tf.check(float(water["nearest_to_spawn"]) > 0.0, "nearest water distance is reported")
	tf.check(int(stats["trees"]) > 0, "diagnostics counts trees")
	tf.check(int(stats["bushes"]) > 0 and int(stats["flowers"]) > 0, "diagnostics counts bushes and flowers")
	tf.check(int(stats["exposed_stone_columns"]) > 0, "diagnostics counts exposed stone")
	var walkable: Dictionary = stats["walkable"]
	tf.check(float(walkable["coverage"]) > 0.5 and float(walkable["coverage"]) <= 1.0, "walkable coverage is a plausible fraction")
	tf.check((stats["accessibility"] as Dictionary).has("spring"), "diagnostics reports resource accessibility")
	tf.equal(_world_hash(world), before, "diagnostics leaves chunk data untouched")
	var again: Dictionary = Diagnostics.analyze(world, true)
	tf.equal(String(again["sha256"]), String(stats["sha256"]), "diagnostics hash is stable across runs")
	tf.equal(String(stats["sha256"]), before, "diagnostic hash matches the authoritative chunk data")
	tf.check(Diagnostics.format_summary(stats).contains("near spawn:"), "summary text includes spawn resource access")
	world.free()

func _runtime_rebuild_queue(tf: TestFramework) -> void:
	tf.begin_suite("Bounded runtime terrain rebuilds")
	var world := VoxelWorld.new()
	world.generate(4242, 2, 1)
	world.defer_runtime_rebuilds = true
	var rebuilt: Array[Vector2i] = []
	world.chunk_rebuilt.connect(func(pos: Vector2i) -> void: rebuilt.append(pos))
	var cell := Vector3i(8, 40, 8)
	tf.check(world.set_block(cell, Blocks.STONE), "the first deferred edit updates authoritative voxels")
	tf.check(world.set_block(cell + Vector3i.UP, Blocks.STONE), "a second edit to the same chunk is accepted")
	tf.equal(world.pending_runtime_rebuilds(), 1, "repeated edits deduplicate one pending chunk")
	tf.equal(rebuilt.size(), 0, "deferred edits do not rebuild synchronously")
	world.step_runtime_rebuilds(0.0)
	tf.equal(world.pending_runtime_rebuilds(), 0, "one bounded step settles the queued chunk")
	tf.equal(rebuilt.count(Vector2i.ZERO), 1, "the coalesced chunk rebuilds once")
	tf.check(world.chunk_nodes[Vector2i.ZERO].collision_shape.shape != null, "the applied result updates collision with rendering")

	# A save records authoritative bytes even while derived geometry is pending.
	tf.check(world.set_block(Vector3i(15, 40, 8), Blocks.STONE), "a border edit queues affected chunks")
	tf.equal(world.pending_runtime_rebuilds(), 2, "a border edit queues both chunks without duplicates")
	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	var saved: PackedByteArray = Marshalls.base64_to_raw(payload.chunks["0,0"])
	tf.equal(int(saved[WorldConfig.chunk_index(Vector3i(15, 40, 8))]), Blocks.STONE, "saving pending work preserves authoritative terrain")
	world.finish_runtime_rebuilds()
	tf.equal(world.pending_runtime_rebuilds(), 0, "finishing drains all pending rebuilds")
	world.free()

func _accessibility(tf: TestFramework) -> void:
	tf.begin_suite("Milestone 4.3 resource accessibility")
	for seed_value in [1111, 7777]:
		var world := _data_world(seed_value, "small", 3)
		var stats: Dictionary = Diagnostics.analyze(world, true)
		var access: Dictionary = stats["accessibility"]
		for key: String in ["wood", "stone", "bush", "spring"]:
			var entry: Dictionary = access[key]
			tf.check(bool(entry["reachable"]), "seed %d: %s has a reachable standing cell" % [seed_value, key])
			tf.check(bool(entry["villager_path"]), "seed %d: bounded NPC A* reaches %s" % [seed_value, key])
			tf.check(float(entry["nearest_distance"]) < 45.0, "seed %d: nearest %s is inside the expected map area" % [seed_value, key])
		var bounded: Dictionary = stats["spawn_resources"]
		tf.check(bool((bounded["wood"] as Dictionary)["found"]), "seed %d: spawn-area wood target search succeeds" % seed_value)
		tf.check(bool((bounded["food"] as Dictionary)["found"]), "seed %d: spawn-area food target search succeeds" % seed_value)
		tf.check(int((stats["water"] as Dictionary)["bodies"]) >= 1, "seed %d: water bodies are generated" % seed_value)
		world.free()

func _navigation(tf: TestFramework) -> void:
	tf.begin_suite("Milestone 4.3 pond and slope navigation")
	var world := _data_world(1111, "small", 3)
	var stats: Dictionary = Diagnostics.analyze(world, true)
	var spawn := world.spawn_position
	var start := Vector3i(floori(spawn.x), floori(spawn.y), floori(spawn.z))
	var spring_entry: Dictionary = (stats["accessibility"] as Dictionary)["spring"]
	var spring_stand := Vector3i(
		int((spring_entry["stand"] as Array)[0]),
		int((spring_entry["stand"] as Array)[1]),
		int((spring_entry["stand"] as Array)[2])
	)
	var pond_path := VoxelNavigation.find_path(world, start, spring_stand)
	tf.check(bool(pond_path["ok"]), "NPC navigation reaches a pond bank from spawn")
	var all_walkable := true
	for cell: Vector3i in pond_path["path"]:
		if not world.is_walkable(cell):
			all_walkable = false
	tf.check(all_walkable, "every pond approach cell is standable")
	tf.check(world.get_block(spring_stand + Vector3i.DOWN) != Blocks.AIR, "the pond stand is supported")

	var stone_entry: Dictionary = (stats["accessibility"] as Dictionary)["stone"]
	var stone_stand := Vector3i(
		int((stone_entry["stand"] as Array)[0]),
		int((stone_entry["stand"] as Array)[1]),
		int((stone_entry["stand"] as Array)[2])
	)
	var slope_path := VoxelNavigation.find_path(world, start, stone_stand)
	tf.check(bool(slope_path["ok"]), "NPC navigation reaches exposed stone across terrain")
	tf.check(int(slope_path["nodes"]) <= VoxelNavigation.DEFAULT_MAX_NODES, "slope path stays inside the node bound")
	var changed_level := false
	for cell: Vector3i in slope_path["path"]:
		if cell.y != start.y:
			changed_level = true
	tf.check(changed_level, "the stone approach crosses a slope or step")
	var repeat := VoxelNavigation.find_path(world, start, stone_stand)
	tf.check((repeat["path"] as Array) == (slope_path["path"] as Array), "terrain paths remain deterministic")

	# A slightly more distant resource must also be reachable, not just the
	# nearest one used for the diagnostics summary.
	var distant := _find_distant_target(world, start, Blocks.STONE, 22.0, 45.0)
	if not distant.is_empty():
		var path := VoxelNavigation.find_path(world, start, distant["stand"], 3000)
		tf.check(bool(path["ok"]), "a more distant stone site is reachable (%.1f blocks)" % float(distant["distance"]))
	world.free()

func _save_versions(tf: TestFramework) -> void:
	tf.begin_suite("Milestone 4.3 generation-version save compatibility")
	for version in [1, 2, 3, 4, 5]:
		var world := _data_world(2026, "small", version, 2, 2)
		var edit := Vector3i(4, 40, 4)
		world.set_block(edit, Blocks.COBBLESTONE)
		var drop_cell := Vector3i(
			floori(world.spawn_position.x), int(world.spawn_position.y) + 1, floori(world.spawn_position.z)
		)
		world.spawn_drop(drop_cell, "dirt", 3)
		var before := _world_hash(world)
		var payload: Dictionary = world.to_save_data(Vector3(4.5, 41.0, 4.5), Vector2.ZERO)
		tf.equal(int(payload["generation_version"]), version, "version %d save records its generation" % version)
		tf.equal(int(payload["format_version"]), WorldConfig.SAVE_VERSION, "version %d keeps the current save format" % version)
		var loaded := VoxelWorld.new()
		tf.equal(loaded.apply_save_data(payload), "", "version %d save loads" % version)
		tf.equal(loaded.generation_version, version, "version %d generation is preserved" % version)
		tf.equal(_world_hash(loaded), before, "version %d terrain and edits round-trip byte-for-byte" % version)
		tf.equal(loaded.get_block(edit), Blocks.COBBLESTONE, "version %d edited chunk persists" % version)
		tf.check(loaded.drops.has(drop_cell), "version %d physical pickup persists" % version)
		if loaded.drops.has(drop_cell):
			tf.equal(int(loaded.drops[drop_cell].get_meta("count")), 3, "version %d pickup quantity persists" % version)
		tf.check(loaded.spawn_position.distance_to(world.spawn_position) < 0.01, "version %d spawn position is restored" % version)
		loaded.free()

		var invalid: Dictionary = payload.duplicate(true)
		invalid["generation_version"] = 99
		tf.check(SaveManager.validate_payload(invalid) != "", "version 99 metadata is rejected")
		var untouched := _data_world(2026, "small", version, 2, 2)
		var untouched_hash := _world_hash(untouched)
		tf.check(untouched.apply_save_data(invalid) != "", "invalid generation metadata fails safely")
		tf.equal(_world_hash(untouched), untouched_hash, "failed load leaves the world unchanged")
		untouched.free()
		world.free()

func _edit_profiling(tf: TestFramework) -> void:
	tf.begin_suite("Milestone 4.3 edit profiling and rebuild selectivity")
	var world := VoxelWorld.new()
	world.generate(4242, 2, 2)
	var interior := Vector3i(8, 40, 8)
	tf.check(world.set_block(interior, Blocks.STONE), "interior benchmark edit applies")
	var stats: Dictionary = world.edit_profiler.get_stats()
	tf.check(float(stats["mesh_build_ms"]) > 0.0, "profiler separates mesh build time")
	tf.check(float(stats["mesh_assign_ms"]) >= 0.0, "profiler reports mesh assignment time")
	tf.check(float(stats["collision_ms"]) > 0.0, "profiler reports collision time")
	tf.check(float(stats["last_ms"]) >= float(stats["last_mesh_build_ms"]) + float(stats["last_collision_ms"]), "total edit latency includes build and collision")

	world.edit_profiler.clear()
	tf.check(world.set_block(Vector3i(15, 40, 8), Blocks.STONE), "chunk-border edit applies")
	stats = world.edit_profiler.get_stats()
	tf.equal(int(stats["last_chunks"]), 2, "a border edit rebuilds both affected chunks")
	tf.check(float(stats["collision_ms"]) > 0.0, "border edit rebuilds collision")

	var spawn_cell := Vector3i(
		floori(world.spawn_position.x), int(world.spawn_position.y), floori(world.spawn_position.z)
	)
	var bush_cell := spawn_cell
	var geometry_before := ChunkMesher.build_chunk_geometry(world.chunks, Vector2i.ZERO)
	var shape_before = world.chunk_nodes[Vector2i.ZERO].collision_shape.shape
	world.edit_profiler.clear()
	tf.check(world.set_block(bush_cell, Blocks.BUSH), "decoration placement applies")
	stats = world.edit_profiler.get_stats()
	tf.equal(int(stats["last_chunks"]), 0, "placing a decoration does not rebuild the cube mesh")
	tf.equal(float(stats["last_mesh_build_ms"]), 0.0, "decoration edit records no mesh build")
	tf.check(float(stats["last_vegetation_ms"]) > 0.0, "decoration edit records vegetation rebuild time")
	tf.check(world.chunk_nodes[Vector2i.ZERO].collision_shape.shape == shape_before, "decoration edit leaves collision untouched")
	var geometry_after := ChunkMesher.build_chunk_geometry(world.chunks, Vector2i.ZERO)
	tf.equal(int(geometry_after["face_count"]), int(geometry_before["face_count"]), "decoration placement produces identical cube faces")

	world.edit_profiler.clear()
	tf.check(world.set_block(bush_cell, Blocks.AIR), "decoration removal applies")
	stats = world.edit_profiler.get_stats()
	tf.equal(int(stats["last_chunks"]), 0, "removing a decoration does not rebuild the cube mesh")
	tf.equal(float(stats["last_mesh_build_ms"]), 0.0, "decoration removal records no mesh build")

	var drop_cell := spawn_cell + Vector3i(1, 0, 0)
	world.spawn_drop(drop_cell, "dirt", 5)
	var drop_node: Node3D = world.drops.get(drop_cell)
	if drop_node != null:
		drop_node.scale = Vector3.ONE
	world.edit_profiler.clear()
	var bag := Inventory.new(Inventory.PLAYER_CAPACITY)
	world.collect_near(Vector3(drop_cell) + Vector3(0.5, 0.0, 0.5), bag)
	stats = world.edit_profiler.get_stats()
	tf.equal(bag.count("dirt"), 5, "pickup collects the dropped stack")
	tf.check(int(stats["pickup_count"]) >= 1, "profiler records pickup transactions")
	tf.equal(int(stats["last_pickup_units"]), 5, "pickup profile records collected units")
	tf.check(float(stats["pickup_last_ms"]) < 5.0, "a small pickup stays well below an edit spike")
	world.free()

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

## Data-only world: owns chunks and spawn metadata, but no ChunkNodes/meshes.
func _data_world(seed_value: int, preset: String, version: int, override_x := 0, override_z := 0) -> VoxelWorld:
	var world := VoxelWorld.new()
	var dims := Vector2i(override_x, override_z) if override_x > 0 else WorldConfig.preset_chunks(preset)
	world.world_seed = seed_value
	world.chunks_x = dims.x
	world.chunks_z = dims.y
	world.generation_version = version
	for x in range(dims.x):
		for z in range(dims.y):
			var pos := Vector2i(x, z)
			world.chunks[pos] = Chunk.new(pos)
	world.spawn_position = WorldGenerator.generate(world.chunks, seed_value, dims.x, dims.y, version)
	return world

func _world_hash(world: VoxelWorld) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for z in range(world.chunks_z):
		for x in range(world.chunks_x):
			var chunk: Chunk = world.chunks.get(Vector2i(x, z))
			if chunk != null:
				ctx.update(chunk.blocks)
	return ctx.finish().hex_encode()

func _surface_y(world: VoxelWorld, x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		var block := world.get_block(Vector3i(x, y, z))
		if block != Blocks.AIR and not Blocks.is_decoration(block):
			return y
	return -1

## Finds a resource stand whose horizontal distance from spawn is in a range.
func _find_distant_target(world: VoxelWorld, start: Vector3i, block_id: int, min_distance: float, max_distance: float) -> Dictionary:
	var best := {}
	for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
		for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
			var distance := Vector2(float(x) + 0.5 - (start.x + 0.5), float(z) + 0.5 - (start.z + 0.5)).length()
			if distance < min_distance or distance > max_distance:
				continue
			var surface := _surface_y(world, x, z)
			if surface < 0 or world.get_block(Vector3i(x, surface, z)) != block_id:
				continue
			for dir: Vector2i in VoxelNavigation.DIRS_4:
				for dy: int in [0, 1, -1, 2]:
					var stand := Vector3i(x, surface, z) - Vector3i(dir.x, 0, dir.y) + Vector3i(0, -dy, 0)
					if not world.is_walkable(stand):
						continue
					var eye := VoxelNavigation.center_of(stand) + Vector3.UP * 1.35
					if not HarvestAction.can_reach(world, eye, Vector3i(x, surface, z)):
						continue
					best = {"stand": stand, "distance": distance}
			if not best.is_empty():
				return best
	return best
