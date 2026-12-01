class_name ResourceSearch
extends RefCounted
## Search reachable standing cells incrementally. Each job gets a bounded
## breadth-first search, with the same movement graph used to follow its route.

const LIMIT := 900
const CELLS_PER_TICK := 12
const SURFACE_RADIUS := 32
const SURFACE_COLUMNS := (2 * SURFACE_RADIUS + 1) ** 2
const SURFACE_COLUMNS_PER_TICK := 64
const MAX_PATH_PROBES := 8
const PROBE_NODES := 256

var _queue: Array[Vector3i] = []
var _visited := {}
var _walkable := {}
var _next := 0
var _full_source_only := false
var _origin: Vector3i
var _column := Vector2i.ZERO
var _direction := Vector2i.RIGHT
var _columns := 0
var _probes := 0
var candidates := 0
var valid_stands := 0
var resource_probes := 0
var last_rejection := ""
var _truncated := false
var _probe_truncated := false

# Walk a square spiral so a nearby exposed resource gets an A* probe before
# the standing-cell flood spends its budget exploring unrelated terrain.
func _surface_step(world: VoxelWorld, block: int, skip: Dictionary) -> Dictionary:
	for i in range(SURFACE_COLUMNS_PER_TICK):
		if _columns >= SURFACE_COLUMNS or _probes >= MAX_PATH_PROBES:
			break
		var x := _origin.x + _column.x
		var z := _origin.z + _column.y
		_column += _direction
		if _column.x == _column.y or (_column.x > 0 and _column.x == 1 - _column.y) or (_column.x < 0 and _column.x == -_column.y):
			_direction = Vector2i(-_direction.y, _direction.x)
		_columns += 1
		var cell := Vector3i(x, 0, z)
		var chunk: Chunk = world.chunks.get(WorldConfig.world_to_chunk(cell))
		if chunk == null:
			continue
		var column_index := WorldConfig.chunk_index(WorldConfig.local_from_world(cell))
		var layer_size := WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
		for y in range(chunk.get_max_non_air_y(), -1, -1):
			cell.y = y
			var material := int(chunk.blocks[y * layer_size + column_index])
			if _matches(material, block) and not skip.has(cell) and not world.placed_resources.has(cell):
				candidates += 1
				resource_probes += 1
				for dir in _interaction_directions(block):
					var side := cell + Vector3i(dir.x, 0, dir.y)
					for dy in [1, 0, -1, 2]:
						var stand := side + Vector3i.UP * int(dy)
						if world.is_walkable(stand) and HarvestAction.can_reach(world, VoxelNavigation.center_of(stand) + Vector3.UP * 1.35, cell):
							valid_stands += 1
							_probes += 1
							var route := VoxelNavigation.find_path(world, _origin, stand, PROBE_NODES)
							_probe_truncated = _probe_truncated or (not route.ok and route.nodes >= PROBE_NODES)
							if route.ok:
								return {"status": "found", "cell": cell, "stand": stand}
							last_rejection = "Resource interaction position is unreachable."
							return {}
			if material != Blocks.AIR and material != Blocks.LEAVES and not Blocks.is_decoration(material):
				break
	return {}

func _init(start: Vector3i, full_source_only := false) -> void:
	_full_source_only = full_source_only
	_origin = start
	_queue.append(start)
	_visited[start] = true

func step(world: VoxelWorld, block: int, skip: Dictionary) -> Dictionary:
	if _next > 0 and _columns < SURFACE_COLUMNS and _probes < MAX_PATH_PROBES:
		var surface := _surface_step(world, block, skip)
		if not surface.is_empty():
			return surface
	for _i in range(CELLS_PER_TICK):
		if _next >= _queue.size() or _next >= LIMIT:
			if _columns < SURFACE_COLUMNS and _probes < MAX_PATH_PROBES:
				return {"status": "searching"}
			var code := "RESOURCE_NOT_FOUND"
			if _truncated or _probe_truncated or _probes >= MAX_PATH_PROBES:
				code = "SEARCH_BUDGET_EXHAUSTED"
			elif candidates > 0:
				code = "RESOURCE_UNREACHABLE" if valid_stands else "NO_VALID_INTERACTION_POSITION"
			return {
				"status": "failed", "code": code,
				"reason": "No reachable resource in the search area (%s)." % code,
				"search_origin": [ _origin.x, _origin.y, _origin.z ],
				"resource": block, "cells": _next, "columns": _columns,
				"candidates": candidates, "valid_stands": valid_stands,
				"resource_probes": resource_probes, "path_probes": _probes,
				"budget_exhausted": code == "SEARCH_BUDGET_EXHAUSTED",
				"last_rejection": last_rejection,
			}
		var stand := _queue[_next]
		_next += 1
		var eye := VoxelNavigation.center_of(stand) + Vector3.UP * 1.35
		for dir: Vector2i in _interaction_directions(block):
			var side := stand + Vector3i(dir.x, 0, dir.y)
			for dy: int in [0, 1, -1, 2, -2]:
				var target := side + Vector3i.UP * dy
				if _matches(world.get_block(target), block) and not skip.has(target) and not world.placed_resources.has(target):
					candidates += 1
					resource_probes += 1
					if HarvestAction.can_reach(world, eye, target):
						return {"status": "found", "cell": target, "stand": stand}
		for neighbour: Dictionary in VoxelNavigation.neighbours(world, stand, VoxelNavigation.MAX_DROP, _walkable):
			var cell: Vector3i = neighbour.cell
			if _queue.size() >= LIMIT and not _visited.has(cell):
				_truncated = true
			if _queue.size() < LIMIT and not _visited.has(cell):
				_queue.append(cell)
				_visited[cell] = true
	return {"status": "searching"}

func matches_origin(cell: Vector3i) -> bool:
	return cell == _origin

func diagnostics() -> Dictionary:
	return {
		"search_origin": [_origin.x, _origin.y, _origin.z],
		"candidates": candidates, "valid_stands": valid_stands,
		"resource_probes": resource_probes, "path_probes": _probes,
		"cells": _next, "columns": _columns, "budget_exhausted": _truncated or _probe_truncated or _probes >= MAX_PATH_PROBES,
		"last_rejection": last_rejection,
	}

## A spring search also accepts every flowing level, so villagers can drink from
## shallow flowing water as well as full sources.
func _matches(material: int, wanted: int) -> bool:
	if _full_source_only:
		return material == Blocks.SPRING
	# Legacy generated bushes remain valid food in old saves.
	if wanted == Blocks.BERRY_BUSH:
		return material in [Blocks.BERRY_BUSH, Blocks.BUSH]
	if wanted == Blocks.WOOD:
		return material == Blocks.WOOD or Blocks.is_tree(material)
	return Blocks.is_water(material) if wanted == Blocks.SPRING else material == wanted

static func _interaction_directions(block: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for distance in range(1, 4 if block == Blocks.SPRING else 2):
		for dir: Vector2i in VoxelNavigation.DIRS_4:
			result.append(dir * distance)
	return result
