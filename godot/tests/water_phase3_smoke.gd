extends Node
## Phase 3 physics integration. These checks need a running scene tree, real
## collision bodies and real CharacterBody3D motion, so they run from the scene
## smoke test rather than the synchronous data suites.

const POOL_CENTER := Vector3i(34, 21, 34)

var tree: SceneTree

func run(tf: TestFramework, main) -> void:
	tree = main.get_tree()
	await _boat_lifecycle(tf, main)
	await _npc_water_crossing(tf)
	await _shallow_wading(tf)
	await _raised_shallow_bank(tf)

# ---------------------------------------------------------------------------
# Boat lifecycle with the real player
# ---------------------------------------------------------------------------

## Builds a small supported pool out of real terrain so placement, boarding and
## collision all go through the normal world API.
func _build_pool(world: VoxelWorld) -> Vector3i:
	for x in range(POOL_CENTER.x - 4, POOL_CENTER.x + 5):
		for z in range(POOL_CENTER.z - 4, POOL_CENTER.z + 5):
			var chunk: Chunk = world.chunks.get(WorldConfig.world_to_chunk(Vector3i(x, POOL_CENTER.y, z)))
			if chunk == null:
				continue
			chunk.set_block(WorldConfig.local_from_world(Vector3i(x, POOL_CENTER.y - 1, z)), Blocks.STONE)
			chunk.set_block(WorldConfig.local_from_world(Vector3i(x, POOL_CENTER.y, z)), Blocks.SPRING)
			for y in range(POOL_CENTER.y + 1, POOL_CENTER.y + 6):
				chunk.set_block(WorldConfig.local_from_world(Vector3i(x, y, z)), Blocks.AIR)
	world.rebuild_all()
	return Vector3i(POOL_CENTER.x, POOL_CENTER.y + 1, POOL_CENTER.z)

func _boat_lifecycle(tf: TestFramework, main) -> void:
	tf.begin_suite("Boat boarding, standing and dismounting")
	var world: VoxelWorld = main.world
	var player: Player = main.player
	var cell := _build_pool(world)
	tf.check(bool(Boat.can_place_at(world, cell)["ok"]), "a supported pool accepts a boat")
	tf.check(world.place_boat(cell, 0.0), "the boat item places a boat")
	var boat: Boat = world.boats[world.boats.size() - 1] if not world.boats.is_empty() else null
	tf.check(boat != null, "the placed boat is registered")
	if boat == null:
		return

	player.set_controls_enabled(true)
	player.set_mouse_captured(true)
	player.teleport_to(Vector3(float(cell.x) + 0.5, float(cell.y), float(cell.z) + 2.5))
	await tree.physics_frame
	tf.equal(player.board_boat(boat), "", "the player boards an unoccupied boat")
	tf.check(player.is_in_boat() and not player.is_standing_in_boat(), "boarding seats the player at the oars")
	tf.equal(boat.occupied_by, player, "the boat records its occupant")
	await tree.physics_frame

	# Standing up restores the capsule so the deck can carry the player.
	tf.equal(player.stand_in_boat(), "", "the player stands up inside the boat")
	tf.check(player.is_standing_in_boat(), "the boat records the standing state")
	tf.equal(boat.seated, false, "standing stops rowing")
	await tree.physics_frame
	var deck_y := boat.global_position.y + Boat.DECK_TOP
	tf.check(player.global_position.y >= deck_y - 0.05, "the player starts on the deck surface")
	for _i in range(20):
		await tree.physics_frame
	tf.check(player.global_position.y >= deck_y - 0.10, "the deck supports the player instead of letting them fall through")
	tf.check(boat.is_floating(), "the boat stays afloat with a standing player")

	# Rowing again, then stepping off.
	tf.equal(player.sit_in_boat(), "", "the player sits back down and resumes rowing")
	await tree.physics_frame
	tf.check(boat.seated, "sitting restores the rowing state")
	tf.check(absf(player.global_position.y - boat.seat_position().y) < 0.05, "the seated player rides the seat")
	var before_move := player.global_position
	Input.action_press("move_forward")
	for _i in range(30):
		await tree.physics_frame
	Input.action_release("move_forward")
	tf.check(player.global_position.distance_to(before_move) > 0.05, "the rowing player travels with the boat")
	for _i in range(40):
		await tree.physics_frame
	tf.check(boat.position.y < POOL_CENTER.y + 1.5, "the boat stays near the water surface while rowing")

	tf.equal(player.leave_boat(), "", "the player steps off the boat")
	tf.check(player.boat == null, "the player is no longer attached")
	tf.equal(boat.occupied_by, null, "the boat is free to be boarded again")
	tf.check(not PlayerSafety.is_body_blocked(world, player.global_position, player.get_body_size()), "the player lands somewhere safe")
	await tree.physics_frame
	var after_exit := boat.position.y
	for _i in range(20):
		await tree.physics_frame
	tf.check(absf(boat.position.y - after_exit) < 0.15, "the empty boat does not sink after the player leaves")
	tf.check(boat.is_floating(), "the empty boat stays afloat")

	# Save and reload while standing on the deck.
	tf.equal(player.board_boat(boat), "", "the player boards again")
	player.stand_in_boat()
	await tree.physics_frame
	var boat_id := boat.boat_id
	var payload := world.to_save_data(player.global_position, player.get_look_angles(), player.survival, player.survival_mode, player.crouched)
	payload.player.aboard_boat = boat_id
	payload.player.aboard_standing = true
	tf.equal(SaveManager.validate_payload(payload), "", "a save while standing aboard validates")
	var apply_error := world.apply_save_data(payload)
	tf.equal(apply_error, "", "the world reloads the saved state")
	main._restore_actors(payload)
	var reloaded := world.get_boat(boat_id)
	tf.check(reloaded != null, "the reloaded boat exists")
	tf.check(player.is_in_boat(), "the reloaded player is aboard the saved boat")
	tf.equal(player.boat, reloaded, "the reloaded player is attached to the restored boat entity")
	tf.check(player.is_standing_in_boat(), "the reloaded player keeps the standing state")
	var reload_y := player.global_position.y
	for _i in range(6):
		await tree.physics_frame
	tf.check(player.is_in_boat(), "the attachment survives the first frames after a load")
	if reloaded != null:
		tf.check(absf(reload_y - (reloaded.global_position.y + Boat.DECK_TOP)) < 0.2, "the reloaded player starts on the deck")
		tf.check(player.global_position.y >= reloaded.global_position.y + Boat.DECK_TOP - 0.1, "the deck still supports the reloaded player")
	tf.equal(world.boats.size(), 1, "loading does not duplicate the boat")
	tf.equal(player.leave_boat(), "", "the player can still leave after a reload")

	# A save made while rowing restores the rowing seat, not the deck.
	tf.equal(player.board_boat(world.get_boat(boat_id)), "", "the player boards after the reload")
	var seated_payload := world.to_save_data(player.global_position, player.get_look_angles(), player.survival, player.survival_mode, player.crouched)
	seated_payload.player.aboard_boat = boat_id
	tf.equal(SaveManager.validate_payload(seated_payload), "", "a save while rowing validates")
	tf.equal(world.apply_save_data(seated_payload), "", "the world reloads a rowing save")
	main._restore_actors(seated_payload)
	tf.check(player.is_in_boat() and not player.is_standing_in_boat(), "a rowing save reloads at the oars")
	tf.equal(player.leave_boat(), "", "the reloaded rower can step off")

	# Recovery of an unoccupied boat leaves one ground item.
	var current := world.get_boat(boat_id)
	tf.check(current != null, "the restored boat is still addressable")
	if current != null:
		tf.check(world.remove_boat(current), "an unoccupied boat is recoverable")
		tf.equal(world.boats.size(), 0, "the recovered boat leaves no entity behind")

# ---------------------------------------------------------------------------
# NPC water crossing
# ---------------------------------------------------------------------------

## Flat land with a full-width three-block-deep channel. Land and the water
## surface are both at feet height 12, so only the swimming state changes.
func _build_crossing_world(depth := 3, raised_far_bank := false) -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = 2
	world.chunks_z = 2
	world.generation_version = WorldGenerator.GENERATION_VERSION
	var chunks: Dictionary = {}
	for x in range(2):
		for z in range(2):
			var chunk := Chunk.new(Vector2i(x, z))
			chunks[Vector2i(x, z)] = chunk
	world.chunks = chunks
	for x in range(32):
		for z in range(32):
			for y in range(12):
				var id := Blocks.STONE
				if y == 11:
					id = Blocks.GRASS
				if x >= 12 and x <= 19 and y >= 12 - depth:
					id = Blocks.SPRING
				_put(chunk_at(chunks, x, z), x, y, z, id)
		if raised_far_bank and x >= 20:
			for z in range(32):
				_put(chunk_at(chunks, x, z), x, 12, z, Blocks.STONE)
	world.spawn_position = Vector3(4.5, 12.0, 16.5)
	tree.root.add_child(world)
	world._create_chunk_nodes()
	world.rebuild_all()
	return world

func chunk_at(chunks: Dictionary, x: int, z: int) -> Chunk:
	return chunks[Vector2i(x / WorldConfig.CHUNK_SIZE, z / WorldConfig.CHUNK_SIZE)]

func _put(chunk: Chunk, x: int, y: int, z: int, id: int) -> void:
	chunk.set_block(Vector3i(x % WorldConfig.CHUNK_SIZE, y, z % WorldConfig.CHUNK_SIZE), id)

func _npc_water_crossing(tf: TestFramework) -> void:
	tf.begin_suite("NPC cross-lake resource route")
	var world := _build_crossing_world()
	tf.check(world.is_walkable(Vector3i(4, 12, 16)), "the starting bank is walkable")
	tf.check(VoxelNavigation.is_water_node(world, Vector3i(15, 12, 16)), "the channel surface is a water node")
	tf.check(not world.is_walkable(Vector3i(15, 12, 16)), "the channel is not a standing cell")

	var start := Vector3i(4, 12, 16)
	var goal := Vector3i(28, 12, 16)
	var route := VoxelNavigation.find_path(world, start, goal)
	tf.check(bool(route["ok"]), "a land-to-land route across the lake exists")
	var water_steps := 0
	for step: Vector3i in route["path"]:
		if VoxelNavigation.is_water_node(world, step):
			water_steps += 1
	tf.check(water_steps >= 4, "the route contains the swim segment (%d nodes)" % water_steps)

	var villager = preload("res://scenes/villager.tscn").instantiate()
	world.add_child(villager)
	villager.setup(world, "crosser", "Crosser", {}, 5, start)
	villager.set_controller(null)
	villager.global_position = Vector3(float(start.x) + 0.5, float(start.y), float(start.z) + 0.5)
	await tree.physics_frame
	tf.check(villager.move_to_cell(goal), "the villager accepts the cross-lake destination")

	var swam := false
	var was_swimming := false
	var swim_flips := 0
	var swim_pose := 0.0
	var arm_samples: Array[float] = []
	var max_x: float = villager.global_position.x
	var arrived := false
	for _i in range(2400):
		await tree.physics_frame
		max_x = maxf(max_x, villager.global_position.x)
		if villager.swimming != was_swimming:
			swim_flips += 1
			was_swimming = villager.swimming
		if villager.swimming:
			swam = true
			swim_pose = maxf(swim_pose, villager.model._swim_weight)
			if arm_samples.size() < 12 and _i % 7 == 0:
				arm_samples.append(villager.model._arm_left.rotation.x)
		if villager.get_cell() == goal and villager.get_state_name() == "idle":
			arrived = true
			break
		if villager.get_state_name() == "blocked":
			break

	tf.check(swam, "the villager enters the water voluntarily")
	tf.check(swim_pose > 0.5, "the swimming pose reaches the model while crossing (%.2f)" % swim_pose)
	tf.check(arm_samples.size() >= 2 and absf(arm_samples[arm_samples.size() - 1] - arm_samples[0]) > 0.02, "the swim animation advances while crossing")
	tf.check(max_x > 20.0, "the villager physically swims across the channel (reached x=%.1f)" % max_x)
	tf.check(arrived, "the villager finishes the crossing on the far bank")
	tf.check(absf(villager.global_position.y - 12.0) < 0.3, "the villager ends at land height (y=%.2f)" % villager.global_position.y)
	tf.check(not villager.swimming, "the villager stops swimming after leaving the water")
	tf.check(swim_flips <= 2, "the swim state enters and exits once, without oscillation (flips %d)" % swim_flips)
	for _i in range(30):
		await tree.physics_frame
	tf.check(villager.model._swim_weight < 0.6, "the swim pose blends out on land")

	# A terrain edit on the route forces a bounded replan instead of a stall.
	tf.check(villager.move_to_cell(start), "the villager accepts the return destination")
	# Return routes are queued through the shared scheduler, so wait for the
	# result instead of assuming a synchronous path.
	for _i in range(240):
		if villager.get_remaining_path().size() > 0:
			break
		await tree.physics_frame
	tf.check(villager.is_walking() and villager.get_remaining_path().size() > 0, "the return route is under way")
	var ahead: Array[Vector3i] = villager.get_remaining_path()
	if ahead.size() > 2:
		world.set_block(ahead[2] + Vector3i.UP, Blocks.STONE)
		villager.notify_block_changed(ahead[2] + Vector3i.UP)
		for _i in range(30):
			await tree.physics_frame
		tf.check(villager.is_path_valid() or villager.get_state_name() != "wandering", "a blocked route is replanned or abandoned")

	tree.root.remove_child(world)
	world.free()

## Shallow water is waded with buoyancy, not repeated step jumps. The old code
## tied buoyancy to the swim state, so a villager sank into a one-block channel
## and then hopped at every water waypoint (~65 impulses per crossing).
func _shallow_wading(tf: TestFramework) -> void:
	for depth in [1, 2]:
		tf.begin_suite("NPC wade through %d-block water" % depth)
		var world := _build_crossing_world(depth)
		var start := Vector3i(4, 12, 16)
		var goal := Vector3i(28, 12, 16)
		var villager = preload("res://scenes/villager.tscn").instantiate()
		world.add_child(villager)
		villager.setup(world, "wader_%d" % depth, "Wader", {}, 5, start)
		villager.set_controller(null)
		villager.global_position = Vector3(float(start.x) + 0.5, float(start.y), float(start.z) + 0.5)
		await tree.physics_frame
		tf.check(villager.move_to_cell(goal), "the villager accepts the crossing")
		var jumps := 0
		var swim_frames := 0
		var max_y: float = villager.global_position.y
		var arrived := false
		for _i in range(1800):
			await tree.physics_frame
			var vy := float(villager.get("velocity").y)
			if vy > 3.0:
				jumps += 1
			if villager.swimming:
				swim_frames += 1
			max_y = maxf(max_y, villager.global_position.y)
			if villager.get_cell() == goal and villager.get_state_name() == "idle":
				arrived = true
				break
			if villager.get_state_name() == "blocked":
				break
		tf.equal(jumps, 0, "no step-jump impulse is used while wading")
		tf.equal(swim_frames, 0, "shallow water keeps the walking pose")
		tf.check(max_y < 12.45, "the body stays at the water surface (max y %.2f)" % max_y)
		tf.check(arrived, "the villager reaches the far bank")
		tf.check(not villager.swimming, "the villager is dry after leaving the water")
		tree.root.remove_child(world)
		world.free()

## A shallow channel can meet a bank one voxel above the water surface. This is
## the owner-reported irregular shoreline case: buoyancy must not cancel the
## single hop required to get out of the wading water.
func _raised_shallow_bank(tf: TestFramework) -> void:
	tf.begin_suite("NPC shallow-water exit onto a raised irregular bank")
	var world := _build_crossing_world(1, true)
	var start := Vector3i(4, 12, 16)
	var goal := Vector3i(28, 13, 16)
	var villager = preload("res://scenes/villager.tscn").instantiate()
	world.add_child(villager)
	villager.setup(world, "raised_bank_wader", "Bank wader", {}, 17, start)
	villager.set_controller(null)
	villager.global_position = VoxelNavigation.center_of(start)
	await tree.physics_frame
	tf.check(villager.move_to_cell(goal), "the raised far bank has a reachable route")
	var arrived := false
	for _i in range(1500):
		await tree.physics_frame
		if villager.get_cell() == goal and villager.get_state_name() == "idle":
			arrived = true
			break
		if villager.get_state_name() == "blocked":
			break
	tf.check(arrived, "the villager physically wades across and climbs the raised bank before timeout (state %s, cell %s, failure %s)" % [villager.get_state_name(), villager.get_cell(), villager.last_failure])
	tf.check(not villager.swimming, "shallow-water bank exit ends in the walking state")
	tree.root.remove_child(world)
	world.free()
