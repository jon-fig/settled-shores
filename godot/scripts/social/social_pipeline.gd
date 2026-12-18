class_name SocialPipeline
extends RefCounted
## Deterministic speech, proximity perception and explicit task-reconsideration
## gateway. It never runs an LLM and never changes a task just because an event
## arrived.

const DEFAULT_HEARING_RADIUS := 8.0
const DEFAULT_SPEECH_COOLDOWN := 1.5
const PLAYER_ID := "player"
const PLAYER_COOLDOWN_SECONDS := 1.0
const MAX_SPEECH_LENGTH := 200
const NEED_BAND_OK := "ok"
const NEED_BAND_LOW := "low"
const NEED_BAND_CRITICAL := "critical"

var manager = null
var events: WorldEventBus = null
var clock: SimulationClock = null
var conversations := ConversationLedger.new()
var attention := AttentionPolicy.new()
var hearing_radius := DEFAULT_HEARING_RADIUS
var speech_cooldown_seconds := DEFAULT_SPEECH_COOLDOWN
var player_cooldown_seconds := PLAYER_COOLDOWN_SECONDS
var max_speech_length := MAX_SPEECH_LENGTH

var _last_speech_at: Dictionary = {}
var _need_bands: Dictionary = {}

func setup(p_manager: Node, p_events: WorldEventBus, p_clock: SimulationClock) -> void:
	manager = p_manager
	events = p_events
	clock = p_clock
	reset()

func reset() -> void:
	_last_speech_at.clear()
	_need_bands.clear()
	conversations.clear()

## Validates and publishes speech, then delivers it to actors inside the hearing
## radius. Returns {ok, error, event, heard_by}. Text is data only: it is never
## parsed as a command.
func speak(actor_id: String, text: Variant, target_id := "") -> Dictionary:
	return _speak(actor_id, text, target_id, false)

## A player-initiated dialogue turn still publishes when the dialogue UI has
## paused simulation time between two explicit interactions.
func speak_dialogue(villager: Villager, text: String) -> Dictionary:
	return _speak(villager.npc_id, text, PLAYER_ID, true)

func _speak(actor_id: String, text: Variant, target_id: String, dialogue_turn: bool) -> Dictionary:
	if manager == null or events == null or clock == null:
		return _failure("The social pipeline is not attached.")
	if not text is String:
		return _failure("Speech must be text.")
	var speaker: Node3D = manager.speech_actor(actor_id)
	if not is_instance_valid(speaker) or speaker.is_queued_for_deletion():
		return _failure("Unknown speaker.")
	if target_id != "":
		if target_id == actor_id:
			return _failure("An actor cannot direct speech at itself.")
		if manager.speech_actor(target_id) == null:
			return _failure("Unknown speech target.")
	var message := _normalize_speech(String(text))
	if message == "":
		return _failure("Speech cannot be empty.")
	if message.length() > max_speech_length:
		return _failure("Speech is too long (maximum %d characters)." % max_speech_length)
	if WorldEvent._has_control(message):
		return _failure("Speech contains a control character.")

	var now := now_seconds()
	var cooldown := speech_cooldown_seconds
	var cooldown_time := now
	if actor_id == PLAYER_ID:
		cooldown = player_cooldown_seconds
		cooldown_time = Time.get_ticks_msec() / 1000.0
	var last := float(_last_speech_at.get(actor_id, -INF))
	if not dialogue_turn and cooldown_time - last < cooldown:
		return _failure("That actor is speaking too quickly.")

	var conversation_id := ""
	if target_id != "":
		var opened := conversations.open(actor_id, target_id, now)
		if not bool(opened.ok):
			return _failure(String(opened.error))
		conversation_id = String(opened.id)

	var speaker_name := "Player" if actor_id == PLAYER_ID else String(speaker.get("display_name"))
	var position := speaker.global_position if speaker.is_inside_tree() else speaker.position
	var result := events.publish(
		WorldEvent.TYPE_SPEECH,
		actor_id,
		target_id,
		message,
		0.5 if target_id != "" else 0.35,
		{
			"speaker_name": speaker_name,
			"position": [position.x, position.y, position.z],
			"directed": target_id != "",
			"conversation_id": conversation_id,
		}
	)
	if not bool(result.ok):
		return _failure(String(result.error))
	_last_speech_at[actor_id] = cooldown_time
	var event: Dictionary = result.event
	var heard_by: Array[String] = []
	for listener: Villager in manager.npcs:
		if not is_instance_valid(listener) or listener.is_dead or listener.npc_id == actor_id:
			continue
		if position.distance_squared_to(listener.get_world_position()) > hearing_radius * hearing_radius:
			continue
		var directed_at_me := target_id != "" and listener.npc_id == target_id
		if listener.inbox.deliver(event, now, directed_at_me):
			heard_by.append(listener.npc_id)
			# A controller may react to what it actually perceived. Deterministic
			# controllers have no such hook, so existing behavior is unchanged.
			if listener.controller != null and listener.controller.has_method("on_perception_event"):
				listener.controller.on_perception_event(listener, event.duplicate(true), directed_at_me)
	return {"ok": true, "error": "", "event": event.duplicate(true), "heard_by": heard_by}

## Explicit integration point for a future planner. Reception alone never calls
## these actions.
func request_action(actor_id: String, action: String, event_id := "") -> Dictionary:
	if manager == null:
		return _failure("The social pipeline is not attached.")
	var actor: Villager = manager.get_by_id(actor_id)
	if actor == null or actor.is_dead:
		return _failure("Unknown actor.")
	match action:
		"continue":
			return {"ok": true, "error": "", "action": "continue", "task_changed": false}
		"respond":
			return actor.respond_to_event(event_id)
		"suspend":
			return actor.suspend_for_social(event_id)
		"resume":
			return actor.resume_social_task()
		_:
			return _failure("Unknown social action.")

func classify_for(actor_id: String, event_id: String) -> String:
	var actor: Villager = manager.get_by_id(actor_id) if manager != null else null
	if actor == null or actor.is_dead:
		return AttentionPolicy.INFORMATIONAL
	for entry: Dictionary in actor.inbox.pending(now_seconds()):
		if String(entry.id) == event_id:
			return attention.classify(entry, bool(entry.get("directed_at_me", false)))
	return AttentionPolicy.INFORMATIONAL

## Compact context for a future planner. No engine objects cross the boundary.
func get_context(actor_id: String) -> Dictionary:
	if manager == null:
		return {}
	var actor: Villager = manager.get_by_id(actor_id)
	if actor == null or actor.is_dead:
		return {}
	return actor.get_social_context(now_seconds())

func get_inbox(actor_id: String) -> PerceptionInbox:
	if manager == null:
		return null
	var actor: Villager = manager.get_by_id(actor_id)
	return actor.inbox if actor != null and not actor.is_dead else null

func publish_task_started(villager: Villager, task: Dictionary) -> void:
	if events == null or villager == null or villager.is_dead:
		return
	var request: Dictionary = task.get("request", {})
	events.publish(
		WorldEvent.TYPE_TASK_STARTED,
		villager.npc_id,
		"",
		"",
		0.3,
		{
			"speaker_name": villager.display_name,
			"task_id": String(task.get("task_id", "")),
			"action": String(request.get("action", "")),
			"resource": String(request.get("resource", "")),
			"recipe": String(request.get("recipe", "")),
			"target_villager": String(request.get("target_villager", "")),
			"item_id": String(request.get("item_id", "")),
			"count": int(request.get("count", 0)),
			"requested_item": String(request.get("requested_item", "")),
			"trade_reason": String(request.get("trade_reason", request.get("reason", ""))),
			"maintenance": bool(task.get("maintenance", false)),
		}
	)

func publish_task_finished(villager: Villager, result: Dictionary) -> void:
	if events == null or villager == null or villager.is_dead:
		return
	var status := String(result.get("status", ""))
	var event_type := WorldEvent.TYPE_TASK_COMPLETED if status == "completed" else WorldEvent.TYPE_TASK_FAILED
	events.publish(
		event_type,
		villager.npc_id,
		"",
		"",
		0.7 if status == "completed" else 0.8,
		{
			"speaker_name": villager.display_name,
			"task_id": String(result.get("task_id", "")),
			"status": status,
			"action": String(result.get("action", "")),
			"resource": String(result.get("resource", "")),
			"recipe": String(result.get("recipe", "")),
			"target_villager": String(result.get("target_villager", "")),
			"item_id": String(result.get("item_id", "")),
			"count": int(result.get("count", 0)),
			"requested_item": String(result.get("requested_item", "")),
			"trade_reason": String(result.get("trade_reason", "")),
			"collected": int(result.get("collected", 0)),
			"reason": String(result.get("reason", "")),
		}
	)

## Publishes only when an actor's lowest-need band changes. Called once per
## simulation tick but allocates an event only on a transition.
func observe_needs(villager: Villager, needs: Dictionary = {}) -> Dictionary:
	if events == null or villager == null:
		return {}
	var values: Dictionary = needs if not needs.is_empty() else villager.survival.needs
	var band := need_band(values)
	var previous := String(_need_bands.get(villager.npc_id, ""))
	if previous == "":
		_need_bands[villager.npc_id] = band
		return {}
	if band == previous:
		return {}
	_need_bands[villager.npc_id] = band
	if band == NEED_BAND_OK:
		return {}
	var worst_need := ""
	var worst_value := 101.0
	for key: String in values:
		var value := float(values[key])
		if value < worst_value:
			worst_value = value
			worst_need = key
	var result := events.publish(
		WorldEvent.TYPE_NEED_CHANGED,
		villager.npc_id,
		"",
		"%s: %s is %s." % [villager.display_name, worst_need, band],
		0.9 if band == NEED_BAND_CRITICAL else 0.55,
		{"need": worst_need, "value": worst_value, "band": band}
	)
	return result.event if bool(result.ok) else {}

func need_band(needs: Dictionary) -> String:
	var lowest := 101.0
	for value: Variant in needs.values():
		lowest = minf(lowest, float(value))
	if lowest <= SurvivalState.CRITICAL_RESERVE:
		return NEED_BAND_CRITICAL
	if lowest <= 35.0:
		return NEED_BAND_LOW
	return NEED_BAND_OK

func forget_actor(actor_id: String) -> void:
	_last_speech_at.erase(actor_id)
	_need_bands.erase(actor_id)

func now_seconds() -> float:
	return events.now_seconds() if events != null else 0.0

func _normalize_speech(text: String) -> String:
	var clean := text.strip_edges()
	clean = clean.replace("\r", " ").replace("\n", " ").replace("\t", " ")
	while clean.contains("  "):
		clean = clean.replace("  ", " ")
	return clean

func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message, "event": {}, "heard_by": []}
