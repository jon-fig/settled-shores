class_name ProcessingRecipes
extends RefCounted
## Recipe registry for autonomous processing stations.
##
## A station type names its recipes; each recipe has exactly one input item, one
## output item and a duration in real seconds. Future cooking or kiln stations
## only add entries here (and a station type), so the processing core never
## needs to know about charcoal specifically.

const STATION_FURNACE := "furnace"

const DEFINITIONS := {
	"charcoal": {
		"station": STATION_FURNACE,
		"input": "log",
		"output": "charcoal",
		"seconds": 8.0,
	},
}

static func recipes_for(station_type: String) -> Array[String]:
	var result: Array[String] = []
	for id: String in DEFINITIONS:
		if String(DEFINITIONS[id].station) == station_type:
			result.append(id)
	result.sort()
	return result

static func has_recipe(recipe: String) -> bool:
	return DEFINITIONS.has(recipe)

static func station_type(recipe: String) -> String:
	return String(DEFINITIONS.get(recipe, {}).get("station", ""))

static func seconds(recipe: String) -> float:
	return float(DEFINITIONS.get(recipe, {}).get("seconds", 0.0))

static func input_item(recipe: String) -> String:
	return String(DEFINITIONS.get(recipe, {}).get("input", ""))

static func output_item(recipe: String) -> String:
	return String(DEFINITIONS.get(recipe, {}).get("output", ""))

## Accepts the input of any recipe a station type can run.
static func accepts_input(station_type: String, item: String) -> bool:
	for id: String in recipes_for(station_type):
		if input_item(id) == item:
			return true
	return false

## First matching recipe for an input item, or "" when the station refuses it.
static func recipe_for_input(station_type: String, item: String) -> String:
	for id: String in recipes_for(station_type):
		if input_item(id) == item:
			return id
	return ""

static func label(recipe: String) -> String:
	if not DEFINITIONS.has(recipe):
		return "Unknown recipe"
	return "%s → %s" % [Items.label(input_item(recipe)), Items.label(output_item(recipe))]
