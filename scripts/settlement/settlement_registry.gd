class_name SettlementRegistry
extends RefCounted
## Authoritative settlement registry.
##
## A settlement is created around a hearth cell. Fire state is owned by
## [FireSources]; the registry only records identity, the hearth location,
## the settlement radius and villager home memberships.

signal settlement_created(settlement: Dictionary)
signal settlement_removed(settlement_id: String)

const DEFAULT_RADIUS := 24
const HOME_ARRIVAL_DISTANCE := 2.0
const MAX_NAME_LENGTH := 32
const LIMIT := 64

var entries := {}
var _next_id := 1

## Creates a settlement with a default name. The caller is responsible for
## placing and registering the hearth first.
func create(cell: Vector3i, p_name := "") -> String:
	if entries.size() >= LIMIT:
		return ""
	var sequence := _next_id
	var id := "settlement_%d" % sequence
	_next_id += 1
	var name := p_name.strip_edges()
	if name == "":
		name = "Settlement %d" % sequence
	if name.length() > MAX_NAME_LENGTH:
		name = name.substr(0, MAX_NAME_LENGTH)
	var data := {
		"id": id,
		"name": name,
		"cell": _cell_array(cell),
		"radius": DEFAULT_RADIUS,
		"members": [],
	}
	entries[id] = data
	settlement_created.emit(data)
	return id

func has(id: String) -> bool:
	return entries.has(id)

func get_settlement(id: String) -> Dictionary:
	return entries.get(id, null)

func get_all() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for data: Dictionary in entries.values():
		result.append(data)
	return result

func count() -> int:
	return entries.size()

func nearest_to(origin: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var best_distance := INF
	for data: Dictionary in entries.values():
		var cell := _cell_of(data)
		var delta := Vector3i(cell.x - int(origin.x), cell.y - int(origin.y), cell.z - int(origin.z))
		if delta.length_squared() <= best_distance:
			best = data
			best_distance = delta.length_squared()
	return best

## Assigns a villager as a home member. At most one home settlement may
## hold a villager. Returns "" on success or a reason.
func assign(villager_id: String, settlement_id: String) -> String:
	if villager_id == "":
		return "Invalid villager id."
	if not entries.has(settlement_id):
		return "Unknown settlement \"%s\"." % settlement_id
	for data: Dictionary in entries.values():
		if data.has("members") and data.members.has(villager_id):
			return "Villager already has a home settlement."
	if not entries[settlement_id].has("members"):
		return "Unknown settlement \"%s\"." % settlement_id
	if entries[settlement_id].members.has(villager_id):
		return ""
	if entries[settlement_id].members.size() >= LIMIT:
		return "This settlement already has too many members."
	entries[settlement_id].members.append(villager_id)
	return ""

func unassign(villager_id: String) -> void:
	for data: Dictionary in entries.values():
		if data.has("members"):
			data.members.erase(villager_id)

func home_of(villager_id: String) -> Dictionary:
	for data: Dictionary in entries.values():
		if data.has("members") and data.members.has(villager_id):
			return data
	return {}

func members_of(settlement_id: String) -> Array:
	var data := get_settlement(settlement_id)
	if data == null or not data.has("members"):
		return []
	return data.members.duplicate()

func member_ids() -> Array:
	var result: Array = []
	for data: Dictionary in entries.values():
		if data.has("members"):
			result.append_array(data.members)
	return result

func rename(id: String, p_name: String) -> String:
	var data := get_settlement(id)
	if data == null:
		return "Unknown settlement \"%s\"." % id
	var name := p_name.strip_edges()
	if name == "":
		return "A name is required."
	if name.length() > MAX_NAME_LENGTH:
		return "The name must be at most %d characters." % MAX_NAME_LENGTH
	data.name = name
	return ""

func remove(id: String) -> void:
	if not entries.has(id):
		return
	var removed: Array = entries[id].get("members", [])
	entries.erase(id)
	for member in removed:
		unassign(member)

func clear() -> void:
	entries.clear()
	_next_id = 1

func _cell_array(cell: Vector3i) -> Array:
	return [cell.x, cell.y, cell.z]

static func _cell_of(data: Dictionary) -> Vector3i:
	var cell: Variant = data.get("cell", [])
	if cell is Array and cell.size() == 3:
		return Vector3i(int(cell[0]), int(cell[1]), int(cell[2]))
	return Vector3i.ZERO

## Rows for save data.
func save_data() -> Array:
	var result: Array = []
	for data: Dictionary in entries.values():
		result.append({
			"id": String(data.get("id", "")),
			"name": String(data.get("name", "")),
			"cell": _cell_array(_cell_of(data)),
			"radius": int(data.get("radius", DEFAULT_RADIUS)),
			"members": data.get("members", []),
		})
	return result

## Picks a walkable navigation destination near a settlement hearth. The
## hearth cell itself is never used as the destination, so villagers walking
## home do not treat the solid hearth cell as their goal.
static func home_target_cell(world: VoxelWorld, settlement: Dictionary, actor_id := "") -> Vector3i:
	var cell := _cell_of(settlement)
	if world == null or not world.is_inside(cell):
		return Vector3i.ZERO
	var targets: Array[Vector3i] = []
	# Nearby trees, terrain steps or other structures can block all eight cells
	# around the hearth. Search progressively wider rings so a valid home remains
	# reachable without navigating to the solid hearth footprint itself.
	for radius in range(1, 5):
		for dx in range(-radius, radius + 1):
			for dz in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dz)) != radius:
					continue
				for dy in [0, 1, -1, 2, -2]:
					var candidate := cell + Vector3i(dx, dy, dz)
					if world.is_inside(candidate) and world.is_walkable(candidate):
						targets.append(candidate)
		if not targets.is_empty():
			break
	if targets.is_empty():
		return Vector3i.ZERO
	if actor_id == "":
		return targets[0]
	var index := _stable_index(actor_id) % targets.size()
	return targets[index]

## Deterministic per-actor index so nearby members do not crowd one cell.
static func _stable_index(actor_id: String) -> int:
	var total := 0
	for ch: String in actor_id:
		total = (total * 31 + ch.unicode_at(0)) % 1000003
	return total

## Static validation for loaded rows.
static func validate_saved(rows: Variant) -> String:
	if not rows is Array or (rows as Array).size() > LIMIT:
		return "Invalid saved settlements."
	var seen := {}
	var seen_cells := {}
	var seen_members := {}
	for row: Variant in rows:
		if not row is Dictionary:
			return "Invalid settlement row."
		if not row.get("id") is String or String(row.id).strip_edges() == "":
			return "Invalid settlement identity."
		if seen.has(String(row.id)):
			return "Duplicate settlement identity."
		seen[String(row.id)] = true
		if not row.get("name") is String or String(row.name).strip_edges() == "":
			return "Invalid settlement name."
		var cell: Variant = row.get("cell")
		if not cell is Array or cell.size() != 3 or not Items.whole(cell[0], 0, 65535) or not Items.whole(cell[1], 0, 65535) or not Items.whole(cell[2], 0, 65535):
			return "Invalid settlement hearth position."
		if not Items.whole(row.get("radius"), 1, 65535):
			return "Invalid settlement radius."
		var cell_key := "%d,%d,%d" % [int(cell[0]), int(cell[1]), int(cell[2])]
		if seen_cells.has(cell_key):
			return "Duplicate settlement hearth position."
		seen_cells[cell_key] = true
		if not row.get("members") is Array or row.members.size() > LIMIT:
			return "Invalid settlement members."
		for member: Variant in row.members:
			if not member is String or String(member).strip_edges() == "" or seen_members.has(String(member)):
				return "Invalid or duplicate settlement member."
			seen_members[String(member)] = true
	return ""

## Ensures every saved hearth has exactly one registry identity and no
## settlement points at a non-hearth fire source.
static func validate_fire_associations(rows: Variant, fires: Variant) -> String:
	var validation := validate_saved(rows)
	if validation != "":
		return validation
	if not fires is Array:
		return "Invalid saved fire sources."
	var hearths := {}
	for fire: Variant in fires:
		if not fire is Dictionary or String(fire.get("kind", "campfire")) != "hearth":
			continue
		var cell: Variant = fire.get("cell", [])
		if not cell is Array or cell.size() != 3:
			return "Invalid saved hearth position."
		hearths["%d,%d,%d" % [int(cell[0]), int(cell[1]), int(cell[2])]] = true
	for row: Dictionary in rows:
		var cell: Array = row.cell
		var key := "%d,%d,%d" % [int(cell[0]), int(cell[1]), int(cell[2])]
		if not hearths.has(key):
			return "Settlement hearth is missing its fire source."
		hearths.erase(key)
	if not hearths.is_empty():
		return "A saved hearth has no settlement identity."
	return ""

static func validate_members(rows: Variant, npcs: Variant) -> String:
	if not npcs is Array:
		return "Invalid saved villagers."
	var known := {}
	for row: Variant in npcs:
		if row is Dictionary:
			known[NpcDefinition.canonical_id(String(row.get("id", "")))] = true
	for settlement: Dictionary in rows:
		for member: String in settlement.get("members", []):
			if not known.has(NpcDefinition.canonical_id(member)):
				return "Settlement references a missing villager."
	return ""

func restore(rows: Variant) -> String:
	clear()
	if not rows is Array:
		return "Invalid saved settlements."
	for row: Variant in rows:
		if not (row is Dictionary) or String(row.get("id", "")) == "":
			return "Invalid settlement row."
		var data := {
			"id": String(row.id),
			"name": String(row.name),
			"cell": _cell_array(_cell_of(row)),
			"radius": int(row.get("radius", DEFAULT_RADIUS)),
			"members": row.get("members", []),
		}
		entries[data.id] = data
		var suffix := String(data.id).trim_prefix("settlement_")
		if suffix.is_valid_int():
			_next_id = maxi(_next_id, int(suffix) + 1)
	return ""
