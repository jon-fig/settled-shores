extends RefCounted
## Milestone 2: tree/canopy collision, villager models and identifiers,
## navigation, movement states, persistence and dialogue.
##
## These suites are headless: they build worlds from chunk data directly and
## never need a camera, input or rendered meshes. The scene-based movement and
## interaction checks live in smoke_test.gd.

const BODY_SIZE := Vector3(0.7, 1.7, 0.7)
const NPC_BODY_SIZE := Vector3(0.6, 1.6, 0.6)
const TREE_SEED := 4037556244
const VILLAGER_SCENE := preload("res://scenes/villager.tscn")

func run(tf: TestFramework) -> void:
	_collision_tests(tf)
	_definition_tests(tf)
	_navigation_tests(tf)
	_villager_state_tests(tf)
	_npc_persistence_tests(tf)
	_dialogue_tests(tf)

# ---------------------------------------------------------------------------
# 1. Tree collision investigation
# ---------------------------------------------------------------------------

func _collision_tests(tf: TestFramework) -> void:
	tf.begin_suite("Tree collision investigation")

	tf.check(Blocks.is_solid(Blocks.LEAVES), "leaves remain solid blocks")
	tf.check(BODY_SIZE.y > 1.0, "the player capsule cannot fit a one-block gap")
	tf.check(BODY_SIZE.y < 2.0, "the player capsule fits a two-block gap")
	tf.check(BODY_SIZE.x < 1.0, "the player capsule fits a one-block-wide doorway")

	var jump_apex := 8.4 * 8.4 / (2.0 * 26.0)
	tf.check(jump_apex > 1.0 and jump_apex < 2.0, "jump apex clears one block but not two")

	# The reported save: the player wedged into a canopy edge at (21, 21, 66).
	var reported := VoxelWorld.new()
	reported.generate(TREE_SEED, 6, 6)
	var reported_cell := Vector3i(21, 21, 66)
	tf.check(
		not _is_crawlspace(reported, reported_cell),
		"reported canopy trap cell is no longer a one-block crawlspace"
	)
	tf.check(
		not _is_standing_shaft(reported, reported_cell),
		"reported canopy trap cell is not a sealed standing shaft"
	)
	tf.equal(_count_crawlspaces(reported), 0, "no canopy crawlspaces in the reported seed")
	tf.equal(_count_standing_shafts(reported), 0, "no sealed canopy shafts in the reported seed")
	reported.free()

	for seed_value: int in [2026, 777, 31337]:
		var world := VoxelWorld.new()
		world.generate(seed_value, 4, 4)
		tf.equal(_count_crawlspaces(world), 0, "seed %d has no canopy crawlspaces" % seed_value)
		tf.equal(_count_standing_shafts(world), 0, "seed %d has no sealed canopy shafts" % seed_value)
		world.free()

	# Canopy collision must match the visible block geometry exactly. Use an
	# otherwise empty chunk so the face count belongs to the leaf alone.
	var world := _empty_world(1)
	_write(world, Vector3i(4, 30, 4), Blocks.LEAVES)
	var chunk_pos := WorldConfig.world_to_chunk(Vector3i(4, 30, 4))
	var geometry := ChunkMesher.build_chunk_geometry(world.chunks, chunk_pos)
	tf.equal(int(geometry["face_count"]), 6, "an isolated leaf block emits six visible faces")
	var node := ChunkNode.new(chunk_pos)
	node.set_geometry(geometry["mesh"], null, geometry["faces"])
	tf.check(node.collision_shape.shape is ConcavePolygonShape3D, "leaf collision is a concave shape")
	if node.collision_shape.shape is ConcavePolygonShape3D:
		var faces := (node.collision_shape.shape as ConcavePolygonShape3D).get_faces()
		tf.equal(faces.size(), 36, "collision contains both triangles of every leaf face")
		var bounds := _face_bounds(faces)
		tf.check(
			bounds.position.is_equal_approx(Vector3(4, 30, 4))
			and bounds.size.is_equal_approx(Vector3.ONE),
			"collision bounds match the visible leaf cube"
		)
	node.free()
	world.free()

	# Trees keep enough distance that canopies cannot merge into narrow traps.
	var spaced := VoxelWorld.new()
	spaced.generate(2026, 4, 4)
	var trunks := _trunk_bases(spaced)
	tf.check(trunks.size() >= 3, "the sample world has several trees")
	var closest := 9999
	for first in range(trunks.size()):
		for second in range(first + 1, trunks.size()):
			var delta: Vector2i = trunks[first] - trunks[second]
			closest = mini(closest, maxi(absi(delta.x), absi(delta.y)))
	tf.check(
		closest >= WorldGenerator.MIN_TREE_SPACING,
		"trunks respect the minimum tree spacing (closest %d)" % closest
	)
	spaced.free()

	# Falls from the tallest terrain cannot cross a whole block in one 60 Hz tick.
	var impact_speed := sqrt(2.0 * 26.0 * 15.0)
	tf.check(impact_speed / 60.0 < 1.0, "typical fall speed moves less than one block per tick")

func _is_crawlspace(world: VoxelWorld, cell: Vector3i) -> bool:
	return (
		world.get_block(cell) == Blocks.AIR
		and world.get_block(cell + Vector3i.UP) == Blocks.LEAVES
		and Blocks.is_solid(world.get_block(cell + Vector3i.DOWN))
	)

func _is_standing_shaft(world: VoxelWorld, cell: Vector3i) -> bool:
	if world.get_block(cell) != Blocks.AIR or world.get_block(cell + Vector3i.UP) != Blocks.AIR:
		return false
	if not Blocks.is_solid(world.get_block(cell + Vector3i.DOWN)):
		return false
	for dir: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
		if not Blocks.is_solid(world.get_block(cell + dir)):
			return false
	for offset in range(1, 4):
		if Blocks.is_solid(world.get_block(cell + Vector3i(0, offset, 0))):
			return true
	return false

func _count_crawlspaces(world: VoxelWorld) -> int:
	var count := 0
	var width := world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth := world.chunks_z * WorldConfig.CHUNK_SIZE
	for z in range(width):
		for x in range(depth):
			for y in range(16, WorldConfig.WORLD_HEIGHT - 2):
				if _is_crawlspace(world, Vector3i(x, y, z)):
					count += 1
	return count

func _count_standing_shafts(world: VoxelWorld) -> int:
	var count := 0
	var width := world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth := world.chunks_z * WorldConfig.CHUNK_SIZE
	for z in range(width):
		for x in range(depth):
			for y in range(16, WorldConfig.WORLD_HEIGHT - 3):
				if _is_standing_shaft(world, Vector3i(x, y, z)):
					count += 1
	return count

func _face_bounds(faces: PackedVector3Array) -> AABB:
	if faces.is_empty():
		return AABB()
	var box := AABB(faces[0], Vector3.ZERO)
	for point: Vector3 in faces:
		box = box.expand(point)
	return box

## Trunk bases of the current natural trees. Round 4 replaced the voxel
## WOOD/LEAVES tree with marker columns, so a base is the root marker (oak or
## conifer) with another marker directly above it. Palms have their own tighter
## grove spacing and are excluded from the oak-spacing check.
func _trunk_bases(world: VoxelWorld) -> Array[Vector2i]:
	var bases: Array[Vector2i] = []
	var width := world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth := world.chunks_z * WorldConfig.CHUNK_SIZE
	for z in range(depth):
		for x in range(width):
			for y in range(1, WorldConfig.WORLD_HEIGHT - 1):
				if world.get_block(Vector3i(x, y, z)) not in [Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER]:
					continue
				if Blocks.is_tree(world.get_block(Vector3i(x, y - 1, z))):
					continue
				if not Blocks.is_tree(world.get_block(Vector3i(x, y + 1, z))):
					continue
				bases.append(Vector2i(x, z))
	return bases

# ---------------------------------------------------------------------------
# 2. Villager definitions and models
# ---------------------------------------------------------------------------

func _definition_tests(tf: TestFramework) -> void:
	tf.begin_suite("Villager definitions")
	var entries := NpcDefinition.default_entries()
	tf.equal(entries.size(), 3, "three default villagers are defined")
	var names: Array[String] = []
	var ids := {}
	for entry: Dictionary in entries:
		names.append(String(entry["name"]))
		ids[String(entry["id"])] = true
		tf.check(entry.has("greeting"), "%s has a scripted greeting" % entry["name"])
	tf.equal(names, ["Ada", "Milo", "Tess"], "villagers are Ada, Milo and Tess")
	tf.equal(ids.size(), 3, "default villager ids are unique")

	var appearance := NpcDefinition.sanitize_appearance({
		"shirt": "#123456", "skin": "not a color", "pants": 42,
	})
	tf.check(String(appearance["shirt"]).to_lower() == "#123456", "valid appearance colors are kept")
	tf.check(String(appearance["skin"]).is_valid_html_color(), "invalid skin color falls back")
	tf.check(String(appearance["pants"]).is_valid_html_color(), "non-string colors fall back")
	tf.check(
		NpcDefinition.parse_color("#00ff00", Color.BLACK).is_equal_approx(Color(0, 1, 0)),
		"hex colors parse"
	)
	var round_trip := NpcDefinition.sanitize_appearance(
		NpcDefinition.to_hex({"skin": Color(0.5, 0.25, 0.75)})
	)
	tf.check(String(round_trip["skin"]).is_valid_html_color(), "appearance hex round-trips")

	var world := _flat_world(1)
	var villager: Villager = VILLAGER_SCENE.instantiate()
	villager._ready()
	villager.setup(world, "villager_test", "Ada", NpcDefinition.sanitize_appearance({}), 7, Vector3i(4, 21, 4))
	tf.check(villager.model != null, "villager builds its model")
	tf.check(villager.model.get_node_or_null("Head") != null, "model has a head")
	tf.check(villager.model.get_node_or_null("Torso") != null, "model has a torso")
	tf.check(villager.model.get_node_or_null("LeftArm") != null, "model has arms")
	tf.check(villager.model.get_node_or_null("RightLeg") != null, "model has legs")
	var boot := villager.model.get_node("RightLeg/TrouserAndBoot") as MeshInstance3D
	tf.check(boot.get_aabb().get_center().z < 0.0, "the boot toe points toward the villager's face")
	tf.check(villager.model.get_node_or_null("NameLabel") != null, "model has a name label")
	var collision := villager.get_node_or_null("Collision") as CollisionShape3D
	tf.check(collision != null and collision.shape is CapsuleShape3D, "villager has a capsule collider")
	tf.equal(villager.get_state_name(), "idle", "new villagers start idle")
	tf.equal(villager.controller.controller_id(), "wander", "default controller is wandering")
	tf.check(villager.get_dialogue_text().length() > 0, "villagers have a scripted line")
	villager.free()

	tf.begin_suite("Villager manager")
	var manager := NpcManager.new()
	manager.setup(world)
	manager.spawn_default_villagers()
	tf.equal(manager.get_count(), 3, "manager spawns the three villagers")
	for npc: Villager in manager.npcs:
		tf.check(
			PlayerSafety.is_safe_standing_position(world, npc.position, NPC_BODY_SIZE),
			"%s spawns in a safe standing position" % npc.display_name
		)
	tf.check(manager.get_by_id("vlg_1") != null, "manager looks up villagers by id")
	tf.check(manager.find_nearest(world.spawn_position, 8.0) != null, "manager finds the nearest villager")
	tf.check(manager.find_nearest(world.spawn_position, 0.1) == null, "interaction range is respected")
	tf.check(manager.info_report("vlg_1").contains("Path:"), "npc info reports navigation data")
	tf.check(manager.list_report().contains("Ada"), "npc list includes names")

	var extra: Dictionary = manager.spawn_extra(world.spawn_position)
	tf.check(bool(extra["ok"]), "manager can spawn an extra villager")
	if bool(extra["ok"]):
		tf.equal(manager.get_count(), 4, "extra villager joins the registry")
		tf.check(String((extra["villager"] as Villager).display_name) != "", "extra villagers get a generated name")

	manager.max_npcs = 4
	tf.check(not bool(manager.spawn_extra(world.spawn_position)["ok"]), "the NPC limit is enforced")
	tf.check(manager.remove_npc("vlg_1"), "villagers can be removed")
	tf.check(manager.get_count() == 3, "removal updates the registry")
	manager.clear_npcs()
	tf.equal(manager.get_count(), 0, "clear removes every villager")
	manager.free()
	world.free()

# ---------------------------------------------------------------------------
# 3. Navigation
# ---------------------------------------------------------------------------

func _navigation_tests(tf: TestFramework) -> void:
	tf.begin_suite("Voxel navigation")
	var world := _flat_world(2)
	var start := Vector3i(4, 21, 4)
	var goal := Vector3i(10, 21, 10)

	var straight := VoxelNavigation.find_path(world, start, goal)
	tf.check(bool(straight["ok"]), "finds a path across flat terrain")
	tf.check((straight["path"] as Array).size() > 0, "flat path has waypoints")
	tf.equal((straight["path"] as Array)[(straight["path"] as Array).size() - 1], goal, "path ends at the goal")
	var all_walkable := true
	for cell: Vector3i in straight["path"]:
		if not world.is_walkable(cell):
			all_walkable = false
	tf.check(all_walkable, "every path cell is walkable")
	tf.check(int(straight["nodes"]) <= VoxelNavigation.DEFAULT_MAX_NODES, "search stays within its node bound")

	var repeat := VoxelNavigation.find_path(world, start, goal)
	tf.check((repeat["path"] as Array) == (straight["path"] as Array), "navigation is deterministic")

	# One-block step up.
	_write(world, Vector3i(8, 21, 4), Blocks.STONE)
	var step_goal := Vector3i(8, 22, 4)
	tf.check(world.is_walkable(step_goal), "one-block ledge has a walkable top")
	var stepped := VoxelNavigation.find_path(world, Vector3i(4, 21, 4), step_goal)
	tf.check(bool(stepped["ok"]), "path climbs a one-block step")
	var climbed := false
	for cell: Vector3i in stepped["path"]:
		if cell.y == 22:
			climbed = true
	tf.check(climbed, "path contains the raised cell")
	_write(world, Vector3i(8, 21, 4), Blocks.AIR)

	# A three-high wall across the whole depth with one gap: the only route is
	# through the gap, and the path must never include a wall cell.
	for z in range(0, 32):
		if z == 7:
			continue
		for y in range(21, 24):
			_write(world, Vector3i(8, y, z), Blocks.STONE)
	var around := VoxelNavigation.find_path(world, start, Vector3i(12, 21, 4))
	tf.check(bool(around["ok"]), "path routes around an obstacle through a gap")
	var clipped := false
	for cell: Vector3i in around["path"]:
		if cell.x == 8 and cell.z != 7:
			clipped = true
	tf.check(not clipped, "path never passes through solid wall cells")
	tf.check((around["path"] as Array).has(Vector3i(8, 21, 7)), "path uses the one-block gap")
	for z in range(0, 32):
		for y in range(21, 24):
			_write(world, Vector3i(8, y, z), Blocks.AIR)

	# Sealed start: unreachable and bounded.
	var sealed := _flat_world(1)
	var inside := Vector3i(6, 21, 6)
	for dir: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
		_write(sealed, inside + dir, Blocks.STONE)
		_write(sealed, inside + dir + Vector3i.UP, Blocks.STONE)
	var unreachable := VoxelNavigation.find_path(sealed, inside, Vector3i(20, 21, 20))
	tf.check(not bool(unreachable["ok"]), "sealed start cannot reach the outside")
	tf.check(String(unreachable["error"]) != "", "unreachable destination reports a reason")
	tf.check(int(unreachable["nodes"]) <= VoxelNavigation.DEFAULT_MAX_NODES, "failed search is bounded")
	sealed.free()

	var tiny := VoxelNavigation.find_path(world, start, Vector3i(30, 21, 30), 8)
	tf.check(not bool(tiny["ok"]), "a small node budget can fail a distant goal")
	tf.check(int(tiny["nodes"]) <= 8, "node budget is never exceeded")

	# Drops beyond the limit are rejected unless the limit is raised.
	var cliff := _flat_world(2, 20)
	for z in range(2, 8):
		for x in range(2, 8):
			for y in range(21, 25):
				_write(cliff, Vector3i(x, y, z), Blocks.STONE)
	var down := VoxelNavigation.find_path(cliff, Vector3i(4, 25, 4), Vector3i(12, 21, 4), 1500, 3)
	tf.check(not bool(down["ok"]), "navigation refuses drops deeper than three blocks")
	var allowed := VoxelNavigation.find_path(cliff, Vector3i(4, 25, 4), Vector3i(12, 21, 4), 1500, 5)
	tf.check(bool(allowed["ok"]), "raising the drop limit allows the same route")
	var one_way_controller := WanderController.new()
	tf.check(not one_way_controller.has_safe_return(cliff, Vector3i(12, 21, 4), Vector3i(4, 25, 4)), "wander destinations are rejected when a villager cannot return uphill")
	cliff.free()

	tf.check(not bool(VoxelNavigation.find_path(world, start, Vector3i(500, 21, 500))["ok"]), "out-of-world goals fail")

	# A goal inside a wall snaps to a nearby standing cell.
	_write(world, Vector3i(10, 21, 10), Blocks.STONE)
	_write(world, Vector3i(10, 22, 10), Blocks.STONE)
	var snapped := VoxelNavigation.find_path(world, start, Vector3i(10, 21, 10))
	tf.check(bool(snapped["ok"]), "goal inside a wall snaps to a walkable cell")
	tf.check(bool(snapped["snapped"]), "snapping is reported")
	tf.check(world.is_walkable(snapped["goal"]), "snapped goal is walkable")

	# Real generated terrain, not only the flat fixture above.
	var generated := VoxelWorld.new()
	generated.generate(4037556244, 4, 4)
	var terrain_start := VoxelNavigation.cell_of(generated.spawn_position)
	var terrain_goal := terrain_start + Vector3i(8, 0, 5)
	var terrain_path := VoxelNavigation.find_path(generated, terrain_start, terrain_goal)
	tf.check(bool(terrain_path["ok"]), "finds a path on real generated terrain")
	var terrain_walkable := not (terrain_path["path"] as Array).is_empty()
	for cell: Vector3i in terrain_path["path"]:
		if not generated.is_walkable(cell):
			terrain_walkable = false
	tf.check(terrain_walkable, "generated-terrain path stays on walkable cells")
	generated.free()

	world.free()

# ---------------------------------------------------------------------------
# 4. Villager movement states and dynamic edits
# ---------------------------------------------------------------------------

func _villager_state_tests(tf: TestFramework) -> void:
	tf.begin_suite("Villager navigation states")
	var world := _flat_world(2)
	var villager: Villager = VILLAGER_SCENE.instantiate()
	villager._ready()
	villager.setup(world, "villager_test", "Tess", NpcDefinition.sanitize_appearance({}), 3, Vector3i(4, 21, 4))
	villager.position = VoxelNavigation.center_of(Vector3i(4, 21, 4))

	tf.check(villager.move_to_cell(Vector3i(10, 21, 10)), "villager accepts a reachable destination")
	tf.equal(villager.get_state_name(), "wandering", "accepted destination switches to wandering")
	tf.check(villager.path.size() > 0, "villager stores its path")
	tf.check(villager.is_path_valid(), "new path is valid")

	var next_cell: Vector3i = villager.path[0]
	villager.notify_block_changed(next_cell)
	tf.check(not villager.is_path_valid(), "a block edit on the route invalidates the path")
	tf.check(villager._replan_current(), "villager replans once after an edit")
	tf.check(villager.is_path_valid(), "replanning restores a valid path")
	tf.check(villager._replan_current(), "a second replan is allowed")
	tf.check(not villager._replan_current(), "replanning is bounded per destination")
	tf.equal(villager.replan_count, Villager.MAX_REPLANS_PER_GOAL + 1, "replan attempts are counted")

	villager.stop_moving()
	tf.equal(villager.get_state_name(), "idle", "stopping returns to idle")
	tf.equal(villager.path.size(), 0, "stopping clears the path")

	tf.check(not villager.move_to_cell(Vector3i(999, 21, 999)), "unreachable destination is rejected")
	tf.check(String(villager.last_failure) != "", "failed destination records a reason")

	var text := villager.begin_interaction(villager.position + Vector3(0.0, 0.0, 1.0))
	tf.equal(villager.get_state_name(), "interacting", "interaction switches state")
	tf.check(text.length() > 0, "interaction returns dialogue text")
	villager.end_interaction()
	tf.equal(villager.get_state_name(), "idle", "ending interaction returns to idle")

	# Wandering controller makes progress and does not hammer a sealed villager.
	var controller: WanderController = villager.controller
	var requests_before := controller.request_count
	controller.update(villager, 5.0)
	tf.check(controller.request_count > requests_before, "controller picks a destination when idle")
	tf.check(
		villager.get_state_name() == "wandering" or villager.get_state_name() == "idle",
		"controller leaves the villager in a movement state"
	)

	var boxed: Villager = VILLAGER_SCENE.instantiate()
	boxed._ready()
	boxed.setup(world, "villager_boxed", "Milo", NpcDefinition.sanitize_appearance({}), 9, Vector3i(20, 21, 20))
	boxed.position = VoxelNavigation.center_of(Vector3i(20, 21, 20))
	for dir: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
		_write(world, Vector3i(20, 21, 20) + dir, Blocks.STONE)
		_write(world, Vector3i(20, 21, 20) + dir + Vector3i.UP, Blocks.STONE)
	var boxed_controller: WanderController = boxed.controller
	for step in range(40):
		boxed_controller.update(boxed, 0.5)
	tf.check(
		boxed_controller.request_count <= 10,
		"a trapped villager attempts only a few destinations over 20 s (got %d)" % boxed_controller.request_count
	)
	tf.check(boxed.get_state_name() != "interacting", "a trapped villager never enters interaction")

	boxed.free()
	villager.free()
	world.free()

# ---------------------------------------------------------------------------
# 5. NPC persistence
# ---------------------------------------------------------------------------

func _npc_persistence_tests(tf: TestFramework) -> void:
	tf.begin_suite("Villager persistence")
	var world := _flat_world(1)
	var manager := NpcManager.new()
	manager.setup(world)
	manager.spawn_default_villagers()

	var entries := manager.to_save_array()
	tf.equal(entries.size(), 3, "all villagers are serialized")
	tf.equal(SaveManager.validate_npcs(entries), "", "serialized villagers validate")
	var first: Dictionary = entries[0]
	tf.check(first.has("id") and first.has("name") and first.has("position"), "entries store id, name and position")
	tf.check(first.has("appearance"), "entries store appearance")
	tf.check(not entry_contains_node(first), "serialized entries never contain nodes")

	var duplicate: Array = entries.duplicate(true)
	(duplicate[1] as Dictionary)["id"] = (duplicate[0] as Dictionary)["id"]
	tf.check(SaveManager.validate_npcs(duplicate) != "", "duplicate villager ids are rejected")
	var bad_position: Array = entries.duplicate(true)
	(bad_position[0] as Dictionary)["position"] = [INF, 20.0, 20.0]
	tf.check(SaveManager.validate_npcs(bad_position) != "", "non-finite villager positions are rejected")
	tf.check(SaveManager.validate_npcs("nope") != "", "malformed villager lists are rejected")

	var restored_manager := NpcManager.new()
	restored_manager.setup(world)
	restored_manager.apply_save_array(entries)
	tf.equal(restored_manager.get_count(), 3, "saved villagers are restored")
	for index in range(3):
		var original: Villager = manager.npcs[index]
		var saved: Dictionary = entries[index]
		var restored := restored_manager.get_by_id(String(saved["id"]))
		tf.check(restored != null, "restored villager keeps its id")
		if restored != null:
			tf.equal(restored.display_name, original.display_name, "restored villager keeps its name")
			tf.check(
				restored.position.distance_to(original.position) < 2.0,
				"restored villager stands near its saved position"
			)

	# A saved position now buried in terrain must be relocated somewhere safe.
	var buried: Array = entries.duplicate(true)
	(buried[0] as Dictionary)["position"] = [4.0, 10.0, 4.0]
	var relocated := NpcManager.new()
	relocated.setup(world)
	relocated.apply_save_array(buried)
	tf.equal(relocated.get_count(), 3, "every saved villager is restored even when one is buried")
	var relocated_npc := relocated.get_by_id(String((buried[0] as Dictionary)["id"]))
	tf.check(relocated_npc != null, "the buried villager keeps its identity")
	if relocated_npc != null:
		tf.check(
			PlayerSafety.is_safe_standing_position(world, relocated_npc.position, NPC_BODY_SIZE),
			"relocated villager is not inside blocks"
		)

	# Legacy saves have no npcs list: defaults spawn.
	var legacy := NpcManager.new()
	legacy.setup(world)
	legacy.apply_save_array([])
	tf.equal(legacy.get_count(), 3, "saves without villager data spawn the defaults")

	# Full JSON round trip with villager data.
	var path := "user://test_npc_save.json"
	_cleanup([path, path + ".bak", path + ".tmp"])
	var payload := world.to_save_data(world.spawn_position, Vector2.ZERO)
	payload["npcs"] = entries
	payload["format_version"] = WorldConfig.SAVE_VERSION
	tf.equal(SaveManager.validate_payload(payload), "", "payload with villagers validates")
	tf.equal(SaveManager.write_payload(payload, path), "", "world with villagers saves")
	var loaded := SaveManager.load_file(path)
	tf.check(bool(loaded["ok"]), "save with villagers loads")
	if bool(loaded["ok"]):
		var saved_world := VoxelWorld.new()
		tf.equal(saved_world.apply_save_data(loaded["data"]), "", "world part of the save applies")
		var saved_npcs: Array = loaded["data"].get("npcs", [])
		tf.equal(saved_npcs.size(), 3, "villager list survives JSON")
		var reloaded := NpcManager.new()
		reloaded.setup(saved_world)
		reloaded.apply_save_array(saved_npcs)
		tf.equal(reloaded.get_count(), 3, "villagers spawn after a save load")
		tf.check(reloaded.get_by_id("vlg_2") != null, "restored ids are stable")
		reloaded.free()
		saved_world.free()

	# Format 1 (Milestone 1) payloads remain loadable.
	var legacy_payload: Dictionary = world.to_save_data(world.spawn_position, Vector2.ZERO)
	legacy_payload["format_version"] = 1
	legacy_payload.erase("npcs")
	tf.equal(SaveManager.validate_payload(legacy_payload), "", "legacy format 1 saves still validate")
	var legacy_world := VoxelWorld.new()
	tf.equal(legacy_world.apply_save_data(legacy_payload), "", "legacy saves still apply")
	legacy_world.free()

	_cleanup([path, path + ".bak", path + ".tmp"])
	relocated.free()
	legacy.free()
	restored_manager.free()
	manager.free()
	world.free()

func entry_contains_node(entry: Dictionary) -> bool:
	for value: Variant in entry.values():
		if value is Node:
			return true
	return false

# ---------------------------------------------------------------------------
# 6. Dialogue UI
# ---------------------------------------------------------------------------

func _dialogue_tests(tf: TestFramework) -> void:
	tf.begin_suite("Dialogue UI")
	var ui := DialogueUi.new()
	ui._ready()
	tf.check(not ui.is_open, "dialogue starts closed")
	var closed_count := [0]
	ui.closed.connect(func() -> void: closed_count[0] += 1)

	ui.open("vlg_1", "Ada", "The hills are quiet today.")
	tf.check(ui.is_open, "dialogue opens")
	tf.check(ui.visible, "dialogue panel is visible")
	tf.equal(ui.speaker_name, "Ada", "dialogue shows the villager name")
	tf.equal(ui._name_label.text, "Ada", "name label is populated")
	tf.equal(ui._text_label.text, "The hills are quiet today.", "text label is populated")
	ui.set_text("External controller text")
	tf.equal(ui._text_label.text, "External controller text", "external controllers can replace the text")

	ui.close()
	tf.check(not ui.is_open, "dialogue closes")
	tf.check(not ui.visible, "dialogue panel hides")
	tf.equal(closed_count[0], 1, "closing emits the closed signal")
	ui.close()
	tf.equal(closed_count[0], 1, "closing twice is a no-op")
	ui.free()

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

## Builds a world from chunk data only: a flat stone floor with a grass top.
## No rendering nodes and no terrain generation, so tests are fast and exact.
func _empty_world(chunks := 1) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = chunks
	world.chunks_z = chunks
	world.world_seed = 1
	world.chunks.clear()
	for cx in range(chunks):
		for cz in range(chunks):
			world.chunks[Vector2i(cx, cz)] = Chunk.new(Vector2i(cx, cz))
	return world

func _flat_world(chunks := 2, ground_y := 20) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = chunks
	world.chunks_z = chunks
	world.world_seed = 1
	world.chunks.clear()
	for cx in range(chunks):
		for cz in range(chunks):
			var chunk := Chunk.new(Vector2i(cx, cz))
			for y in range(ground_y + 1):
				var block_id := Blocks.GRASS if y == ground_y else Blocks.STONE
				for z in range(WorldConfig.CHUNK_SIZE):
					var layer := y * WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
					for x in range(WorldConfig.CHUNK_SIZE):
						chunk.set_block(Vector3i(x, y, z), block_id)
			chunk.modified = false
			world.chunks[Vector2i(cx, cz)] = chunk
	world.spawn_position = Vector3(8.5, float(ground_y + 1), 8.5)
	return world

## Writes one block directly into chunk data (no mesh rebuild) for test setups.
func _write(world: VoxelWorld, cell: Vector3i, block_id: int) -> void:
	var chunk := world.get_chunk(WorldConfig.world_to_chunk(cell))
	if chunk == null:
		return
	chunk.set_block(WorldConfig.local_from_world(cell), block_id)
	chunk.modified = false

func _cleanup(paths: Array) -> void:
	for path: String in paths:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
