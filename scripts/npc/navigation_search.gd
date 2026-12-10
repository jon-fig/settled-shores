class_name NavigationSearch
extends RefCounted
## Resumable A*. All execution, including the synchronous wrapper, uses this core.
var start: Vector3i
var goal: Vector3i
var snapped := false
var max_nodes: int
var max_drop: int
var expanded := 0
var status := "searching"
var result: Dictionary = {}
var heap: Array[Vector3i] = []
var heap_f: Array[float] = []
var g_score := {}
var f_score := {}
var came_from := {}
var closed := {}
var walkable_cache := {}
var _world: WeakRef
var _epoch: int
var _min_cell: Vector3i
var _max_cell: Vector3i

func _init(world: VoxelWorld, start_cell: Vector3i, goal_cell: Vector3i, nodes: int, drop: int) -> void:
	start = start_cell
	goal = goal_cell
	max_nodes = maxi(1, nodes)
	max_drop = drop
	if world == null:
		_finish_failure("invalid", "no world is loaded")
		return
	_world = weakref(world)
	_epoch = world.navigation_epoch
	# A swimmer can replan from the water surface, but destinations stay on land
	# so a villager never parks in a lake to finish a task.
	var start_snap := VoxelNavigation.snap_to_walkable(world, start_cell, VoxelNavigation.SNAP_RADIUS, VoxelNavigation.SNAP_VERTICAL, true)
	if not bool(start_snap["ok"]):
		_finish_failure("invalid", "start position is not walkable")
		return
	start = start_snap["cell"]

	var goal_snap := VoxelNavigation.snap_to_walkable(world, goal_cell, VoxelNavigation.SNAP_RADIUS, VoxelNavigation.SNAP_VERTICAL, false)
	if not bool(goal_snap["ok"]):
		_finish_failure("invalid", "destination is not walkable")
		return
	goal = goal_snap["cell"]
	snapped = goal != goal_cell

	if start == goal:
		result = {
			"ok": true, "path": [] as Array[Vector3i], "error": "",
			"epoch": _epoch, "revision": world.navigation_revision,
			"nodes": 1, "cost": 0.0, "start": start, "goal": goal, "snapped": snapped,
		}
		status = "found"
		return

	heap.append(start)
	heap_f.append(VoxelNavigation._heuristic(start, goal))
	g_score[start] = 0.0
	f_score[start] = heap_f[0]
	_min_cell = start.min(goal)
	_max_cell = start.max(goal)
	world.block_changed.connect(_changed)

func advance(allowance: int) -> int:
	if status != "searching":
		return 0
	var world := _world.get_ref() as VoxelWorld
	if world == null or world.navigation_epoch != _epoch:
		cancel("invalidated")
		return 0
	var before := expanded
	while not heap.is_empty() and expanded - before < allowance and expanded < max_nodes:
		var current: Vector3i = heap[0]
		var current_f: float = heap_f[0]
		var last_index := heap.size() - 1
		heap[0] = heap[last_index]
		heap_f[0] = heap_f[last_index]
		heap.pop_back()
		heap_f.pop_back()
		var sift := 0
		while true:
			var left := sift * 2 + 1
			var right := left + 1
			var smallest := sift
			if left < heap.size() and heap_f[left] < heap_f[smallest]:
				smallest = left
			if right < heap.size() and heap_f[right] < heap_f[smallest]:
				smallest = right
			if smallest == sift:
				break
			var swap_cell: Vector3i = heap[sift]
			heap[sift] = heap[smallest]
			heap[smallest] = swap_cell
			var swap_score: float = heap_f[sift]
			heap_f[sift] = heap_f[smallest]
			heap_f[smallest] = swap_score
			sift = smallest

		if closed.has(current):
			continue
		if current_f > float(f_score.get(current, INF)) + 0.0001:
			continue
		_min_cell = _min_cell.min(current)
		_max_cell = _max_cell.max(current)
		closed[current] = true
		expanded += 1

		if current == goal:
			var path := VoxelNavigation._reconstruct(came_from, start, goal)
			result = {
				"ok": true, "path": path, "error": "",
				"epoch": _epoch, "revision": world.navigation_revision,
				"nodes": expanded, "cost": float(g_score[goal]),
				"start": start, "goal": goal, "snapped": snapped,
			}
			status = "found"
			_release_frontier()
			return expanded - before

		var current_g: float = float(g_score[current])
		for base: Dictionary in VoxelNavigation.neighbours(world, current, max_drop, walkable_cache):
			var candidate: Vector3i = base["cell"]
			if closed.has(candidate):
				continue
			var tentative := current_g + float(base["cost"])
			if tentative >= float(g_score.get(candidate, INF)):
				continue
			came_from[candidate] = current
			g_score[candidate] = tentative
			var candidate_f := tentative + VoxelNavigation._heuristic(candidate, goal)
			f_score[candidate] = candidate_f
			heap.append(candidate)
			heap_f.append(candidate_f)
			var child := heap.size() - 1
			while child > 0:
				var parent := (child - 1) / 2
				if heap_f[parent] <= heap_f[child]:
					break
				var swap_cell: Vector3i = heap[parent]
				heap[parent] = heap[child]
				heap[child] = swap_cell
				var swap_score: float = heap_f[parent]
				heap_f[parent] = heap_f[child]
				heap_f[child] = swap_score
				child = parent

	if heap.is_empty():
		_finish_failure("unreachable", "destination is unreachable")
	elif expanded >= max_nodes:
		status = "budget_exhausted"
		result = VoxelNavigation._failure("no path within %d nodes" % max_nodes, start, goal, expanded, snapped)
		result.status = status
	return expanded - before

func extend_allowance(nodes: int) -> void:
	if status == "budget_exhausted" and nodes > max_nodes:
		max_nodes = nodes
		status = "searching"
		result = {}

func cancel(reason := "cancelled") -> void:
	_finish_failure(reason, reason)

func _finish_failure(reason: String, error: String) -> void:
	status = reason
	result = VoxelNavigation._failure(error, start, goal, expanded, snapped)
	result.status = reason
	_release_frontier()

func _changed(cell: Vector3i, _block: int) -> void:
	# Include all neighbour/headroom/drop reads around the explored rectangle.
	var margin := Vector3i(4, max_drop + 4, 4)
	if cell == cell.clamp(_min_cell - margin, _max_cell + margin):
		cancel("invalidated")

func _release_frontier() -> void:
	if _world != null:
		var world := _world.get_ref() as VoxelWorld
		if world != null and world.block_changed.is_connected(_changed):
			world.block_changed.disconnect(_changed)
	heap.clear()
	heap_f.clear()
	g_score.clear()
	f_score.clear()
	came_from.clear()
	closed.clear()
	walkable_cache.clear()
