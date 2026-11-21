class_name Recipes
extends RefCounted

enum Access { PERSONAL, WORKBENCH, NPC_FIELD }

## Each recipe is named for its output.
const DEFINITIONS := {
	"plank": {"cost": {"log": 1}, "yield": 4},
	"stick": {"cost": {"plank": 2}, "yield": 4},
	"crafting_table": {"cost": {"plank": 4}, "yield": 1},
	"wooden_axe": {"station": "workbench", "cost": {"plank": 3, "stick": 2}, "yield": 1},
	"wooden_pickaxe": {"station": "workbench", "cost": {"plank": 3, "stick": 2}, "yield": 1},
	"stone_axe": {"station": "workbench", "cost": {"stone": 3, "stick": 2}, "yield": 1},
	"stone_pickaxe": {"station": "workbench", "cost": {"stone": 3, "stick": 2}, "yield": 1},
}
const MAX_BATCH := 32

## Read-only recipe inspection for the interface. Returns
## {ok, error, missing, cost, output} so the UI never re-implements crafting
## rules; Recipes.craft() remains the only mutation path.
static func preview(bag: Inventory, recipe: String, batches: Variant = 1, access := Access.PERSONAL) -> Dictionary:
	if not DEFINITIONS.has(recipe):
		return {"ok": false, "error": "Unknown recipe.", "missing": {}, "cost": {}, "output": 0}
	if not Items.whole(batches, 1, MAX_BATCH):
		return {"ok": false, "error": "Choose 1–32 batches.", "missing": {}, "cost": {}, "output": 0}
	var definition: Dictionary = DEFINITIONS[recipe]
	var cost := {}
	var missing := {}
	for id: String in definition.cost:
		var required := int(definition.cost[id]) * int(batches)
		cost[id] = required
		var shortfall := required - bag.count(id)
		if shortfall > 0:
			missing[id] = shortfall
	var output := int(definition["yield"]) * int(batches)
	var error := bag.can_exchange(cost, {recipe: output})
	if requires_workbench(recipe) and access == Access.PERSONAL:
		error = "Use a crafting table to make this recipe."
	return {"ok": error == "", "error": error, "missing": missing, "cost": cost, "output": output}

static func requires_workbench(recipe: String) -> bool:
	return DEFINITIONS.get(recipe, {}).has("station")

static func craft(bag: Inventory, recipe: String, batches: Variant = 1, access := Access.PERSONAL) -> String:
	var plan := preview(bag, recipe, batches, access)
	if not plan.ok:
		return plan.error
	return bag.exchange(plan.cost, {recipe: plan.output})
