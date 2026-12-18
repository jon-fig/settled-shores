extends RefCounted
## Console command parsing, argument validation, teleport safety and the safe
## position search. These suites need no scene tree, window or input.

func run(tf: TestFramework) -> void:
	_registry_tests(tf)
	_safety_tests(tf)
	_safe_search_tests(tf)

func _registry_tests(tf: TestFramework) -> void:
	tf.begin_suite("Console command parsing")
	var registry := ConsoleCommandRegistry.new()
	registry.register("ping", "ping", "Replies with pong", 0, 0, func(_args: PackedStringArray) -> String:
		return "pong")
	registry.register("add", "add a", "Adds one to the first argument", 1, 1, func(args: PackedStringArray) -> String:
		return str(args[0].to_int() + 1))

	var bare := registry.parse("  ping  ")
	tf.check(bool(bare["ok"]), "a bare command parses")
	tf.equal(String(bare["name"]), "ping", "command name is parsed")
	tf.check((bare["args"] as PackedStringArray).is_empty(), "bare command has no arguments")

	var with_args := registry.parse("add 41")
	tf.check(bool(with_args["ok"]), "a command with arguments parses")
	tf.equal((with_args["args"] as PackedStringArray)[0], "41", "argument text is preserved")

	tf.check(bool(registry.parse("PING")["ok"]), "command names are case-insensitive")
	tf.check(not bool(registry.parse("missing")["ok"]), "unknown commands are rejected")
	tf.check(String(registry.parse("missing")["error"]).contains("unknown"), "unknown command reports the name")
	tf.check(not bool(registry.parse("")["ok"]), "empty input is rejected")
	tf.check(not bool(registry.parse("ping extra")["ok"]), "too many arguments are rejected")
	tf.check(String(registry.parse("add")["error"]).begins_with("usage:"), "missing arguments report usage")
	tf.check(String(registry.parse("add 1 2")["error"]).begins_with("usage:"), "surplus arguments report usage")

	tf.equal(registry.execute("ping"), "pong", "execute dispatches to the handler")
	tf.equal(registry.execute("add 41"), "42", "handler receives its arguments")
	tf.check(registry.execute("nope").begins_with("Error:"), "execution errors are prefixed")
	tf.check(registry.help_text().contains("ping"), "help lists registered commands")

	tf.check(bool(ConsoleCommandRegistry.parse_number("-12.5")["ok"]), "negative decimals parse")
	tf.equal(float(ConsoleCommandRegistry.parse_number("-12.5")["value"]), -12.5, "parsed number value")
	tf.check(not bool(ConsoleCommandRegistry.parse_number("abc")["ok"]), "words are not numbers")
	tf.check(not bool(ConsoleCommandRegistry.parse_number("")["ok"]), "empty numbers are rejected")
	tf.check(not bool(ConsoleCommandRegistry.parse_number("nan")["ok"]), "NaN is rejected")
	tf.check(not bool(ConsoleCommandRegistry.parse_number("inf")["ok"]), "infinity is rejected")

func _safety_tests(tf: TestFramework) -> void:
	tf.begin_suite("Teleport destination validation")
	var world := VoxelWorld.new()
	world.generate(808, 2, 2)
	var size := Vector3(0.7, 1.7, 0.7)
	var spawn: Vector3 = world.spawn_position

	tf.check(PlayerSafety.is_inside_world(world, spawn, size), "spawn is inside the world")
	tf.check(not PlayerSafety.is_body_blocked(world, spawn, size), "spawn does not overlap blocks")
	tf.check(PlayerSafety.has_ground(world, spawn), "spawn has solid ground")

	tf.check(not bool(PlayerSafety.resolve_teleport(world, Vector3(-2.0, 20.0, 5.0), size)["ok"]), "teleport outside the world is rejected")
	tf.check(not bool(PlayerSafety.resolve_teleport(world, Vector3(5.0, 200.0, 5.0), size)["ok"]), "teleport above the world is rejected")
	tf.check(not bool(PlayerSafety.resolve_teleport(world, Vector3(NAN, 20.0, 5.0), size)["ok"]), "NaN coordinates are rejected")
	tf.check(not bool(PlayerSafety.resolve_teleport(world, Vector3(INF, 20.0, 5.0), size)["ok"]), "infinite coordinates are rejected")

	var sky := Vector3(8.5, 40.0, 8.5)
	var sky_result := PlayerSafety.resolve_teleport(world, sky, size)
	tf.check(bool(sky_result["ok"]), "teleport into open air is accepted")
	if bool(sky_result["ok"]):
		tf.check(not bool(sky_result["adjusted"]), "open air is used exactly")
		tf.check((sky_result["position"] as Vector3).is_equal_approx(sky), "teleport position is exact")

	var into_ground := spawn - Vector3(0.0, 1.5, 0.0)
	var adjusted := PlayerSafety.resolve_teleport(world, into_ground, size)
	tf.check(bool(adjusted["ok"]), "teleport into terrain is moved somewhere safe")
	if bool(adjusted["ok"]):
		tf.check(bool(adjusted["adjusted"]), "solid target reports an adjustment")
		tf.check(not PlayerSafety.is_body_blocked(world, adjusted["position"], size), "adjusted position is clear of blocks")

	tf.check(not bool(PlayerSafety.resolve_teleport(null, sky, size)["ok"]), "teleport without a world fails cleanly")
	world.free()

func _safe_search_tests(tf: TestFramework) -> void:
	tf.begin_suite("Safe position search")
	var world := VoxelWorld.new()
	world.generate(909, 2, 2)
	var size := Vector3(0.7, 1.7, 0.7)
	var feet: Vector3 = world.spawn_position
	var cell := Vector3i(floori(feet.x), int(feet.y), floori(feet.z))

	world.set_block(cell, Blocks.STONE)
	world.set_block(cell + Vector3i.UP, Blocks.STONE)
	tf.check(PlayerSafety.is_body_blocked(world, feet, size), "buried feet are detected")

	var found := PlayerSafety.find_safe_position(world, feet, size, 6, 8)
	tf.check(bool(found["ok"]), "a safe spot is found nearby")
	if bool(found["ok"]):
		var spot: Vector3 = found["position"]
		tf.check(not PlayerSafety.is_body_blocked(world, spot, size), "found spot is clear")
		tf.check(PlayerSafety.has_ground(world, spot), "found spot has ground")
		tf.check(spot.distance_to(feet) <= 9.0, "found spot is nearby")

	var solid := VoxelWorld.new()
	solid.generate(5, 1, 1)
	for chunk: Chunk in solid.chunks.values():
		for y in range(WorldConfig.WORLD_HEIGHT):
			for z in range(WorldConfig.CHUNK_SIZE):
				for x in range(WorldConfig.CHUNK_SIZE):
					chunk.set_block(Vector3i(x, y, z), Blocks.STONE)
	tf.check(not bool(PlayerSafety.find_safe_position(solid, Vector3(8.5, 30.0, 8.5), size, 3, 3)["ok"]), "no safe spot is reported in a solid world")
	tf.check(not bool(PlayerSafety.resolve_teleport(solid, Vector3(8.5, 30.0, 8.5), size)["ok"]), "teleport fails cleanly when nowhere is safe")

	world.free()
	solid.free()
