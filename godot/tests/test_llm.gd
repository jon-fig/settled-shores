extends RefCounted
## Milestone 6.0: provider configuration, observation restrictions, decision
## validation, scheduling, controller switching, speech gating, stale responses,
## save/load and offline fallback.

func run(tf: TestFramework) -> void:
	_provider_configuration(tf)
	_settings_roundtrip(tf)
	_scheduler_budgets(tf)
	_decision_validation(tf)
	_npc_dropping(tf)
	_npc_trading(tf)
	_personalities(tf)
	_observations(tf)
	_controller_switching(tf)
	_player_speech_and_loops(tf)
	_stale_responses(tf)
	_save_and_offline(tf)
	_calendar_does_not_request(tf)

func _calendar_does_not_request(tf: TestFramework) -> void:
	tf.begin_suite("LLM calendar safety")
	var setup := _manager_with_player(["vlg_1"])
	var manager: NpcManager = setup.manager
	manager.llm.configure("mock", "mock-model", true)
	manager.set_controller_mode("vlg_1", "llm")
	var ada: Villager = manager.get_by_id("vlg_1")
	var controller := ada.controller as LlmVillagerController
	controller._needs_decision = false
	var before := int(manager.llm.state_for("vlg_1").requests)
	manager.llm.calendar_changed()
	controller.calendar_changed()
	controller.update(ada, 0.0)
	tf.equal(int(manager.llm.state_for("vlg_1").requests), before,
		"a calendar jump invalidates state but starts no external request")
	tf.check(not controller._needs_decision, "calendar invalidation does not schedule a decision")
	_cleanup(setup)

func _provider_configuration(tf: TestFramework) -> void:
	tf.begin_suite("LLM provider configuration")
	var groq := GroqProvider.new()
	groq.model = "test-model"
	tf.equal(groq.endpoint(), "https://api.groq.com/openai/v1/chat/completions", "Groq uses its OpenAI-compatible endpoint")
	var nvidia := NvidiaProvider.new()
	nvidia.model = "test-model"
	tf.equal(nvidia.endpoint(), "https://integrate.api.nvidia.com/v1/chat/completions", "NVIDIA uses its NIM endpoint")
	tf.equal(LlmConfig.env_var_for("groq"), "GROQ_API_KEY", "Groq reads its documented environment variable")
	tf.equal(LlmConfig.env_var_for("nvidia"), "NVIDIA_API_KEY", "NVIDIA reads its documented environment variable")

	var body := groq.build_body(groq.build_messages("system", "observation"))
	tf.equal(body.model, "test-model", "the model identifier is configurable")
	tf.check(not body.has("response_format"), "structured-output mode is not assumed")
	tf.equal(body.max_tokens, groq.max_output_tokens, "the output budget is sent explicitly")

	var payload := {
		"choices": [{"message": {"content": "{\"action\":\"wait\"}"}}],
		"usage": {"prompt_tokens": 120, "completion_tokens": 12, "total_tokens": 132},
	}
	var parsed := groq.parse_response(200, JSON.stringify(payload))
	tf.check(bool(parsed.ok), "a valid OpenAI-compatible response is accepted")
	tf.equal(parsed.text, "{\"action\":\"wait\"}", "the assistant content is preserved")
	tf.check(bool(parsed.usage.reported), "provider usage is marked as reported")
	tf.equal(parsed.usage.input, 120, "reported input tokens are parsed")
	var limited := groq.parse_response(429, "{}", PackedStringArray(["Retry-After: 3"]))
	tf.check(not bool(limited.ok) and bool(limited.retryable), "HTTP 429 is retryable")
	tf.equal(limited.code, "rate_limit", "HTTP 429 is classified as a rate limit")
	tf.check(float(limited.retry_after) >= 3.0, "Retry-After is honoured")
	var unauthorized := groq.parse_response(401, "{}")
	tf.check(not bool(unauthorized.retryable), "invalid credentials are not retried")
	tf.equal(unauthorized.code, "credentials", "HTTP 401 is classified as a credential failure")
	tf.equal(groq.parse_response(200, "not json").code, "malformed", "malformed provider JSON is rejected")
	tf.equal(LlmProvider.extract_json("```json\n{\"action\":\"wait\"}\n```"), "{\"action\":\"wait\"}", "code fences are tolerated")

	OS.set_environment("GROQ_API_KEY", "sk-test-secret-value")
	var config := LlmConfig.new()
	config.provider = "groq"
	config.model = "test-model"
	config.enabled = true
	var safe := JSON.stringify(config.describe())
	tf.check(not safe.contains("sk-test-secret-value"), "configuration diagnostics never expose the secret")
	tf.check(config.credential_status("groq") != "sk-test-secret-value", "credential status reports availability only")
	tf.equal(LlmProvider.redact_secret("Bearer sk-test-secret-value", "sk-test-secret-value"), "Bearer [redacted]", "diagnostic text can be redacted")
	tf.check(config.validate() == "", "a configured provider and credential validate")
	config.model = ""
	tf.check(config.validate().contains("model"), "a missing model identifier is rejected")
	OS.set_environment("GROQ_API_KEY", "")

func _settings_roundtrip(tf: TestFramework) -> void:
	tf.begin_suite("LLM machine settings")
	var path := "user://test_llm_settings_%d.cfg" % OS.get_process_id()
	var settings := GameSettings.new(path)
	tf.equal(settings.ai_enabled, false, "external AI defaults to disabled")
	tf.equal(settings.ai_provider, "groq", "the provider has a valid default")
	settings.set_ai_provider("nvidia")
	settings.set_ai_model("test/deepseek-model")
	settings.set_ai_enabled(true)
	settings.set_ai_budget("max_output_tokens", 512)
	settings.set_ai_budget("requests_per_minute", 20)
	settings.set_ai_budget("session_token_budget", 5000)
	var reloaded := GameSettings.new(path)
	tf.equal(reloaded.load_settings(), "", "AI settings reload cleanly")
	tf.equal(reloaded.ai_provider, "nvidia", "provider selection persists")
	tf.equal(reloaded.ai_model, "test/deepseek-model", "model identifier persists")
	tf.check(reloaded.ai_enabled, "global enable persists")
	tf.equal(reloaded.ai_max_output_tokens, 512, "output budget persists")
	tf.equal(reloaded.ai_requests_per_minute, 20, "request budget persists")
	tf.equal(reloaded.ai_session_token_budget, 5000, "session budget persists")
	tf.check(not FileAccess.get_file_as_string(path).contains("API_KEY"), "settings never contain credential fields")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

func _scheduler_budgets(tf: TestFramework) -> void:
	tf.begin_suite("LLM request scheduler")
	var scheduler := LlmScheduler.new()
	scheduler.max_concurrent = 1
	scheduler.requests_per_minute = 2
	scheduler.tokens_per_minute = 2000
	tf.check(bool(scheduler.can_admit(100, 100, 0.0).ok), "the first request fits the budget")
	scheduler.admit(100, 100, 0.0)
	tf.check(not bool(scheduler.can_admit(100, 100, 0.0).ok), "concurrency is limited to one request")
	tf.equal(scheduler.can_admit(100, 100, 0.0).reason, "BUSY", "the rejection identifies concurrency")
	scheduler.release()
	scheduler.admit(100, 100, 1.0)
	scheduler.release()
	tf.equal(scheduler.can_admit(100, 100, 2.0).reason, "REQUESTS_PER_MINUTE", "the per-minute request budget is enforced")
	scheduler = LlmScheduler.new()
	scheduler.tokens_per_minute = 400
	scheduler.requests_per_minute = 10
	tf.equal(scheduler.can_admit(300, 200, 0.0).reason, "TOKENS_PER_MINUTE", "reserved output is charged before dispatch")
	scheduler.session_token_budget = 250
	tf.equal(scheduler.can_admit(100, 200, 0.0).reason, "SESSION_BUDGET", "the optional session budget is enforced")
	scheduler = LlmScheduler.new()
	scheduler.admit(100, 50, 0.0)
	scheduler.release()
	scheduler.record_usage(90, 20, true, 0.0)
	var snapshot := scheduler.snapshot()
	tf.equal(snapshot.reported_input_tokens, 90, "provider-reported input is tracked separately")
	tf.equal(snapshot.estimated_input_tokens, 100, "estimated input remains distinguishable")
	scheduler.record_rate_limit()
	tf.equal(int(scheduler.snapshot().rate_limit_events), 1, "rate-limit events are counted in diagnostics")
	scheduler.backoff(5.0, 1.0)
	tf.equal(scheduler.can_admit(10, 10, 2.0).reason, "BACKOFF", "backoff blocks dispatch")
	tf.check(bool(scheduler.can_admit(10, 10, 7.0).ok), "dispatch resumes after backoff")
	var mock := MockLlmProvider.new()
	mock.enqueue_decision({"action": "wait"})
	mock.enqueue_raw("not json")
	mock.enqueue_error("simulated", "server", 500, true)
	mock.enqueue_decision({"action": "eat"}, 2.5)
	tf.check(bool(mock.next_result().ok), "mock decisions are returned")
	tf.equal(mock.next_result().text, "not json", "mock malformed text is returned verbatim")
	tf.check(not bool(mock.next_result().ok), "mock provider errors are scripted")
	var delayed := mock.next_result()
	tf.check(bool(delayed.ok) and float(delayed.delay) == 2.5, "mock delayed responses carry their delay")

func _decision_validation(tf: TestFramework) -> void:
	tf.begin_suite("LLM decision validation")
	var gather := LlmDecision.evaluate("{\"action\":\"gather\",\"resource\":\"wood\",\"quantity\":3,\"intent\":\"Collect wood.\"}", "vlg_1")
	tf.check(bool(gather.ok), "a valid gather decision is accepted")
	tf.equal(gather.request.action, "gather", "gather maps to the existing task contract")
	tf.equal(gather.request.quantity, 3, "quantity is validated and preserved")
	tf.equal(gather.intent, "Collect wood.", "the optional intent is preserved")
	var craft := LlmDecision.evaluate("{\"action\":\"craft\",\"recipe\":\"plank\",\"quantity\":2}", "vlg_1")
	tf.check(bool(craft.ok) and craft.request.recipe == "plank", "a valid craft decision maps to a recipe")
	for utility: String in ["torch", "wooden_bowl", "bucket_empty", "campfire"]:
		var utility_decision := LlmDecision.evaluate(JSON.stringify({"action":"craft", "recipe":utility}), "vlg_1")
		tf.check(bool(utility_decision.ok) and utility_decision.request.get("recipe") == utility,
			"LLM can select utility recipe " + utility)
	var gift := LlmDecision.evaluate(JSON.stringify({"action":"give_item", "target_villager":"vlg_2",
		"item_id":"food", "count":2, "reason":"You need this."}), "vlg_1")
	tf.check(bool(gift.ok) and gift.request.get("action") == "give_item" and gift.request.get("target_villager") == "vlg_2",
		"LLM item gift maps to the validated NPC task")
	var barter := LlmDecision.evaluate(JSON.stringify({"action":"give_item", "target_villager":"vlg_2",
		"item_id":"log", "count":1, "requested_item":"stone"}), "vlg_1")
	tf.check(bool(barter.ok) and barter.request.get("requested_item") == "stone",
		"LLM item trade preserves requested return item")
	var catalog := JSON.stringify(LlmPrompts.action_catalog())
	for utility: String in ["torch", "wooden_bowl", "bucket_empty", "campfire"]:
		tf.check(catalog.contains(utility), "LLM action catalog exposes " + utility)
	tf.check(catalog.contains("give_item"), "LLM action catalog exposes NPC item giving")
	var move := LlmDecision.evaluate("{\"action\":\"move\",\"destination\":[8,11,8]}", "vlg_1")
	tf.check(bool(move.ok) and move.request.destination == [8, 11, 8], "a valid move maps to a standing cell")
	var speak := LlmDecision.evaluate("{\"action\":\"speak\",\"text\":\"Morning.\",\"target\":\"player\"}", "vlg_1")
	tf.check(bool(speak.ok) and speak.decision.target == "player", "speech can target the player")
	tf.check(bool(LlmDecision.evaluate("{\"action\":\"wait\",\"intent\":\"Hold position.\"}", "vlg_1").ok), "wait is a valid action")
	tf.check(bool(LlmDecision.evaluate("{\"action\":\"continue\"}", "vlg_1").ok), "continue is a valid action")
	tf.check(bool(LlmDecision.evaluate("```json\n{\"action\":\"rest\"}\n```", "vlg_1").ok), "fenced JSON decisions are accepted")

	var cases := {
		"malformed JSON": "not json",
		"unknown action": "{\"action\":\"fly\"}",
		"unknown resource": "{\"action\":\"gather\",\"resource\":\"gold\"}",
		"zero quantity": "{\"action\":\"gather\",\"resource\":\"wood\",\"quantity\":0}",
		"excessive quantity": "{\"action\":\"gather\",\"resource\":\"wood\",\"quantity\":99}",
		"unknown recipe": "{\"action\":\"craft\",\"recipe\":\"rocket\"}",
		"wrong argument": "{\"action\":\"gather\",\"recipe\":\"plank\"}",
		"unknown field": "{\"action\":\"wait\",\"command\":\"give log\"}",
		"bad destination": "{\"action\":\"move\",\"destination\":[1,2]}",
		"negative destination": "{\"action\":\"move\",\"destination\":[-1,2,3]}",
		"empty speech": "{\"action\":\"speak\",\"text\":\"  \"}",
		"control character": "{\"action\":\"speak\",\"text\":\"bad\\u0007text\"}",
		"overlong reply": "{\"action\":\"wait\",\"reply\":\"%s\"}" % "x".repeat(SocialPipeline.MAX_SPEECH_LENGTH + 1),
	}
	for label: String in cases:
		tf.check(not bool(LlmDecision.evaluate(cases[label], "vlg_1").ok), "%s is rejected" % label)

func _npc_dropping(tf: TestFramework) -> void:
	tf.begin_suite("LLM-exclusive world item dropping")
	tf.check(JSON.stringify(LlmPrompts.action_catalog()).contains("drop_item"), "LLM catalog advertises drop_item")
	var decision := LlmDecision.evaluate('{"action":"drop_item","item_id":"log","count":2,"reason":"Spare wood"}', "vlg_1")
	tf.check(bool(decision.ok) and decision.request.get("count") == 2, "LLM drop decision maps item count and reason")
	for count: Variant in [0, -1, 1.5, 32769]:
		tf.check(not bool(LlmDecision.evaluate(JSON.stringify({"action":"drop_item", "item_id":"log", "count":count}), "vlg_1").ok), "invalid drop count rejected: " + str(count))
	tf.check(not bool(LlmDecision.evaluate('{"action":"drop_item","item_id":"missing","count":1}', "vlg_1").ok), "unknown drop item rejected")
	var setup := _manager_with_villagers(["vlg_1"])
	var manager: NpcManager = setup.manager
	var world: VoxelWorld = setup.world
	manager.name = "NpcManager"
	world.add_child(manager)
	var ada: Villager = manager.get_by_id("vlg_1")
	ada.position = world.spawn_position
	ada.survival.inventory.add("log", 3)
	tf.equal(ada.request_task(decision.request).status, "failed", "deterministic actor cannot initiate item dropping")
	ada.set_controller(LlmVillagerController.new(manager.llm, ada.npc_id))
	var events: Array[Dictionary] = []
	manager.events.published.connect(func(event: Dictionary) -> void: events.append(event))
	var path := RecordingPaths.recording_dir().path_join("test_drop_state_%d.jsonl" % OS.get_process_id())
	var logger := NpcStateLogger.new()
	logger.start(path)
	logger.tick(manager)
	tf.equal(ada.request_task(decision.request).status, "pending", "LLM item drop is accepted")
	ada.tasks.tick(ada, 0.1)
	tf.equal(ada.survival.inventory.count("log"), 1, "LLM drop debits exact carried count")
	tf.check(world.drops.size() == 1 and world.drops.values()[0].get_meta("count") == 2, "LLM drop produces authoritative world pile")
	tf.equal(ada.tasks.last_result.get("status"), "completed", "LLM drop task completes")
	var drops := events.filter(func(event: Dictionary) -> bool: return event.get("metadata", {}).get("activity_event_type") == "drop")
	tf.check(drops.size() == 1 and drops[0].metadata.get("item_id") == "log", "drop publishes structured activity event")
	logger.tick(manager)
	logger.close()
	var lines := FileAccess.get_file_as_string(path).strip_edges().split("\n")
	tf.equal(lines.size(), 2, "changed inventory triggers a snapshot before the regular interval")
	var state: Dictionary = JSON.parse_string(lines[-1])
	tf.equal(state.inventory.get("log"), 1, "NPC state log reflects dropped inventory immediately")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var log_main: Node = load("res://scripts/main.gd").new()
	log_main.npc_manager = manager
	log_main.activity_logger = ActivityEventLogger.new()
	log_main.activity_logger.start(path, world.clock)
	if not drops.is_empty():
		log_main._log_world_activity(drops[0], ada)
	log_main.activity_logger.close()
	var activity: Variant = JSON.parse_string(FileAccess.get_file_as_string(path).strip_edges())
	tf.check(activity is Dictionary and activity.get("event_type") == "drop" and activity.get("actor_id") == ada.npc_id
		and activity.get("metadata", {}).get("count") == 2, "activity log maps drop actor, event type and item count")
	log_main.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	ada.request_task({"action":"drop_item", "item_id":"log", "count":2})
	ada.tasks.tick(ada, 0.1)
	tf.check(ada.tasks.last_result.get("status") == "failed" and ada.survival.inventory.count("log") == 1,
		"execution rejects unavailable amount without losing inventory")
	_cleanup(setup)

func _npc_trading(tf: TestFramework) -> void:
	tf.begin_suite("LLM-exclusive NPC trading")
	var setup := _manager_with_villagers(["vlg_1", "vlg_2"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("vlg_1")
	var milo: Villager = manager.get_by_id("vlg_2")
	manager.name = "NpcManager"
	(setup.world as VoxelWorld).add_child(manager)
	ada.position = Vector3(2.5, 11.0, 8.0)
	milo.position = Vector3(9.5, 11.0, 8.0)
	ada.set_controller(LlmVillagerController.new(manager.llm, ada.npc_id))
	ada.survival.inventory.add("log", 2)
	milo.survival.inventory.add("stone", 1)
	var request := {"action":"give_item", "target_villager":"vlg_2", "item_id":"log", "count":1,
		"requested_item":"stone", "trade_reason":"Trade spare materials."}
	var refused := VillagerTasks.new().submit(milo, {"action":"give_item", "target_villager":"vlg_1", "item_id":"stone", "count":1})
	tf.equal(refused.status, "failed", "deterministic villagers cannot initiate unsolicited trades")
	var events: Array[Dictionary] = []
	manager.events.published.connect(func(event: Dictionary) -> void: events.append(event))
	tf.equal(ada.request_task(request).status, "pending", "LLM-directed recipient trade is accepted")
	ada.tasks.tick(ada, 0.1)
	tf.equal([ada.survival.inventory.count("log"), milo.survival.inventory.count("log")], [2, 0],
		"items stay put while the recipient is outside giving range")
	ada.position = milo.position + Vector3(1.0, 0.0, 0.0)
	ada.tasks.tick(ada, 0.1)
	tf.equal([ada.survival.inventory.count("log"), milo.survival.inventory.count("log")], [1, 1],
		"nearby trade transfers offered items only when task executes")
	tf.equal([ada.survival.inventory.count("stone"), milo.survival.inventory.count("stone")], [1, 0],
		"barter transaction exchanges the requested item atomically")
	tf.equal(ada.tasks.last_result.get("status"), "completed", "valid nearby trade completes")
	var trade_event := events.filter(func(event: Dictionary) -> bool:
		return String(event.get("metadata", {}).get("activity_event_type", "")) == "trade")
	tf.check(not trade_event.is_empty() and String(trade_event[0].text).contains("traded"),
		"successful trade publishes an activity-feed event")
	_cleanup(setup)

func _personalities(tf: TestFramework) -> void:
	tf.begin_suite("Villager identities")
	var ids := ["vlg_1", "vlg_2", "vlg_3", "vlg_4", "vlg_5", "vlg_6", "vlg_7", "vlg_8"]
	var names := ["Ada", "Milo", "Tess", "Juno", "Bram", "Ivy", "Sol", "Leo"]
	var seen := {}
	for index in range(ids.size()):
		var identity := VillagerPersonality.identity(ids[index], names[index])
		tf.check(identity.contains(names[index]), "%s has an identity prompt" % names[index])
		tf.check(identity.length() <= 220, "%s's identity stays concise" % names[index])
		tf.check(not seen.has(identity), "%s's identity is distinct" % names[index])
		seen[identity] = true
	tf.check(VillagerPersonality.identity("vlg_9", "Nia").contains("Nia"), "an unknown identity falls back with its name")

func _observations(tf: TestFramework) -> void:
	tf.begin_suite("LLM observation restrictions")
	var setup := _manager_with_villagers(["vlg_1", "vlg_2"])
	var manager: NpcManager = setup.manager
	var world: VoxelWorld = setup.world
	var ada: Villager = manager.get_by_id("vlg_1")
	var milo: Villager = manager.get_by_id("vlg_2")
	ada.position = Vector3(8.5, 11.0, 8.5)
	milo.position = Vector3(6.5, 11.0, 8.5)
	world.set_block(Vector3i(8, 11, 8), Blocks.WOOD)
	world.set_block(Vector3i(8, 12, 8), Blocks.WOOD)
	world.set_block(Vector3i(9, 11, 8), Blocks.BUSH)
	world.set_block(Vector3i(10, 11, 8), Blocks.FLOW_FIRST)
	world.set_block(Vector3i(8, 5, 8), Blocks.STONE)
	manager.social.speech_cooldown_seconds = 0.0
	manager.speak("vlg_2", "The spring is east.", "vlg_1")
	milo.survival.inventory.add("stone", 7)

	var builder := LlmObservationBuilder.new(manager, ada)
	var observation := builder.build()
	var text := builder.render(observation)
	tf.check(not observation.is_empty(), "an observation is built")
	tf.check(text.length() <= LlmObservationBuilder.MAX_TEXT_CHARS, "the observation stays within its text budget")
	tf.check(observation.has("needs") and observation.has("activity") and observation.has("inventory"), "core survival and activity state is present")
	tf.check(int(observation.inventory[0].count) > 0, "the actor's own inventory is included")
	var nearby: Array = observation.nearby_villagers
	tf.equal(nearby.size(), 1, "nearby villagers inside the perception radius are visible")
	tf.check(not (nearby[0] as Dictionary).has("inventory"), "other villagers' inventories are never exposed")
	tf.check(not text.contains("\"stone\":7"), "hidden inventories do not leak into the prompt")
	var farm: Dictionary = observation.farm
	tf.check(farm.tillable is Array, "tillable farmland is a list of cells, not one coordinate")
	tf.check(farm.has("planting_materials") and farm.has("tools"), "farming observations expose materials and tools compactly")
	var resources := {}
	for entry: Dictionary in observation.nearby_resources:
		resources[String(entry.resource)] = entry
	tf.check(resources.has("wood"), "visible wood is observed")
	tf.check(resources.has("food"), "visible food is observed")
	tf.check(resources.has("water"), "visible water is observed")
	tf.check(not resources.has("stone"), "underground stone is not exposed")
	tf.check(int(resources.wood.count) >= 1, "resource counts are compact aggregates")
	var speech: Array = observation.speech
	tf.check(speech.size() >= 1 and bool(speech[0].directed), "directed speech is prioritised in observations")
	tf.check(String(speech[0].source) == "vlg_2", "speech observations carry the speaker id")

	milo.position = Vector3(0.0, 11.0, 0.0)
	var far := builder.build()
	tf.equal((far.nearby_villagers as Array).size(), 0, "distant villagers are not perceived")
	_cleanup(setup)

func _controller_switching(tf: TestFramework) -> void:
	tf.begin_suite("Per-villager controller switching")
	var setup := _manager_with_villagers(["vlg_1", "vlg_2", "vlg_3"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("vlg_1")
	tf.equal(ada.controller.controller_id(), "village", "villagers start deterministic")
	tf.check(not manager.llm.is_llm_controlled("vlg_1"), "no villager starts on the LLM controller")
	ada.survival.needs.energy = 42.0
	ada.survival.inventory.add("log", 2)
	var position := ada.get_world_position()
	var logs := ada.survival.inventory.count("log")

	manager.llm.configure("mock", "mock-model", true)
	manager.llm.min_decision_interval = 0.0
	tf.check(bool(manager.set_controller_mode("vlg_1", "llm").ok), "Ada can switch to the LLM controller")
	tf.equal(ada.controller.controller_id(), "llm", "Ada reports the LLM controller")
	tf.equal(ada.get_world_position(), position, "switching preserves position")
	tf.equal(ada.survival.inventory.count("log"), logs, "switching preserves inventory")
	tf.check(is_equal_approx(float(ada.survival.needs.energy), 42.0), "switching preserves needs")
	tf.equal(manager.get_by_id("vlg_2").controller.controller_id(), "village", "other villagers stay deterministic")

	var mock := manager.llm.provider as MockLlmProvider
	mock.enqueue_decision({"action": "gather", "resource": "wood", "quantity": 1, "intent": "Collect wood."})
	var controller := ada.controller as LlmVillagerController
	controller.update(ada, 0.0)
	tf.check(manager.llm.has_pending("vlg_1"), "the mock decision is validated and held for the controller")
	controller.update(ada, 0.0)
	tf.equal(ada.tasks.current.request.action, "gather", "the controller submits the existing gather task")
	var active := ada.tasks.current.duplicate(true)
	tf.check(bool(manager.set_controller_mode("vlg_1", "local").ok), "Ada can return to deterministic control")
	tf.equal(ada.controller.controller_id(), "village", "deterministic control is restored")
	tf.equal(ada.tasks.current, active, "switching mid-task leaves the existing task running")

	var invalid_setup := _manager_with_villagers(["vlg_1"])
	var invalid_manager: NpcManager = invalid_setup.manager
	var invalid_ada: Villager = invalid_manager.get_by_id("vlg_1")
	invalid_manager.llm.configure("mock", "mock-model", true)
	invalid_manager.llm.min_decision_interval = 0.0
	(invalid_manager.llm.provider as MockLlmProvider).enqueue_raw("{\"action\":\"gather\",\"resource\":\"gold\"}")
	invalid_manager.set_controller_mode("vlg_1", "llm")
	var invalid_controller := invalid_ada.controller as LlmVillagerController
	invalid_controller.update(invalid_ada, 0.0)
	tf.check(not invalid_manager.llm.has_pending("vlg_1"), "an invalid decision is not held for execution")
	tf.equal(String(invalid_manager.llm.state_for("vlg_1").status), "invalid", "invalid output is reported")
	tf.check(invalid_ada.tasks.current.is_empty(), "invalid output cannot start a task")
	_cleanup(invalid_setup)
	_cleanup(setup)

func _player_speech_and_loops(tf: TestFramework) -> void:
	tf.begin_suite("LLM villager speech handling")
	var setup := _manager_with_villagers(["vlg_1", "vlg_2"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("vlg_1")
	var milo: Villager = manager.get_by_id("vlg_2")
	ada.position = Vector3(6.0, 11.0, 8.0)
	milo.position = Vector3(8.0, 11.0, 8.0)
	manager.social.speech_cooldown_seconds = 0.0
	manager.llm.configure("mock", "mock-model", true)
	manager.llm.min_decision_interval = 0.0
	var mock := manager.llm.provider as MockLlmProvider
	mock.enqueue_decision({"action": "wait"})
	mock.enqueue_decision({"action": "wait"})
	manager.set_controller_mode("vlg_1", "llm")
	var controller := ada.controller as LlmVillagerController
	controller._needs_decision = false
	var before := int(manager.llm.state_for("vlg_1").requests)

	manager.speak("vlg_2", "General chatter.", "")
	tf.equal(int(manager.llm.state_for("vlg_1").requests), before, "undirected villager chatter does not start a decision")
	manager.speak("vlg_2", "Ada, can you lend a hand?", "vlg_1")
	controller._next_allowed = 0.0
	controller.update(ada, 0.0)
	tf.equal(int(manager.llm.state_for("vlg_1").requests), before + 1, "directed villager speech starts one decision")

	# A player message through the shared pipeline reaches the LLM controller.
	var player_setup := _manager_with_player(["vlg_1"])
	var player_manager: NpcManager = player_setup.manager
	var player_ada: Villager = player_manager.get_by_id("vlg_1")
	player_ada.position = Vector3(8.0, 11.0, 8.0)
	player_manager.social.speech_cooldown_seconds = 0.0
	player_manager.social.player_cooldown_seconds = 0.0
	player_manager.llm.configure("mock", "mock-model", true)
	player_manager.llm.min_decision_interval = 0.0
	(player_manager.llm.provider as MockLlmProvider).enqueue_decision({
		"action": "gather", "resource": "wood", "quantity": 1, "reply": "On it.",
	})
	player_manager.set_controller_mode("vlg_1", "llm")
	var player_controller := player_ada.controller as LlmVillagerController
	player_controller._needs_decision = false
	var spoken: Dictionary = player_manager.speak(SocialPipeline.PLAYER_ID, "Ada, gather some wood.", "vlg_1")
	tf.check(bool(spoken.ok), "a player message is published through the shared pipeline")
	tf.check((spoken.heard_by as Array).has("vlg_1"), "the LLM villager hears the player")
	player_controller._next_allowed = 0.0
	player_controller.update(player_ada, 0.0)
	tf.check(bool(player_manager.llm.has_pending("vlg_1")), "player speech triggers an LLM decision")
	player_controller.update(player_ada, 0.0)
	tf.equal(player_ada.tasks.current.request.action, "gather", "the reply can be followed by a valid gameplay task")
	tf.equal(String(player_manager.llm.state_for("vlg_1").last_trigger), "player_speech", "the player trigger is recorded")
	_cleanup(player_setup)
	_cleanup(setup)

func _stale_responses(tf: TestFramework) -> void:
	tf.begin_suite("Stale LLM responses")
	var setup := _manager_with_villagers(["vlg_1"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("vlg_1")
	manager.llm.configure("mock", "mock-model", true)
	manager.llm.min_decision_interval = 0.0
	var mock := manager.llm.provider as MockLlmProvider
	mock.enqueue_decision({"action": "wait"}, 2.0)
	manager.set_controller_mode("vlg_1", "llm")
	var controller := ada.controller as LlmVillagerController
	controller.update(ada, 0.0)
	tf.equal(manager.llm.pending_request_count(), 1, "a delayed mock request is pending")
	tf.check(bool(manager.set_controller_mode("vlg_1", "local").ok), "the controller switches while a request is pending")
	manager.llm.flush_mock()
	tf.equal(String(manager.llm.state_for("vlg_1").status), "stale", "the old response is rejected as stale")
	tf.check(not manager.llm.has_pending("vlg_1"), "a stale response cannot queue a decision")
	tf.check(ada.tasks.current.is_empty(), "a stale response cannot start a task")
	manager.llm.configure("mock", "mock-model", true)
	mock = manager.llm.provider as MockLlmProvider
	mock.enqueue_decision({"action": "wait"}, 2.0)
	tf.check(bool(manager.set_controller_mode("vlg_1", "llm").ok), "LLM mode can be enabled for a provider-switch check")
	(ada.controller as LlmVillagerController).update(ada, 0.0)
	tf.equal(manager.llm.pending_request_count(), 1, "the second delayed request is pending")
	manager.llm.configure("groq", "test-model", true)
	tf.equal(manager.llm.pending_request_count(), 0, "changing provider cancels its in-flight request")
	manager.llm.flush_mock()
	tf.check(not manager.llm.has_pending("vlg_1"), "a late old-provider callback cannot queue a decision")
	manager.world.simulation_paused = false
	manager.llm.configure("mock", "mock-model", true)
	var current_mock := manager.llm.provider as MockLlmProvider
	current_mock.enqueue_decision({"action": "wait"})
	manager.llm.request_decision(ada, "test_pause")
	manager.llm.flush_mock()
	manager.world.simulation_paused = true
	tf.check(manager.llm.consume_pending("vlg_1").is_empty(), "a ready response cannot be consumed during explicit simulation pause")
	tf.check(manager.llm.has_pending("vlg_1"), "the paused decision remains available after resume")
	manager.world.simulation_paused = false
	_cleanup(setup)

func _save_and_offline(tf: TestFramework) -> void:
	tf.begin_suite("LLM save/load and offline fallback")
	var setup := _manager_with_villagers(["vlg_1", "vlg_2"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("vlg_1")
	manager.llm.configure("mock", "mock-model", true)
	manager.set_controller_mode("vlg_1", "llm")
	var entries := manager.to_save_array()
	tf.equal(manager.apply_save_array(entries), "", "villager save data reloads")
	var restored: Villager = manager.get_by_id("vlg_1")
	tf.equal(restored.controller.controller_id(), "village", "loading a save does not restore LLM control")
	tf.equal(manager.llm.pending_request_count(), 0, "loading a save starts no external requests")
	tf.equal(manager.llm.stats_report().split("\n")[0].contains("0 total"), true, "loading a save leaves the request count at zero")

	var offline_setup := _manager_with_villagers(["vlg_1"])
	var offline_manager: NpcManager = offline_setup.manager
	var offline_ada: Villager = offline_manager.get_by_id("vlg_1")
	offline_manager.llm.configure("mock", "mock-model", false)
	offline_manager.set_controller_mode("vlg_1", "llm")
	var controller := offline_ada.controller as LlmVillagerController
	var stats_before := offline_manager.llm.stats_report()
	controller.update(offline_ada, 0.0)
	tf.check(not offline_manager.llm.is_enabled(), "external AI is disabled")
	tf.equal(int(offline_manager.llm.state_for("vlg_1").get("requests", -1)), 0, "disabled AI sends no requests")
	tf.equal(offline_manager.llm.state_for("vlg_1").get("status", ""), "idle", "the LLM state stays idle while global AI is off")
	tf.check(controller.fallback != null, "the deterministic fallback remains available")
	tf.check(not stats_before.is_empty(), "statistics remain readable offline")
	_cleanup(offline_setup)
	_cleanup(setup)

func _manager_with_villagers(ids: Array) -> Dictionary:
	var world := VoxelWorld.new()
	world.chunks_x = 1
	world.chunks_z = 1
	var chunk := Chunk.new(Vector2i.ZERO)
	world.chunks[Vector2i.ZERO] = chunk
	for x in range(16):
		for z in range(16):
			chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	var manager := NpcManager.new()
	manager.setup(world)
	for index in range(ids.size()):
		var id := String(ids[index])
		var position := Vector3(6.0 + index, 11.0, 8.0)
		var villager := manager.spawn_villager({"id": id, "name": _display_name(id)}, position)
		if villager != null:
			villager.position = position
	return {"world": world, "manager": manager, "player": null}

func _manager_with_player(ids: Array) -> Dictionary:
	var setup := _manager_with_villagers(ids)
	var manager: NpcManager = setup.manager
	var tree := Engine.get_main_loop() as SceneTree
	var player: Player = load("res://scenes/player.tscn").instantiate()
	tree.root.add_child(player)
	player.position = Vector3(9.0, 11.0, 8.0)
	manager.player = player
	return {"world": setup.world, "manager": manager, "player": player}

func _display_name(id: String) -> String:
	var info := VillagerPersonality.entry(id)
	return String(info.get("name", id.capitalize()))

func _cleanup(setup: Dictionary) -> void:
	var manager: NpcManager = setup.manager
	manager.clear_npcs()
	manager.free()
	var player: Player = setup.get("player", null)
	if player != null and is_instance_valid(player):
		player.get_parent().remove_child(player)
		player.free()
	var world: VoxelWorld = setup.world
	world.free()
