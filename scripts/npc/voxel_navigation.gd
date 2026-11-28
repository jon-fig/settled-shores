class_name VoxelNavigation
extends RefCounted
## Grid A* over the authoritative voxel world.
##
## Navigation never reads meshes or physics; it asks [VoxelWorld] whether a cell
## is walkable (air at feet and head, solid floor), so edits, save loading and
## chunk visibility cannot desynchronise it.
##
## A custom grid search is used instead of Godot's navigation mesh because the
## world is a finite, dynamically editable voxel grid: rebuilding a navigation
## mesh after every block edit would be far more expensive than one bounded A*
## query. Searches are capped by node count, so an unreachable destination
## fails quickly and predictably instead of exploring the whole world.
##
## Movement rules:
##   - four cardinal directions (no corner cutting through diagonal gaps);
##   - one-block step up;
##   - drops of up to [constant MAX_DROP] blocks, but only through open air;
##   - water surfaces are traversable with weighted costs (wading 1.5,
##     swimming 3.0), so villagers prefer dry land but can cross lakes;
##   - paths never leave the world bounds.

const DEFAULT_MAX_NODES := 1500
const WADE_COST := 1.5
const SWIM_COST := 3.0
const WATER_ENTRY_COST := 0.5
const WATER_EXIT_COST := 1.2
const MAX_STEP_UP := 1
const MAX_DROP := 3
const SNAP_RADIUS := 2
const SNAP_VERTICAL := 3
const DIRS_4 := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

## Foot cell containing a world position.
static func cell_of(position: Vector3) -> Vector3i:
	return Vector3i(floori(position.x), floori(position.y + 0.001), floori(position.z))

## Horizontal centre of a standing cell (y is the feet height).
static func center_of(cell: Vector3i) -> Vector3:
	return Vector3(float(cell.x) + 0.5, float(cell.y), float(cell.z) + 0.5)

static func is_standable(world: VoxelWorld, cell: Vector3i) -> bool:
	return world != null and world.is_walkable(cell)

## A cell an NPC can occupy while in water: the feet cell is air (or a
## decoration) directly above the topmost water block, with headroom above.
static func is_water_node(world: VoxelWorld, cell: Vector3i) -> bool:
	if world == null or not world.is_inside(cell) or not world.is_inside(cell + Vector3i.UP):
		return false
	if not Blocks.is_passable(world.get_block(cell)) or not Blocks.is_passable(world.get_block(cell + Vector3i.UP)):
		return false
	return Blocks.is_water(world.get_block(cell + Vector3i.DOWN))

## Number of connected water blocks directly under a water node (1..3).
static func water_depth(world: VoxelWorld, cell: Vector3i) -> int:
	var depth := 0
	for step in range(1, 4):
		if Blocks.is_water(world.get_block(cell - Vector3i(0, step, 0))):
			depth += 1
		else:
			break
	return depth

## Weighted traversal cost for a water node. Shallow water is waded.
static func water_cost(world: VoxelWorld, cell: Vector3i) -> float:
	return WADE_COST if water_depth(world, cell) <= 2 else SWIM_COST

static func is_traversable(world: VoxelWorld, cell: Vector3i, allow_water := true) -> bool:
	return is_standable(world, cell) or (allow_water and is_water_node(world, cell))

## Nearest walkable cell around [param cell], preferring the same height and the
## closest horizontal offset. Returns {ok, cell}.
static func snap_to_walkable(
	world: VoxelWorld,
	cell: Vector3i,
	radius := SNAP_RADIUS,
	vertical := SNAP_VERTICAL,
	allow_water := true
) -> Dictionary:
	if world == null:
		return {"ok": false, "cell": cell}
	if world.is_walkable(cell) or (allow_water and is_water_node(world, cell)):
		return {"ok": true, "cell": cell}

	var best_score := INF
	var best := cell
	var found := false
	for dy in range(-vertical, vertical + 1):
		for dz in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				var candidate := cell + Vector3i(dx, dy, dz)
				if not (world.is_walkable(candidate) or (allow_water and is_water_node(world, candidate))):
					continue
				var score := float(dx * dx + dz * dz) + float(dy * dy) * 2.0
				if score < best_score:
					best_score = score
					best = candidate
					found = true
	return {"ok": found, "cell": best}

## Finds a bounded path between two standing cells.
## Returns {ok, path: Array[Vector3i], error, nodes, cost, start, goal, snapped}.
## The path excludes [param start_cell] and ends with the (possibly snapped)
## destination. An empty path with ok=true means "already there".
static func find_path(
	world: VoxelWorld,
	start_cell: Vector3i,
	goal_cell: Vector3i,
	max_nodes := DEFAULT_MAX_NODES,
	max_drop := MAX_DROP
) -> Dictionary:
	if world == null:
		return _failure("no world is loaded", start_cell, goal_cell, 0, false)

	# A swimmer can replan from the water surface, but destinations stay on land
	# so a villager never parks in a lake to finish a task.
	var start_snap := snap_to_walkable(world, start_cell, SNAP_RADIUS, SNAP_VERTICAL, true)
	if not bool(start_snap["ok"]):
		return _failure("start position is not walkable", start_cell, goal_cell, 0, false)
	var start: Vector3i = start_snap["cell"]

	var goal_snap := snap_to_walkable(world, goal_cell, SNAP_RADIUS, SNAP_VERTICAL, false)
	if not bool(goal_snap["ok"]):
		return _failure("destination is not walkable", start, goal_cell, 0, false)
	var goal: Vector3i = goal_snap["cell"]
	var snapped := goal != goal_cell

	if start == goal:
		return {
			"ok": true, "path": [] as Array[Vector3i], "error": "",
			"nodes": 1, "cost": 0.0, "start": start, "goal": goal, "snapped": snapped,
		}

	# Binary min-heap keyed by f-score. Duplicate entries are pushed when a
	# cell improves (lazy decrease-key) and stale entries are skipped on pop.
	var heap: Array[Vector3i] = [start]
	var heap_f: Array[float] = [_heuristic(start, goal)]
	var g_score := {start: 0.0}
	var f_score := {start: _heuristic(start, goal)}
	var came_from := {}
	var closed := {}
	var expanded := 0
	# A* asks for the same cells' walkability several times (as a neighbour of
	# different nodes). Caching the answer per query cuts the dominant cost of
	# repeated chunk-dictionary lookups without allocating a region snapshot.
	var walkable_cache := {}

	while not heap.is_empty():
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
		closed[current] = true
		expanded += 1

		if current == goal:
			var path := _reconstruct(came_from, start, goal)
			return {
				"ok": true, "path": path, "error": "",
				"nodes": expanded, "cost": float(g_score[goal]),
				"start": start, "goal": goal, "snapped": snapped,
			}
		if expanded >= max_nodes:
			break

		var current_g: float = float(g_score[current])
		for base: Dictionary in neighbours(world, current, max_drop, walkable_cache):
			var candidate: Vector3i = base["cell"]
			if closed.has(candidate):
				continue
			var tentative := current_g + float(base["cost"])
			if tentative >= float(g_score.get(candidate, INF)):
				continue
			came_from[candidate] = current
			g_score[candidate] = tentative
			var candidate_f := tentative + _heuristic(candidate, goal)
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

	return _failure(
		"no path within %d nodes" % max_nodes, start, goal, expanded, snapped
	)

## Walkable cardinal neighbours with their movement cost.
static func neighbours(
	world: VoxelWorld,
	cell: Vector3i,
	max_drop: int,
	walkable_cache: Dictionary
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var cell_in_water := is_water_node(world, cell)
	for dir: Vector2i in DIRS_4:
		var base := Vector3i(cell.x + dir.x, cell.y, cell.z + dir.y)

		# Water surfaces one step above or below the current feet cell connect
		# shorelines, lake steps and the ramp out of a one-block bank.
		for dy: int in [0, 1, -1]:
			var water_cell := base + Vector3i(0, dy, 0)
			if is_water_node(world, water_cell):
				var entry := WATER_EXIT_COST if cell_in_water else WATER_ENTRY_COST
				result.append({"cell": water_cell, "cost": water_cost(world, water_cell) + entry})

		if _walkable_cached(world, base, walkable_cache):
			result.append({"cell": base, "cost": 1.0})
			continue

		var step_up := base + Vector3i.UP
		if _walkable_cached(world, step_up, walkable_cache):
			# The capsule needs headroom in the current cell to hop up.
			if Blocks.is_passable(world.get_block(cell + Vector3i.UP * 2)):
				result.append({"cell": step_up, "cost": 1.3})
			continue

		for drop in range(1, max_drop + 1):
			var landing := Vector3i(base.x, base.y - drop, base.z)
			if not _walkable_cached(world, landing, walkable_cache):
				continue
			if not _fall_is_clear(world, cell, landing):
				break
			result.append({"cell": landing, "cost": 1.0 + 0.25 * float(drop)})
			break
	return result

static func _walkable_cached(world: VoxelWorld, cell: Vector3i, cache: Dictionary) -> bool:
	var cached: Variant = cache.get(cell, null)
	if cached != null:
		return bool(cached)
	var value := world.is_walkable(cell)
	cache[cell] = value
	return value

## Every cell the body passes through on the way down must be passable.
static func _fall_is_clear(world: VoxelWorld, from_cell: Vector3i, landing: Vector3i) -> bool:
	for y in range(landing.y + 1, from_cell.y + 2):
		var cell := Vector3i(landing.x, y, landing.z)
		if world.beds.footprint.has(cell) or not Blocks.is_passable(world.get_block(cell)):
			return false
	return true

static func _heuristic(a: Vector3i, b: Vector3i) -> float:
	# Horizontal Manhattan distance: every move changes one horizontal axis, and
	# costs at least 1, so this never overestimates.
	return float(absi(a.x - b.x) + absi(a.z - b.z))

static func _reconstruct(came_from: Dictionary, start: Vector3i, goal: Vector3i) -> Array[Vector3i]:
	var path: Array[Vector3i] = []
	var cursor := goal
	var guard := 0
	while cursor != start and guard < 10000:
		guard += 1
		path.append(cursor)
		cursor = came_from.get(cursor, start)
	path.reverse()
	return path

static func _failure(
	error: String,
	start: Vector3i,
	goal: Vector3i,
	nodes: int,
	snapped: bool
) -> Dictionary:
	return {
		"ok": false, "path": [] as Array[Vector3i], "error": error,
		"nodes": nodes, "cost": 0.0, "start": start, "goal": goal, "snapped": snapped,
	}
