class_name LlmVillagerController
extends NpcController
## High-level decision layer for one villager.
##
## The controller only asks the service for an intention and applies the
## validated result through VillagerTasks and SocialPipeline. The existing
## executor still validates reachability, tools, inventory, routes and timing.
##
## When external AI is disabled, unpaused or unavailable, a private deterministic
## controller keeps the villager functional.

const PLAYER_ID := SocialPipeline.PLAYER_ID
const OWN_REPLY_COOLDOWN := 30.0
const MAX_CONVERSATION_REPLIES := 2
const SEEN_SPEECH_LIMIT := 64

var service: LlmVillagerService = null
var actor_id := ""
var fallback: VillageController = null
var rng := RandomNumberGenerator.new()

var _next_allowed := 0.0
var _needs_decision := true
var _pending_trigger := "initial"
var _seen_speech: Dictionary = {}
var _seen_order: Array[String] = []
var _conversation_replies: Dictionary = {}
var _last_reply_at: Dictionary = {}
var _pending_conversation := ""
var _pending_speaker := ""

func _init(p_service: LlmVillagerService = null, p_actor_id := "") -> void:
	service = p_service
	actor_id = p_actor_id

func setup(seed_value: int, home_cell: Vector3i) -> void:
	rng.seed = seed_value
	fallback = VillageController.new()
	fallback.setup(seed_value, home_cell)
	_next_allowed = 0.0
	_needs_decision = true
	if _pending_trigger == "":
		_pending_trigger = "initial"

func calendar_changed() -> void:
	# A calendar shortcut only invalidates stale observations. It must not
	# itself schedule an external request: the next ordinary idle reconsideration
	# can still ask, subject to the real-time scheduler and cooldown.
	_needs_decision = false
	_pending_trigger = "calendar_changed"

func controller_id() -> String:
	return "llm"

func update(npc: Node, delta: float) -> void:
	var villager := npc as Villager
	if villager == null:
		return
	if service == null or not service.is_available_for(actor_id):
		_run_fallback(villager, delta)
		return
	if service.has_pending(actor_id):
		_apply_pending(villager)
		return
	var now := _now()
	if not _needs_decision or now < _next_allowed:
		_run_fallback(villager, delta)
		return
	if villager.state != Villager.STATE_IDLE or not villager.tasks.current.is_empty():
		return
	var trigger := _pending_trigger if _pending_trigger != "" else "idle"
	_pending_trigger = ""
	var result := service.request_decision(villager, trigger)
	_next_allowed = now + maxf(1.0, service.min_decision_interval)
	if bool(result.get("ok", false)):
		_needs_decision = false
		return
	# A failed dispatch falls back deterministically and retries after the
	# interval. Invalid credentials are reported once through the inspector.
	_needs_decision = true
	_run_fallback(villager, delta)

func on_perception_event(npc: Node, event: Dictionary, directed_at_me: bool) -> void:
	var villager := npc as Villager
	if villager == null or String(event.get("type", "")) != WorldEvent.TYPE_SPEECH:
		return
	var event_id := String(event.get("id", ""))
	if event_id == "" or _seen_speech.has(event_id):
		return
	_remember_speech(event_id)
	var source := String(event.get("source", ""))
	if source == actor_id:
		return
	if not directed_at_me:
		# Villager-to-villager chatter is informational only. This prevents
		# uncontrolled LLM conversation loops. Public player speech can start a
		# decision when the villager is idle.
		if source != PLAYER_ID:
			return
		if villager.state != Villager.STATE_IDLE or not villager.tasks.current.is_empty():
			return
		_needs_decision = true
		_pending_trigger = "player_speech"
		if villager.state == Villager.STATE_IDLE and villager.tasks.current.is_empty():
			_next_allowed = minf(_next_allowed, _now() + 1.0)
		return
	if source != PLAYER_ID:
		var conversation_id := String((event.get("metadata", {}) as Dictionary).get("conversation_id", ""))
		if int(_conversation_replies.get(conversation_id, 0)) >= MAX_CONVERSATION_REPLIES:
			return
		var last := float(_last_reply_at.get(source, -INF))
		if _now() - last < OWN_REPLY_COOLDOWN:
			return
		_pending_conversation = conversation_id
		_pending_speaker = source
	else:
		_pending_conversation = ""
		_pending_speaker = source
	_needs_decision = true
	_pending_trigger = "player_speech" if source == PLAYER_ID else "social_speech"
	# Explicitly addressed speech is prioritised: respond at the next safe
	# opportunity instead of waiting out a full idle interval.
	if villager.state == Villager.STATE_IDLE and villager.tasks.current.is_empty():
		_next_allowed = minf(_next_allowed, _now() + 1.0)

func on_path_failed(_npc: Node, _reason: String) -> void:
	if fallback != null:
		fallback.on_path_failed(_npc, _reason)
	_needs_decision = true
	_pending_trigger = "path_failed"

func on_interaction_finished(npc: Node) -> void:
	if fallback != null:
		fallback.on_interaction_finished(npc)
	_needs_decision = true
	_pending_trigger = "interaction_finished"

func notify_task_outcome(_result: Dictionary) -> void:
	_needs_decision = true
	_pending_trigger = "task_finished"
	_next_allowed = maxf(_next_allowed, _now())

func _apply_pending(npc: Villager) -> void:
	var pending := service.consume_pending(actor_id)
	if pending.is_empty():
		return
	var parsed: Dictionary = pending.get("parsed", {})
	var decision: Dictionary = pending.get("decision", {})
	var trigger := String(pending.get("trigger", ""))
	var action := String(decision.get("action", ""))
	service.acknowledge_events(actor_id, pending.get("event_ids", []))
	var intent := String(decision.get("intent", ""))
	if intent != "":
		service.publish_decision_summary(actor_id, action, intent)

	var reply_target := String(pending.get("reply_target", ""))
	var reply := String(decision.get("reply", ""))
	if reply != "":
		service.speak_for_actor(actor_id, reply, reply_target)

	var execution := {}
	match action:
		"speak":
			var speech_target := String(decision.get("target", ""))
			var result: Dictionary = service.speak_for_actor(actor_id, String(decision.get("text", "")), speech_target)
			execution = {
				"action": "speak",
				"status": "spoken" if bool(result.get("ok", false)) else "failed",
				"reason": String(result.get("error", "")),
			}
			_needs_decision = true
		"wait":
			execution = {"action": "wait", "status": "waited", "reason": ""}
			_needs_decision = true
		"inspect":
			var summary := service.inspect_here(actor_id, String(decision.get("target", "")))
			execution = {"action": "inspect", "status": "inspected", "reason": summary}
			_needs_decision = true
		"continue":
			execution = {"action": "continue", "status": "continued", "reason": ""}
			_needs_decision = true
		_:
			execution = _run_task(npc, parsed.get("request", {}), trigger, action)
			_needs_decision = true
	_next_allowed = _now() + maxf(1.0, service.min_decision_interval)
	_record_reply_turn()
	service.record_execution(actor_id, execution)

func _run_task(npc: Villager, request: Dictionary, trigger: String, action: String) -> Dictionary:
	if request.is_empty():
		return {"action": action, "status": "failed", "reason": "The decision had no task."}
	if not npc.tasks.current.is_empty():
		var maintenance := bool(npc.tasks.current.get("maintenance", false))
		# A directed player instruction may replace ordinary work, but never an
		# authoritative survival task.
		if trigger == "player_speech" and not maintenance:
			npc.cancel_task()
		else:
			return {"action": action, "status": "busy", "reason": "Villager was busy."}
	var result := npc.request_task(request)
	return {
		"action": action,
		"status": String(result.get("status", "")),
		"reason": String(result.get("reason", "")),
		"collected": int(result.get("collected", 0)),
	}

func _record_reply_turn() -> void:
	if _pending_conversation != "":
		_conversation_replies[_pending_conversation] = int(_conversation_replies.get(_pending_conversation, 0)) + 1
	if _pending_speaker != "":
		_last_reply_at[_pending_speaker] = _now()
	_pending_conversation = ""
	_pending_speaker = ""

func _run_fallback(npc: Villager, delta: float) -> void:
	if fallback == null:
		fallback = VillageController.new()
	fallback.update(npc, delta)

func _remember_speech(event_id: String) -> void:
	_seen_speech[event_id] = true
	_seen_order.append(event_id)
	while _seen_order.size() > SEEN_SPEECH_LIMIT:
		var oldest: String = _seen_order.pop_front()
		_seen_speech.erase(oldest)

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0
