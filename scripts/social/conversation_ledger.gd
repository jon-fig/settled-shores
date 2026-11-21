class_name ConversationLedger
extends RefCounted
## Minimal lifecycle bookkeeping for future turn-taking. Conversations are
## ephemeral session state, not save data.

const MAX_ACTIVE := 16
const DEFAULT_TTL_SECONDS := 180.0

var _active: Dictionary = {}
var _next_id := 1

## Returns {ok, id, error}. Reuses an open conversation for the same pair.
func open(source_id: String, target_id: String, now_seconds: float, ttl_seconds := DEFAULT_TTL_SECONDS) -> Dictionary:
	if source_id == "" or target_id == "" or source_id == target_id:
		return {"ok": false, "id": "", "error": "A conversation needs two different actors."}
	prune(now_seconds)
	var key := _pair_key(source_id, target_id)
	if _active.has(key):
		var existing: Dictionary = _active[key]
		existing.expires_at = now_seconds + maxf(1.0, ttl_seconds)
		return {"ok": true, "id": String(existing.id), "error": ""}
	var conversation := {
		"id": "conv_%d" % _next_id,
		"participants": [source_id, target_id],
		"opened_at": now_seconds,
		"expires_at": now_seconds + maxf(1.0, ttl_seconds),
	}
	_next_id += 1
	_active[key] = conversation
	while _active.size() > MAX_ACTIVE:
		var oldest_key := ""
		var oldest := INF
		for candidate: String in _active:
			var opened := float((_active[candidate] as Dictionary).opened_at)
			if opened < oldest:
				oldest = opened
				oldest_key = candidate
		_active.erase(oldest_key)
	return {"ok": true, "id": String(conversation.id), "error": ""}

func get_conversation(conversation_id: String) -> Dictionary:
	for conversation: Dictionary in _active.values():
		if String(conversation.id) == conversation_id:
			return conversation.duplicate(true)
	return {}

func end(conversation_id: String) -> bool:
	for key: String in _active.keys():
		if String((_active[key] as Dictionary).id) == conversation_id:
			_active.erase(key)
			return true
	return false

func prune(now_seconds: float) -> void:
	for key: String in _active.keys():
		if float((_active[key] as Dictionary).expires_at) <= now_seconds:
			_active.erase(key)

func size() -> int:
	return _active.size()

func clear() -> void:
	_active.clear()
	_next_id = 1

func _pair_key(first: String, second: String) -> String:
	if first < second:
		return "%s|%s" % [first, second]
	return "%s|%s" % [second, first]
