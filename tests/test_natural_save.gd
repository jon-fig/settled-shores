extends RefCounted
## Focused checks for version 9 save compatibility and experimental 192×192 worlds.

const GenSettings = preload("res://scripts/world/generation_settings.gd")

func run(tf: TestFramework) -> void:
	tf.begin_suite("Version 9 save compatibility")
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.normalized({
		"relief": 0.18, "forest": 0.28, "water": "lake",
	})
	world.generate(4242, 4, 4, false)
	var payload := world.to_save_data(Vector3(32.5, 20.0, 32.5), Vector2.ZERO)
	tf.equal(SaveManager.validate_payload(payload), "", "version 9 save validates")
	tf.equal(int(payload["generation_version"]), WorldGenerator.NATURAL_VERSION, "save records the natural-world version")
	tf.equal(int(payload["generation_settings"]["format_version"]), GenSettings.FORMAT_VERSION, "save records the settings format")

	var retired := payload.duplicate(true)
	retired["generation_version"] = WorldGenerator.RETIRED_PROTOTYPE_VERSION
	retired["generation_settings"]["format_version"] = 1
	var retired_error := SaveManager.validate_payload(retired)
	tf.check(retired_error.contains("incompatible"), "round 1 prototype saves fail clearly")
	tf.check(not retired_error.contains("generation settings come"), "prototype rejection explains the version, not only the settings")

	var missing := payload.duplicate(true)
	missing.erase("generation_settings")
	tf.check(SaveManager.validate_payload(missing).contains("missing"), "natural save without settings fails clearly")

	var legacy := payload.duplicate(true)
	legacy["generation_version"] = WorldGenerator.GENERATION_VERSION
	legacy.erase("generation_settings")
	tf.equal(SaveManager.validate_payload(legacy), "", "version 7 saves still validate unchanged")
	world.free()

	tf.begin_suite("Experimental 192x192 world")
	var large := VoxelWorld.new()
	large.generation_version = WorldGenerator.NATURAL_VERSION
	large.generation_settings = GenSettings.defaults()
	large.generate(4242, 12, 12, false)
	var large_payload := large.to_save_data(large.spawn_position, Vector2.ZERO)
	tf.equal(SaveManager.validate_payload(large_payload), "", "12x12 save validates with the existing format")
	tf.equal(int(large_payload["chunks_x"]), 12, "world width is stored")
	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(large_payload), "", "12x12 save applies cleanly")
	tf.equal(WorldConfig.preset_chunks("huge"), Vector2i(32, 32), "huge preset maps to 32x32 chunks")
	tf.check(WorldConfig.PRESET_ORDER.has("huge"), "huge option is exposed in the menu")
	tf.equal(WorldConfig.preset_key_for(12, 12), "custom", "the 192x192 world loads as a custom size")
	loaded.free()
	large.free()
