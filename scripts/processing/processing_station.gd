class_name ProcessingStation
extends RefCounted
## One autonomous processing station and its inventories.
##
## The station owns slots for input, fuel and output, a burn budget and the
## elapsed time of the current recipe. It never uses a player action lifecycle:
## the world ticks it wherever it stands, whether or not anything is drawn.
##
## Every mutation is validated before it is applied. A recipe completes only
## when the output accepts the result and the input is still present, so an
## interrupted or failed transfer cannot create or delete items.

const SLOT_INPUT := "input"
const SLOT_FUEL := "fuel"
const SLOT_OUTPUT := "output"
const SLOT_NAMES := [SLOT_INPUT, SLOT_FUEL, SLOT_OUTPUT]

const STATE_IDLE := "idle"
const STATE_READY := "ready"
const STATE_PROCESSING := "processing"
const STATE_OUT_OF_FUEL := "out_of_fuel"
const STATE_BLOCKED := "blocked"

const SLOT_CAPACITY := 1
const EPSILON := 0.0001

var station_id := ""
var station_type := ProcessingRecipes.STATION_FURNACE
var cell := Vector3i.ZERO
var facing := 0
var input := Inventory.new(SLOT_CAPACITY)
var fuel := Inventory.new(SLOT_CAPACITY)
var output := Inventory.new(SLOT_CAPACITY)
## Seconds of the current recipe already completed. Preserved across missing
## fuel and blocked output so refuelling resumes instead of restarting.
var progress := 0.0
## Seconds left on the currently burning fuel unit.
var burn_remaining := 0.0
## Total completed cycles, exposed for tests and diagnostics.
var completed := 0

func setup(p_id: String, p_type: String, p_cell: Vector3i, p_facing := 0) -> void:
	station_id = p_id
	station_type = p_type
	cell = p_cell
	facing = posmod(p_facing, 4)

## Inventory belonging to one of the three slots, or null for a bad name.
func slot(name: String) -> Inventory:
	match name:
		SLOT_INPUT:
			return input
		SLOT_FUEL:
			return fuel
		SLOT_OUTPUT:
			return output
	return null

func recipe() -> String:
	for id: String in ProcessingRecipes.recipes_for(station_type):
		if input.count(ProcessingRecipes.input_item(id)) > 0:
			return id
	return ""

func recipe_seconds() -> float:
	var id := recipe()
	return ProcessingRecipes.seconds(id) if id != "" else 0.0

## A recipe is only worth burning fuel for when its output still fits.
func output_has_room(id := recipe()) -> bool:
	if id == "":
		return false
	return output.space_for(ProcessingRecipes.output_item(id)) > 0

func fuel_present() -> bool:
	for stack: Dictionary in fuel.stacks():
		if Fuel.is_fuel(String(stack.item)):
			return true
	return false

func is_active() -> bool:
	return burn_remaining > EPSILON and progress > EPSILON

## Full state for the interface and for tests. `reason` is player-facing and
## always explains why processing cannot proceed.
func status() -> Dictionary:
	var id := recipe()
	var state := STATE_IDLE
	var reason := "Add an input to begin."
	if id != "":
		if not output_has_room(id):
			state = STATE_BLOCKED
			reason = "Output is full."
		elif progress > EPSILON and burn_remaining > EPSILON:
			state = STATE_PROCESSING
			reason = ""
		elif burn_remaining > EPSILON or fuel_present():
			state = STATE_READY
			reason = ""
		else:
			state = STATE_OUT_OF_FUEL
			reason = "Add fuel to continue."
	var seconds := ProcessingRecipes.seconds(id) if id != "" else 0.0
	return {
		"state": state,
		"reason": reason,
		"recipe": id,
		"label": ProcessingRecipes.label(id) if id != "" else "No recipe",
		"progress": progress,
		"duration": seconds,
		"ratio": clampf(progress / seconds, 0.0, 1.0) if seconds > 0.0 else 0.0,
		"remaining": maxf(0.0, seconds - progress) if id != "" else 0.0,
		"fuel_remaining": burn_remaining,
		"fuel_capacity": Fuel.longest_burn(),
		"active": is_active(),
	}

## Advances processing by real seconds. Returns true when the visual activity
## (lit or dark) changed, so the registry only touches that one model.
func advance(seconds: float) -> bool:
	if seconds <= 0.0 or not is_finite(seconds):
		return false
	var was_active := is_active()
	var remaining := seconds
	# A station can finish several stacked cycles in one long step. Bound the
	# loop so a huge delta (a debug calendar jump, for example) cannot freeze.
	var guard := 0
	while remaining > EPSILON and guard < 64:
		guard += 1
		var id := recipe()
		if id == "" or not output_has_room(id):
			break
		if progress >= ProcessingRecipes.seconds(id) - EPSILON:
			if not _finish_cycle(id):
				break
			continue
		if burn_remaining <= EPSILON:
			if not _light_fuel():
				break
		var step := minf(remaining, ProcessingRecipes.seconds(id) - progress)
		step = minf(step, burn_remaining)
		if step <= EPSILON:
			break
		progress += step
		burn_remaining = maxf(0.0, burn_remaining - step)
		remaining -= step
		if progress >= ProcessingRecipes.seconds(id) - EPSILON and not _finish_cycle(id):
			break
	return was_active != is_active()

## Consumes one unit of the first valid fuel stack. Only called while a recipe
## has input and output room, so fuel is never spent on a stalled station.
func _light_fuel() -> bool:
	for index in range(fuel.capacity):
		var stack := fuel.slot_at(index)
		var id := String(stack.get("item", ""))
		if id == "" or not Fuel.is_fuel(id):
			continue
		if fuel.remove(id, 1) != "":
			return false
		burn_remaining = Fuel.burn_seconds(id)
		return true
	return false

## Commits one output unit, then removes one input. Output is checked first so
## a full slot can never eat the log.
func _finish_cycle(id: String) -> bool:
	var in_id := ProcessingRecipes.input_item(id)
	var out_id := ProcessingRecipes.output_item(id)
	if input.count(in_id) < 1 or output.space_for(out_id) < 1:
		return false
	var add_error := output.add(out_id, 1)
	if add_error != "":
		return false
	var remove_error := input.remove(in_id, 1)
	if remove_error != "":
		# The output was added but the input could not be removed: roll the
		# output back so resources cannot be duplicated.
		output.remove(out_id, 1)
		return false
	progress = 0.0
	completed += 1
	return true

# ---------------------------------------------------------------------------
# Transfers (the interface and NPCs share these validated paths)
# ---------------------------------------------------------------------------

## Why [param item] cannot be placed into [param slot_name]; "" means it can.
func can_accept(slot_name: String, item: String) -> String:
	match slot_name:
		SLOT_INPUT:
			if not ProcessingRecipes.accepts_input(station_type, item):
				return "A furnace only accepts wood logs."
		SLOT_FUEL:
			if not Fuel.is_fuel(item):
				return "%s is not a furnace fuel." % Items.label(item)
		SLOT_OUTPUT:
			return "Finished goods are taken from the output."
		_:
			return "Unknown station slot."
	var inventory := slot(slot_name)
	if inventory == null:
		return "Unknown station slot."
	return "Station full." if inventory.space_for(item) <= 0 else ""

## Moves items from the player bag into input or fuel. Returns an error string.
func deposit(bag: Inventory, player_slot: int, quantity: Variant) -> String:
	if bag == null:
		return "No inventory."
	var stack := bag.slot_at(player_slot)
	var item := String(stack.get("item", ""))
	if item == "":
		return "That slot is empty."
	if not Items.whole(quantity, 1, 32768):
		return "Choose a positive quantity."
	if not ProcessingRecipes.accepts_input(station_type, item) and not Fuel.is_fuel(item):
		return "A furnace only accepts wood input and fuel."
	var target := SLOT_INPUT if ProcessingRecipes.accepts_input(station_type, item) else SLOT_FUEL
	var error := can_accept(target, item)
	if error != "":
		return error
	var amount := mini(int(quantity), int(stack.count))
	amount = mini(amount, slot(target).space_for(item))
	if amount <= 0:
		return "Station full."
	return bag.transfer(slot(target), item, amount)

## Moves items from a station slot back to the player. The output slot yields
## completed goods; input and fuel can be taken back before they are used.
func withdraw(bag: Inventory, slot_name: String, quantity: Variant) -> String:
	if bag == null:
		return "No inventory."
	var inventory := slot(slot_name)
	if inventory == null:
		return "Unknown station slot."
	if not Items.whole(quantity, 1, 32768):
		return "Choose a positive quantity."
	var stack := inventory.stacks()
	if stack.is_empty():
		return "That slot is empty."
	var item := String(stack[0].item)
	var amount := mini(int(quantity), int(stack[0].count))
	if bag.space_for(item) < amount:
		return "Inventory is full."
	return inventory.transfer(bag, item, amount)

## Foundational NPC/automation behaviour: top up input, add fuel when the
## current unit is spent and collect finished goods when there is room.
## Returns {"ok", "actions": [{"kind", "item", "quantity"}], "message"}.
func auto_service(bag: Inventory) -> Dictionary:
	var actions: Array[Dictionary] = []
	if bag == null:
		return {"ok": false, "actions": actions, "message": "No inventory."}
	# Load first, collect last: charcoal taken out of the output slot must not be
	# selected again as fuel during the same service.
	if input.space_for("log") > 0 and bag.count("log") > 0:
		var amount := mini(input.space_for("log"), bag.count("log"))
		if amount > 0 and bag.transfer(input, "log", amount) == "":
			actions.append({"kind": "deposit", "slot": SLOT_INPUT, "item": "log", "quantity": amount})
	var fuel_id := _preferred_fuel(bag)
	if fuel_id != "" and fuel.space_for(fuel_id) > 0:
		if bag.transfer(fuel, fuel_id, 1) == "":
			actions.append({"kind": "deposit", "slot": SLOT_FUEL, "item": fuel_id, "quantity": 1})
	var collected := _collect_output(bag)
	if not collected.is_empty():
		actions.append(collected)
	if actions.is_empty():
		return {"ok": false, "actions": actions, "message": "Nothing to do at this furnace."}
	return {"ok": true, "actions": actions, "message": _service_message(actions)}

func _collect_output(bag: Inventory) -> Dictionary:
	for stack: Dictionary in output.stacks():
		var item := String(stack.item)
		var amount := mini(int(stack.count), bag.space_for(item))
		if amount <= 0:
			continue
		if output.transfer(bag, item, amount) == "":
			return {"kind": "collect", "item": item, "quantity": amount}
	return {}

func _preferred_fuel(bag: Inventory) -> String:
	for id: String in Fuel.PREFERENCE:
		if Fuel.is_fuel(id) and bag.count(id) > 0 and fuel.space_for(id) > 0:
			return id
	return ""

static func _service_message(actions: Array[Dictionary]) -> String:
	var parts: PackedStringArray = []
	for action: Dictionary in actions:
		var verb := String({"deposit": "added", "collect": "collected"}.get(String(action.kind), "moved"))
		parts.append("%s %d × %s" % [verb, int(action.quantity), Items.label(String(action.item))])
	return ", ".join(parts)

# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

func save_data() -> Dictionary:
	return {
		"id": station_id,
		"type": station_type,
		"cell": [cell.x, cell.y, cell.z],
		"facing": facing,
		"input": input.save_data(),
		"fuel": fuel.save_data(),
		"output": output.save_data(),
		"progress": progress,
		"burn_remaining": burn_remaining,
		"completed": completed,
	}

static func validate_saved(raw: Variant) -> String:
	if not raw is Dictionary:
		return "Invalid processing station."
	if not raw.get("id") is String or String(raw.id).strip_edges() == "":
		return "Processing station has no identity."
	if not _known_station_type(String(raw.get("type", ""))):
		return "Unknown processing station type."
	var coords: Variant = raw.get("cell")
	if not coords is Array or coords.size() != 3:
		return "Invalid processing station position."
	for axis: Variant in coords:
		if not Items.whole(axis, 0, 65535):
			return "Invalid processing station position."
	if not Items.whole(raw.get("facing"), 0, 3):
		return "Invalid processing station orientation."
	for key: String in ["input", "fuel", "output"]:
		var error := _validate_slot(raw.get(key))
		if error != "":
			return error
	if not _finite_in_range(raw.get("progress"), 0.0, 3600.0):
		return "Invalid processing progress."
	if not _finite_in_range(raw.get("burn_remaining"), 0.0, Fuel.longest_burn()):
		return "Invalid remaining fuel."
	if raw.has("completed") and not Items.whole(raw.completed, 0, 1000000000):
		return "Invalid completed count."
	return ""

static func _known_station_type(value: String) -> bool:
	return value == ProcessingRecipes.STATION_FURNACE

static func _validate_slot(raw: Variant) -> String:
	if not raw is Dictionary:
		return "Invalid station slot."
	var entries: Variant = raw.get("stacks", [])
	if not entries is Array or entries.size() > SLOT_CAPACITY:
		return "Invalid station slot contents."
	for stack: Variant in entries:
		if not stack is Dictionary or not Items.DEFINITIONS.has(stack.get("item")):
			return "Unknown item in a station slot."
		if not Items.whole(stack.get("count"), 1, Items.DEFINITIONS[stack.item].stack):
			return "Invalid quantity in a station slot."
	return ""

static func _finite_in_range(value: Variant, low: float, high: float) -> bool:
	if not (value is float or value is int) or not is_finite(float(value)):
		return false
	return float(value) >= low and float(value) <= high

func restore(raw: Dictionary) -> String:
	var error := validate_saved(raw)
	if error != "":
		return error
	station_id = String(raw.id)
	station_type = String(raw.type)
	var coords: Array = raw.cell
	cell = Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
	facing = int(raw.facing)
	for key: String in ["input", "fuel", "output"]:
		var restored := Inventory.new(SLOT_CAPACITY)
		var slot_error := restored.restore(raw.get(key))
		if slot_error != "":
			return slot_error
		match key:
			SLOT_INPUT:
				input = restored
			SLOT_FUEL:
				fuel = restored
			SLOT_OUTPUT:
				output = restored
	progress = float(raw.get("progress", 0.0))
	burn_remaining = float(raw.get("burn_remaining", 0.0))
	completed = int(raw.get("completed", 0))
	return ""
