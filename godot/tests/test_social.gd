extends RefCounted
## Milestone 3.1.1: event schema, speech validation, proximity hearing,
## per-actor inboxes, attention labels and explicit suspend/resume.

func run(tf: TestFramework) -> void:
	_event_bus(tf)
	_speech_and_hearing(tf)
	_validation_and_limits(tf)
	_inbox_bounds(tf)
	_context_and_attention(tf)
	_need_events(tf)
	_task_interruption(tf)
	_task_events_and_reload(tf)

func _event_bus(tf: TestFramework) -> void:
	tf.begin_suite("Structured world events")
	var clock := SimulationClock.new()
	clock.advance(2.0)
	var bus := WorldEventBus.new()
	bus.setup(clock)
	var first := bus.publish(WorldEvent.TYPE_SPEECH, "ada", "", "Hello.", 0.5, {"speaker_name": "Ada"})
	tf.check(bool(first.ok), "valid event publishes")
	tf.check(String(first.event.id) != "", "event receives a unique id")
	tf.equal(first.event.type, WorldEvent.TYPE_SPEECH, "event type is preserved")
	tf.check(float(first.event.timestamp) > 0.0, "event uses the simulation timestamp")
	tf.equal(WorldEvent.validate(first.event), "", "published event satisfies the schema")
	var second := bus.publish(WorldEvent.TYPE_STATUS, "milo", "", "Working.", 0.2)
	tf.check(bool(second.ok) and second.event.id != first.event.id, "event ids are unique")
	var unsafe_node := Node.new()
	var unsafe_event := bus.publish(WorldEvent.TYPE_SPEECH, "ada", "", "x", 0.5, {"bad": unsafe_node})
	unsafe_node.free()
	tf.check(not bool(unsafe_event.ok), "non-serializable metadata is rejected")
	tf.check(not bool(bus.publish("not_a_type", "ada").ok), "unknown event types are rejected")
	tf.check(not bool(bus.publish(WorldEvent.TYPE_SPEECH, "", "x").ok), "missing sources are rejected")
	tf.check(not bool(bus.publish(WorldEvent.TYPE_SPEECH, "ada", "", "x", 2.0).ok), "priority outside 0..1 is rejected")
	var bad: Dictionary = first.event.duplicate(true)
	bad.text = 42
	tf.check(WorldEvent.validate(bad) != "", "schema rejects non-text speech")
	bus.history_limit = 2
	bus.publish(WorldEvent.TYPE_STATUS, "tess")
	tf.equal(bus.get_history_size(), 2, "event history stays bounded")
	bus.clear()
	tf.equal(bus.get_history_size(), 0, "event history can be cleared")

func _speech_and_hearing(tf: TestFramework) -> void:
	tf.begin_suite("Speech and proximity hearing")
	var setup := _manager_with_villagers(["ada", "milo", "tess"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("ada")
	var milo: Villager = manager.get_by_id("milo")
	var tess: Villager = manager.get_by_id("tess")
	ada.position = Vector3(0.0, 0.0, 0.0)
	milo.position = Vector3(8.0, 0.0, 0.0)
	tess.position = Vector3(8.01, 0.0, 0.0)
	manager.social.speech_cooldown_seconds = 0.0
	var directed := manager.speak("ada", "Can you help me?", "milo")
	tf.check(bool(directed.ok), "directed speech is accepted")
	tf.equal(directed.heard_by, ["milo"], "director target hears at the exact radius boundary")
	tf.check(tess.inbox.count(manager.social.now_seconds()) == 0, "actor outside the radius does not hear")
	var entry: Dictionary = milo.inbox.pending(manager.social.now_seconds())[0]
	tf.check(bool(entry.directed_at_me), "directed listener marks speech as addressed to it")
	tf.equal(entry.metadata.speaker_name, "Ada", "heard event carries the speaker name")
	tf.equal(entry.text, "Can you help me?", "heard event preserves text")
	tf.equal(entry.metadata.conversation_id, "conv_1", "directed speech opens a conversation id")
	tf.check(manager.social.conversations.get_conversation("conv_1").size() > 0, "conversation lifecycle record exists")
	tf.check(ada.inbox.count(manager.social.now_seconds()) == 0, "speakers do not hear themselves")

	tess.position = Vector3(4.0, 0.0, 0.0)
	var overheard := manager.speak("ada", "The spring is east.")
	tf.check(bool(overheard.ok), "undirected speech is accepted")
	tf.equal(overheard.heard_by.size(), 2, "all nearby actors hear undirected speech")
	var tess_entry: Dictionary = tess.inbox.pending(manager.social.now_seconds())[0]
	tf.check(not bool(tess_entry.directed_at_me), "overheard speech is not marked directed")
	tf.equal(tess_entry.type, WorldEvent.TYPE_SPEECH, "overheard event keeps its type")
	tf.check(manager.social.classify_for("milo", String(entry.id)) == AttentionPolicy.CONVERSATIONAL, "directed speech is conversational")
	manager.clear_npcs()
	manager.free()
	setup.world.free()

func _validation_and_limits(tf: TestFramework) -> void:
	tf.begin_suite("Speech validation and cooldowns")
	var setup := _manager_with_villagers(["ada", "milo"])
	var manager: NpcManager = setup.manager
	manager.social.speech_cooldown_seconds = 0.0
	tf.check(not bool(manager.speak("missing", "Hello.").ok), "unknown speakers are rejected")
	tf.check(not bool(manager.speak("ada", 42).ok), "non-string speech is rejected")
	tf.check(not bool(manager.speak("ada", "   ").ok), "empty speech is rejected")
	tf.check(not bool(manager.speak("ada", "x".repeat(manager.social.max_speech_length + 1)).ok), "overlong speech is rejected")
	tf.check(not bool(manager.speak("ada", "Hello.", "ada").ok), "self-directed speech is rejected")
	tf.check(not bool(manager.speak("ada", "Hello.", "missing").ok), "unknown targets are rejected")
	tf.check(bool(manager.speak("ada", "  Hello\nworld.  ").ok), "speech whitespace is normalized safely")
	setup.world.clock.advance(2.0)
	manager.social.speech_cooldown_seconds = 1.0
	var first := manager.speak("ada", "One.")
	tf.check(bool(first.ok), "first speech inside the cooldown is accepted")
	tf.check(not bool(manager.speak("ada", "Two.").ok), "rapid repeated speech is rate-limited")
	manager.social.now_seconds()
	setup.world.clock.advance(2.0)
	tf.check(bool(manager.speak("ada", "Three.").ok), "speech is accepted after the cooldown")
	manager.clear_npcs()
	manager.free()
	setup.world.free()

func _inbox_bounds(tf: TestFramework) -> void:
	tf.begin_suite("Perception inbox bounds")
	var clock := SimulationClock.new()
	var bus := WorldEventBus.new()
	bus.setup(clock)
	var inbox := PerceptionInbox.new()
	inbox.limit = 2
	inbox.retention_seconds = 5.0
	var one: Dictionary = bus.publish(WorldEvent.TYPE_SPEECH, "ada", "", "One.").event
	var two: Dictionary = bus.publish(WorldEvent.TYPE_SPEECH, "ada", "", "Two.").event
	var three: Dictionary = bus.publish(WorldEvent.TYPE_SPEECH, "ada", "", "Three.").event
	tf.check(inbox.deliver(one, 0.0), "first event is delivered")
	tf.check(inbox.deliver(two, 1.0), "second event is delivered")
	tf.check(not inbox.deliver(one, 2.0), "duplicate delivery is rejected")
	tf.check(inbox.has_event(String(two.id)), "delivered event is inspectable")
	inbox.deliver(three, 2.0)
	tf.equal(inbox.count(2.0), 2, "inbox stays within its bound")
	var pending := inbox.pending(2.0)
	tf.equal(pending.size(), 2, "pending returns retained events")
	tf.equal(String(pending[0].id), String(two.id), "oldest retained event is chronological")
	tf.equal(String(pending[1].id), String(three.id), "newest event follows in order")
	var acknowledged := inbox.acknowledge(String(two.id))
	tf.equal(String(acknowledged.id), String(two.id), "acknowledgement returns the event")
	tf.check(not inbox.has_event(String(two.id)), "acknowledged event is consumed")
	tf.check(inbox.acknowledge(String(two.id)).is_empty(), "acknowledging twice is safe")
	tf.check(inbox.pending(10.0).is_empty(), "events expire after the retention window")
	tf.check(not inbox.deliver(two, 10.0), "an expired duplicate is not redelivered")
	inbox.clear()
	tf.equal(inbox.count(10.0), 0, "inbox clear removes retained events")

func _context_and_attention(tf: TestFramework) -> void:
	tf.begin_suite("Planner context and attention")
	var setup := _manager_with_villagers(["ada", "milo"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("ada")
	var milo: Villager = manager.get_by_id("milo")
	manager.social.speech_cooldown_seconds = 0.0
	ada.position = Vector3(0.0, 0.0, 0.0)
	milo.position = Vector3(2.0, 0.0, 0.0)
	ada.request_task({"action": "rest"})
	var directed := manager.speak("milo", "Take a break.", "ada")
	tf.check(bool(directed.ok), "directed context speech succeeds")
	var context: Dictionary = manager.get_social_context("ada")
	tf.equal(context.actor_id, "ada", "context identifies the actor")
	tf.equal(context.current_task.action, "rest", "context includes the current task")
	tf.check(bool(context.pending_events[0].directed_at_me), "context marks directed speech")
	tf.equal(context.pending_events[0].metadata.speaker_name, "Milo", "context includes speaker metadata")
	tf.check(not JSON.stringify(context).is_empty(), "planning context is serializable")
	var entry: Dictionary = ada.inbox.pending(manager.social.now_seconds())[0]
	tf.equal(manager.social.classify_for("ada", String(entry.id)), AttentionPolicy.CONVERSATIONAL, "directed speech is conversational")
	var overheard: Dictionary = manager.speak("milo", "General news.", "").event
	tf.equal(manager.social.attention.classify(overheard, false), AttentionPolicy.INFORMATIONAL, "overheard speech is informational")
	var failed: Dictionary = manager.events.publish(WorldEvent.TYPE_TASK_FAILED, "ada", "", "", 0.8).event
	tf.equal(manager.social.attention.classify(failed, false), AttentionPolicy.IMPORTANT, "failed tasks are important")
	var critical: Dictionary = manager.events.publish(WorldEvent.TYPE_NEED_CHANGED, "ada", "", "", 0.8, {"band": SocialPipeline.NEED_BAND_CRITICAL}).event
	tf.equal(manager.social.attention.classify(critical, false), AttentionPolicy.IMPORTANT, "critical need changes are important")
	manager.clear_npcs()
	manager.free()
	setup.world.free()

func _need_events(tf: TestFramework) -> void:
	tf.begin_suite("Need change events")
	var setup := _manager_with_villagers(["ada"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("ada")
	manager.social.observe_needs(ada)
	var baseline := manager.events.get_history_size()
	ada.survival.needs.satiety = 30.0
	manager.social.observe_needs(ada)
	tf.equal(manager.events.get_history_size(), baseline + 1, "a need band transition publishes one event")
	var low: Dictionary = manager.events.recent(1)[0]
	tf.equal(low.type, WorldEvent.TYPE_NEED_CHANGED, "need transition uses the registered event type")
	tf.equal(low.metadata.band, SocialPipeline.NEED_BAND_LOW, "low reserves are labelled")
	tf.check(String(low.text).contains("satiety"), "need event names the affected reserve")
	manager.social.observe_needs(ada)
	tf.equal(manager.events.get_history_size(), baseline + 1, "unchanged reserves do not allocate more events")
	ada.survival.needs.satiety = 5.0
	manager.social.observe_needs(ada)
	var critical: Dictionary = manager.events.recent(1)[0]
	tf.equal(critical.metadata.band, SocialPipeline.NEED_BAND_CRITICAL, "critical reserves are labelled")
	tf.check(float(critical.priority) >= 0.85, "critical need changes have important priority")
	manager.clear_npcs()
	manager.free()
	setup.world.free()

func _task_interruption(tf: TestFramework) -> void:
	tf.begin_suite("Explicit task reconsideration")
	var setup := _manager_with_villagers(["ada", "milo"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("ada")
	var milo: Villager = manager.get_by_id("milo")
	manager.social.speech_cooldown_seconds = 0.0
	ada.position = Vector3(0.0, 0.0, 0.0)
	milo.position = Vector3(2.0, 0.0, 0.0)
	tf.equal(ada.request_task({"action": "rest"}).status, "pending", "task starts before speech")
	var before: Dictionary = ada.tasks.current.duplicate(true)
	var speech := manager.speak("milo", "Can you help me?", "ada")
	tf.check(bool(speech.ok), "speech arrives during the task")
	tf.equal(ada.tasks.current, before, "ordinary speech does not alter the task")
	tf.check(not ada.tasks.is_socially_suspended(), "ordinary speech does not suspend the task")
	var event_id := String(speech.event.id)
	var continued: Dictionary = manager.request_social_action("ada", "continue")
	tf.check(bool(continued.ok) and not bool(continued.task_changed), "continue leaves task state untouched")
	var responded: Dictionary = manager.request_social_action("ada", "respond", event_id)
	tf.check(bool(responded.ok), "respond consumes the pending speech event")
	tf.check(not ada.inbox.has_event(event_id), "responded event is acknowledged")
	tf.equal(ada.tasks.current, before, "respond does not change the task")
	var second := manager.speak("milo", "Please stop for a moment.", "ada")
	var suspended: Dictionary = manager.request_social_action("ada", "suspend", String(second.event.id))
	tf.check(bool(suspended.ok) and bool(suspended.task_changed), "suspend explicitly changes task execution")
	tf.check(ada.tasks.is_socially_suspended(), "task executor records social suspension")
	tf.check(not ada.inbox.has_event(String(second.event.id)), "suspend acknowledges the triggering event")
	var tick_state: Dictionary = ada.tasks.current.duplicate(true)
	ada.tasks.tick(ada, 10.0)
	tf.equal(ada.tasks.current, tick_state, "suspended work does not progress while paused")
	var resumed: Dictionary = manager.request_social_action("ada", "resume")
	tf.check(bool(resumed.ok), "resume is accepted")
	tf.check(not ada.tasks.is_socially_suspended(), "resume clears the social suspension")
	tf.equal(ada.tasks.current.request.action, "rest", "resume keeps the original task")
	tf.check(not bool(manager.request_social_action("missing", "resume").ok), "unknown actor actions are rejected")
	manager.clear_npcs()
	manager.free()
	setup.world.free()

func _task_events_and_reload(tf: TestFramework) -> void:
	tf.begin_suite("Task events and world reload")
	var setup := _manager_with_villagers(["ada", "milo"])
	var manager: NpcManager = setup.manager
	var ada: Villager = manager.get_by_id("ada")
	ada.position = Vector3(0.0, 0.0, 0.0)
	ada.request_task({"action": "rest"})
	var types: Array = []
	for event: Dictionary in manager.events.recent(10):
		types.append(String(event.type))
	tf.check(types.has(WorldEvent.TYPE_TASK_STARTED), "task start is published")
	ada.cancel_task()
	var cancelled := manager.events.recent(1)
	tf.equal(cancelled.size(), 1, "task completion/failure is published")
	if not cancelled.is_empty():
		tf.equal(cancelled[0].type, WorldEvent.TYPE_TASK_FAILED, "cancellation is a failed task event")
		tf.equal(cancelled[0].metadata.status, "cancelled", "task event carries the terminal status")
	var speech := manager.speak("milo", "Before reload.", "")
	tf.check(bool(speech.ok) and manager.events.get_history_size() > 0, "event history exists before reload")
	var entry := {
		"id": "ada", "name": "Ada", "appearance": {},
		"position": [8.0, 11.0, 8.0],
	}
	setup.world.clock = SimulationClock.new()
	tf.equal(manager.apply_save_array([entry]), "", "villager save data reloads")
	tf.check(manager.events.clock == setup.world.clock, "reload rebinds the event clock")
	tf.equal(manager.events.get_history_size(), 0, "reload clears the previous event history")
	tf.check(manager.get_by_id("milo") == null, "reload removes old actors")
	tf.check(not bool(manager.speak("milo", "Still there?").ok), "speech to a removed actor is rejected")
	var reloaded: Villager = manager.get_by_id("ada")
	tf.check(reloaded != null and reloaded.inbox.count(manager.social.now_seconds()) == 0, "reloaded actors start with an empty inbox")
	tf.check(manager.remove_npc("ada"), "actors can be removed safely")
	tf.check(not bool(manager.speak("ada", "Hello?").ok), "speech after removal is rejected")
	manager.clear_npcs()
	manager.free()
	setup.world.free()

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
		var villager := manager.spawn_villager({"id": id, "name": id.capitalize()}, position)
		if villager != null:
			villager.position = position
	return {"world": world, "manager": manager}
