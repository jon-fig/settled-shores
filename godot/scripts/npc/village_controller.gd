class_name VillageController
extends WanderController
## A small local work routine. Once stocked, villagers return to wandering.
## Each failed job gets a break before the next resource search.

const HUNGRY_FARM_ACTIONS := ["harvest", "water", "fill_bucket"]
const FALLBACK_WOOD_SOFT_CAP := 24
const FALLBACK_STONE_SOFT_CAP := 24
const FALLBACK_FOOD_SOFT_CAP := 24

var _work_in := 4.0
var _last_failed_plot := BedSites.NONE

func setup(seed_value: int, p_home: Vector3i) -> void:
	super.setup(seed_value, p_home)
	_work_in = rng.randf_range(3.0, 7.0)

func controller_id() -> String:
	return "village"

func update(npc: Node, delta: float) -> void:
	var villager := npc as Villager
	_work_in -= delta
	if _work_in <= 0.0 and not villager.is_walking():
		_work_in = rng.randf_range(8.0, 16.0)
		var bag := villager.survival.inventory
		if _survival_reserve(villager) > SurvivalState.CRITICAL_RESERVE:
			var cooking := _cooking_request(villager)
			if not cooking.is_empty() and _try_candidates(villager, [cooking]):
				return
			if _has_campfire_recipe_inputs(villager):
				var fire_work := _campfire_work(villager)
				if not fire_work.is_empty() and _try_candidates(villager, [fire_work]):
					return
			var replant := VillagerFarming.replant_job(villager)
			if not replant.is_empty() and _try_candidates(villager, [replant]):
				return
		var request := {}
		var gardener := villager.npc_id in ["vlg_1", "vlg_5"]
		if gardener:
			var last := villager.tasks.last_result
			if last.get("status") == "failed" and last.has("soil"):
				_last_failed_plot = VillagerFarming.soil_of(last)
			var objective: Dictionary = villager.tasks.active_objective
			var preferred := Vector3i.ZERO
			if objective.get("kind", "") == "farm":
				preferred = objective.get("target_pos", Vector3i.ZERO)
			request = VillagerFarming.next_job(villager, _last_failed_plot, preferred)
			if preferred != Vector3i.ZERO and request.get("action", "") != "fill_bucket" \
				and (not request.has("soil") or VillagerFarming.soil_of(request) != preferred):
				villager.tasks._clear_objective()
			# Hungry gardeners can harvest or maintain an existing crop.
			# Watering and filling a bucket do not consume food, and letting a
			# thirsty crop stall can prevent the next harvest that feeds them.
			if not request.is_empty() and not HUNGRY_FARM_ACTIONS.has(String(request.get("action", ""))) \
				and villager.survival.meal_slot() == -1:
				request = {}
			if not request.is_empty():
				var result := villager.request_task(request)
				if result.status == "failed" and request.has("soil"):
					_last_failed_plot = VillagerFarming.soil_of(request)
				return
		var candidates: Array[Dictionary] = []
		if _edible_count(bag) < 2 and (not gardener or villager.survival.meal_slot() == -1):
			candidates.append({"action": "gather", "resource": "food"})
		if bag.count("stone_pickaxe") == 0:
			if bag.count("stick") >= 2 and bag.count("stone") < 3:
				candidates.append({"action": "gather", "resource": "stone"})
			elif bag.count("stick") >= 2:
				candidates.append({"action": "craft", "recipe": "stone_pickaxe"})
			elif bag.count("stick") < 2 and bag.count("plank") >= 2:
				candidates.append({"action": "craft", "recipe": "stick"})
			elif bag.count("log") > 0:
				candidates.append({"action": "craft", "recipe": "plank"})
			else:
				candidates.append({"action": "gather", "resource": "wood", "quantity": 2})
		elif bag.count("stone") < 3:
			candidates.append({"action": "gather", "resource": "stone"})
		# Recovery alternatives: if a preferred objective is in a local failure
		# cooldown, do another useful job instead of idling or retrying forever.
		_append_fallback_candidates(candidates, bag)
		# Establish shared cooking infrastructure only after urgent survival,
		# farming and the basic tool path have had first choice. This remains a
		# bounded fallback so one villager can make progress for the settlement.
		var settlement_fire_work := _campfire_work(villager)
		if not settlement_fire_work.is_empty():
			candidates.append(settlement_fire_work)
		if _try_candidates(villager, candidates):
			return
	if villager._home_returning:
		return
	super.update(npc, delta)

## Work needed to make an existing cookable inventory edible. Called by the
## survival task scheduler so raw ingredients are preserved only while cooking
## is viable and the villager remains above critical hunger.
func food_work_request(villager: Villager) -> Dictionary:
	if _survival_reserve(villager) <= SurvivalState.CRITICAL_RESERVE or not _has_cookable_ingredients(villager):
		return {}
	var cooking := _cooking_request(villager)
	if not cooking.is_empty():
		return cooking
	return _campfire_work(villager) if _has_campfire_recipe_inputs(villager) else {}

func _cooking_request(villager: Villager) -> Dictionary:
	var bag := villager.survival.inventory
	var campfires := _nearby_campfires(villager)
	var origin := villager.get_world_position()
	for cell: Vector3i in campfires:
		var station := villager.world.campfire_cooking.station_at(cell)
		var recipe := _ready_output_recipe(station)
		if recipe != "":
			return {"action": "tend_campfire", "fire": VillagerRest.coordinates(cell), "recipe": recipe}
	for station: ProcessingStation in villager.world.stations.entries.values():
		if Vector3(station.cell).distance_to(origin) > VillagerTasks.STATION_SEARCH_RADIUS:
			continue
		var output_recipe := _ready_output_recipe(station)
		if output_recipe != "":
			return {"action": "tend_furnace", "station": VillagerRest.coordinates(station.cell), "recipe": output_recipe}
	for recipe: String in ["hearty_vegetable_stew", "vegetable_soup", "baked_potato", "bread"]:
		if not _has_recipe_inputs(bag, recipe):
			continue
		if ProcessingRecipes.supports_station(recipe, ProcessingRecipes.STATION_CAMPFIRE) and not campfires.is_empty():
			return {"action": "tend_campfire", "fire": VillagerRest.coordinates(campfires[0]), "recipe": recipe}
		if ProcessingRecipes.supports_station(recipe, ProcessingRecipes.STATION_FURNACE):
			var station := villager.world.stations.nearest(origin, VillagerTasks.STATION_SEARCH_RADIUS)
			if station != null and _furnace_has_heat_or_carried_fuel(villager, station):
				return {"action": "tend_furnace", "station": VillagerRest.coordinates(station.cell), "recipe": recipe}
	return {}

func _campfire_work(villager: Villager) -> Dictionary:
	var nearby := _nearby_campfires(villager)
	if not nearby.is_empty():
		for cell: Vector3i in nearby:
			if not villager.world.fire_sources.is_burning(cell):
				return {"action": "tend_campfire", "fire": VillagerRest.coordinates(cell)}
		return {}
	if not _is_campfire_builder(villager):
		return {}
	var bag := villager.survival.inventory
	var spot := _campfire_spot(villager)
	if spot == FireSources.NO_CELL:
		return {}
	if bag.count("campfire") > 0:
		return {"action": "place_campfire", "cell": VillagerRest.coordinates(spot)}
	if Recipes.preview(bag, "campfire", 1, Recipes.Access.NPC_FIELD).ok:
		return {"action": "craft", "recipe": "campfire"}
	var cobblestone := bag.count("cobblestone")
	var stone := bag.count("stone")
	if cobblestone < 4 and stone >= 2:
		return {"action": "craft", "recipe": "cobblestone"}
	if cobblestone < 4:
		return {"action": "gather", "resource": "stone", "quantity": 2}
	var logs := bag.count("log")
	if logs < 3:
		return {"action": "gather", "resource": "wood", "quantity": 3 - logs}
	return {"action": "craft", "recipe": "campfire"}

func _campfire_spot(villager: Villager) -> Vector3i:
	var anchor := villager.home_cell
	var home := villager.world.home_settlement(villager.npc_id)
	var hearth: Variant = home.get("cell", [])
	if hearth is Array and hearth.size() == 3:
		anchor = Vector3i(int(hearth[0]), int(hearth[1]), int(hearth[2]))
	var offsets: Array[Vector3i] = [
		Vector3i(3, 0, 0), Vector3i(-3, 0, 0), Vector3i(0, 0, 3), Vector3i(0, 0, -3),
		Vector3i(2, 0, 2), Vector3i(-2, 0, 2), Vector3i(2, 0, -2), Vector3i(-2, 0, -2),
		Vector3i(4, 0, 1), Vector3i(-4, 0, 1), Vector3i(1, 0, 4), Vector3i(1, 0, -4),
	]
	for offset: Vector3i in offsets:
		for dy: int in [0, 1, -1]:
			var cell := anchor + offset + Vector3i.UP * dy
			if not villager.world.is_walkable(cell) or _campfire_cell_occupied(villager, cell):
				continue
			if bool(villager.world.fire_sources.can_place(villager.world, cell).ok):
				return cell
	return FireSources.NO_CELL

func _campfire_cell_occupied(villager: Villager, cell: Vector3i) -> bool:
	var manager := villager.world.get_node_or_null("NpcManager") as NpcManager
	if manager == null:
		return false
	for actor: Villager in manager.npcs:
		if villager.world.block_intersects_aabb(cell, AABB(actor.get_world_position() - Vector3(Villager.BODY_SIZE.x, 0.0, Villager.BODY_SIZE.z) * 0.5, Villager.BODY_SIZE)):
			return true
	if manager.player != null and villager.world.block_intersects_aabb(cell, manager.player.get_body_aabb()):
		return true
	return false

func _nearby_campfires(villager: Villager) -> Array[Vector3i]:
	var origin := villager.get_world_position()
	var cells: Array[Vector3i] = []
	for cell: Vector3i in villager.world.fire_sources.entries:
		if villager.world.fire_sources.kind_at(cell) != "campfire" or Vector3(cell).distance_to(origin) > VillagerTasks.STATION_SEARCH_RADIUS:
			continue
		cells.append(cell)
	cells.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return Vector3(a).distance_squared_to(origin) < Vector3(b).distance_squared_to(origin))
	for cell: Vector3i in cells:
		var stands := villager.world.fire_sources.interaction_cells(villager.world, cell)
		villager.remember_resource(cell, "campfire", Blocks.AIR, stands[0] if not stands.is_empty() else Vector3i.ZERO,
			villager.world.clock.total_minutes, "station")
	return cells

func _is_campfire_builder(villager: Villager) -> bool:
	var manager := villager.world.get_node_or_null("NpcManager") as NpcManager
	if manager == null:
		return true
	var own_home := villager.world.home_settlement(villager.npc_id)
	var own_id := String(own_home.get("id", ""))
	var leader := villager.npc_id
	for actor: Villager in manager.npcs:
		if actor.controller is VillageController and (own_id == "" or String(villager.world.home_settlement(actor.npc_id).get("id", "")) == own_id):
			if actor.npc_id < leader:
				leader = actor.npc_id
	return villager.npc_id == leader

func _ready_output_recipe(station: ProcessingStation) -> String:
	if station == null:
		return ""
	for recipe: String in ["hearty_vegetable_stew", "vegetable_soup", "baked_potato", "bread"]:
		if station.output.count(recipe) > 0:
			return recipe
	return ""

func _has_recipe_inputs(bag: Inventory, recipe: String) -> bool:
	for item: String in ProcessingRecipes.inputs(recipe):
		if bag.count(item) < int(ProcessingRecipes.inputs(recipe)[item]):
			return false
	return true

func _has_cookable_ingredients(villager: Villager) -> bool:
	for recipe: String in ["hearty_vegetable_stew", "vegetable_soup", "baked_potato", "bread"]:
		if _has_recipe_inputs(villager.survival.inventory, recipe):
			return true
	return false

func _has_campfire_recipe_inputs(villager: Villager) -> bool:
	for recipe: String in ProcessingRecipes.recipes_for(ProcessingRecipes.STATION_CAMPFIRE):
		if _has_recipe_inputs(villager.survival.inventory, recipe):
			return true
	return false

func _furnace_has_heat_or_carried_fuel(villager: Villager, station: ProcessingStation) -> bool:
	if station.has_heat():
		return true
	for fuel: String in Fuel.PREFERENCE:
		if villager.survival.inventory.count(fuel) > 0:
			return true
	return false

static func _survival_reserve(villager: Villager) -> float:
	return minf(float(villager.survival.needs.satiety), minf(float(villager.survival.needs.hydration), float(villager.survival.needs.energy)))

## Submits the first candidate that is not in a local failure cooldown. A
## successful submit starts the task; an immediate failure (busy, invalid,
## blocked) lets the next alternative be considered.
func _try_candidates(villager: Villager, candidates: Array[Dictionary]) -> bool:
	var now := villager.world.clock.total_minutes
	for request: Dictionary in candidates:
		var resource := VillagerTasks.failure_resource(request)
		if resource != "" and villager.failures.is_blocked(String(request.action), resource, villager.get_cell(), now):
			continue
		var result := villager.request_task(request)
		if String(result.get("status", "")) == "pending":
			return true
	return false

func _append_fallback_candidates(candidates: Array[Dictionary], bag: Inventory) -> void:
	if bag.count("log") + bag.count("plank") + bag.count("stick") < FALLBACK_WOOD_SOFT_CAP:
		candidates.append({"action": "gather", "resource": "wood", "quantity": 2})
	if _edible_count(bag) < FALLBACK_FOOD_SOFT_CAP:
		candidates.append({"action": "gather", "resource": "food"})
	if bag.count("stone") + bag.count("cobblestone") < FALLBACK_STONE_SOFT_CAP:
		candidates.append({"action": "gather", "resource": "stone"})

static func _edible_count(bag: Inventory) -> int:
	var total := 0
	for stack: Dictionary in bag.stacks():
		var item := String(stack.get("item", ""))
		if String(Items.DEFINITIONS.get(item, {}).get("category", "")) == "food":
			total += int(stack.get("count", 0))
	return total
