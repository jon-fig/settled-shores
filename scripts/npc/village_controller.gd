class_name VillageController
extends WanderController
## A small local work routine. Once stocked, villagers return to wandering.
## Each failed job gets a break before the next resource search.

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
			request = VillagerFarming.next_job(villager, _last_failed_plot)
			# A hungry villager must still be able to harvest mature crops,
			# since harvesting is what produces food. Non-harvest field work
			# (tilling, planting, watering) waits until the villager is fed.
			if not request.is_empty() and request.get("action", "") != "harvest" and villager.survival.meal_slot() == -1:
				request = {}
			if not request.is_empty():
				var result := villager.request_task(request)
				if result.status == "failed" and request.has("soil"):
					_last_failed_plot = VillagerFarming.soil_of(request)
				return
		if bag.count("food") < 2 and (not gardener or villager.survival.meal_slot() == -1):
			request = {"action": "gather", "resource": "food"}
		elif bag.count("stone_pickaxe") == 0:
			if bag.count("stick") >= 2 and bag.count("stone") < 3:
				request = {"action": "gather", "resource": "stone"}
			elif bag.count("stick") >= 2:
				request = {"action": "craft", "recipe": "stone_pickaxe"}
			elif bag.count("stick") < 2 and bag.count("plank") >= 2:
				request = {"action": "craft", "recipe": "stick"}
			elif bag.count("log") > 0:
				request = {"action": "craft", "recipe": "plank"}
			else:
				request = {"action": "gather", "resource": "wood", "quantity": 2}
		elif bag.count("stone") < 3:
			request = {"action": "gather", "resource": "stone"}
		if not request.is_empty():
			villager.request_task(request)
			return
	super.update(npc, delta)
