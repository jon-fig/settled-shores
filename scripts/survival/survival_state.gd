class_name SurvivalState
extends RefCounted
## Satiety, hydration and energy are reserves in [0, 100]. Rates are points
## per simulated hour. Starting provisions are granted once per new actor.

const RATES := {"satiety": 1.6, "hydration": 2.4, "energy": 1.8}
const NEED_ACTIONS := {"hydration": "drink", "satiety": "eat", "energy": "rest"}
const REST_SECONDS := 3.0
const GROUND_REST_GAIN := 60.0
const BED_GAIN_PER_SECOND := 3.6
const BED_MIN_SLEEP_SECONDS := 25.0
const MOVING_ENERGY_PER_HOUR := 0.45
const WORKING_ENERGY_PER_HOUR := 1.2
const CRITICAL_RESERVE := 12.0
var inventory: Inventory
var needs := {"satiety": 100.0, "hydration": 100.0, "energy": 100.0}

func _init(slots := Inventory.CAPACITY) -> void:
	inventory = Inventory.new(slots)
	inventory.exchange({}, {"food": 2, "water": 1})

func advance(minutes: float, energy_surcharge := 0.0) -> void:
	if minutes <= 0.0 or not is_finite(minutes):
		return
	for key: String in RATES:
		needs[key] = maxf(0.0, float(needs[key]) - float(RATES[key]) * minutes / 60.0)
	needs.energy = maxf(0.0, float(needs.energy) - energy_surcharge * minutes / 60.0)

func sleep_for(seconds: float) -> void:
	if is_finite(seconds) and seconds > 0.0:
		needs.energy = minf(100.0, float(needs.energy) + seconds * BED_GAIN_PER_SECOND)

func can_sprint() -> bool:
	return minf(needs.satiety, minf(needs.hydration, needs.energy)) > CRITICAL_RESERVE

func recover(action: String, debit_slot := -1) -> String:
	var key: String
	var gain: float
	var error := ""
	var supply := ""
	if debit_slot >= 0:
		supply = inventory.slot_at(debit_slot).get("item", "")
	match action:
		"eat":
			key = "satiety"
			if debit_slot < 0:
				supply = "food"
			if Items.DEFINITIONS.get(supply, {}).get("category") != "food":
				return "Select food first."
			gain = Items.DEFINITIONS[supply].recovery
		"drink":
			key = "hydration"
			if debit_slot < 0:
				supply = "water"
			if Items.DEFINITIONS.get(supply, {}).get("category") != "drink":
				return "Select a drink first."
			gain = Items.DEFINITIONS[supply].recovery
		"rest":
			key = "energy"
			gain = GROUND_REST_GAIN
		_:
			return "Unknown need."
	if float(needs[key]) >= 99.99:
		return "%s is already full." % key.capitalize()
	if action == "eat":
		error = inventory.exchange({supply: 1}, {}, debit_slot)
	elif action == "drink":
		error = inventory.exchange({supply: 1}, {"empty_flask": 1}, debit_slot)
	if error == "":
		needs[key] = minf(100.0, float(needs[key]) + gain)
	return error

func save_data() -> Dictionary:
	return {"inventory": inventory.save_data(), "needs": needs.duplicate()}

func restore(raw: Variant, legacy_hotbar: Array = []) -> String:
	if not raw is Dictionary or not raw.get("needs") is Dictionary:
		return "Invalid survival state."
	var values := {}
	for key: String in RATES:
		var n: Variant = raw.needs.get(key)
		if not (n is float or n is int) or not is_finite(float(n)) or n < 0 or n > 100:
			return "Invalid %s reserve." % key
		values[key] = float(n)
	var error := inventory.restore(raw.get("inventory"), legacy_hotbar)
	if error == "":
		needs = values
	return error
