class_name ResourceSearch
extends RefCounted
## Search reachable standing cells incrementally. Each job gets a bounded
## breadth-first search, with the same movement graph used to follow its route.

const LIMIT := 900
const CELLS_PER_TICK := 12
var _queue: Array[Vector3i] = []
var _visited := {}
var _walkable := {}
var _next := 0

func _init(start: Vector3i) -> void:
	_queue.append(start)
	_visited[start] = true

func step(world: VoxelWorld, block: int, skip: Dictionary) -> Dictionary:
	for _i in range(CELLS_PER_TICK):
		if _next >= _queue.size() or _next >= LIMIT:
			return {"status": "failed", "reason": "No reachable resource in the search area."}
		var stand := _queue[_next]
		_next += 1
		var eye := VoxelNavigation.center_of(stand) + Vector3.UP * 1.35
		for dir: Vector2i in VoxelNavigation.DIRS_4:
			var side := stand + Vector3i(dir.x, 0, dir.y)
			for dy: int in [0, 1, -1, 2]:
				var target := side + Vector3i.UP * dy
				if world.get_block(target) == block and not skip.has(target) and not world.placed_resources.has(target):
					if HarvestAction.can_reach(world, eye, target):
						return {"status": "found", "cell": target, "stand": stand}
		for neighbour: Dictionary in VoxelNavigation.neighbours(world, stand, VoxelNavigation.MAX_DROP, _walkable):
			var cell: Vector3i = neighbour.cell
			if _queue.size() < LIMIT and not _visited.has(cell):
				_queue.append(cell)
				_visited[cell] = true
	return {"status": "searching"}
