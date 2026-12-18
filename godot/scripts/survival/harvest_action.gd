class_name HarvestAction
extends TimedAction
## Both actors validate the same timed action. Players leave a ground pile
## while villagers receive their gathered unit in their own inventory.
##
## Timing comes from TimedAction; the reward happens once, on completion, and
## only after the target, tool, reach and ownership are all revalidated.

const REACH := 4.5
const WORKBENCH_REACH := 3.4
## Vertical pre-scan allowance for water sources. Actual refill remains gated by
## [method can_reach], so this only avoids omitting a reachable lower source.
const WATER_VERTICAL_SCAN := 4
var cell: Vector3i
var block: int
var tool: String
var natural_only := false

static func can_reach(world: VoxelWorld, eye: Vector3, target: Vector3i, reach := REACH) -> bool:
	if not world.is_inside(target):
		return false
	var corner := Vector3(target)
	var nearest := eye.clamp(corner + Vector3.ONE * 0.01, corner + Vector3.ONE * 0.99)
	for point: Vector3 in [nearest, corner + Vector3.ONE * 0.5, corner + Vector3(0.5, 0.99, 0.5)]:
		var offset := point - eye
		if offset.length_squared() <= reach * reach and world.raycast_blocks(eye, offset, reach, true).get("position") == target:
			return true
	return false

func begin(world: VoxelWorld, bag: Inventory, eye: Vector3, target: Vector3i, natural := false) -> String:
	active = false
	completed = false
	cell = world.tree_root(target) if Blocks.is_tree(world.get_block(target)) else target
	block = world.get_block(cell)
	natural_only = natural
	tool = bag.equipped
	if not Items.HARVEST.has(block):
		return "This block cannot be harvested."
	if not can_reach(world, eye, cell) or (natural and world.placed_resources.has(cell)):
		return "Target unavailable."
	var rule: Dictionary = Items.HARVEST[block]
	var matched := Items.matching_tool(block, tool)
	if rule.get("required", false) and not matched:
		return "Equip a %s first." % rule.tool
	if not Items.harvest_seconds(block, tool) > 0.0:
		return "This block cannot be harvested."
	return begin_timed(Items.harvest_seconds(block, tool), "harvest", cell)

## Returns running, completed, or failed with a concise reason.
func advance(world: VoxelWorld, bag: Inventory, eye: Vector3, seconds: float, drop := false) -> Dictionary:
	if not active:
		return {"status": "failed", "reason": "Action is inactive."}
	if not is_finite(seconds) or seconds < 0.0:
		cancel("Invalid action duration.")
		return {"status": "failed", "reason": "Invalid action duration."}
	if world.get_block(cell) != block or bag.equipped != tool or not can_reach(world, eye, cell) or (natural_only and world.placed_resources.has(cell)):
		cancel("Target or tool changed.")
		return {"status": "failed", "reason": "Target or tool changed."}
	var status := advance_timed(seconds)
	if status == "running":
		return {"status": "running"}
	if status == "failed":
		return {"status": "failed", "reason": failure}
	var yields := Items.harvest_yields(block, cell, world.world_seed)
	if world.placed_resources.get(cell, false):
		yields.clear()
	var collected := 0
	for quantity: int in yields.values():
		collected += quantity
	if drop and not yields.is_empty():
		var first_item := String(yields.keys()[0])
		var landing := world.drop_landing(cell, first_item)
		if not world.drops.has(landing) and world.drops.size() >= VoxelWorld.DROP_LIMIT:
			return {"status": "failed", "reason": "Collect ground items before harvesting more."}
		if not (world.fell_tree(cell) if Blocks.is_tree(block) else world.remove_block(cell)):
			return {"status": "failed", "reason": "Target disappeared."}
		var offset := 0
		for item: String in yields:
			world.spawn_drop(landing + Vector3i(offset, 0, 0), item, int(yields[item]))
			offset += 1
		return {"status": "completed", "item": first_item, "collected": 0}
	if not yields.is_empty():
		var edit := world.fell_tree.bind(cell) if Blocks.is_tree(block) else world.remove_block.bind(cell)
		var error := bag.exchange_with_edit({}, yields, edit)
		if error != "":
			return {"status": "failed", "reason": error}
	elif not (world.fell_tree(cell) if Blocks.is_tree(block) else world.remove_block(cell)):
		return {"status": "failed", "reason": "Target disappeared."}
	return {"status": "completed", "item": String(yields.keys()[0]) if not yields.is_empty() else "", "collected": collected}

static func refill(world: VoxelWorld, bag: Inventory, eye: Vector3, debit_slot := -1) -> String:
	var source := Vector3i(roundi(eye.x), roundi(eye.y), roundi(eye.z))
	var found := false
	for y in range(maxi(0, source.y - WATER_VERTICAL_SCAN), mini(WorldConfig.WORLD_HEIGHT, source.y + WATER_VERTICAL_SCAN + 1)):
		for z in range(source.z - 3, source.z + 4):
			for x in range(source.x - 3, source.x + 4):
				var cell := Vector3i(x, y, z)
				# Both stationary sources and every flowing level are valid hydration
				# targets; refilling never removes the water cell.
				if Blocks.is_water(world.get_block(cell)) and can_reach(world, eye, cell):
					found = true
					break
			if found:
				break
		if found:
			break
	if not found:
		return "Stand beside reachable water to refill."
	return bag.exchange({"empty_flask": 1}, {"water": 1}, debit_slot)
