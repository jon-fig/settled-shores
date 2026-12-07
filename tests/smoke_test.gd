extends Node
## Scene smoke test. Runs as a node so that the scene tree is fully started and
## _ready() is delivered synchronously when the main scene is instantiated.

var framework: TestFramework = null

func _ready() -> void:
	await get_tree().process_frame

	var tf := framework
	preload("res://tests/test_water_phase3.gd").new().run_live_tree_checks(tf)
	tf.begin_suite("Scene smoke test")

	var packed = load("res://scenes/main.tscn")
	tf.check(packed != null, "main scene loads")
	if packed == null:
		_finish(tf)
		return

	var main = packed.instantiate()
	var save_path := "user://test_console_save.json"
	var display_path := "user://test_display_%d.cfg" % OS.get_process_id()
	var settings_path := "user://test_settings_session_%d.cfg" % OS.get_process_id()
	main.save_path = save_path
	main.display = DisplaySettings.new(display_path)
	main.settings_path = settings_path
	get_tree().root.add_child(main)
	tf.check(main.hud != null and main.menu != null, "HUD and menu are created")
	tf.check(main.dev_console != null, "developer console is created")

	_cleanup([save_path, save_path + ".bak", save_path + ".tmp"])

	main.start_new_game(1234)
	tf.check(main.world != null, "game session created")
	tf.check(main.player != null, "player spawned")
	if main.world != null and main.player != null:
		var default_dims := WorldConfig.preset_chunks(WorldConfig.DEFAULT_PRESET)
		tf.equal(
			main.world.chunks.size(),
			default_dims.x * default_dims.y,
			"default world size is 8x8 chunks"
		)
		tf.check(
			main.player.global_position.is_equal_approx(main.world.spawn_position),
			"player spawns at the world spawn point"
		)
		tf.check(main.hud.visible, "HUD visible while playing")
		tf.check(not main.menu.visible, "menu hidden while playing")
		tf.check(main.menu._size_option.item_count == WorldConfig.PRESET_ORDER.size(), "menu offers every world size")
		tf.check(main.menu._selected_preset() == WorldConfig.DEFAULT_PRESET, "menu defaults to the default preset")
		tf.check(main.player.viewmodel != null, "first-person viewmodel is created")

	await preload("res://tests/hud_smoke.gd").new().run(tf, main)
	await _console_checks(tf, main)
	_input_isolation_checks(tf, main)
	await _villager_checks(tf, main)
	await _offscreen_villager(tf, main)
	await preload("res://tests/survival_smoke.gd").new().run(tf, main)

	await preload("res://tests/gameplay_fixes_smoke.gd").new().run(tf, main)
	await preload("res://tests/inventory_scene_smoke.gd").new().run(tf, main)
	await preload("res://tests/round5_exchange_smoke.gd").new().run(tf, main)
	await preload("res://tests/communication_smoke.gd").new().run(tf, main)
	await preload("res://tests/bed_smoke.gd").new().run(tf, main)
	await preload("res://tests/llm_smoke.gd").new().run(tf, main)
	await preload("res://tests/water_phase3_smoke.gd").new().run(tf, main)
	await preload("res://tests/farm_smoke.gd").new().run(tf, main)
	await preload("res://tests/developer_tools_smoke.gd").new().run(tf, main)
	await _menu_continue_round_trip(tf, main, save_path)
	main.dev_console.close()
	get_tree().root.remove_child(main)
	main.free()
	_cleanup([
		display_path,
		settings_path,
		save_path, save_path + ".bak", save_path + ".tmp",
		"user://test_console_blocked.json",
		"user://test_console_blocked.json.bak",
		"user://test_console_blocked.json.tmp",
	])
	_finish(tf)

func _menu_continue_round_trip(tf: TestFramework, main, path: String) -> void:
	tf.begin_suite("Main menu Continue save round trip")
	main.save_path = path
	var expected_seed: int = main.world.world_seed
	var expected_position: Vector3 = main.player.global_position
	var expected_inventory: Dictionary = main.player.survival.inventory.save_data()
	tf.equal(main.save_world(), "", "gameplay save completes before leaving the world")
	var disk := SaveManager.load_file(path)
	tf.check(disk.ok and not disk.get("recovered", false), "the new primary save validates without backup recovery")
	if disk.ok:
		tf.equal(String(disk.data.player.survival.inventory.slots[2].item), "boat", "the new save contains the carried boat")
		tf.check(Vector3(disk.data.player.position[0], disk.data.player.position[1], disk.data.player.position[2]).distance_to(expected_position) < 0.001, "the new save contains the current position")
	main._leave_game(false)
	tf.check(main.menu.visible and not main.menu._continue_button.disabled, "main menu offers Continue for the saved world")
	main.menu._continue_button.pressed.emit()
	var frames := 0
	while (main.world == null or main.world.is_preparing() or main.menu.visible or main.player == null or not main.player.controls_active) and frames < 240:
		await get_tree().process_frame
		frames += 1
	tf.check(main.world != null and not main.menu.visible, "Continue loads through the menu signal")
	if main.world != null and main.player != null:
		tf.equal(main.world.world_seed, expected_seed, "Continue restores the seed")
		tf.check(main.player.global_position.distance_to(expected_position) < 0.25, "Continue restores player position")
		tf.equal(main.player.survival.inventory.save_data(), expected_inventory, "Continue restores inventory")

func _console_checks(tf: TestFramework, main) -> void:
	tf.begin_suite("Developer console")
	var console = main.dev_console
	var world = main.world
	var player = main.player

	tf.check(not console.is_open, "console starts closed")
	var backtick := InputEventKey.new()
	backtick.physical_keycode = KEY_QUOTELEFT
	backtick.pressed = true
	console._input(backtick)
	tf.check(console.is_open, "backtick opens the console")
	console._input(backtick)
	tf.check(not console.is_open, "backtick closes the console")

	console.open()
	tf.check(console.is_open, "console opens")
	tf.check(not player.controls_active, "player controls are disabled while typing")
	tf.check(not player.building_tool._is_active(), "building tool is inactive while typing")
	console.close()
	tf.check(not console.is_open, "console closes")
	tf.check(player.controls_active, "player controls return after closing")

	var original_speed: int = world.sim_speed
	tf.equal(main.set_sim_speed(4), "", "simulation speed can be set before an explicit pause")
	tf.check(console.execute("sim_pause").contains("paused"), "sim_pause explicitly pauses the world")
	var frozen_clock: float = world.clock.total_minutes
	for _frame in range(3):
		await get_tree().process_frame
	tf.equal(world.clock.total_minutes, frozen_clock, "explicit pause does not advance the clock")
	tf.equal(console.execute("sim_status"), "Simulation paused at 4x.", "sim_status reports pause and independent speed")
	console.open()
	console.close()
	tf.check(not player.controls_active, "closing the console cannot resume player controls during explicit pause")
	console.open()
	tf.check(console.execute("sim_resume").contains("running"), "sim_resume works without restarting the session")
	console.close()
	tf.equal(world.sim_speed, 4, "resuming preserves simulation speed")
	await get_tree().create_timer(0.1).timeout
	tf.check(world.clock.total_minutes > frozen_clock and world.clock.total_minutes < frozen_clock + 1.0,
		"resuming advances from the current frame without a catch-up delta")
	tf.equal(main.set_sim_speed(original_speed), "", "the prior simulation speed is restored")

	tf.check(console.execute("help").contains("tp x y z"), "help lists the tp command")
	tf.check(console.execute("nope").begins_with("Error"), "unknown command reports an error")
	tf.check(console.execute("tp 1 2").begins_with("Error"), "tp with too few arguments reports usage")
	tf.check(console.execute("tp a b c").contains("not a number"), "tp rejects non-numeric arguments")
	tf.check(console.execute("tp inf 20 20").contains("not a number"), "tp rejects infinite arguments")

	tf.check(console.execute("pos").contains("Position:"), "pos reports the player position")

	var guard: Vector3 = player.global_position
	tf.check(console.execute("tp -5 40 8").begins_with("Error"), "tp outside the world is rejected")
	tf.check(player.global_position.is_equal_approx(guard), "rejected teleport does not move the player")

	tf.check(console.execute("tp 8 40 8").begins_with("Teleported"), "tp accepts a valid target")
	tf.check(player.global_position.is_equal_approx(Vector3(8, 40, 8)), "player moved to the teleport target")

	var ground: Vector3 = world.spawn_position
	var solid_target := "tp %.2f %.2f %.2f" % [ground.x, ground.y - 1.5, ground.z]
	tf.check(console.execute(solid_target).begins_with("Teleported"), "tp into solid blocks relocates safely")
	tf.check(
		not PlayerSafety.is_body_blocked(world, player.global_position, player.get_body_size()),
		"player is not inside blocks after a solid-target teleport"
	)

	console.execute("spawn")
	tf.check(player.global_position.is_equal_approx(world.spawn_position), "spawn returns the player to spawn")

	# Bury the player on the flat spawn plateau, then unstuck.
	player.teleport_to(world.spawn_position)
	var feet_cell := Vector3i(
		floori(world.spawn_position.x), int(world.spawn_position.y), floori(world.spawn_position.z)
	)
	world.set_block(feet_cell, Blocks.STONE)
	world.set_block(feet_cell + Vector3i.UP, Blocks.STONE)
	var unstuck_result: String = console.execute("unstuck")
	tf.check(unstuck_result.begins_with("Moved"), "unstuck relocates a buried player")
	tf.check(
		not PlayerSafety.is_body_blocked(world, player.global_position, player.get_body_size()),
		"unstuck leaves the player clear of blocks"
	)
	tf.check(PlayerSafety.has_ground(world, player.global_position), "unstuck leaves the player on solid ground")

	tf.check(console.execute("fps_limit 30").contains("30"), "fps_limit accepts a cap")
	tf.check(Engine.max_fps == 30, "fps_limit applies Engine.max_fps")
	tf.check(main.settings.fps_limit == 30, "fps_limit persists in machine settings")
	tf.check(console.execute("fps_limit -1").begins_with("Error"), "negative fps caps are rejected")
	tf.check(console.execute("fps_limit fast").begins_with("Error"), "non-numeric fps caps are rejected")
	console.execute("fps_limit 0")
	tf.check(main.settings.fps_limit == 0, "uncapped FPS persists")
	tf.check(console.execute("fps").contains("vsync:"), "fps reports the v-sync state and cap")
	tf.check(console.execute("fps on").contains("on") and main.hud._dev_fps_enabled, "fps on enables the compact HUD counter")
	tf.check(console.execute("fps off").contains("off") and not main.hud._dev_fps_enabled, "fps off hides the counter")
	tf.check(console.execute("coords on").contains("on") and main.hud._dev_coords_enabled, "coords on enables player coordinates")
	var player_position: Vector3 = main.player.global_position
	main.hud._refresh_dev_overlay()
	var expected_coords := "XYZ: %.1f, %.1f, %.1f" % [player_position.x, player_position.y, player_position.z]
	tf.check(main.hud._dev_coords_label.text == expected_coords, "coordinate overlay uses the player world position format")
	tf.check(console.execute("coords nope").begins_with("Error"), "coords rejects invalid values")
	console.execute("coords off")
	tf.check(console.execute("fly on").contains("on") and main.player.flying, "fly on enables collision-preserving flight")
	tf.check(console.execute("fly off").contains("off") and not main.player.flying, "fly off restores ordinary gravity")
	tf.check(console.execute("fly maybe").begins_with("Error"), "fly rejects invalid values")
	tf.check(console.execute("vsync maybe").begins_with("Error"), "vsync requires on or off")
	tf.check(console.execute("vsync off").begins_with("VSync"), "vsync off is accepted")
	tf.check(not main.settings.vsync_enabled, "vsync off persists in machine settings")
	tf.check(console.execute("vsync on").begins_with("VSync"), "vsync on is accepted")
	tf.check(main.settings.vsync_enabled, "vsync on persists in machine settings")

	tf.check(console.execute("chunks").contains("8x8"), "chunks reports world dimensions")
	tf.check(console.execute("chunks").contains("64"), "chunks reports the loaded chunk count")
	tf.check(console.execute("draw_distance").contains("Draw distance"), "draw_distance reports the current setting")
	tf.check(console.execute("draw_distance low").begins_with("Draw distance set to low"), "draw_distance accepts a preset")
	tf.check(console.execute("draw_distance nope").begins_with("Error"), "draw_distance rejects unknown presets")
	console.execute("draw_distance medium")
	tf.check(console.execute("seed").contains("1234"), "seed reports the world seed")
	tf.check(console.execute("edit_stats").contains("Average"), "edit_stats reports edit timings")
	tf.check(console.execute("viewmodel off").begins_with("Viewmodel off"), "viewmodel off is accepted")
	tf.check(not player.is_viewmodel_visible(), "viewmodel hides on command")
	tf.check(console.execute("viewmodel on").begins_with("Viewmodel on"), "viewmodel on is accepted")
	tf.check(player.is_viewmodel_visible(), "viewmodel shows on command")
	tf.check(console.execute("viewmodel maybe").begins_with("Error"), "viewmodel requires on or off")

	tf.check(console.execute("npcs").contains("vlg_1"), "npcs lists active villagers")
	tf.check(console.execute("npcs").contains("Ada"), "npc list includes villager names")
	tf.check(console.execute("npc_info vlg_1").contains("State:"), "npc_info reports a villager")
	tf.check(console.execute("npc_info missing").begins_with("Error"), "npc_info rejects unknown ids")
	tf.check(console.execute("npc_debug on").contains("on"), "npc_debug can be enabled")
	tf.check(main.npc_manager.debug_enabled, "npc debug flag reaches the manager")
	tf.check(main.npc_manager._debug_mesh.mesh == null, "idle villagers need no debug line mesh")
	tf.check(console.execute("npc_debug off").contains("off"), "npc_debug can be disabled")
	tf.check(not main.npc_manager.debug_enabled, "npc debug flag clears")
	tf.check(console.execute("npc_debug maybe").begins_with("Error"), "npc_debug requires on or off")
	tf.check(console.execute("npc_spawn").begins_with("Spawned"), "npc_spawn adds a villager")
	tf.check(main.npc_manager.get_count() == 4, "npc_spawn registers the new villager")
	tf.check(console.execute("visuals off").contains("off"), "visual enhancements can be disabled")
	tf.check(not main.world.get_enhanced_visuals(), "visuals off reaches the world")
	tf.check(console.execute("visuals on").contains("on"), "visual enhancements can be re-enabled")
	tf.check(main.world.get_enhanced_visuals(), "visuals on reaches the world")
	tf.check(console.execute("visuals maybe").begins_with("Error"), "visuals requires on or off")

	tf.check(console.execute("save").contains("saved"), "save command writes the world")
	tf.check(FileAccess.file_exists(main.save_path), "console save file exists")
	world.set_block(Vector3i(5, 50, 5), Blocks.COBBLESTONE)
	tf.check(console.execute("load").contains("reload"), "load command reloads the world")
	tf.check(main.world.get_block(Vector3i(5, 50, 5)) == Blocks.AIR, "reload discards unsaved edits")
	tf.check(main.npc_manager.get_count() == 4, "reload restores saved villagers")

	console.submit("fps")
	tf.check(not console.get_output_text().is_empty(), "submit writes to the console history")
	console.execute("clear")
	tf.check(console.get_output_text().is_empty(), "clear empties the console output")

func _input_isolation_checks(tf: TestFramework, main) -> void:
	tf.begin_suite("Console input isolation")
	var path := "user://test_console_blocked.json"
	_cleanup([path, path + ".bak", path + ".tmp"])
	main.save_path = path

	var console = main.dev_console
	console.open()
	var event := InputEventAction.new()
	event.action = "save_world"
	event.pressed = true
	main._unhandled_input(event)
	tf.check(not FileAccess.file_exists(path), "save hotkey is ignored while the console is open")

	console.close()
	main._unhandled_input(event)
	tf.check(FileAccess.file_exists(path), "save hotkey works after the console closes")

## Round 7: a villager working outside the player's draw distance must keep its
## authoritative task state, its footing and its collision even though its chunk
## is not rendered.
func _offscreen_villager(tf: TestFramework, main) -> void:
	tf.begin_suite("Villagers outside the draw distance")
	var world = main.world
	if world == null or main.npc_manager == null or main.npc_manager.npcs.is_empty():
		tf.check(false, "a session with villagers exists for the off-screen check")
		return
	var npc = main.npc_manager.npcs[0]
	world.enable_streaming(true)
	world.set_draw_distance("low")

	# Move the player two chunks west so the far shore is released, while the
	# spawn-side test blocks used by earlier suites stay resident.
	var player_cell := _dry_cell_in_chunk(world, Vector2i(mini(2, world.chunks_x - 1), world.chunks_z / 2))
	if player_cell.x < 0:
		player_cell = Vector3i(world.spawn_position.floor())
	main.player.teleport_to(VoxelNavigation.center_of(player_cell))
	var far := _far_dry_cell(world, WorldConfig.world_to_chunk(player_cell))
	tf.check(far.x >= 0, "a dry walkable cell on the far shore exists")
	if far.x < 0:
		return
	npc.set_controller(NpcController.new())
	npc.tasks.cancel(npc)
	npc.tasks.current = {}
	npc.tasks.last_result = {}
	npc.stop_moving()
	npc.global_position = VoxelNavigation.center_of(far)
	npc.velocity = Vector3.ZERO
	npc.survival.needs.hydration = 100.0
	npc.survival.needs.satiety = 100.0
	npc.survival.needs.energy = 100.0
	await get_tree().physics_frame
	await get_tree().physics_frame
	var extras: Array[Vector3] = [npc.global_position]
	world.set_stream_focus(main.player.global_position, extras)
	world.step_streaming(1000000.0)

	var npc_chunk := WorldConfig.world_to_chunk(Vector3i(npc.global_position.floor()))
	var player_chunk := WorldConfig.world_to_chunk(Vector3i(main.player.global_position.floor()))
	tf.check(
		maxi(absi(npc_chunk.x - player_chunk.x), absi(npc_chunk.y - player_chunk.y)) >= 4,
		"the villager is several chunks beyond the player"
	)
	tf.check(not world.is_chunk_resident(npc_chunk), "the working villager's chunk is not rendered")
	tf.check(
		world.chunk_nodes.has(npc_chunk) and world.chunk_nodes[npc_chunk].has_collision(),
		"the off-screen villager keeps ground collision"
	)

	var start: Vector3 = npc.global_position
	# Pick a nearby walkable destination with a real route, so the test measures
	# off-screen execution rather than a bad fixture coordinate.
	var home: Vector3i = npc.get_cell()
	var goal := Vector3i(-1, -1, -1)
	for offset: Vector3i in [Vector3i(-4, 0, -4), Vector3i(4, 0, -4), Vector3i(-4, 0, 4), Vector3i(4, 0, 4), Vector3i(-5, 0, 0)]:
		var candidate := VoxelNavigation.snap_to_walkable(world, home + offset, 2, 4)
		if not bool(candidate["ok"]):
			continue
		var cell: Vector3i = candidate["cell"]
		if VoxelNavigation.find_path(world, home, cell, 600).ok:
			goal = cell
			break
	tf.check(goal.x >= 0, "an off-screen destination is reachable")
	if goal.x >= 0:
		npc.tasks.submit(npc, {"action": "move", "destination": [goal.x, goal.y, goal.z]})
		for _frame in range(300):
			await get_tree().physics_frame
			if npc.tasks.current.is_empty():
				break
		tf.equal(
			String(npc.tasks.last_result.get("status", "")),
			"completed",
			"the off-screen task reaches a terminal completed state (%s)" % JSON.stringify(npc.tasks.last_result)
		)
		tf.check(npc.global_position.distance_to(start) > 0.5, "the villager walked while unrendered")

	for _settle in range(6):
		await get_tree().physics_frame
	tf.check(world.is_walkable(npc.get_cell()), "the off-screen villager still stands on terrain")
	tf.check(
		world.chunk_nodes.has(npc_chunk) and world.chunk_nodes[npc_chunk].has_collision(),
		"collision remains registered after the off-screen walk"
	)
	# Leave the session where the later suites expect it.
	main.player.teleport_to(world.spawn_position)
	world.set_draw_distance("medium")

## Farthest dry, walkable cell from a chunk, in chunk distance. Used to place a
## villager outside a Low draw radius on real ground.
func _far_dry_cell(world, origin: Vector2i) -> Vector3i:
	var width: int = world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth: int = world.chunks_z * WorldConfig.CHUNK_SIZE
	var best := Vector3i(-1, -1, -1)
	var best_distance := -1
	for z in range(3, depth - 3, 2):
		for x in range(3, width - 3, 2):
			var cell := _dry_walkable_column(world, x, z)
			if cell.x < 0:
				continue
			var chunk := WorldConfig.world_to_chunk(cell)
			var distance := maxi(absi(chunk.x - origin.x), absi(chunk.y - origin.y))
			if distance > best_distance:
				best_distance = distance
				best = cell
	return best

## A dry, walkable cell near the centre of a chunk, or (-1, -1, -1).
func _dry_cell_in_chunk(world, chunk: Vector2i) -> Vector3i:
	if not world.chunks.has(chunk):
		return Vector3i(-1, -1, -1)
	var corner := WorldConfig.chunk_origin(chunk)
	for radius in range(0, 8):
		for dz in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dz)) != radius:
					continue
				var cell := _dry_walkable_column(world, corner.x + 8 + dx, corner.z + 8 + dz)
				if cell.x >= 0:
					return cell
	return Vector3i(-1, -1, -1)

func _dry_walkable_column(world, x: int, z: int) -> Vector3i:
	for y in range(28, 13, -1):
		var candidate := Vector3i(x, y, z)
		if not world.is_walkable(candidate):
			continue
		if Blocks.is_water(world.get_block(candidate + Vector3i.DOWN)):
			continue
		return candidate
	return Vector3i(-1, -1, -1)

## Villagers need real physics ticks, so this section is async.
func _villager_checks(tf: TestFramework, main) -> void:
	tf.begin_suite("Villagers in the scene")
	var manager = main.npc_manager
	tf.check(manager != null, "npc manager exists in a session")
	if manager == null:
		return
	tf.check(manager.get_count() >= 3, "the session starts with three villagers")

	var villager = manager.npcs[0]
	var start_position: Vector3 = villager.global_position
	var previous_position := start_position
	var backward_steps := 0
	for _frame in range(240):
		await get_tree().physics_frame
		var step: Vector3 = villager.global_position - previous_position
		step.y = 0.0
		if villager.is_walking() and step.dot(villager.basis.z) > 0.008:
			backward_steps += 1
		previous_position = villager.global_position

	tf.check(
		villager.global_position.distance_to(start_position) > 0.4,
		"villager walked under real physics"
	)
	tf.equal(backward_steps, 0, "walking villagers face their actual direction of travel through turns")
	tf.check(
		not PlayerSafety.is_body_blocked(main.world, villager.global_position, Villager.BODY_SIZE),
		"villager did not clip into terrain"
	)

	# Physics-level collision must include the natural tree at its voxel column.
	# Current trees are marker columns rather than LEAVES voxels, so the column
	# is found from the shared tree markers.
	var leaf_cell := _find_tree_column(main.world)
	tf.check(leaf_cell != Vector3i(-1, 0, -1), "generated terrain contains a natural tree column")
	if leaf_cell != Vector3i(-1, 0, -1):
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(leaf_cell.x + 0.5, 60.0, leaf_cell.z + 0.5),
			Vector3(leaf_cell.x + 0.5, 5.0, leaf_cell.z + 0.5)
		)
		var hit: Dictionary = main.get_world_3d().direct_space_state.intersect_ray(query)
		tf.check(not hit.is_empty(), "a downward physics ray hits the natural tree")

	# Player-to-villager interaction.
	var spot := PlayerSafety.find_safe_position(
		main.world,
		villager.global_position + Vector3(1.2, 0.0, 0.0),
		main.player.get_body_size(), 4, 4
	)
	tf.check(bool(spot["ok"]), "a standing spot exists beside the villager")
	if bool(spot["ok"]):
		main.player.apply_saved_transform(spot["position"], [0.0, 0.0])
		main.player.set_controls_enabled(true)
		var interact := InputEventAction.new()
		interact.action = "interact"
		interact.pressed = true
		main._unhandled_input(interact)
		tf.check(main.dialogue.is_open, "E opens the nearby villager's dialogue")
		tf.check(not main.player.controls_active, "dialogue freezes player controls")
		tf.check(not main.player.building_tool._is_active(), "dialogue disables block editing")
		tf.check(main.dialogue.speaker_name != "", "dialogue shows the speaker name")
		tf.check(not manager.npcs[0].is_walking(), "villager stops to talk")
		var dialogue_clock: float = float(main.world.clock.total_minutes)
		await get_tree().process_frame
		await get_tree().process_frame
		tf.check(main.world.clock.total_minutes > dialogue_clock, "world clock advances during NPC conversation")

		main._unhandled_input(interact)
		tf.check(not main.dialogue.is_open, "E closes the dialogue")
		tf.check(main.player.controls_active, "closing dialogue restores controls")

		# Out of range: no dialogue. Pick a safe corner with no villager nearby.
		var far := _empty_corner(main)
		if bool(far["ok"]):
			main.player.apply_saved_transform(far["position"], [0.0, 0.0])
			main._unhandled_input(interact)
			tf.check(not main.dialogue.is_open, "interaction requires being close to a villager")

	main.player.set_controls_enabled(true)
	main.player.set_mouse_captured(true)
	main.player.set_flying(true)
	var flight_start: Vector3 = main.player.global_position
	Input.action_press("jump")
	for _frame in range(12):
		await get_tree().physics_frame
	Input.action_release("jump")
	tf.check(main.player.global_position.y > flight_start.y + 0.4, "Space ascends during developer flight under real physics")
	tf.check(not PlayerSafety.is_body_blocked(main.world, main.player.global_position, main.player.get_body_size()), "collision remains active during flight")
	tf.equal(main.player.set_flying(false), "", "flight safely disables in clear air")

## A safe standing spot far away from every villager.
func _empty_corner(main) -> Dictionary:
	var body: Vector3 = main.player.get_body_size()
	var width: int = main.world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth: int = main.world.chunks_z * WorldConfig.CHUNK_SIZE
	var candidates := [
		Vector3(2.5, main.world.spawn_position.y, 2.5),
		Vector3(float(width) - 2.5, main.world.spawn_position.y, float(depth) - 2.5),
		Vector3(2.5, main.world.spawn_position.y, float(depth) - 2.5),
		Vector3(float(width) - 2.5, main.world.spawn_position.y, 2.5),
	]
	for candidate: Vector3 in candidates:
		var found := PlayerSafety.find_safe_position(main.world, candidate, body, 6, 8)
		if not bool(found["ok"]):
			continue
		if main.npc_manager.find_nearest(found["position"], main.INTERACT_RANGE) == null:
			return found
	return {"ok": false, "position": Vector3.ZERO}

## Root marker of the first natural tree in the world.
func _find_tree_column(world) -> Vector3i:
	var width: int = world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth: int = world.chunks_z * WorldConfig.CHUNK_SIZE
	for z in range(0, depth):
		for x in range(0, width):
			for y in range(10, 44):
				var block: int = world.get_block(Vector3i(x, y, z))
				if not Blocks.is_tree(block):
					continue
				if not Blocks.is_tree(world.get_block(Vector3i(x, y - 1, z))):
					return Vector3i(x, y, z)
	return Vector3i(-1, 0, -1)

func _finish(tf: TestFramework) -> void:
	var failures: int = tf.summary()
	if failures == 0:
		print("All checks passed.")
	else:
		printerr("%d check(s) failed." % failures)
	get_tree().quit(0 if failures == 0 else 1)

func _cleanup(paths: Array) -> void:
	for path: String in paths:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
