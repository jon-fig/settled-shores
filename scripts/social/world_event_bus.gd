class_name WorldEventBus
extends RefCounted
## Central bounded event dispatcher. Existing gameplay signals stay in place;
## this bus only adds the structured, inspectable stream used by perception and
## presentation.

signal published(event: Dictionary)

const DEFAULT_HISTORY_LIMIT := 128

var clock: SimulationClock = null
var history_limit := DEFAULT_HISTORY_LIMIT

var _next_id := 1
var _history: Array[Dictionary] = []
var _seen: Dictionary = {}

func setup(p_clock: SimulationClock) -> void:
	clock = p_clock
	clear()

## Publishes a validated event. Returns {ok, error, event}.
func publish(
	event_type: String,
	source_id: String,
	target_id := "",
	text := "",
	priority := 0.5,
	metadata := {}
) -> Dictionary:
	if clock == null:
		return {"ok": false, "error": "No simulation clock is attached.", "event": {}}
	var event := {
		"id": "evt_%d" % _next_id,
		"type": event_type,
		"source": source_id,
		"target": target_id,
		"timestamp": now_seconds(),
		"text": text,
		"priority": priority,
		"metadata": metadata.duplicate(true) if metadata is Dictionary else {},
	}
	var error := WorldEvent.validate(event)
	if error != "":
		return {"ok": false, "error": error, "event": {}}
	_next_id += 1
	_seen[event.id] = true
	_history.append(event.duplicate(true))
	while _history.size() > maxi(1, history_limit):
		_history.pop_front()
	published.emit(event.duplicate(true))
	return {"ok": true, "error": "", "event": event}

func now_seconds() -> float:
	if clock == null:
		return 0.0
	return float(clock.total_minutes) * float(clock.day_seconds) / float(SimulationClock.DAY_MINUTES)

func get_event(event_id: String) -> Dictionary:
	for event: Dictionary in _history:
		if String(event.id) == event_id:
			return event.duplicate(true)
	return {}

func recent(limit := 20) -> Array:
	var count := clampi(limit, 0, _history.size())
	var result: Array = []
	for index in range(_history.size() - count, _history.size()):
		if index >= 0:
			result.append(_history[index].duplicate(true))
	return result

func get_history_size() -> int:
	return _history.size()

func clear() -> void:
	_history.clear()
	_seen.clear()
	_next_id = 1
