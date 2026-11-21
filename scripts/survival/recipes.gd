class_name Recipes
extends RefCounted

## Each recipe is named for its output.
const DEFINITIONS := {
	"plank": {"cost": {"log": 1}, "yield": 4},
	"stick": {"cost": {"plank": 2}, "yield": 4},
	"wooden_axe": {"cost": {"plank": 3, "stick": 2}, "yield": 1},
	"wooden_pickaxe": {"cost": {"plank": 3, "stick": 2}, "yield": 1},
	"stone_axe": {"cost": {"stone": 3, "stick": 2}, "yield": 1},
	"stone_pickaxe": {"cost": {"stone": 3, "stick": 2}, "yield": 1},
}
const MAX_BATCH := 32

static func craft(bag: Inventory, recipe: String, batches: Variant = 1) -> String:
	if not DEFINITIONS.has(recipe):
		return "Unknown recipe."
	if not Items.whole(batches, 1, MAX_BATCH):
		return "Choose 1–32 batches."
	var definition: Dictionary = DEFINITIONS[recipe]
	var cost := {}
	for id: String in definition.cost:
		cost[id] = int(definition.cost[id]) * batches
	return bag.exchange(cost, {recipe: int(definition["yield"]) * batches})
