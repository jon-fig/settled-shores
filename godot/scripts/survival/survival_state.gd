class_name SurvivalState
extends RefCounted
## Satiety, hydration and energy are reserves in [0, 100]. Rates are points
## per simulated hour. Starting provisions are granted once per new actor.
##
## Eating and drinking keep their existing instant interaction and animation but
## queue a gradual restoration that drips in over a few real seconds. The queue
## is serialized with the actor, so a save/load cannot silently lose it.

const RATES := {"satiety": 1.6, "hydration": 2.4, "energy": 1.8}
const NEED_ACTIONS := {"hydration": "drink", "satiety": "eat", "energy": "rest"}
const BED_GAIN_PER_HOUR := 12.0
const GROUND_GAIN_PER_HOUR := 6.0
const MOVING_ENERGY_PER_HOUR := 0.45
const WORKING_ENERGY_PER_HOUR := 1.2
const CRITICAL_RESERVE := 12.0
const MAX_RESERVE := 100.0
var inventory: Inventory
var needs := {"satiety": 100.0, "hydration": 100.0, "energy": 100.0}
## Pending meter restoration, keyed by reserve. Each entry restores `remaining`
## points of its `total` over `seconds` of real time.
var pending := {"satiety": [], "hydration": []}

func _init(slots := Inventory.CAPACITY) -> void:
	inventory = Inventory.new(slots)
	inventory.exchange({}, {"food": 2, "water": 1})

func advance(minutes: float, energy_surcharge := 0.0, recovery_per_hour := 0.0, consume_supplies := true) -> void:
	if minutes <= 0.0 or not is_finite(minutes):
		return
	var hours := minutes / 60.0
	if consume_supplies:
		needs.satiety = maxf(0.0, needs.satiety - RATES.satiety * hours)
		var hydration_multiplier := 1.5 if float(needs.satiety) <= 0.0 else 1.0
		needs.hydration = maxf(0.0, needs.hydration - RATES.hydration * hydration_multiplier * hours)
	var rate := recovery_per_hour if recovery_per_hour > 0.0 else -float(RATES.energy) - energy_surcharge
	needs.energy = clampf(needs.energy + rate * hours, 0.0, MAX_RESERVE)

func is_dead() -> bool:
	return float(needs.hydration) <= 0.0

func can_sprint() -> bool:
	return minf(needs.satiety, minf(needs.hydration, needs.energy)) > CRITICAL_RESERVE

## Select the meal that best addresses the current deficits. Prepared foods and
## stew naturally rank above raw ingredients without a separate food tier.
## Keep one edible planting item in reserve unless hunger is critical.
func meal_slot() -> int:
	var best := -1
	var best_score := -INF
	var satiety_deficit := MAX_RESERVE - effective("satiety")
	var hydration_deficit := MAX_RESERVE - effective("hydration")
	for i in range(inventory.capacity):
		var item: String = inventory.slot_at(i).get("item", "")
		if Items.DEFINITIONS.get(item, {}).get("category") != "food":
			continue
		if Crops.from_seed(item) != "" and inventory.count(item) <= 1 and needs.satiety > CRITICAL_RESERVE:
			continue
		var nutrition := SurvivalBalance.nutrition(item)
		var score := float(nutrition.satiety) * (0.25 + satiety_deficit / MAX_RESERVE)
		score += float(nutrition.hydration) * (0.25 + hydration_deficit / MAX_RESERVE)
		if score > best_score:
			best_score = score
			best = i
	return best

## Consumes one item atomically, then queues its nutrition. The meter does not
## jump: `tick_restoration()` delivers the points over the item's period.
func recover(action: String, debit_slot := -1) -> String:
	var key: String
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
		"drink":
			key = "hydration"
			if debit_slot < 0:
				supply = "water"
			if Items.DEFINITIONS.get(supply, {}).get("category") != "drink":
				return "Select a drink first."
		_:
			return "Unknown need."
	if float(needs[key]) >= MAX_RESERVE - 0.01:
		return "%s is already full." % key.capitalize()
	if action == "eat":
		# A meal that used a reusable bowl returns it in the same transaction
		# that removes the food. If the bag cannot receive it (and the emptied
		# food slot cannot hold it), nothing is consumed.
		var gain := {}
		var returned := SurvivalBalance.returned_container(supply)
		if returned != "":
			gain[returned] = 1
		error = inventory.exchange({supply: 1}, gain, debit_slot)
	elif action == "drink":
		error = inventory.exchange({supply: 1}, {"empty_flask": 1}, debit_slot)
	if error == "":
		var nutrition := SurvivalBalance.nutrition(supply)
		queue_restoration("satiety", float(nutrition["satiety"]), float(nutrition["seconds"]))
		queue_restoration("hydration", float(nutrition["hydration"]), float(nutrition["seconds"]))
	return error

## Queues gradual restoration for one reserve. Zero and negative amounts are
## ignored, so water never queues satiety and wheat never queues hydration.
func queue_restoration(key: String, amount: float, seconds: float) -> void:
	if not pending.has(key) or amount <= 0.0 or not is_finite(amount):
		return
	# Never queue more than the meter can still take, including what is already
	# waiting. Eating at a nearly full meter restores the headroom and no more,
	# so a clamped amount can never be banked for later.
	var headroom := MAX_RESERVE - float(needs[key]) - pending_gain(key)
	amount = minf(amount, headroom)
	if amount <= 0.0:
		return
	var queue: Array = pending[key]
	if queue.size() >= SurvivalBalance.MAX_PENDING_ENTRIES:
		# Merge into the oldest entry rather than dropping the new nutrition.
		var oldest: Dictionary = queue[0]
		oldest["total"] = float(oldest["total"]) + amount
		oldest["remaining"] = float(oldest["remaining"]) + amount
		return
	queue.append({
		"total": amount,
		"remaining": amount,
		"seconds": maxf(SurvivalBalance.MIN_RESTORE_SECONDS, seconds),
	})

## Total points still waiting to be delivered to `key`.
func pending_gain(key: String) -> float:
	var total := 0.0
	for entry: Dictionary in pending.get(key, []):
		total += float(entry.get("remaining", 0.0))
	return total

func pending_total() -> float:
	return pending_gain("satiety") + pending_gain("hydration")

## Reserve including restoration already queued for it. Needs decisions use
## this so a meal that is still dripping in counts as addressed instead of
## making an actor eat its whole bag in one sitting.
func effective(key: String) -> float:
	return clampf(float(needs.get(key, 0.0)) + pending_gain(key), 0.0, MAX_RESERVE)

## Advances every queued restoration by real elapsed seconds. Frame-rate
## independent: the caller supplies the tick length. Points stop at the meter
## maximum; the remainder of that entry is simply finished.
func tick_restoration(seconds: float) -> void:
	if seconds <= 0.0 or not is_finite(seconds):
		return
	for key: String in pending:
		var queue: Array = pending[key]
		for index in range(queue.size() - 1, -1, -1):
			var entry: Dictionary = queue[index]
			var period := maxf(SurvivalBalance.MIN_RESTORE_SECONDS, float(entry["seconds"]))
			var room := MAX_RESERVE - float(needs[key])
			if room <= 0.0 or float(entry["remaining"]) <= 0.0:
				queue.remove_at(index)
				continue
			var rate := float(entry["total"]) / period
			var step := minf(rate * seconds, float(entry["remaining"]))
			step = minf(step, room)
			needs[key] = minf(MAX_RESERVE, float(needs[key]) + step)
			entry["remaining"] = float(entry["remaining"]) - step
			if float(entry["remaining"]) <= 0.000001:
				queue.remove_at(index)

func save_data() -> Dictionary:
	return {"inventory": inventory.save_data(), "needs": needs.duplicate(), "pending": _pending_save()}

func _pending_save() -> Dictionary:
	var result := {}
	for key: String in pending:
		var rows := []
		for entry: Dictionary in pending[key]:
			rows.append([float(entry["total"]), float(entry["remaining"]), float(entry["seconds"])])
		if not rows.is_empty():
			result[key] = rows
	return result

## `pending` is optional: saves written before gradual restoration simply load
## with an empty queue.
func restore(raw: Variant, legacy_hotbar: Array = []) -> String:
	if not raw is Dictionary or not raw.get("needs") is Dictionary:
		return "Invalid survival state."
	var values := {}
	for key: String in RATES:
		var n: Variant = raw.needs.get(key)
		if not (n is float or n is int) or not is_finite(float(n)) or n < 0 or n > MAX_RESERVE:
			return "Invalid %s reserve." % key
		values[key] = float(n)
	var pending_error := _validate_pending(raw.get("pending"))
	if pending_error != "":
		return pending_error
	var error := inventory.restore(raw.get("inventory"), legacy_hotbar)
	if error == "":
		needs = values
		_load_pending(raw.get("pending"))
	return error

func _validate_pending(raw: Variant) -> String:
	if raw == null:
		return ""
	if not raw is Dictionary:
		return "Invalid pending restoration."
	var count := 0
	for key: Variant in raw:
		if not pending.has(key):
			return "Unknown pending reserve."
		var rows: Variant = raw[key]
		if not rows is Array or rows.size() > SurvivalBalance.MAX_PENDING_ENTRIES:
			return "Invalid pending restoration queue."
		for row: Variant in rows:
			if not row is Array or row.size() != 3:
				return "Invalid pending restoration entry."
			for value: Variant in row:
				if not (value is float or value is int) or not is_finite(float(value)):
					return "Invalid pending restoration value."
			if row[0] <= 0.0 or row[1] <= 0.0 or row[1] > row[0] or row[2] < SurvivalBalance.MIN_RESTORE_SECONDS:
				return "Invalid pending restoration amount."
		count += rows.size()
	if count > SurvivalBalance.MAX_PENDING_ENTRIES:
		return "Too many pending restorations."
	return ""

func _load_pending(raw: Variant) -> void:
	pending = {"satiety": [], "hydration": []}
	if not raw is Dictionary:
		return
	for key: String in raw:
		for row: Array in raw[key]:
			pending[key].append({
				"total": float(row[0]),
				"remaining": float(row[1]),
				"seconds": float(row[2]),
			})
