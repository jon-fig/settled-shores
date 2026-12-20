class_name SurvivalBalance
extends RefCounted
## Central balance table for survival pacing.
##
## Every duration, tool effectiveness value and nutritional value lives here so
## player actions, villager actions and the interface read one definition.
## Durations are real seconds of sustained interaction; nutrition amounts are
## points on the 0-100 survival meters.

# --- Gathering and terrain interaction -------------------------------------
const BERRY_SECONDS := 0.6
const CROP_HARVEST_SECONDS := 0.8
const STICK_SECONDS := 0.5
const SAND_SECONDS := 1.5
const DIRT_SECONDS := 2.0
const TREE_HAND_SECONDS := 10.0
const TREE_AXE_SECONDS := 3.5
const STONE_HAND_SECONDS := 10.0
const STONE_PICKAXE_SECONDS := 4.0
const COBBLESTONE_HAND_SECONDS := 10.0
const COBBLESTONE_PICKAXE_SECONDS := 3.0
const LOOSE_STONE_SECONDS := 0.7
const TILL_SECONDS := 1.2
## Planting, watering and harvested-leaf/decor touches keep their short stroke.
const FARM_STROKE_SECONDS := 0.8
const BED_HARVEST_SECONDS := 0.6
const BOAT_RECOVER_SECONDS := 0.6
## Dismantling a furnace returns the item and its contents as ground items.
const STATION_REMOVE_SECONDS := 1.0

# --- Settlement home-return ------------------------------------------------
## A villager with an assigned home walks back once its energy drops below
## this value. Night triggers the same return; urgent critical needs do not.
const HOME_RETURN_ENERGY := 40.0
const HOME_RETURN_ROUTINE_PHASES := ["evening", "night"]
const HEARTH_REFUEL_AT_SECONDS := 90.0

# --- Crafting ---------------------------------------------------------------
## Simple recipes take about a second; tools and equipment take 2.5-5 seconds.
const CRAFT_SECONDS := {
	"cobblestone": 1.0,
	"furnace": 5.0,
	"campfire": 5.0,
	"settlement_hearth": 8.0,
	"torch": 2.0,
	"plank": 1.2,
	"stick": 1.0,
	"bucket_empty": 2.5,
	"wooden_bowl": 2.0,
	"stone_hoe": 3.5,
	"stone_axe": 3.5,
	"stone_pickaxe": 3.5,
	"bed": 4.0,
	"boat": 5.0,
}
const DEFAULT_CRAFT_SECONDS := 2.0

# --- Nutrition --------------------------------------------------------------
## Satiety and hydration restored by one consumed item. `seconds` is the real
## time the restoration takes to drip in after the eating/drinking moment.
## Water is not food, so its satiety value is zero.
const NUTRITION := {
	"food": {"satiety": 8.0, "hydration": 5.0, "seconds": 5.0},
	"wheat": {"satiety": 6.0, "hydration": 0.0, "seconds": 5.0},
	"apple": {"satiety": 10.0, "hydration": 0.0, "seconds": 5.0},
	"melon_slice": {"satiety": 16.0, "hydration": 12.0, "seconds": 6.0},
	"tomato": {"satiety": 14.0, "hydration": 10.0, "seconds": 6.0},
	"carrot": {"satiety": 18.0, "hydration": 4.0, "seconds": 6.0},
	"potato": {"satiety": 20.0, "hydration": 2.0, "seconds": 7.0},
	"coconut": {"satiety": 24.0, "hydration": 28.0, "seconds": 8.0},
	"water": {"satiety": 0.0, "hydration": 30.0, "seconds": 4.0},
	# Round 4 prepared meals use the same gradual restoration queue. Soup and
	# stew replace a container that is returned atomically with the meal.
	"baked_potato": {"satiety": 34.0, "hydration": 2.0, "seconds": 8.0},
	"bread": {"satiety": 42.0, "hydration": 0.0, "seconds": 10.0},
	"vegetable_soup": {"satiety": 48.0, "hydration": 25.0, "seconds": 10.0},
	"hearty_vegetable_stew": {"satiety": 75.0, "hydration": 30.0, "seconds": 14.0},
}
const EMPTY_NUTRITION := {"satiety": 0.0, "hydration": 0.0, "seconds": 0.0}
## Meals that consume a reusable container and return it in the same
## transaction that removes the food.
const RETURNED_CONTAINERS := {
	"vegetable_soup": "wooden_bowl",
	"hearty_vegetable_stew": "wooden_bowl",
}
## Bounds the restoration queue so repeated consumption cannot grow it without
## limit; entries are consumed within seconds, so 24 is generous.
const MAX_PENDING_ENTRIES := 24
const MIN_RESTORE_SECONDS := 0.5

static func nutrition(item: String) -> Dictionary:
	var entry: Variant = NUTRITION.get(item)
	return (entry as Dictionary).duplicate() if entry is Dictionary else EMPTY_NUTRITION.duplicate()

## Container item returned after [param item] is eaten, or "" for ordinary food.
static func returned_container(item: String) -> String:
	return String(RETURNED_CONTAINERS.get(item, ""))

static func craft_seconds(recipe: String) -> float:
	return float(CRAFT_SECONDS.get(recipe, DEFAULT_CRAFT_SECONDS))

## Work stroke for a shared farm action. Tilling is slower than picking a crop.
static func farm_seconds(action: String) -> float:
	match action:
		"till":
			return TILL_SECONDS
		"harvest":
			return CROP_HARVEST_SECONDS
	return FARM_STROKE_SECONDS
