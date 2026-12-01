class_name SurvivalState
extends RefCounted
## Satiety, hydration and energy are reserves in [0, 100]. Rates are points
## per simulated hour. Starting provisions are granted once per new actor.

const RATES := {"satiety": 1.6, "hydration": 2.4, "energy": 1.8}
const NEED_ACTIONS := {"hydration": "drink", "satiety": "eat", "energy": "rest"}
const BED_GAIN_PER_HOUR := 12.0
const GROUND_GAIN_PER_HOUR := 6.0
const MOVING_ENERGY_PER_HOUR := 0.45
const WORKING_ENERGY_PER_HOUR := 1.2
const CRITICAL_RESERVE := 12.0
var inventory: Inventory
var needs := {"satiety": 100.0, "hydration": 100.0, "energy": 100.0}

func _init(slots := Inventory.CAPACITY) -> void:
	inventory = Inventory.new(slots)
	inventory.exchange({}, {"food": 2, "water": 1})

func advance(minutes: float, energy_surcharge := 0.0, recovery_per_hour := 0.0, consume_supplies := true) -> void:
	if minutes <= 0.0 or not is_finite(minutes):
		return
	var hours := minutes / 60.0
	if consume_supplies:
		needs.satiety = maxf(0.0, needs.satiety - RATES.satiety * hours)
		needs.hydration = maxf(0.0, needs.hydration - RATES.hydration * hours)
	var rate := recovery_per_hour if recovery_per_hour > 0.0 else -float(RATES.energy) - energy_surcharge
	needs.energy = clampf(needs.energy + rate * hours, 0.0, 100.0)

func can_sprint() -> bool:
	return minf(needs.satiety, minf(needs.hydration, needs.energy)) > CRITICAL_RESERVE

## Keep one edible planting item in reserve unless hunger is critical.
func meal_slot() -> int:
	for i in range(inventory.capacity):
		var item: String = inventory.slot_at(i).get("item", "")
		if Items.DEFINITIONS.get(item, {}).get("category") != "food":
			continue
		if Crops.from_seed(item) == "" or inventory.count(item) > 1 or needs.satiety <= CRITICAL_RESERVE:
			return i
	return -1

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
				debit_slot = meal_slot()
				supply = inventory.slot_at(debit_slot).get("item", "")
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
		if action == "eat" and Items.DEFINITIONS[supply].has("hydration"):
			needs.hydration = minf(100.0, float(needs.hydration) + float(Items.DEFINITIONS[supply].hydration))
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
