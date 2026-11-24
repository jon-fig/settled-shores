class_name GameSettings
extends RefCounted
## Machine-level preferences, stored separately from any world save.
##
## Display mode, V-Sync, FPS cap, graphics and HUD visibility belong to the player's
## machine, not to an individual world. The file is intentionally tolerant:
## missing or malformed keys fall back to the previous defaults, and an older
## `user://display.cfg` is read once when no display mode exists yet.

const PATH := "user://settings.cfg"
const LEGACY_DISPLAY_PATH := "user://display.cfg"
const SECTION := "settings"
const GRAPHICS_PRESETS := ["low", "medium", "high"]
const DEFAULT_GRAPHICS := "medium"

var preference_path: String
var legacy_display_path: String
var display_mode := "windowed"
var vsync_enabled := true
var fps_limit := 0
var hud_visible := true
var debug_overlay_visible := false
var graphics_preset := DEFAULT_GRAPHICS
const EFFECTS := {"ao": "Voxel AO (rebuilds terrain)", "fog": "Distance fog", "clouds": "Moving clouds", "wind": "Vegetation sway"}
var effects := EFFECTS.duplicate()
var shadows_enabled := true

func _init(path := PATH, legacy_path := LEGACY_DISPLAY_PATH) -> void:
	for key: String in EFFECTS:
		effects[key] = true
	preference_path = path
	legacy_display_path = legacy_path

## Loads every known preference. Returns "" on success (including a missing
## file, which simply keeps defaults) or a human-readable error.
func load_settings() -> String:
	display_mode = "windowed"
	vsync_enabled = true
	fps_limit = 0
	hud_visible = true
	debug_overlay_visible = false
	graphics_preset = DEFAULT_GRAPHICS
	shadows_enabled = true
	for key: String in EFFECTS:
		effects[key] = true
	var has_display := false

	var config := ConfigFile.new()
	var error := config.load(preference_path)
	if error == OK:
		for key: String in EFFECTS:
			var enabled: Variant = config.get_value(SECTION, key, true)
			effects[key] = enabled if enabled is bool else true
		var value: Variant = config.get_value(SECTION, "display_mode", display_mode)
		if typeof(value) == TYPE_STRING and DisplaySettings.MODES.has(value):
			display_mode = String(value)
			has_display = true
		var vsync: Variant = config.get_value(SECTION, "vsync", vsync_enabled)
		if typeof(vsync) == TYPE_BOOL:
			vsync_enabled = bool(vsync)
		var cap: Variant = config.get_value(SECTION, "fps_limit", fps_limit)
		if (typeof(cap) == TYPE_INT or typeof(cap) == TYPE_FLOAT) and is_finite(float(cap)) and float(cap) == floorf(float(cap)) and float(cap) >= 0.0 and float(cap) <= 10000.0:
			fps_limit = int(cap)
		var hud: Variant = config.get_value(SECTION, "hud_visible", hud_visible)
		if typeof(hud) == TYPE_BOOL:
			hud_visible = bool(hud)
		var debug: Variant = config.get_value(SECTION, "debug_overlay_visible", debug_overlay_visible)
		if typeof(debug) == TYPE_BOOL:
			debug_overlay_visible = bool(debug)
		var preset: Variant = config.get_value(SECTION, "graphics_preset", graphics_preset)
		if preset is String and GRAPHICS_PRESETS.has(preset):
			graphics_preset = preset
		var shadows: Variant = config.get_value(SECTION, "shadows_enabled", shadows_enabled)
		if shadows is bool:
			shadows_enabled = shadows
	elif error != ERR_FILE_NOT_FOUND and FileAccess.file_exists(preference_path):
		return "could not read settings (%s)" % error_string(error)

	if not has_display:
		var legacy := ConfigFile.new()
		if legacy.load(legacy_display_path) == OK:
			var value: Variant = legacy.get_value("display", "mode", "")
			if typeof(value) == TYPE_STRING and DisplaySettings.MODES.has(value):
				display_mode = String(value)
	return ""

## Writes all preferences. Returns "" on success or a save error.
func save_settings() -> String:
	var config := ConfigFile.new()
	config.set_value(SECTION, "display_mode", display_mode)
	config.set_value(SECTION, "vsync", vsync_enabled)
	config.set_value(SECTION, "fps_limit", fps_limit)
	config.set_value(SECTION, "hud_visible", hud_visible)
	config.set_value(SECTION, "debug_overlay_visible", debug_overlay_visible)
	config.set_value(SECTION, "graphics_preset", graphics_preset)
	config.set_value(SECTION, "shadows_enabled", shadows_enabled)
	for key: String in EFFECTS:
		config.set_value(SECTION, key, effects.get(key, true))
	var error := config.save(preference_path)
	if error != OK:
		return "could not save settings (%s)" % error_string(error)
	return ""

func set_display_mode(mode: String) -> String:
	if not DisplaySettings.MODES.has(mode):
		return "Unknown display mode."
	display_mode = mode
	return save_settings()

func set_vsync(enabled: bool) -> String:
	vsync_enabled = enabled
	return save_settings()

func set_fps_limit(cap: int) -> String:
	if cap < 0 or cap > 10000:
		return "FPS cap must be between 0 and 10000."
	fps_limit = cap
	return save_settings()

func set_hud_visible(visible: bool) -> String:
	hud_visible = visible
	return save_settings()

func set_debug_overlay_visible(visible: bool) -> String:
	debug_overlay_visible = visible
	return save_settings()

func set_graphics_preset(preset: String) -> String:
	if not GRAPHICS_PRESETS.has(preset):
		return "Unknown graphics preset."
	graphics_preset = preset
	return save_settings()

func set_shadows_enabled(enabled: bool) -> String:
	shadows_enabled = enabled
	return save_settings()

## Applies engine-level preferences. Display mode is applied by DisplaySettings
## because it owns the window-mode transitions.
func apply_engine_preferences() -> void:
	Engine.max_fps = fps_limit
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_ENABLED if vsync_enabled else DisplayServer.VSYNC_DISABLED
		)

func as_dictionary() -> Dictionary:
	return {
		"display_mode": display_mode,
		"vsync": vsync_enabled,
		"fps_limit": fps_limit,
		"hud_visible": hud_visible,
		"graphics_preset": graphics_preset,
		"shadows_enabled": shadows_enabled,
		"effects": effects.duplicate(),
		"debug_overlay_visible": debug_overlay_visible,
	}
