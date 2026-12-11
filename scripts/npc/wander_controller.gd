class_name WanderController
extends NpcController
## Deterministic local wandering: idle, pick a reachable nearby destination,
## walk there, pause, repeat. Failed destinations are remembered briefly so the
## same unreachable cell is not requested on every tick.
##
## There are no personalities, jobs, memories or LLM calls yet; this controller
## is the reference implementation of the controller interface.

const MIN_RADIUS := 3.0
const MAX_RADIUS := 11.0
const MAX_ATTEMPTS := 5
const IDLE_MIN := 0.9
const IDLE_MAX := 2.8
const PAUSE_MIN := 1.1
const PAUSE_MAX := 3.2
const BLOCKED_RECOVERY := 1.4
const FAILED_COOLDOWN := 8.0
const SENTINEL := Vector3i(2147483647, 0, 2147483647)

var rng := RandomNumberGenerator.new()
var home := Vector3i.ZERO
var request_count := 0
var failure_count := 0
var return_check_failures := 0

var _return_search: NavigationSearch
var _return_scheduler: NavigationScheduler
var _return_origin: Vector3i
var _return_goal: Vector3i

var _timer := 0.0
var _clock := 0.0
var _last_goal := SENTINEL
var _failed_goal := SENTINEL
var _failed_until := 0.0
var _recovering := false

func setup(seed_value: int, p_home: Vector3i) -> void:
	rng.seed = seed_value
	home = p_home
	_timer = rng.randf_range(IDLE_MIN, IDLE_MAX)

func controller_id() -> String:
	return "wander"

func update(npc: Node, delta: float) -> void:
	_clock += delta
	var villager := npc as Villager
	if villager == null:
		return

	if _return_search != null:
		if _return_search.status == "searching":
			return
		var safe := _return_search.status == "found" and villager.get_cell() == _return_origin
		var goal := _return_goal
		cancel_navigation()
		if safe and villager.move_to_cell(goal, VoxelNavigation.DEFAULT_MAX_NODES, NavigationPolicy.PRIORITY_IDLE):
			_last_goal = goal
		else:
			return_check_failures += 1
			_failed_goal = goal
			_failed_until = _clock + FAILED_COOLDOWN
			_timer = BLOCKED_RECOVERY
		return

	if villager.state == Villager.STATE_BLOCKED:
		if not _recovering:
			_recovering = true
			_timer = BLOCKED_RECOVERY
		_timer -= delta
		if _timer <= 0.0:
			_recovering = false
			_choose_destination(villager)
		return
	_recovering = false

	if villager.state != Villager.STATE_IDLE:
		return

	_timer -= delta
	if _timer > 0.0:
		return
	_choose_destination(villager)

func on_path_failed(_npc: Node, _reason: String) -> void:
	_recovering = true
	_timer = BLOCKED_RECOVERY

func on_interaction_finished(_npc: Node) -> void:
	_timer = rng.randf_range(PAUSE_MIN, PAUSE_MAX)

func _choose_destination(villager: Villager) -> void:
	request_count += 1
	var origin := villager.get_cell()
	for _attempt in range(MAX_ATTEMPTS):
		var angle := rng.randf() * TAU
		var distance := rng.randf_range(MIN_RADIUS, MAX_RADIUS)
		var rough := Vector3i(
			origin.x + roundi(cos(angle) * distance),
			origin.y,
			origin.z + roundi(sin(angle) * distance)
		)
		var snapped := VoxelNavigation.snap_to_walkable(villager.world, rough, 3, 4)
		if not bool(snapped["ok"]):
			continue
		var goal: Vector3i = snapped["cell"]
		if goal == _last_goal:
			continue
		if goal == _failed_goal and _clock < _failed_until:
			continue
		if villager.is_inside_tree() and villager.world.is_inside_tree():
			_return_origin = origin
			_return_goal = goal
			_return_scheduler = villager.world.navigation
			_return_search = VoxelNavigation.start_search(villager.world, goal, origin)
			_return_scheduler.submit(_return_search, villager)
			return
		if not has_safe_return(villager.world, goal, origin):
			return_check_failures += 1
			_failed_goal = goal
			_failed_until = _clock + FAILED_COOLDOWN
			continue
		if villager.move_to_cell(goal, VoxelNavigation.DEFAULT_MAX_NODES, NavigationPolicy.PRIORITY_IDLE):
			_last_goal = goal
			_timer = 0.0
			return
		failure_count += 1
		_failed_goal = goal
		_failed_until = _clock + FAILED_COOLDOWN

	# Every sample was unreachable: rest for a while instead of hammering the
	# pathfinder with the same failed requests every frame.
	_timer = rng.randf_range(IDLE_MIN, IDLE_MAX) * 1.5

func has_safe_return(world: VoxelWorld, goal: Vector3i, origin: Vector3i) -> bool:
	return bool(VoxelNavigation.find_path(world, goal, origin, VoxelNavigation.DEFAULT_MAX_NODES).ok)

func cancel_navigation() -> void:
	if _return_search != null:
		_return_scheduler.cancel(_return_search)
		_return_search = null
