class_name PerceptionInbox
extends RefCounted
## A villager's bounded, chronological view of events it actually perceived.
## It deliberately lives on the Villager, so despawning the actor discards its
## private knowledge instead of leaving a central omniscient log.

const DEFAULT_LIMIT := 12
const DEFAULT_RETENTION_SECONDS := 120.0

var limit := DEFAULT_LIMIT
var retention_seconds := DEFAULT_RETENTION_SECONDS

var _entries: Array[Dictionary] = []
var _seen: Dictionary = {}
var _seen_order: Array[String] = []

## Adds one event. Returns false for duplicates or malformed entries.
func deliver(event: Dictionary, now_seconds: float, directed_at_me := false) -> bool:
	var event_id := String(event.get("id", ""))
	if event_id == "" or _seen.has(event_id):
		return false
	if WorldEvent.validate(event) != "":
		return false
	_prune(now_seconds)
	var entry := event.duplicate(true)
	entry["directed_at_me"] = directed_at_me
	entry["heard_at"] = now_seconds
	_entries.append(entry)
	while _entries.size() > maxi(1, limit):
		_entries.pop_front()
	_remember(event_id)
	return true

## Drops entries older than the retention window and returns remaining events.
func pending(now_seconds: float) -> Array:
	_prune(now_seconds)
	var result: Array = []
	for entry: Dictionary in _entries:
		result.append(entry.duplicate(true))
	return result

## Removes and returns one event, or {} when it is absent.
func acknowledge(event_id: String) -> Dictionary:
	for index in range(_entries.size() - 1, -1, -1):
		if String(_entries[index].id) == event_id:
			var entry: Dictionary = _entries[index]
			_entries.remove_at(index)
			return entry.duplicate(true)
	return {}

func consume_next(now_seconds: float) -> Dictionary:
	_prune(now_seconds)
	if _entries.is_empty():
		return {}
	return _entries.pop_front().duplicate(true)

func has_event(event_id: String) -> bool:
	for entry: Dictionary in _entries:
		if String(entry.id) == event_id:
			return true
	return false

func count(now_seconds: float) -> int:
	_prune(now_seconds)
	return _entries.size()

func clear() -> void:
	_entries.clear()
	_seen.clear()
	_seen_order.clear()

func _prune(now_seconds: float) -> void:
	if retention_seconds <= 0.0:
		_entries.clear()
		return
	var cutoff := now_seconds - retention_seconds
	while not _entries.is_empty() and float(_entries[0].get("heard_at", 0.0)) < cutoff:
		_entries.pop_front()

func _remember(event_id: String) -> void:
	_seen[event_id] = true
	_seen_order.append(event_id)
	var seen_limit := maxi(32, maxi(1, limit) * 2)
	while _seen_order.size() > seen_limit:
		var old_id: String = _seen_order.pop_front()
		_seen.erase(old_id)
