class_name ResourceKinds
extends RefCounted
## Authoritative resource classification shared by discovery, memory, harvest
## eligibility and the LLM observation layer.
##
## Categories are derived from [Items.HARVEST] and [Blocks], so a new gatherable
## block becomes visible to every consumer without editing a second hardcoded
## list. This is classification only: observation never grants harvest rights,
## and the existing interaction rules remain authoritative.

## Category names used by resource memory. They are intentionally broader than
## item ids: a berry is "berry" whether it came from a legacy bush or a modern
## berry bush.
const CATEGORY_LABELS := {
	"water": "water",
	"berry": "berries",
	"carrot": "wild carrots",
	"potato": "wild potatoes",
	"tomato": "wild tomatoes",
	"apple": "apples",
	"melon": "wild melons",
	"coconut": "coconuts",
	"campfire": "campfires",
	"seed": "seeds",
	"wood": "wood",
	"stone": "stone",
	"cobblestone": "cobblestone",
	"stick": "sticks",
	"crop": "cultivated crops",
	"material": "materials",
}

## Resource ids accepted by VillagerTasks gather requests mapped to memory
## categories. "food" covers both legacy and modern berry bushes.
const TASK_RESOURCES := {
	"wood": "wood",
	"stone": "stone",
	"food": "berry",
	"wheat_seed": "seed",
	"carrot_seeds": "carrot",
	"potato_seeds": "potato",
	"tomato_seeds": "tomato",
	"tomato_seed": "tomato",
	"carrot": "carrot",
	"potato": "potato",
	"tomato": "tomato",
	"apple": "apple",
	"melon": "melon",
	"melon_seeds": "melon",
	"melon_slice": "melon",
	"coconut": "coconut",
}

const FOOD_CATEGORIES := ["berry", "carrot", "potato", "tomato", "apple", "melon", "coconut", "crop"]
const WATER_CATEGORIES := ["water"]

## The memory category for a task's concrete target block.
static func category_for_block(block: int) -> String:
	if block == Blocks.AIR:
		return ""
	if Blocks.is_water(block):
		return "water"
	# Wild melons and ferns keep their own food categories even though the melon
	# is also a farmable crop block and the fern also yields seeds.
	if block == Blocks.MELON:
		return "melon"
	if block == Blocks.NATURAL_FERN:
		return "apple"
	if block == Blocks.NATURAL_PALM:
		return "coconut"
	if Blocks.is_crop(block):
		return "crop"
	if Items.yields_logs(block):
		return "wood"
	var rule: Dictionary = Items.HARVEST.get(block, {})
	var item := String(rule.get("item", ""))
	match item:
		"apple":
			return "apple"
		"melon_slice":
			return "melon"
		"food":
			return "berry"
		"carrot":
			return "carrot"
		"potato":
			return "potato"
		"tomato", "tomato_seed", "tomato_seeds":
			return "tomato"
		"wheat_seed":
			return "seed"
		"stone":
			return "stone"
		"cobblestone":
			return "cobblestone"
		"stick":
			return "stick"
		"log":
			return "wood"
	if rule.has("bonus_item") and String(rule.bonus_item) != "":
		return "material"
	if item != "":
		return "material"
	return ""

## Category for a gather request resource id ("wood", "food", ...).
static func category_for_task_resource(resource: String) -> String:
	return String(TASK_RESOURCES.get(resource, ""))

## Whether an already-stored category description still matches a live block.
## Bucket searches accept only full sources; drinking and flask refilling also
## accept flowing water, preserving the existing conservation rules.
static func matches_block(category: String, block: int, full_source_only := false) -> bool:
	match category:
		"water":
			return block == Blocks.SPRING if full_source_only else Blocks.is_water(block)
		"wood":
			return Items.yields_logs(block)
		"berry":
			return block == Blocks.BERRY_BUSH or block == Blocks.BUSH
		"apple":
			return block == Blocks.NATURAL_FERN
		"melon":
			return block == Blocks.MELON
		"coconut":
			return block == Blocks.NATURAL_PALM
		"stone":
			return block == Blocks.STONE or block == Blocks.LOOSE_STONE
		"cobblestone":
			return block == Blocks.COBBLESTONE
		"crop":
			return Blocks.is_crop(block)
		_:
			return category_for_block(block) == category

## Observation category shown to LLM-controlled villagers. This is a read-only
## description; it can differ from the memory category (for example crops are
## reported separately), but water blocks share the "water" label.
static func observation_category(block: int) -> String:
	if block == Blocks.AIR:
		return ""
	if Blocks.is_water(block):
		return "water"
	if block == Blocks.NATURAL_FERN:
		return "apple"
	if block == Blocks.MELON:
		return "wild_melon"
	if Blocks.is_crop(block):
		return "crops"
	if Items.yields_logs(block):
		return "wood"
	var rule: Dictionary = Items.HARVEST.get(block, {})
	var item := String(rule.get("item", ""))
	match item:
		"apple":
			return "apple"
		"melon_slice":
			return "wild_melon"
		"food":
			return "food"
		"carrot":
			return "wild_carrot"
		"potato":
			return "wild_potato"
		"tomato_seed":
			return "wild_tomato"
		"tomato", "tomato_seeds":
			return "wild_tomato"
		"wheat_seed":
			return "seeds"
		"log":
			return "wood"
		"stone":
			return "stone"
		"cobblestone":
			return "cobblestone"
		"stick":
			return "sticks"
	if rule.has("bonus_item") and String(rule.bonus_item) != "":
		return "materials"
	if item != "":
		return "materials"
	return ""

static func label(category: String) -> String:
	return String(CATEGORY_LABELS.get(category, category))

static func is_food_category(category: String) -> bool:
	return FOOD_CATEGORIES.has(category)

## Item yielded by the block's primary harvest rule, or "".
static func item_of(block: int) -> String:
	return String(Items.HARVEST.get(block, {}).get("item", ""))
