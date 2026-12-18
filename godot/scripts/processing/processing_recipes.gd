class_name ProcessingRecipes
extends RefCounted
## Recipe registry for autonomous processing stations.
##
## A station type names the recipes it can run. Every recipe declares all of its
## inputs, all of its outputs (including returned containers) and a duration in
## real seconds. Furnace recipes still run automatically from their ingredients;
## a player or NPC may also select a recipe explicitly.
##
## Round 2's single-input charcoal entry remains a normal multi-input recipe with
## one ingredient and one product, so legacy saves and the automatic furnace keep
## working without a special case.

const STATION_FURNACE := "furnace"
const STATION_CAMPFIRE := "campfire"

const DEFINITIONS := {
	"charcoal": {
		"name": "Charcoal",
		"stations": [STATION_FURNACE],
		"inputs": {"log": 1},
		"outputs": {"charcoal": 1},
		"seconds": 8.0,
	},
	"baked_potato": {
		"name": "Baked potato",
		"stations": [STATION_FURNACE, STATION_CAMPFIRE],
		"inputs": {"potato": 1},
		"outputs": {"baked_potato": 1},
		"seconds": 10.0,
	},
	"bread": {
		"name": "Bread",
		"stations": [STATION_FURNACE],
		"inputs": {"wheat": 3},
		"outputs": {"bread": 1},
		"seconds": 15.0,
	},
	"vegetable_soup": {
		"name": "Vegetable soup",
		"stations": [STATION_FURNACE, STATION_CAMPFIRE],
		"inputs": {"carrot": 1, "tomato": 1, "bucket_water": 1, "wooden_bowl": 1},
		"outputs": {"vegetable_soup": 1, "bucket_empty": 1},
		"seconds": 20.0,
	},
	"hearty_vegetable_stew": {
		"name": "Hearty vegetable stew",
		"stations": [STATION_FURNACE, STATION_CAMPFIRE],
		"inputs": {"potato": 2, "carrot": 1, "tomato": 1, "bucket_water": 1, "wooden_bowl": 1},
		"outputs": {"hearty_vegetable_stew": 1, "bucket_empty": 1},
		"seconds": 25.0,
	},
}

static func recipes_for(station_type: String) -> Array[String]:
	var result: Array[String] = []
	for id: String in DEFINITIONS:
		if supports_station(id, station_type):
			result.append(id)
	result.sort()
	return result

static func has_recipe(recipe: String) -> bool:
	return DEFINITIONS.has(recipe)

## Every recipe known to the game, sorted for deterministic interfaces.
static func all_recipes() -> Array[String]:
	var result: Array[String] = []
	for id: String in DEFINITIONS:
		result.append(id)
	result.sort()
	return result

static func supports_station(recipe: String, station_type: String) -> bool:
	var definition: Dictionary = DEFINITIONS.get(recipe, {})
	var stations: Variant = definition.get("stations", [])
	return stations is Array and (stations as Array).has(station_type)

## Kept as an alias for the older single-station call sites.
static func station_type(recipe: String) -> String:
	var stations: Variant = DEFINITIONS.get(recipe, {}).get("stations", [])
	return String(stations[0]) if stations is Array and not (stations as Array).is_empty() else ""

static func station_types(recipe: String) -> Array:
	var stations: Variant = DEFINITIONS.get(recipe, {}).get("stations", [])
	return (stations as Array).duplicate() if stations is Array else []

static func seconds(recipe: String) -> float:
	return float(DEFINITIONS.get(recipe, {}).get("seconds", 0.0))

static func seconds_for(station_type: String) -> float:
	var longest := 0.0
	for id: String in recipes_for(station_type):
		longest = maxf(longest, seconds(id))
	return longest

static func inputs(recipe: String) -> Dictionary:
	var values: Variant = DEFINITIONS.get(recipe, {}).get("inputs", {})
	return (values as Dictionary).duplicate() if values is Dictionary else {}

static func outputs(recipe: String) -> Dictionary:
	var values: Variant = DEFINITIONS.get(recipe, {}).get("outputs", {})
	return (values as Dictionary).duplicate() if values is Dictionary else {}

## First ingredient/output. Retained for callers that only need the primary item.
static func input_item(recipe: String) -> String:
	var values := inputs(recipe)
	return String(values.keys()[0]) if not values.is_empty() else ""

static func output_item(recipe: String) -> String:
	var values := outputs(recipe)
	return String(values.keys()[0]) if not values.is_empty() else ""

## Accepts any ingredient of any recipe a station type can run.
static func accepts_input(station_type: String, item: String) -> bool:
	for id: String in recipes_for(station_type):
		if inputs(id).has(item):
			return true
	return false

## First matching recipe for an input item, or "" when the station refuses it.
static func recipe_for_input(station_type: String, item: String) -> String:
	for id: String in recipes_for(station_type):
		if inputs(id).has(item):
			return id
	return ""

## True when every required ingredient is present in [param inventory].
static func has_ingredients(recipe: String, inventory: Inventory) -> bool:
	if inventory == null:
		return false
	for item: String in inputs(recipe):
		if inventory.count(item) < int(inputs(recipe)[item]):
			return false
	return true

## Shortages keyed by item, measured against [param inventory]. Empty when the
## recipe can start.
static func missing_ingredients(recipe: String, inventory: Inventory) -> Dictionary:
	var missing := {}
	if inventory == null:
		return missing
	for item: String in inputs(recipe):
		var shortfall := int(inputs(recipe)[item]) - inventory.count(item)
		if shortfall > 0:
			missing[item] = shortfall
	return missing

static func label(recipe: String) -> String:
	if not DEFINITIONS.has(recipe):
		return "Unknown recipe"
	return String(DEFINITIONS[recipe].get("name", recipe.capitalize()))

## Full ingredient line for interfaces and diagnostics, for example
## "1 × Carrot + 1 × Tomato + 1 × Water bucket".
static func ingredient_text(recipe: String) -> String:
	var parts: PackedStringArray = []
	for item: String in inputs(recipe):
		parts.append("%d × %s" % [int(inputs(recipe)[item]), Items.label(item)])
	return ", ".join(parts)

static func output_text(recipe: String) -> String:
	var parts: PackedStringArray = []
	for item: String in outputs(recipe):
		parts.append("%d × %s" % [int(outputs(recipe)[item]), Items.label(item)])
	return ", ".join(parts)
