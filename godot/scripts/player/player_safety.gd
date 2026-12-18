class_name PlayerSafety
extends RefCounted
## Pure helpers for teleporting and unsticking the player.
##
## Everything here works on plain [VoxelWorld] data and never touches nodes or
## UI, so it is headless-testable and reusable by future gameplay code. The
## developer console is only one caller.

## Feet-relative box of the player capsule (width, height, depth).
const DEFAULT_BODY_SIZE := Vector3(0.7, 1.7, 0.7)
const DEFAULT_SEARCH_RADIUS := 6
const DEFAULT_SEARCH_VERTICAL := 8

## AABB of a standing body whose feet are at [param feet].
static func body_aabb(feet: Vector3, size := DEFAULT_BODY_SIZE) -> AABB:
	return AABB(feet - Vector3(size.x * 0.5, 0.0, size.z * 0.5), size)

## True when any solid block overlaps the body box. Out-of-world cells read as
## air, so use [method is_inside_world] for bounds instead.
static func is_body_blocked(world: VoxelWorld, feet: Vector3, size := DEFAULT_BODY_SIZE) -> bool:
	if world == null or not _is_finite_vector(feet):
		return true
	var box := body_aabb(feet, size)
	# Physics can leave the feet a few ten-thousandths below an integer floor.
	# Treat that as contact, not an overlap with the block the body stands on.
	var min_cell := Vector3i(floori(box.position.x), floori(box.position.y + 0.0001), floori(box.position.z))
	var max_cell := Vector3i(
		floori(box.end.x - 0.0001),
		floori(box.end.y - 0.0001),
		floori(box.end.z - 0.0001)
	)
	for y in range(min_cell.y, max_cell.y + 1):
		for z in range(min_cell.z, max_cell.z + 1):
			for x in range(min_cell.x, max_cell.x + 1):
				var cell := Vector3i(x, y, z)
				if Blocks.is_solid(world.get_block(cell)):
					return true
				if world.beds.footprint.has(cell):
					var bed: Vector3i = world.beds.footprint[cell]
					if box.intersects(BedSites.bounds(bed, world.beds.entries[bed].facing)):
						return true
	return false

## True when the body's feet are inside the supported world boundaries.
static func is_inside_world(world: VoxelWorld, feet: Vector3, size := DEFAULT_BODY_SIZE) -> bool:
	if world == null or not _is_finite_vector(feet):
		return false
	var width := float(world.chunks_x * WorldConfig.CHUNK_SIZE)
	var depth := float(world.chunks_z * WorldConfig.CHUNK_SIZE)
	return (
		feet.x >= size.x * 0.5 and feet.x + size.x * 0.5 <= width
		and feet.z >= size.z * 0.5 and feet.z + size.z * 0.5 <= depth
		and feet.y >= 0.0 and feet.y + size.y <= float(WorldConfig.WORLD_HEIGHT)
	)

## True when a solid block sits directly under the feet.
static func has_ground(world: VoxelWorld, feet: Vector3) -> bool:
	if world == null or not _is_finite_vector(feet):
		return false
	var below := Vector3i(floori(feet.x), floori(feet.y - 0.001), floori(feet.z))
	return Blocks.is_solid(world.get_block(below))

## A cell where the player can stand: inside the world, no solid overlap and
## solid ground under the feet.
static func is_safe_standing_position(world: VoxelWorld, feet: Vector3, size := DEFAULT_BODY_SIZE) -> bool:
	return (
		is_inside_world(world, feet, size)
		and has_ground(world, feet)
		and not is_body_blocked(world, feet, size)
	)

## Nearest safe standing position around [param from], searched in a box of
## [param radius] cells horizontally and [param vertical] cells vertically.
## Prefers the same height, then the closest horizontal cell.
## Returns {ok, position, error}.
static func find_safe_position(
	world: VoxelWorld,
	from: Vector3,
	size := DEFAULT_BODY_SIZE,
	radius := DEFAULT_SEARCH_RADIUS,
	vertical := DEFAULT_SEARCH_VERTICAL,
	require_exit := false
) -> Dictionary:
	if world == null:
		return {"ok": false, "error": "no world is loaded"}
	if not _is_finite_vector(from):
		return {"ok": false, "error": "position must be finite numbers"}

	var base := Vector3i(floori(from.x), floori(from.y), floori(from.z))
	var best := Vector3.ZERO
	var best_score := INF
	var found := false

	for dy in range(-vertical, vertical + 1):
		for dz in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				var feet := Vector3(base.x + dx + 0.5, float(base.y + dy), base.z + dz + 0.5)
				# Vertical moves are scored higher so a nearby ledge is preferred
				# over climbing into the sky.
				var score := float(dx * dx + dz * dz) + float(dy * dy) * 2.0
				if score >= best_score or not is_safe_standing_position(world, feet, size):
					continue
				if require_exit and not has_exit(world, feet):
					continue
				best_score = score
				best = feet
				found = true

	if not found:
		return {"ok": false, "error": "no safe standing position was found nearby"}
	return {"ok": true, "position": best, "error": ""}

static func has_exit(world: VoxelWorld, feet: Vector3) -> bool:
	return not VoxelNavigation.neighbours(world, VoxelNavigation.cell_of(feet), VoxelNavigation.MAX_DROP, {}).is_empty()

## Validates a teleport target. A target inside solid blocks is moved to the
## nearest safe standing position; if there is none the teleport is rejected.
## Returns {ok, position, adjusted, error}.
static func resolve_teleport(world: VoxelWorld, target: Vector3, size := DEFAULT_BODY_SIZE) -> Dictionary:
	if world == null:
		return {"ok": false, "error": "no world is loaded"}
	if not _is_finite_vector(target):
		return {"ok": false, "error": "coordinates must be finite numbers"}
	if not is_inside_world(world, target, size):
		return {
			"ok": false,
			"error": "target is outside the world bounds (0..%d, 0..%d, height %d)" % [
				world.chunks_x * WorldConfig.CHUNK_SIZE - 1,
				world.chunks_z * WorldConfig.CHUNK_SIZE - 1,
				WorldConfig.WORLD_HEIGHT - 1,
			],
		}
	if not is_body_blocked(world, target, size):
		return {"ok": true, "position": target, "adjusted": false, "error": ""}

	var found := find_safe_position(world, target, size)
	if not found["ok"]:
		return {"ok": false, "error": "target is inside solid blocks and no safe spot was found nearby"}
	return {"ok": true, "position": found["position"], "adjusted": true, "error": ""}

static func _is_finite_vector(value: Vector3) -> bool:
	return is_finite(value.x) and is_finite(value.y) and is_finite(value.z)
