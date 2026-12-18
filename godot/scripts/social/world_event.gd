class_name WorldEvent
extends RefCounted
## Schema for the small, serializable events shared by NPCs and UI.
##
## Events are plain dictionaries so they can be logged, inspected or handed to a
## future planner without serializing engine objects. The bus owns IDs and
## timestamps; this class only validates the shape.

const TYPE_SPEECH := "npc_speech"
const TYPE_TASK_STARTED := "npc_task_started"
const TYPE_TASK_COMPLETED := "npc_task_completed"
const TYPE_TASK_FAILED := "npc_task_failed"
const TYPE_NEED_CHANGED := "npc_need_changed"
const TYPE_STATUS := "npc_status"
const TYPE_WORLD := "world_event"
const TYPES := [
	TYPE_SPEECH, TYPE_TASK_STARTED, TYPE_TASK_COMPLETED, TYPE_TASK_FAILED,
	TYPE_NEED_CHANGED, TYPE_STATUS, TYPE_WORLD,
]

const MAX_ID_LENGTH := 64
const MAX_TEXT_LENGTH := 240
const MAX_METADATA_KEYS := 16
const MAX_METADATA_DEPTH := 3

static func validate(event: Variant) -> String:
	if not event is Dictionary:
		return "Event must be a dictionary."
	var data: Dictionary = event
	for key: String in ["id", "type", "source", "timestamp", "priority", "metadata"]:
		if not data.has(key):
			return "Event is missing '%s'." % key
	var event_id := String(data.get("id", "")).strip_edges()
	if event_id == "" or event_id.length() > MAX_ID_LENGTH:
		return "Event id is invalid."
	if not data.type is String or not TYPES.has(data.type):
		return "Event type is not registered."
	var source := String(data.get("source", "")).strip_edges()
	if source == "" or source.length() > MAX_ID_LENGTH or _has_control(source):
		return "Event source is invalid."
	var target: Variant = data.get("target", "")
	if target != null and not target is String:
		return "Event target is invalid."
	if target is String and (target.length() > MAX_ID_LENGTH or _has_control(target)):
		return "Event target is invalid."
	if not _finite_number(data.timestamp) or float(data.timestamp) < 0.0:
		return "Event timestamp is invalid."
	if not _finite_number(data.priority) or float(data.priority) < 0.0 or float(data.priority) > 1.0:
		return "Event priority is outside 0..1."
	var text: Variant = data.get("text", "")
	if not text is String or text.length() > MAX_TEXT_LENGTH:
		return "Event text is invalid."
	if _has_control(text):
		return "Event text contains a control character."
	var metadata: Variant = data.get("metadata", {})
	if not metadata is Dictionary:
		return "Event metadata is invalid."
	if metadata.size() > MAX_METADATA_KEYS:
		return "Event metadata is too large."
	if not _json_safe(metadata, 0):
		return "Event metadata is not serializable."
	return ""

## A stable, serializable summary for logs and future planning contexts.
static func summary(event: Dictionary) -> Dictionary:
	var metadata: Dictionary = event.get("metadata", {})
	return {
		"id": String(event.get("id", "")),
		"type": String(event.get("type", "")),
		"source": String(event.get("source", "")),
		"target": String(event.get("target", "")),
		"timestamp": float(event.get("timestamp", 0.0)),
		"text": String(event.get("text", "")),
		"priority": float(event.get("priority", 0.0)),
		"directed_at_me": bool(event.get("directed_at_me", false)),
		"metadata": metadata.duplicate(true),
	}

static func _finite_number(value: Variant) -> bool:
	if not (value is float or value is int):
		return false
	return is_finite(float(value))

static func _has_control(value: String) -> bool:
	for index in range(value.length()):
		var code := value.unicode_at(index)
		if code < 32 or (code >= 127 and code <= 159):
			return true
	return false

static func _json_safe(value: Variant, depth: int) -> bool:
	if depth > MAX_METADATA_DEPTH:
		return false
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return true
		TYPE_FLOAT:
			return is_finite(float(value))
		TYPE_ARRAY:
			if value.size() > 64:
				return false
			for item: Variant in value:
				if not _json_safe(item, depth + 1):
					return false
			return true
		TYPE_DICTIONARY:
			if value.size() > 64:
				return false
			for key: Variant in value:
				if not key is String or String(key).length() > 64:
					return false
				if not _json_safe(value[key], depth + 1):
					return false
			return true
		_:
			return false
