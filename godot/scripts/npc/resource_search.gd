class_name ResourceSearch
extends RefCounted
## Bounded discovery and resumable route probes, using the authoritative graph.
const LIMIT := NavigationPolicy.STANDARD_FLOOD
const CELLS_PER_TICK := 12
const SURFACE_RADIUS := NavigationPolicy.RADIUS
const SURFACE_COLUMNS := (2 * SURFACE_RADIUS + 1) ** 2
const SURFACE_COLUMNS_PER_TICK := 64
const MAX_PATH_PROBES := NavigationPolicy.CANDIDATES
const PROBE_NODES := NavigationPolicy.STANDARD_NODES

var probe_nodes := PROBE_NODES
var max_path_probes := MAX_PATH_PROBES
var limit := LIMIT
var surface_radius := SURFACE_RADIUS
var expanded_nodes := 0
var candidates := 0
var valid_stands := 0
var resource_probes := 0
var last_rejection := ""
var status := "searching"
var result: Dictionary = {}
# Scheduler-compatible interface; probe escalation is managed internally.
var max_nodes := 0
var _extended_nodes: int
var _extended_flood: int
var _min_flood: Vector3i
var _max_flood: Vector3i
var _actor_origin: Vector3i
var _origin: Vector3i
var _full_source_only: bool
var _queue: Array[Vector3i] = []
var _visited := {}
var _parents := {}
var _walkable := {}
var _next := 0
var _column := Vector2i.ZERO
var _direction := Vector2i.RIGHT
var _columns := 0
var _surface_columns: int
var _probes := 0
var _scanned_columns := {}
var _seen_candidates := {}
var _seen_stands := {}
var _any_matching_voxel := false
var _unattempted := 0
var _unreachable := 0
var _truncated_paths := 0
var _flood_truncated := false
var _extended := false
var _probe: NavigationSearch
var _probe_cell: Vector3i
var _probe_stand: Vector3i
var _world: WeakRef
var _epoch := -1
var _block := 0
var _skip := {}
var _scheduler: NavigationScheduler
var _owner: WeakRef
var _submitted := false
var priority := NavigationPolicy.PRIORITY_WORK
var _started_usec := 0
var _slice := 0

func _init(start: Vector3i, full_source_only := false, budgets: Dictionary = {}) -> void:
	_actor_origin = start
	_origin = start
	_min_flood = start
	_max_flood = start
	_full_source_only = full_source_only
	probe_nodes = clampi(int(budgets.get("probe_nodes", PROBE_NODES)), 1, 16384)
	max_path_probes = clampi(int(budgets.get("max_path_probes", MAX_PATH_PROBES)), 1, 32)
	limit = clampi(int(budgets.get("limit", LIMIT)), 1, 16000)
	surface_radius = clampi(int(budgets.get("surface_radius", SURFACE_RADIUS)), 1, 64)
	_extended_nodes = int(budgets.get("extended_nodes", probe_nodes if budgets.has("probe_nodes") else NavigationPolicy.EXTENDED_NODES))
	_extended_nodes = clampi(_extended_nodes, probe_nodes, 16384)
	_extended_flood = int(budgets.get("extended_flood", limit if budgets.has("limit") else NavigationPolicy.EXTENDED_FLOOD))
	_extended_flood = clampi(_extended_flood, limit, 16000)
	_surface_columns = (2 * surface_radius + 1) ** 2
	_queue.append(start)
	_visited[start] = true

func schedule_with(scheduler: NavigationScheduler, owner: Object, p_priority := NavigationPolicy.PRIORITY_WORK) -> void:
	_scheduler = scheduler
	_owner = weakref(owner)
	priority = clampi(int(p_priority), NavigationPolicy.PRIORITY_URGENT, NavigationPolicy.PRIORITY_IDLE)

func step(world: VoxelWorld, block: int, skip: Dictionary) -> Dictionary:
	if _world == null:
		# Route acceptance checks the actor's snapped start, even when their
		# physical feet lie partway up a step. Seed both searches from it.
		var snapped := VoxelNavigation.snap_to_walkable(world, _actor_origin)
		if snapped.ok and snapped.cell != _origin:
			_origin = snapped.cell
			_queue[0] = _origin
			_visited.clear()
			_visited[_origin] = true
			_min_flood = _origin
			_max_flood = _origin
		_world = weakref(world)
		_epoch = world.navigation_epoch
		_block = block
		_skip = skip.duplicate()
		_started_usec = Time.get_ticks_usec()
		world.block_changed.connect(_changed)
	if status == "searching":
		if _scheduler == null:
			advance(128)
		elif not _submitted:
			_submitted = _scheduler.submit(self, _owner.get_ref(), 0, priority)
	return {"status": "searching"} if status == "searching" else result

func advance(allowance: int) -> int:
	if status != "searching":
		return 0
	var world := _world.get_ref() as VoxelWorld
	if world == null or world.navigation_epoch != _epoch:
		cancel("invalidated")
		return 0
	var spent := 0
	while spent < allowance and status == "searching":
		if _probe != null:
			var before := _probe.expanded
			_probe.advance(1)
			expanded_nodes += _probe.expanded - before
			spent += 1
			if _probe.status == "budget_exhausted" and _probe.max_nodes < _extended_nodes:
				_extended = true
				_probe.extend_allowance(_extended_nodes)
			if _probe.status == "searching":
				continue
			if _probe.status == "found":
				_found(_probe_cell, _probe_stand, _probe.result.path)
				break
			if _probe.status == "invalidated":
				cancel("invalidated")
				break
			if _probe.status == "budget_exhausted":
				_truncated_paths += 1
			else:
				_unreachable += 1
			last_rejection = "Resource interaction position is unresolved." if _probe.status == "budget_exhausted" else "Resource interaction position is unreachable."
			_probe.cancel()
			_probe = null
			continue
		# Preserve the surface/flood ratio, but each unit can yield to other NPCs.
		var surface_turn := _slice % 76 < 64 and _next > 0
		_slice += 1
		if _columns < _surface_columns and (surface_turn or _next >= mini(limit, _queue.size())):
			_surface_column(world)
			spent += 1
		elif _next < mini(limit, _queue.size()):
			_flood_cell(world)
			spent += 1
		else:
			if _next < _queue.size() and limit < _extended_flood and not _absence_proven():
				limit = _extended_flood
				_extended = true
				continue
			_finish()
	return spent

func _surface_column(world: VoxelWorld) -> void:
	var x := _origin.x + _column.x
	var z := _origin.z + _column.y
	_column += _direction
	if _column.x == _column.y or (_column.x > 0 and _column.x == 1 - _column.y) or (_column.x < 0 and _column.x == -_column.y):
		_direction = Vector2i(-_direction.y, _direction.x)
	_columns += 1
	_scanned_columns[Vector2i(x, z)] = true
	var cell := Vector3i(x, 0, z)
	var chunk: Chunk = world.chunks.get(WorldConfig.world_to_chunk(cell))
	if chunk == null:
		return
	var column_index := WorldConfig.chunk_index(WorldConfig.local_from_world(cell))
	var layer_size := WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
	# A bounded per-column presence check proves absence even for side-exposed
	# resources without mistaking an incomplete flood for exhaustive discovery.
	if not _any_matching_voxel:
		for y in range(chunk.get_max_non_air_y() + 1):
			cell.y = y
			if _eligible(world, cell, int(chunk.blocks[y * layer_size + column_index])):
				_any_matching_voxel = true
				break
	for y in range(chunk.get_max_non_air_y(), -1, -1):
		cell.y = y
		var material := int(chunk.blocks[y * layer_size + column_index])
		if _eligible(world, cell, material):
			_record_candidate(cell)
			var stands: Array[Vector3i] = []
			for dir: Vector2i in _interaction_directions(_block):
				for dy: int in [1, 0, -1, 2]:
					var stand := cell + Vector3i(dir.x, dy, dir.y)
					if world.is_walkable(stand) and HarvestAction.can_reach(world, VoxelNavigation.center_of(stand) + Vector3.UP * 1.35, cell):
						stands.append(stand)
			valid_stands += stands.size()
			# Keep original deterministic first approach; deduplicate equivalent goals.
			for stand: Vector3i in stands:
				if _seen_stands.has(stand):
					continue
				if _probes >= max_path_probes:
					_unattempted += 1
					break
				_seen_stands[stand] = true
				_probes += 1
				_probe_cell = cell
				_probe_stand = stand
				_probe = VoxelNavigation.start_search(world, _origin, stand, probe_nodes)
				# Other valid stands have not been ruled out by this one probe.
				_unattempted += maxi(0, stands.size() - 1)
				return
		if material != Blocks.AIR and material != Blocks.LEAVES and not Blocks.is_decoration(material):
			break

func _flood_cell(world: VoxelWorld) -> void:
	var stand := _queue[_next]
	_min_flood = _min_flood.min(stand)
	_max_flood = _max_flood.max(stand)
	_next += 1
	var eye := VoxelNavigation.center_of(stand) + Vector3.UP * 1.35
	for dir: Vector2i in _interaction_directions(_block):
		for dy: int in [0, 1, -1, 2, -2]:
			var target := stand + Vector3i(dir.x, dy, dir.y)
			if _eligible(world, target, world.get_block(target)):
				_record_candidate(target)
				if HarvestAction.can_reach(world, eye, target):
					_found(target, stand, VoxelNavigation._reconstruct(_parents, _origin, stand))
					return
	for neighbour: Dictionary in VoxelNavigation.neighbours(world, stand, VoxelNavigation.MAX_DROP, _walkable):
		var cell: Vector3i = neighbour.cell
		if _visited.has(cell):
			continue
		if _queue.size() >= _extended_flood:
			_flood_truncated = true
			continue
		_queue.append(cell)
		_visited[cell] = true
		_parents[cell] = stand

func _eligible(world: VoxelWorld, cell: Vector3i, material: int) -> bool:
	return _matches(material, _block) and not _skip.has(cell) and not world.placed_resources.has(cell)

func _record_candidate(cell: Vector3i) -> void:
	resource_probes += 1
	if not _seen_candidates.has(cell):
		_seen_candidates[cell] = true
		candidates += 1

func _absence_proven() -> bool:
	return not _any_matching_voxel and candidates == 0 and _columns >= _surface_columns

func _finish() -> void:
	var flood_complete := _next >= _queue.size() and not _flood_truncated
	var code := "SEARCH_BUDGET_EXHAUSTED"
	if _absence_proven() or (candidates == 0 and flood_complete and _columns >= _surface_columns):
		code = "RESOURCE_NOT_FOUND"
	elif flood_complete and _columns >= _surface_columns and _unattempted == 0 and _truncated_paths == 0:
		code = "RESOURCE_UNREACHABLE" if valid_stands > 0 else "NO_VALID_INTERACTION_POSITION"
	status = "failed"
	result = diagnostics()
	result.merge({"status": status, "code": code, "resource": _block,
		"budget_exhausted": code == "SEARCH_BUDGET_EXHAUSTED",
		"reason": "No reachable match before the search budget ran out (%s); the search area was not fully checked." % code if code == "SEARCH_BUDGET_EXHAUSTED" else "No matching resource with a reachable approach in the search area (%s)." % code}, true)
	_disconnect()

func _found(cell: Vector3i, stand: Vector3i, path: Array) -> void:
	status = "found"
	result = {"status": status, "cell": cell, "stand": stand, "path": path, "start": _origin, "epoch": _epoch, "revision": (_world.get_ref() as VoxelWorld).navigation_revision}
	_disconnect()

func cancel(reason := "cancelled") -> void:
	if _scheduler != null:
		_scheduler.remove(self)
	status = reason
	result = {"status": "failed", "code": reason.to_upper(), "reason": "Resource search " + reason + "."}
	if _probe != null:
		_probe.cancel(reason)
	_disconnect()
	_queue.clear()
	_visited.clear()
	_parents.clear()
	_walkable.clear()

func _disconnect() -> void:
	if _world != null:
		var world := _world.get_ref() as VoxelWorld
		if world != null and world.block_changed.is_connected(_changed):
			world.block_changed.disconnect(_changed)

func _changed(cell: Vector3i, _material: int) -> void:
	var in_surface := _scanned_columns.has(Vector2i(cell.x, cell.z))
	var in_flood := cell == cell.clamp(_min_flood - Vector3i(4, 7, 4), _max_flood + Vector3i(4, 7, 4))
	if in_surface or in_flood:
		cancel("invalidated")

func matches_origin(cell: Vector3i) -> bool:
	return cell == _actor_origin

func diagnostics() -> Dictionary:
	return {"search_origin": [_origin.x, _origin.y, _origin.z], "candidates": candidates,
		"valid_stands": valid_stands, "resource_probes": resource_probes, "path_probes": _probes,
		"cells": _next, "columns": _columns, "expanded_nodes": expanded_nodes,
		"area_complete": _columns >= _surface_columns, "surface_complete": _columns >= _surface_columns,
		"flood_complete": _next >= _queue.size() and not _flood_truncated,
		"walk_truncated": _flood_truncated or _next < _queue.size(), "path_truncated": _truncated_paths > 0,
		"unreachable_paths": _unreachable, "unresolved_paths": _truncated_paths,
		"unattempted_stands": _unattempted, "surface_radius": surface_radius,
		"probe_budget": probe_nodes, "probe_limit": max_path_probes, "flood_limit": limit,
		"stage": "extended" if _extended else "standard", "last_rejection": last_rejection,
		"elapsed_usec": Time.get_ticks_usec() - _started_usec if _started_usec else 0,
		"budget_exhausted": status == "failed" and result.get("code", "") == "SEARCH_BUDGET_EXHAUSTED"}
## A spring search also accepts every flowing level, so villagers can drink from
## shallow flowing water as well as full sources.
func _matches(material: int, wanted: int) -> bool:
	if _full_source_only:
		return material == Blocks.SPRING
	# Legacy generated bushes remain valid food in old saves.
	if wanted == Blocks.BERRY_BUSH:
		return material in [Blocks.BERRY_BUSH, Blocks.BUSH]
	if wanted == Blocks.WOOD:
		return Items.yields_logs(material)
	return Blocks.is_water(material) if wanted == Blocks.SPRING else material == wanted

static func _interaction_directions(block: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for distance in range(1, 4 if block == Blocks.SPRING else 2):
		for dir: Vector2i in VoxelNavigation.DIRS_4:
			result.append(dir * distance)
	return result
