extends RefCounted
## Settings are machine-level preferences, independent of any world save.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Settings persistence")
	var stem := "user://test_settings_%d" % OS.get_process_id()
	var path := stem + ".cfg"
	var legacy := stem + "_legacy.cfg"
	_cleanup([path, legacy])

	var defaults := GameSettings.new(path, legacy)
	tf.equal(defaults.load_settings(), "", "missing settings file uses defaults")
	tf.equal(defaults.display_mode, "windowed", "default display is windowed")
	tf.equal(defaults.internal_resolution, "native", "default internal resolution is native")
	tf.equal(defaults.internal_resolution_size(), Vector2i.ZERO, "native internal resolution has no fixed size")
	tf.equal(defaults.graphics_preset, "medium", "Medium graphics is the default")
	tf.check(defaults.shadows_enabled, "directional shadows default on")
	tf.check(defaults.vsync_enabled, "V-Sync defaults on")
	tf.equal(defaults.fps_limit, 0, "FPS cap defaults to uncapped")
	tf.check(defaults.hud_visible, "HUD defaults visible")
	tf.check(not defaults.debug_overlay_visible, "performance overlay defaults hidden")

	for key: String in GameSettings.EFFECTS:
		tf.check(defaults.effects[key], key + " defaults on")
		defaults.effects[key] = false
	tf.equal(defaults.set_display_mode("borderless"), "", "display preference saves")
	tf.equal(defaults.set_internal_resolution("1920x1080"), "", "Full HD internal resolution saves")
	tf.equal(defaults.internal_resolution_size(), Vector2i(1920, 1080), "Full HD internal resolution has the expected size")
	tf.check(defaults.set_internal_resolution("2560x1440") != "", "internal resolutions above Full HD are rejected")
	tf.equal(defaults.internal_resolution, "1920x1080", "rejected internal resolution keeps the prior value")
	var max_size := Vector2i.ZERO
	for key: String in DisplaySettings.INTERNAL_RESOLUTION_ORDER:
		if key == DisplaySettings.DEFAULT_INTERNAL_RESOLUTION:
			continue
		var size: Vector2i = DisplaySettings.INTERNAL_RESOLUTIONS[key]
		max_size.x = maxi(max_size.x, size.x)
		max_size.y = maxi(max_size.y, size.y)
	tf.equal(max_size, Vector2i(1920, 1080), "internal resolution presets are capped at Full HD")
	tf.check(
		is_equal_approx(DisplaySettings.internal_resolution_scale("1920x1080", Vector2i(1366, 768)), 1920.0 / 1366.0),
		"Full HD internal rendering scales above a borderless 1366x768 window"
	)
	tf.check(
		is_equal_approx(DisplaySettings.internal_resolution_scale("1280x720", Vector2i(1920, 1080)), 2.0 / 3.0),
		"720p internal rendering scales below a 1080p window"
	)
	tf.check(
		is_equal_approx(DisplaySettings.internal_resolution_scale("native", Vector2i(1366, 768)), 1.0),
		"native internal rendering does not scale the 3D buffer"
	)
	tf.equal(DisplaySettings.internal_resolution_label("1920x1080"), "1920 × 1080", "internal resolution label is readable")
	tf.equal(DisplaySettings.internal_resolution_label("native"), "Native (window size)", "native internal resolution is labeled clearly")
	tf.equal(defaults.set_vsync(false), "", "V-Sync preference saves")
	tf.equal(defaults.set_fps_limit(60), "", "FPS cap preference saves")
	tf.equal(defaults.set_hud_visible(false), "", "HUD visibility preference saves")
	tf.equal(defaults.set_debug_overlay_visible(true), "", "overlay preference saves")
	tf.equal(defaults.set_graphics_preset("high"), "", "graphics preset saves")
	tf.equal(defaults.set_shadows_enabled(false), "", "shadow override saves")
	tf.check(FileAccess.file_exists(path), "preferences live in their own settings file")

	var reloaded := GameSettings.new(path, legacy)
	tf.equal(reloaded.load_settings(), "", "saved settings reload cleanly")
	tf.equal(reloaded.as_dictionary(), defaults.as_dictionary(), "every preference round-trips")

	tf.check(defaults.set_display_mode("bogus") != "", "unknown display mode is rejected")
	tf.equal(defaults.display_mode, "borderless", "rejected display mode keeps the prior value")
	tf.check(defaults.set_fps_limit(-1) != "", "negative FPS caps are rejected")
	tf.equal(defaults.fps_limit, 60, "rejected FPS cap keeps the prior value")

	# Malformed values must not break startup; they fall back to defaults.
	var malformed := ConfigFile.new()
	malformed.set_value("settings", "display_mode", "nonsense")
	malformed.set_value("settings", "internal_resolution", "2560x1440")
	malformed.set_value("settings", "vsync", "yes")
	malformed.set_value("settings", "fps_limit", -3)
	malformed.set_value("settings", "hud_visible", 1)
	malformed.set_value("settings", "debug_overlay_visible", "no")
	malformed.set_value("settings", "graphics_preset", "extreme")
	malformed.set_value("settings", "shadows_enabled", "no")
	malformed.save(path)
	var fallback := GameSettings.new(path, legacy)
	tf.equal(fallback.load_settings(), "", "malformed values are tolerated")
	tf.equal(fallback.display_mode, "windowed", "bad display value falls back")
	tf.equal(fallback.internal_resolution, "native", "unsupported internal resolution falls back")
	tf.check(fallback.vsync_enabled, "bad V-Sync value falls back")
	tf.equal(fallback.fps_limit, 0, "bad FPS cap falls back")
	tf.check(fallback.hud_visible, "bad HUD visibility falls back")
	tf.check(not fallback.debug_overlay_visible, "bad overlay value falls back")

	tf.equal(fallback.graphics_preset, "medium", "invalid graphics preset falls back")
	tf.check(fallback.shadows_enabled, "invalid shadow override falls back")

	for key: String in GameSettings.EFFECTS:
		tf.check(fallback.effects[key], key + " defaults on when absent from older files")

	# Migration: a display.cfg from an earlier build remains readable.
	_cleanup([path])
	var legacy_config := ConfigFile.new()
	legacy_config.set_value("display", "mode", "fullscreen")
	legacy_config.save(legacy)
	var migrated := GameSettings.new(path, legacy)
	tf.equal(migrated.load_settings(), "", "legacy display preference is accepted")
	tf.equal(migrated.display_mode, "fullscreen", "legacy display mode migrates")
	tf.check(not FileAccess.file_exists(path), "migration does not rewrite until a preference changes")
	tf.equal(migrated.set_display_mode("fullscreen"), "", "migrated mode can be persisted")
	tf.check(FileAccess.file_exists(path), "saving creates the new settings file")

	var applied := GameSettings.new(path, legacy)
	applied.fps_limit = 45
	applied.vsync_enabled = false
	var previous_cap := Engine.max_fps
	applied.apply_engine_preferences()
	tf.equal(Engine.max_fps, 45, "engine FPS cap is applied from settings")
	Engine.max_fps = previous_cap
	_cleanup([path, legacy])
	tf.check(not FileAccess.file_exists(path) and not FileAccess.file_exists(legacy), "test settings files are cleaned up")

func _cleanup(paths: Array) -> void:
	for path: String in paths:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
