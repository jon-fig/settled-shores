extends Node
## Scene smoke test. Runs as a node so that the scene tree is fully started and
## _ready() is delivered synchronously when the main scene is instantiated.

var framework: TestFramework = null

func _ready() -> void:
	await get_tree().process_frame

	var tf := framework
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
	_console_checks(tf, main)
	_input_isolation_checks(tf, main)
	await _villager_checks(tf, main)
	await preload("res://tests/survival_smoke.gd").new().run(tf, main)

	await preload("res://tests/gameplay_fixes_smoke.gd").new().run(tf, main)
	await preload("res://tests/inventory_scene_smoke.gd").new().run(tf, main)
	await preload("res://tests/communication_smoke.gd").new().run(tf, main)
	await preload("res://tests/bed_smoke.gd").new().run(tf, main)
	await preload("res://tests/llm_smoke.gd").new().run(tf, main)
	await preload("res://tests/water_phase3_smoke.gd").new().run(tf, main)
	await preload("res://tests/farm_smoke.gd").new().run(tf, main)
	await preload("res://tests/developer_tools_smoke.gd").new().run(tf, main)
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

	# Physics-level collision must include tree foliage at the voxel positions.
	var leaf_cell := _find_leaf_column(main.world)
	tf.check(leaf_cell != Vector3i(-1, 0, -1), "generated terrain contains a leaf column")
	if leaf_cell != Vector3i(-1, 0, -1):
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(leaf_cell.x + 0.5, 60.0, leaf_cell.z + 0.5),
			Vector3(leaf_cell.x + 0.5, 5.0, leaf_cell.z + 0.5)
		)
		var hit: Dictionary = main.get_world_3d().direct_space_state.intersect_ray(query)
		tf.check(not hit.is_empty(), "a downward physics ray hits solid foliage")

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

func _find_leaf_column(world) -> Vector3i:
	var width: int = world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth: int = world.chunks_z * WorldConfig.CHUNK_SIZE
	for z in range(0, depth, 3):
		for x in range(0, width, 3):
			for y in range(20, 40):
				if world.get_block(Vector3i(x, y, z)) == Blocks.LEAVES:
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
