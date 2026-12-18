class_name ResourceMemory
extends RefCounted
## Bounded, deterministic memory of useful resource locations.
##
## The same class backs a villager's personal memory, a settlement's shared
## directory and test fixtures. It stores locations and confidence, never A*
## frontiers or routes. A remembered interaction position is a hint: every use
## revalidates the live block, eligibility and reachability through the
## authoritative world APIs.
##
## Entries are keyed by resource cell so repeated discoveries update in place.
## Eviction prefers unavailable, failure-prone and older entries, and a
## per-category cap stops common resources such as trees from flushing the only
## remembered water source.

const MAX_ENTRIES := 64
const PER_CATEGORY := 10
const UNAVAILABLE_RECHECK_MINUTES := 240.0

var max_entries := MAX_ENTRIES
var per_category := PER_CATEGORY
var entries: Dictionary = {}
var hits := 0
var stale := 0
var recorded := 0

func _init(p_max_entries := MAX_ENTRIES, p_per_category := PER_CATEGORY) -> void:
	max_entries = maxi(1, p_max_entries)
	per_category = maxi(1, p_per_category)

static func key_of(cell: Vector3i) -> String:
	return "%d,%d,%d" % [cell.x, cell.y, cell.z]

static func cell_of(entry: Dictionary) -> Vector3i:
	var cell: Array = entry.get("cell", [])
	if cell.size() != 3:
		return Vector3i.ZERO
	return Vector3i(int(cell[0]), int(cell[1]), int(cell[2]))

## Inserts or updates a discovery. `stand` is [] when no interaction position
## was found yet. Returns true when the entry was stored.
func record(cell: Vector3i, category: String, block: int, stand: Vector3i, available: bool, now_minutes: float, provenance := "discovery") -> bool:
	if category == "":
		return false
	var key := key_of(cell)
	var existing: Dictionary = entries.get(key, {})
	var entry := {
		"cell": [cell.x, cell.y, cell.z],
		"category": category,
		"block": block,
		"stand": [] if stand == Vector3i.ZERO else [stand.x, stand.y, stand.z],
		"available": available,
		"provenance": String(existing.get("provenance", provenance)),
		"seen": now_minutes,
		"success": float(existing.get("success", 0.0)),
		"failures": int(existing.get("failures", 0)),
		"inconclusive": bool(existing.get("inconclusive", false)),
	}
	entries[key] = entry
	recorded += 1
	_trim_category(category)
	_trim_total()
	return true

func has(cell: Vector3i) -> bool:
	return entries.has(key_of(cell))

func get_entry(cell: Vector3i) -> Dictionary:
	return (entries.get(key_of(cell), {}) as Dictionary).duplicate(true)

func count() -> int:
	return entries.size()

func categories() -> Dictionary:
	var result := {}
	for entry: Dictionary in entries.values():
		var category := String(entry.get("category", ""))
		result[category] = int(result.get(category, 0)) + 1
	return result

## True when at least one entry of `category` is still considered available.
func has_available(category: String) -> bool:
	for entry: Dictionary in entries.values():
		if String(entry.get("category", "")) == category and bool(entry.get("available", false)):
			return true
	return false

## Bounded, sorted candidate list for one request. Personal memory is passed in
## with provenance "personal"; callers merge settlement entries themselves so
## they can prefer the closer/useful entry instead of a blind source priority.
func candidates(category: String, origin: Vector3i, max_distance := 48.0, limit := 6, now_minutes := -1.0) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in entries.values():
		if String(entry.get("category", "")) != category:
			continue
		# A depleted location remains eligible for later reconsideration, but
		# should not consume a memory attempt on every intervening task request.
		if now_minutes >= 0.0 and not bool(entry.get("available", false)) \
			and now_minutes < float(entry.get("seen", 0.0)) + UNAVAILABLE_RECHECK_MINUTES:
			continue
		var cell := cell_of(entry)
		var distance := Vector3(cell).distance_to(Vector3(origin))
		if distance > max_distance:
			continue
		var copy := entry.duplicate(true)
		copy["distance"] = distance
		result.append(copy)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _score(a) > _score(b))
	if limit > 0:
		result = result.slice(0, limit)
	return result

## Discoveries are useful, but a recently visited location is more trustworthy
## than an old one with failed routes. Distance dominates so a closer
## settlement discovery can beat a distant personal one.
func _score(entry: Dictionary) -> float:
	var score := 0.0
	score += 240.0 if bool(entry.get("available", false)) else -160.0
	score -= float(entry.get("distance", 0.0)) * 4.0
	score -= float(entry.get("failures", 0)) * 45.0
	if bool(entry.get("inconclusive", false)):
		score -= 25.0
	return score

func mark_success(cell: Vector3i, stand: Vector3i, block: int, now_minutes: float) -> void:
	var key := key_of(cell)
	var entry: Dictionary = entries.get(key, {})
	if entry.is_empty():
		return
	entry.block = block
	entry.available = true
	entry.success = now_minutes
	entry.seen = now_minutes
	entry.failures = 0
	entry.inconclusive = false
	if stand != Vector3i.ZERO:
		entry.stand = [stand.x, stand.y, stand.z]
	entries[key] = entry

## The resource itself is gone or no longer eligible. Keep the location in case
## it regrows, but stop treating it as a positive destination.
func mark_unavailable(cell: Vector3i, now_minutes: float) -> void:
	var key := key_of(cell)
	var entry: Dictionary = entries.get(key, {})
	if entry.is_empty():
		return
	entry.available = false
	entry.seen = now_minutes
	entry.inconclusive = false
	entries[key] = entry
	stale += 1

## A route or interaction position failed. The discovery is retained: another
## villager, another approach or a later position may still succeed.
func mark_failure(cell: Vector3i, now_minutes: float) -> void:
	var key := key_of(cell)
	var entry: Dictionary = entries.get(key, {})
	if entry.is_empty():
		return
	entry.failures = mini(int(entry.failures) + 1, 64)
	entry.seen = now_minutes
	entries[key] = entry

## A search budget ran out before the remembered cell could be checked. This is
## not evidence of absence and must not invalidate the resource.
func mark_inconclusive(cell: Vector3i) -> void:
	var key := key_of(cell)
	var entry: Dictionary = entries.get(key, {})
	if entry.is_empty():
		return
	entry.inconclusive = true
	entries[key] = entry

func forget(cell: Vector3i) -> void:
	entries.erase(key_of(cell))

func clear() -> void:
	entries.clear()
	hits = 0
	stale = 0
	recorded = 0

func _trim_category(category: String) -> void:
	var keys: Array[String] = []
	for key: String in entries:
		if String(entries[key].get("category", "")) == category:
			keys.append(key)
	while keys.size() > per_category:
		var worst := _worst_key(keys)
		entries.erase(worst)
		keys.erase(worst)

func _trim_total() -> void:
	while entries.size() > max_entries:
		var keys: Array[String] = []
		for key: String in entries:
			keys.append(key)
		entries.erase(_worst_key(keys))

func _worst_key(keys: Array[String]) -> String:
	var worst := keys[0]
	for key: String in keys:
		if _worse(entries[key], entries[worst]):
			worst = key
	return worst

func _worse(a: Dictionary, b: Dictionary) -> bool:
	if bool(a.get("available", false)) != bool(b.get("available", false)):
		return not bool(a.get("available", false))
	if int(a.get("failures", 0)) != int(b.get("failures", 0)):
		return int(a.get("failures", 0)) > int(b.get("failures", 0))
	return float(a.get("seen", 0.0)) < float(b.get("seen", 0.0))

## Compact rows for saves. Transient search/frontier data is never included.
func save_data() -> Array:
	var rows: Array = []
	for entry: Dictionary in entries.values():
		rows.append({
			"cell": (entry.get("cell", []) as Array).duplicate(),
			"category": String(entry.get("category", "")),
			"block": int(entry.get("block", 0)),
			"stand": (entry.get("stand", []) as Array).duplicate(),
			"available": bool(entry.get("available", false)),
			"provenance": String(entry.get("provenance", "discovery")),
			"seen": float(entry.get("seen", 0.0)),
			"success": float(entry.get("success", 0.0)),
			"failures": int(entry.get("failures", 0)),
		})
	return rows

static func validate_saved(raw: Variant, max_count := MAX_ENTRIES) -> String:
	if raw == null:
		return ""
	if not raw is Array or (raw as Array).size() > max_count:
		return "Invalid resource memory."
	for row: Variant in raw:
		if not row is Dictionary:
			return "Invalid resource memory entry."
	return ""

## Restores structurally valid rows and skips malformed or out-of-bounds ones.
## A bad row cannot poison the rest of a compatible save.
func restore(raw: Variant) -> void:
	clear()
	if not raw is Array:
		return
	for row: Variant in raw:
		if not row is Dictionary:
			continue
		var cell: Variant = row.get("cell")
		if not cell is Array or (cell as Array).size() != 3:
			continue
		if not _valid_cell(cell):
			continue
		var category := String(row.get("category", ""))
		if category == "" or category.length() > 24:
			continue
		var block := int(row.get("block", 0))
		if not Blocks.is_valid(block):
			continue
		var stand := Vector3i.ZERO
		var stand_raw: Variant = row.get("stand", [])
		if stand_raw is Array and (stand_raw as Array).size() == 3 and _valid_cell(stand_raw):
			stand = Vector3i(int(stand_raw[0]), int(stand_raw[1]), int(stand_raw[2]))
		var at := Vector3i(int(cell[0]), int(cell[1]), int(cell[2]))
		var entry := {
			"cell": [at.x, at.y, at.z],
			"category": category,
			"block": block,
			"stand": [] if stand == Vector3i.ZERO else [stand.x, stand.y, stand.z],
			"available": bool(row.get("available", false)),
			"provenance": String(row.get("provenance", "discovery")).substr(0, 16),
			"seen": _number(row.get("seen", 0.0)),
			"success": _number(row.get("success", 0.0)),
			"failures": clampi(int(row.get("failures", 0)), 0, 64),
			"inconclusive": false,
		}
		entries[key_of(at)] = entry
	_trim_total()

static func _valid_cell(cell: Array) -> bool:
	for axis: Variant in cell:
		if not Items.whole(axis, 0, 65535):
			return false
	return true

static func _number(value: Variant) -> float:
	if not (value is float or value is int) or not is_finite(float(value)) or float(value) < 0.0:
		return 0.0
	return float(value)
