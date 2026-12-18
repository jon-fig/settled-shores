class_name WorldDiagnostics
extends RefCounted
## Read-only world summary for milestone diagnostics and seed comparisons.
##
## Everything is derived from the authoritative chunk byte arrays (the same data
## used by meshing, collision, navigation and harvesting). It never writes
## blocks, spawns nodes or touches save files, so it is safe for headless use.
##
## "Surface" means the highest non-air block of a column after ignoring tree
## wood, leaves and decorative plants. That keeps terrain elevation independent
## of canopy height while still reporting the material a walker would meet.

const WATER_DIRS: Array[Vector3i] = [
	Vector3i.LEFT, Vector3i.RIGHT, Vector3i.UP, Vector3i.DOWN,
	Vector3i.FORWARD, Vector3i.BACK,
]

## Counts surface columns with exposed stone, trees, plants, water and walkable
## ground, plus game-relevant resources reachable from spawn.
static func analyze(world: VoxelWorld, include_reachability := true) -> Dictionary:
	var width := world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth := world.chunks_z * WorldConfig.CHUNK_SIZE
	var total_columns := width * depth
	var min_height := WorldConfig.WORLD_HEIGHT
	var max_height := -1
	var height_sum := 0
	var elevation_distribution := {}
	var surface_counts := {}
	var water_cells := {}
	var exposed_stone := 0
	var trees := 0
	var bushes := 0
	var flowers := 0
	var tall_grass := 0
	var walkable_columns := 0
	var candidates := {"wood": [], "stone": [], "bush": [], "spring": []}
	var hash_ctx := HashingContext.new()
	hash_ctx.start(HashingContext.HASH_SHA256)

	# Canonical X/Z order so the reported hash does not depend on dictionary
	# insertion order; it matches tests/benchmarks that hash chunk arrays.
	for chunk_z in range(world.chunks_z):
		for chunk_x in range(world.chunks_x):
			var chunk_pos := Vector2i(chunk_x, chunk_z)
			var chunk: Chunk = world.chunks.get(chunk_pos)
			if chunk == null:
				continue
			hash_ctx.update(chunk.blocks)
			var origin := WorldConfig.chunk_origin(chunk_pos)
			var max_y := chunk.get_max_non_air_y()
			for local_z in range(WorldConfig.CHUNK_SIZE):
				var world_z := origin.z + local_z
				for local_x in range(WorldConfig.CHUNK_SIZE):
					var world_x := origin.x + local_x
					var surface_y := -1
					var surface_block := Blocks.AIR
					for y in range(max_y, -1, -1):
						var block := int(chunk.blocks[y * 256 + local_z * 16 + local_x])
						if block == Blocks.AIR or block == Blocks.LEAVES or block == Blocks.WOOD or Blocks.is_decoration(block):
							continue
						surface_y = y
						surface_block = block
						break
					if surface_y < 0:
						continue
					min_height = mini(min_height, surface_y)
					max_height = maxi(max_height, surface_y)
					height_sum += surface_y
					elevation_distribution[surface_y] = int(elevation_distribution.get(surface_y, 0)) + 1
					var material := Blocks.get_display_name(surface_block)
					surface_counts[material] = int(surface_counts.get(material, 0)) + 1
					if surface_block == Blocks.STONE:
						exposed_stone += 1
					if surface_block == Blocks.SPRING:
						water_cells[Vector3i(world_x, surface_y, world_z)] = true
					var above := int(chunk.blocks[(surface_y + 1) * 256 + local_z * 16 + local_x]) if surface_y + 1 <= max_y else Blocks.AIR
					if above == Blocks.WOOD:
						trees += 1
						candidates["wood"].append(Vector3i(world_x, surface_y + 1, world_z))
					elif above == Blocks.BUSH:
						bushes += 1
						candidates["bush"].append(Vector3i(world_x, surface_y + 1, world_z))
					elif above in [Blocks.FLOWER_RED, Blocks.FLOWER_YELLOW, Blocks.FLOWER_BLUE]:
						flowers += 1
					elif above == Blocks.TALL_GRASS:
						tall_grass += 1
					if surface_block == Blocks.STONE:
						candidates["stone"].append(Vector3i(world_x, surface_y, world_z))
					elif surface_block == Blocks.SPRING:
						candidates["spring"].append(Vector3i(world_x, surface_y, world_z))
					var stand := Vector3i(world_x, surface_y + 1, world_z)
					if surface_block != Blocks.SPRING and world.is_walkable(stand):
						walkable_columns += 1

	var body_areas := _water_body_areas(water_cells)
	var nearest_water := _nearest_water_distance(water_cells, world.spawn_position)
	var surface_count := height_sum / maxi(1, total_columns)
	var result := {
		"seed": world.world_seed,
		"generation_version": world.generation_version,
		"preset": WorldConfig.preset_key_for(world.chunks_x, world.chunks_z),
		"chunks_x": world.chunks_x,
		"chunks_z": world.chunks_z,
		"world_blocks": [width, WorldConfig.WORLD_HEIGHT, depth],
		"sha256": hash_ctx.finish().hex_encode(),
		"elevation": {
			"min": min_height if max_height >= 0 else 0,
			"max": max_height,
			"average": float(height_sum) / float(maxi(1, total_columns)),
			"distribution": elevation_distribution,
		},
		"surface_materials": surface_counts,
		"water": {
			"cells": water_cells.size(),
			"coverage": float(water_cells.size()) / float(maxi(1, total_columns)),
			"bodies": body_areas.size(),
			"body_areas": body_areas,
			"largest_body": body_areas[0] if not body_areas.is_empty() else 0,
			"nearest_to_spawn": nearest_water,
		},
		"exposed_stone_columns": exposed_stone,
		"trees": trees,
		"bushes": bushes,
		"flowers": flowers,
		"tall_grass": tall_grass,
		"walkable": {
			"columns": walkable_columns,
			"coverage": float(walkable_columns) / float(maxi(1, total_columns)),
		},
		# Kept for callers that want an integer average surface level.
		"surface_average": surface_count,
	}
	if include_reachability:
		result["spawn_resources"] = _spawn_resources(world)
		result["accessibility"] = _resource_access(world, candidates)
	return result

## Full walkable reachability from spawn using the same movement graph as A*.
## Returns cells reachable within a bounded expansion budget.
static func _reachable_cells(world: VoxelWorld, start: Vector3i, limit := 30000) -> Dictionary:
	var snap := VoxelNavigation.snap_to_walkable(world, start)
	if not bool(snap["ok"]):
		return {}
	var first: Vector3i = snap["cell"]
	var visited := {first: true}
	var queue: Array[Vector3i] = [first]
	var cache := {}
	var index := 0
	while index < queue.size() and index < limit:
		var cell := queue[index]
		index += 1
		for neighbour: Dictionary in VoxelNavigation.neighbours(world, cell, VoxelNavigation.MAX_DROP, cache):
			var next: Vector3i = neighbour["cell"]
			if visited.has(next):
				continue
			visited[next] = true
			queue.append(next)
	return visited

## For each resource type, reports the nearest block that a walker can actually
## stand beside and interact with, plus whether bounded A* can route to it from
## spawn. Merely existing in the world is not enough to count as accessible.
static func _resource_access(world: VoxelWorld, candidates: Dictionary) -> Dictionary:
	var spawn := world.spawn_position
	var start := Vector3i(floori(spawn.x), floori(spawn.y), floori(spawn.z))
	var reachable := _reachable_cells(world, start)
	var result := {}
	for key: String in candidates.keys():
		var list: Array = candidates[key]
		list.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
			return _horizontal_distance_squared(a, spawn) < _horizontal_distance_squared(b, spawn))
		var entry: Dictionary = {
			"candidates": list.size(),
			"nearest_distance": -1.0,
			"reachable": false,
			"villager_path": false,
		}
		if list.is_empty():
			result[key] = entry
			continue
		entry["nearest_distance"] = sqrt(_horizontal_distance_squared(list[0], spawn))
		var checked := 0
		for target: Vector3i in list:
			if checked >= 24 and key != "spring":
				break
			checked += 1
			var stand := _find_reachable_stand(world, target, reachable)
			if stand == Vector3i(-1, -1, -1):
				continue
			entry["reachable"] = true
			entry["cell"] = [target.x, target.y, target.z]
			entry["stand"] = [stand.x, stand.y, stand.z]
			entry["distance"] = sqrt(_horizontal_distance_squared(target, spawn))
			var path := VoxelNavigation.find_path(world, start, stand)
			entry["villager_path"] = bool(path["ok"])
			entry["path_nodes"] = int(path["nodes"])
			break
		result[key] = entry
	return result

static func _find_reachable_stand(world: VoxelWorld, target: Vector3i, reachable: Dictionary) -> Vector3i:
	for distance in range(1, 4):
		for dir: Vector2i in VoxelNavigation.DIRS_4:
			for dy: int in [0, 1, -1, 2, -2]:
				var stand := target - Vector3i(dir.x, 0, dir.y) * distance + Vector3i(0, -dy, 0)
				# Reachable cells include swimming nodes; an interaction position
				# must still be a real standing cell on solid ground.
				if not reachable.has(stand) or not world.is_walkable(stand):
					continue
				var eye := VoxelNavigation.center_of(stand) + Vector3.UP * 1.35
				if HarvestAction.can_reach(world, eye, target):
					return stand
	return Vector3i(-1, -1, -1)

static func _horizontal_distance_squared(cell: Vector3i, spawn: Vector3) -> float:
	var dx := float(cell.x) + 0.5 - spawn.x
	var dz := float(cell.z) + 0.5 - spawn.z
	return dx * dx + dz * dz

## Bounded breadth-first reachability from spawn using the same movement graph
## and interaction reach check as villager jobs. A resource counts only when a
## villager could stand next to it and reach it, not merely because it exists.
static func _spawn_resources(world: VoxelWorld) -> Dictionary:
	var spawn := world.spawn_position
	var start := Vector3i(floori(spawn.x), floori(spawn.y), floori(spawn.z))
	var wanted := {
		"wood": Blocks.WOOD,
		"stone": Blocks.STONE,
		"food": Blocks.BUSH,
		"water": Blocks.SPRING,
	}
	var results := {}
	for key: String in wanted.keys():
		var search := ResourceSearch.new(start)
		var result := {"status": "searching"}
		var steps := 0
		while result.get("status") == "searching" and steps < 80:
			result = search.step(world, int(wanted[key]), {})
			steps += 1
		var found: bool = result.get("status") == "found"
		var entry: Dictionary = {
			"found": found,
			"steps": steps,
			"budget_exhausted": result.get("status") == "failed" and steps >= 75,
		}
		if found:
			var cell: Vector3i = result["cell"]
			var stand: Vector3i = result["stand"]
			entry["cell"] = [cell.x, cell.y, cell.z]
			entry["stand"] = [stand.x, stand.y, stand.z]
			entry["distance"] = Vector2(float(cell.x) + 0.5 - spawn.x, float(cell.z) + 0.5 - spawn.z).length()
		results[key] = entry
	return results

## Connected water volumes by six-neighbour adjacency. Returns areas sorted from
## largest to smallest; mutated cell set is local to this call.
static func _water_body_areas(cells: Dictionary) -> Array[int]:
	var areas: Array[int] = []
	var remaining := cells.duplicate()
	for origin: Vector3i in remaining.keys():
		if not remaining.erase(origin):
			continue
		var queue: Array[Vector3i] = [origin]
		var index := 0
		while index < queue.size():
			var cell := queue[index]
			index += 1
			for direction: Vector3i in WATER_DIRS:
				var next := cell + direction
				if remaining.erase(next):
					queue.append(next)
		areas.append(index)
	areas.sort()
	areas.reverse()
	return areas

## Horizontal distance from spawn to the nearest water cell, or -1 when the
## world has no water.
static func _nearest_water_distance(cells: Dictionary, spawn: Vector3) -> float:
	var nearest := -1.0
	for cell: Vector3i in cells.keys():
		var distance := Vector2(float(cell.x) + 0.5 - spawn.x, float(cell.z) + 0.5 - spawn.z).length()
		if nearest < 0.0 or distance < nearest:
			nearest = distance
	return nearest

## Compact multi-line report for the console or a benchmark log.
static func format_summary(stats: Dictionary) -> String:
	var elevation: Dictionary = stats["elevation"]
	var water: Dictionary = stats["water"]
	var walkable: Dictionary = stats["walkable"]
	var lines: Array[String] = [
		"seed %d | %s | generation v%d | %dx%dx%d | %s" % [
			int(stats["seed"]), String(stats["preset"]), int(stats["generation_version"]),
			int(stats["world_blocks"][0]), int(stats["world_blocks"][1]), int(stats["world_blocks"][2]),
			String(stats["sha256"]).substr(0, 16),
		],
		"elevation %d..%d avg %.1f | water %.2f%% in %d bodies (largest %d)" % [
			int(elevation["min"]), int(elevation["max"]), float(elevation["average"]),
			float(water["coverage"]) * 100.0, int(water["bodies"]), int(water["largest_body"]),
		],
		"stone columns %d | trees %d | bushes %d | flowers %d | grass %d | walkable %.1f%%" % [
			int(stats["exposed_stone_columns"]), int(stats["trees"]), int(stats["bushes"]),
			int(stats["flowers"]), int(stats["tall_grass"]), float(walkable["coverage"]) * 100.0,
		],
	]
	var resources: Dictionary = stats.get("spawn_resources", {})
	if not resources.is_empty():
		var parts: Array[String] = []
		for key: String in ["wood", "stone", "food", "water"]:
			var entry: Dictionary = resources.get(key, {})
			parts.append("%s %s" % [key, ("%.1f m" % float(entry.get("distance", 0.0))) if bool(entry.get("found", false)) else "unreachable"])
		lines.append("near spawn: " + ", ".join(parts))
	return "\n".join(lines)

## Headless helper: builds a bare data-only world (no chunk nodes or meshes).
static func analyze_seed(seed_value: int, preset: String, version := WorldGenerator.GENERATION_VERSION, include_reachability := true) -> Dictionary:
	var world := VoxelWorld.new()
	var dims := WorldConfig.preset_chunks(preset)
	world.world_seed = seed_value
	world.chunks_x = dims.x
	world.chunks_z = dims.y
	world.generation_version = version
	for x in range(dims.x):
		for z in range(dims.y):
			var pos := Vector2i(x, z)
			world.chunks[pos] = Chunk.new(pos)
	world.spawn_position = WorldGenerator.generate(world.chunks, seed_value, dims.x, dims.y, version)
	var stats := analyze(world, include_reachability)
	world.free()
	return stats
