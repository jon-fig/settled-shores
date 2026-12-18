class_name CraftAction
extends TimedAction
## Timed wrapper around the existing atomic Recipes.craft() transaction.
##
## Timing only decides *when* the transaction may run. `Recipes.preview()` still
## owns validation and `Recipes.craft()` still plans and commits every ingredient
## and output atomically, so an interrupted craft spends nothing and a completed
## craft cannot run twice.

var recipe := ""
var batches := 1

func begin(bag: Inventory, recipe_id: String, count: Variant = 1, access := Recipes.Access.PERSONAL) -> String:
	active = false
	completed = false
	if bag == null:
		return "No inventory."
	var plan := Recipes.preview(bag, recipe_id, count, access)
	if not bool(plan["ok"]):
		var reason := String(plan["error"])
		return reason if reason != "" else "Recipe unavailable."
	recipe = recipe_id
	batches = int(count)
	return begin_timed(SurvivalBalance.craft_seconds(recipe_id), "craft")

## Returns running, completed or failed. The transaction happens exactly once,
## on the tick that completes the action.
func advance(bag: Inventory, seconds: float, access := Recipes.Access.PERSONAL) -> Dictionary:
	if not active:
		return {"status": "failed", "reason": "Action is inactive."}
	if bag == null:
		cancel("No inventory.")
		return {"status": "failed", "reason": "No inventory."}
	var status := advance_timed(seconds)
	if status == "running":
		return {"status": "running"}
	if status == "failed":
		return {"status": "failed", "reason": failure}
	var error := Recipes.craft(bag, recipe, batches, access)
	if error != "":
		return {"status": "failed", "reason": error}
	return {
		"status": "completed",
		"recipe": recipe,
		"batches": batches,
		"output": int(Recipes.DEFINITIONS[recipe]["yield"]) * batches,
	}
