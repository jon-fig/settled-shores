extends RefCounted
## Real scene input, one-sided physics queries, local work and on-disk reloads.

var main: Node
var tree: SceneTree
var tf: TestFramework
var world: VoxelWorld
var player: Player

func run(framework: TestFramework, session: Node) -> void:
	tf = framework
	main = session
	tree = main.get_tree()
	world = main.world
	player = main.player
	await _console_and_clock()
	await _canopy()
	await _generated_canopy()
	await _inventory_and_input()
	await _villager_work()
	await _persistence()

func _frames(count: int) -> void:
	for _i in range(count):
		await tree.physics_frame

func _press(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	main._unhandled_input(event)

func _console_and_clock() -> void:
	tf.begin_suite("Session clock, display and console")
	var console: DevConsole = main.dev_console
	tf.equal(console.execute("/help"), console.execute("help"), "slash help lists the same commands")
	tf.equal(console.execute("/help tp"), console.execute("help tp"), "slash detailed help agrees")
	tf.check(console.execute("help tp").contains("Usage: tp x y z"), "detailed help includes arguments")
	tf.check(console.execute("help missing").begins_with("Error"), "unknown help topic reports an error")
	tf.check(console._scroll is ScrollContainer, "console output scrolls")
	console.submit("time")
	console._recall_history(-1)
	tf.equal(console._input_line.text, "time", "command history recalls a submitted line")
	console.open()
	console._input_line.text = "partial"
	console._recall_history(-1)
	console._recall_history(1)
	tf.equal(console._input_line.text, "partial", "history restores the current draft")
	for i in range(40):
		console._on_submitted("time")
	await _frames(3)
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	console._input_line.text = "time"
	console.get_viewport().push_input(enter)
	await _frames(2)
	tf.equal(console._input_line.text, "", "Enter submits and clears the command")
	tf.check(console._input_line.has_focus(), "input keeps focus across repeated submissions")
	var bar := console._scroll.get_v_scroll_bar()
	tf.check(bar.value >= bar.max_value - bar.page - 1, "output follows submitted commands")
	console._scroll.scroll_vertical = 0
	console._append_line("background output")
	await _frames(3)
	tf.equal(console._scroll.scroll_vertical, 0, "background output preserves history inspection")
	tf.check(console.execute("tp 1,2,3").contains("space-separated"), "coordinate usage explains separators")
	tf.check(console.execute("npc_spawn Milo").contains("new villager"), "spawn usage distinguishes visiting")
	console.execute("time set 23:59")
	var clock_before := world.clock.total_minutes
	await _frames(5)
	tf.check(world.clock.total_minutes > clock_before, "console input does not pause simulation time")
	tf.check(console.execute("time set 28:30").begins_with("Error"), "clock command rejects invalid time")
	tf.check(console.execute("day_length 240").contains("240"), "day duration configurable")
	tf.check(console.execute("day_length 0").begins_with("Error"), "zero day duration rejected")
	tf.check(console.execute("display invalid").begins_with("Error"), "display command validates mode")
	for mode: String in ["borderless", "fullscreen", "windowed"]:
		tf.check(console.execute("display " + mode).contains(mode), "display preference selects " + mode)
		tf.check(not player.is_controlling(), "display transition respects console input ownership")
	var settings := DisplaySettings.new(main.display.preference_path)
	settings.restore(main.get_window())
	tf.equal(settings.selected, "windowed", "saved display preference reloads")
	console.execute("mode creative")
	tf.check(not player.survival_mode, "creative building mode is available")
	console.execute("mode survival")
	tf.check(player.survival_mode, "survival mode is available")
	console.execute("day_length 1200")
	console.execute("time set 08:00")
	console.close()
	await _frames(4)
	tf.check(world.clock.total_minutes > 480 and player.is_controlling(), "closing console leaves the advancing clock and player input active")

func _canopy() -> void:
	tf.begin_suite("Canopy faces, capsule motion and crouch")
	var edits := []
	for x in range(12, 23):
		for z in range(8, 14):
			edits.append({"position": Vector3i(x,39,z), "block": Blocks.STONE})
	# A player-built, one-block-high overhang across a chunk seam. It cannot
	# benefit from the terrain generator's canopy sealing pass.
	for x in range(16, 19):
		for z in range(9, 12):
			edits.append({"position": Vector3i(x,41,z), "block": Blocks.LEAVES})
	var isolated := Vector3i(31,52,12)
	edits.append({"position": isolated, "block": Blocks.LEAVES})
	world.set_blocks(edits)
	player.apply_saved_transform(Vector3(14.5,40.02,10.5), [0.0,0.0])
	await _frames(5)
	# Async preparation must finish before probing one-sided physics surfaces.
	# Keep every historical face assertion, with a bounded readiness deadline.
	for _attempt in range(120):
		if world.collision_ready_for_motion(Vector3(isolated), Vector3.ZERO) and world.collision_ready_for_motion(Vector3(20, 40, 10), Vector3.ZERO):
			break
		await tree.physics_frame
	var center := Vector3(isolated) + Vector3.ONE * 0.5
	for dir: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.UP, Vector3.DOWN, Vector3.FORWARD, Vector3.BACK]:
		var query := PhysicsRayQueryParameters3D.create(center + dir * 2.5, center, 1)
		query.hit_back_faces = false
		var hit := world.get_world_3d().direct_space_state.intersect_ray(query)
		tf.check(hit.get("normal", Vector3.ZERO).is_equal_approx(dir), "outward physics face " + str(dir))
		var from := Transform3D(Basis.IDENTITY, center + dir * 3.0 - Vector3.UP * 0.85)
		var collision := KinematicCollision3D.new()
		var blocked := player.test_move(from, -dir * 3.0, collision)
		tf.check(blocked and collision.get_normal().dot(dir) > 0.95, "swept player capsule blocked on " + str(dir))
	player.teleport_to(Vector3(16.12,40.02,12.5))
	var beside := Vector3i(15,40,12)
	tf.check(world.block_intersects_aabb(beside, player.get_body_aabb()), "placement detects overlap on negative X side of capsule")
	player.set_survival_mode(false)
	player.camera.look_at(Vector3(15.85, 39.98, 12.5))
	var hit := player.building_tool._current_target()
	tf.check(hit.get("position") == beside + Vector3i.DOWN, "building ray aims at support beside player's feet")
	player.building_tool._place_block()
	tf.equal(world.get_block(beside), Blocks.AIR, "actual build action refuses to embed the negative half of the capsule")
	player.set_survival_mode(true)
	player.apply_saved_transform(Vector3(14.7,40.02,10.5), [0.0,0.0])
	await _frames(4)
	Input.action_press("move_right")
	Input.action_press("sprint")
	Input.action_press("jump")
	await _frames(2)
	Input.action_release("jump")
	await _frames(50)
	Input.action_release("sprint")
	Input.action_release("move_right")
	tf.check(player.global_position.x < 16.0 and player.global_position.y < 40.05, "jumping at canopy lip returns to the approach side (%s)" % player.position)
	Input.action_press("move_left")
	await _frames(12)
	Input.action_release("move_left")
	tf.check(player.global_position.x < 15.4, "player backs out of canopy corner under normal input")
	player.teleport_to(Vector3(16.5,45.0,10.5))
	await _frames(60)
	tf.check(player.is_on_floor() and absf(player.position.y - 42.0) < 0.02, "player lands on the visible canopy top")
	player.teleport_to(Vector3(14.9,40.02,10.5))
	await _frames(5)
	Input.action_press("crouch")
	await _frames(3)
	tf.check(player.camera.position.y < Player.EYE_HEIGHT and player.camera.position.y > 0.78, "camera lowers over multiple physics ticks")
	await _frames(15)
	tf.check(is_equal_approx(player.get_body_size().y, Player.CROUCH_HEIGHT), "Ctrl resizes the real collision shape")
	tf.check(absf(player.get_body_aabb().position.y - player.position.y) < 0.001, "shrinking keeps the feet anchored")
	var crouch_min_y := player.global_position.y
	var crouch_max_y := crouch_min_y
	for _frame in range(24):
		await tree.physics_frame
		crouch_min_y = minf(crouch_min_y, player.global_position.y)
		crouch_max_y = maxf(crouch_max_y, player.global_position.y)
	tf.check(crouch_max_y - crouch_min_y < 0.002 and player.is_on_floor(), "stationary crouch stays grounded without vertical oscillation")
	Input.action_press("move_right")
	Input.action_press("sprint")
	Input.action_press("jump")
	await _frames(48)
	Input.action_release("move_right")
	Input.action_release("sprint")
	Input.action_release("jump")
	Input.action_release("crouch")
	await _frames(16)
	tf.check(player.position.x > 16.2 and player.position.x < 17.2, "crouch enters a one-block tunnel at crouch speed despite sprint")
	tf.check(player.crouched and player.position.y < 40.02, "low ceiling blocks standing and crouched jumping")
	tf.check(player.camera.global_position.y < 41.0, "camera stays inside the crawlspace")
	main.dev_console.open()
	await _frames(3)
	tf.check(player.crouched and not player.controls_active, "console cannot change posture under a ceiling")
	main.dev_console.close()
	Input.action_press("move_left")
	await _frames(43)
	Input.action_release("move_left")
	await _frames(12)
	tf.check(not player.crouched and is_equal_approx(player.get_body_size().y, 1.7), "exit from edited canopy restores standing clearance")
	tf.check(is_equal_approx(player.camera.position.y, Player.EYE_HEIGHT), "standing camera returns to eye height")
	var standing_y := player.global_position.y
	for _cycle in range(3):
		Input.action_press("crouch")
		await _frames(15)
		Input.action_release("crouch")
		await _frames(15)
	tf.check(absf(player.global_position.y - standing_y) < 0.002 and is_equal_approx(player.get_body_size().y, Player.BODY_SIZE.y), "repeated posture changes preserve standing height and foot position")

func _generated_canopy() -> void:
	# Natural trees now render from marker columns and a shared mesh, so there is
	# no incidental LEAVES terrain to walk on. Build a deterministic stepped
	# crown inside the spawn clearing: two adjacent canopy heights exercise the
	# same capsule and crouch behaviour without depending on the seed.
	var edits := []
	for x in range(26, 30):
		for z in range(27, 31):
			edits.append({"position": Vector3i(x, 30, z), "block": Blocks.LEAVES})
	for x in range(30, 34):
		for z in range(27, 31):
			edits.append({"position": Vector3i(x, 31, z), "block": Blocks.LEAVES})
	world.set_blocks(edits)
	var ledge := Vector3i.ZERO
	var step := 0
	for z in range(2, world.chunks_z * WorldConfig.CHUNK_SIZE - 2):
		for x in range(2, world.chunks_x * WorldConfig.CHUNK_SIZE - 2):
			var left := _leaf_top(x, z)
			var right := _leaf_top(x + 1, z)
			if left > 0 and right > 0 and absi(left - right) == 1:
				ledge = Vector3i(x if left > right else x + 1, maxi(left, right) + 1, z)
				step = 1 if left > right else -1
				break
		if step != 0:
			break
	tf.check(step != 0, "the purpose-built canopy contains adjacent stepped leaf surfaces")
	if step == 0:
		return
	var start := VoxelNavigation.center_of(ledge)
	player.apply_saved_transform(start + Vector3.UP * 0.02, [0.0,0.0])
	await _frames(6)
	for _attempt in range(120):
		if world.collision_ready_for_motion(Vector3(28, 31, 29), Vector3.ZERO) and world.collision_ready_for_motion(Vector3(32, 32, 29), Vector3.ZERO):
			break
		await tree.physics_frame
	await _frames(2)
	var direction := "move_right" if step == 1 else "move_left"
	Input.action_press(direction)
	Input.action_press("jump")
	await _frames(12)
	Input.action_release("jump")
	Input.action_release(direction)
	await _frames(65)
	tf.check(player.is_on_floor() and absf(player.position.y - (start.y - 1)) < 0.02, "jump lands on the adjacent lower purpose-built crown")
	var blocked := PlayerSafety.is_body_blocked(world, player.position, player.get_body_size())
	if blocked:
		var box := PlayerSafety.body_aabb(player.position, player.get_body_size())
		var min_cell := Vector3i(floori(box.position.x), floori(box.position.y), floori(box.position.z))
		var max_cell := Vector3i(floori(box.end.x - 0.0001), floori(box.end.y - 0.0001), floori(box.end.z - 0.0001))
		for y in range(min_cell.y, max_cell.y + 1):
			for z in range(min_cell.z, max_cell.z + 1):
				for x in range(min_cell.x, max_cell.x + 1):
					var cell := Vector3i(x, y, z)
					if Blocks.is_solid(world.get_block(cell)):
						print("Generated canopy overlap: feet=%s cell=%s block=%s" % [player.position, cell, Blocks.get_display_name(world.get_block(cell))])
	tf.check(not blocked, "stepped foliage landing leaves the body clear")

func _leaf_top(x: int, z: int) -> int:
	for y in range(WorldConfig.WORLD_HEIGHT - 1, WorldGenerator.BASE_HEIGHT - 9, -1):
		var block := world.get_block(Vector3i(x,y,z))
		if Blocks.is_solid(block):
			return y if block == Blocks.LEAVES and y < 35 else -1
	return -1

func _inventory_and_input() -> void:
	tf.begin_suite("Player harvesting and inventory input")
	player.apply_saved_transform(Vector3(14.5,40.02,12.5), [0.0,0.0])
	var cell := Vector3i(14,41,9)
	world.set_block(cell, Blocks.WOOD)
	await _frames(4)
	var bag := player.survival.inventory
	var old_count := bag.count("log")
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = main.get_viewport().get_visible_rect().size * 0.5
	mouse.pressed = true
	player.building_tool._unhandled_input(mouse)
	mouse.pressed = false
	player.building_tool._unhandled_input(mouse)
	player.viewmodel._process(Viewmodel.IMPACT_TIME)
	tf.check(not player.building_tool.work.active and player.viewmodel.stance == "punch", "press and release between physics ticks still presents a punch")
	mouse.pressed = true
	Input.parse_input_event(mouse)
	# Sample well inside the harvest, after the first impact has been presented.
	await _frames(32)
	await tree.process_frame
	tf.check(player.building_tool.work.active and world.get_block(cell) == Blocks.WOOD, "holding left starts timed work through the building tool")
	tf.check(player.viewmodel.stance in ["punch", "chop"], "held harvest selects a work pose")
	tf.check(is_instance_valid(player.building_tool.fragments), "held harvest produces contact fragments")
	tf.check(player.building_tool._fracture.is_visible_in_tree(), "partial work shows a fracture on the aimed face")
	_press("inventory")
	tf.check(main.inventory_ui.visible and not player.building_tool._is_active(), "inventory captures gameplay input")
	await _frames(3)
	tf.check(not player.building_tool.work.active, "opening inventory cancels a partial harvest")
	tf.check(not player.building_tool._fracture.is_visible_in_tree(), "cancelling the harvest clears its fracture")
	mouse.pressed = false
	Input.parse_input_event(mouse)
	await _frames(3)
	_press("inventory")
	mouse.pressed = true
	Input.parse_input_event(mouse)
	# Bare-handed tree work is a sustained ten-second interaction.
	await _frames(620)
	mouse.pressed = false
	Input.parse_input_event(mouse)
	tf.equal(bag.count("log"), old_count, "harvest outside pickup range leaves the bag alone")
	player.teleport_to(Vector3(cell) + Vector3(0.5, -0.98, 0.5))
	await _frames(20)
	tf.equal(bag.count("log"), old_count + 1, "approaching the harvested voxel collects one real log")
	tf.equal(world.get_block(cell), Blocks.AIR, "collected log is absent from authoritative terrain")
	_press("inventory")
	var ui: InventoryPanel = main.inventory_ui
	var plank_count_before := bag.count("plank")
	ui.select_recipe("plank")
	ui._craft()
	ui.advance_craft(SurvivalBalance.craft_seconds("plank") + 0.1)
	tf.equal(bag.count("plank"), plank_count_before + 4, "inventory recipe button adds four planks to the player's bag")
	tf.check(ui._slots.filter(func(slot: HotbarSlot) -> bool: return slot.item_id != "").size() == bag.stacks().size(), "visible inventory reflects the resulting stacks")
	player.survival.needs.energy = 20.0
	ui.rest_requested.emit()
	tf.check(not ui.visible and player.resting_on_ground, "rest leaves the menu and starts grounded recovery")
	var start_minutes := world.clock.total_minutes
	await _frames(20)
	var expected := 20.0 + (world.clock.total_minutes - start_minutes) / 60.0 * SurvivalState.GROUND_GAIN_PER_HOUR
	tf.check(is_equal_approx(player.survival.needs.energy, expected), "standing still restores energy over world time")
	Input.action_press("move_right")
	await _frames(2)
	Input.action_release("move_right")
	tf.check(not player.resting_on_ground, "movement interrupts grounded recovery")

func _villager_work() -> void:
	tf.begin_suite("Villager work on generated terrain")
	var npc: Villager = main.npc_manager.get_by_id("vlg_2")
	for other: Villager in main.npc_manager.npcs.duplicate():
		if npc != other:
			main.npc_manager.remove_npc(other.npc_id)
	npc.set_controller(NpcController.new())
	npc.tasks.cancel(npc)
	npc.stop_moving()
	npc.position = world.spawn_position - Vector3(3,0,0)
	npc.velocity = Vector3.ZERO
	var start := npc.position
	var origin := VoxelNavigation.cell_of(world.spawn_position)
	var protected := origin + Vector3i(-2,0,1)
	var resource := origin + Vector3i(4,0,0)
	world.set_block(protected, Blocks.WOOD, true)
	world.set_block(resource, Blocks.WOOD)
	var before := npc.survival.inventory.count("log")
	npc.survival.inventory.add("stone_axe")
	# Phase 2 is memory-first, but this physics section plants its own target
	# blocks; drop earlier remembered candidates so discovery falls back to
	# the ordinary search that skips placed (built) blocks.
	npc.memory.clear()
	var saw_axe := false
	npc.tasks.submit(npc, {"action":"gather","resource":"wood"})
	for _i in range(600):
		await tree.physics_frame
		saw_axe = saw_axe or npc.model.shown_tool == "stone_axe"
		if npc.tasks.current.is_empty():
			break
	tf.equal(npc.tasks.last_result.get("status"), "completed", "one intention navigates and harvests under real physics")
	tf.check(npc.position.distance_to(start) > 1.0, "NPC physically travelled to work")
	tf.equal(npc.survival.inventory.count("log"), before + 1, "NPC received exactly the committed resource")
	tf.equal(world.get_block(resource), Blocks.AIR, "NPC removed the target from generated terrain")
	tf.check(saw_axe, "working villager displays the stone axe")
	tf.equal(world.get_block(protected), Blocks.WOOD, "NPC left the closer built log intact")
	var bag := npc.survival.inventory
	bag.add("stone_pickaxe")
	npc.memory.clear()
	var saw_pick := false
	npc.tasks.submit(npc, {"action":"gather","resource":"stone"})
	for _i in range(600):
		await tree.physics_frame
		saw_pick = saw_pick or npc.model.shown_tool == "stone_pickaxe"
		if npc.tasks.current.is_empty():
			break
	tf.check(npc.tasks.last_result.get("status") == "completed" and bag.count("stone") > 0, "Milo discovers and mines exposed spring stone with a pickaxe")
	var mining_diagnostics: Dictionary = npc.tasks.last_result.get("diagnostics", {})
	tf.check(mining_diagnostics.has("search_origin") and mining_diagnostics.has("path_probes") and mining_diagnostics.has("resource_probes"), "successful mining reports search origin and bounded probe counts")
	tf.check(saw_pick, "working villager switches to the stone pickaxe")
	# One flask restores 55 hydration and the drink cooldown is 30 s, so a
	# starting reserve of 20 is the lowest value one drink can bring above the
	# 65 recovery threshold inside this bounded wait.
	npc.survival.needs.hydration = 20.0
	for _i in range(600):
		await tree.physics_frame
		if npc.survival.needs.hydration >= 24.0:
			break
	tf.check(npc.survival.needs.hydration >= 24.0, "villager drinks then refills the empty flask at the spring")
	tf.equal(bag.count("empty_flask") + bag.count("water"), 1, "villager water use preserves container count")
	var spot := PlayerSafety.find_safe_position(world, npc.position + Vector3(1.3,0,0))
	if spot.ok:
		player.teleport_to(spot.position)
	_press("interact")
	tf.check(main.dialogue.is_open, "E opens the working villager's dialogue")
	var buttons := {}
	for button: Button in main.dialogue.find_children("*", "Button", true, false):
		buttons[button.text] = button
	var owned := bag.count("log")
	var received := player.survival.inventory.count("log")
	buttons["Take log"].pressed.emit()
	tf.check(bag.count("log") == owned - 1 and player.survival.inventory.count("log") == received + 1, "dialogue transfers one owned log between bags")
	buttons["Gather logs"].pressed.emit()
	tf.equal(npc.tasks.current.get("status"), "pending", "dialogue button submits a high-level job")
	var height := player.get_body_size().y
	Input.action_press("crouch")
	await _frames(12)
	Input.action_release("crouch")
	tf.equal(player.get_body_size().y, height, "dialogue blocks crouching while reading")
	buttons["Cancel task"].pressed.emit()
	tf.equal(npc.tasks.last_result.get("status"), "cancelled", "dialogue cancellation produces a terminal outcome")
	_press("interact")

func _needs_match(left: Dictionary, right: Dictionary, tolerance: float) -> bool:
	for key: String in SurvivalState.RATES:
		if absf(float(left.get(key, 0.0)) - float(right.get(key, 0.0))) > tolerance:
			return false
	return true

func _persistence() -> void:
	tf.begin_suite("Session migration and checkpoints")
	var npc: Villager = main.npc_manager.npcs[0]
	var bag := player.survival.inventory
	bag.add("stone_axe")
	bag.equip("stone_axe")
	player.survival.needs.satiety = 42.0
	world.clock.set_time(21, 45)
	npc.tasks.submit(npc, {"action":"move","destination":[int(world.spawn_position.x), int(world.spawn_position.y), int(world.spawn_position.z)]})
	var actor := player.survival.save_data()
	var npc_bag := npc.survival.inventory.save_data()
	var clock_data := world.clock.save_data()
	var npc_id := npc.npc_id
	var low_position := Vector3(16.5,40.002,10.5)
	player.set_body_height(Player.CROUCH_HEIGHT)
	player.teleport_to(low_position)
	tf.equal(main.save_world(), "", "full survival session saved to isolated test path")
	var saved := SaveManager.load_file(main.save_path)
	tf.check(saved.ok and saved.data.format_version == 4, "session file validates as format four")
	bag.remove("stone_axe")
	player.teleport_to(world.spawn_position)
	player.set_body_height(Player.BODY_SIZE.y)
	tf.equal(main.reload_world(), "", "full survival session reloads")
	tf.check(player.crouched and player.position.is_equal_approx(low_position) and not player.can_stand(), "saved crawling player fits the restored low ceiling")
	var restored := player.survival.save_data()
	tf.equal(restored.inventory, actor.inventory, "player inventory and equipped tool restore")
	tf.check(_needs_match(restored.needs, actor.needs, 0.1), "player survival reserves restore")
	tf.check(is_equal_approx(world.clock.total_minutes, clock_data.minutes), "day and minute restore")
	npc = main.npc_manager.get_by_id(npc_id)
	tf.equal(npc.survival.inventory.save_data(), npc_bag, "villager inventory and equipment restore")
	tf.equal(npc.tasks.current.get("status"), "pending", "loaded task revalidates before acquiring a route")
	tf.check(world.placed_resources.has(VoxelNavigation.cell_of(world.spawn_position) + Vector3i(-2,0,1)), "player-built resource protection persists")
	for version in [2,1]:
		var old: Dictionary = saved.data.duplicate(true)
		old.format_version = version
		old.erase("clock")
		old.erase("placed_resources")
		for key: String in ["survival","mode","crouched"]:
			old.player.erase(key)
		for entry: Dictionary in old.npcs:
			entry.erase("survival")
			entry.erase("tasks")
		if version == 1:
			old.erase("npcs")
		SaveManager.write_payload(old, main.save_path)
		tf.equal(main.reload_world(), "", "v%d session reloads via the normal entry point" % version)
		tf.check(not player.survival_mode and player.survival.inventory.count("water") == 1, "legacy sandbox gets creative controls and one provisioning")
		tf.equal(world.clock.minute_of_day(), 480, "legacy clock starts at 08:00")
		tf.equal(main.npc_manager.get_count(), 1 if version == 2 else 3, "legacy villager roster respected")
		await _frames(1)
