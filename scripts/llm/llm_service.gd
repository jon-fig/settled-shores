class_name LlmVillagerService
extends Node
## Owns optional external-AI request state for every villager.
##
## Responsibilities:
##   - provider selection and credential checks (never storing credentials);
##   - request scheduling, budgets, retries and stale-response rejection;
##   - per-actor bounded observation/decision/outcome diagnostics;
##   - controller switching that preserves identity, position, inventory and needs.
##
## Decisions are only *stored* here. The controller applies them through
## VillagerTasks/SocialPipeline on an unpaused gameplay tick.

signal state_changed(npc_id: String)

const HISTORY_LIMIT := LlmConfig.DECISION_HISTORY
const MAX_RETRIES := 2
const MAX_DECISION_TEXT := 2000

var manager: NpcManager = null
var config := LlmConfig.new()
var scheduler := LlmScheduler.new()
var provider: LlmProvider = null
var requests_paused := false
var min_decision_interval := LlmConfig.MIN_DECISION_INTERVAL

var _states: Dictionary = {}
var _requests: Dictionary = {}
var _mock_delayed: Dictionary = {}
var _next_id := 1
var _generation := 1
var _http: LlmHttpClient = null

func setup(p_manager: NpcManager) -> void:
	manager = p_manager
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_http()
	reset_session()

## Applies machine settings without ever copying a credential into config.
func apply_settings(settings: GameSettings) -> void:
	var previous_provider := config.provider
	var previous_model := config.model
	config.load_from_settings(settings)
	_apply_budgets()
	_build_provider()
	if previous_provider != config.provider or previous_model != config.model:
		_invalidate_all("idle")
	if not config.enabled:
		_invalidate_all("idle")

## Test/console entry point. Credentials still come from the environment.
func configure(provider_id: String, model_value: String, p_enabled := false) -> void:
	var previous_provider := config.provider
	var previous_model := config.model
	config.provider = provider_id if LlmConfig.is_provider(provider_id) else LlmConfig.DEFAULT_PROVIDER
	config.model = model_value.strip_edges()
	config.enabled = p_enabled
	_apply_budgets()
	_build_provider()
	if previous_provider != config.provider or previous_model != config.model:
		_invalidate_all("idle")
	if not config.enabled:
		_invalidate_all("idle")

func _apply_budgets() -> void:
	scheduler.max_concurrent = LlmConfig.MAX_CONCURRENT
	scheduler.requests_per_minute = config.requests_per_minute
	scheduler.tokens_per_minute = config.tokens_per_minute
	scheduler.session_token_budget = config.session_token_budget
	min_decision_interval = config.min_decision_interval

func _build_provider() -> void:
	var next_provider: LlmProvider
	match config.provider:
		"nvidia":
			next_provider = NvidiaProvider.new()
		"gemini":
			next_provider = GeminiProvider.new()
		"mock":
			next_provider = MockLlmProvider.new()
		_:
			next_provider = GroqProvider.new()
	next_provider.model = config.model
	next_provider.max_output_tokens = config.max_output_tokens
	provider = next_provider

func _ensure_http() -> LlmHttpClient:
	if _http != null and is_instance_valid(_http):
		return _http
	_http = LlmHttpClient.new()
	_http.name = "LlmHttp"
	add_child(_http)
	_http.completed.connect(_on_http_completed)
	return _http

func is_enabled() -> bool:
	return config.enabled

func is_available_for(actor_id: String) -> bool:
	if not config.enabled or requests_paused or provider == null:
		return false
	if config.validate() != "":
		return false
	var state: Dictionary = _states.get(actor_id, {})
	return not state.is_empty() and String(state.get("controller", "")) == "llm"

func set_enabled(value: bool) -> void:
	config.enabled = value
	if not value:
		_invalidate_all("disabled")
	else:
		_build_provider()

func set_requests_paused(value: bool) -> void:
	requests_paused = value
	for key: String in _states:
		(_states[key] as Dictionary).status = "paused" if value else "idle"

func is_llm_controlled(actor_id: String) -> bool:
	var state: Dictionary = _states.get(actor_id, {})
	return String(state.get("controller", "")) == "llm"

## Switches one villager independently. The actor node and all gameplay state are
## preserved; only the decision layer changes.
func set_controller_mode(villager: Villager, mode: String) -> Dictionary:
	if manager == null or villager == null or not is_instance_valid(villager):
		return {"ok": false, "error": "No villager is available."}
	if manager.get_by_id(villager.npc_id) != villager:
		return {"ok": false, "error": "The villager is not active."}
	var state := _ensure_state(villager.npc_id)
	var wants_llm := mode.to_lower() == "llm"
	if wants_llm:
		if villager.world != null and villager.world.sim_speed > 1:
			return {"ok": false, "error": "Reset sim_speed to 1 before enabling an LLM controller."}
		state.generation = _next_generation()
		state.controller = "llm"
		state.status = "idle"
		state.pending = {}
		state.error = ""
		villager.set_controller(LlmVillagerController.new(self, villager.npc_id))
		state_changed.emit(villager.npc_id)
		return {"ok": true, "error": "", "controller": "llm"}
	state.generation = _next_generation()
	state.controller = "local"
	state.status = "idle"
	state.pending = {}
	state.error = ""
	if villager.controller is LlmVillagerController:
		villager.set_controller(VillageController.new())
	state_changed.emit(villager.npc_id)
	return {"ok": true, "error": "", "controller": "deterministic"}

func has_pending(actor_id: String) -> bool:
	var state: Dictionary = _states.get(actor_id, {})
	return not (state.get("pending", {}) as Dictionary).is_empty()

func consume_pending(actor_id: String) -> Dictionary:
	if requests_paused or (manager != null and manager.world != null and manager.world.simulation_paused):
		return {}
	var state: Dictionary = _states.get(actor_id, {})
	if state.is_empty():
		return {}
	var pending: Dictionary = state.get("pending", {})
	state.pending = {}
	state.status = "executing"
	return pending.duplicate(true)

## Called by the controller for the most recent decision's speech events.
func acknowledge_events(actor_id: String, event_ids: Array) -> void:
	if manager == null:
		return
	var npc: Villager = manager.get_by_id(actor_id)
	if npc == null:
		return
	for event_id: Variant in event_ids:
		npc.inbox.acknowledge(String(event_id))

func acknowledge_event(actor_id: String, event_id: String) -> void:
	acknowledge_events(actor_id, [event_id])

# ---------------------------------------------------------------------------
# Request lifecycle
# ---------------------------------------------------------------------------

## Builds an observation and asks the provider for one decision. Returns
## {ok, request_id, error}. No world state is changed.
func request_decision(npc: Villager, trigger: String) -> Dictionary:
	if manager == null or npc == null or not is_instance_valid(npc):
		return {"ok": false, "error": "No villager is available."}
	var state := _ensure_state(npc.npc_id)
	if state.is_empty() or String(state.controller) != "llm":
		return {"ok": false, "error": "The villager is not using the LLM controller."}
	if requests_paused or (manager.world != null and (manager.world.simulation_paused or manager.world.sim_speed > 1)):
		return {"ok": false, "error": "LLM requests are paused with world simulation."}
	var configuration_error := config.validate()
	if configuration_error != "":
		state.error = configuration_error
		state.status = "blocked"
		return {"ok": false, "error": configuration_error}
	if not state.pending.is_empty():
		return {"ok": false, "error": "A decision is already waiting."}
	if _pending_requests_for(npc.npc_id) > 0:
		return {"ok": false, "error": "A request is already in flight."}

	var builder := LlmObservationBuilder.new(manager, npc, state.memory, state.history)
	var data := builder.build()
	if data.is_empty():
		state.error = "The observation could not be built."
		state.status = "blocked"
		return {"ok": false, "error": state.error}
	var observation_text := builder.render(data)
	_update_memory(state, data)
	state.observation = observation_text
	state.observation_data = data
	state.last_trigger = trigger
	state.status = "deciding"

	var identity := VillagerPersonality.identity(npc.npc_id, npc.display_name)
	var system_prompt := LlmPrompts.system_prompt(config.max_output_tokens)
	var user_prompt := LlmPrompts.user_prompt(identity, observation_text)
	var estimated := LlmConfig.estimate_tokens(system_prompt) + LlmConfig.estimate_tokens(user_prompt) + 24
	var admission := scheduler.can_admit(estimated, config.max_output_tokens)
	if not bool(admission.ok):
		state.error = "Request budget: %s." % String(admission.reason)
		state.status = "scheduler_blocked"
		state.last_rejection = String(admission.reason)
		scheduler.last_rejection = String(admission.reason)
		return {"ok": false, "error": state.error}

	var request := {
		"id": "llm_req_%d" % _next_id,
		"actor_id": npc.npc_id,
		"villager": npc,
		"world": manager.world,
		"generation": int(state.generation),
		"trigger": trigger,
		"created_at": LlmScheduler.now_seconds(),
		"estimated_input": estimated,
		"reserved_output": config.max_output_tokens,
		"system": system_prompt,
		"user": user_prompt,
		"event_ids": _speech_ids(data),
		"reply_target": _first_directed_source(data),
		"retries": 0,
	}
	_next_id += 1
	_requests[request.id] = request
	scheduler.admit(estimated, config.max_output_tokens)
	state.requests = int(state.requests) + 1
	state.last_request_at = float(request.created_at)
	state.last_latency = 0.0
	state.last_error_code = ""
	state.error = ""
	state.status = "pending"
	state_changed.emit(npc.npc_id)
	if provider.is_mock():
		_dispatch_mock(request)
	else:
		_dispatch_http(request)
	return {"ok": true, "request_id": String(request.id), "error": ""}

func _dispatch_http(request: Dictionary) -> void:
	var built := provider.build_request(String(request.system), String(request.user))
	var send_error := _ensure_http().send(
		String(request.id),
		String(built.endpoint),
		built.headers as PackedStringArray,
		String(built.body),
		config.request_timeout
	)
	if send_error != "":
		_complete_request(request, {
			"ok": false, "error": send_error, "code": "transport", "text": "",
			"usage": {"input": 0, "output": 0, "total": 0, "reported": false},
			"retryable": false, "retry_after": 0.0, "status": 0,
		})

func _dispatch_mock(request: Dictionary) -> void:
	var mock := provider as MockLlmProvider
	var result := mock.next_result()
	var delay := maxf(float(result.get("delay", 0.0)), mock.delay_seconds)
	if delay <= 0.0:
		_complete_request(request, result)
		return
	_mock_delayed[String(request.id)] = result
	if is_inside_tree():
		var timer := get_tree().create_timer(delay)
		timer.timeout.connect(_finish_mock.bind(String(request.id)))

## Test/offline hook: delivers every delayed mock result immediately.
func flush_mock() -> void:
	for request_id: String in _mock_delayed.keys().duplicate():
		_finish_mock(request_id)

func _finish_mock(request_id: String) -> void:
	var result: Dictionary = _mock_delayed.get(request_id, {})
	_mock_delayed.erase(request_id)
	var request: Dictionary = _requests.get(request_id, {})
	if request.is_empty() or result.is_empty():
		return
	_complete_request(request, result)

func _on_http_completed(
	request_id: String,
	status: int,
	body: String,
	headers: PackedStringArray,
	error: String
) -> void:
	var request: Dictionary = _requests.get(request_id, {})
	if request.is_empty():
		return
	var result: Dictionary
	if error != "":
		result = {
			"ok": false, "error": error, "code": "transport", "text": "",
			"usage": {"input": 0, "output": 0, "total": 0, "reported": false},
			"retryable": true, "retry_after": 0.0, "status": 0,
		}
	else:
		result = provider.parse_response(status, body, headers)
	_complete_request(request, result)

func _complete_request(request: Dictionary, result: Dictionary) -> void:
	var request_id := String(request.get("id", ""))
	if not _requests.has(request_id):
		return
	_requests.erase(request_id)
	scheduler.release()
	var state: Dictionary = _states.get(String(request.actor_id), {})
	if state.is_empty():
		return
	var now := LlmScheduler.now_seconds()
	var latency := maxf(0.0, now - float(request.created_at))
	state.last_latency = latency
	state.last_status_code = int(result.get("status", 0))

	if _is_stale(request, state):
		state.status = "stale"
		state.error = "Discarded a response for an older controller or world."
		state.stale_discarded = int(state.stale_discarded) + 1
		state_changed.emit(String(request.actor_id))
		return

	var usage: Dictionary = result.get("usage", {})
	var reported := bool(usage.get("reported", false))
	var input_tokens := int(usage.get("input", 0)) if reported else int(request.estimated_input)
	var output_tokens := int(usage.get("output", 0)) if reported else int(request.reserved_output)
	scheduler.record_usage(input_tokens, output_tokens, reported)
	state.last_usage = {
		"input": input_tokens, "output": output_tokens,
		"reasoning": int(usage.get("reasoning", 0)),
		"reasoning_reported": bool(usage.get("reasoning_reported", false)),
		"total": int(usage.get("total", 0)) if reported else input_tokens + output_tokens,
		"reported": reported, "source": "provider" if reported else "estimate",
	}

	if not bool(result.get("ok", false)):
		state.error = String(result.get("error", "The provider request failed."))
		state.last_error_code = String(result.get("code", "error"))
		state.failures = int(state.failures) + 1
		state.status = "error"
		scheduler.record_failure()
		if state.last_error_code == "rate_limit":
			scheduler.record_rate_limit()
		_push_history(state, {
			"action": String(request.get("trigger", "")),
			"status": "failed",
			"reason": state.error,
		})
		_try_retry(request, result)
		state_changed.emit(String(request.actor_id))
		return

	var parsed := LlmDecision.evaluate(String(result.get("text", "")), String(request.actor_id))
	state.decision_text = String(result.get("text", "")).substr(0, MAX_DECISION_TEXT)
	if not bool(parsed.ok):
		state.status = "invalid"
		state.validation = String(parsed.error)
		state.error = String(parsed.error)
		state.failures = int(state.failures) + 1
		scheduler.record_failure()
		_push_history(state, {"action": "invalid", "status": "rejected", "reason": state.validation})
		state_changed.emit(String(request.actor_id))
		return

	state.decision = (parsed.decision as Dictionary).duplicate(true)
	state.last_decision_json = JSON.stringify(parsed.decision).substr(0, 1200)
	state.validation = "ok"
	state.error = ""
	state.status = "decision_ready"
	state.pending = {
		"decision": (parsed.decision as Dictionary).duplicate(true),
		"parsed": parsed.duplicate(true),
		"trigger": String(request.get("trigger", "")),
		"event_ids": (request.get("event_ids", []) as Array).duplicate(),
		"reply_target": String(request.get("reply_target", "")),
		"received_at": now,
	}
	_push_history(state, {
		"action": String(parsed.action),
		"status": "decided",
		"reason": String(parsed.intent),
	})
	state_changed.emit(String(request.actor_id))

func _try_retry(request: Dictionary, result: Dictionary) -> void:
	if not bool(result.get("retryable", false)):
		return
	if int(request.get("retries", 0)) >= MAX_RETRIES:
		return
	var state: Dictionary = _states.get(String(request.actor_id), {})
	if state.is_empty() or String(state.controller) != "llm":
		return
	var after := maxf(float(result.get("retry_after", 0.0)), 1.5 * float(int(request.retries) + 1))
	scheduler.backoff(after)
	if not is_inside_tree():
		_retry_request(request)
		return
	var timer := get_tree().create_timer(after)
	timer.timeout.connect(_retry_request.bind(request))

func _retry_request(request: Dictionary) -> void:
	if not config.enabled or requests_paused or manager == null:
		return
	var state: Dictionary = _states.get(String(request.actor_id), {})
	if state.is_empty() or String(state.controller) != "llm":
		return
	if int(request.generation) != int(state.generation) or _is_stale(request, state):
		return
	if not scheduler.can_admit(int(request.estimated_input), int(request.reserved_output)).ok:
		return
	var retry := request.duplicate(true)
	retry.id = "llm_req_%d" % _next_id
	_next_id += 1
	retry.retries = int(request.retries) + 1
	retry.created_at = LlmScheduler.now_seconds()
	_requests[retry.id] = retry
	scheduler.admit(int(retry.estimated_input), int(retry.reserved_output))
	state.status = "pending"
	state.last_request_at = float(retry.created_at)
	if provider.is_mock():
		_dispatch_mock(retry)
	else:
		_dispatch_http(retry)

func _is_stale(request: Dictionary, state: Dictionary) -> bool:
	if int(request.get("generation", -1)) != int(state.get("generation", -2)):
		return true
	if String(state.get("controller", "")) != "llm":
		return true
	if manager == null or manager.world != request.get("world", null):
		return true
	var villager: Variant = request.get("villager", null)
	if not is_instance_valid(villager):
		return true
	return manager.get_by_id(String(request.get("actor_id", ""))) != villager

func _pending_requests_for(actor_id: String) -> int:
	var count := 0
	for request: Dictionary in _requests.values():
		if String(request.get("actor_id", "")) == actor_id:
			count += 1
	return count

# ---------------------------------------------------------------------------
# Controller-facing reporting
# ---------------------------------------------------------------------------

func speak_for_actor(actor_id: String, text: String, target := "") -> Dictionary:
	if manager == null:
		return {"ok": false, "error": "The social pipeline is not attached."}
	var result: Dictionary = manager.speak(actor_id, text, target)
	if not bool(result.get("ok", false)):
		var state: Dictionary = _states.get(actor_id, {})
		if not state.is_empty():
			state.error = String(result.get("error", "Speech failed."))
	return result

func inspect_here(actor_id: String, _target := "") -> String:
	if manager == null:
		return "Nothing to inspect."
	var npc: Villager = manager.get_by_id(actor_id)
	if npc == null:
		return "Nothing to inspect."
	var state: Dictionary = _states.get(actor_id, {})
	var builder := LlmObservationBuilder.new(manager, npc, state.get("memory", []), state.get("history", []))
	var data := builder.build()
	var lines: Array[String] = []
	for entry: Dictionary in data.get("nearby_resources", []):
		lines.append("%s x%d at %s" % [
			String(entry.get("resource", "")), int(entry.get("count", 0)),
			str(entry.get("nearest", [])),
		])
	var summary := "No surface resources in sight." if lines.is_empty() else "; ".join(lines)
	state.last_inspection = summary
	return summary

func record_execution(actor_id: String, execution: Dictionary) -> void:
	var state: Dictionary = _states.get(actor_id, {})
	if state.is_empty():
		return
	state.execution = execution.duplicate(true)
	state.status = "idle"
	_push_history(state, {
		"action": String(execution.get("action", "")),
		"status": String(execution.get("status", "")),
		"reason": String(execution.get("reason", "")),
		"collected": int(execution.get("collected", 0)),
	})
	state_changed.emit(actor_id)

func on_task_started(villager: Villager, task: Dictionary) -> void:
	if villager == null:
		return
	var state: Dictionary = _states.get(villager.npc_id, {})
	if state.is_empty():
		return
	state.last_task = (task.get("request", {}) as Dictionary).duplicate(true)

func on_task_finished(villager: Villager, result: Dictionary) -> void:
	if villager == null:
		return
	var state: Dictionary = _states.get(villager.npc_id, {})
	if state.is_empty():
		return
	var diagnostics: Dictionary = result.get("diagnostics", {})
	var outcome := {
		"action": String(result.get("action", "")),
		"status": String(result.get("status", "")),
		"reason": String(result.get("reason", "")),
		"collected": int(result.get("collected", 0)),
	}
	# Compact structured failure feedback: enough to distinguish a genuinely
	# absent resource from an inconclusive search, without dumping diagnostics.
	if diagnostics.has("code"):
		outcome["code"] = String(diagnostics.get("code", ""))
		outcome["budget_exhausted"] = bool(diagnostics.get("budget_exhausted", false))
		outcome["area_complete"] = bool(diagnostics.get("area_complete", false))
	if diagnostics.has("memory_assisted"):
		outcome["memory_assisted"] = true
		outcome["memory_source"] = String(diagnostics.get("memory_source", "personal"))
	if result.has("resource"):
		outcome["resource"] = String(result.get("resource", ""))
	state.last_outcome = outcome.duplicate(true)
	state.execution = outcome.duplicate(true)
	state.status = "idle"
	_push_history(state, outcome)
	state_changed.emit(villager.npc_id)
	if villager.controller is LlmVillagerController:
		villager.controller.notify_task_outcome(outcome)

## Publishes only the model's short player-readable intent summary. Hidden
## reasoning and provider response bodies never enter the activity feed.
func publish_decision_summary(actor_id: String, action: String, intent: String) -> void:
	if manager == null or manager.events == null:
		return
	var villager: Villager = manager.get_by_id(actor_id)
	if villager == null:
		return
	var text := "%s decided to %s: %s" % [villager.display_name, action, intent]
	manager.events.publish(WorldEvent.TYPE_WORLD, actor_id, "", text, 0.45, {
		"activity_event_type": "thought",
		"action": action,
	})

func forget_actor(actor_id: String) -> void:
	_states.erase(actor_id)

## Clears all per-actor session state and in-flight requests but keeps the
## machine-level provider configuration.
func calendar_changed() -> void:
	# A pending decision may describe yesterday's crop. Drop that decision,
	# retaining the scheduler's real-time windows and each actor's cooldown.
	_invalidate_all("idle")
	for npc: Villager in manager.npcs:
		if npc.controller is LlmVillagerController:
			npc.controller.calendar_changed()

func reset_session() -> void:
	for state: Dictionary in _states.values():
		state.generation = _next_generation()
	_states.clear()
	_requests.clear()
	_mock_delayed.clear()
	scheduler.reset()
	requests_paused = false
	if _http != null and is_instance_valid(_http):
		_http.cancel_all()

func _invalidate_all(status: String) -> void:
	for state: Dictionary in _states.values():
		state.generation = _next_generation()
		state.pending = {}
		state.status = status
	_requests.clear()
	_mock_delayed.clear()
	scheduler.active = 0
	if _http != null and is_instance_valid(_http):
		_http.cancel_all()

func _ensure_state(actor_id: String) -> Dictionary:
	if not _states.has(actor_id):
		_states[actor_id] = {
			"actor_id": actor_id,
			"controller": "local",
			"generation": _next_generation(),
			"status": "idle",
			"requests": 0,
			"failures": 0,
			"stale_discarded": 0,
			"last_request_at": -INF,
			"last_latency": 0.0,
			"last_trigger": "",
			"observation": "",
			"observation_data": {},
			"decision_text": "",
			"decision": {},
			"last_decision_json": "",
			"validation": "",
			"execution": {},
			"last_outcome": {},
			"last_usage": {},
			"last_error_code": "",
			"error": "",
			"last_rejection": "",
			"pending": {},
			"memory": [],
			"history": [],
			"last_inspection": "",
		}
	return _states[actor_id]

func _next_generation() -> int:
	_generation += 1
	return _generation

func _push_history(state: Dictionary, entry: Dictionary) -> void:
	var history: Array = state.get("history", [])
	history.push_front(entry.duplicate(true))
	while history.size() > HISTORY_LIMIT:
		history.pop_back()
	state.history = history

func _update_memory(state: Dictionary, data: Dictionary) -> void:
	var memory: Array = state.get("memory", [])
	for entry: Dictionary in data.get("nearby_resources", []):
		var position: Array = entry.get("nearest", [])
		if position.size() != 3:
			continue
		var resource := String(entry.get("resource", ""))
		var cell := Vector3i(int(position[0]), int(position[1]), int(position[2]))
		var kept: Array = []
		for old: Dictionary in memory:
			var pos: Array = old.get("position", [])
			if pos.size() != 3:
				continue
			var old_cell := Vector3i(int(pos[0]), int(pos[1]), int(pos[2]))
			if String(old.get("resource", "")) == resource and (old_cell - cell).length_squared() <= 1:
				continue
			kept.append(old)
		kept.push_front({"resource": resource, "position": position.duplicate()})
		memory = kept
	while memory.size() > LlmObservationBuilder.MAX_MEMORY:
		memory.pop_back()
	state.memory = memory

func _speech_ids(data: Dictionary) -> Array:
	var ids: Array = []
	for entry: Dictionary in data.get("speech", []):
		ids.append(String(entry.get("id", "")))
	return ids

func _first_directed_source(data: Dictionary) -> String:
	for entry: Dictionary in data.get("speech", []):
		if bool(entry.get("directed", false)):
			return String(entry.get("source", ""))
	return ""

# ---------------------------------------------------------------------------
# Diagnostics
# ---------------------------------------------------------------------------

func state_for(actor_id: String) -> Dictionary:
	return (_states.get(actor_id, {}) as Dictionary).duplicate(true)

func pending_request_count() -> int:
	return _requests.size()

func inspector_report(npc_id: String) -> String:
	if manager == null:
		return "Error: no game session is running."
	var villager: Villager = manager.get_by_id(npc_id)
	if villager == null:
		return "Error: unknown villager ID. Use npcs to list IDs."
	var state: Dictionary = _states.get(villager.npc_id, {})
	if state.is_empty():
		return "%s (%s): deterministic controller; no LLM state." % [villager.display_name, villager.npc_id]
	var usage: Dictionary = state.get("last_usage", {})
	var stats := scheduler.snapshot()
	var task: Dictionary = villager.tasks.current
	var lines: Array[String] = [
		"ID: %s   Name: %s   Controller: %s" % [
			villager.npc_id, villager.display_name,
			"llm" if String(state.controller) == "llm" else "deterministic",
		],
		"Provider: %s   Model: %s   Credential: %s" % [
			config.provider, config.model if config.model != "" else "(not set)",
			LlmConfig.credential_status(config.provider),
		],
		"Global AI: %s   Paused: %s   Status: %s   Trigger: %s" % [
			str(config.enabled), str(requests_paused), String(state.status), String(state.last_trigger),
		],
		"Queue: %d active, next slot %s   Budget: %s" % [
			int(stats.active), String(stats.last_rejection) if String(stats.last_rejection) != "" else "ready",
			str(stats.last_rejection) if String(stats.last_rejection) != "" else "ok",
		],
		"Requests: %d   Failures: %d   Stale discarded: %d   Latency: %.2fs" % [
			int(state.requests), int(state.failures), int(state.stale_discarded), float(state.last_latency),
		],
		"Task: %s   Last outcome: %s" % [
			JSON.stringify(task.get("request", {})) if not task.is_empty() else "(idle)",
			JSON.stringify(state.last_outcome),
		],
		"Tokens: estimated %d/%d   reported %d/%d" % [
			int(stats.estimated_input_tokens), int(stats.estimated_output_tokens),
			int(stats.reported_input_tokens), int(stats.reported_output_tokens),
		],
		"Last usage: input %d, output %d, reasoning %s, total %d" % [
			int(usage.get("input", 0)), int(usage.get("output", 0)),
			str(int(usage.get("reasoning", 0))) if bool(usage.get("reasoning_reported", false)) else "not reported",
			int(usage.get("total", 0)),
		],
		"Usage source: %s   Error: %s" % [
			String(usage.get("source", "none")),
			String(state.error) if String(state.error) != "" else "(none)",
		],
		"Validation: %s   Execution: %s" % [
			String(state.validation) if String(state.validation) != "" else "(none)",
			JSON.stringify(state.execution),
		],
		"Latest observation: %s" % String(state.observation).substr(0, 1500),
		"Latest decision: %s" % String(state.last_decision_json) if String(state.last_decision_json) != "" else "Latest decision: (none)",
	]
	return "\n".join(lines)

func stats_report() -> String:
	var stats := scheduler.snapshot()
	var lines: Array[String] = [
		"LLM requests: %d total, %d failed, %d rate-limited, %d active" % [
			int(stats.total_requests), int(stats.total_failures), int(stats.rate_limit_events), int(stats.active),
		],
		"Rate: %d/%d requests/min   %d/%d tokens/min" % [
			int(stats.requests_last_minute), int(stats.requests_per_minute),
			int(stats.tokens_last_minute), int(stats.tokens_per_minute),
		],
		"Session tokens: %d%s" % [
			int(stats.session_tokens),
			" (budget %d)" % int(stats.session_token_budget) if int(stats.session_token_budget) > 0 else " (no budget)",
		],
		"Estimated input/output: %d/%d   reported input/output: %d/%d" % [
			int(stats.estimated_input_tokens), int(stats.estimated_output_tokens),
			int(stats.reported_input_tokens), int(stats.reported_output_tokens),
		],
		"Provider: %s   Model: %s   Enabled: %s   Paused: %s" % [
			config.provider, config.model if config.model != "" else "(not set)",
			str(config.enabled), str(requests_paused),
		],
	]
	for actor_id: String in _states:
		var state: Dictionary = _states[actor_id]
		lines.append("  %-8s controller=%s status=%s requests=%d failures=%d" % [
			actor_id, String(state.controller), String(state.status),
			int(state.requests), int(state.failures),
		])
	return "\n".join(lines)
