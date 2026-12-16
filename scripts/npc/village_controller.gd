class_name VillageController
extends WanderController
## A small local work routine. Once stocked, villagers return to wandering.
## Each failed job gets a break before the next resource search.

const HUNGRY_FARM_ACTIONS := ["harvest", "water", "fill_bucket"]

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
		candidates.append({"action": "gather", "resource": "wood", "quantity": 2})
		candidates.append({"action": "gather", "resource": "food"})
		candidates.append({"action": "gather", "resource": "stone"})
		if _try_candidates(villager, candidates):
			return
	if villager._home_returning:
		return
	super.update(npc, delta)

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

static func _edible_count(bag: Inventory) -> int:
	var total := 0
	for stack: Dictionary in bag.stacks():
		var item := String(stack.get("item", ""))
		if String(Items.DEFINITIONS.get(item, {}).get("category", "")) == "food":
			total += int(stack.get("count", 0))
	return total
