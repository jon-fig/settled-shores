extends RefCounted
## Phase 2 water regression coverage: basin settling, hydration, buckets,
## swimming-aware navigation, boats, shorelines and save compatibility.

const SEEDS := [4242, 99, 2026, 777]

func run(tf: TestFramework) -> void:
	_generation(tf)
	_hydration(tf)
	_buckets(tf)
	_navigation(tf)
	_boats(tf)
	_rendering(tf)
	_persistence(tf)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _world(chunks_x := 1, chunks_z := 1, seed_value := 0, version := 6) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.world_seed = seed_value
	world.generation_version = version
	world.chunks_x = chunks_x
	world.chunks_z = chunks_z
	for x in range(chunks_x):
		for z in range(chunks_z):
			world.chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	return world

func _seed_world(seed_value: int, chunks_x: int, chunks_z: int, version := 6) -> VoxelWorld:
	var world := _world(chunks_x, chunks_z, seed_value, version)
	world.spawn_position = WorldGenerator.generate(world.chunks, seed_value, chunks_x, chunks_z, version)
	world.biome_environment = WorldGenerator.last_environment.duplicate(true)
	return world

func _put(world: VoxelWorld, cell: Vector3i, id: int) -> void:
	if not world.is_inside(cell):
		return
	var chunk: Chunk = world.chunks.get(WorldConfig.world_to_chunk(cell))
	if chunk != null:
		chunk.set_block(WorldConfig.local_from_world(cell), id)

func _floor(world: VoxelWorld, y: int, block := Blocks.STONE) -> void:
	for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
		for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
			_put(world, Vector3i(x, y, z), block)

func _water_on_floor(world: VoxelWorld, floor_y: int) -> void:
	for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
		for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
			_put(world, Vector3i(x, floor_y + 1, z), Blocks.SPRING)

func _contains(values: Array, wanted: Variant) -> bool:
	for value: Variant in values:
		if value == wanted:
			return true
	return false

func _top(world: VoxelWorld, x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		if world.get_block(Vector3i(x, y, z)) != Blocks.AIR:
			return y
	return -1

func _water_cells(world: VoxelWorld) -> Dictionary:
	var cells := {}
	for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
		for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
			for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
				var id := world.get_block(Vector3i(x, y, z))
				if Blocks.is_water(id):
					cells[Vector3i(x, y, z)] = id
					break
	return cells

## Counts water surface columns whose horizontal neighbour surface is below
## the water cell base. This is the reported abrupt-vertical-boundary defect.
func _exposed_boundaries(world: VoxelWorld) -> int:
	var water := _water_cells(world)
	var count := 0
	for cell: Vector3i in water:
		for dir: Vector2i in VoxelNavigation.DIRS_4:
			var side := cell + Vector3i(dir.x, 0, dir.y)
			if water.has(side) or not world.is_inside(side):
				continue
			var top := _top(world, side.x, side.z)
			if top >= 0 and top < cell.y:
				count += 1
	return count

func _biome_id(world: VoxelWorld, x: int, z: int) -> String:
	var biomes: PackedByteArray = world.biome_environment.get("biomes", PackedByteArray())
	var index := z * world.chunks_x * WorldConfig.CHUNK_SIZE + x
	if index < 0 or index >= biomes.size():
		return ""
	return String(BiomeClimate.DEFINITIONS[int(biomes[index])].id)

func _chunk_hash(world: VoxelWorld) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for chunk_z in range(world.chunks_z):
		for chunk_x in range(world.chunks_x):
			ctx.update(world.chunks[Vector2i(chunk_x, chunk_z)].blocks)
	return ctx.finish().hex_encode()

# ---------------------------------------------------------------------------
# Generation
# ---------------------------------------------------------------------------

func _generation(tf: TestFramework) -> void:
	tf.begin_suite("Water generation corrections")
	var world := _seed_world(4242, 4, 4, 6)
	tf.check(_water_cells(world).size() > 0, "version 6 generates water")
	tf.equal(_exposed_boundaries(world), 0, "no generated water column stands above lower open terrain")
	var legacy := _seed_world(4242, 4, 4, 5)
	tf.check(_exposed_boundaries(legacy) > 0, "version 5 still reproduces the reported exposed boundaries")
	tf.not_equal(_chunk_hash(world), _chunk_hash(legacy), "the generation correction is versioned, not an in-place rewrite")
	var repeat := _seed_world(4242, 4, 4, 6)
	tf.equal(_chunk_hash(world), _chunk_hash(repeat), "version 6 generation is deterministic")
	repeat.free()
	tf.equal(world.water.pending.size(), 0, "generated lakes start with no queued simulation")

	var spawn := Vector3i(floori(world.spawn_position.x), int(world.spawn_position.y), floori(world.spawn_position.z))
	tf.check(world.get_block(spawn) == Blocks.AIR and world.get_block(spawn + Vector3i.DOWN) == Blocks.GRASS, "protected spawn terrain is unchanged")
	var water_near_spawn := 0
	for cell: Vector3i in _water_cells(world):
		if Vector2(cell.x - world.spawn_position.x, cell.z - world.spawn_position.z).length() <= WorldGenerator.SPAWN_CLEAR_RADIUS:
			water_near_spawn += 1
	tf.equal(water_near_spawn, 0, "settling never floods the protected spawn clearing")

	var sand_seeds := 0
	var wetland_sand := 0
	var snow_sand := 0
	for seed_value in SEEDS:
		var seeded := _seed_world(seed_value, 4, 4, 6)
		var cells := _water_cells(seeded)
		tf.check(cells.size() > 0, "seed %d generates water" % seed_value)
		tf.equal(_exposed_boundaries(seeded), 0, "seed %d has supported lake edges" % seed_value)
		for cell: Vector3i in cells:
			for dir: Vector2i in VoxelNavigation.DIRS_4:
				var side := cell + Vector3i(dir.x, 0, dir.y)
				if cells.has(side) or not seeded.is_inside(side):
					continue
				var top := _top(seeded, side.x, side.z)
				if top < 0:
					continue
				var surface := seeded.get_block(Vector3i(side.x, top, side.z))
				if surface == Blocks.SAND:
					sand_seeds += 1
					if _biome_id(seeded, side.x, side.z) == "wetlands":
						wetland_sand += 1
					if _biome_id(seeded, side.x, side.z) == "snowy_highlands":
						snow_sand += 1
		seeded.free()
	tf.check(sand_seeds > 0, "plains and temperate shores receive sandy banks")
	tf.equal(wetland_sand, 0, "wetlands keep muddy banks")
	tf.equal(snow_sand, 0, "snowy highlands keep snow and gravel banks")

	# Generation versions 1-5 stay selectable and deterministic.
	var old_a := _seed_world(2026, 2, 2, 5)
	var old_b := _seed_world(2026, 2, 2, 5)
	tf.equal(_chunk_hash(old_a), _chunk_hash(old_b), "version 5 generation remains deterministic")
	tf.equal(old_a.generation_version, 5, "old generation versions remain selectable")
	old_a.free()
	old_b.free()
	world.free()

# ---------------------------------------------------------------------------
# Hydration
# ---------------------------------------------------------------------------

func _hydration(tf: TestFramework) -> void:
	tf.begin_suite("Hydration from source and flowing water")
	var world := _world()
	_floor(world, 5)
	tf.equal(Blocks.is_passable(Blocks.SPRING), false, "water remains non-passable for NPC standing cells")
	var eye := Vector3(10.5, 6.5, 8.5)
	var cell := Vector3i(8, 6, 8)
	var ids: Array[int] = [Blocks.SPRING]
	for level in range(1, 9):
		ids.append(Blocks.flowing_water_id(level))
	for id: int in ids:
		_put(world, cell, id)
		var bag := Inventory.new()
		bag.add("empty_flask")
		var error := HarvestAction.refill(world, bag, eye)
		var label := "source" if id == Blocks.SPRING else "flowing level %d" % Blocks.water_level(id)
		tf.equal(error, "", "flask refills from %s" % label)
		tf.equal(bag.count("water"), 1, "%s fills one flask" % label)
		tf.equal(world.get_block(cell), id, "refilling from %s does not remove the cell" % label)
		_put(world, cell, Blocks.AIR)
	tf.equal(HarvestAction.refill(world, Inventory.new(), eye), "Stand beside reachable water to refill.", "empty-handed refill reports the shared message")
	world.free()

# ---------------------------------------------------------------------------
# Buckets
# ---------------------------------------------------------------------------

func _buckets(tf: TestFramework) -> void:
	tf.begin_suite("Buckets")
	var world := _world()
	_floor(world, 5)
	var eye := Vector3(10.5, 6.5, 8.5)
	var source := Vector3i(8, 6, 8)
	_put(world, source, Blocks.SPRING)
	tf.check(WaterActions.find_source(world, eye) == source, "bucket filling can target the nearest reachable source")

	var crafter := Inventory.new()
	crafter.add("plank", 8)
	tf.equal(Recipes.craft(crafter, "bucket_empty"), "", "an empty bucket is craftable")
	tf.equal(crafter.count("bucket_empty"), 1, "the bucket recipe yields one bucket")
	tf.equal(crafter.count("plank"), 5, "the bucket recipe consumes three planks")
	tf.equal(Recipes.craft(crafter, "boat"), "", "a boat is craftable")
	tf.equal(crafter.count("boat"), 1, "the boat recipe yields one boat")
	tf.equal(crafter.count("plank"), 0, "the boat recipe consumes five planks")
	tf.equal(int(Items.DEFINITIONS["bucket_water"].stack), 1, "water buckets are non-stackable")
	var artwork := preload("res://scripts/player/tool_model.gd")
	tf.check(artwork.icon("bucket_empty") != null and artwork.icon("bucket_water") != null and artwork.icon("boat") != null, "bucket and boat artwork is available")

	var bag := Inventory.new()
	bag.add("bucket_empty")
	tf.equal(WaterActions.fill_bucket(world, bag, eye, source), "", "a full source fills an empty bucket")
	tf.equal(bag.count("bucket_empty"), 0, "filling consumes the empty bucket")
	tf.equal(bag.count("bucket_water"), 1, "filling produces a water bucket")
	tf.equal(world.get_block(source), Blocks.AIR, "filling removes the targeted source cell")
	tf.check(world.water.pending.size() > 0, "the simulation update is queued for the next tick")

	var invalid := Inventory.new()
	invalid.add("bucket_empty")
	_put(world, source, Blocks.flowing_water_id(4))
	tf.not_equal(WaterActions.fill_bucket(world, invalid, eye, source), "", "flowing water cannot fill a bucket")
	tf.equal(invalid.count("bucket_empty"), 1, "a rejected fill keeps the empty bucket")
	tf.equal(world.get_block(source), Blocks.flowing_water_id(4), "a rejected fill keeps the flowing cell")

	var far := Inventory.new()
	far.add("bucket_empty")
	tf.not_equal(WaterActions.fill_bucket(world, far, eye, Vector3i(1, 6, 1)), "", "an out-of-range source is rejected")
	tf.equal(far.count("bucket_empty"), 1, "an out-of-range fill keeps the empty bucket")

	var placement := Vector3i(10, 6, 9)
	tf.equal(WaterActions.place_bucket(world, bag, eye, placement), "", "a water bucket pours into a clear cell")
	tf.equal(world.get_block(placement), Blocks.SPRING, "pouring creates a stationary source")
	tf.equal(bag.count("bucket_water"), 0, "pouring consumes the filled bucket")
	tf.equal(bag.count("bucket_empty"), 1, "pouring returns an empty bucket")
	world.water.tick()
	tf.check(world.get_block(placement) == Blocks.SPRING, "placed water remains a source after settling")

	var solid := Inventory.new()
	solid.add("bucket_water")
	tf.not_equal(WaterActions.place_bucket(world, solid, eye, Vector3i(11, 5, 8)), "", "water cannot be poured into solid terrain")
	tf.equal(solid.count("bucket_water"), 1, "a rejected pour keeps the filled bucket")
	tf.not_equal(WaterActions.place_bucket(world, solid, eye, placement), "", "pouring onto an existing source makes no change")
	tf.equal(solid.count("bucket_water"), 1, "a no-op pour keeps the filled bucket")
	tf.equal(world.get_block(placement), Blocks.SPRING, "a no-op pour does not duplicate water")

	tf.equal(WorldGenerator.GENERATION_VERSION >= 6, true, "buckets ship with the settled-water generator")
	world.free()

# ---------------------------------------------------------------------------
# Navigation
# ---------------------------------------------------------------------------

func _navigation(tf: TestFramework) -> void:
	tf.begin_suite("NPC swimming and water-aware navigation")
	var world := _world()
	_floor(world, 4)
	_floor(world, 5)
	# A small pond in the middle of an otherwise walkable strip.
	for x in [7, 8, 9]:
		for z in [7, 8, 9]:
			_put(world, Vector3i(x, 5, z), Blocks.SPRING)
	var start := Vector3i(2, 6, 8)
	var goal := Vector3i(13, 6, 8)
	var land_path := VoxelNavigation.find_path(world, start, goal)
	tf.check(bool(land_path["ok"]), "a dry detour around a small pond is found")
	var crossed := false
	for cell: Vector3i in land_path["path"]:
		if VoxelNavigation.is_water_node(world, cell):
			crossed = true
	tf.check(not crossed, "villagers prefer land when a short detour exists")
	tf.check(float(land_path["cost"]) <= 15.5, "the land detour is not excessive (cost %.1f)" % float(land_path["cost"]))

	# A full-width channel has no land route, so swimming is required.
	for z in range(WorldConfig.CHUNK_SIZE):
		for x in [7, 8]:
			_put(world, Vector3i(x, 5, z), Blocks.SPRING)
	var swim_path := VoxelNavigation.find_path(world, start, goal)
	tf.check(bool(swim_path["ok"]), "a lake crossing is reachable by swimming")
	var water_steps := 0
	for cell: Vector3i in swim_path["path"]:
		if VoxelNavigation.is_water_node(world, cell):
			water_steps += 1
	tf.check(water_steps >= 2, "the swimming route contains water nodes")
	tf.check(float(swim_path["cost"]) > float(land_path["cost"]), "swimming is costed above walking")
	tf.equal(VoxelNavigation.water_depth(world, Vector3i(7, 6, 3)), 1, "shallow water depth is reported")
	tf.check(is_equal_approx(VoxelNavigation.water_cost(world, Vector3i(7, 6, 3)), VoxelNavigation.WADE_COST), "one-deep water is waded")
	for y in [3, 4]:
		_put(world, Vector3i(7, y, 3), Blocks.SPRING)
	tf.equal(VoxelNavigation.water_depth(world, Vector3i(7, 6, 3)), 3, "deep water depth is reported")
	tf.check(is_equal_approx(VoxelNavigation.water_cost(world, Vector3i(7, 6, 3)), VoxelNavigation.SWIM_COST), "three-deep water is swum")
	tf.check(VoxelNavigation.is_water_node(world, Vector3i(7, 6, 8)), "the water surface is a navigation node")

	# Hydration across the channel: the far bank stand remains reachable.
	_put(world, Vector3i(13, 5, 8), Blocks.flowing_water_id(8))
	var bank := Vector3i(12, 6, 8)
	var bank_path := VoxelNavigation.find_path(world, start, bank)
	tf.check(bool(bank_path["ok"]), "a villager can cross water to reach a hydration bank")
	var bag := Inventory.new()
	bag.add("empty_flask")
	tf.equal(HarvestAction.refill(world, bag, VoxelNavigation.center_of(bank) + Vector3.UP * 1.35), "", "flowing water across the lake supports refilling")
	tf.equal(bag.count("water"), 1, "cross-water hydration fills the flask")

	# Blocked destinations fail within the bounded search.
	for x in [10]:
		for z in range(WorldConfig.CHUNK_SIZE):
			for y in range(6, 9):
				_put(world, Vector3i(x, y, z), Blocks.STONE)
	var blocked := VoxelNavigation.find_path(world, start, goal, 400)
	tf.check(not bool(blocked["ok"]), "a walled destination fails within the node budget")
	tf.check(int(blocked["nodes"]) <= 400, "the failed search respects its node budget")
	tf.check(VoxelNavigation.find_path(world, start, Vector3i(100, 6, 8)).ok == false, "an out-of-world destination is rejected")
	tf.check(VoxelNavigation.is_traversable(world, Vector3i(7, 6, 8)) and not world.is_walkable(Vector3i(7, 6, 8)), "swimmable cells are traversable but not walkable")
	world.free()

# ---------------------------------------------------------------------------
# Boats
# ---------------------------------------------------------------------------

func _boats(tf: TestFramework) -> void:
	tf.begin_suite("Boats")
	var world := _world()
	_floor(world, 5)
	_water_on_floor(world, 5)
	var cell := Vector3i(8, 7, 8)
	var check := Boat.can_place_at(world, cell)
	tf.check(bool(check["ok"]), "a boat can be placed on a supported lake")
	tf.check(not bool(Boat.can_place_at(world, Vector3i(8, 9, 8))["ok"]), "a boat cannot be placed in mid-air")
	var solid := Vector3i(8, 7, 8)
	_put(world, solid, Blocks.STONE)
	tf.check(not bool(Boat.can_place_at(world, solid)["ok"]), "a boat cannot be placed inside terrain")
	_put(world, solid, Blocks.AIR)

	var bag := Inventory.new()
	bag.add("boat")
	tf.equal(bag.exchange_with_edit({"boat": 1}, {}, world.place_boat.bind(cell, 0.0)), "", "a boat item places a boat")
	tf.equal(bag.count("boat"), 0, "a successful placement consumes the boat item")
	tf.equal(world.boats.size(), 1, "one boat entity exists")
	var boat: Boat = world.boats[0]
	tf.check(boat != null and is_instance_valid(boat), "the boat entity is live")
	tf.check(absf(boat.position.y - (6.0 + 1.0 - Boat.DRAFT)) < 0.01, "the boat floats at the water surface")
	tf.check(boat.can_board(), "an unoccupied boat can be boarded")
	var blocker := Node3D.new()
	boat.occupied_by = blocker
	tf.check(not boat.can_board(), "an occupied boat cannot be boarded twice")
	tf.check(not world.remove_boat(boat), "an occupied boat cannot be recovered")
	boat.occupied_by = null
	blocker.free()

	var denied := Inventory.new()
	denied.add("boat")
	tf.not_equal(denied.exchange_with_edit({"boat": 1}, {}, world.place_boat.bind(cell, 0.0)), "", "a second boat in the same cell is rejected")
	tf.equal(denied.count("boat"), 1, "a rejected placement keeps the boat item")
	tf.equal(world.boats.size(), 1, "a rejected placement creates no duplicate boat")

	# Movement, steering, surface tracking and terrain collision.
	var start_position := boat.position
	for _i in range(60):
		boat.drive(1.0 / 60.0, 1.0, 0.0)
	tf.check(boat.speed > 3.0, "the boat accelerates under throttle")
	tf.check(boat.position.distance_to(start_position) > 1.0, "the boat travels across water")
	tf.check(absf(boat.position.y - (7.0 - Boat.DRAFT)) < 0.01, "buoyancy keeps the boat on the surface")
	var before_turn := boat.heading
	for _i in range(30):
		boat.drive(1.0 / 60.0, 1.0, 1.0)
	tf.check(absf(wrapf(boat.heading - before_turn, -PI, PI)) > 0.1, "steering changes the heading")
	tf.check(boat.MAX_SPEED > Player.WALK_SPEED * 0.6, "boat speed is above ordinary swimming")

	var blocked_boat := world.spawn_boat_at(Vector3(8.5, 6.84, 8.5), 0.0)
	tf.check(blocked_boat != null, "a diagnostic boat can be spawned")
	_put(world, Vector3i(8, 7, 6), Blocks.STONE)
	for _i in range(90):
		blocked_boat.drive(1.0 / 60.0, 1.0, 0.0)
	tf.check(blocked_boat.position.z > 6.9, "the hull stops before solid terrain")
	tf.equal(blocked_boat.speed, 0.0, "a terrain collision stops the boat")

	# A bank beside the boat supports stepping out onto land.
	for x in [6, 7, 9, 10]:
		_put(world, Vector3i(x, 6, 8), Blocks.PLANKS)
	var shore := Boat.find_dismount(world, Vector3(8.5, 6.84, 8.5), 0.0)
	tf.check(bool(shore["ok"]) and not bool(shore["water"]), "dismounting prefers a safe land position")

	var dry := world.spawn_boat_at(Vector3(8.5, 6.84, 10.5), 0.0)
	for x in range(16):
		for z in range(11):
			_put(world, Vector3i(x, 6, z), Blocks.AIR)
	for _i in range(30):
		dry.drive(1.0 / 60.0, 1.0, 0.0)
	tf.equal(dry.speed, 0.0, "a boat does not keep water speed over removed water")

	# Recovery returns the boat as a ground item without duplication.
	var boats_before_recovery := world.boats.size()
	tf.check(world.remove_boat(dry), "a stranded unoccupied boat is recoverable")
	tf.equal(world.boats.size(), boats_before_recovery - 1, "the recovered boat leaves the entity list")
	var recovered := false
	for drop: Node in world.drops.values():
		if drop.get_meta("item") == "boat":
			recovered = true
	tf.check(recovered, "recovering a boat leaves a boat ground item")

	# Dismount also falls back to open water when every bank is blocked.
	var lake := _world()
	_floor(lake, 5)
	_water_on_floor(lake, 5)
	for x in range(16):
		for z in range(16):
			_put(lake, Vector3i(x, 6, z), Blocks.SPRING)
	_put(lake, Vector3i(8, 6, 8), Blocks.AIR)
	var water_exit := Boat.find_dismount(lake, Vector3(8.5, 6.84, 8.5), 0.0)
	tf.check(bool(water_exit["ok"]) and bool(water_exit["water"]), "the player can dismount into open water")
	lake.free()
	world.free()

# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------

func _rendering(tf: TestFramework) -> void:
	tf.begin_suite("Water meshing boundaries")
	var chunks := {}
	for x in range(2):
		chunks[Vector2i(x, 0)] = Chunk.new(Vector2i(x, 0))
	chunks[Vector2i(0, 0)].set_block(Vector3i(15, 2, 8), Blocks.SPRING)
	chunks[Vector2i(1, 0)].set_block(Vector3i(0, 2, 8), Blocks.SPRING)
	var left := WaterMesh.build(chunks, Vector2i(0, 0))
	var right := WaterMesh.build(chunks, Vector2i(1, 0))
	tf.check(left != null and right != null, "both chunk water meshes are built")
	var left_vertices: PackedVector3Array = left.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var right_vertices: PackedVector3Array = right.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	tf.equal(left_vertices.size() / 3, 10, "the shared face is omitted on the left chunk")
	tf.equal(right_vertices.size() / 3, 10, "the shared face is omitted on the right chunk")
	var lowest := INF
	for vertex: Vector3 in left_vertices:
		lowest = minf(lowest, vertex.y)
	tf.check(lowest >= 2.0, "water faces never extend below their cell")
	var world := _world()
	_floor(world, 5)
	_water_on_floor(world, 5)
	tf.check(world.contains_water(Vector3(8.5, 6.9, 8.5)), "a point just below the surface is submerged")
	tf.check(not world.contains_water(Vector3(8.5, 7.01, 8.5)), "a point above the surface stays dry")
	tf.check(world.water_surface(Vector3(8.5, 6.5, 8.5)) == 7.0, "water surface queries use the actual level")
	world.free()

# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

func _persistence(tf: TestFramework) -> void:
	tf.begin_suite("Boat and bucket persistence")
	var world := _world()
	_floor(world, 5)
	_water_on_floor(world, 5)
	var boat := world.spawn_boat_at(Vector3(8.5, 6.84, 8.5), 1.1)
	tf.check(boat != null, "a boat exists before saving")
	var payload := world.to_save_data(Vector3(8.5, 7.0, 8.5), Vector2(0.2, 0.1))
	tf.equal(payload.boats.size(), 1, "the save payload records the boat")
	payload.player.aboard_boat = boat.boat_id
	tf.equal(SaveManager.validate_payload(payload), "", "a save while aboard a boat validates")
	var invalid := payload.duplicate(true)
	invalid.player.aboard_boat = "boat_999"
	tf.not_equal(SaveManager.validate_payload(invalid), "", "an unknown boat attachment is rejected")

	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(payload), "", "a save with a boat loads")
	tf.equal(loaded.boats.size(), 1, "loading restores exactly one boat")
	if not loaded.boats.is_empty():
		var restored: Boat = loaded.boats[0]
		tf.equal(restored.boat_id, boat.boat_id, "the boat identity is preserved")
		tf.check(is_equal_approx(restored.heading, boat.heading), "the boat heading is preserved")
		tf.check(restored.position.distance_to(boat.position) < 0.01, "the boat position is preserved")
		tf.check(restored.can_board(), "the restored boat is unoccupied")
	loaded.free()

	var legacy := payload.duplicate(true)
	legacy.erase("boats")
	legacy.player.erase("aboard_boat")
	var old_loaded := VoxelWorld.new()
	tf.equal(old_loaded.apply_save_data(legacy), "", "a boat-less older save still loads")
	tf.equal(old_loaded.boats.size(), 0, "older saves need no boat data")
	old_loaded.free()

	var state := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	state.inventory.add("bucket_empty")
	state.inventory.add("bucket_water")
	state.inventory.add("boat")
	var state_data := state.save_data()
	var restored_state := SurvivalState.new(Inventory.PLAYER_CAPACITY)
	tf.equal(restored_state.restore(state_data), "", "bucket and boat inventory states restore")
	tf.equal(restored_state.inventory.count("bucket_empty"), 1, "the empty bucket survives a save round trip")
	tf.equal(restored_state.inventory.count("bucket_water"), 1, "the water bucket survives a save round trip")
	tf.equal(restored_state.inventory.count("boat"), 1, "the boat item survives a save round trip")
	tf.equal(int(Items.DEFINITIONS["bucket_empty"].stack), 1, "both bucket states remain non-stackable")
	world.free()
