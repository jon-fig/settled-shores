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

func cursor_stack() -> Dictionary:
	if _cursor_slot == -1:
		return {}
	return {"item": _slots[_cursor_slot].item, "count": _cursor_count}

func settle_cursor() -> void:
	if _cursor_slot == -1:
		return
	_clear_cursor()
	changed.emit()

func _clear_cursor() -> void:
	_cursor_slot = -1
	_cursor_count = 0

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
	elif index == _cursor_slot:
		_cursor_count -= 1 if one else _cursor_count
	elif _slots[index].is_empty() or _slots[index].item == _slots[_cursor_slot].item:
		var id := String(_slots[_cursor_slot].item)
		var moved := _fill(_slots, index, id, 1 if one else _cursor_count)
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
		_slots[index] = held
		_slots[landing] = displaced
		_cursor_slot = landing
		_cursor_count = int(displaced.count)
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
		restored.append({"item": id, "count": int(stack.count)})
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
