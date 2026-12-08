extends RefCounted
## Phase 3 regression coverage: water propagation after excavation, natural lake
## basins, the performance profiler, boat hull geometry/buoyancy and the NPC
## swimming state. Tree-dependent geometry and swimming checks are invoked from
## smoke_test.gd after the root SceneTree is active.

const SEEDS := [4242, 99, 2026, 777]

func run(tf: TestFramework) -> void:
	_cactus_support_navigation(tf)
	_water_propagation(tf)
	_lake_generation(tf)
	_profiler(tf)
	_boat_flotation(tf)
	_persistence_fields(tf)

func _cactus_support_navigation(tf: TestFramework) -> void:
	tf.begin_suite("NPC navigation around cactus")
	var world := _world()
	_floor(world, 5)
	_put(world, Vector3i(5, 6, 7), Blocks.NATURAL_CACTUS)
	var cactus_top := Vector3i(5, 7, 7)
	tf.check(
		not world.is_walkable(cactus_top),
		"a cactus marker cannot support an NPC standing cell"
	)
	var route := VoxelNavigation.find_path(world, Vector3i(4, 6, 7), Vector3i(6, 6, 7))
	tf.check(bool(route["ok"]), "an NPC can route around a cactus")
	var path: Array[Vector3i] = route["path"]
	tf.check(not path.has(cactus_top), "the route never sends an NPC onto a cactus")
	var recovery := VoxelNavigation.find_path(world, cactus_top, Vector3i(6, 6, 7))
	tf.check(bool(recovery["ok"]), "a villager already on a cactus can replan to nearby ground")
	tf.check(
		recovery["start"] != cactus_top,
		"replanning snaps a cactus-perched villager to valid nearby ground"
	)
	world.free()

func run_live_tree_checks(tf: TestFramework) -> void:
	_boat_geometry(tf)
	_swimming_state(tf)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _world(cx := 1, cz := 1, seed_value := 0, version := WorldGenerator.GENERATION_VERSION) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.world_seed = seed_value
	world.generation_version = version
	world.chunks_x = cx
	world.chunks_z = cz
	for x in range(cx):
		for z in range(cz):
			world.chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	return world

func _put(world: VoxelWorld, cell: Vector3i, id: int) -> void:
	if world.is_inside(cell):
		world.set_block(cell, id)

func _floor(world: VoxelWorld, y: int, block := Blocks.STONE) -> void:
	for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
		for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
			_put(world, Vector3i(x, y, z), block)

func _settle(world: VoxelWorld, limit := 2000) -> int:
	var ticks := 0
	while world.water.pending.size() > 0 and ticks < limit:
		world.water.tick()
		ticks += 1
	return ticks

## Water that hangs above open air without support from below or above.
func _suspended_cells(world: VoxelWorld) -> Array[Vector3i]:
	var suspended: Array[Vector3i] = []
	for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
		for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
			for y in range(WorldConfig.WORLD_HEIGHT):
				var cell := Vector3i(x, y, z)
				if not Blocks.is_water(world.get_block(cell)):
					continue
				if Blocks.is_solid(world.get_block(cell + Vector3i.DOWN)):
					continue
				if Blocks.is_water(world.get_block(cell + Vector3i.DOWN)):
					continue
				if Blocks.is_water(world.get_block(cell + Vector3i.UP)):
					continue
				suspended.append(cell)
	return suspended

func _water_cells(world: VoxelWorld) -> Dictionary:
	var cells := {}
	for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
		for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
			for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
				var id := world.get_block(Vector3i(x, y, z))
				if Blocks.is_water(id):
					cells[Vector2i(x, z)] = y
					break
	return cells

func _surface_of(world: VoxelWorld, x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		var id := world.get_block(Vector3i(x, y, z))
		if id == Blocks.AIR or Blocks.is_decoration(id) or id == Blocks.LEAVES or id == Blocks.WOOD:
			continue
		return y
	return -1

func _top(world: VoxelWorld, x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		if world.get_block(Vector3i(x, y, z)) != Blocks.AIR:
			return y
	return -1

## Lake columns whose neighbour surface is below the water cell: the reported
## abrupt water wall. Out-of-world neighbours are ignored like version 6.
func _exposed_columns(world: VoxelWorld) -> int:
	var water := _water_cells(world)
	var count := 0
	for cell: Vector2i in water:
		for dir: Vector2i in VoxelNavigation.DIRS_4:
			var side := cell + dir
			if water.has(side) or not world.is_inside(Vector3i(side.x, 0, side.y)):
				continue
			if _surface_of(world, side.x, side.y) < int(water[cell]):
				count += 1
	return count

## Columns the generator raised above the natural height field using the local
## shore material. Version 6 could raise these by several blocks; version 7 is
## bounded by LAKE_MAX_BANK.
func _shore_lift(world: VoxelWorld, heights: PackedInt32Array) -> Dictionary:
	var water := _water_cells(world)
	var tallest := 0
	var columns := 0
	var total := 0
	var width := world.chunks_x * WorldConfig.CHUNK_SIZE
	for cell: Vector2i in water:
		for dir: Vector2i in VoxelNavigation.DIRS_4:
			var side := cell + dir
			if water.has(side) or not world.is_inside(Vector3i(side.x, 0, side.y)):
				continue
			var natural := heights[side.y * width + side.x]
			var top := _surface_of(world, side.x, side.y)
			var lift := top - natural
			if lift <= 0:
				continue
			var id := world.get_block(Vector3i(side.x, top, side.y))
			if id == Blocks.STONE or id == Blocks.LOOSE_STONE or id == Blocks.COBBLESTONE:
				continue
			columns += 1
			total += lift
			tallest = maxi(tallest, lift)
	return {"tallest": tallest, "columns": columns, "total": total}

func _chunk_hash(world: VoxelWorld) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for chunk_z in range(world.chunks_z):
		for chunk_x in range(world.chunks_x):
			ctx.update(world.chunks[Vector2i(chunk_x, chunk_z)].blocks)
	return ctx.finish().hex_encode()

func _seed_world(seed_value: int, cx: int, cz: int, version: int) -> VoxelWorld:
	var world := _world(cx, cz, seed_value, version)
	world.spawn_position = WorldGenerator.generate(world.chunks, seed_value, cx, cz, version)
	world.biome_environment = WorldGenerator.last_environment.duplicate(true)
	return world

# ---------------------------------------------------------------------------
# Water propagation after excavation
# ---------------------------------------------------------------------------

func _water_propagation(tf: TestFramework) -> void:
	tf.begin_suite("Water propagation after excavation")

	# A shelf beside a four-block-deep pit. Before phase 3 water refused to cross
	# the lip because the receiving cell had no solid ground under it.
	var world := _world()
	_floor(world, 5)
	for x in range(10, 13):
		for z in range(6, 11):
			for y in range(1, 6):
				_put(world, Vector3i(x, y, z), Blocks.AIR)
	_put(world, Vector3i(8, 6, 8), Blocks.SPRING)
	var ticks := _settle(world)
	tf.check(ticks < 2000, "spill into a lower pit settles")
	tf.equal(world.water.pending.size(), 0, "the simulation queue drains after a spill")
	var pit_water := 0
	for x in range(10, 13):
		for z in range(6, 11):
			for y in range(1, 6):
				if Blocks.is_water(world.get_block(Vector3i(x, y, z))):
					pit_water += 1
	tf.check(pit_water > 0, "water flows over the lip into the lower terrain (%d cells)" % pit_water)
	tf.check(Blocks.is_water(world.get_block(Vector3i(10, 4, 8))), "the pit is filled several blocks below the lip")
	tf.equal(_suspended_cells(world).size(), 0, "no flowing water hangs above open air")

	# Excavating directly beneath water must flood the new cavity downwards.
	var below := _world()
	_floor(below, 5)
	_put(below, Vector3i(8, 6, 8), Blocks.SPRING)
	_settle(below)
	tf.check(Blocks.is_water(below.get_block(Vector3i(9, 6, 8))), "a source spreads over supported ground")
	_put(below, Vector3i(9, 5, 8), Blocks.AIR)
	_settle(below)
	tf.check(Blocks.is_water(below.get_block(Vector3i(9, 5, 8))), "removing ground under flow fills the cell below")
	tf.check(Blocks.is_water(below.get_block(Vector3i(9, 4, 8))), "the excavated cavity keeps filling downwards")
	tf.equal(_suspended_cells(below).size(), 0, "downward fill never leaves floating cells")

	# Removing the support of the whole flow and then the source must drain it.
	_put(below, Vector3i(9, 5, 8), Blocks.AIR)
	_put(below, Vector3i(9, 4, 8), Blocks.AIR)
	_put(below, Vector3i(8, 6, 8), Blocks.AIR)
	_settle(below)
	var remaining := 0
	for x in range(16):
		for z in range(16):
			for y in range(WorldConfig.WORLD_HEIGHT):
				if Blocks.is_water(below.get_block(Vector3i(x, y, z))):
					remaining += 1
	tf.equal(remaining, 0, "unsupported flow recedes completely after its source is removed")
	tf.equal(below.water.pending.size(), 0, "recession settles")
	below.free()

	# Flow across a chunk boundary and between two sources.
	var crossing := _world(2, 1)
	_floor(crossing, 5)
	_put(crossing, Vector3i(15, 6, 8), Blocks.SPRING)
	_settle(crossing)
	tf.equal(Blocks.water_level(crossing.get_block(Vector3i(16, 6, 8))), 7, "flow crosses a chunk border and loses one level")
	tf.equal(Blocks.water_level(crossing.get_block(Vector3i(14, 6, 8))), 7, "flow is symmetric on the other side")
	# A nearer source dominates a cell between two sources; removing it must drop
	# that cell to the level the remaining source can still supply.
	_put(crossing, Vector3i(15, 6, 8), Blocks.AIR)
	_settle(crossing)
	_put(crossing, Vector3i(17, 6, 8), Blocks.SPRING)
	_put(crossing, Vector3i(20, 6, 8), Blocks.SPRING)
	_settle(crossing)
	var shared := Vector3i(18, 6, 8)
	tf.equal(Blocks.water_level(crossing.get_block(shared)), 7, "the nearer of two sources wins the shared cell")
	_put(crossing, Vector3i(17, 6, 8), Blocks.AIR)
	_settle(crossing)
	tf.equal(Blocks.water_level(crossing.get_block(shared)), 6, "removing the nearer source lowers the shared cell")
	_put(crossing, Vector3i(20, 6, 8), Blocks.AIR)
	_settle(crossing)
	tf.equal(crossing.water.pending.size(), 0, "the queue settles after both sources are gone")
	crossing.free()

	# Downward flow keeps the level of the water above it instead of flooding the
	# whole surface at level 8, which is what bounds the horizontal reach.
	var column := _world()
	_floor(column, 5)
	_put(column, Vector3i(8, 9, 8), Blocks.SPRING)
	_settle(column)
	tf.equal(Blocks.water_level(column.get_block(Vector3i(8, 6, 8))), 8, "falling water reaches the floor at full level")
	tf.equal(Blocks.water_level(column.get_block(Vector3i(8, 7, 8))), 8, "the falling column stays full")
	tf.equal(column.get_block(Vector3i(9, 7, 8)), Blocks.AIR, "an unsupported fall does not grow horizontal shelves")
	tf.equal(Blocks.water_level(column.get_block(Vector3i(15, 6, 8))), 1, "the spread thins to one level seven cells out")
	tf.equal(column.get_block(Vector3i(16, 6, 8)), Blocks.AIR, "a single source has a bounded horizontal reach")
	column.free()
	world.free()

# ---------------------------------------------------------------------------
# Natural lake basins
# ---------------------------------------------------------------------------

func _lake_generation(tf: TestFramework) -> void:
	tf.begin_suite("Natural lake basins (generator version 7)")
	tf.equal(WorldGenerator.GENERATION_VERSION, 7, "the natural basin generator is version 7")
	tf.check(WorldGenerator.LAKE_MAX_BANK <= 3, "generated containment is bounded to a short lip")

	var reference := _seed_world(4242, 4, 4, 7)
	var heights: PackedInt32Array = WorldGenerator.last_environment["heights"]
	var lift := _shore_lift(reference, heights)
	tf.check(_water_cells(reference).size() > 0, "version 7 still generates water")
	tf.equal(_exposed_columns(reference), 0, "version 7 has no exposed water columns")
	tf.check(int(lift["tallest"]) <= WorldGenerator.LAKE_MAX_BANK, "banks stay within the documented lip (%d blocks)" % int(lift["tallest"]))
	var legacy := _seed_world(4242, 4, 4, 6)
	var legacy_lift := _shore_lift(legacy, heights)
	tf.check(int(legacy_lift["tallest"]) > WorldGenerator.LAKE_MAX_BANK, "version 6 still reproduces the tall artificial walls (%d blocks)" % int(legacy_lift["tallest"]))
	tf.check(int(lift["columns"]) < int(legacy_lift["columns"]), "version 7 raises fewer shore columns than version 6")
	tf.not_equal(_chunk_hash(reference), _chunk_hash(legacy), "the basin change is versioned, not an in-place rewrite")
	tf.equal(legacy.generation_version, 6, "version 6 remains selectable")
	legacy.free()

	var repeat := _seed_world(4242, 4, 4, 7)
	tf.equal(_chunk_hash(reference), _chunk_hash(repeat), "version 7 generation is deterministic")
	repeat.free()
	tf.equal(reference.water.pending.size(), 0, "generated lakes start with no queued simulation")

	var spawn := Vector3i(floori(reference.spawn_position.x), int(reference.spawn_position.y), floori(reference.spawn_position.z))
	tf.check(reference.get_block(spawn) == Blocks.AIR and reference.get_block(spawn + Vector3i.DOWN) == Blocks.GRASS, "protected spawn terrain is unchanged")
	var near_spawn := 0
	for cell: Vector2i in _water_cells(reference):
		if Vector2(cell.x - reference.spawn_position.x, cell.y - reference.spawn_position.z).length() <= WorldGenerator.SPAWN_CLEAR_RADIUS:
			near_spawn += 1
	tf.equal(near_spawn, 0, "basin filling never floods the protected spawn clearing")

	for seed_value: int in SEEDS:
		var world := _seed_world(seed_value, 4, 4, 7)
		var cells := _water_cells(world)
		tf.check(cells.size() > 0, "seed %d generates water" % seed_value)
		tf.equal(_exposed_columns(world), 0, "seed %d has naturally contained shores" % seed_value)
		tf.check(_suspended_water_columns(world) == 0, "seed %d has no unsupported water column" % seed_value)
		world.free()

	# Biome banks keep their identity: no sand in wetlands or snowy highlands.
	var sand_wetland := 0
	var sand_snow := 0
	var sand_plains := 0
	for seed_value: int in SEEDS:
		var world := _seed_world(seed_value, 4, 4, 7)
		var water := _water_cells(world)
		for cell: Vector2i in water:
			for dir: Vector2i in VoxelNavigation.DIRS_4:
				var side := cell + dir
				if water.has(side) or not world.is_inside(Vector3i(side.x, 0, side.y)):
					continue
				var top := _surface_of(world, side.x, side.y)
				if top < 0 or world.get_block(Vector3i(side.x, top, side.y)) != Blocks.SAND:
					continue
				var biome := _biome_id(world, side.x, side.y)
				if biome == "wetlands":
					sand_wetland += 1
				elif biome == "snowy_highlands":
					sand_snow += 1
				elif biome in ["plains", "temperate_forest"]:
					sand_plains += 1
		world.free()
	tf.check(sand_plains > 0, "plains and temperate shores still receive sandy banks")
	tf.equal(sand_wetland, 0, "wetlands keep muddy banks")
	tf.equal(sand_snow, 0, "snowy highlands keep snow and gravel banks")

	# Older versions remain reproducible for existing saves.
	var five_a := _seed_world(2026, 2, 2, 5)
	var five_b := _seed_world(2026, 2, 2, 5)
	tf.equal(_chunk_hash(five_a), _chunk_hash(five_b), "version 5 generation remains deterministic")
	tf.equal(five_a.generation_version, 5, "version 5 remains selectable")
	five_a.free()
	five_b.free()
	reference.free()

## Every lake column must rest on the bed the generator wrote, not on air.
func _suspended_water_columns(world: VoxelWorld) -> int:
	var count := 0
	var columns := _water_cells(world)
	for cell: Vector2i in columns:
		var bottom := int(columns[cell])
		var guard := 0
		while guard < WorldConfig.WORLD_HEIGHT and bottom - 1 >= 0 and Blocks.is_water(world.get_block(Vector3i(cell.x, bottom - 1, cell.y))):
			bottom -= 1
			guard += 1
		if bottom - 1 < 0:
			continue
		if not Blocks.is_solid(world.get_block(Vector3i(cell.x, bottom - 1, cell.y))):
			count += 1
	return count

func _biome_id(world: VoxelWorld, x: int, z: int) -> String:
	var biomes: PackedByteArray = world.biome_environment.get("biomes", PackedByteArray())
	var index := z * world.chunks_x * WorldConfig.CHUNK_SIZE + x
	if index < 0 or index >= biomes.size():
		return ""
	return String(BiomeClimate.DEFINITIONS[int(biomes[index])].id)

# ---------------------------------------------------------------------------
# Performance profiler
# ---------------------------------------------------------------------------

func _profiler(tf: TestFramework) -> void:
	tf.begin_suite("Performance profiler")
	var profiler := PerfProfiler.new()
	tf.check(not profiler.enabled, "profiling is disabled by default")
	profiler.record("water_tick", 50000)
	tf.equal(profiler.summary()["sections"].size(), 0, "a disabled profiler records nothing")

	profiler.set_enabled(true)
	profiler.record("water_tick", 2000)
	profiler.record("water_tick", 4000)
	profiler.record("water_mesh", 1000)
	profiler.set_gauge("water_pending", 12)
	profiler.add_count("water_cells", 128)
	var stats: Dictionary = profiler.summary()
	tf.check(stats.sections.has("water_tick"), "water ticks are aggregated")
	tf.equal(int(stats.sections.water_tick.count), 2, "samples are counted")
	tf.check(is_equal_approx(float(stats.sections.water_tick.worst_ms), 4.0), "the worst sample is kept")
	tf.check(is_equal_approx(float(stats.sections.water_tick.average_ms), 3.0), "the average is computed from samples")
	tf.equal(int(stats.gauges.get("water_pending", 0)), 12, "queue gauges are reported")
	tf.equal(profiler.report().contains("water_mesh"), true, "the report lists recorded sections")
	tf.equal(profiler.summary()["spikes"].size(), 0, "sub-threshold work is not logged as a spike")

	profiler.record("edit", int(PerfProfiler.SPIKE_MS * 1000.0) + 5000)
	tf.equal(profiler.summary()["spikes"].size(), 1, "a slow operation is logged as a spike")
	var spike: Dictionary = profiler.summary()["spikes"][0]
	tf.equal(String(spike["section"]), "edit", "the spike records which section stalled")
	tf.check(float(spike["us"]) > PerfProfiler.SPIKE_MS * 1000.0, "the spike records its duration")

	profiler.reset()
	tf.equal(profiler.summary()["sections"].size(), 0, "reset clears the samples")
	tf.check(profiler.enabled, "reset keeps profiling enabled")
	profiler.set_enabled(false)
	tf.equal(profiler.report().contains("off"), true, "the report explains that profiling is off")

	# World integration: one tick of the water simulation is timed.
	var world := _world()
	_floor(world, 5)
	_put(world, Vector3i(8, 6, 8), Blocks.SPRING)
	world.profiler.set_enabled(true)
	world.simulation_paused = false
	world._physics_process(0.2)
	var world_stats: Dictionary = world.profiler.summary()
	tf.check(world_stats.sections.has("water_tick"), "the world times its water ticks")
	tf.check(int(world_stats.gauges.get("water_pending", 0)) > 0, "the pending water queue is reported as a gauge")
	world.profiler.set_enabled(false)
	world.free()

# ---------------------------------------------------------------------------
# Boat geometry
# ---------------------------------------------------------------------------

## Parts that share a face plane while overlapping on the other two axes are the
## classic z-fighting case: two coplanar surfaces fighting for the same depth.
func _coplanar_pairs(boxes: Array) -> int:
	var pairs := 0
	for i in range(boxes.size()):
		for j in range(i + 1, boxes.size()):
			var a: AABB = boxes[i]
			var b: AABB = boxes[j]
			for axis in range(3):
				var other := [0, 1, 2]
				other.erase(axis)
				var shared_plane := (
					is_equal_approx(a.position[axis], b.position[axis])
					or is_equal_approx(a.end[axis], b.end[axis])
				)
				if not shared_plane:
					continue
				var overlap_area := 0.0
				for k: int in other:
					var lo: float = maxf(a.position[k], b.position[k])
					var hi: float = minf(a.end[k], b.end[k])
					if hi <= lo:
						overlap_area = 0.0
						break
					if overlap_area == 0.0:
						overlap_area = hi - lo
					else:
						overlap_area *= hi - lo
				if overlap_area > 0.0001:
					pairs += 1
	return pairs

func _boat_boxes(boat: Boat) -> Array:
	var boxes: Array = []
	for child: Node in boat.get_children():
		if child is MeshInstance3D and child.mesh is BoxMesh:
			var mesh: BoxMesh = child.mesh
			boxes.append(AABB(child.position - mesh.size * 0.5, mesh.size))
	return boxes

func _boat_geometry(tf: TestFramework) -> void:
	tf.begin_suite("Boat hull geometry")
	var boat := Boat.new()
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(boat)
	var boxes := _boat_boxes(boat)
	tf.check(boxes.size() >= 8, "the hull is built from its original box parts")
	tf.equal(_coplanar_pairs(boxes), 0, "no two hull parts share a coplanar surface")

	# The pre-phase-3 layout, kept as the regression fixture: the side rails were
	# flush with the hull sides and the end planks flush with the hull ends.
	var width := Boat.WIDTH
	var length := Boat.LENGTH
	var legacy: Array = [
		AABB(Vector3(-width * 0.5, 0.0, -length * 0.5), Vector3(width, 0.18, length)),
		AABB(Vector3(-width * 0.5, 0.09, -length * 0.5), Vector3(0.12, 0.44, length)),
		AABB(Vector3(width * 0.5 - 0.12, 0.09, -length * 0.5), Vector3(0.12, 0.44, length)),
		AABB(Vector3(-width * 0.5, 0.09, -length * 0.5), Vector3(width, 0.44, 0.12)),
		AABB(Vector3(-width * 0.5, 0.09, length * 0.5 - 0.12), Vector3(width, 0.44, 0.12)),
	]
	tf.check(_coplanar_pairs(legacy) > 0, "the previous layout reproduces the coplanar overlap that flickered")

	# Every hull part stays inside the documented envelope and the deck plate is
	# walkable geometry on the world collision layer.
	var deck := boat.get_node_or_null("Deck") as AnimatableBody3D
	tf.check(deck != null, "the boat exposes a walkable deck body")
	if deck != null:
		tf.equal(deck.collision_layer, 1, "the deck collides with the player")
		var shape := deck.get_child(0) as CollisionShape3D
		tf.check(shape != null and shape.shape is BoxShape3D, "the deck body has a box shape")
		if shape != null and shape.shape is BoxShape3D:
			var box := (shape.shape as BoxShape3D).size
			var top := shape.position.y + box.y * 0.5
			tf.check(top > Boat.HULL_FLOOR, "the deck surface sits above the hull floor")
			tf.check(box.x < Boat.WIDTH and box.z < Boat.LENGTH, "the deck plate fits inside the hull")
	tf.check(boat.deck_position().y >= Boat.DECK_TOP, "the standing position rests on the deck surface")
	tf.check(boat.supports_standing(boat.deck_position()), "the deck position is physically aboard")
	tf.check(not boat.supports_standing(boat.deck_position() + Vector3(2.0, 0.0, 0.0)), "walking beyond the deck clears physical support")
	var rower := Node3D.new()
	boat.occupied_by = rower
	boat.seated = true
	boat.throttle = 1.0
	boat._process(0.5)
	tf.check(boat._paddling > 0.0, "active rowing starts the paddle stroke")
	boat.speed = 4.0
	boat.throttle = 0.0
	boat.seated = false
	for _i in range(10):
		boat._process(0.1)
	tf.check(boat._paddling < 0.01, "standing stops paddles despite residual boat speed")
	rower.free()
	boat.free()

# ---------------------------------------------------------------------------
# Boat flotation
# ---------------------------------------------------------------------------

func _boat_flotation(tf: TestFramework) -> void:
	tf.begin_suite("Boat flotation without an occupant")
	var world := _world()
	_floor(world, 5)
	for x in range(4, 14):
		for z in range(4, 14):
			_put(world, Vector3i(x, 6, z), Blocks.SPRING)
	var boat := world.spawn_boat_at(Vector3(8.5, 6.84, 8.5), 0.0)
	tf.check(boat != null, "a diagnostic boat floats on the lake")
	if boat == null:
		world.free()
		return
	tf.check(boat.is_floating(), "the boat reports that it is afloat")
	tf.equal(boat.occupied_by, null, "the boat starts unoccupied")

	# Buoyancy used to stop the moment the boat stopped, because drive() returned
	# before updating the surface height.
	var before_idle := boat.position.y
	for _i in range(30):
		boat.drive(1.0 / 60.0, 0.0, 0.0)
	tf.check(absf(boat.position.y - before_idle) < 0.01, "an idle boat holds its water line")

	_put(world, Vector3i(8, 7, 8), Blocks.SPRING)
	for _i in range(30):
		boat.drive(1.0 / 60.0, 0.0, 0.0)
	tf.check(boat.position.y > before_idle + 0.05, "a rising water surface lifts an idle boat")

	# An unoccupied boat tracks the surface on its own physics step.
	var unoccupied := world.spawn_boat_at(Vector3(10.5, 6.84, 10.5), 0.0)
	unoccupied.position.y = 7.9
	unoccupied.track_surface(0.5)
	tf.check(unoccupied.position.y < 7.9, "an unoccupied boat descends to the surface on its own")
	tf.check(absf(unoccupied.position.y - (7.0 - Boat.DRAFT)) < 0.2, "the unoccupied boat settles on the water line")

	# Removing the supporting water strands the boat instead of sinking it.
	for x in range(4, 14):
		for z in range(4, 14):
			_put(world, Vector3i(x, 6, z), Blocks.AIR)
			_put(world, Vector3i(x, 7, z), Blocks.AIR)
	for _i in range(30):
		boat.drive(1.0 / 60.0, 1.0, 0.0)
	tf.check(not boat.is_floating(), "a boat over removed water reports itself stranded")
	tf.equal(boat.speed, 0.0, "a stranded boat does not keep water speed")
	tf.check(world.remove_boat(boat), "a stranded unoccupied boat is still recoverable")
	world.free()

# ---------------------------------------------------------------------------
# NPC swimming state
# ---------------------------------------------------------------------------

func _swimming_state(tf: TestFramework) -> void:
	tf.begin_suite("NPC swimming pose and state")
	var world := _world()
	_floor(world, 5)
	# Shallow water: one block deep, standing room above.
	for x in range(4, 8):
		for z in range(6, 10):
			_put(world, Vector3i(x, 6, z), Blocks.SPRING)
	tf.equal(VoxelNavigation.water_depth(world, Vector3i(5, 7, 7)), 1, "one-block water reports a depth of one")
	# Deep water: three blocks deep.
	for x in range(9, 13):
		for z in range(6, 10):
			for y in [5, 6, 7]:
				if y == 5:
					_put(world, Vector3i(x, 5, z), Blocks.AIR)
				_put(world, Vector3i(x, y, z), Blocks.SPRING)
	tf.equal(VoxelNavigation.water_depth(world, Vector3i(10, 8, 7)), 3, "deep water reports three blocks")

	var villager := Villager.new()
	villager.setup(world, "swimmer", "Swimmer", {}, 11, Vector3i(5, 7, 7))
	villager.position = Vector3(5.5, 7.0, 7.5)
	world.add_child(villager)
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(world)
	villager._physics_process(1.0 / 60.0)
	tf.equal(villager.swim_depth, 1, "the villager measures the water depth at its feet")
	tf.check(not villager.swimming, "one-block water is waded, not swum")

	villager.position = Vector3(10.5, 8.0, 7.5)
	villager._physics_process(1.0 / 60.0)
	tf.check(villager.swimming, "three-block water starts swimming")
	tf.equal(villager.swim_depth, 3, "the reported swim depth matches the lake")

	var model: VillagerModel = villager.model
	for _i in range(30):
		model.animate(1.0 / 60.0, true, 1.8, "", 0.0, false, true)
	tf.check(model._swim_weight > 0.9, "the swim pose blends in while swimming")
	tf.check(model.position.y < -0.30, "the swimming model is visually submerged below its navigation body")
	tf.check(model.transform.basis.get_euler().x < -0.3,
		"the swimming root pitches forward into the water (%.2f rad)" % model.transform.basis.get_euler().x)
	var head_y: float = model._head.global_position.y
	tf.check(head_y < 8.6,
		"the head stays near the surface instead of hovering above the lake (%.2f)" % head_y)
	var arm_first: float = model._arm_left.rotation.x
	var leg_first: float = model._leg_left.rotation.x
	var arm_low := arm_first
	var arm_high := arm_first
	for _i in range(60):
		model.animate(1.0 / 60.0, true, 1.8, "", 0.0, false, true)
		arm_low = minf(arm_low, model._arm_left.rotation.x)
		arm_high = maxf(arm_high, model._arm_left.rotation.x)
	tf.check(absf(model._arm_left.rotation.x - arm_first) > 0.05, "the arms animate over time")
	tf.check(absf(model._leg_left.rotation.x - leg_first) > 0.02, "the legs kick over time")
	tf.check(model._torso.rotation.x < 0.0, "the torso leans forward into the stroke")
	tf.check(arm_high > 1.2, "the arm sweeps forward on the reach (%.2f rad)" % arm_high)
	tf.check(arm_low < 0.3, "the arm pulls back on the recovery (%.2f rad)" % arm_low)

	var treading_start: float = model._arm_left.rotation.x
	for _i in range(20):
		model.animate(1.0 / 60.0, false, 0.0, "", 0.0, false, true)
	tf.check(absf(model._arm_left.rotation.x - treading_start) > 0.02, "a swimmer that stops treads water instead of freezing")

	for _i in range(30):
		model.animate(1.0 / 60.0, true, 2.4, "", 0.0, true, false)
	tf.check(model._swim_weight < 0.05, "the swim pose blends out on leaving the water")
	tf.check(absf(model.position.y) < 0.03, "walking restores the model to its physical origin")
	tf.check(absf(model._torso.rotation.x - (-0.055)) < 0.2, "ordinary walking restores the walk pose")
	tf.equal(model._shadow.visible, true, "the contact shadow returns on land")

	world.free()

# ---------------------------------------------------------------------------
# Persistence fields
# ---------------------------------------------------------------------------

func _persistence_fields(tf: TestFramework) -> void:
	tf.begin_suite("Boat interaction persistence fields")
	var world := _world()
	_floor(world, 5)
	for x in range(4, 14):
		for z in range(4, 14):
			_put(world, Vector3i(x, 6, z), Blocks.SPRING)
	var boat := world.spawn_boat_at(Vector3(8.5, 6.84, 8.5), 0.0)
	var payload := world.to_save_data(Vector3(8.5, 7.0, 8.5), Vector2.ZERO)
	payload.player.aboard_boat = boat.boat_id
	payload.player.aboard_standing = true
	tf.equal(SaveManager.validate_payload(payload), "", "a save standing aboard a boat validates")
	payload.player.aboard_standing = "yes"
	tf.not_equal(SaveManager.validate_payload(payload), "", "a malformed standing flag is rejected")
	payload.player.aboard_standing = false
	tf.equal(SaveManager.validate_payload(payload), "", "the seated state validates")
	payload.player.erase("aboard_standing")
	tf.equal(SaveManager.validate_payload(payload), "", "older payloads without the flag still validate")

	var encoded := JSON.stringify(payload)
	var decoded: Dictionary = JSON.parse_string(encoded)
	tf.check(decoded.has("player"), "the payload survives a JSON round trip")
	world.free()
