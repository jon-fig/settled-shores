extends RefCounted
## Scene-level verification for player chat and world-space speech bubbles.

var _main: Node
var _world: VoxelWorld
var _manager: NpcManager
var _player: Player
var _tree: SceneTree
var _tf: TestFramework

func run(tf: TestFramework, main: Node) -> void:
	_main = main
	_tf = tf
	_tree = main.get_tree()
	tf.begin_suite("Player chat and speech bubbles")
	main.start_new_game(4321)
	await _frames(2)
	_world = main.world
	_manager = main.npc_manager
	_player = main.player
	for npc: Villager in _manager.npcs:
		npc.set_controller(null)
		npc.stop_moving()
	_player.set_flying(false)
	_player.apply_saved_transform(_world.spawn_position, [0.0, 0.0])
	await _frames(2)
	await _chat_input()
	_diagnostics()
	await _bubble_presentation()

func _chat_input() -> void:
	var chat: ChatUi = _main.chat
	_tf.check(chat != null and not chat.is_open, "chat starts closed")
	_main._unhandled_input(_action("chat"))
	await _frames(2)
	_tf.check(chat.is_open and chat.visible, "T opens the chat input")
	_tf.check(chat._input_line.has_focus(), "the chat input takes focus")
	_tf.check(not _player.controls_active, "typing disables player movement")
	_tf.check(_world.simulation_paused, "chat suspends the simulation while typing")
	chat.set_input_text("Hello villa")
	_tf.check(chat._input_line.caret_column == 11, "the caret follows typed text")

	# Inventory shortcuts must not fire while the input line has focus.
	_main._unhandled_input(_action("inventory"))
	_tf.check(not _main.inventory_ui.visible, "inventory input is isolated while chat is open")
	var before: Vector3 = _player.global_position
	Input.action_press("move_forward")
	await _frames(4)
	Input.action_release("move_forward")
	_tf.check(_player.global_position.distance_to(before) < 0.01, "movement keys cannot move the player while chatting")

	# Empty messages stay in the input with a visible error.
	chat._on_text_submitted("   ")
	_tf.check(chat.is_open and chat.get_error_text().contains("empty"), "empty chat submissions are rejected")
	chat._on_text_submitted("x".repeat(ChatUi.MAX_LENGTH + 1))
	_tf.check(chat.is_open and chat.get_error_text().contains("too long"), "overlong chat submissions are rejected")

	chat.set_input_text("Hello village")
	chat._input_line.text_submitted.emit("Hello village")
	await _frames(2)
	_tf.check(not chat.is_open, "Enter sends and closes the chat")
	_tf.check(_player.controls_active and not _world.simulation_paused, "gameplay input resumes after sending")
	var speech := _last_speech()
	_tf.check(not speech.is_empty(), "submitted chat publishes a speech event")
	if not speech.is_empty():
		_tf.equal(speech.source, SocialPipeline.PLAYER_ID, "chat event identifies the player")
		_tf.equal(speech.metadata.speaker_name, "Player", "chat event carries the player display name")
		_tf.equal(speech.text, "Hello village", "chat event preserves the message")
	var feed: PackedStringArray = _main.hud.get_notification_texts()
	_tf.check(feed.has('Player: "Hello village"'), "chat appears in the activity feed")
	_tf.check(not feed.has("You: Hello village"), "sending does not create a redundant chat confirmation")
	_tf.check(_main.speech_bubbles.has_bubble(SocialPipeline.PLAYER_ID), "player speech reaches the bubble layer")
	_tf.equal(_main.speech_bubbles.get_bubble_text(SocialPipeline.PLAYER_ID), "Hello village", "player bubble carries the message")
	for npc: Villager in _manager.npcs:
		if npc.npc_id == "villager_1":
			var awake := npc.model.get_node("Head/AdaOpenEyes") as MeshInstance3D
			var asleep := npc.model.get_node("Head/AdaClosedEyes") as MeshInstance3D
			_tf.check(awake.visible and not asleep.visible, "Ada starts with her prototype eyes open")
			npc.model.set_sleeping_indicator(true)
			_tf.check(asleep.visible and not awake.visible, "Ada closes her eyes during bed sleep")
			npc.model.set_sleeping_indicator(false)
			_tf.check(awake.visible and not asleep.visible, "Ada reopens her eyes on waking")
			continue
		_tf.check(not npc.model.has_node("Head/AdaHead"), "other villagers retain their legacy geometry")
		var texture: Texture2D = npc.model._skin.albedo_texture
		_tf.check(not npc.model._sleep_eyes[0].visible and not npc.model._sleep_eyes[1].visible, "%s starts with the atlas face visible" % npc.display_name)
		npc.model.set_sleeping_indicator(true)
		_tf.check(npc.model._sleep_eyes[0].visible and npc.model._sleep_eyes[1].visible, "%s gets closed-eye overlays while asleep" % npc.display_name)
		_tf.check(npc.model._skin.albedo_texture == texture, "sleep eye changes preserve %s's individual atlas texture" % npc.display_name)
		npc.model.set_sleeping_indicator(false)
		_tf.check(not npc.model._sleep_eyes[0].visible and not npc.model._sleep_eyes[1].visible, "%s restores the awake face" % npc.display_name)

	# Escape cancels without opening the pause menu.
	_main._unhandled_input(_action("chat"))
	await _frames(1)
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	chat._input(escape)
	_main._input(_action("release_mouse"))
	await _frames(1)
	_tf.check(not chat.is_open and not _tree.paused and not _main.pause_menu.visible, "Escape cancels chat without pausing")
	_tf.check(_player.controls_active, "cancelling chat restores gameplay input")

	# Cooldown rejects a rapid second message and leaves the input usable.
	_manager.social.player_cooldown_seconds = 0.0
	await _send_chat("First message")
	_manager.social.player_cooldown_seconds = 60.0
	await _send_chat("Second message")
	_tf.check(chat.is_open and chat.get_error_text().contains("quickly"), "the player chat cooldown is enforced")
	_manager.social.player_cooldown_seconds = 0.0
	chat.close()
	await _frames(1)

	# Repeated submissions each publish and replace the player's bubble.
	_manager.social.player_cooldown_seconds = 0.0
	await _send_chat("Third message")
	await _send_chat("Fourth message")
	_tf.equal(_main.speech_bubbles.get_bubble_text(SocialPipeline.PLAYER_ID), "Fourth message", "later player speech replaces the earlier bubble")
	_tf.check(_player.controls_active and not _tree.paused, "repeated chat submissions leave normal input active")

func _send_chat(text: String) -> void:
	var chat: ChatUi = _main.chat
	_main._unhandled_input(_action("chat"))
	await _frames(1)
	if not chat.is_open:
		return
	chat.set_input_text(text)
	chat._input_line.text_submitted.emit(text)
	await _frames(2)

func _diagnostics() -> void:
	_tf.begin_suite("Communication developer diagnostics")
	var say: String = _main.dev_console.execute("say testing the village line")
	_tf.check(say.contains("Player spoke"), "say publishes a test speech event")
	var speech: String = _main.dev_console.execute("speech 5")
	_tf.check(speech.contains("Player") and speech.contains("testing the village line"), "speech lists recent speaking actors")
	_tf.check(speech.contains("Bubbles:"), "speech reports active bubble count")
	var player_sleep: String = _main.dev_console.execute("sleep")
	_tf.check(player_sleep.contains("Player:") and player_sleep.contains("energy="), "sleep reports player recovery state")
	var npc_sleep: String = _main.dev_console.execute("sleep %s" % _manager.npcs[0].npc_id)
	_tf.check(npc_sleep.contains("phase=") and npc_sleep.contains("recovery="), "sleep reports a villager routine and recovery rate")
	_tf.check(_main.dev_console.execute("sleep missing").begins_with("Error"), "sleep rejects an unknown actor")
	_tf.check(_main.dev_console.execute("speech nope").begins_with("Error"), "speech validates its count")

func _bubble_presentation() -> void:
	var bubbles: SpeechBubbleLayer = _main.speech_bubbles
	_tf.check(bubbles != null, "the session owns a speech bubble layer")
	if bubbles == null:
		return
	bubbles.advance(20.0)
	_manager.events.clear()
	_manager.social.speech_cooldown_seconds = 0.0
	_manager.social.player_cooldown_seconds = 0.0
	var npcs: Array[Villager] = _manager.npcs
	if npcs.size() < 3:
		_tf.check(false, "three villagers are available for bubble checks")
		return
	var ada := npcs[0]
	var milo := npcs[1]
	var tess := npcs[2]
	ada.global_position = _player.global_position + Vector3(1.5, 0.0, 0.0)
	milo.global_position = _player.global_position + Vector3(-1.5, 0.0, 1.0)
	tess.global_position = _player.global_position + Vector3(0.0, 0.0, 2.0)
	await _frames(1)
	_manager.speak(ada.npc_id, "Good morning.")
	await _frames(1)
	_tf.check(bubbles.has_bubble(ada.npc_id), "NPC speech creates a world-space bubble")
	_tf.equal(bubbles.get_bubble_text(ada.npc_id), "Good morning.", "the bubble shows the message text")
	_tf.check(bubbles.is_bubble_visible(ada.npc_id), "a nearby speaker's bubble is visible")
	var one := bubbles.active_count()
	_manager.speak(ada.npc_id, "Still here.")
	await _frames(1)
	_tf.check(bubbles.active_count() == one and bubbles.get_bubble_text(ada.npc_id) == "Still here.", "a speaker's new line replaces their previous bubble")
	_manager.speak(milo.npc_id, "Over here.")
	_manager.speak(tess.npc_id, "Me too.")
	await _frames(1)
	_tf.check(bubbles.active_count() >= 3, "multiple nearby speakers can display bubbles together")

	var anchor: Vector3 = ada.global_position
	ada.global_position = _player.global_position + Vector3(45.0, 0.0, 0.0)
	bubbles._process(0.0)
	_tf.check(not bubbles.is_bubble_visible(ada.npc_id), "bubbles hide when the speaker is too far away")
	ada.global_position = anchor
	bubbles._process(0.0)
	_tf.check(bubbles.is_bubble_visible(ada.npc_id), "bubbles return when the speaker is close again")

	bubbles.advance(20.0)
	_tf.equal(bubbles.active_count(), 0, "bubbles expire after their lifetime")

	var extra: Dictionary = _manager.spawn_extra(_player.global_position + Vector3(2.0, 0.0, 0.0))
	_tf.check(bool(extra.get("ok", false)), "a temporary speaker can be spawned")
	if bool(extra.get("ok", false)):
		var visitor: Villager = extra.villager
		_manager.speak(visitor.npc_id, "Just passing through.")
		await _frames(1)
		_tf.check(bubbles.has_bubble(visitor.npc_id), "a spawned speaker gets a bubble")
		_manager.remove_npc(visitor.npc_id)
		bubbles._process(0.0)
		_tf.check(not bubbles.has_bubble(visitor.npc_id), "removing an actor retires its bubble")

func _last_speech() -> Dictionary:
	var history: Array = _manager.events.recent(_manager.events.get_history_size())
	for index in range(history.size() - 1, -1, -1):
		var event: Dictionary = history[index]
		if String(event.get("type", "")) == WorldEvent.TYPE_SPEECH:
			return event
	return {}

func _action(name: String) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = name
	event.pressed = true
	return event

func _frames(count: int) -> void:
	for _i in range(count):
		await _tree.process_frame
