extends RefCounted
## Live physics, gameplay input and rendered model transforms on a flat fixture.

const FLOOR_Y := 43

var _main: Node
var _world: VoxelWorld
var _tree: SceneTree
var _tf: TestFramework

func run(tf: TestFramework, main: Node) -> void:
	_main = main
	_tree = main.get_tree()
	_tf = tf
	tf.begin_suite("Beds, energy and daily routines")
	_energy_and_clock()
	main.start_new_game(1234)
	_world = main.world
	var floor_edits := []
	for x in range(2, 22):
		for z in range(2, 19):
			floor_edits.append({"position": Vector3i(x, FLOOR_Y, z), "block": Blocks.PLANKS})
	_world.set_blocks(floor_edits, true)
	for i in main.npc_manager.npcs.size():
		var npc: Villager = main.npc_manager.npcs[i]
		npc.set_controller(null)
		npc.stop_moving()
		npc.global_position = Vector3(4.5 + 3.0 * i, FLOOR_Y + 1, 15.5)
	await _player_bed()
	await _villager_beds()
	# This suite deliberately starves actors. Leave later suites a fed village.
	for npc: Villager in main.npc_manager.npcs:
		npc.survival.needs.satiety = 100.0
		npc.survival.needs.hydration = 100.0
		npc.survival.pending = {"satiety": [], "hydration": []}

func _energy_and_clock() -> void:
	var idle := SurvivalState.new()
	var moving := SurvivalState.new()
	var working := SurvivalState.new()
	idle.advance(60.0)
	moving.advance(60.0, SurvivalState.MOVING_ENERGY_PER_HOUR)
	working.advance(60.0, SurvivalState.WORKING_ENERGY_PER_HOUR)
	_tf.check(is_equal_approx(idle.needs.energy, 98.2) and idle.needs.energy > moving.needs.energy and moving.needs.energy > working.needs.energy, "idle, motion and work use distinct simulated energy rates")
	idle.needs.energy = 10.0
	moving.needs.energy = 10.0
	var clock := SimulationClock.new()
	var minutes := clock.advance(50.0)
	idle.advance(minutes, 0.0, SurvivalState.GROUND_GAIN_PER_HOUR)
	moving.advance(minutes, 0.0, SurvivalState.BED_GAIN_PER_HOUR)
	_tf.check(idle.needs.energy == 16.0 and moving.needs.energy == 22.0, "one world hour restores six points on the ground or twelve in bed")
	clock.day_seconds = 600.0
	moving.advance(clock.advance(25.0), 0.0, SurvivalState.BED_GAIN_PER_HOUR)
	_tf.equal(moving.needs.energy, 34.0, "a mid-sleep clock speed change preserves hourly recovery")
	clock.set_time(23, 45)
	moving.advance(clock.advance(90.0, true), 0.0, SurvivalState.BED_GAIN_PER_HOUR)
	_tf.equal(moving.needs.energy, 34.0, "setting the time and pausing grant no sleep credit")
	moving.advance(clock.advance(150.0), 0.0, SurvivalState.BED_GAIN_PER_HOUR)
	_tf.equal(moving.needs.energy, 100.0, "several simulated hours fill energy and clamp at 100")
	for pair: Array in [[8, "morning"], [12, "day"], [20, "evening"], [0, "night"]]:
		clock.set_time(pair[0], 0)
		_tf.equal(DailyRoutine.phase(clock, "milo"), pair[1], "clock selects the expected routine phase")
	_tf.check(DailyRoutine.prefers_sleep("night", 65.0) and not DailyRoutine.prefers_sleep("evening", 65.0), "night increases the preference for sleep")
	_tf.check(DailyRoutine.rested_for_day("morning", 88) and not DailyRoutine.prefers_sleep("night", 88), "routine waking leaves a margin above the bedtime threshold")

func _player_bed() -> void:
	var player: Player = _main.player
	var bag := player.survival.inventory
	bag.add("plank", 4)
	bag.add("stick", 2)
	_tf.equal(Recipes.craft(bag, "bed"), "", "bed is crafted from existing resources")
	_tf.check(bag.count("bed") == 1 and bag.count("plank") == 0 and bag.count("stick") == 0, "crafting consumes the recipe exactly once")
	for index in Inventory.HOTBAR_SIZE:
		if bag.slot_at(index).get("item") == "bed":
			bag.select_hotbar(index)
			break
	var feet := Vector3(8.5, FLOOR_Y + 1, 9.5)
	player.apply_saved_transform(feet, [0.0, -0.60])
	await _frames(6)
	for _attempt in range(120):
		if _world.collision_ready_for_motion(feet, Vector3.ZERO):
			break
		await _tree.physics_frame
	await _frames(2)
	var origin := player.camera.global_position
	var ray := -player.camera.global_basis.z
	var hit := _world.raycast_blocks(origin, ray, BuildingTool.REACH)
	var bed: Vector3i = hit.get("position", Vector3i.ZERO) + Vector3i.UP
	_tf.check(not _world.place_bed(bed + Vector3i.UP, 2), "unsupported bed is rejected")
	_world.set_block(bed + Vector3i.FORWARD + Vector3i.UP, Blocks.DIRT)
	player.building_tool._use_active_item()
	_tf.check(bag.count("bed") == 1 and _world.beds.entries.is_empty(), "blocked headroom rolls back the placement debit")
	_world.remove_block(bed + Vector3i.FORWARD + Vector3i.UP)
	player.building_tool._use_active_item()
	_tf.check(bag.count("bed") == 0 and _world.beds.entries.has(bed), "hotbar placement spends one bed")
	if not _world.beds.entries.has(bed):
		return
	_tf.equal(_world.beds.entries[bed].facing, 2, "placement uses the player's cardinal heading")
	_tf.check(not _world.place_bed(bed, 1) and not _world.set_block(bed, Blocks.STONE) and not _world.remove_block(bed + Vector3i.DOWN), "bed footprint rejects overlap, terrain edits and support removal")
	_tf.check(not _world.is_walkable(bed) and PlayerSafety.is_body_blocked(_world, VoxelNavigation.center_of(bed)), "bed participates in navigation and safe positioning")
	for _attempt in range(120):
		if _world.collision_ready_for_motion(player.global_position, Vector3.ZERO):
			break
		await _tree.physics_frame
	await _frames(2)
	player.survival.needs.energy = 10.0
	_press("interact")
	_tf.check(player.is_sleeping() and _world.beds.owner(bed) == player and _main.hud._sleep_overlay.visible, "E claims the aimed bed and displays the sleep overlay")
	var start_time := _world.clock.total_minutes
	var start_position := player.global_position
	Input.action_press("move_forward")
	await _frames(24)
	Input.action_release("move_forward")
	var expected := 10.0 + (_world.clock.total_minutes - start_time) * SurvivalState.BED_GAIN_PER_HOUR / 60.0
	_tf.check(expected > 10.0 and is_equal_approx(player.survival.needs.energy, expected), "player recovers exactly the elapsed world minutes while sleeping")
	_tf.check(player.global_position.distance_to(start_position) < 0.05 and not player.building_tool._is_active(), "sleep freezes movement and harvesting")
	_press("interact")
	_tf.check(not player.is_sleeping() and _world.beds.owner(bed) == null and player.building_tool._is_active(), "E wakes the player and releases the bed")
	_press("interact")
	var escape := InputEventAction.new()
	escape.action = "release_mouse"
	escape.pressed = true
	_main._input(escape)
	_tf.check(not player.is_sleeping() and not _tree.paused, "Escape wakes without opening the pause menu")
	_press("interact")
	_tf.equal(_main.save_world(), "", "session saves with an occupied bed")
	_tf.equal(_main.reload_world(), "", "session reloads a bed and valid surrounding terrain")
	_tf.equal(_world.beds.entries.get(bed, {}).get("facing"), 2, "reload preserves bed orientation")
	_tf.check(not player.is_sleeping() and _world.beds.owner(bed) == null, "reload reconciles occupancy and returns player controls")
	var invalid := _world.to_save_data(player.global_position, player.get_look_angles())
	invalid.beds.append(invalid.beds[0].duplicate())
	_tf.check(_world.apply_save_data(invalid) != "" and _world.beds.entries.has(bed), "overlapping saved beds are rejected before modifying the live world")
	for npc: Villager in _main.npc_manager.npcs:
		npc.set_controller(null)
	await _frames(10)
	_press("interact")
	_tf.check(player.is_sleeping(), "reloaded bed is usable")
	_world.clock.day_seconds = 12.0
	_tf.check(await _until(func() -> bool: return not player.is_sleeping(), 280), "player automatically wakes after full simulated recovery")
	_world.clock.day_seconds = SimulationClock.DEFAULT_DURATION
	_tf.check(player.survival.needs.energy > 99.0 and not _main.hud._sleep_overlay.visible, "automatic wake follows full recovery and hides the sleep overlay")
	_press("interact")
	_tf.check(player.is_sleeping(), "bed can be used again after automatic waking")
	_tf.check(_world.remove_bed(bed) and not _world.remove_bed(bed), "removal drops exactly one bed")
	await _frames(12)
	_tf.check(not player.is_sleeping() and not _main.hud._sleep_overlay.visible, "removing an occupied bed wakes the player")
	bag = player.survival.inventory
	_world.collect_near(VoxelNavigation.center_of(bed), bag)
	_tf.equal(bag.count("bed"), 1, "removed bed uses ordinary ground pickup")
	player.building_tool._use_active_item()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	Input.parse_input_event(click)
	await _frames(44)
	click.pressed = false
	Input.parse_input_event(click)
	_tf.check(not _world.beds.entries.has(bed) and _world.drops.has(bed), "holding left click harvests an aimed bed into one pickup")
	player.teleport_to(Vector3(18.5, FLOOR_Y + 1, 7.5))

func _villager_beds() -> void:
	var npcs: Array[Villager] = _main.npc_manager.npcs
	var ada := npcs[0]
	var milo := npcs[1]
	var tess := npcs[2]
	var bed := Vector3i(10, FLOOR_Y + 1, 11)
	var second := Vector3i(15, FLOOR_Y + 1, 13)
	milo.survival.needs.energy = 52.0
	_world.place_bed(bed, 1)
	await _frames(6)
	ada.request_task({"action": "rest"})
	milo.request_task({"action": "rest"})
	await _frames(3)
	_tf.equal(_world.beds.owner(bed), ada, "deterministic rival requests give a bed one reservation")
	var winner_walking := await _until(func() -> bool: return ada.is_walking() and milo.tasks.rest.phase == "grounded", 60)
	_tf.check(winner_walking, "winner navigates and the other villager falls back")
	ada.cancel_task()
	_tf.check(_world.beds.owner(bed) == null, "cancellation releases an approaching reservation")
	milo.cancel_task()
	_world.remove_bed(bed)
	await _until(func() -> bool: return _world.drops[bed].scale.x >= 0.99, 120)
	_world.collect_near(VoxelNavigation.center_of(bed), _main.player.survival.inventory)
	milo.request_task({"action": "rest"})
	await _frames(3)
	_tf.check(milo.tasks.rest.phase == "grounded", "a villager with no nearby bed starts grounded fallback")
	var newly_placed := Vector3i(8, FLOOR_Y + 1, 12)
	_tf.check(_world.place_bed(newly_placed, 0), "a bed can be placed while another villager is grounded resting")
	var rediscovered := await _until(func() -> bool: return _world.beds.owner(newly_placed) == milo, 30)
	_tf.check(rediscovered, "active grounded rest refreshes discovery after bed placement (%s: %s; known=%s; revision=%d/%d)" % [milo.tasks.rest.phase, milo.tasks.rest.rejection, str(milo.tasks.rest.known), milo.tasks.rest._registry_revision, _world.beds.revision])
	milo.cancel_task()
	_world.remove_bed(newly_placed)
	await _until(func() -> bool: return _world.drops[newly_placed].scale.x >= 0.99, 120)
	_world.collect_near(VoxelNavigation.center_of(newly_placed), _main.player.survival.inventory)
	_tf.check(_world.place_bed(bed, 1), "the original bed site can be rebuilt after the rediscovery check")
	ada.survival.needs.energy = 30.0
	ada.request_task({"action": "rest"})
	await _frames(3)
	var rewalking := await _until(func() -> bool: return _world.beds.owner(bed) == ada and ada.is_walking(), 60)
	_tf.check(rewalking, "bed can be reserved again after cancellation")
	_world.remove_bed(bed)
	await _frames(4)
	_tf.check(not ada.is_walking() and ada.tasks.rest.phase == "grounded", "removing a bed aborts a live approach")
	ada.survival.needs.energy = 100.0
	ada.cancel_task()
	await _until(func() -> bool: return _world.drops[bed].scale.x >= 0.99, 120)
	_world.collect_near(VoxelNavigation.center_of(bed), _main.player.survival.inventory)
	_tf.check(_world.place_bed(bed, 3) and _world.place_bed(second, 0), "two differently oriented beds can be placed on the same floor")
	ada.global_position = Vector3(9.5, FLOOR_Y + 1, 14.5)
	milo.global_position = Vector3(15.5, FLOOR_Y + 1, 16.5)
	ada.survival.needs.energy = 24.0
	milo.survival.needs.energy = 24.0
	var resource := Vector3i(7, FLOOR_Y + 1, 9)
	_world.set_block(resource, Blocks.WOOD)
	tess.request_task({"action": "gather", "resource": "wood"})
	await _profile_ticks(ada, milo, tess)
	var both_sleeping := await _until(func() -> bool: return ada.tasks.rest.phase == "sleeping" and milo.tasks.rest.phase == "sleeping", 360)
	_tf.check(both_sleeping, "two villagers navigate to different beds (%s, %s)" % [ada.tasks.rest.phase, milo.tasks.rest.phase])
	_tf.check(ada.tasks.rest.reserved != milo.tasks.rest.reserved, "each sleeper retains a different reservation")
	await _frames(24)
	_tf.check(absf(ada.model.global_basis.y.y) < 0.08 and absf(milo.model.global_basis.y.y) < 0.08, "both live models lie horizontally")
	for sleeper: Villager in [ada, milo]:
		var anchor := float(sleeper.tasks.rest.reserved.y) + BedSites.HEIGHT + 0.126
		_tf.check(absf(sleeper.model.global_position.y - anchor) < 0.05,
			"%s lies on the bed instead of at the floor (expected %.3f, got %.3f)" % [sleeper.display_name, anchor, sleeper.model.global_position.y])
	_tf.check(ada.model._sleep_indicator.visible and milo.model._sleep_indicator.visible and not tess.model._sleep_indicator.visible, "only villagers asleep in beds show Zzz")
	_tf.equal(_sleep_status_count(ada.npc_id, "sleeping"), 1, "Ada publishes one actual sleep transition")
	_tf.equal(_sleep_status_count(milo.npc_id, "sleeping"), 1, "Milo publishes one actual sleep transition")
	_tf.check(_main.hud.get_notification_texts().has("Ada went to sleep."), "sleep transition reaches the activity feed")
	ada.tasks.current.remaining = 0.1
	var before: float = ada.survival.needs.energy
	await _frames(18)
	_tf.check(ada.tasks.rest.phase == "sleeping" and ada.survival.needs.energy > before and ada.tasks.current.remaining == 0.1, "a short remaining travel budget cannot time out restorative sleep")
	_tf.check(absf(ada.model.global_basis.y.dot(milo.model.global_basis.y)) < 0.08, "rotating the bed rotates the lying model")
	_tf.check(_main.dev_console.execute("npc_info " + ada.npc_id).contains('"rest_phase":"sleeping"'), "console exposes the live sleep phase")
	var removed := ada.tasks.rest.reserved
	if removed != BedSites.NONE:
		_world.remove_bed(removed)
	_tf.check(not ada.model._sleep_indicator.visible, "removing an occupied bed immediately hides Zzz")
	_tf.equal(_sleep_status_count(ada.npc_id, "awake"), 1, "bed removal publishes one wake transition")
	await _frames(23)
	_tf.check(not ada.tasks.rest.pose_active() and ada.model.transform.is_equal_approx(Transform3D.IDENTITY), "bed removal restores the model to a standing transform")
	milo.survival.needs.hydration = 5.0
	await _frames(3)
	_tf.check(milo.tasks.last_rest_result.get("status") == "interrupted", "critical thirst interrupts automatic sleep")
	_tf.check(await _until(func() -> bool: return milo.survival.needs.hydration > 5.0, 300), "the woken villager drinks and hydration recovers gradually")
	_tf.equal(_sleep_status_count(milo.npc_id, "awake"), 1, "urgent need publishes one wake transition")
	_tf.check(_world.beds.owner(second) == null and _world.beds.owner(bed) == null, "interruption leaves neither bed reserved")
	await _frames(20)
	_tf.check(milo.model.transform.is_equal_approx(Transform3D.IDENTITY), "interrupted sleep animates back to standing")
	ada.cancel_task()
	# The explicit cancellation above was an automatic rest; clear its retry
	# backoff so the following critical-exhaustion check starts a fresh attempt.
	ada.tasks._cooldowns.rest = 0.0
	var open_bed: Vector3i = _world.beds.entries.keys()[0]
	ada.survival.needs.energy = 70.0
	ada.request_task({"action": "rest"})
	_tf.check(await _until(func() -> bool: return ada.tasks.rest.phase == "sleeping", 420), "villager reaches the remaining bed")
	_world.clock.day_seconds = 12.0
	_tf.check(await _until(func() -> bool: return ada.tasks.last_rest_result.get("diagnostics", {}).get("mode") == "bed", 220), "villager completes a bed sleep with a normal wake")
	_world.clock.day_seconds = SimulationClock.DEFAULT_DURATION
	_tf.check(ada.tasks.rest.preferred == open_bed and _world.beds.owner(open_bed) == null and ada.survival.needs.energy > 99.0, "normal waking records a preference and releases an energized villager")
	var restored := VillagerTasks.new()
	_tf.equal(restored.restore(ada.tasks.save_data()), "", "villager preference checkpoint restores")
	_tf.equal(restored.rest.preferred, open_bed, "checkpoint retains a last successful bed")
	if not milo.tasks.current.is_empty():
		milo.cancel_task()
	milo.request_task({"action": "rest"})
	_tf.check(await _until(func() -> bool: return _world.beds.owner(open_bed) == milo, 60), "another villager can use the preferred bed")
	_main.npc_manager.remove_npc(milo.npc_id)
	_tf.check(_world.beds.owner(open_bed) == null, "removing the actor clears its claim immediately")
	ada.survival.needs.energy = 10.0
	_tf.check(await _until(func() -> bool: return ada.tasks.rest.phase == "sleeping", 180), "critical daytime exhaustion can claim a bed")
	ada.survival.needs.satiety = 5.0
	await _frames(2)
	_tf.check(not ada.model._sleep_indicator.visible and _world.beds.owner(open_bed) == null, "urgent hunger interrupts bed sleep, hides Zzz and releases the claim")
	_tf.check(await _until(func() -> bool: return ada.survival.needs.satiety > 5.0, 300), "the woken villager eats and satiety recovers gradually")
	await _unreachable_and_resume(ada, tess)

func _unreachable_and_resume(ada: Villager, tess: Villager) -> void:
	ada.cancel_task()
	var remote := Vector3i(19, FLOOR_Y + 1, 16)
	_world.place_bed(remote, 0)
	var edits := []
	for site: Vector3i in _world.beds.entries:
		for stand: Vector3i in _world.beds.stands(_world, site):
			edits.append({"position": stand, "block": Blocks.DIRT})
			edits.append({"position": stand + Vector3i.UP, "block": Blocks.DIRT})
	_world.set_blocks(edits)
	tess.cancel_task()
	tess.survival.needs.energy = 8.0
	tess.survival.needs.satiety = 100.0
	tess.survival.needs.hydration = 100.0
	tess.survival.inventory.add("log")
	tess.request_task({"action": "craft", "recipe": "plank"})
	await _frames(3)
	_tf.check(tess.tasks.rest.phase == "grounded" and not tess.tasks.suspended.is_empty(), "exhaustion suspends work and blocked beds lead to grounded rest")
	_tf.check(not tess.model._sleep_indicator.visible, "grounded fallback does not display Zzz")
	_world.clock.day_seconds = 6.0
	_tf.check(await _until(func() -> bool: return tess.tasks.last_rest_result.get("status") == "completed", 240), "grounded rest completes without a reachable bed")
	_world.clock.day_seconds = SimulationClock.DEFAULT_DURATION
	_tf.equal(tess.tasks.last_rest_result.get("diagnostics", {}).get("mode"), "ground", "completed fallback records the rest mode")
	_tf.check(not str(tess.tasks.last_rest_result.get("diagnostics", {}).get("bed_rejection", "")).is_empty(), "unreachable bed gives a concrete rejection")
	_tf.check(await _until(func() -> bool: return tess.survival.inventory.count("plank") == 4 and tess.tasks.suspended.is_empty(), 300), "rest resumes and revalidates the suspended recipe")
	tess.survival.needs.energy = 100.0
	tess.survival.needs.satiety = 5.0
	tess.survival.inventory.add("log")
	tess.request_task({"action": "craft", "recipe": "plank"})
	await _frames(3)
	_tf.check(tess.tasks.last_need_result.get("action") == "eat", "critical hunger interrupts ordinary crafting")
	_tf.check(await _until(func() -> bool: return tess.survival.needs.satiety > 5.0 and tess.survival.inventory.count("plank") == 8, 400), "the interrupted craft resumes after the meal")
	tess.survival.needs.energy = 68.0
	_world.clock.set_time(12, 0)
	await _frames(3)
	_tf.check(tess.tasks.current.is_empty(), "daytime leaves a moderately tired villager free to work")
	_world.clock.set_time(0, 0)
	await _frames(3)
	_tf.check(tess.tasks.current.get("request", {}).get("action") == "rest", "the same reserve starts an idle rest at night")
	var legacy := _world.to_save_data(_main.player.global_position, Vector2.ZERO)
	legacy.erase("beds")
	var empty := VoxelWorld.new()
	_tf.equal(empty.apply_save_data(legacy, true), "", "legacy save without furniture still loads")
	_tf.check(empty.beds.entries.is_empty(), "legacy saves begin with no reservations or beds")
	empty.free()

func _profile_ticks(ada: Villager, milo: Villager, worker: Villager) -> void:
	var samples: Array[float] = []
	var overlap := false
	var before := Time.get_ticks_usec()
	for _i in range(120):
		await _tree.process_frame
		var now := Time.get_ticks_usec()
		samples.append((now - before) / 1000.0)
		before = now
		overlap = overlap or (not worker.tasks.current.is_empty() and not ada.tasks.rest.phase.is_empty() and not milo.tasks.rest.phase.is_empty())
	samples.sort()
	_tf.check(overlap, "villager resource and bed execution overlap")
	print("  [bed workload] %s frames=%d median=%.2f ms p95=%.2f ms max=%.2f ms" % [DisplayServer.get_name(), samples.size(), samples[60], samples[113], samples[-1]])

func _frames(count: int) -> void:
	for _i in range(count):
		await _tree.physics_frame

func _until(condition: Callable, frames: int) -> bool:
	for _i in range(frames):
		if condition.call():
			return true
		await _tree.physics_frame
	return false

func _press(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	_main._unhandled_input(event)

func _sleep_status_count(npc_id: String, status: String) -> int:
	var count := 0
	for event: Dictionary in _main.npc_manager.events.recent(_main.npc_manager.events.get_history_size()):
		if String(event.get("type", "")) == WorldEvent.TYPE_STATUS and String(event.get("source", "")) == npc_id and String(event.get("metadata", {}).get("status", "")) == status:
			count += 1
			_tf.check(String(event.get("type", "")) != WorldEvent.TYPE_SPEECH, "sleep status is not classified as speech")
	return count
