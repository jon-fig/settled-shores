class_name FarmWork
extends TimedAction
## Sustained player work on one farm plot. Validation is re-run before the
## atomic FarmActions transaction, so a plot that is taken, watered or harvested
## by somebody else first cannot be double-claimed or double-rewarded.

var soil := Vector3i.ZERO
var crop := ""
var slot := -1
var tool := ""

func begin(world: VoxelWorld, bag: Inventory, eye: Vector3, action_name: String, soil_cell: Vector3i, crop_id := "", debit_slot := -1) -> String:
	active = false
	completed = false
	if world == null or bag == null:
		return "Nothing to work."
	if not FarmActions.ACTIONS.has(action_name):
		return "Unknown farming action."
	var error := FarmActions.validate(world, bag, action_name, soil_cell, crop_id)
	if error != "":
		return error
	if not HarvestAction.can_reach(world, eye, FarmActions.target(world, soil_cell)):
		return "The plot is out of reach or hidden."
	soil = soil_cell
	crop = crop_id
	slot = debit_slot
	tool = bag.equipped
	return begin_timed(SurvivalBalance.farm_seconds(action_name), action_name, soil_cell)

func advance(world: VoxelWorld, bag: Inventory, eye: Vector3, seconds: float) -> Dictionary:
	if not active:
		return {"status": "failed", "reason": "Action is inactive."}
	if world == null or bag == null:
		cancel("World changed.")
		return {"status": "failed", "reason": "World changed."}
	# A till stroke is tied to the equipped hoe; swapping tools cancels it.
	if action == "till" and bag.equipped != tool:
		cancel("Tool changed.")
		return {"status": "failed", "reason": "Tool changed."}
	var error := FarmActions.validate(world, bag, action, soil, crop)
	if error != "":
		cancel(error)
		return {"status": "failed", "reason": error}
	if not HarvestAction.can_reach(world, eye, FarmActions.target(world, soil)):
		cancel("The plot is out of reach or hidden.")
		return {"status": "failed", "reason": "The plot is out of reach or hidden."}
	var status := advance_timed(seconds)
	if status == "running":
		return {"status": "running"}
	if status == "failed":
		return {"status": "failed", "reason": failure}
	error = FarmActions.perform(world, bag, eye, action, soil, crop, slot)
	if error != "":
		return {"status": "failed", "reason": error}
	return {"status": "completed", "action": action}
