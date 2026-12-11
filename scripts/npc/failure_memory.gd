class_name FailureMemory
extends RefCounted
## Bounded, local, simulation-time failure memory.
##
## Records are scoped by action + resource + a 16-block locality bucket, so a
## failed stone search near home does not disable stone gathering across the
## island. Cooldowns grow with consecutive failures under unchanged
## circumstances and reset on success. Records are intentionally transient:
## they are not saved, because a reload must not restore an obsolete
## accessibility problem (documented in docs/NAVIGATION.md).

const BUCKET := 16
const MAX_RECORDS := 48
const MAX_COOLDOWN_MINUTES := 720.0
const BASE_MINUTES := {
	"RESOURCE_NOT_FOUND": 240.0,
	"RESOURCE_UNREACHABLE": 120.0,
	"NO_VALID_INTERACTION_POSITION": 180.0,
	"SEARCH_BUDGET_EXHAUSTED": 150.0,
	"INVALIDATED": 30.0,
	"PATH_BLOCKED": 45.0,
	"TARGET_INVALIDATED": 45.0,
	"MISSING_REQUIRED_TOOL": 240.0,
	"MISSING_INGREDIENT": 180.0,
	"INVENTORY_FULL": 60.0,
}

var records: Dictionary = {}
var last_events: Array = []

static func area_of(cell: Vector3i) -> Vector3i:
	return Vector3i(floori(float(cell.x) / BUCKET), 0, floori(float(cell.z) / BUCKET))

static func key_of(action: String, resource: String, cell: Vector3i) -> String:
	var area := area_of(cell)
	return "%s|%s|%d,%d" % [action, resource, area.x, area.z]

func _record(key: String) -> Dictionary:
	return records.get(key, {})

## True while this exact local objective should not be retried. `now_minutes`
## is simulation time, so paused worlds and accelerated worlds behave correctly.
func is_blocked(action: String, resource: String, cell: Vector3i, now_minutes: float) -> bool:
	var entry := _record(key_of(action, resource, cell))
	if entry.is_empty():
		return false
	return now_minutes < float(entry.get("until", 0.0))

func remaining(action: String, resource: String, cell: Vector3i, now_minutes: float) -> float:
	var entry := _record(key_of(action, resource, cell))
	if entry.is_empty():
		return 0.0
	return maxf(0.0, float(entry.get("until", 0.0)) - now_minutes)

## Records a genuine failure. CANCELLED is never a failure and must not call
## this. A budget-exhausted search is inconclusive: it gets a shorter cooldown
## and never marks the resource absent.
func record_failure(action: String, resource: String, cell: Vector3i, code: String, now_minutes: float) -> void:
	if code == "" or code == "CANCELLED":
		return
	var key := key_of(action, resource, cell)
	var entry: Dictionary = records.get(key, {})
	var count := int(entry.get("count", 0)) + 1
	var base := float(BASE_MINUTES.get(code, 90.0))
	if code == "SEARCH_BUDGET_EXHAUSTED":
		base *= 0.75
	var cooldown := minf(MAX_COOLDOWN_MINUTES, base * pow(2.0, mini(count - 1, 4)))
	var data := {
		"action": action, "resource": resource, "code": code,
		"count": count, "until": now_minutes + cooldown,
		"at": now_minutes, "cell": [cell.x, cell.y, cell.z],
		"area": [area_of(cell).x, area_of(cell).z],
	}
	records[key] = data
	_push_event(data)
	_trim()

## A success clears the local record and reduces nothing else: other areas may
## still have genuine problems.
func record_success(action: String, resource: String, cell: Vector3i) -> void:
	var key := key_of(action, resource, cell)
	records.erase(key)

## New relevant knowledge (a remembered or newly discovered resource) permits
## an earlier reconsideration of the same local objective.
func clear(action: String, resource: String, cell: Vector3i) -> void:
	records.erase(key_of(action, resource, cell))

func clear_all() -> void:
	records.clear()
	last_events.clear()

func _push_event(data: Dictionary) -> void:
	last_events.push_front(data.duplicate(true))
	while last_events.size() > 8:
		last_events.pop_back()

func _trim() -> void:
	while records.size() > MAX_RECORDS:
		var oldest_key := ""
		var oldest := INF
		for key: String in records:
			var at := float(records[key].get("at", 0.0))
			if at < oldest:
				oldest = at
				oldest_key = key
		if oldest_key == "":
			break
		records.erase(oldest_key)

func active(now_minutes: float) -> Array:
	var result: Array = []
	for entry: Dictionary in records.values():
		if now_minutes < float(entry.get("until", 0.0)):
			result.append(entry.duplicate(true))
	return result

func diagnostics(now_minutes: float) -> Dictionary:
	return {
		"records": records.size(),
		"active_cooldowns": active(now_minutes).size(),
		"recent": last_events.duplicate(true),
	}
