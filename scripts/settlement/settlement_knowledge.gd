class_name SettlementKnowledge
extends RefCounted
## Bounded communal resource knowledge owned by the world and addressed by the
## authoritative settlement identity in [SettlementRegistry].
##
## Membership is never copied here. A villager asks for its current home
## settlement each time it searches, so leaving a settlement removes access
## immediately and joining grants access to the existing directory. Removing a
## settlement erases its directory; world clear/reload starts empty.

const MAX_ENTRIES := 128
const PER_CATEGORY := 24

var directories: Dictionary = {}
var shared_records := 0
var shared_uses := 0
var shared_candidates_returned := 0
var shared_candidate_uses := 0

func directory_id(villager_id: String, registry: SettlementRegistry) -> String:
	if registry == null:
		return ""
	var home := registry.home_of(villager_id)
	return String(home.get("id", "")) if not home.is_empty() else ""

func directory(settlement_id: String, create := false) -> ResourceMemory:
	if settlement_id == "":
		return null
	var existing: Variant = directories.get(settlement_id)
	if existing is ResourceMemory:
		return existing
	if not create:
		return null
	var memory := ResourceMemory.new(MAX_ENTRIES, PER_CATEGORY)
	directories[settlement_id] = memory
	return memory

func record(settlement_id: String, cell: Vector3i, category: String, block: int, stand: Vector3i, available: bool, now_minutes: float, provenance := "shared") -> bool:
	var memory := directory(settlement_id, true)
	if memory == null:
		return false
	var stored := memory.record(cell, category, block, stand, available, now_minutes, provenance)
	if stored:
		shared_records += 1
	return stored

func entries_for(settlement_id: String, category: String, origin: Vector3i, max_distance := 48.0, limit := 6, now_minutes := -1.0) -> Array[Dictionary]:
	var memory := directory(settlement_id, false)
	if memory == null:
		return []
	shared_uses += 1
	var result := memory.candidates(category, origin, max_distance, limit, now_minutes)
	shared_candidates_returned += result.size()
	if not result.is_empty():
		shared_candidate_uses += 1
	return result

func mark_success(settlement_id: String, cell: Vector3i, stand: Vector3i, block: int, now_minutes: float) -> void:
	var memory := directory(settlement_id, false)
	if memory != null:
		memory.mark_success(cell, stand, block, now_minutes)

func mark_unavailable(settlement_id: String, cell: Vector3i, now_minutes: float) -> void:
	var memory := directory(settlement_id, false)
	if memory != null:
		memory.mark_unavailable(cell, now_minutes)

## An individual route failure is not shared as a negative fact. Only the
## discovering villager's personal confidence drops.
func mark_failure(settlement_id: String, cell: Vector3i, now_minutes: float) -> void:
	var memory := directory(settlement_id, false)
	if memory != null:
		memory.mark_failure(cell, now_minutes)

func count(settlement_id: String) -> int:
	var memory := directory(settlement_id, false)
	return 0 if memory == null else memory.count()

func total_entries() -> int:
	var total := 0
	for memory: ResourceMemory in directories.values():
		total += memory.count()
	return total

func remove(settlement_id: String) -> void:
	directories.erase(settlement_id)

func clear() -> void:
	directories.clear()
	shared_records = 0
	shared_uses = 0
	shared_candidates_returned = 0
	shared_candidate_uses = 0

func diagnostics(settlement_id := "") -> Dictionary:
	var result := {"settlements": directories.size(), "entries": total_entries(), "shared_records": shared_records,
		"shared_uses": shared_uses, "shared_candidate_uses": shared_candidate_uses,
		"shared_candidates_returned": shared_candidates_returned}
	if settlement_id != "":
		var memory := directory(settlement_id, false)
		result["settlement_id"] = settlement_id
		result["settlement_entries"] = 0 if memory == null else memory.count()
	return result

## {settlement_id: [entry rows]} — bounded and optional in older saves.
func save_data() -> Dictionary:
	var result := {}
	for settlement_id: String in directories:
		var memory: ResourceMemory = directories[settlement_id]
		if memory.count() > 0:
			result[settlement_id] = memory.save_data()
	return result

static func validate_saved(raw: Variant) -> String:
	if raw == null:
		return ""
	if not raw is Dictionary:
		return "Invalid settlement knowledge."
	if (raw as Dictionary).size() > SettlementRegistry.LIMIT:
		return "Too many settlement knowledge directories."
	for settlement_id: Variant in raw:
		if not settlement_id is String or String(settlement_id).strip_edges() == "":
			return "Invalid settlement knowledge identity."
		var rows_error := ResourceMemory.validate_saved(raw[settlement_id], MAX_ENTRIES)
		if rows_error != "":
			return rows_error
	return ""

func restore(raw: Variant) -> void:
	clear()
	if not raw is Dictionary:
		return
	for settlement_id: Variant in raw:
		if not settlement_id is String or String(settlement_id) == "":
			continue
		var memory := ResourceMemory.new(MAX_ENTRIES, PER_CATEGORY)
		memory.restore(raw[settlement_id])
		if memory.count() > 0:
			directories[String(settlement_id)] = memory
