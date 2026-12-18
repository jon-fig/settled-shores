class_name Inventory
extends RefCounted
## Ordered stacks. Transactions plan against a copy before publishing any change.
## The cursor reserves units in a real slot, so closing or saving always has a
## valid location for every item, including when all slots are occupied.

signal changed

const CAPACITY := 16
const HOTBAR_SIZE := 8
const PLAYER_CAPACITY := CAPACITY + HOTBAR_SIZE

var capacity: int
var selected_slot := 0
var equipped: String:
	get:
		if capacity == PLAYER_CAPACITY:
			var id := active_item()
			return id if Items.is_equippable(id) else ""
		return _npc_tool

var _slots: Array[Dictionary] = []
var _npc_tool := ""
var _cursor_slot := -1
var _cursor_count := 0
var _cursor_metadata: Dictionary = {}

func _init(slots := CAPACITY) -> void:
	capacity = clampi(slots, 1, PLAYER_CAPACITY)
	for index in range(capacity):
		_slots.append({})

func count(id: String) -> int:
	var total := 0
	for stack: Dictionary in _slots:
		if stack.get("item") == id:
			total += int(stack.count)
	return total

func slot_at(index: int) -> Dictionary:
	return _slots[index].duplicate() if _valid_slot(index) else {}

func displayed_slot(index: int) -> Dictionary:
	var stack := slot_at(index)
	if index == _cursor_slot:
		stack.count -= _cursor_count
		if stack.count == 0:
			return {}
	return stack

func cursor_source_slot() -> int:
	return _cursor_slot

func cursor_stack() -> Dictionary:
	if _cursor_slot == -1:
		return {}
	var result := {"item": _slots[_cursor_slot].item, "count": _cursor_count}
	result.merge(_cursor_metadata, true)
	return result

func settle_cursor() -> void:
	if _cursor_slot == -1:
		return
	_clear_cursor()
	changed.emit()

func _clear_cursor() -> void:
	_cursor_slot = -1
	_cursor_count = 0
	_cursor_metadata.clear()

func _valid_slot(index: int) -> bool:
	return index >= 0 and index < capacity

func active_item() -> String:
	return String(_slots[selected_slot].get("item", ""))

func select_hotbar(index: int) -> void:
	if capacity != PLAYER_CAPACITY or index < 0 or index >= HOTBAR_SIZE or index == selected_slot:
		return
	selected_slot = index
	changed.emit()

func equip(id: String) -> String:
	if id != "" and (not Items.is_equippable(id) or count(id) == 0):
		return "Choose a tool in your inventory."
	if capacity != PLAYER_CAPACITY:
		if _npc_tool != id:
			_npc_tool = id
			changed.emit()
		return ""
	for index in range(HOTBAR_SIZE):
		var item := String(_slots[index].get("item", ""))
		if item == id or (id == "" and not Items.is_equippable(item)):
			select_hotbar(index)
			return ""
	return "Choose a tool slot on the hotbar." if id != "" else "Choose a non-tool slot for bare hands."

func click_slot(index: int, one := false) -> String:
	if not _valid_slot(index):
		return "Invalid inventory slot."
	if _cursor_slot == -1:
		if _slots[index].is_empty():
			return ""
		_cursor_slot = index
		var amount := int(_slots[index].count)
		_cursor_count = ceili(amount / 2.0) if one else amount
		_cursor_metadata = _metadata_from(_slots[index])
	elif index == _cursor_slot:
		_cursor_count -= 1 if one else _cursor_count
	elif _slots[index].is_empty() or _slots[index].item == _slots[_cursor_slot].item:
		var id := String(_slots[_cursor_slot].item)
		var held := cursor_stack()
		var moved := _fill_stack(_slots, index, held, 1 if one else _cursor_count)
		_debit(_slots, _cursor_slot, moved)
		_cursor_count -= moved
	elif not one:
		var displaced := _slots[index]
		var landing := _cursor_slot
		if int(_slots[landing].count) != _cursor_count:
			landing = _slots.find({})
			if landing == -1:
				return "Make room before swapping a split stack."
		var held := cursor_stack()
		_debit(_slots, _cursor_slot, _cursor_count)
		if held.get("item") == "lit_torch":
			held.item = "used_torch"
		_slots[index] = held
		_slots[landing] = displaced
		_cursor_slot = landing
		_cursor_count = int(displaced.count)
		_cursor_metadata = _metadata_from(displaced)
	if _cursor_count == 0:
		_clear_cursor()
	changed.emit()
	return ""

func quick_transfer(index: int) -> String:
	if capacity != PLAYER_CAPACITY or not _valid_slot(index) or _cursor_slot != -1:
		return "Put down the held stack first." if _cursor_slot != -1 else "Invalid transfer."
	if _slots[index].is_empty():
		return ""
	var stack := _slots[index]
	var targets := range(HOTBAR_SIZE, capacity) if index < HOTBAR_SIZE else range(HOTBAR_SIZE)
	if _is_torch_instance(String(stack.item)):
		for target: int in targets:
			if _slots[target].is_empty():
				_slots[target] = stack.duplicate(true)
				if _slots[target].item == "lit_torch":
					_slots[target].item = "used_torch"
				_slots[index] = {}
				changed.emit()
				return ""
		return "The destination has no room."
	var moved := int(stack.count) - _fill_range(_slots, targets, stack.item, stack.count)
	if moved == 0:
		return "The destination has no room."
	_debit(_slots, index, moved)
	changed.emit()
	return ""

func _fill_range(slots: Array[Dictionary], indices: Array, id: String, amount: int) -> int:
	for empty: bool in [false, true]:
		for index: int in indices:
			if slots[index].is_empty() == empty:
				amount -= _fill(slots, index, id, amount)
				if amount == 0:
					return 0
	return amount

func _fill(slots: Array[Dictionary], index: int, id: String, amount: int) -> int:
	var stack := slots[index]
	if not stack.is_empty() and stack.item != id:
		return 0
	var count_in_slot := int(stack.get("count", 0))
	var moved := mini(amount, int(Items.DEFINITIONS[id].stack) - count_in_slot)
	if moved > 0:
		slots[index] = {"item": id, "count": count_in_slot + moved}
	return moved

func _fill_stack(slots: Array[Dictionary], index: int, stack: Dictionary, amount: int) -> int:
	var id := String(stack.get("item", ""))
	if id == "" or not Items.DEFINITIONS.has(id):
		return 0
	if not slots[index].is_empty():
		if _is_torch_instance(id) or _metadata_from(stack) != _metadata_from(slots[index]):
			return 0
		return _fill(slots, index, id, amount)
	var moved := mini(amount, int(Items.DEFINITIONS[id].stack))
	if moved <= 0:
		return 0
	var placed := stack.duplicate(true)
	if placed.get("item") == "lit_torch":
		placed.item = "used_torch"
	placed.count = moved
	slots[index] = placed
	return moved

func _metadata_from(stack: Dictionary) -> Dictionary:
	var result := stack.duplicate(true)
	result.erase("item")
	result.erase("count")
	return result

static func _is_torch_instance(id: String) -> bool:
	return id in ["lit_torch", "used_torch"]

func _debit(slots: Array[Dictionary], index: int, amount: int) -> void:
	var left := int(slots[index].count) - amount
	if left == 0:
		slots[index] = {}
	else:
		slots[index].count = left

func _plan(cost: Dictionary, gain: Dictionary, debit_slot := -1) -> Dictionary:
	for change: Dictionary in [cost, gain]:
		for id: Variant in change:
			if not Items.DEFINITIONS.has(id) or not Items.whole(change[id], 1, 32768):
				return {"error": "Invalid item or quantity."}
	if debit_slot != -1 and not _valid_slot(debit_slot):
		return {"error": "Invalid inventory slot."}
	var next: Array[Dictionary] = _slots.duplicate(true)
	var debit_indices := [debit_slot] if debit_slot != -1 else range(capacity - 1, -1, -1)
	for id: String in cost:
		var left := int(cost[id])
		for index: int in debit_indices:
			if next[index].get("item") == id:
				var used := mini(left, int(next[index].count))
				_debit(next, index, used)
				left -= used
				if left == 0:
					break
		if left != 0:
			return {"error": "Need %d × %s." % [cost[id], Items.label(id)]}
	for id: String in gain:
		var remaining := int(gain[id])
		# A bucket changes state in the hand even if earlier hotbar slots are empty.
		if debit_slot >= 0 and id in ["bucket_empty", "bucket_water"] and Items.DEFINITIONS.get(_slots[debit_slot].get("item", ""), {}).get("category") == "bucket":
			remaining -= _fill(next, debit_slot, id, remaining)
		if remaining > 0 and _fill_range(next, range(capacity), id, remaining) != 0:
			return {"error": "Inventory is full."}
	return {"error": "", "slots": next}

func exchange(cost: Dictionary, gain: Dictionary, debit_slot := -1) -> String:
	var plan := _plan(cost, gain, debit_slot)
	if plan.error == "":
		_apply(plan.slots)
		changed.emit()
	return plan.error

## The world edit must return false without modifying the world on failure.
func exchange_with_edit(cost: Dictionary, gain: Dictionary, edit: Callable, debit_slot := -1) -> String:
	var plan := _plan(cost, gain, debit_slot)
	if plan.error != "":
		return plan.error
	var previous := _slots
	var held_slot := _cursor_slot
	var held_count := _cursor_count
	_slots = plan.slots
	_clear_cursor()
	if not bool(edit.call()):
		_slots = previous
		_cursor_slot = held_slot
		_cursor_count = held_count
		return "The block edit failed."
	_apply(_slots)
	changed.emit()
	return ""

## Debit the explicit stack only after a world drop can be created. Preserve
## instance metadata and leave both cursor and inventory intact on rejection.
func drop_slot_with_edit(index: int, amount: int, edit: Callable) -> String:
	if _cursor_slot != -1 and (index != _cursor_slot or amount > _cursor_count):
		return "Choose a count from the held stack."
	var stack := slot_at(index)
	if stack.is_empty() or amount < 1 or amount > int(stack.count):
		return "Choose an available item count."
	var next := _slots.duplicate(true)
	_debit(next, index, amount)
	if not bool(edit.call(stack)):
		return "There is no safe space to drop that item."
	_apply(next)
	changed.emit()
	return ""

func space_for(id: String) -> int:
	var available := 0
	for slot: Dictionary in _slots:
		if slot.is_empty() or slot.item == id:
			available += int(Items.DEFINITIONS[id].stack) - int(slot.get("count", 0))
	return available

func can_exchange(cost: Dictionary, gain: Dictionary) -> String:
	return String(_plan(cost, gain).error)

func add(id: String, quantity: Variant = 1) -> String:
	return exchange({}, {id: quantity})

func remove(id: String, quantity: Variant = 1) -> String:
	return exchange({id: quantity}, {})

func transfer(other: Inventory, id: String, quantity: Variant) -> String:
	if other == null or other == self:
		return "Choose another inventory."
	if _is_torch_instance(id):
		if not Items.whole(quantity, 1, 1):
			return "Choose one torch."
		for source_index in range(capacity):
			if _slots[source_index].get("item") != id:
				continue
			for target_index in range(other.capacity):
				if other._slots[target_index].is_empty():
					other._slots[target_index] = _slots[source_index].duplicate(true)
					if other._slots[target_index].item == "lit_torch":
						other._slots[target_index].item = "used_torch"
					_slots[source_index] = {}
					changed.emit()
					other.changed.emit()
					return ""
		return "The destination has no room."
	var debit := _plan({id: quantity}, {})
	if debit.error != "":
		return debit.error
	var credit := other._plan({}, {id: quantity})
	if credit.error != "":
		return credit.error
	_apply(debit.slots)
	other._apply(credit.slots)
	changed.emit()
	other.changed.emit()
	return ""

## Atomically trades the same quantity of two ordinary stacked items between
## inventories. Gifts use transfer(); active torch instances keep their
## specialized one-way transfer semantics.
func trade(other: Inventory, offered_id: String, requested_id: String, quantity: Variant) -> String:
	if other == null or other == self:
		return "Choose another inventory."
	if not Items.whole(quantity, 1, 32768) or offered_id == requested_id:
		return "Choose different items and a positive quantity."
	if _is_torch_instance(offered_id) or _is_torch_instance(requested_id):
		return "Torch instances can be given as gifts, but cannot be bartered."
	var amount := int(quantity)
	var own_plan := _plan({offered_id: amount}, {requested_id: amount})
	if own_plan.error != "":
		return own_plan.error
	var other_plan := other._plan({requested_id: amount}, {offered_id: amount})
	if other_plan.error != "":
		return other_plan.error
	_apply(own_plan.slots)
	other._apply(other_plan.slots)
	changed.emit()
	other.changed.emit()
	return ""

## Moves items out of one explicit slot instead of the last matching stack. The
## processing interface selects a visible stack, so the transfer must debit the
## stack the player actually clicked.
func transfer_from_slot(other: Inventory, id: String, quantity: Variant, source_index: int) -> String:
	if other == null or other == self:
		return "Choose another inventory."
	if not _valid_slot(source_index) or _slots[source_index].get("item") != id:
		return "That slot is empty."
	if not Items.whole(quantity, 1, 32768):
		return "Choose a positive quantity."
	var amount := mini(int(quantity), int(_slots[source_index].count))
	var credit := other._plan({}, {id: amount})
	if credit.error != "":
		return credit.error
	var next: Array[Dictionary] = _slots.duplicate(true)
	_debit(next, source_index, amount)
	_apply(next)
	other._apply(credit.slots)
	changed.emit()
	other.changed.emit()
	return ""

## Moves up to [param quantity] items between explicit slots in one atomic
## inventory transaction. Used by processing drag-and-drop so dropping onto a
## player slot respects that slot instead of silently choosing another one.
func transfer_slot_to(other: Inventory, source_index: int, target_index: int, quantity: Variant) -> String:
	if other == null or other == self:
		return "Choose another inventory."
	if not _valid_slot(source_index) or not other._valid_slot(target_index):
		return "That slot is no longer available."
	if not Items.whole(quantity, 1, 32768):
		return "Choose a positive quantity."
	var source: Dictionary = _slots[source_index]
	if source.is_empty():
		return "That slot is empty."
	var id := String(source.get("item", ""))
	var amount := mini(int(quantity), int(source.get("count", 0)))
	var destination: Dictionary = other._slots[target_index]
	if not destination.is_empty() and String(destination.get("item", "")) != id:
		return "That inventory slot holds another item."
	var stack_limit := int(Items.DEFINITIONS.get(id, {}).get("stack", 1))
	var room := stack_limit - int(destination.get("count", 0))
	if amount > room:
		amount = room
	if amount <= 0:
		return "That inventory slot is full."
	# Stateful torch instances are not valid processing products, but preserving
	# their metadata here keeps this inventory primitive safe for general use.
	if _is_torch_instance(id):
		if amount != 1 or not destination.is_empty():
			return "A torch must be moved into an empty slot by itself."
		other._slots[target_index] = source.duplicate(true)
		_slots[source_index] = {}
	else:
		var next_source: Array[Dictionary] = _slots.duplicate(true)
		var next_target: Array[Dictionary] = other._slots.duplicate(true)
		_debit(next_source, source_index, amount)
		if destination.is_empty():
			next_target[target_index] = {"item": id, "count": amount}
		else:
			next_target[target_index]["count"] = int(destination.count) + amount
		_apply(next_source)
		other._apply(next_target)
		changed.emit()
		other.changed.emit()
		return ""
	changed.emit()
	other.changed.emit()
	return ""

## Replaces one fresh or extinguished torch with an individual burning instance.
## Unlit fresh torches remain stackable; stateful torches never merge.
func ignite_torch(slot_index: int) -> String:
	if not _valid_slot(slot_index):
		return "Invalid inventory slot."
	var source := _slots[slot_index]
	var id := String(source.get("item", ""))
	if id not in ["torch", "used_torch"]:
		return "Choose an unlit torch."
	var remaining := FireBalance.TORCH_BURN_SECONDS if id == "torch" else float(source.get("burn_remaining", 0.0))
	if remaining <= FireState.EPSILON or remaining > FireBalance.TORCH_BURN_SECONDS:
		return "That torch has no usable fuel."
	var destination := slot_index if int(source.count) == 1 else -1
	if destination == -1:
		for index in range(capacity):
			if _slots[index].is_empty():
				destination = index
				break
	if destination == -1:
		return "Make room to carry the lit torch."
	var next: Array[Dictionary] = _slots.duplicate(true)
	_debit(next, slot_index, 1)
	next[destination] = {"item": "lit_torch", "count": 1, "burn_remaining": remaining}
	_apply(next)
	changed.emit()
	return ""

func extinguish_torch(slot_index: int) -> bool:
	if not _valid_slot(slot_index) or _slots[slot_index].get("item") != "lit_torch":
		return false
	var remaining := float(_slots[slot_index].get("burn_remaining", 0.0))
	if remaining <= FireState.EPSILON:
		_slots[slot_index] = {"item": "spent_torch", "count": 1}
	else:
		_slots[slot_index] = {"item": "used_torch", "count": 1, "burn_remaining": remaining}
	changed.emit()
	return true

func advance_selected_torch(seconds: float) -> bool:
	if capacity != PLAYER_CAPACITY or not _valid_slot(selected_slot) or seconds <= 0.0:
		return false
	var stack := _slots[selected_slot]
	if stack.get("item") != "lit_torch":
		return false
	var remaining := maxf(0.0, float(stack.get("burn_remaining", 0.0)) - seconds)
	if remaining <= FireState.EPSILON:
		_slots[selected_slot] = {"item": "spent_torch", "count": 1}
	else:
		stack.burn_remaining = remaining
		_slots[selected_slot] = stack
	changed.emit()
	return true

func consume_torch_with_edit(slot_index: int, edit: Callable) -> String:
	if _cursor_slot != -1:
		return "Put down the held stack first."
	if not _valid_slot(slot_index) or _slots[slot_index].get("item") not in ["torch", "lit_torch", "used_torch"]:
		return "Choose an unspent torch."
	var previous := _slots
	var next: Array[Dictionary] = _slots.duplicate(true)
	_debit(next, slot_index, 1)
	_slots = next
	if not bool(edit.call()):
		_slots = previous
		return "Torch placement failed."
	changed.emit()
	return ""

func add_torch_instance(item: String, remaining: float, edit: Callable) -> String:
	if item not in ["lit_torch", "used_torch"] or not is_finite(remaining) or remaining <= FireState.EPSILON or remaining > FireBalance.TORCH_BURN_SECONDS:
		return "Invalid torch state."
	if _cursor_slot != -1:
		return "Put down the held stack first."
	var target := -1
	for index in range(capacity):
		if _slots[index].is_empty():
			target = index
			break
	if target == -1:
		return "Inventory is full."
	var previous := _slots
	_slots = _slots.duplicate(true)
	_slots[target] = {"item": item, "count": 1, "burn_remaining": remaining}
	if not bool(edit.call()):
		_slots = previous
		return "Torch pickup failed."
	changed.emit()
	return ""

func _apply(contents: Array[Dictionary]) -> void:
	_slots = contents
	_clear_cursor()
	if count(_npc_tool) == 0:
		_npc_tool = ""

func best_tool(kind: String) -> String:
	var best := ""
	var speed := 0.0
	for id: String in Items.DEFINITIONS:
		var item: Dictionary = Items.DEFINITIONS[id]
		if item.get("kind", "") == kind and float(item.get("speed", 0.0)) > speed and count(id) > 0:
			best = id
			speed = item.speed
	return best

func stacks() -> Array:
	var result := []
	for stack: Dictionary in _slots:
		if not stack.is_empty():
			result.append(stack.duplicate())
	return result

## Opaque copy used to roll a multi-inventory transaction back. Only the owner
## of the matching inventory may publish it again through [method restore_snapshot].
func snapshot() -> Array[Dictionary]:
	return _slots.duplicate(true)

func restore_snapshot(contents: Array[Dictionary]) -> void:
	if contents.size() != capacity:
		return
	_slots = contents.duplicate(true)
	_clear_cursor()
	changed.emit()

func save_data() -> Dictionary:
	if capacity == PLAYER_CAPACITY:
		return {"slots": _slots.duplicate(true), "selected": selected_slot}
	return {"stacks": stacks(), "equipped": equipped}

func restore(raw: Variant, legacy_hotbar: Array = []) -> String:
	if not raw is Dictionary:
		return "Invalid inventory slots."
	var ordered: bool = raw.has("slots")
	var entries: Variant = raw.get("slots" if ordered else "stacks")
	if not entries is Array or entries.size() > capacity:
		return "Invalid inventory slots."
	if ordered and (capacity != PLAYER_CAPACITY or entries.size() != capacity or not Items.whole(raw.get("selected"), 0, HOTBAR_SIZE - 1)):
		return "Invalid player inventory layout."
	var restored: Array[Dictionary] = []
	for stack: Variant in entries:
		if not stack is Dictionary:
			return "Invalid inventory stack."
		if ordered and stack.is_empty():
			restored.append({})
			continue
		if not Items.DEFINITIONS.has(stack.get("item")):
			return "Unknown inventory item."
		var id: String = stack.item
		if not Items.whole(stack.get("count"), 1, Items.DEFINITIONS[id].stack):
			return "Invalid stack quantity."
		var restored_stack := {"item": id, "count": int(stack.count)}
		if _is_torch_instance(id):
			if int(stack.count) != 1 or not (stack.get("burn_remaining") is float or stack.get("burn_remaining") is int):
				return "Invalid torch fuel state."
			var remaining := float(stack.burn_remaining)
			if not is_finite(remaining) or remaining <= FireState.EPSILON or remaining > FireBalance.TORCH_BURN_SECONDS:
				return "Invalid torch fuel state."
			restored_stack.burn_remaining = remaining
		elif stack.has("burn_remaining"):
			return "Unexpected fuel data on an inventory item."
		restored.append(restored_stack)
	var tool: Variant = raw.get("equipped", "")
	if not tool is String or (tool != "" and (not Items.is_equippable(tool) or _find_item(restored, tool) == -1)):
		return "Invalid equipped tool."
	if not ordered and capacity == PLAYER_CAPACITY:
		_migrate_player(restored, legacy_hotbar, tool)
		return ""
	while restored.size() < capacity:
		restored.append({})
	selected_slot = int(raw.get("selected", 0)) if ordered else 0
	_npc_tool = tool if capacity != PLAYER_CAPACITY else ""
	_apply(restored)
	return ""

func _find_item(slots: Array[Dictionary], id: String) -> int:
	for index in range(slots.size()):
		if slots[index].get("item") == id:
			return index
	return -1

func _migrate_player(stacks_to_place: Array[Dictionary], assignments: Array, tool: String) -> void:
	var layout: Array[Dictionary] = []
	for index in range(capacity):
		layout.append({})
	for index in range(mini(assignments.size(), HOTBAR_SIZE)):
		var match_index := _find_item(stacks_to_place, String(assignments[index]))
		if match_index != -1:
			layout[index] = stacks_to_place.pop_at(match_index)
	for stack: Dictionary in stacks_to_place:
		layout[layout.find({})] = stack
	selected_slot = 0
	if tool != "":
		var tool_slot := _find_item(layout, tool)
		if tool_slot >= HOTBAR_SIZE:
			var displaced := layout[HOTBAR_SIZE - 1]
			layout[HOTBAR_SIZE - 1] = layout[tool_slot]
			layout[tool_slot] = displaced
			tool_slot = HOTBAR_SIZE - 1
		selected_slot = tool_slot
	elif Items.is_equippable(String(layout[0].get("item", ""))):
		for index in range(HOTBAR_SIZE):
			if not Items.is_equippable(String(layout[index].get("item", ""))):
				selected_slot = index
				break
		if Items.is_equippable(String(layout[selected_slot].get("item", ""))):
			var empty := layout.find({})
			if empty >= HOTBAR_SIZE:
				layout[empty] = layout[0]
				layout[0] = {}
	_apply(layout)
