extends Node
## Developer tooling scene integration. Needs a running session, real physics,
## real villagers and a real localhost socket, so it runs from the scene smoke
## test rather than the synchronous data suites.

var tree: SceneTree

func run(tf: TestFramework, main) -> void:
	tree = main.get_tree()
	_console_commands(tf, main)
	await _manual_control(tf, main)
	await _spectator(tf, main)
	await _bridge(tf, main)
	await _water_crossing(tf, main)
	await _simulation_controls(tf, main)

# ---------------------------------------------------------------------------
# Console surface
# ---------------------------------------------------------------------------

func _console_commands(tf: TestFramework, main) -> void:
	tf.begin_suite("Developer console: tooling commands")
	var console = main.dev_console
	for name: String in [
		"npc_list", "npc_status", "npc_actions", "npc_action", "npc_cancel",
		"npc_control", "spectate", "spectate_orbit", "screenshot", "dev_bridge",
	]:
		tf.check(console.registry.has_command(name), "the console registers %s" % name)

	tf.check(console.execute("npc_list").contains("vlg_1"), "npc_list shows villager IDs")
	tf.check(console.execute("npc_actions").contains("gather"), "npc_actions lists gather")
	tf.check(console.execute("npc_actions").contains("stone_pickaxe") == false, "npc_actions lists actions, not recipes")
	tf.check(console.execute("npc_status vlg_1").contains("Controller:"), "npc_status reports the controller")
	tf.check(console.execute("npc_status nobody").begins_with("Error"), "npc_status rejects unknown IDs")
	tf.check(console.execute("npc_action vlg_1 fly").begins_with("Error"), "npc_action rejects unknown actions")
	tf.check(console.execute("npc_action vlg_1").begins_with("Error"), "npc_action reports usage")
	tf.check(console.execute("npc_control vlg_1 maybe").begins_with("Error"), "npc_control requires on or off")
	tf.check(console.execute("npc_cancel nobody").begins_with("Error"), "npc_cancel rejects unknown IDs")
	tf.check(console.execute("spectate nobody").begins_with("Error"), "spectate rejects unknown IDs")
	tf.check(console.execute("spectate_off_typo") .begins_with("Error"), "unknown commands still fail cleanly")
	tf.check(console.execute("dev_bridge status").contains("off"), "the bridge reports itself disabled")
	tf.check(console.execute("screenshot /tmp/escape.png").begins_with("Error"), "screenshots outside the ignored cache are refused")
	var headless_shot: String = console.execute("screenshot")
	tf.check(headless_shot.begins_with("Error") and headless_shot.contains("headless"), "screenshot states that headless renders no frames")

# ---------------------------------------------------------------------------
# Manual control
# ---------------------------------------------------------------------------

func _manual_control(tf: TestFramework, main) -> void:
	tf.begin_suite("Manual NPC control")
	var console = main.dev_console
	var manager = main.npc_manager
	var villager = manager.get_by_id("vlg_1")
	tf.check(villager != null, "vlg_1 exists for manual control")
	if villager == null:
		return
	console.execute("npc_cancel vlg_1")
	var previous: String = villager.controller.controller_id()

	var enabled: String = console.execute("npc_control vlg_1 on")
	tf.check(enabled.contains("manual control"), "npc_control on is accepted")
	tf.equal(villager.controller.controller_id(), NpcManualControl.CONTROLLER_ID, "the manual controller is active")
	tf.check(villager.tasks.manual_control, "the executor knows it is under manual control")
	tf.check(console.execute("npc_status vlg_1").contains("Manual: yes"), "npc_status shows manual control")
	tf.check(console.execute("npc_list").split("vlg_1").size() > 1, "npc_list still lists the villager")

	# Autonomous need handling must not replace the developer's work.
	villager.survival.needs.energy = 4.0
	villager.survival.needs.satiety = 4.0
	for _frame in range(90):
		await tree.physics_frame
	tf.check(villager.tasks.current.is_empty(), "manual control suspends automatic need tasks")

	# Actions run through the real executor and real navigation.
	var goal := VoxelNavigation.snap_to_walkable(main.world, villager.get_cell() + Vector3i(3, 0, 2), 2, 4)
	tf.check(bool(goal["ok"]), "a nearby walkable cell exists for the manual order")
	if bool(goal["ok"]):
		var target: Vector3i = goal["cell"]
		var order: String = console.execute("npc_action vlg_1 move %d %d %d" % [target.x, target.y, target.z])
		tf.check(order.contains("started move"), "npc_action dispatches a move")
		tf.check(not villager.tasks.current.is_empty(), "the villager has a running task")
		var arrived := false
		for _frame in range(900):
			await tree.physics_frame
			if villager.tasks.current.is_empty():
				arrived = true
				break
		tf.check(arrived, "the manually controlled villager finishes the walk")
		tf.equal(villager.get_cell(), target, "the villager stands on the requested cell")
		tf.equal(String(villager.tasks.last_result.get("status", "")), "completed", "the executor reports completion")

	# Cancellation reports the cancelled status and frees the villager.
	var far := VoxelNavigation.snap_to_walkable(main.world, villager.get_cell() + Vector3i(9, 0, 6), 2, 4)
	if bool(far["ok"]):
		var spot: Vector3i = far["cell"]
		console.execute("npc_action vlg_1 move %d %d %d" % [spot.x, spot.y, spot.z])
		for _frame in range(6):
			await tree.physics_frame
		var cancelled: String = console.execute("npc_cancel vlg_1")
		tf.check(cancelled.contains("cancelled"), "npc_cancel reports the cancelled task")
		tf.check(villager.tasks.current.is_empty(), "cancelling clears the active task")
		tf.check(not villager.is_walking() or villager.path.is_empty(), "a cancelled villager stops walking")

	var disabled: String = console.execute("npc_control vlg_1 off")
	tf.check(disabled.contains("automatic control"), "npc_control off is accepted")
	tf.equal(villager.controller.controller_id(), previous, "the previous controller is restored")
	tf.check(not villager.tasks.manual_control, "the executor leaves manual mode")
	tf.check(console.execute("npc_status vlg_1").contains("Manual: no"), "npc_status shows automatic control again")
	villager.survival.needs.energy = 80.0
	villager.survival.needs.satiety = 80.0

# ---------------------------------------------------------------------------
# Spectator camera
# ---------------------------------------------------------------------------

func _spectator(tf: TestFramework, main) -> void:
	tf.begin_suite("Spectator camera")
	var console = main.dev_console
	var spectator = main.npc_spectator
	var player = main.player
	tf.check(spectator != null, "the session owns a spectator controller")
	if spectator == null:
		return
	tf.check(not spectator.is_spectating(), "no spectator target starts the session")
	tf.check(player.get_camera().current, "the player camera is active by default")

	var started: String = console.execute("spectate vlg_1")
	tf.check(started.contains("Spectating"), "spectate starts following a villager")
	tf.check(spectator.is_spectating(), "the spectator reports an active target")
	tf.check(spectator.camera.current, "the spectator camera renders the view")
	tf.check(not player.get_camera().current, "the player camera steps down")
	tf.check(not player.controls_active, "the player cannot walk while spectating")
	tf.equal(String(spectator.status()["npc_id"]), "vlg_1", "the spectator reports its target")

	var villager = main.npc_manager.get_by_id("vlg_1")
	var player_rest: Vector3 = player.global_position
	var villager_rest: Vector3 = villager.global_position
	for _frame in range(90):
		await tree.physics_frame
	tf.check(player.global_position.distance_to(player_rest) < 0.05, "spectating never moves the player")
	var follow_distance: float = spectator.camera.global_position.distance_to(spectator.camera.focus_point())
	tf.check(follow_distance > ThirdPersonCamera.MIN_DISTANCE * 0.5, "the camera keeps distance from its target")
	tf.check(follow_distance <= ThirdPersonCamera.MAX_DISTANCE + 0.1, "the camera stays inside the boom limit")
	tf.check(
		spectator.camera.global_position.distance_to(villager.global_position) < 20.0,
		"the camera stays near the followed villager"
	)
	var camera_block := _block_at(main.world, spectator.camera.global_position)
	tf.check(not Blocks.is_solid(camera_block), "the camera is not inside solid terrain")

	# Hold the target still: a walking villager adds a small follow lag to the
	# distance measurement, which is not what the boom-length check tests.
	console.execute("npc_control vlg_1 on")
	console.execute("npc_cancel vlg_1")
	villager.stop_moving()
	for _frame in range(30):
		await tree.physics_frame
	# Programmatic orbit, as the external bridge uses it.
	console.execute("spectate_orbit 1.2 -0.35 3.0")
	tf.check(absf(spectator.camera.yaw - 1.2) < 0.001, "spectate_orbit applies the yaw")
	tf.check(absf(spectator.camera.pitch + 0.35) < 0.001, "spectate_orbit applies the pitch")
	for _frame in range(30):
		await tree.physics_frame
	var orbit_distance: float = spectator.camera.global_position.distance_to(spectator.camera.focus_point())
	tf.check(orbit_distance <= 3.05, "the requested boom length is honoured (or shortened by terrain)")
	tf.check(not Blocks.is_solid(_block_at(main.world, spectator.camera.global_position)), "an orbited camera stays out of terrain")

	# Looking from below the ground must be pushed back out of it.
	console.execute("spectate_orbit 0.0 0.95 6.0")
	for _frame in range(20):
		await tree.physics_frame
	tf.check(not Blocks.is_solid(_block_at(main.world, spectator.camera.global_position)), "terrain avoidance keeps the lens clear at a steep pitch")
	console.execute("npc_control vlg_1 off")

	# An actor that disappears ends the spectate cleanly.
	var extra: Dictionary = main.npc_manager.spawn_extra(player.global_position + Vector3(2.0, 0.0, 0.0))
	if bool(extra.get("ok", false)):
		var extra_villager: Villager = extra["villager"]
		console.execute("spectate " + extra_villager.npc_id)
		tf.check(spectator.is_spectating(), "spectate switches to another villager")
		main.npc_manager.remove_npc(extra_villager.npc_id)
		await tree.physics_frame
		tf.check(not spectator.is_spectating(), "removing the followed villager ends spectating")
		tf.check(player.get_camera().current, "the player camera returns after a target is removed")

	# Switching targets works, and off restores everything.
	console.execute("spectate vlg_1")
	console.execute("spectate off")
	tf.check(not spectator.is_spectating(), "spectate off ends the follow")
	tf.check(player.get_camera().current, "spectate off restores the player camera")
	tf.check(player.controls_active, "spectate off restores player input")
	tf.check(console.execute("spectate off").contains("Spectator off"), "spectate off is idempotent")
	tf.check(villager_rest.distance_to(villager.global_position) < 12.0, "the followed villager was never teleported")

	# A reload replaces every villager, so the spectator must let go first.
	console.execute("spectate vlg_1")
	var saved: String = console.execute("save")
	tf.check(saved.contains("saved"), "the world saves before the reload check")
	var reloaded: String = console.execute("load")
	tf.check(reloaded.contains("reloaded"), "the world reloads")
	tf.check(not spectator.is_spectating(), "a world reload ends spectating instead of following a freed villager")
	tf.check(player.get_camera().current, "the player camera survives a reload")
	tf.check(main.npc_spectator == spectator and is_instance_valid(spectator), "the spectator object survives a reload")

# ---------------------------------------------------------------------------
# External bridge
# ---------------------------------------------------------------------------

func _bridge(tf: TestFramework, main) -> void:
	tf.begin_suite("External developer bridge")
	var console = main.dev_console
	var bridge = main.dev_bridge
	tf.check(bridge != null, "the session owns a bridge")
	if bridge == null:
		return
	tf.check(not bridge.enabled, "the bridge is disabled by default")
	tf.check(not bool(bridge.handle_request({"command": "npc_list"})["ok"]), "a disabled bridge refuses requests")

	var started: String = console.execute("dev_bridge on")
	tf.check(started.contains("listening"), "dev_bridge on starts the listener")
	tf.check(bridge.enabled, "the bridge reports itself enabled")
	tf.equal(String(bridge.status()["host"]), "127.0.0.1", "the listener is bound to localhost")
	var token: String = bridge.token
	tf.check(token.length() >= 32, "a session token is minted")

	tf.check(not bool(bridge.handle_request({"command": "npc_list"})["ok"]), "requests without a token are rejected")
	tf.check(not bool(bridge.handle_request({"token": "0".repeat(token.length()), "command": "npc_list"})["ok"]), "wrong tokens are rejected")
	tf.check(String(bridge.handle_request({"token": token, "command": "npc_list"})["error"]) == "", "the session token is accepted")
	tf.check(not bool(bridge.handle_request({"token": token, "command": "dev_bridge off"})["ok"]), "bridge control is not exposed externally")
	tf.check(not bool(bridge.handle_request({"token": token, "command": "load"})["ok"]), "world loading is not exposed externally")
	tf.check(not bool(bridge.handle_request({"token": token, "command": "os.execute('ls')"})["ok"]), "arbitrary text is not a command")
	tf.check(not bool(bridge.handle_request({"token": token, "command": "npc_action vlg_1 fly"})["ok"]), "invalid actions are refused through the bridge too")
	tf.check(not bool(bridge.handle_request("npc_list")["ok"]), "non-object requests are refused")

	var listed: Dictionary = bridge.handle_request({"token": token, "command": "npc_list"})
	tf.check(bool(listed["ok"]), "npc_list runs through the bridge")
	tf.check((listed["data"] as Dictionary).has("villagers"), "npc_list returns structured data")
	var pinged: Dictionary = bridge.handle_request({"token": token, "op": "ping"})
	tf.check(bool(pinged.get("pong", false)), "ping answers")
	var status: Dictionary = bridge.handle_request({"token": token, "op": "status"})
	tf.check(bool(status["ok"]) and (status.get("game", {}) as Dictionary).has("villagers"), "status returns the game snapshot")
	var profiled: Dictionary = bridge.handle_request({"token": token, "command": "profile report"})
	tf.check(bool(profiled["ok"]) and String(profiled["output"]).contains("Profiling"), "profiler commands are reachable")
	var refused_shot: Dictionary = bridge.handle_request({"token": token, "op": "screenshot", "path": "/tmp/escape.png"})
	tf.check(not bool(refused_shot["ok"]), "the bridge refuses screenshots outside the ignored cache")

	# One real localhost round trip, exactly like the Python client.
	var peer := StreamPeerTCP.new()
	var connect_error: int = peer.connect_to_host("127.0.0.1", bridge.port)
	tf.equal(connect_error, OK, "a client can open the bridge socket")
	var connected := false
	for _frame in range(120):
		peer.poll()
		if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			connected = true
			break
		await tree.process_frame
	tf.check(connected, "the socket connects")
	if connected:
		var request := JSON.stringify({"token": token, "command": "npc_list", "request_id": "test-1"}) + "\n"
		peer.put_data(request.to_utf8_buffer())
		var received := ""
		for _frame in range(240):
			await tree.process_frame
			peer.poll()
			var available: int = peer.get_available_bytes()
			if available > 0:
				var chunk: Array = peer.get_partial_data(available)
				received += (chunk[1] as PackedByteArray).get_string_from_utf8()
				if received.contains("\n"):
					break
		tf.check(received.contains("villagers"), "the bridge answers over a real localhost socket")
		tf.check(received.contains("test-1"), "the request identifier is echoed back")
		peer.disconnect_from_host()
	peer.poll()
	await tree.process_frame

	console.execute("dev_bridge off")
	tf.check(not bridge.enabled, "dev_bridge off stops the listener")
	tf.check(not bool(bridge.handle_request({"token": token, "command": "npc_list"})["ok"]), "a stopped bridge refuses requests")

# ---------------------------------------------------------------------------
# End-to-end: a developer order that swims a villager across water and back
# ---------------------------------------------------------------------------

func _water_crossing(tf: TestFramework, main) -> void:
	tf.begin_suite("Developer order across water")
	var console = main.dev_console
	var world: VoxelWorld = main.world
	var crossing := _carve_channel(world)
	tf.check(bool(crossing["ok"]), "a swimmable channel is prepared%s" % (
		"" if bool(crossing["ok"]) else " (" + String(crossing.get("error", "")) + ")"
	))
	if not bool(crossing["ok"]):
		return
	var start: Vector3i = crossing["start"]
	var far: Vector3i = crossing["far"]
	var swim_cells: int = int(crossing["water"])
	tf.check(world.is_walkable(start), "the near bank is a standing cell")
	tf.check(world.is_walkable(far), "the far bank is a standing cell")
	tf.check(swim_cells >= 3, "the route crosses three or more deep-water cells (%d)" % swim_cells)

	var spawn := Vector3(float(start.x) + 0.5, float(start.y), float(start.z) + 0.5)
	var entry := {
		"id": "swimmer",
		"name": "Swimmer",
		"appearance": {},
		"greeting": "Testing the water.",
		"responses": ["Still testing."],
	}
	var villager: Villager = main.npc_manager.spawn_villager(entry, spawn)
	tf.check(villager != null, "a test villager spawns on the bank")
	if villager == null:
		return
	# Place it exactly on the near bank so the route is the carved one.
	villager.global_position = Vector3(float(start.x) + 0.5, float(start.y), float(start.z) + 0.5)
	await tree.physics_frame
	tf.equal(villager.get_cell(), start, "the test villager starts on the near bank")
	tf.check(console.execute("npc_control swimmer on").contains("manual control"), "the swimmer is under manual control")

	var order: String = console.execute("npc_action swimmer move %d %d %d" % [far.x, far.y, far.z])
	tf.check(order.contains("started move"), "the crossing order is accepted")
	var swam := false
	var reached_far := false
	var max_depth := 0
	for _frame in range(900):
		await tree.physics_frame
		if villager.swimming:
			swam = true
			max_depth = maxi(max_depth, villager.swim_depth)
		if villager.get_cell() == far and villager.tasks.current.is_empty():
			reached_far = true
			break
	tf.check(swam, "the villager physically swims the ordered route")
	tf.check(max_depth >= 2, "the swim happens in deep water (depth %d)" % max_depth)
	tf.check(reached_far, "the villager reaches the far bank (%d water cells crossed)" % swim_cells)
	tf.check(not villager.swimming, "the villager stops swimming on land")
	tf.equal(villager.get_cell(), far, "the villager finishes on the ordered cell")

	var back: String = console.execute("npc_action swimmer move %d %d %d" % [start.x, start.y, start.z])
	tf.check(back.contains("started move"), "the return order is accepted")
	var returned := false
	for _frame in range(900):
		await tree.physics_frame
		if villager.get_cell() == start and villager.tasks.current.is_empty():
			returned = true
			break
	tf.check(returned, "the villager returns to the starting bank")
	tf.check(not villager.swimming, "the returning villager is on dry land")
	var result: Dictionary = villager.tasks.last_result
	tf.equal(String(result.get("status", "")), "completed", "both developer orders complete through the executor")
	tf.equal(String(result.get("action", "")), "move", "the reported action is the ordered move")

	# The same villager still responds to an ordinary executor action.
	console.execute("npc_control swimmer off")
	tf.check(not villager.tasks.manual_control, "manual control is released at the end of the scenario")
	main.npc_manager.remove_npc("swimmer")
	tf.check(main.npc_manager.get_by_id("swimmer") == null, "the test villager is removed again")

func _simulation_controls(tf: TestFramework, main) -> void:
	tf.begin_suite("Developer simulation controls")
	var console = main.dev_console
	var world: VoxelWorld = main.world
	for name: String in ["farm_info", "farm_stats", "crop_list", "sim_speed", "time_advance"]:
		tf.check(console.registry.has_command(name), "the console registers %s" % name)
	var listed: Variant = JSON.parse_string(console.execute("crop_list"))
	tf.check(listed is Dictionary and (listed as Dictionary).size() == 5, "crop_list reports five crops")
	var stats: Variant = JSON.parse_string(console.execute("farm_stats"))
	tf.check(stats is Dictionary and (stats as Dictionary).has("plots"), "farm_stats returns structured plot counts")

	# A farmland cell can be inspected without settling or mutating its growth.
	var cell := Vector3i(8, 20, 8)
	for y in range(18, 26):
		if world.get_block(Vector3i(8, y - 1, 8)) != Blocks.AIR and world.get_block(Vector3i(8, y, 8)) == Blocks.AIR:
			cell = Vector3i(8, y - 1, 8)
			break
	world.set_block(cell, Blocks.FARMLAND)
	var info: Variant = JSON.parse_string(console.execute("farm_info %d %d %d" % [cell.x, cell.y, cell.z]))
	tf.check(info is Dictionary and (info as Dictionary).get("crop", "x") == "", "farm_info describes the empty plot")

	tf.check(console.execute("sim_speed 3").begins_with("Error"), "unsupported speeds are refused")
	tf.check(console.execute("sim_speed 4").contains("4"), "sim_speed 4 is accepted")
	tf.equal(world.sim_speed, 4, "the world records the requested speed")
	var clock_before := world.clock.total_minutes
	var energy_before: float = main.player.survival.needs.energy
	var position_before: Vector3 = main.player.global_position
	for _i in range(10):
		await tree.physics_frame
	tf.check(world.clock.total_minutes > clock_before, "the clock advances during observation")
	tf.check(world.last_sim_steps > 1, "several bounded steps run per frame")
	tf.check(absf(main.player.survival.needs.energy - energy_before) < 0.01,
		"the stationary player does not lose survival resources")
	tf.check(main.player.global_position.distance_to(position_before) < 0.05,
		"the stationary player does not move")

	var before_minutes := world.clock.total_minutes
	var before_active := world.clock.active_seconds
	tf.check(not console.execute("time_advance 1d").begins_with("Error"), "time_advance 1d is accepted")
	tf.equal(int(world.clock.total_minutes - before_minutes), int(SimulationClock.DAY_MINUTES),
		"a day advances the calendar exactly once")
	tf.check(absf(world.clock.active_seconds - before_active) < 0.01,
		"calendar jumps leave real-time observation clocks unchanged")
	tf.check(not console.execute("time_advance 3d").begins_with("Error"), "multi-day calendar jumps stay bounded")
	tf.check(console.execute("time_advance 999d").begins_with("Error"), "calendar jumps beyond 365 days are refused")
	tf.check(console.execute("sim_speed reset").contains("1"), "sim_speed reset returns to 1x")
	tf.equal(world.sim_speed, 1, "normal speed is restored")

## Carves a deterministic three-block-deep river across the whole world so the
## scenario does not depend on whether this seed generated a deep lake, and so a
## route cannot simply walk around the water.
func _carve_channel(world: VoxelWorld) -> Dictionary:
	var base := Vector3i(floori(world.spawn_position.x), int(world.spawn_position.y), floori(world.spawn_position.z))
	var width: int = world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth: int = world.chunks_z * WorldConfig.CHUNK_SIZE
	# The water suite carves a boat pool around (34, 21, 34) in this same world,
	# so the river band must not run through those columns.
	var reserved_x_min := 28
	var reserved_x_max := 40
	for offset: int in [-26, -20, 20, 26, -14, 14, 0]:
		var origin_x := base.x + offset
		if origin_x - 2 < 1 or origin_x + 8 >= width - 1:
			continue
		if origin_x - 2 <= reserved_x_max and origin_x + 8 >= reserved_x_min:
			continue
		return _carve_river(world, Vector3i(origin_x, base.y, base.z), depth)
	return {"ok": false, "error": "no clear ten-block lane near the spawn point"}

func _carve_river(world: VoxelWorld, origin: Vector3i, depth: int) -> Dictionary:
	var y := origin.y
	var channel_start := origin.x + 3
	var channel_end := origin.x + 7
	var edits: Array = []
	for z in range(1, depth - 1):
		for x in range(origin.x - 2, origin.x + 9):
			var over_water := x >= channel_start and x <= channel_end
			for dy in range(-4, 3):
				var block := Blocks.AIR
				if dy == -4:
					block = Blocks.STONE
				elif dy >= -3 and dy <= -1:
					block = Blocks.SPRING if over_water else (Blocks.GRASS if dy == -1 else Blocks.STONE)
				edits.append({"position": Vector3i(x, y + dy, z), "block": block})
		# Natural trees are protected identities: overwriting a marker rejects the
	# whole batch. Clearing to AIR is the legal felling path and collapses the
	# marker column, so clear the lane first and then carve it.
	var clear_edits: Array = []
	for edit: Dictionary in edits:
		clear_edits.append({"position": edit["position"], "block": Blocks.AIR})
	world.set_blocks(clear_edits)
	if not world.set_blocks(edits):
		return {"ok": false, "error": "the river edits were rejected"}

	var start := Vector3i(origin.x + 1, y, origin.z)
	var far := Vector3i(origin.x + 8, y, origin.z)
	if not world.is_walkable(start) or not world.is_walkable(far):
		return {"ok": false, "error": "the carved banks are not walkable"}
	var route := VoxelNavigation.find_path(world, start, far)
	if not bool(route["ok"]):
		return {"ok": false, "error": "the executor cannot route across the carved river"}
	var water_steps := 0
	var deep_steps := 0
	for step: Vector3i in route["path"]:
		if not VoxelNavigation.is_water_node(world, step):
			continue
		water_steps += 1
		if VoxelNavigation.water_depth(world, step) >= 2:
			deep_steps += 1
	if deep_steps < 3:
		return {"ok": false, "error": "the route does not cross deep water"}
	return {"ok": true, "start": start, "far": far, "water": water_steps}

func _block_at(world: VoxelWorld, position: Vector3) -> int:
	return world.get_block(Vector3i(floori(position.x), floori(position.y), floori(position.z)))
