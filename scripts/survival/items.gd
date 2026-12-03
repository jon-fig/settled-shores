class_name Items
extends RefCounted
## String item IDs live in bags, recipes and save files.

const DEFINITIONS := {
	"bed": {"name": "Bed", "category": "furniture", "stack": 4},
	"log": {"name": "Wood log", "block": Blocks.WOOD, "category": "material", "stack": 16},
	"plank": {"name": "Plank", "block": Blocks.PLANKS, "category": "material", "stack": 32},
	"stick": {"name": "Stick", "category": "material", "stack": 32},
	"stone": {"name": "Stone", "block": Blocks.STONE, "category": "material", "stack": 16},
	"stone_axe": {"name": "Stone axe", "category": "tool", "stack": 1, "kind": "axe", "speed": 3.0},
	"stone_pickaxe": {"name": "Stone pickaxe", "category": "tool", "stack": 1, "kind": "pickaxe", "speed": 1.8},
	"food": {"name": "Wild berries", "category": "food", "stack": 12, "recovery": 45.0},
	"water": {"name": "Full water flask", "category": "drink", "stack": 1, "recovery": 55.0},
	"empty_flask": {"name": "Empty water flask", "category": "container", "stack": 1},
	# Both bucket states use the same original wooden icon family. They are
	# deliberately non-stackable so a water bucket cannot duplicate source cells.
	"bucket_empty": {"name": "Empty bucket", "category": "bucket", "stack": 1},
	"bucket_water": {"name": "Water bucket", "category": "bucket", "stack": 1},
	"boat": {"name": "Wooden boat", "category": "boat", "stack": 1},
	# Kept so older inventories and placed legacy tables still load. It is no
	# longer craftable and tables no longer unlock recipes.
	"crafting_table": {"name": "Crafting table (legacy)", "category": "station", "stack": 8, "block": Blocks.CRAFTING_TABLE},
	"dirt": {"name": "Dirt", "category": "block", "stack": 32, "block": Blocks.DIRT},
	"leaves": {"name": "Leaves", "category": "block", "stack": 32, "block": Blocks.LEAVES},
	"cobblestone": {"name": "Cobblestone", "category": "block", "stack": 32, "block": Blocks.COBBLESTONE},
	"sand": {"name": "Sand", "category": "block", "stack": 32, "block": Blocks.SAND},
	"gravel": {"name": "Gravel", "category": "block", "stack": 32, "block": Blocks.GRAVEL},
	"stone_hoe": {"name": "Stone hoe", "category": "tool", "kind": "hoe", "speed": 1.0, "stack": 1},
	"wheat_seed": {"name": "Wheat seeds", "category": "seed", "stack": 32},
	"wheat": {"name": "Wheat", "category": "material", "stack": 24},
	"carrot": {"name": "Carrot", "category": "food", "stack": 16, "recovery": 22.0},
	"potato": {"name": "Potato", "category": "food", "stack": 16, "recovery": 16.0},
	"tomato_seed": {"name": "Tomato seeds", "category": "seed", "stack": 32},
	"tomato": {"name": "Tomato", "category": "food", "stack": 16, "recovery": 18.0},
	"coconut": {"name": "Coconut", "category": "food", "stack": 12, "recovery": 24.0, "hydration": 18.0},
}

const HARVEST := {
	Blocks.MUD: {"item": "dirt", "seconds": 0.45},
	Blocks.SNOW: {"seconds": 0.3},
	Blocks.WOOD: {"item": "log", "seconds": 1.8, "tool": "axe"},
	Blocks.STONE: {"item": "stone", "seconds": 1.4, "tool": "pickaxe", "required": true},
	Blocks.LOOSE_STONE: {"item": "stone", "quantity": 3, "seconds": 0.7},
	Blocks.BUSH: {"item": "food", "seconds": 0.5},
	Blocks.BERRY_BUSH: {"item": "food", "seconds": 0.5},
	Blocks.DECOR_SHRUB: {"seconds": 0.18},
	Blocks.SHORT_GRASS: {"item": "wheat_seed", "chance": 0.10, "seconds": 0.12},
	Blocks.WILD_CARROT: {"item": "carrot", "seconds": 0.22},
	Blocks.WILD_POTATO: {"item": "potato", "seconds": 0.24},
	Blocks.WILD_TOMATO: {"item": "tomato_seed", "bonus_item": "tomato", "bonus_chance": 0.35, "seconds": 0.28},
	Blocks.NATURAL_OAK: {"item": "log", "quantity": 5, "seconds": 1.8, "tool": "axe"},
	Blocks.NATURAL_CONIFER: {"item": "log", "quantity": 6, "seconds": 1.9, "tool": "axe"},
	Blocks.NATURAL_PALM: {"item": "log", "quantity": 5, "bonus_item": "coconut", "bonus_quantity": 3, "bonus_chance": 1.0, "seconds": 1.9, "tool": "axe"},
	Blocks.NATURAL_TRUNK: {"item": "log", "seconds": 1.8, "tool": "axe"},
	Blocks.NATURAL_DEAD_TREE: {"item": "log", "quantity": 3, "seconds": 1.6, "tool": "axe"},
	Blocks.NATURAL_CACTUS: {"seconds": 0.6, "tool": "axe"},
	Blocks.NATURAL_BIRCH: {"item": "log", "quantity": 5, "seconds": 1.8, "tool": "axe"},
	Blocks.NATURAL_WILLOW: {"item": "log", "quantity": 6, "seconds": 1.9, "tool": "axe"},
	Blocks.NATURAL_REED: {"item": "stick", "quantity": 2, "seconds": 0.4},
	Blocks.NATURAL_FERN: {"seconds": 0.2},
	Blocks.LEAVES: {"item": "leaves", "seconds": 0.25},
	Blocks.DIRT: {"item": "dirt", "seconds": 0.45},
	Blocks.GRASS: {"item": "dirt", "seconds": 0.45},
	# Legacy tables can be removed from old worlds, but never return a crafting-table item.
	Blocks.CRAFTING_TABLE: {"seconds": 0.8, "tool": "axe"},
	Blocks.PLANKS: {"item": "plank", "seconds": 0.6, "tool": "axe"},
	Blocks.COBBLESTONE: {"item": "cobblestone", "seconds": 1.2, "tool": "pickaxe", "required": true}, Blocks.TALL_GRASS: {"item": "wheat_seed", "chance": 0.25, "seconds": 0.15},
	Blocks.SAND: {"item": "sand", "seconds": 0.45},
	Blocks.GRAVEL: {"item": "gravel", "seconds": 0.65, "tool": "pickaxe"},
	Blocks.FLOWER_RED: {"seconds": 0.15}, Blocks.FLOWER_BLUE: {"seconds": 0.15},
	Blocks.FLOWER_YELLOW: {"seconds": 0.15},
	Blocks.FARMLAND: {"item": "dirt", "seconds": 0.45},
}

## Stable position-based yield rolls prevent save/reload or cancelled work from
## rerolling a plant. Both player and NPC harvesting call this helper.
static func yields_logs(block: int) -> bool:
	return block != Blocks.NATURAL_TRUNK and HARVEST.get(block, {}).get("item", "") == "log"

static func harvest_yields(block: int, cell: Vector3i, world_seed: int) -> Dictionary:
	var rule: Dictionary = HARVEST.get(block, {})
	var result := {}
	var item := String(rule.get("item", ""))
	if item != "" and _yield_roll(cell, world_seed, 17) < float(rule.get("chance", 1.0)):
		result[item] = int(rule.get("quantity", 1))
	var bonus := String(rule.get("bonus_item", ""))
	if bonus != "" and _yield_roll(cell, world_seed, 29) < float(rule.get("bonus_chance", 0.0)):
		result[bonus] = int(rule.get("bonus_quantity", 1))
	return result

static func _yield_roll(cell: Vector3i, world_seed: int, salt: int) -> float:
	var h := cell.x * 73856093 ^ cell.y * 83492791 ^ cell.z * 19349663 ^ world_seed ^ salt * 265443576
	h = (h ^ (h >> 13)) * 1274126177
	return float((h ^ (h >> 16)) & 0x7fffffff) / float(0x7fffffff)

static func placeable_block(id: String) -> int:
	return int(DEFINITIONS.get(id, {}).get("block", Blocks.AIR))

static func description(id: String) -> String:
	var item: Dictionary = DEFINITIONS.get(id, {})
	if id == "stone_hoe":
		return "Right-click clear grass or dirt to till a plot."
	if Crops.from_seed(id) != "":
		return "Right-click tilled soil to plant." + (" Use from the bag to eat." if item.category == "food" else "")
	match item.get("category", ""):
		"furniture":
			return "Right-click a clear floor with the bed selected. Aim at a placed bed and press E to sleep."
		"tool":
			return "Select its hotbar slot to equip. Speeds up %s harvests." % String(item.kind)
		"food":
			return "Restores hunger. Use from the bag or right-click with it selected."
		"drink":
			return "Restores hydration and returns an empty flask."
		"bucket":
			if id == "bucket_water":
				return "Right-click tilled soil or a crop to water it. Right-click another surface to pour a source."
			return "Right-click a full water source to fill this bucket."
		"boat":
			return "Right-click water to place. Aim at it and press E to board, or hold left click to recover it."
	if item.has("block"):
		return "Select its hotbar slot and right-click to place."
	return "Ingredient for crafting."

static func label(id: String) -> String:
	return String(DEFINITIONS.get(id, {}).get("name", id))

## Developer category groups. A group names one or more item categories, so the
## console lists and grants every item registered under those categories without
## a hardcoded item table. A raw category name (for example `seed`) also works.
const CATEGORY_GROUPS := {
	"tools": ["tool"],
	"consumables": ["food", "drink"],
	"materials": ["material"],
}

## Every category that currently has at least one registered item, sorted.
static func categories() -> Array[String]:
	var seen := {}
	for id: String in DEFINITIONS:
		var category := String(DEFINITIONS[id].get("category", ""))
		if category != "":
			seen[category] = true
	var names: Array[String] = []
	for category: String in seen.keys():
		names.append(category)
	names.sort()
	return names

## Sorted group names for help text and console output.
static func group_names() -> Array[String]:
	var names: Array[String] = []
	for group: String in CATEGORY_GROUPS.keys():
		names.append(group)
	names.sort()
	return names

static func is_known_group(group: String) -> bool:
	return group == "all" or CATEGORY_GROUPS.has(group) or categories().has(group)

## Registered item ids that belong to a group, a raw category or `all`.
## Returns an empty array for an unknown group.
static func ids_for_group(group: String) -> Array[String]:
	if not is_known_group(group):
		return []
	var wanted: Array = CATEGORY_GROUPS.get(group, [group])
	var ids: Array[String] = []
	for id: String in DEFINITIONS:
		var category := String(DEFINITIONS[id].get("category", ""))
		if group == "all" or category in wanted:
			ids.append(id)
	ids.sort()
	return ids

## Sensible default for `give_all`: unique equipment arrives one at a time,
## bulk resources arrive as a usable handful without filling the bag.
static func default_bulk_quantity(group: String) -> int:
	match group:
		"materials":
			return 16
		"consumables":
			return 8
	return 1

static func is_equippable(id: String) -> bool:
	return DEFINITIONS.get(id, {}).get("category", "") == "tool"

## JSON represents integers as floats. Reject fractional or non-finite values.
static func whole(value: Variant, low: int, high: int) -> bool:
	if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
		return false
	return value >= low and value <= high and float(value) == floorf(float(value))
