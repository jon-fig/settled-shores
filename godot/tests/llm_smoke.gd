extends RefCounted
## Milestone 6.0 scene verification.
##
## A mock model instructs Ada to gather a log through the real controller,
## observation builder, A* navigation, harvest action and inventory transaction.
## A second mock decision replies to a T-key player message, then gathers a log.

var _main: Node
var _tree: SceneTree
var _world: VoxelWorld
var _manager: NpcManager
var _player: Player
var _ada: Villager
var _tf: TestFramework

func run(tf: TestFramework, main: Node) -> void:
	_main = main
	_tf = tf
	_tree = main.get_tree()
	tf.begin_suite("LLM villager scene integration")
	main.start_new_game(9090)
	await _frames(2)
	_world = main.world
	_manager = main.npc_manager
	_player = main.player
	var ai_snapshot: Dictionary = main._ai_snapshot()
	_tf.check((ai_snapshot.get("credentials", {}) as Dictionary).has("gemini"),
		"AI settings expose Gemini credential availability")
	_ada = _manager.get_by_id("vlg_1")
	if _ada == null or _world == null:
		tf.check(false, "Ada and a world are available for the LLM scene test")
		return
	for npc: Villager in _manager.npcs:
		npc.stop_moving()

	_manager.llm.configure("mock", "mock-model", true)
	_manager.llm.min_decision_interval = 0.0
	_manager.llm.scheduler.requests_per_minute = 60
	_manager.llm.scheduler.tokens_per_minute = 500000
	_manager.social.speech_cooldown_seconds = 0.0
	_manager.social.player_cooldown_seconds = 0.0
	_measure_observation()
	await _mock_gather()
	await _mock_chat()
	_deterministic_others()
	await _measure_pending_frame()
	_manager.set_controller_mode("vlg_1", "local")
	_manager.llm.set_enabled(false)

func _mock_gather() -> void:
	var target := _find_harvest_site()
	if target.is_empty():
		_tf.check(false, "a reachable trunk exists for the end-to-end gather test")
		return
	var start_cell := _find_approach(target.stand, target.cell)
	_place_ada(start_cell)
	_clear_competing_wood(start_cell, target.cell)
	var start_position := _ada.get_world_position()
	_manager.set_controller_mode("vlg_1", "llm")
	var controller := _ada.controller as LlmVillagerController
	controller._needs_decision = true
	controller._next_allowed = 0.0
	var mock := _manager.llm.provider as MockLlmProvider
	mock.clear()
	mock.enqueue_decision({"action": "gather", "resource": "wood", "quantity": 1, "intent": "Collect wood."})
	for _index in range(8):
		mock.enqueue_decision({"action": "wait"})
	var before := _ada.survival.inventory.count("log")
	var frames := 0
	while frames < 900 and not _task_completed():
		await _tree.physics_frame
		frames += 1
		if not _ada.tasks.current.is_empty() and frames == 3:
			_manager.llm.min_decision_interval = 5.0
	_tf.check(frames < 900, "Ada completed the mock gather task in bounded time")
	_tf.equal(_ada.tasks.last_result.get("status", ""), "completed", "the real task executor reports completion")
	_tf.check(_ada.survival.inventory.count("log") > before, "harvesting credited Ada's real inventory")
	print("  info Ada gather start=%s final=%s task=%s" % [
		str(start_position), str(_ada.get_world_position()), JSON.stringify(_ada.tasks.last_result),
	])
	_tf.check(start_position.distance_to(VoxelNavigation.center_of(target.stand)) >= 2.0, "Ada starts away from the resource")
	_tf.check(_ada.get_world_position().distance_to(start_position) >= 1.0, "Ada walked through actual voxel terrain")
	# Resource search can choose another valid face of the same tree on biome slopes.
	var executed_stand: Vector3i = _ada.tasks.last_result.get("diagnostics", {}).get("stand", target.stand)
	_tf.check(_ada.get_world_position().distance_to(VoxelNavigation.center_of(executed_stand)) < 2.0, "Ada reached the executor-selected interaction position")
	var observation := String(_manager.llm.state_for("vlg_1").observation)
	_tf.check(observation.contains("\"status\":\"completed\""), "the next observation includes the task outcome")

func _mock_chat() -> void:
	var target := _find_harvest_site()
	if target.is_empty():
		_tf.check(false, "a second reachable trunk exists for the chat test")
		return
	# Reset the per-actor session cleanly, then attach a fresh LLM controller.
	_manager.set_controller_mode("vlg_1", "local")
	_manager.llm.reset_session()
	_manager.llm.configure("mock", "mock-model", true)
	_manager.llm.min_decision_interval = 0.0
	_manager.llm.scheduler.requests_per_minute = 60
	_manager.llm.scheduler.tokens_per_minute = 500000
	var start_cell := _find_approach(target.stand, target.cell)
	_place_ada(start_cell)
	_clear_competing_wood(start_cell, target.cell)
	var player_spot := _safe_near(_ada.get_cell())
	if player_spot == Vector3.ZERO:
		player_spot = VoxelNavigation.center_of(target.stand)
	_player.apply_saved_transform(player_spot, [0.0, 0.0])
	_player.set_controls_enabled(true)
	_player.set_mouse_captured(true)
	var mock := _manager.llm.provider as MockLlmProvider
	mock.clear()
	mock.enqueue_decision({
		"action": "gather", "resource": "wood", "quantity": 1,
		"reply": "On it.", "intent": "Follow the player's request.",
	})
	for _index in range(8):
		mock.enqueue_decision({"action": "wait"})
	_manager.set_controller_mode("vlg_1", "llm")
	var controller := _ada.controller as LlmVillagerController
	controller._needs_decision = false
	controller._next_allowed = INF

	var before := _ada.survival.inventory.count("log")
	_main._unhandled_input(_action("chat"))
	await _frames(1)
	_tf.check(_main.chat != null and _main.chat.is_open, "T opens the chat interface")
	if _main.chat == null or not _main.chat.is_open:
		return
	_main.chat.set_input_text("Ada, could you gather some wood before nightfall?")
	_main.chat._input_line.text_submitted.emit("Ada, could you gather some wood before nightfall?")
	await _frames(2)
	var speech := _last_speech_from("vlg_1")
	var frames := 0
	var chat_triggered := false
	while frames < 120 and speech.is_empty():
		await _tree.physics_frame
		frames += 1
		speech = _last_speech_from("vlg_1")
		if not speech.is_empty() and String(_manager.llm.state_for("vlg_1").last_trigger) == "player_speech":
			chat_triggered = true
	_tf.check(not speech.is_empty(), "Ada responds to the player through the existing speech system")
	if not speech.is_empty():
		_tf.equal(speech.text, "On it.", "the mock reply is published as villager speech")
	_tf.check(chat_triggered, "the player message is the recorded decision trigger")
	frames = 0
	while frames < 900 and not _task_completed():
		await _tree.physics_frame
		frames += 1
	_tf.equal(_ada.tasks.last_result.get("status", ""), "completed", "a player chat request leads to a completed activity")
	_tf.check(_ada.survival.inventory.count("log") > before, "the chat-driven task updates the real inventory")

func _deterministic_others() -> void:
	var others := 0
	for npc: Villager in _manager.npcs:
		if npc == _ada:
			continue
		others += 1
		_tf.equal(npc.controller.controller_id(), "village", "%s remains deterministic" % npc.display_name)
	_tf.check(others >= 2, "the other villagers remain active")

func _measure_observation() -> void:
	var builder := LlmObservationBuilder.new(_manager, _ada, [], [])
	var started := Time.get_ticks_usec()
	for _index in range(10):
		var observation := builder.build()
		builder.render(observation)
	var average_ms := float(Time.get_ticks_usec() - started) / 10000.0
	print("  info observation build/render average: %.2f ms" % average_ms)
	_tf.check(average_ms < 40.0, "observation construction stays lightweight")

func _measure_pending_frame() -> void:
	var started := Time.get_ticks_usec()
	for _index in range(30):
		await _tree.physics_frame
	var idle_us := Time.get_ticks_usec() - started
	var mock := _manager.llm.provider as MockLlmProvider
	mock.clear()
	mock.enqueue_decision({"action": "wait"}, 5.0)
	_manager.set_controller_mode("vlg_1", "llm")
	var controller := _ada.controller as LlmVillagerController
	controller._needs_decision = true
	controller._next_allowed = 0.0
	await _tree.physics_frame
	started = Time.get_ticks_usec()
	for _index in range(30):
		await _tree.physics_frame
	var pending_us := Time.get_ticks_usec() - started
	print("  info 30 frames idle: %.2f ms; with a delayed mock request pending: %.2f ms" % [
		float(idle_us) / 1000.0, float(pending_us) / 1000.0,
	])
	_manager.llm.flush_mock()
	_manager.set_controller_mode("vlg_1", "local")

func _find_harvest_site() -> Dictionary:
	var width: int = _world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth: int = _world.chunks_z * WorldConfig.CHUNK_SIZE
	for z in range(1, depth - 1):
		for x in range(1, width - 1):
			for y in range(12, 45):
				var cell := Vector3i(x, y, z)
				# Current natural trees are marker columns; WOOD is kept for the
				# legacy voxel trees the other suites still build.
				if _world.get_block(cell) not in [
					Blocks.WOOD, Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_PALM,
				]:
					continue
				if Blocks.is_tree(_world.get_block(cell + Vector3i.DOWN)):
					continue
				for dir: Vector2i in VoxelNavigation.DIRS_4:
					var side := cell + Vector3i(dir.x, 0, dir.y)
					for dy: int in [1, 0, -1, 2]:
						var stand := side + Vector3i.UP * dy
						if not _world.is_walkable(stand):
							continue
						var eye := VoxelNavigation.center_of(stand) + Vector3.UP * 1.35
						if HarvestAction.can_reach(_world, eye, cell):
							return {"cell": cell, "stand": stand}
	return {}

## Removes the test area's competing trunks without rebuilding chunk meshes, so
## ResourceSearch must choose the intended tree and Ada has to walk to it.
func _clear_competing_wood(start_cell: Vector3i, target_cell: Vector3i) -> void:
	for dx in range(-7, 8):
		for dz in range(-7, 8):
			var column := Vector3i(start_cell.x + dx, 0, start_cell.z + dz)
			if absi(column.x - target_cell.x) <= 1 and absi(column.z - target_cell.z) <= 1:
				continue
			var chunk: Chunk = _world.chunks.get(WorldConfig.world_to_chunk(column))
			if chunk == null:
				continue
			var local := WorldConfig.local_from_world(column)
			for y in range(1, 45):
				var block := chunk.get_block(Vector3i(local.x, y, local.z))
				if block == Blocks.WOOD or Blocks.is_tree(block):
					chunk.set_block(Vector3i(local.x, y, local.z), Blocks.AIR)

func _find_approach(stand: Vector3i, resource: Vector3i) -> Vector3i:
	for radius in range(5, 8):
		for dx in range(-radius, radius + 1):
			for dz in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dz)) != radius:
					continue
				var candidate := Vector3i(stand.x + dx, stand.y, stand.z + dz)
				var snapped := VoxelNavigation.snap_to_walkable(_world, candidate, 2, 3)
				if not bool(snapped.ok):
					continue
				var cell: Vector3i = snapped.cell
				if cell == stand:
					continue
				var eye := VoxelNavigation.center_of(cell) + Vector3.UP * 1.35
				if HarvestAction.can_reach(_world, eye, resource):
					continue
				var route := VoxelNavigation.find_path(_world, cell, stand, 800)
				if bool(route.ok) and not (route.path as Array).is_empty():
					return cell
	return stand

func _place_ada(cell: Vector3i) -> void:
	_ada.global_position = VoxelNavigation.center_of(cell)
	_ada.stop_moving()
	_ada.tasks.cancel(_ada)
	_ada.tasks.current = {}
	_ada.tasks.last_result = {}
	_ada.tasks.last_need_result = {}
	_ada.tasks.last_rest_result = {}

func _safe_near(cell: Vector3i) -> Vector3:
	var found := PlayerSafety.find_safe_position(
		_world, VoxelNavigation.center_of(cell) + Vector3(1.4, 0.0, 0.0),
		_player.get_body_size(), 4, 4
	)
	return found.position if bool(found.ok) else Vector3.ZERO

func _task_completed() -> bool:
	return String(_ada.tasks.last_result.get("status", "")) == "completed"

func _last_speech_from(actor_id: String) -> Dictionary:
	for event: Dictionary in _manager.events.recent(64):
		if String(event.get("type", "")) == WorldEvent.TYPE_SPEECH and String(event.get("source", "")) == actor_id:
			return event
	return {}

func _action(name: String) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = name
	event.pressed = true
	return event

func _frames(count: int) -> void:
	for _index in range(count):
		await _tree.process_frame
