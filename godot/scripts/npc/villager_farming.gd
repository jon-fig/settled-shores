class_name VillagerFarming
extends RefCounted
## A single reserved soil cell, a bounded approach search and a short work
## stroke. Reservations and approach paths are rebuilt after loading. Stroke
## length is shared with the player through SurvivalBalance.

const WORK_SECONDS := SurvivalBalance.FARM_STROKE_SECONDS
const LOCAL_PLOTS := 4
const VILLAGE_PLOTS := 8
const PLOT_RADIUS := 5
var soil := BedSites.NONE
var working := false
var _remaining := WORK_SECONDS
var _stands: Array[Vector3i] = []
var _next_stand := 0
var _routed := false
var _world: VoxelWorld
var _owner: Villager

static func soil_of(request: Dictionary) -> Vector3i:
	var at: Array = request.soil
	return Vector3i(at[0], at[1], at[2])

static func owner(world: VoxelWorld, cell: Vector3i) -> Villager:
	var ref: WeakRef = world.farm.reservations.get(cell)
	return ref.get_ref() if ref != null else null

static func check(npc: Villager, request: Dictionary) -> String:
	var cell := soil_of(request)
	var held := owner(npc.world, cell)
	if held != null and held != npc:
		return "Another villager has reserved that plot."
	return FarmActions.validate(npc.world, npc.survival.inventory, request.action, cell, request.get("crop", ""), true)

func claim(npc: Villager, request: Dictionary) -> void:
	soil = soil_of(request)
	_world = npc.world
	_owner = npc
	_remaining = SurvivalBalance.farm_seconds(String(request.action))
	_world.farm.reservations[soil] = weakref(npc)

func release() -> void:
	if is_instance_valid(_world) and owner(_world, soil) == _owner:
		_world.farm.reservations.erase(soil)
	_world = null
	_owner = null
	soil = BedSites.NONE
	working = false
	_remaining = WORK_SECONDS
	_stands.clear()
	_next_stand = 0
	_routed = false

## Null means travel/work is pending. A string is the final transaction result.
func tick(npc: Villager, request: Dictionary, delta: float) -> Variant:
	if soil == BedSites.NONE:
		var error := check(npc, request)
		if error != "":
			return error
		claim(npc, request)
	var bag := npc.survival.inventory
	var eye := npc.get_world_position() + Vector3.UP * 1.35
	var target := FarmActions.target(npc.world, soil)
	if npc.is_walking():
		return null
	if not HarvestAction.can_reach(npc.world, eye, target) or not npc.world.is_walkable(npc.get_cell()):
		if _routed:
			_routed = false
			if _next_stand >= _stands.size():
				return "The route to the plot was blocked."
		return _approach(npc, target)
	if request.action == "till":
		var error := bag.equip("stone_hoe")
		if error != "":
			return error
	working = true
	_remaining -= delta
	if _remaining > 0:
		return null
	return FarmActions.perform(npc.world, bag, eye, request.action, soil, request.get("crop", ""))

## Walkable cells next to a plot, nearest first. dy=1 is ordinary level ground
## beside the soil; the other offsets handle a step up or down. The cell directly
## above the soil is the planting/harvest target and is never a work position.
static func work_stands(world: VoxelWorld, soil: Vector3i, target: Vector3i, origin: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	for direction: Vector2i in VoxelNavigation.DIRS_4:
		for dy: int in [1, 0, 2, -1]:
			var stand := soil + Vector3i(direction.x, dy, direction.y)
			if stand == target:
				continue
			if world.is_walkable(stand) and HarvestAction.can_reach(world, VoxelNavigation.center_of(stand) + Vector3.UP*1.35, target):
				result.append(stand)
	result.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return a.distance_squared_to(origin) < b.distance_squared_to(origin))
	return result

func _approach(npc: Villager, target: Vector3i) -> Variant:
	if _stands.is_empty():
		_stands = work_stands(npc.world, soil, target, npc.get_cell())
	if _next_stand >= _stands.size():
		return "No reachable work position beside this plot."
	var stand := _stands[_next_stand]
	_next_stand += 1
	_routed = npc.move_to_cell(stand, NavigationPolicy.FARM_NODES)
	return null

## The deterministic gardeners share a small area around their home. Planning
## runs on the controller's work cadence. It never runs a navigation search.
static func next_job(npc: Villager, skip: Vector3i, preferred := BedSites.NONE) -> Dictionary:
	var world := npc.world
	var bag := npc.survival.inventory
	var plots := world.farm.nearby(npc.home_cell, PLOT_RADIUS, 3)
	var origin := npc.get_cell()
	for plot: Agriculture.Plot in plots:
		world.farm.settle(plot)
	plots.sort_custom(func(a: Agriculture.Plot, b: Agriculture.Plot) -> bool:
		if preferred != BedSites.NONE and (a.cell == preferred) != (b.cell == preferred):
			return a.cell == preferred
		var priority_a := _job_priority(a, bag)
		var priority_b := _job_priority(b, bag)
		if priority_a != priority_b:
			return priority_a < priority_b
		return a.cell.distance_squared_to(origin) < b.cell.distance_squared_to(origin))
	for plot: Agriculture.Plot in plots:
		if plot.cell == skip or owner(world, plot.cell) != null:
			continue
		world.farm.settle(plot)
		var at := VillagerRest.coordinates(plot.cell)
		if plot.mature() and bag.can_exchange({}, Crops.harvest_yield(plot.crop, plot.cell, world.world_seed)) == "":
			return {"action": "harvest", "soil": at}
		if plot.crop == "" and FarmActions.clear_above(world, plot.cell):
			var choices := Crops.TYPES.keys()
			# Wheat seed comes from common tall grass across the standard biomes.
			# Starting with a coordinate-selected seed can repeatedly request a
			# crop absent from the local biome (for example tomato seeds in
			# Highland), preventing the settlement's first plot from ever being
			# planted. Prefer any seed already carried, otherwise use the broadest
			# natural seed source and gather it through the normal task path.
			var crop := "wheat"
			for candidate: String in choices:
				if bag.count(Crops.TYPES[candidate].seed) > 0:
					crop = candidate
					break
			var item: String = Crops.TYPES[crop].seed
			if bag.count(item) == 0:
				return {"action": "gather", "resource": item}
			return {"action": "plant", "crop": crop, "soil": at}
		if plot.crop != "" and not plot.mature() and not world.is_raining and plot.moisture < Agriculture.MOIST_MINUTES * 0.5:
			if bag.count("bucket_water") > 0:
				return {"action": "water", "soil": at}
			if bag.count("bucket_empty") > 0:
				return {"action": "fill_bucket", "soil": VillagerRest.coordinates(plot.cell)}
			return _make(bag, "bucket_empty")
	if plots.size() >= LOCAL_PLOTS or world.farm.plots.size() + world.farm.reservations.size() >= VILLAGE_PLOTS:
		return {}
	var soil_cell := till_site(npc, skip)
	if soil_cell == BedSites.NONE:
		return {}
	if bag.count("stone_hoe") == 0:
		return _make(bag, "stone_hoe")
	return {"action": "till", "soil": VillagerRest.coordinates(soil_cell)}

static func _job_priority(plot: Agriculture.Plot, bag: Inventory = null) -> int:
	if plot.mature():
		return 0
	if plot.crop == "" and bag != null and _carried_seed_crop(bag) != "":
		return 1
	if plot.crop != "" and plot.moisture < Agriculture.MOIST_MINUTES * 0.5:
		return 2
	if plot.crop != "":
		return 3
	return 4

## Replant one empty plot after available settlement food has been harvested.
## Any villager who holds the crop's separate seeds can carry this small
## settlement task, including a hungry non-gardener that harvested a crop.
static func replant_job(npc: Villager) -> Dictionary:
	var bag := npc.survival.inventory
	var crop := _carried_seed_crop(bag)
	if crop == "":
		return {}
	var plots := npc.world.farm.nearby(npc.home_cell, PLOT_RADIUS, 3)
	for plot: Agriculture.Plot in plots:
		npc.world.farm.settle(plot)
		if plot.mature() and owner(npc.world, plot.cell) == null:
			var harvest := Crops.harvest_yield(plot.crop, plot.cell, npc.world.world_seed)
			if bag.can_exchange({}, harvest) == "":
				return {}
	plots.sort_custom(func(a: Agriculture.Plot, b: Agriculture.Plot) -> bool:
		return a.cell.distance_squared_to(npc.get_cell()) < b.cell.distance_squared_to(npc.get_cell()))
	for plot: Agriculture.Plot in plots:
		if plot.crop != "" or owner(npc.world, plot.cell) != null or not FarmActions.clear_above(npc.world, plot.cell):
			continue
		return {"action": "plant", "crop": crop, "soil": VillagerRest.coordinates(plot.cell)}
	return {}

## Melon seeds and slices use the same shared crop table and food-inventory
## checks as every other crop, so planting, harvesting and eating need no
## separate branch here.
static func _carried_seed_crop(bag: Inventory) -> String:
	var best := ""
	var best_count := 0
	for crop: String in Crops.TYPES:
		var count := bag.count(String(Crops.TYPES[crop].seed))
		if count > best_count:
			best = crop
			best_count = count
	return best

## Selects a mature settlement crop that can be committed to the villager's
## inventory. Need maintenance uses this before searching for wild berries.
static func mature_food_job(npc: Villager) -> Dictionary:
	var world := npc.world
	var bag := npc.survival.inventory
	var plots := world.farm.nearby(npc.home_cell, PLOT_RADIUS, 3)
	plots.sort_custom(func(a: Agriculture.Plot, b: Agriculture.Plot) -> bool:
		return a.cell.distance_squared_to(npc.get_cell()) < b.cell.distance_squared_to(npc.get_cell()))
	for plot: Agriculture.Plot in plots:
		var held := owner(world, plot.cell)
		if held != null and held != npc:
			continue
		world.farm.settle(plot)
		if not plot.mature():
			continue
		var crop_yield: Dictionary = Crops.harvest_yield(plot.crop, plot.cell, world.world_seed)
		if bag.can_exchange({}, crop_yield) == "":
			return {"action": "harvest", "soil": VillagerRest.coordinates(plot.cell)}
	return {}

static func till_site(npc: Villager, skip := BedSites.NONE) -> Vector3i:
	var home := npc.home_cell
	var fallback := BedSites.NONE
	# Work outward from home. Prefer a stream bank to carrying buckets.
	for r in range(1, 4):
		for x in range(-r, r+1):
			for z in range(-r, r+1):
				if maxi(absi(x), absi(z)) != r:
					continue
				for dy: int in [-1, 0, -2, 1]:
					var cell := home + Vector3i(x, dy, z)
					if cell == skip or npc.world.get_block(cell) not in [Blocks.GRASS, Blocks.DIRT] or owner(npc.world, cell) != null:
						continue
					if npc.world.placed_resources.has(cell) or not FarmActions.clear_above(npc.world, cell):
						continue
					if fallback == BedSites.NONE:
						fallback = cell
					if npc.world.farm.has_water(cell):
						return cell
					break
	return fallback

static func _make(bag: Inventory, tool: String) -> Dictionary:
	var cost: Dictionary = Recipes.DEFINITIONS[tool].cost
	if bag.can_exchange(cost, {tool: 1}) == "":
		return {"action": "craft", "recipe": tool}
	if bag.count("stone") < int(cost.get("stone", 0)):
		return {"action": "gather", "resource": "stone"}
	if bag.count("stick") < int(cost.get("stick", 0)) and bag.count("plank") >= 2:
		return {"action": "craft", "recipe": "stick"}
	if bag.count("log") > 0:
		return {"action": "craft", "recipe": "plank"}
	return {"action": "gather", "resource": "wood"}
