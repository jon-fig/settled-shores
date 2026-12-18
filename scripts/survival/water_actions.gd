class_name WaterActions
extends RefCounted
## Validated bucket transfers. Both operations plan the inventory change first
## and only commit when the world edit succeeds, so a failed edit can never
## duplicate or destroy a bucket or a water cell.

const NONE := Vector3i(-1, -1, -1)
## Full source cells only. Flowing cells remain valid for flask refilling but
## must not mint full buckets, otherwise flowing water would duplicate sources.
static func fill_bucket(world: VoxelWorld, bag: Inventory, eye: Vector3, target := NONE, debit_slot := -1) -> String:
	if world == null or bag == null:
		return "No world is loaded."
	var cell := target
	if cell == NONE:
		cell = find_source(world, eye)
		if cell == NONE:
			return "Aim at a reachable water source to fill the bucket."
	if world.get_block(cell) != Blocks.SPRING:
		return "Only a full water source can fill a bucket."
	if not HarvestAction.can_reach(world, eye, cell, HarvestAction.REACH):
		return "That water source is out of reach."
	if bag.count("bucket_empty") == 0:
		return "Select an empty bucket first."
	var error := bag.exchange_with_edit(
		{"bucket_empty": 1},
		{"bucket_water": 1},
		world.set_block.bind(cell, Blocks.AIR),
		debit_slot
	)
	return error

static func place_bucket(world: VoxelWorld, bag: Inventory, eye: Vector3, cell: Vector3i, debit_slot := -1) -> String:
	if world == null or bag == null:
		return "No world is loaded."
	if bag.count("bucket_water") == 0:
		return "Select a filled bucket first."
	if not world.is_inside(cell) or not _can_place(world, eye, cell):
		return "That placement cell is out of reach."
	var current := world.get_block(cell)
	if Blocks.is_solid(current):
		return "Water cannot replace solid terrain."
	if current != Blocks.AIR and not Blocks.is_flowing_water(current):
		return "Water cannot replace that block."
	if world.drops.has(cell) or world.beds.footprint.has(cell):
		return "Something is in the way."
	return bag.exchange_with_edit(
		{"bucket_water": 1},
		{"bucket_empty": 1},
		world.set_block.bind(cell, Blocks.SPRING),
		debit_slot
	)

## An empty cell cannot be hit by the voxel raycaster, so placement validates
## range and that no solid block occludes the cell instead of demanding a hit.
static func _can_place(world: VoxelWorld, eye: Vector3, cell: Vector3i) -> bool:
	var center := Vector3(cell) + Vector3.ONE * 0.5
	var offset := center - eye
	var distance := offset.length()
	if distance <= 0.001 or distance > HarvestAction.REACH:
		return false
	var hit := world.raycast_blocks(eye, offset, HarvestAction.REACH, true)
	if hit.is_empty():
		return true
	# The first solid surface must lie at or beyond the target cell; anything
	# closer is an occluding wall.
	return float(hit.get("distance", 0.0)) >= distance - 0.9

## Nearest reachable full source within interaction reach. Mirrors the flask
## refill search but returns the cell so a bucket can target it explicitly.
static func find_source(world: VoxelWorld, eye: Vector3) -> Vector3i:
	if world == null:
		return NONE
	var origin := Vector3i(roundi(eye.x), roundi(eye.y), roundi(eye.z))
	for y in range(maxi(0, origin.y - HarvestAction.WATER_VERTICAL_SCAN),
		mini(WorldConfig.WORLD_HEIGHT, origin.y + HarvestAction.WATER_VERTICAL_SCAN + 1)):
		for z in range(origin.z - 3, origin.z + 4):
			for x in range(origin.x - 3, origin.x + 4):
				var cell := Vector3i(x, y, z)
				if world.get_block(cell) == Blocks.SPRING and HarvestAction.can_reach(world, eye, cell, HarvestAction.REACH):
					return cell
	return NONE
