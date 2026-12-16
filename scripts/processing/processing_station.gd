class_name ProcessingStation
extends RefCounted
## One autonomous processing station and its inventories.
##
## The station owns slots for ingredients, fuel and products, plus the elapsed
## time of the current recipe. It never uses a player action lifecycle: the world
## ticks it wherever it stands, whether or not anything is drawn.
##
## Recipes may have several ingredients and several products (for example soup
## consumes vegetables, water and a bowl and returns the empty water bucket).
## Ingredients are consumed only when a cycle completes. A cycle pauses, keeping
## its progress, when ingredients or output room are missing. Switching to a
## different recipe explicitly cancels the current cycle and resets progress.
##
## A campfire station never owns fuel: its [member heat_source] is the persistent
## [FireState] that already burns independently. Its progress advances only while
## that fire is burning, and the fire is never consumed twice.

const SLOT_INPUT := "input"
const SLOT_FUEL := "fuel"
const SLOT_OUTPUT := "output"
const SLOT_NAMES := [SLOT_INPUT, SLOT_FUEL, SLOT_OUTPUT]

const STATE_IDLE := "idle"
const STATE_READY := "ready"
const STATE_PROCESSING := "processing"
const STATE_COMPLETE := "complete"
const STATE_OUT_OF_FUEL := "out_of_fuel"
const STATE_EXTINGUISHED := "extinguished"
const STATE_BLOCKED := "blocked"
const STATE_MISSING := "missing"

## Legacy station slots held one stack. Multiple ingredients need more room, so
## the input has eight stacks and the output two (a meal plus a returned
## container). Fuel still holds one stack, preserving charcoal pacing.
const SLOT_CAPACITY := 1
const INPUT_CAPACITY := 8
const FUEL_CAPACITY := 1
const OUTPUT_CAPACITY := 2
const EPSILON := 0.0001

var station_id := ""
var station_type := ProcessingRecipes.STATION_FURNACE
var cell := Vector3i.ZERO
var facing := 0
var input := Inventory.new(INPUT_CAPACITY)
var fuel := Inventory.new(FUEL_CAPACITY)
var output := Inventory.new(OUTPUT_CAPACITY)
## Explicit player/NPC recipe choice. "" means auto-select the first recipe
## whose ingredients are present, which preserves the Round 2 charcoal flow.
var selected_recipe := ""
## Recipe that owns [member progress]. Kept across pauses and auto-cleared only
## when an auto cycle has no ingredients left and no progress to protect.
var locked_recipe := ""
## Seconds of the current recipe already completed. Preserved across missing
## ingredients, heat or output room so refuelling/resuming continues.
var progress := 0.0
## Seconds left on the currently burning fuel unit (furnace only).
var burn_remaining := 0.0
## Total completed cycles, exposed for tests and diagnostics.
var completed := 0
## Persistent fire used by campfire cooking. Null for self-fuelled stations.
var heat_source: FireState = null

func setup(p_id: String, p_type: String, p_cell: Vector3i, p_facing := 0) -> void:
	station_id = p_id
	station_type = p_type
	cell = p_cell
	facing = posmod(p_facing, 4)
	_configure_capacities()

func _configure_capacities() -> void:
	if input.capacity != INPUT_CAPACITY:
		input = Inventory.new(INPUT_CAPACITY)
	if fuel.capacity != FUEL_CAPACITY:
		fuel = Inventory.new(FUEL_CAPACITY)
	if output.capacity != OUTPUT_CAPACITY:
		output = Inventory.new(OUTPUT_CAPACITY)

func uses_shared_heat() -> bool:
	return station_type == ProcessingRecipes.STATION_CAMPFIRE

func set_heat_source(state: FireState) -> void:
	heat_source = state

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

func slot_capacity(name: String) -> int:
	match name:
		SLOT_INPUT:
			return INPUT_CAPACITY
		SLOT_FUEL:
			return FUEL_CAPACITY
		SLOT_OUTPUT:
			return OUTPUT_CAPACITY
	return 0

## Slots exposed by this station. A campfire has no fuel slot because its
## permanent fire needs no refuelling.
func slot_names() -> Array[String]:
	var result: Array[String] = [SLOT_INPUT]
	if not uses_shared_heat():
		result.append(SLOT_FUEL)
	result.append(SLOT_OUTPUT)
	return result

func supported_recipes() -> Array[String]:
	return ProcessingRecipes.recipes_for(station_type)

## Recipe currently displayed/advanced. Explicit selections remain visible even
## while their ingredients are missing; auto-selection only chooses a complete
## recipe. A paused cycle keeps its recipe so progress cannot be reassigned.
func recipe() -> String:
	_cleanup_auto_lock()
	if locked_recipe != "" and _valid_recipe(locked_recipe):
		return locked_recipe
	if selected_recipe != "" and _valid_recipe(selected_recipe):
		return selected_recipe
	for id: String in supported_recipes():
		if ProcessingRecipes.has_ingredients(id, input):
			return id
	return ""

func _valid_recipe(id: String) -> bool:
	return ProcessingRecipes.supports_station(id, station_type)

func _cleanup_auto_lock() -> void:
	if locked_recipe == "":
		return
	if not _valid_recipe(locked_recipe):
		locked_recipe = ""
		progress = 0.0
		return
	if selected_recipe == "" and progress <= EPSILON and not ProcessingRecipes.has_ingredients(locked_recipe, input):
		locked_recipe = ""

func recipe_seconds() -> float:
	var id := recipe()
	return ProcessingRecipes.seconds(id) if id != "" else 0.0

## Explicitly choose a recipe, or "" for automatic selection. Changing recipe
## while a cycle is partially complete cancels that cycle and resets its
## progress; ingredients and finished products are untouched.
func select_recipe(id: String) -> String:
	if id != "" and not _valid_recipe(id):
		return "%s cannot make %s." % [_station_label(), ProcessingRecipes.label(id)]
	var changed := id != selected_recipe
	if changed and (progress > EPSILON or locked_recipe != ""):
		progress = 0.0
		locked_recipe = ""
	selected_recipe = id
	if id == "":
		locked_recipe = ""
	return ""

func selected_or_active_recipe() -> String:
	return recipe()

func missing_ingredients(id := "") -> Dictionary:
	var target := id if id != "" else recipe()
	if target == "":
		return {}
	return ProcessingRecipes.missing_ingredients(target, input)

func has_ingredients(id := "") -> bool:
	var target := id if id != "" else recipe()
	return target != "" and ProcessingRecipes.has_ingredients(target, input)

## A recipe is only worth burning fuel for when every product still fits.
## Products are simulated together: a meal and its returned container cannot
## both count the same empty output stack.
func output_has_room(id := recipe()) -> bool:
	if id == "":
		return false
	return _output_fits(ProcessingRecipes.outputs(id))

func _output_fits(gains: Dictionary) -> bool:
	if gains.is_empty():
		return false
	var slots: Array[Dictionary] = []
	var free: Array[int] = []
	for index in range(output.capacity):
		var stack := output.slot_at(index)
		slots.append(stack)
		free.append(-1 if stack.is_empty() else int(Items.DEFINITIONS[stack.item].stack) - int(stack.count))
	for item: String in gains:
		var remaining := int(gains[item])
		# Existing same-item stacks fill first, mirroring Inventory._fill_range.
		for index in range(slots.size()):
			if remaining <= 0:
				break
			if free[index] >= 0 and String(slots[index].get("item", "")) == item:
				var moved := mini(remaining, free[index])
				free[index] -= moved
				remaining -= moved
		for index in range(slots.size()):
			if remaining <= 0:
				break
			if free[index] == -1:
				var limit := int(Items.DEFINITIONS[item].stack)
				var filled := mini(remaining, limit)
				free[index] = limit - filled
				slots[index] = {"item": item, "count": filled}
				remaining -= filled
		if remaining > 0:
			return false
	return true

func fuel_present() -> bool:
	for stack: Dictionary in fuel.stacks():
		if Fuel.is_fuel(String(stack.item)):
			return true
	return false

func has_heat() -> bool:
	if uses_shared_heat():
		return heat_source != null and heat_source.is_burning()
	return burn_remaining > EPSILON or fuel_present()

func heat_remaining() -> float:
	if uses_shared_heat():
		return heat_source.burn_remaining if heat_source != null else 0.0
	return burn_remaining

func heat_capacity() -> float:
	if uses_shared_heat():
		return heat_source.fuel_capacity if heat_source != null else 0.0
	return Fuel.longest_burn()

func is_active() -> bool:
	if progress <= EPSILON:
		return false
	if uses_shared_heat():
		return heat_source != null and heat_source.is_burning()
	return burn_remaining > EPSILON

## Full state for the interface and for tests. `reason` is player-facing and
## always explains why processing cannot proceed.
func status() -> Dictionary:
	var id := recipe()
	var state := STATE_IDLE
	var reason := "Add ingredients to cook." if uses_shared_heat() else "Add ingredients and fuel."
	var missing := {}
	var output_full := false
	if id != "":
		missing = missing_ingredients(id)
		output_full = not output_has_room(id)
		if not missing.is_empty():
			if output.count(id) > 0:
				state = STATE_COMPLETE
				reason = "%s is ready to take. %s" % [ProcessingRecipes.label(id), _missing_reason(missing)]
			else:
				state = STATE_MISSING
				reason = _missing_reason(missing)
		elif output_full:
			state = STATE_BLOCKED
			reason = "Output is full."
		elif uses_shared_heat() and not has_heat():
			state = STATE_EXTINGUISHED
			reason = "Light the campfire to continue."
		elif progress > EPSILON and has_heat():
			state = STATE_PROCESSING
			reason = ""
		elif has_heat():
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
		"fuel_remaining": heat_remaining(),
		"fuel_capacity": heat_capacity(),
		"active": is_active(),
		"station": station_type,
		"selected_recipe": selected_recipe,
		"missing": missing,
		"output_full": output_full,
		"ingredients": ProcessingRecipes.inputs(id),
		"products": ProcessingRecipes.outputs(id),
		"heat": has_heat(),
		"shared_heat": uses_shared_heat(),
	}

func _stored_heat() -> float:
	return heat_source.stored_fuel if heat_source != null else 0.0

func _missing_reason(missing: Dictionary) -> String:
	var parts: PackedStringArray = []
	for item: String in missing:
		var phrase := Items.label(item)
		if item == "wooden_bowl":
			phrase = "wooden bowl"
		elif item == "bucket_water":
			phrase = "water bucket"
		parts.append("%d × %s" % [int(missing[item]), phrase])
	return "Missing " + ", ".join(parts) + "."

## Advances processing by real seconds. Returns true when the visual activity
## (lit or dark) changed, so the registry only touches that one model.
func advance(seconds: float) -> bool:
	if seconds <= 0.0 or not is_finite(seconds):
		return false
	var was_active := is_active()
	var remaining := seconds
	## Shared heat covers only the fire's current burn time; the fire simulation
	## consumes those same seconds later in the frame.
	var shared_budget := -1.0
	# A station can finish several stacked cycles in one long step. Bound the
	# loop so a huge delta (a debug calendar jump, for example) cannot freeze.
	var guard := 0
	while remaining > EPSILON and guard < 64:
		guard += 1
		var id := recipe()
		if id == "" or not ProcessingRecipes.has_ingredients(id, input) or not output_has_room(id):
			break
		var duration := ProcessingRecipes.seconds(id)
		if progress >= duration - EPSILON:
			if not _finish_cycle(id):
				break
			continue
		if uses_shared_heat():
			if heat_source == null or not heat_source.is_burning() \
				or (not heat_source.permanent and heat_source.burn_remaining <= EPSILON):
				break
			if shared_budget < 0.0:
				shared_budget = INF if heat_source.permanent else heat_source.burn_remaining
			var step := minf(remaining, duration - progress)
			if not heat_source.permanent:
				step = minf(step, shared_budget)
			if step <= EPSILON:
				break
			if locked_recipe == "":
				locked_recipe = id
			progress += step
			if not heat_source.permanent:
				shared_budget -= step
			remaining -= step
			if progress >= duration - EPSILON and not _finish_cycle(id):
				break
			continue
		if burn_remaining <= EPSILON:
			if not _light_fuel():
				break
		var step := minf(remaining, duration - progress)
		step = minf(step, burn_remaining)
		if step <= EPSILON:
			break
		if locked_recipe == "":
			locked_recipe = id
		progress += step
		burn_remaining = maxf(0.0, burn_remaining - step)
		remaining -= step
		if progress >= duration - EPSILON and not _finish_cycle(id):
			break
	return was_active != is_active()

## Consumes one unit of the first valid fuel stack. Only called while a recipe
## has ingredients and output room, so fuel is never spent on a stalled station.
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

## Commits every product and only then removes every ingredient. Output is
## checked first so a full slot can never eat ingredients; a failed removal
## restores the input snapshot and rolls the products back.
func _finish_cycle(id: String) -> bool:
	var costs := ProcessingRecipes.inputs(id)
	var gains := ProcessingRecipes.outputs(id)
	if costs.is_empty() or gains.is_empty():
		return false
	for item: String in costs:
		if input.count(item) < int(costs[item]):
			return false
	if not _output_fits(gains):
		return false
	var input_before := input.snapshot()
	var remove_error := input.exchange(costs, {})
	if remove_error != "":
		return false
	var add_error := output.exchange({}, gains)
	if add_error != "":
		input.restore_snapshot(input_before)
		return false
	progress = 0.0
	completed += 1
	return true

# ---------------------------------------------------------------------------
# Transfers (the interface and NPCs share these validated paths)
# ---------------------------------------------------------------------------

func _station_label() -> String:
	return "The campfire" if uses_shared_heat() else "The furnace"

## Why [param item] cannot be placed into [param slot_name]; "" means it can.
func can_accept(slot_name: String, item: String) -> String:
	if station_type == ProcessingRecipes.STATION_CAMPFIRE and slot_name == SLOT_FUEL:
		return "Campfires do not use fuel."
	match slot_name:
		SLOT_INPUT:
			if not ProcessingRecipes.accepts_input(station_type, item):
				return "%s does not use %s." % [_station_label(), Items.label(item)]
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

## The slot a deposit of [param item] would use, or "" when refused.
func deposit_target(item: String) -> String:
	if ProcessingRecipes.accepts_input(station_type, item):
		return SLOT_INPUT
	if not uses_shared_heat() and Fuel.is_fuel(item):
		return SLOT_FUEL
	return ""

## Moves items from the player bag into ingredients or fuel. Returns an error.
func deposit(bag: Inventory, player_slot: int, quantity: Variant, destination := "", target_stack := -1) -> String:
	if bag == null:
		return "No inventory."
	var stack := bag.slot_at(player_slot)
	var item := String(stack.get("item", ""))
	if item == "":
		return "That slot is empty."
	if not Items.whole(quantity, 1, 32768):
		return "Choose a positive quantity."
	var target := destination if destination != "" else deposit_target(item)
	if target == "":
		return "%s does not accept that item." % _station_label()
	var error := can_accept(target, item)
	if error != "":
		return error
	var amount := mini(int(quantity), int(stack.count))
	amount = mini(amount, slot(target).space_for(item))
	if amount <= 0:
		return "Station full."
	if target_stack >= 0:
		return bag.transfer_slot_to(slot(target), player_slot, target_stack, amount)
	return bag.transfer(slot(target), item, amount)

## Moves items from a station slot back to the player. The output slot yields
## completed goods; ingredients and fuel can be taken back before they are used.
## [param stack_index] selects an absolute inventory slot and defaults to the
## first. Absolute indices stay stable while other stacks are emptied.
func withdraw(bag: Inventory, slot_name: String, quantity: Variant, stack_index := 0, bag_slot := -1) -> String:
	if bag == null:
		return "No inventory."
	var inventory := slot(slot_name)
	if inventory == null:
		return "Unknown station slot."
	if not Items.whole(quantity, 1, 32768):
		return "Choose a positive quantity."
	if stack_index < 0 or stack_index >= inventory.capacity:
		return "That slot is empty."
	var stack := inventory.slot_at(stack_index)
	if stack.is_empty():
		return "That slot is empty."
	var item := String(stack.item)
	var amount := mini(int(quantity), int(stack.count))
	if bag_slot >= 0:
		return inventory.transfer_slot_to(bag, stack_index, bag_slot, amount)
	if bag.space_for(item) < amount:
		return "Inventory is full."
	return inventory.transfer_from_slot(bag, item, amount, stack_index)

## Foundational NPC/automation behaviour. With [param recipe_id] empty it keeps
## the Round 2 charcoal service: top up logs, add fuel and collect products.
## With a recipe it first selects it, deposits every available ingredient, adds
## furnace fuel when needed and collects all products and returned containers.
## Returns {"ok", "actions", "message", "missing", "recipe"}.
func auto_service(bag: Inventory, recipe_id := "") -> Dictionary:
	var actions: Array[Dictionary] = []
	if bag == null:
		return _service_result(false, actions, "No inventory.", {}, "")
	if recipe_id != "":
		var select_error := select_recipe(recipe_id)
		if select_error != "":
			return _service_result(false, actions, select_error, {}, "")
		for item: String in ProcessingRecipes.inputs(recipe_id):
			var required := int(ProcessingRecipes.inputs(recipe_id)[item])
			var needed := required - input.count(item)
			var amount := mini(needed, bag.count(item))
			amount = mini(amount, input.space_for(item))
			if amount > 0 and bag.transfer(input, item, amount) == "":
				actions.append({"kind": "deposit", "slot": SLOT_INPUT, "item": item, "quantity": amount})
		if not uses_shared_heat() and burn_remaining <= EPSILON and not fuel_present():
			var fuel_id := _preferred_fuel(bag)
			if fuel_id != "" and fuel.space_for(fuel_id) > 0:
				if bag.transfer(fuel, fuel_id, 1) == "":
					actions.append({"kind": "deposit", "slot": SLOT_FUEL, "item": fuel_id, "quantity": 1})
	else:
		# Load first, collect last: charcoal taken out of the output slot must not
		# be selected again as fuel during the same service.
		if input.space_for("log") > 0 and bag.count("log") > 0:
			var amount := mini(input.space_for("log"), bag.count("log"))
			if amount > 0 and bag.transfer(input, "log", amount) == "":
				actions.append({"kind": "deposit", "slot": SLOT_INPUT, "item": "log", "quantity": amount})
		var fuel_id := _preferred_fuel(bag)
		if fuel_id != "" and fuel.space_for(fuel_id) > 0:
			if bag.transfer(fuel, fuel_id, 1) == "":
				actions.append({"kind": "deposit", "slot": SLOT_FUEL, "item": fuel_id, "quantity": 1})
	var collected := _collect_outputs(bag)
	actions.append_array(collected)
	var missing := missing_ingredients(recipe_id) if recipe_id != "" else {}
	var active_recipe := recipe_id if recipe_id != "" else recipe()
	if actions.is_empty():
		var message := "Nothing to do at this station."
		if not missing.is_empty():
			message = _missing_reason(missing)
		elif uses_shared_heat() and active_recipe != "" and not has_heat():
			message = "The campfire is not burning."
		return _service_result(false, actions, message, missing, active_recipe)
	var message := _service_message(actions)
	if not missing.is_empty():
		message += " " + _missing_reason(missing)
	elif uses_shared_heat() and active_recipe != "" and not has_heat():
		message += " The campfire is not burning."
	return _service_result(true, actions, message, missing, active_recipe)

func _service_result(ok: bool, actions: Array[Dictionary], message: String, missing: Dictionary, recipe_id: String) -> Dictionary:
	return {
		"ok": ok,
		"actions": actions,
		"message": message,
		"missing": missing,
		"recipe": recipe_id,
		"heat": has_heat(),
		"state": String(status().state),
	}

func _collect_outputs(bag: Inventory) -> Array[Dictionary]:
	var actions: Array[Dictionary] = []
	var seen := {}
	for stack: Dictionary in output.stacks():
		var item := String(stack.item)
		if seen.has(item):
			continue
		seen[item] = true
		var amount := mini(output.count(item), bag.space_for(item))
		if amount <= 0:
			continue
		if output.transfer(bag, item, amount) == "":
			actions.append({"kind": "collect", "item": item, "quantity": amount})
	return actions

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

## Everything stored in the station, used when dismantling it.
func recover_stacks() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for slot_name: String in slot_names():
		var inventory := slot(slot_name)
		for stack: Dictionary in inventory.stacks():
			result.append({"item": String(stack.item), "count": int(stack.count)})
	return result

func is_empty() -> bool:
	for slot_name: String in slot_names():
		if not slot(slot_name).stacks().is_empty():
			return false
	return selected_recipe == "" and locked_recipe == "" and progress <= EPSILON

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
		"selected_recipe": selected_recipe,
		"locked_recipe": locked_recipe,
		"progress": progress,
		"burn_remaining": burn_remaining,
		"completed": completed,
	}

static func validate_saved(raw: Variant) -> String:
	if not raw is Dictionary:
		return "Invalid processing station."
	if not raw.get("id") is String or String(raw.id).strip_edges() == "":
		return "Processing station has no identity."
	var station_type := String(raw.get("type", ""))
	if not _known_station_type(station_type):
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
		var capacity := INPUT_CAPACITY if key == SLOT_INPUT else (FUEL_CAPACITY if key == SLOT_FUEL else OUTPUT_CAPACITY)
		var error := _validate_slot(raw.get(key), capacity)
		if error != "":
			return error
	var longest := maxf(ProcessingRecipes.seconds_for(station_type), 1.0)
	if not _finite_in_range(raw.get("progress"), 0.0, longest + EPSILON):
		return "Invalid processing progress."
	var selected: Variant = raw.get("selected_recipe", "")
	if not selected is String or (String(selected) != "" and (not ProcessingRecipes.has_recipe(String(selected)) or not ProcessingRecipes.supports_station(String(selected), station_type))):
		return "Invalid processing recipe."
	var locked: Variant = raw.get("locked_recipe", "")
	if not locked is String or (String(locked) != "" and (not ProcessingRecipes.has_recipe(String(locked)) or not ProcessingRecipes.supports_station(String(locked), station_type))):
		return "Invalid processing recipe."
	var selected_id := String(selected)
	var locked_id := String(locked)
	if raw.has("locked_recipe"):
		if locked_id != "" and selected_id != "" and locked_id != selected_id:
			return "Processing progress does not match the selected recipe."
		if locked_id == "" and float(raw.get("progress", 0.0)) > EPSILON:
			return "Processing progress has no recipe lock."
	var input_data: Dictionary = raw.input
	for stack: Variant in input_data.stacks:
		if not ProcessingRecipes.accepts_input(station_type, String(stack.item)):
			return "Invalid ingredient in a processing station."
	var fuel_data: Dictionary = raw.fuel
	for stack: Variant in fuel_data.stacks:
		if station_type == ProcessingRecipes.STATION_CAMPFIRE or not Fuel.is_fuel(String(stack.item)):
			return "Invalid fuel in a processing station."
	var allowed_outputs := {}
	for recipe_id: String in ProcessingRecipes.recipes_for(station_type):
		for item: String in ProcessingRecipes.outputs(recipe_id):
			allowed_outputs[item] = true
	var output_data: Dictionary = raw.output
	for stack: Variant in output_data.stacks:
		if not allowed_outputs.has(String(stack.item)):
			return "Invalid output in a processing station."
	if not _finite_in_range(raw.get("burn_remaining"), 0.0, Fuel.longest_burn()):
		return "Invalid remaining fuel."
	if raw.has("completed") and not Items.whole(raw.completed, 0, 1000000000):
		return "Invalid completed count."
	return ""

static func _known_station_type(value: String) -> bool:
	return value in [ProcessingRecipes.STATION_FURNACE, ProcessingRecipes.STATION_CAMPFIRE]

static func _validate_slot(raw: Variant, capacity: int) -> String:
	if not raw is Dictionary:
		return "Invalid station slot."
	var entries: Variant = raw.get("stacks", [])
	if not entries is Array or entries.size() > capacity:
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
	input = Inventory.new(INPUT_CAPACITY)
	fuel = Inventory.new(FUEL_CAPACITY)
	output = Inventory.new(OUTPUT_CAPACITY)
	for key: String in ["input", "fuel", "output"]:
		var restored := Inventory.new(slot_capacity(key))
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
	selected_recipe = String(raw.get("selected_recipe", ""))
	locked_recipe = String(raw.get("locked_recipe", ""))
	progress = float(raw.get("progress", 0.0))
	burn_remaining = float(raw.get("burn_remaining", 0.0))
	completed = int(raw.get("completed", 0))
	return ""
