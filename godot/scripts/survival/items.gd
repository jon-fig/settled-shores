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
	# Nutrition is defined once in SurvivalBalance.NUTRITION; these entries keep
	# only their identity, category and stack limit.
	"food": {"name": "Wild berries", "category": "food", "stack": 12},
	"water": {"name": "Full water flask", "category": "drink", "stack": 1},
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
	"wheat": {"name": "Wheat", "category": "food", "stack": 24},
	# Round 2 processing: charcoal is both a furnace fuel and a material.
	"charcoal": {"name": "Charcoal", "category": "material", "stack": 32},
	# A placeable processing station, not a voxel block: the world registry owns
	# its cell, contents and orientation.
	"furnace": {"name": "Stone furnace", "category": "station", "stack": 4},
	"campfire": {"name": "Campfire", "category": "station", "stack": 4},
	"settlement_hearth": {"name": "Settlement hearth", "category": "station", "stack": 1},
	"spent_campfire": {"name": "Spent campfire", "category": "station", "stack": 4},
	"torch": {"name": "Unlit torch", "category": "torch", "stack": 32},
	"lit_torch": {"name": "Lit torch", "category": "torch", "stack": 1},
	"used_torch": {"name": "Extinguished torch", "category": "torch", "stack": 1},
	"spent_torch": {"name": "Spent torch", "category": "torch", "stack": 1},
	"carrot": {"name": "Carrot", "category": "food", "stack": 16},
	"potato": {"name": "Potato", "category": "food", "stack": 16},
	"carrot_seeds": {"name": "Carrot seeds", "category": "seed", "stack": 32},
	"potato_seeds": {"name": "Potato seeds", "category": "seed", "stack": 32},
	"tomato_seed": {"name": "Tomato seeds", "category": "seed", "stack": 32},
	"tomato_seeds": {"name": "Tomato seeds", "category": "seed", "stack": 32},
	"tomato": {"name": "Tomato", "category": "food", "stack": 16},
	"coconut": {"name": "Coconut", "category": "food", "stack": 12},
	# Part 2 foraging: orchard fruit, wild melon slices and plantable melon seeds.
	"apple": {"name": "Apple", "category": "food", "stack": 16},
	"melon_slice": {"name": "Melon slice", "category": "food", "stack": 16},
	"melon_seeds": {"name": "Melon seeds", "category": "seed", "stack": 32},
	# Round 4 cooking: reusable bowls and prepared meals. Nutrition lives in
	# SurvivalBalance.NUTRITION so the player, villagers and interface share it.
	"wooden_bowl": {"name": "Wooden bowl", "category": "container", "stack": 16},
	"baked_potato": {"name": "Baked potato", "category": "food", "stack": 12},
	"bread": {"name": "Bread", "category": "food", "stack": 12},
	"vegetable_soup": {"name": "Vegetable soup", "category": "food", "stack": 8},
	"hearty_vegetable_stew": {"name": "Hearty vegetable stew", "category": "food", "stack": 8},
}

## Sustained harvesting rules. `seconds` is bare-handed time; `tool_seconds` is
## the time with the matching tool equipped. Values live in SurvivalBalance so
## the player, villagers and the progress indicator share one definition.
const HARVEST := {
	Blocks.MUD: {"item": "dirt", "seconds": SurvivalBalance.DIRT_SECONDS},
	Blocks.SNOW: {"seconds": 0.3},
	Blocks.WOOD: {"item": "log", "seconds": SurvivalBalance.TREE_HAND_SECONDS, "tool": "axe", "tool_seconds": SurvivalBalance.TREE_AXE_SECONDS},
	# Solid stone and cobblestone yield nothing bare-handed: the pickaxe is required.
	Blocks.STONE: {"item": "stone", "seconds": SurvivalBalance.STONE_HAND_SECONDS, "tool": "pickaxe", "tool_seconds": SurvivalBalance.STONE_PICKAXE_SECONDS, "required": true},
	Blocks.LOOSE_STONE: {"item": "stone", "quantity": 3, "seconds": SurvivalBalance.LOOSE_STONE_SECONDS},
	Blocks.BUSH: {"item": "food", "quantity": 4, "seconds": SurvivalBalance.BERRY_SECONDS},
	Blocks.BERRY_BUSH: {"item": "food", "quantity": 4, "seconds": SurvivalBalance.BERRY_SECONDS},
	Blocks.DECOR_SHRUB: {"seconds": 0.18},
	Blocks.SHORT_GRASS: {"item": "wheat_seed", "chance": 0.10, "seconds": 0.12},
	Blocks.WILD_CARROT: {"item": "carrot", "bonus_item": "carrot_seeds", "bonus_chance": 1.0, "seconds": 0.22},
	Blocks.WILD_POTATO: {"item": "potato", "bonus_item": "potato_seeds", "bonus_chance": 1.0, "seconds": 0.24},
	Blocks.WILD_TOMATO: {"item": "tomato", "bonus_item": "tomato_seeds", "bonus_chance": 1.0, "seconds": 0.28},
	Blocks.NATURAL_OAK: {"item": "log", "quantity": 5, "seconds": SurvivalBalance.TREE_HAND_SECONDS, "tool": "axe", "tool_seconds": SurvivalBalance.TREE_AXE_SECONDS},
	Blocks.NATURAL_CONIFER: {"item": "log", "quantity": 6, "seconds": SurvivalBalance.TREE_HAND_SECONDS, "tool": "axe", "tool_seconds": SurvivalBalance.TREE_AXE_SECONDS},
	Blocks.NATURAL_PALM: {"item": "log", "quantity": 5, "bonus_item": "coconut", "bonus_quantity": 3, "bonus_chance": 1.0, "seconds": SurvivalBalance.TREE_HAND_SECONDS, "tool": "axe", "tool_seconds": SurvivalBalance.TREE_AXE_SECONDS},
	Blocks.NATURAL_TRUNK: {"item": "log", "seconds": SurvivalBalance.TREE_HAND_SECONDS, "tool": "axe", "tool_seconds": SurvivalBalance.TREE_AXE_SECONDS},
	Blocks.NATURAL_DEAD_TREE: {"item": "log", "quantity": 3, "seconds": SurvivalBalance.TREE_HAND_SECONDS, "tool": "axe", "tool_seconds": SurvivalBalance.TREE_AXE_SECONDS},
	Blocks.NATURAL_CACTUS: {"seconds": 0.6, "tool": "axe"},
	Blocks.NATURAL_BIRCH: {"item": "log", "quantity": 5, "seconds": SurvivalBalance.TREE_HAND_SECONDS, "tool": "axe", "tool_seconds": SurvivalBalance.TREE_AXE_SECONDS},
	Blocks.NATURAL_WILLOW: {"item": "log", "quantity": 6, "seconds": SurvivalBalance.TREE_HAND_SECONDS, "tool": "axe", "tool_seconds": SurvivalBalance.TREE_AXE_SECONDS},
	Blocks.NATURAL_REED: {"item": "stick", "quantity": 2, "seconds": SurvivalBalance.STICK_SECONDS},
	Blocks.NATURAL_FERN: {"item": "wheat_seed", "chance": 0.5, "bonus_item": "apple", "bonus_chance": 0.15,"seconds": 0.6},
	Blocks.MELON: {"item": "melon_slice", "quantity_min": 3, "quantity_max": 5, "bonus_item": "melon_seeds", "bonus_chance": 0.5, "seconds": 5.0},
	Blocks.LEAVES: {"item": "leaves", "bonus_item": "apple", "bonus_chance": 0.005, "seconds": 0.25},
	Blocks.DIRT: {"item": "dirt", "seconds": SurvivalBalance.DIRT_SECONDS},
	Blocks.GRASS: {"item": "dirt", "seconds": SurvivalBalance.DIRT_SECONDS},
	# Legacy tables can be removed from old worlds, but never return a crafting-table item.
	Blocks.CRAFTING_TABLE: {"seconds": 0.8, "tool": "axe"},
	Blocks.PLANKS: {"item": "plank", "seconds": 0.6, "tool": "axe"},
	Blocks.COBBLESTONE: {"item": "cobblestone", "seconds": SurvivalBalance.COBBLESTONE_HAND_SECONDS, "tool": "pickaxe", "tool_seconds": SurvivalBalance.COBBLESTONE_PICKAXE_SECONDS, "required": true}, Blocks.TALL_GRASS: {"item": "wheat_seed", "chance": 0.25, "seconds": 0.15},
	Blocks.SAND: {"item": "sand", "seconds": SurvivalBalance.SAND_SECONDS},
	Blocks.GRAVEL: {"item": "gravel", "seconds": 0.65, "tool": "pickaxe"},
	Blocks.FLOWER_RED: {"seconds": 0.15}, Blocks.FLOWER_BLUE: {"seconds": 0.15},
	Blocks.FLOWER_YELLOW: {"seconds": 0.15},
	Blocks.FARMLAND: {"item": "dirt", "seconds": SurvivalBalance.DIRT_SECONDS},
}

## Sustained time for one harvest of `block` with `tool_id` equipped. A matching
## tool uses its `tool_seconds`; anything else falls back to bare-handed time.
static func harvest_seconds(block: int, tool_id: String) -> float:
	var rule: Dictionary = HARVEST.get(block, {})
	var equipped: Dictionary = DEFINITIONS.get(tool_id, {})
	var matched: bool = rule.has("tool") and rule.tool == equipped.get("kind", "")
	if matched and rule.has("tool_seconds"):
		return float(rule.tool_seconds)
	return float(rule.get("seconds", 0.0))

## True when `tool_id` matches the rule's required or preferred tool kind.
static func matching_tool(block: int, tool_id: String) -> bool:
	var rule: Dictionary = HARVEST.get(block, {})
	if not rule.has("tool"):
		return false
	return rule.tool == DEFINITIONS.get(tool_id, {}).get("kind", "")

## Stable position-based yield rolls prevent save/reload or cancelled work from
## rerolling a plant. Both player and NPC harvesting call this helper.
static func yields_logs(block: int) -> bool:
	return block != Blocks.NATURAL_TRUNK and HARVEST.get(block, {}).get("item", "") == "log"

static func harvest_yields(block: int, cell: Vector3i, world_seed: int) -> Dictionary:
	var rule: Dictionary = HARVEST.get(block, {})
	var result := {}
	var item := String(rule.get("item", ""))
	if item != "" and _yield_roll(cell, world_seed, 17) < float(rule.get("chance", 1.0)):
		var quantity := int(rule.get("quantity", 1))
		if rule.has("quantity_min") or rule.has("quantity_max"):
			var low := int(rule.get("quantity_min", quantity))
			var high := int(rule.get("quantity_max", low))
			var span := maxi(0, high - low)
			quantity = low + int(floor(_yield_roll(cell, world_seed, 23) * float(span + 1)))
			quantity = clampi(quantity, low, high)
		result[item] = quantity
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
	if id == "charcoal":
		return "Burns for %d seconds in a furnace." % roundi(Fuel.burn_seconds("charcoal"))
	if id == "wooden_bowl":
		return "A reusable bowl for soup and stew. Returned when the meal is eaten."
	if id in ["baked_potato", "bread", "vegetable_soup", "hearty_vegetable_stew"]:
		return "A prepared meal. Eat from the bag or with it selected."
	if Crops.from_seed(id) != "":
		return "Right-click tilled soil to plant." + (" Use from the bag to eat." if item.category == "food" else "")
	match item.get("category", ""):
		"furniture":
			return "Right-click a clear floor with the bed selected. Aim at a placed bed and press E to sleep."
		"station":
			return "Right-click clear, solid ground to place. Aim at it and press E to load wood and fuel."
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
