class_name Inventory
extends RefCounted
## Identical items pack into the fewest slots. A transaction builds its final
## contents first, including any slots freed by the ingredients.

signal changed

const CAPACITY := 16
var capacity: int
var equipped := ""
var _counts: Dictionary = {}

func _init(slots := CAPACITY) -> void:
	capacity = clampi(slots, 1, CAPACITY)

func count(id: String) -> int:
	return _counts.get(id, 0)

func slots_used(contents: Dictionary) -> int:
	var used := 0
	for id: String in contents:
		used += ceili(float(contents[id]) / int(Items.DEFINITIONS[id]["stack"]))
	return used

func _plan(cost: Dictionary, gain: Dictionary) -> Dictionary:
	var next := _counts.duplicate()
	for change: Dictionary in [cost, gain]:
		for id: Variant in change:
			if not Items.DEFINITIONS.has(id) or not Items.whole(change[id], 1, 32768):
				return {"error": "Invalid item or quantity."}
	for id: String in cost:
		if count(id) < int(cost[id]):
			return {"error": "Need %d × %s." % [cost[id], Items.label(id)]}
		next[id] -= int(cost[id])
		if next[id] == 0:
			next.erase(id)
	for id: String in gain:
		next[id] = int(next.get(id, 0)) + int(gain[id])
	if slots_used(next) > capacity:
		return {"error": "Inventory is full."}
	return {"error": "", "counts": next}

func exchange(cost: Dictionary, gain: Dictionary) -> String:
	var plan := _plan(cost, gain)
	if plan.error == "":
		_commit(plan.counts)
	return plan.error

## Commits an inventory and world edit together. The edit must return false
## without changing the world on failure. World observers see the new counts.
func exchange_with_edit(cost: Dictionary, gain: Dictionary, edit: Callable) -> String:
	var plan := _plan(cost, gain)
	if plan.error != "":
		return plan.error
	var previous := _counts
	_counts = plan.counts
	if not bool(edit.call()):
		_counts = previous
		return "The block edit failed."
	_commit(_counts)
	return ""

## Validates a transaction without mutating the bag. The crafting UI uses this
## so Recipe rules stay in the gameplay layer.
func can_exchange(cost: Dictionary, gain: Dictionary) -> String:
	return String(_plan(cost, gain).get("error", ""))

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
	_commit(debit.counts)
	other._commit(credit.counts)
	return ""

func _commit(contents: Dictionary) -> void:
	_counts = contents
	if count(equipped) == 0:
		equipped = ""
	changed.emit()

func equip(id: String) -> String:
	if id != "" and (not Items.is_equippable(id) or count(id) < 1):
		return "Choose a tool in your inventory."
	if equipped != id:
		equipped = id
		changed.emit()
	return ""

func best_tool(kind: String) -> String:
	var best := ""
	var speed := 0.0
	for id: String in _counts:
		var item: Dictionary = Items.DEFINITIONS[id]
		if item.get("kind", "") == kind and float(item.get("speed", 0.0)) > speed:
			best = id
			speed = item.speed
	return best

func stacks() -> Array:
	var result := []
	for id: String in Items.DEFINITIONS:
		var left := count(id)
		while left > 0:
			var amount := mini(left, Items.DEFINITIONS[id].stack)
			result.append({"item": id, "count": amount})
			left -= amount
	return result

func save_data() -> Dictionary:
	return {"stacks": stacks(), "equipped": equipped}

func restore(raw: Variant) -> String:
	if not raw is Dictionary or not raw.get("stacks") is Array or raw.stacks.size() > capacity:
		return "Invalid inventory slots."
	var restored := {}
	for stack: Variant in raw.stacks:
		if not stack is Dictionary or not Items.DEFINITIONS.has(stack.get("item")):
			return "Unknown inventory item."
		var id: String = stack.item
		if not Items.whole(stack.get("count"), 1, Items.DEFINITIONS[id].stack):
			return "Invalid stack quantity."
		restored[id] = int(restored.get(id, 0)) + int(stack.count)
	var tool: Variant = raw.get("equipped", "")
	if not tool is String or (tool != "" and (not restored.has(tool) or not Items.is_equippable(tool))):
		return "Invalid equipped tool."
	_counts = restored
	equipped = tool
	return ""
