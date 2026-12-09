class_name FireState
extends RefCounted
## Simulation-only fire state shared by campfires and future fire sources.
## Visual residency never owns or advances this data.

const EPSILON := 0.0001

var ignited := false
var burn_remaining := 0.0
var stored_fuel := 0.0
var fuel_capacity := 0.0

func setup(capacity: float, initial_fuel := 0.0, starts_lit := false) -> void:
	fuel_capacity = maxf(0.0, capacity)
	stored_fuel = clampf(initial_fuel, 0.0, fuel_capacity)
	ignited = starts_lit and stored_fuel > EPSILON
	if ignited:
		burn_remaining = stored_fuel
		stored_fuel = 0.0

func is_burning() -> bool:
	return ignited and burn_remaining > EPSILON

func ignite() -> bool:
	if is_burning():
		return false
	if burn_remaining <= EPSILON:
		if stored_fuel <= EPSILON:
			return false
		burn_remaining = stored_fuel
		stored_fuel = 0.0
	ignited = true
	return true

func extinguish() -> bool:
	if not ignited:
		return false
	stored_fuel = minf(fuel_capacity, stored_fuel + burn_remaining)
	burn_remaining = 0.0
	ignited = false
	return true

func add_fuel(seconds: float) -> float:
	if not is_finite(seconds) or seconds <= 0.0:
		return 0.0
	var added := minf(seconds, maxf(0.0, fuel_capacity - stored_fuel - burn_remaining))
	if ignited:
		burn_remaining += added
	else:
		stored_fuel += added
	return added

func advance(seconds: float) -> bool:
	if not is_finite(seconds) or seconds <= 0.0 or not ignited:
		return false
	var was_burning := is_burning()
	burn_remaining = maxf(0.0, burn_remaining - seconds)
	if burn_remaining <= EPSILON:
		burn_remaining = 0.0
		ignited = false
	return was_burning != is_burning()

func save_data() -> Dictionary:
	return {"ignited": ignited, "burn_remaining": burn_remaining, "stored_fuel": stored_fuel}

static func validate(raw: Variant, capacity: float) -> String:
	if not raw is Dictionary or not raw.get("ignited") is bool:
		return "invalid fire state"
	for key: String in ["burn_remaining", "stored_fuel"]:
		var value: Variant = raw.get(key)
		if not (value is int or value is float) or not is_finite(float(value)) or float(value) < 0.0:
			return "invalid fire fuel state"
	if float(raw.burn_remaining) + float(raw.stored_fuel) > capacity + EPSILON:
		return "fire fuel exceeds capacity"
	if bool(raw.ignited) and float(raw.burn_remaining) <= EPSILON:
		return "ignited fire has no burn time"
	if not bool(raw.ignited) and float(raw.burn_remaining) > EPSILON:
		return "extinguished fire has active burn time"
	return ""

func restore(raw: Dictionary) -> void:
	ignited = bool(raw.ignited)
	burn_remaining = float(raw.burn_remaining)
	stored_fuel = float(raw.stored_fuel)
