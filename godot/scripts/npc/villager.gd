class_name Villager
extends CharacterBody3D
## One autonomous villager: a blocky body, a navigation path and a controller.
##
## Responsibilities are deliberately split:
##   - [VillagerModel] draws the character and its idle/walk animation;
##   - [VoxelNavigation] validates destinations and produces bounded paths;
##   - this node executes movement with real physics and owns state transitions;
##   - an [NpcController] decides *where* to go (see WanderController).
##
## Controllers only issue high-level intentions (`move_to_cell`, `stop_moving`).
## Every intention is validated here against authoritative world data, so a
## future scripted or LLM controller cannot move a villager through blocks.
##
## The developer console is not reachable from this class: villagers have no
## access to input, UI or console objects.

signal state_changed(npc_id: String, state: int)
signal path_failed(npc_id: String, reason: String)
signal arrived(npc_id: String)

const STATE_IDLE := 0
const STATE_WANDERING := 1
const STATE_INTERACTING := 2
const STATE_BLOCKED := 3
const STATE_NAMES := ["idle", "wandering", "interacting", "blocked"]

const SPEED := 2.4
const SWIM_SPEED := 1.8
const BUOYANCY := 8.0
const TURN_SPEED := 12.0
const GRAVITY := 24.0
const STEP_JUMP_VELOCITY := 8.0
## A step-up is one impulse, not a per-tick velocity overwrite: reapplying 8.0
## while already rising cancels gravity and launches the villager ~2 blocks up.
const STEP_JUMP_COOLDOWN := 0.35
const WATER_STEP_AIRTIME := 0.70
## Navigation prices 1-2 deep water as wading and 3+ as swimming. Buoyancy is
## for *any* water depth; only the animation/state uses these thresholds.
const WATER_PROBE_UP := 2
const WATER_PROBE_DOWN := 3
const SWIM_DEPTH := 3
const SWIM_EXIT_DEPTH := 2
const SWIM_ENTER_HEIGHT := 0.9
const SWIM_EXIT_HEIGHT := 1.2
## Above this much of the surface the body has left the water, so gravity and
## dry-land stepping resume even if a water block is still in the probe window.
const WATER_CONTACT_HEIGHT := 0.4
const WAYPOINT_RADIUS := 0.30
const MAX_REPLANS_PER_GOAL := 2
const STUCK_INTERVAL := 0.7
const STUCK_MIN_TRAVEL := 0.06
const STUCK_STRIKES := 2
const BODY_SIZE := Vector3(0.6, 1.6, 0.6)
const WORLD_EDGE_RECOVERY_MARGIN := 0.35

var npc_id := ""
var display_name := "Villager"
var appearance: Dictionary = {}
var world: VoxelWorld = null
var controller: NpcController = null
var model: VillagerModel = null
var survival := SurvivalState.new()
var tasks := VillagerTasks.new()
## Bounded personal resource knowledge. Both the deterministic executor and the
## LLM controller read this same memory through the task pipeline.
var memory := ResourceMemory.new()
## Local, transient failure cooldowns used for task selection and recovery.
var failures := FailureMemory.new()
var _navigation_request: NavigationSearch
var _path_budget := VoxelNavigation.DEFAULT_MAX_NODES
var _last_move_priority := NavigationPolicy.PRIORITY_WORK
## Private perception buffer. Events are copied in only when this actor can
## actually hear or observe them; despawning discards the buffer.
var inbox := PerceptionInbox.new()
var is_dead := false
var death_cause := ""
var death_controller_mode := "deterministic"
var death_started_minutes := -1.0
var death_expires_minutes := -1.0

var state := STATE_IDLE
## True while the body is swimming in deep water; drives buoyancy and swim pacing.
## Shallow water is waded with the ordinary walk cycle instead.
var swimming := false
## Water blocks under the feet at the last physics tick (0 when dry).
var swim_depth := 0
## Whether the body is buoyant on the water surface for this movement tick.
var water_contact := false
## Surface height at the last physics tick, shared with waypoint tolerance.
var water_surface_y := -INF
var destination := Vector3i.ZERO
var path: Array[Vector3i] = []
var last_failure := ""
var rest_decision := "not evaluated"
var replan_count := 0
var home_cell := Vector3i.ZERO
## Last grounded position inside the finite voxel map. Long accelerated walks
## can otherwise carry a body over the map edge, where there is no terrain to
## stop its fall and no route back to water or food.
var _last_safe_position := Vector3.ZERO
var debug_visible := false
## True while a villager with a home settlement is walking back to it.
var _home_returning := false
var _home_retry_cooldown := 0.0
var _home_failure_seen := false

var _path_index := 0
var _path_valid := true
var _replan_cooldown := 0.0
var _stuck_time := 0.0
var _stuck_waypoint := -1
var _stuck_distance := INF
var _stuck_strikes := 0
var _step_cooldown := 0.0
var _water_step_airtime := 0.0
var _dialogue_lines: Array[String] = []
var _dialogue_index := 0
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	_ensure_model()
	model.set_appearance(appearance, npc_id)
	model.set_name_text(display_name)

## Called by [NpcManager] right after the node enters the scene.
func setup(
	p_world: VoxelWorld,
	p_id: String,
	p_name: String,
	p_appearance: Dictionary,
	seed_value := 0,
	p_home := Vector3i.ZERO
) -> void:
	world = p_world
	world.beds.removed.connect(_on_bed_removed)
	npc_id = p_id
	display_name = p_name
	appearance = NpcDefinition.sanitize_appearance(p_appearance)
	_rng.seed = seed_value
	inbox.clear()
	home_cell = p_home if p_home != Vector3i.ZERO else VoxelNavigation.cell_of(get_world_position())
	if home_cell == Vector3i.ZERO:
		home_cell = VoxelNavigation.cell_of(get_world_position())
	_last_safe_position = get_world_position()
	if not world.is_walkable(VoxelNavigation.cell_of(_last_safe_position)):
		_last_safe_position = Vector3.ZERO
	_ensure_model()
	model.set_appearance(appearance, npc_id)
	model.set_world_material(world.villager_material)
	model.set_name_text(display_name)
	if controller == null:
		var wander := WanderController.new()
		wander.setup(seed_value, home_cell)
		controller = wander

func _ensure_model() -> void:
	if model != null and is_instance_valid(model):
		return
	model = VillagerModel.new()
	tasks.finished.connect(model.on_task_finished)
	tasks.rest.sleeping_changed.connect(model.set_sleeping_indicator)
	model.name = "Model"
	add_child(model)

func set_controller(value: NpcController) -> void:
	controller = value
	if controller != null and controller.has_method("setup"):
		controller.setup(_rng.randi(), home_cell)

# ---------------------------------------------------------------------------
# Intentions (validated actions)
# ---------------------------------------------------------------------------

func request_task(request: Variant) -> Dictionary:
	if is_dead or world == null or is_queued_for_deletion():
		return {"status": "failed", "reason": "Villager is unavailable."}
	return tasks.submit(self, request)

func cancel_task() -> Dictionary:
	return tasks.cancel(self)

## Requests a walk to a (possibly snapped) walkable cell.
## Returns false when the destination is unreachable within the search bound.
func move_to_cell(goal: Vector3i, max_nodes := VoxelNavigation.DEFAULT_MAX_NODES, priority := NavigationPolicy.PRIORITY_WORK) -> bool:
	if world == null or state == STATE_INTERACTING:
		return false
	stop_moving()
	replan_count = 0
	_path_budget = max_nodes
	_last_move_priority = priority
	destination = goal
	if not is_inside_tree() or not world.is_inside_tree():
		return accept_route(VoxelNavigation.find_path(world, get_cell(), goal, max_nodes))
	_navigation_request = VoxelNavigation.start_search(world, get_cell(), goal, max_nodes)
	if _navigation_request.status != "searching":
		var immediate := _navigation_request.result
		_navigation_request = null
		return accept_route(immediate)
	var extended := NavigationPolicy.EXTENDED_NODES if max_nodes == NavigationPolicy.STANDARD_NODES else max_nodes
	if not world.navigation.submit(_navigation_request, self, extended, priority):
		_navigation_request = null
		last_failure = "Navigation queue is full."
		return false
	_set_state(STATE_WANDERING)
	return true

## Accept a same-task route only from the actor's current cell and live graph.
func accept_route(result: Dictionary) -> bool:
	if not bool(result.get("ok", false)):
		last_failure = String(result.get("error", "Route unavailable."))
		return false
	var start: Vector3i = result.start
	var snapped := VoxelNavigation.snap_to_walkable(world, get_cell())
	var unchanged: bool = result.get("epoch", -1) == world.navigation_epoch and result.get("revision", -1) == world.navigation_revision
	if not snapped.ok or snapped.cell != start or (not unchanged and not VoxelNavigation.validate_path(world, start, result.path)):
		last_failure = "Route was invalidated before movement."
		return false
	destination = result.goal
	path.assign(result.path)
	_path_index = 0
	_path_valid = true
	last_failure = ""
	_stuck_strikes = 0
	_stuck_time = 0.0
	_stuck_waypoint = -1
	_set_state(STATE_IDLE if path.is_empty() else STATE_WANDERING)
	return true

func _poll_navigation() -> void:
	if _navigation_request == null or _navigation_request.status == "searching":
		return
	var result := _navigation_request.result
	_navigation_request = null
	if not accept_route(result):
		_fail(last_failure)

func stop_moving() -> void:
	if controller != null and controller.has_method("cancel_navigation"):
		controller.call("cancel_navigation")
	if _navigation_request != null:
		world.navigation.cancel(_navigation_request)
		_navigation_request = null
	path.clear()
	_path_index = 0
	_path_valid = true
	velocity.x = 0.0
	velocity.z = 0.0
	if state == STATE_WANDERING:
		_set_state(STATE_IDLE)

## World position that also works before the node enters the scene tree, which
## keeps navigation and persistence headless-testable.
func get_world_position() -> Vector3:
	return global_position if is_inside_tree() else position

func get_cell() -> Vector3i:
	return VoxelNavigation.cell_of(get_world_position())

func navigation_pending() -> bool:
	return _navigation_request != null

func is_walking() -> bool:
	return _navigation_request != null or (state == STATE_WANDERING and not path.is_empty())

func advance_needs(minutes: float) -> void:
	if is_dead:
		return
	var recovery := tasks.rest.recovery_rate(self)
	survival.advance(minutes, tasks.energy_surcharge(self), recovery)
	if recovery == SurvivalState.BED_GAIN_PER_HOUR:
		tasks.rest.slept_minutes += minutes

func _on_bed_removed(bed: Vector3i) -> void:
	tasks.rest.bed_removed(self, bed)

func is_path_valid() -> bool:
	return _path_valid

## Remaining waypoints (used by the optional debug overlay).
func get_remaining_path() -> Array[Vector3i]:
	var remaining: Array[Vector3i] = []
	for index in range(_path_index, path.size()):
		remaining.append(path[index])
	return remaining

func get_state_name() -> String:
	return STATE_NAMES[clampi(state, 0, STATE_NAMES.size() - 1)]

## A world edit near the remaining route invalidates it; the villager replans
## once instead of blindly walking into the new geometry.
func notify_block_changed(world_pos: Vector3i) -> void:
	if state != STATE_WANDERING or path.is_empty():
		return
	for index in range(_path_index, path.size()):
		var waypoint: Vector3i = path[index]
		if waypoint == world_pos:
			_path_valid = false
			return
		if (
			absi(waypoint.x - world_pos.x) <= 1
			and absi(waypoint.z - world_pos.z) <= 1
			and absi(waypoint.y - world_pos.y) <= 2
		):
			_path_valid = false
			return

# ---------------------------------------------------------------------------
# Interaction
# ---------------------------------------------------------------------------

func begin_interaction(player_position: Vector3) -> String:
	stop_moving()
	tasks.pause_for_dialogue(self)
	_set_state(STATE_INTERACTING)
	_face_towards(player_position)
	if model != null:
		model.show_tool("")
		model.animate(0.0, false, 0.0)
		model.blend_sleep_pose(VillagerRest.POSE_SECONDS, Transform3D.IDENTITY, false)
	return get_dialogue_text()

func end_interaction() -> void:
	if state == STATE_INTERACTING:
		_set_state(STATE_IDLE)
	if controller != null:
		controller.on_interaction_finished(self)

## Scripted, data-driven line. A future dialogue controller can replace the
## text without changing the UI (DialogueUi accepts plain strings).
func get_dialogue_text() -> String:
	if _dialogue_lines.is_empty():
		return "%s nods at you." % display_name
	var text := _dialogue_lines[_dialogue_index % _dialogue_lines.size()]
	_dialogue_index += 1
	return text

func set_dialogue_lines(lines: Array) -> void:
	_dialogue_lines.clear()
	for line: Variant in lines:
		_dialogue_lines.append(String(line))

## Explicit perception integration. Receiving an event never calls these;
## a future planner chooses an action through SocialPipeline.request_action().
func respond_to_event(event_id: String) -> Dictionary:
	var entry := inbox.acknowledge(event_id)
	if entry.is_empty():
		return {"ok": false, "error": "No such pending event.", "action": "respond", "task_changed": false}
	return {
		"ok": true, "error": "", "action": "respond", "task_changed": false,
		"event": entry,
	}

func suspend_for_social(event_id := "") -> Dictionary:
	var result := tasks.suspend_for_social(self)
	if bool(result.get("ok", false)) and event_id != "":
		inbox.acknowledge(event_id)
	return result

func resume_social_task() -> Dictionary:
	return tasks.resume_social()

## Bounded, serializable context for a future planner.
func get_social_context(now_seconds: float) -> Dictionary:
	var pending: Array = []
	for entry: Dictionary in inbox.pending(now_seconds):
		pending.append(WorldEvent.summary(entry))
	var task: Dictionary = {}
	if not tasks.current.is_empty():
		task = (tasks.current.get("request", {}) as Dictionary).duplicate(true)
		task["status"] = String(tasks.current.get("status", ""))
		task["maintenance"] = bool(tasks.current.get("maintenance", false))
	return {
		"actor_id": npc_id,
		"name": display_name,
		"current_task": task,
		"task_suspended": tasks.is_socially_suspended(),
		"pending_events": pending,
		"needs": survival.needs.duplicate(true),
	}

func set_debug_visible(enabled: bool) -> void:
	debug_visible = enabled
	if model != null:
		model.set_name_text(_label_text())

func _label_text() -> String:
	if not debug_visible:
		return display_name
	return "%s [%s]" % [display_name, get_state_name()]

# ---------------------------------------------------------------------------
# Physics execution
# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if world == null or world.simulation_paused or world.sim_speed > 1 or is_queued_for_deletion():
		return
	if is_dead:
		velocity.x = 0.0
		velocity.z = 0.0
		velocity.y -= GRAVITY * delta
		move_and_slide()
		return
	simulate_step(delta)

func simulate_step(delta: float) -> void:
	if is_dead:
		return
	_poll_navigation()
	_home_retry_cooldown = maxf(0.0, _home_retry_cooldown - delta)
	var tick_started := Time.get_ticks_usec() if world.profiler.enabled else 0
	if state != STATE_INTERACTING:
		# Pick a home-return goal before the task system starts low-energy rest.
		# Critical food and water needs still interrupt this task in _check_needs.
		_maybe_return_home()
		tasks.tick(self, delta)
		_maybe_return_home()
		_update_idle_controller(delta)

	# Buoyancy replaces gravity while in water. The target keeps the feet on the
	# local surface, so a villager cannot sink or be launched out of a lake.
	# One- and two-block water is waded: only deeper water uses the swim pose, so
	# a villager standing in a puddle no longer animates as if swimming.
	# Buoyancy is a property of being in water, not of the swim *animation*.
	# Gating it on `swimming` made a wading villager sink to the bed, where the
	# water-depth probe read zero and buoyancy could never re-engage.
	var water_state := _water_state()
	var surface: float = water_state["surface"]
	water_surface_y = surface
	swim_depth = int(water_state["depth"])
	var in_water := surface > -INF and global_position.y <= surface + WATER_CONTACT_HEIGHT
	water_contact = in_water
	# Separate enter/exit thresholds stop a jump from flipping the state (and
	# the pose, pace and buoyancy) on every frame at the surface.
	if swimming:
		swimming = in_water and swim_depth >= SWIM_EXIT_DEPTH and global_position.y <= surface + SWIM_EXIT_HEIGHT
	else:
		swimming = in_water and swim_depth >= SWIM_DEPTH and global_position.y <= surface + SWIM_ENTER_HEIGHT
	_water_step_airtime = maxf(0.0, _water_step_airtime - delta)
	if in_water and _water_step_airtime > 0.0:
		# Let a deliberate hop from the water surface follow a normal ballistic
		# arc. Applying buoyancy during the same step erased the upward impulse and
		# trapped waders against one-block-high banks.
		velocity.y -= GRAVITY * delta
	elif in_water:
		velocity.y = move_toward(velocity.y, (surface + 0.02 - global_position.y) * BUOYANCY, 20.0 * delta)
	elif not is_on_floor():
		velocity.y -= GRAVITY * delta
	_step_cooldown = maxf(0.0, _step_cooldown - delta)

	if state == STATE_WANDERING:
		_tick_walk(delta)
	else:
		velocity.x = move_toward(velocity.x, 0.0, SPEED * 10.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, SPEED * 10.0 * delta)

	if world == null or world.collision_ready_for_motion(global_position, velocity * delta):
		move_and_slide()
	else:
		velocity = Vector3.ZERO
	if _recover_from_world_bounds():
		return
	_update_sleep_pose(delta)

	if state == STATE_WANDERING:
		_tick_stuck(delta)
	if world.profiler.enabled:
		world.profiler.record("npc_tick", Time.get_ticks_usec() - tick_started)

func _recover_from_world_bounds() -> bool:
	if world == null:
		return false
	var position_now := get_world_position()
	var width := float(world.chunks_x * WorldConfig.CHUNK_SIZE)
	var depth := float(world.chunks_z * WorldConfig.CHUNK_SIZE)
	var outside := not position_now.is_finite() \
		or position_now.x < WORLD_EDGE_RECOVERY_MARGIN \
		or position_now.x > width - WORLD_EDGE_RECOVERY_MARGIN \
		or position_now.z < WORLD_EDGE_RECOVERY_MARGIN \
		or position_now.z > depth - WORLD_EDGE_RECOVERY_MARGIN \
		or not world.is_inside(VoxelNavigation.cell_of(position_now))
	if not outside:
		var cell := VoxelNavigation.cell_of(position_now)
		if is_on_floor() and world.is_walkable(cell):
			_last_safe_position = position_now
		return false

	var safe_position := _last_safe_position
	var safe_cell := VoxelNavigation.cell_of(safe_position)
	if safe_position == Vector3.ZERO or not world.is_walkable(safe_cell):
		var fallback := VoxelNavigation.snap_to_walkable(world, home_cell, 8, 8, false)
		if not bool(fallback.get("ok", false)):
			fallback = VoxelNavigation.snap_to_walkable(world, VoxelNavigation.cell_of(world.spawn_position), 16, 8, false)
		if not bool(fallback.get("ok", false)):
			return false
		safe_cell = fallback.cell
		safe_position = VoxelNavigation.center_of(safe_cell)
	_last_safe_position = safe_position
	global_position = safe_position
	velocity = Vector3.ZERO
	tasks.cancel_all(self, "Cancelled after leaving the playable world bounds.")
	_home_returning = false
	_set_state(STATE_IDLE)
	return true

## Home-return behavior for villagers with an assigned home settlement. A
## villager walks to a reachable destination near its home hearth when its
## energy drops below the shared threshold or during its evening/night routine.
## Urgent critical needs take priority and cancel the walk.
func _maybe_return_home() -> void:
	if world == null or state == STATE_INTERACTING:
		_home_returning = false
		return
	if not tasks.current.is_empty():
		_home_returning = false
		return
	if String(tasks.last_result.get("action", "")) == "return_home" and String(tasks.last_result.get("status", "")) == "failed" and not _home_failure_seen:
		_home_failure_seen = true
		_home_retry_cooldown = 30.0
	if tasks.rest.phase in ["entering", "sleeping", "waking"]:
		_home_returning = false
		return
	var home := world.home_settlement(npc_id)
	if home.is_empty():
		_home_returning = false
		return
	var routine := DailyRoutine.phase(world.clock, npc_id)
	var wants_return: bool = minf(survival.needs.satiety, minf(survival.needs.hydration, survival.needs.energy)) > SurvivalState.CRITICAL_RESERVE \
		and (survival.needs.energy < SurvivalBalance.HOME_RETURN_ENERGY or routine in SurvivalBalance.HOME_RETURN_ROUTINE_PHASES)
	if not wants_return:
		_home_returning = false
		return
	var target := SettlementRegistry.home_target_cell(world, home, npc_id)
	if target == Vector3i.ZERO:
		_home_returning = false
		return
	if get_cell().distance_to(target) <= SettlementRegistry.HOME_ARRIVAL_DISTANCE:
		_home_returning = true
		return
	if _home_returning:
		return
	if _home_retry_cooldown > 0.0:
		return
	var result := tasks.submit(self, {"action": "return_home"})
	if String(result.get("status", "")) == "pending":
		_home_returning = true
		_home_failure_seen = false
	else:
		_home_retry_cooldown = 30.0

## A completed home arrival must not be undone by the local controller in the
## same frame. Keep the resident at home for the active return routine; need
## tasks still run first, and controller work resumes when the routine ends.
func _update_idle_controller(delta: float) -> void:
	if tasks.current.is_empty() and controller != null:
		# Village work and survival recovery remain available at home. The
		# village controller suppresses its wandering fallback while held.
		if _home_returning and not controller is VillageController:
			return
		controller.update(self, delta)

func _tick_walk(delta: float) -> void:
	if _navigation_request != null:
		velocity.x = 0.0
		velocity.z = 0.0
		return
	if not _path_valid:
		_replan_cooldown -= delta
		if _replan_cooldown > 0.0:
			velocity.x = 0.0
			velocity.z = 0.0
			return
		_replan_cooldown = 0.25
		if not _replan_current():
			_fail("path was blocked by a world edit")
			return

	if path.is_empty() or _path_index >= path.size():
		_arrive()
		return

	var target: Vector3i = path[_path_index]
	var dx := float(target.x) + 0.5 - global_position.x
	var dz := float(target.z) + 0.5 - global_position.z
	var distance := sqrt(dx * dx + dz * dz)
	# A water node is the cell above the water; flowing levels draw below the
	# integer cell top, so compare against the actual surface height instead.
	var target_y := float(target.y)
	if water_surface_y > -INF and VoxelNavigation.is_water_node(world, target):
		target_y = water_surface_y

	if distance < WAYPOINT_RADIUS and absf(target_y - global_position.y) < 0.45:
		_path_index += 1
		if _path_index >= path.size():
			_arrive()
			return
		target = path[_path_index]
		dx = float(target.x) + 0.5 - global_position.x
		dz = float(target.z) + 0.5 - global_position.z
		distance = sqrt(dx * dx + dz * dz)

	if distance < 0.0001:
		velocity.x = 0.0
		velocity.z = 0.0
		return

	var direction := Vector2(dx / distance, dz / distance)
	var alignment := _face(direction, delta)
	# Plant the feet during a reversal, then lengthen the stride into the turn.
	var swim_pace := SWIM_SPEED if swimming else SPEED
	var pace := swim_pace * clampf(alignment * 1.5, 0.0, 1.0)

	# A one-block rise is climbed with one small hop, not a velocity overwrite
	# every tick: the latter cancels gravity and launches the villager ~2 blocks
	# up, which is the repeated jump seen while wading toward a water waypoint.
	if (
		float(target.y) > global_position.y + 0.2
		and (is_on_floor() or swimming or water_contact)
		and distance < 1.15
		and pace > 0.1
		and velocity.y <= 0.1
		and _step_cooldown <= 0.0
	):
		velocity.y = STEP_JUMP_VELOCITY
		_step_cooldown = STEP_JUMP_COOLDOWN
		if water_contact:
			_water_step_airtime = WATER_STEP_AIRTIME

	velocity.x = direction.x * pace
	velocity.z = direction.y * pace

## Topmost water surface near the body and the water blocks beneath it, or
## {-INF, 0} when dry. Scanning from above the feet means a villager that sank
## into a puddle still sees the water and receives buoyancy, instead of reading
## depth zero from inside the water and falling forever. The window is six cells
## tall, so the query stays as cheap as the old three-cell probe.
func _water_state() -> Dictionary:
	if world == null:
		return {"surface": -INF, "depth": 0}
	var cell := get_cell()
	for probe in range(WATER_PROBE_UP, -WATER_PROBE_DOWN - 1, -1):
		var y := cell.y + probe
		if y < 0 or y >= WorldConfig.WORLD_HEIGHT:
			continue
		var column := Vector3i(cell.x, y, cell.z)
		var id := world.get_block(column)
		if Blocks.is_solid(id):
			return {"surface": -INF, "depth": 0}
		if not Blocks.is_water(id):
			continue
		var depth := 0
		for below in range(y, maxi(-1, y - 8), -1):
			if Blocks.is_water(world.get_block(Vector3i(cell.x, below, cell.z))):
				depth += 1
			else:
				break
		return {"surface": float(y) + WaterMesh.height(id), "depth": depth}
	return {"surface": -INF, "depth": 0}

func _tick_stuck(delta: float) -> void:
	if _navigation_request != null:
		return
	_stuck_time += delta
	if _stuck_time < STUCK_INTERVAL:
		return
	if _path_index >= path.size():
		return
	var distance := global_position.distance_to(VoxelNavigation.center_of(path[_path_index]))
	var progressed := _stuck_waypoint != _path_index or _stuck_distance - distance >= STUCK_MIN_TRAVEL
	_stuck_waypoint = _path_index
	_stuck_distance = distance
	_stuck_time = 0.0
	if progressed:
		_stuck_strikes = 0
		return
	_stuck_strikes += 1
	if world.profiler.enabled:
		world.profiler.add_count("npc_stuck_strikes", 1)
	if _stuck_strikes < STUCK_STRIKES:
		return
	_stuck_strikes = 0
	if not _replan_current():
		_fail("stuck against terrain")

func _replan_current() -> bool:
	if world == null:
		return false
	_stuck_waypoint = -1
	replan_count += 1
	if world.profiler.enabled:
		world.profiler.add_count("npc_replans", 1)
	if replan_count > MAX_REPLANS_PER_GOAL:
		return false
	var count := replan_count
	var accepted := move_to_cell(destination, _path_budget, _last_move_priority)
	replan_count = count
	return accepted

func _arrive() -> void:
	path.clear()
	_path_index = 0
	_path_valid = true
	velocity.x = 0.0
	velocity.z = 0.0
	destination = get_cell()
	_set_state(STATE_IDLE)
	arrived.emit(npc_id)

func _fail(reason: String) -> void:
	path.clear()
	_path_index = 0
	last_failure = reason
	velocity.x = 0.0
	velocity.z = 0.0
	_set_state(STATE_BLOCKED)
	path_failed.emit(npc_id, reason)

func _face(direction: Vector2, delta: float) -> float:
	var target_yaw := atan2(-direction.x, -direction.y)
	rotation.y = rotate_toward(rotation.y, target_yaw, TURN_SPEED * delta)
	return cos(target_yaw - rotation.y)

func _face_towards(target_position: Vector3) -> void:
	var here := get_world_position()
	var dx := target_position.x - here.x
	var dz := target_position.z - here.z
	if absf(dx) < 0.001 and absf(dz) < 0.001:
		return
	rotation.y = atan2(-dx, -dz)

func _set_state(value: int) -> void:
	if state == value:
		return
	state = value
	if model != null:
		model.set_name_text(_label_text())
	state_changed.emit(npc_id, state)

func _process(delta: float) -> void:
	if world == null or world.simulation_paused:
		return
	if is_dead:
		if model != null:
			var prone := Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0.0, -0.42, 0.0))
			model.blend_sleep_pose(delta * float(maxi(1, world.last_sim_steps)), prone, true)
		return
	if model != null:
		var travelled := get_real_velocity()
		var horizontal_speed := Vector2(travelled.x, travelled.z).length()
		var activity := tasks.visual_activity()
		var pitch := 0.0
		if activity in ["wood", "stone", "food"] or FarmActions.ACTIONS.has(activity):
			var target := tasks.work_position()
			_face_towards(target)
			var offset := target - (get_world_position() + Vector3.UP * 1.40)
			pitch = clampf(atan2(offset.y, Vector2(offset.x, offset.z).length()), -0.52, 0.48)
		model.show_tool("bucket_water" if activity == "water" else (survival.inventory.equipped if activity in ["wood", "stone", "till"] else ""))
		model.animate(delta * world.last_sim_steps, state == STATE_WANDERING and horizontal_speed > 0.15, horizontal_speed, activity, pitch, is_on_floor(), swimming)

## The lie-down blend follows simulation ticks, not render frames, so it is
## deterministic in headless runs and cannot lag behind physics catch-up.
func _update_sleep_pose(delta: float) -> void:
	if world == null or model == null:
		return
	var bed := tasks.rest.reserved
	var lying := tasks.rest.pose_active() and world.beds.owner(bed) == self
	var pose := Transform3D.IDENTITY
	if lying:
		var facing: int = world.beds.entries[bed].facing
		var heading := Basis(Vector3.UP, facing * PI * 0.5)
		# A slight incline lets the heels and torso meet the quilt while
		# the deeper head rests on the pillow at the anchor end.
		var feet := VoxelNavigation.center_of(bed) + heading.z * 1.20 + Vector3.UP * (BedSites.HEIGHT + 0.126)
		var basis := heading * Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, PI * 0.5 - 0.05)
		pose = global_transform.affine_inverse() * Transform3D(basis, feet)
	model.blend_sleep_pose(delta, pose, lying)

# ---------------------------------------------------------------------------
# Diagnostics / persistence
# ---------------------------------------------------------------------------

## Merged personal and settlement candidates for one memory category. Personal
## entries win ties; a substantially closer settlement discovery can still win.
func resource_candidates(category: String, origin: Vector3i, max_distance := 48.0, limit := 6) -> Array[Dictionary]:
	var merged: Dictionary = {}
	var now_minutes := world.clock.total_minutes if world != null else -1.0
	for entry: Dictionary in memory.candidates(category, origin, max_distance, limit, now_minutes):
		entry["provenance"] = "personal"
		merged[ResourceMemory.key_of(ResourceMemory.cell_of(entry))] = entry
	if world != null:
		var settlement_id: String = world.settlement_knowledge.directory_id(npc_id, world.settlements)
		if settlement_id != "":
			for entry: Dictionary in world.settlement_knowledge.entries_for(settlement_id, category, origin, max_distance, limit, now_minutes):
				var key := ResourceMemory.key_of(ResourceMemory.cell_of(entry))
				if merged.has(key):
					continue
				entry["provenance"] = "settlement"
				entry["settlement_id"] = settlement_id
				merged[key] = entry
	var result: Array[Dictionary] = []
	for entry: Dictionary in merged.values():
		result.append(entry)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var score_a := (200.0 if bool(a.get("available", false)) else -140.0) - float(a.get("distance", 0.0)) * 4.0 - float(a.get("failures", 0)) * 45.0
		var score_b := (200.0 if bool(b.get("available", false)) else -140.0) - float(b.get("distance", 0.0)) * 4.0 - float(b.get("failures", 0)) * 45.0
		if score_a != score_b:
			return score_a > score_b
		# Deterministic tie-break so equal scores follow a stable,
		# discovery-like order (lower layer, then lower x).
		var cell_a := ResourceMemory.cell_of(a)
		var cell_b := ResourceMemory.cell_of(b)
		if cell_a.z != cell_b.z:
			return cell_a.z < cell_b.z
		return cell_a.x < cell_b.x)
	return result.slice(0, maxi(0, limit))

func knows_category(category: String) -> bool:
	if memory.has_available(category):
		return true
	if world == null:
		return false
	var settlement_id: String = world.settlement_knowledge.directory_id(npc_id, world.settlements)
	if settlement_id == "":
		return false
	var directory := world.settlement_knowledge.directory(settlement_id, false)
	return directory != null and directory.has_available(category)

## Records a discovery in personal memory and, when the villager belongs to a
## settlement, in that settlement's shared directory. Membership is looked up
## live, so leaving a settlement stops future sharing automatically.
func remember_resource(cell: Vector3i, category: String, block: int, stand: Vector3i, now_minutes: float, provenance := "discovery") -> void:
	memory.record(cell, category, block, stand, true, now_minutes, provenance)
	# New relevant knowledge permits earlier reconsideration of a local failure.
	for task_resource: String in ResourceKinds.TASK_RESOURCES:
		if String(ResourceKinds.TASK_RESOURCES[task_resource]) == category:
			failures.clear("gather", task_resource, cell)
	if category == "water":
		failures.clear("drink", "water", cell)
		failures.clear("fill_bucket", "water", cell)
	var settlement_id := ""
	if world != null:
		settlement_id = world.settlement_knowledge.directory_id(npc_id, world.settlements)
	if settlement_id != "":
		world.settlement_knowledge.record(settlement_id, cell, category, block, stand, true, now_minutes, "shared")

func forget_resource(cell: Vector3i, category: String) -> void:
	memory.mark_unavailable(cell, _now_minutes())
	var settlement_id := ""
	if world != null:
		settlement_id = world.settlement_knowledge.directory_id(npc_id, world.settlements)
	if settlement_id != "":
		world.settlement_knowledge.mark_unavailable(settlement_id, cell, _now_minutes())

func _now_minutes() -> float:
	return world.clock.total_minutes if world != null else 0.0

func get_debug_info() -> Dictionary:
	return {
		"id": npc_id,
		"name": display_name,
		"state": get_state_name(),
		"position": get_world_position(),
		"destination": destination,
		"path_length": path.size(),
		"navigation_pending": _navigation_request != null,
		"navigation_priority": NavigationPolicy.PRIORITY_NAMES[clampi(_last_move_priority, 0, NavigationPolicy.PRIORITY_NAMES.size() - 1)],
		"navigation": world.navigation.diagnostics() if world != null else {},
		"path_index": _path_index,
		"path_valid": _path_valid,
		"replans": replan_count,
		"stalled_intervals": _stuck_strikes,
		"last_failure": last_failure,
		"swimming": swimming,
		"swim_depth": swim_depth,
		"movement": "swim" if swimming else "walk",
		"rest_decision": rest_decision,
		"controller": controller.controller_id() if controller != null else "none",
		"rest": tasks.rest_context(self) if world != null else {},
		"resource_memory": {"entries": memory.count(), "categories": memory.categories(), "hits": memory.hits, "stale": memory.stale},
		"failures": failures.diagnostics(world.clock.total_minutes) if world != null else {},
		"failure_events": failures.last_events.duplicate(true),
	}

func to_save_entry() -> Dictionary:
	return {
		"survival": survival.save_data(), "tasks": tasks.save_data(),
		"id": npc_id,
		"name": display_name,
		"appearance": NpcDefinition.to_hex(appearance),
		"position": [get_world_position().x, get_world_position().y, get_world_position().z],
		"state": get_state_name(),
		"resource_memory": memory.save_data(),
		"is_dead": is_dead,
		"death_cause": death_cause,
		"death_controller_mode": death_controller_mode,
		"death_started_minutes": death_started_minutes,
		"death_expires_minutes": death_expires_minutes,
	}

func _exit_tree() -> void:
	stop_moving()
	tasks.cancel_navigation()
	tasks.farming.release()
