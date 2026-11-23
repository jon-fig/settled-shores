extends RefCounted
## Player speech and speech-bubble data tests. Scene-level chat, bubble lifetime
## and input isolation live in communication_smoke.gd.

func run(tf: TestFramework) -> void:
	_player_speech(tf)
	_validation_and_cooldowns(tf)
	_bubble_text(tf)

func _player_speech(tf: TestFramework) -> void:
	tf.begin_suite("Player speech events")
	var setup := _manager_with_player(["ada", "milo"])
	var manager: NpcManager = setup.manager
	var player: Player = setup.player
	manager.social.speech_cooldown_seconds = 0.0
	manager.social.player_cooldown_seconds = 0.0
	manager.get_by_id("ada").position = Vector3(6.0, 11.0, 8.0)
	manager.get_by_id("milo").position = Vector3(24.0, 11.0, 8.0)
	player.position = Vector3(8.0, 11.0, 8.0)
	var result := manager.speak(SocialPipeline.PLAYER_ID, "Hello, Ada.", "ada")
	tf.check(bool(result.ok), "the player can speak through the shared pipeline")
	tf.equal(result.event.source, SocialPipeline.PLAYER_ID, "event identifies the player as speaker")
	tf.equal(result.event.metadata.speaker_name, "Player", "player speech carries a display name")
	tf.check(result.event.metadata.position is Array and result.event.metadata.position.size() == 3, "player speech records a world position")
	tf.check((result.heard_by as Array).has("ada"), "nearby villagers hear player speech")
	tf.check(not (result.heard_by as Array).has("milo"), "distant villagers do not hear player speech")
	var ada: Villager = manager.get_by_id("ada")
	var entry: Dictionary = ada.inbox.pending(manager.social.now_seconds())[0]
	tf.equal(entry.metadata.speaker_name, "Player", "hearers see the player's identity")
	tf.check(bool(entry.directed_at_me), "directed player speech is addressed to its target")
	_cleanup(setup)

func _validation_and_cooldowns(tf: TestFramework) -> void:
	tf.begin_suite("Player chat validation and cooldowns")
	var setup := _manager_with_player(["ada"])
	var manager: NpcManager = setup.manager
	manager.social.player_cooldown_seconds = 0.0
	tf.check(not bool(manager.speak(SocialPipeline.PLAYER_ID, "   ").ok), "empty player messages are rejected")
	tf.check(not bool(manager.speak(SocialPipeline.PLAYER_ID, "x".repeat(manager.social.max_speech_length + 1)).ok), "overlong player messages are rejected")
	tf.check(not bool(manager.speak(SocialPipeline.PLAYER_ID, "bad\u0007text").ok), "control characters are rejected")
	var normalized := manager.speak(SocialPipeline.PLAYER_ID, "  Hello\nworld.  ")
	tf.check(bool(normalized.ok) and String(normalized.event.text) == "Hello world.", "player text is normalized to one line")
	var markup := manager.speak(SocialPipeline.PLAYER_ID, "[color=red]plain[/color]")
	tf.check(bool(markup.ok) and String(markup.event.text) == "[color=red]plain[/color]", "rich-text markup is stored as ordinary text")
	# Use a wide window so the rapid-message assertion is not racing real time.
	# Move the recorded timestamp back to simulate a completed cooldown.
	manager.social.player_cooldown_seconds = 5.0
	manager.social._last_speech_at.erase(SocialPipeline.PLAYER_ID)
	tf.check(bool(manager.speak(SocialPipeline.PLAYER_ID, "First.").ok), "first player message is accepted")
	tf.check(not bool(manager.speak(SocialPipeline.PLAYER_ID, "Second.").ok), "rapid player messages are rate-limited")
	manager.social._last_speech_at[SocialPipeline.PLAYER_ID] = Time.get_ticks_msec() / 1000.0 - 6.0
	tf.check(bool(manager.speak(SocialPipeline.PLAYER_ID, "Third.").ok), "player messages are accepted after the cooldown")
	_cleanup(setup)

func _bubble_text(tf: TestFramework) -> void:
	tf.begin_suite("Speech bubble text shaping")
	tf.equal(SpeechBubble._compact("  Hello   there.  "), "Hello there.", "bubble text collapses extra whitespace")
	var long := SpeechBubble._compact("word ".repeat(80))
	var lines := long.split("\n")
	tf.check(lines.size() <= SpeechBubble.MAX_LINES, "long speech wraps to at most four lines")
	tf.check(long.ends_with("…"), "truncated speech ends with an ellipsis")
	tf.check(long.length() <= SpeechBubble.MAX_CHARACTERS, "bubble text stays within its character budget")

func _cleanup(setup: Dictionary) -> void:
	var manager: NpcManager = setup.manager
	manager.clear_npcs()
	manager.free()
	var player: Player = setup.player
	if is_instance_valid(player):
		player.get_parent().remove_child(player)
		player.free()
	(setup.world as VoxelWorld).free()

func _manager_with_player(ids: Array) -> Dictionary:
	var world := VoxelWorld.new()
	world.chunks_x = 1
	world.chunks_z = 1
	var chunk := Chunk.new(Vector2i.ZERO)
	world.chunks[Vector2i.ZERO] = chunk
	for x in range(16):
		for z in range(16):
			chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	var tree := Engine.get_main_loop() as SceneTree
	var player: Player = load("res://scenes/player.tscn").instantiate()
	tree.root.add_child(player)
	player.position = Vector3(8.0, 11.0, 8.0)
	var manager := NpcManager.new()
	manager.setup(world, player)
	for index in range(ids.size()):
		var id := String(ids[index])
		var position := Vector3(6.0 + index, 11.0, 8.0)
		var villager := manager.spawn_villager({"id": id, "name": id.capitalize()}, position)
		if villager != null:
			villager.position = position
	return {"world": world, "manager": manager, "player": player}
