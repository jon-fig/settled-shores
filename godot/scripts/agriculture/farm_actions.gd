class_name FarmActions
extends RefCounted
## Shared player and NPC actions. Coordinates always refer to the soil block.
const ACTIONS := ["till", "plant", "water", "harvest"]

static func target(world: VoxelWorld, soil: Vector3i) -> Vector3i:
	return soil + Vector3i.UP if Blocks.is_crop(world.get_block(soil + Vector3i.UP)) else soil

static func clear_above(world: VoxelWorld, soil: Vector3i) -> bool:
	var cell := soil + Vector3i.UP
	return world.is_inside(cell) and world.get_block(cell) == Blocks.AIR and not world.beds.footprint.has(cell) and not world.drops.has(cell)

static func _occupied(world: VoxelWorld, above: Vector3i) -> bool:
	var manager := world.get_node_or_null("NpcManager") as NpcManager
	if manager == null:
		return false
	if manager.player != null and world.block_intersects_aabb(above, manager.player.get_body_aabb()):
		return true
	for actor: Villager in manager.npcs:
		var size := Villager.BODY_SIZE
		var base := actor.get_world_position() - Vector3(size.x, 0, size.z)*0.5
		if world.block_intersects_aabb(above, AABB(base, size)):
			return true
	return false

static func validate(world: VoxelWorld, bag: Inventory, action: String, soil: Vector3i, crop := "", allow_carried_hoe := false) -> String:
	if not world.is_inside(soil):
		return "Soil is outside the world."
	if action == "till":
		if bag.equipped != "stone_hoe" and not (allow_carried_hoe and bag.count("stone_hoe") > 0):
			return "Equip a stone hoe first."
		if world.get_block(soil) not in [Blocks.GRASS, Blocks.DIRT] or not clear_above(world, soil):
			return "Till clear grass or dirt."
		return ""
	var plot: Agriculture.Plot = world.farm.plots.get(soil)
	if plot == null:
		return "Prepare farmland with a hoe first."
	# A seedling with no growth is effectively empty. Villagers plant seeds on
	# dry soil where they stay at stage zero forever, so let the player replace
	# one instead of blocking the plot with a message about "empty" ground.
	var seedling := plot.crop != "" and plot.growth <= 0.0
	world.farm.settle(plot)
	match action:
		"plant":
			if not Crops.TYPES.has(crop):
				return "Unknown crop."
			if plot.crop != "" and not seedling:
				return "A %s is already growing here." % Crops.TYPES[plot.crop].name.to_lower()
			var above := soil + Vector3i.UP
			if not world.is_inside(above):
				return "Soil is outside the world."
			var occupant := world.get_block(above)
			var replaceable: bool = seedling and plot.crop != "" and occupant == int(Crops.TYPES[plot.crop].block)
			if occupant != Blocks.AIR and not replaceable:
				return "The planting space is occupied."
			if world.beds.footprint.has(above) or world.drops.has(above):
				return "The planting space is occupied."
			if _occupied(world, above):
				return "Someone is standing on this plot."
			return bag.can_exchange({Crops.TYPES[crop].seed: 1}, {})
		"water":
			if plot.crop == "" and not clear_above(world, soil):
				return "The farmland is covered."
			if plot.moisture >= Agriculture.MOIST_MINUTES:
				return "The soil is already fully watered."
			return bag.can_exchange({"bucket_water": 1}, {"bucket_empty": 1})
		"harvest":
			if not plot.mature():
				return "There is no ripe crop here."
			return bag.can_exchange({}, Crops.harvest_yield(plot.crop, soil, world.world_seed))
	return "Unknown farming action."

static func perform(world: VoxelWorld, bag: Inventory, eye: Vector3, action: String, soil: Vector3i, crop := "", slot := -1) -> String:
	var error := validate(world, bag, action, soil, crop)
	if error != "":
		return error
	if not HarvestAction.can_reach(world, eye, target(world, soil)):
		return "The plot is out of reach or hidden."
	match action:
		"till":
			return "" if world.set_block(soil, Blocks.FARMLAND, world.placed_resources.has(soil), not world.placed_resources.get(soil, true)) else "Tilling failed."
		"plant":
			var rule: Dictionary = Crops.TYPES[crop]
			var above := soil + Vector3i.UP
			var edit := func() -> bool:
				if not world.is_inside(above):
					return false
				# Replace a stage-zero seedling only; both voxel edits are part
				# of the same inventory transaction.
				if world.get_block(above) != Blocks.AIR and not world.remove_block(above):
					return false
				return world.set_block(above, rule.block)
			return bag.exchange_with_edit({rule.seed: 1}, {}, edit, slot)
		"water":
			return bag.exchange_with_edit({"bucket_water": 1}, {"bucket_empty": 1}, world.farm.water_plot.bind(world.farm.plots[soil]), slot)
		"harvest":
			var plot := world.farm.plots[soil]
			var yields := Crops.harvest_yield(plot.crop, soil, world.world_seed)
			return bag.exchange_with_edit({}, yields, world.farm.harvest.bind(plot))
	return "Unknown farming action."
