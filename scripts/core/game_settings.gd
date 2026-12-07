class_name GameSettings
extends RefCounted
## Machine-level preferences, stored separately from any world save.
##
## Display mode, internal resolution, V-Sync, FPS cap, graphics and HUD visibility belong to the player's
## machine, not to an individual world. The file is intentionally tolerant:
## missing or malformed keys fall back to the previous defaults, and an older
## `user://display.cfg` is read once when no display mode exists yet.

const PATH := "user://settings.cfg"
const LEGACY_DISPLAY_PATH := "user://display.cfg"
const SECTION := "settings"
const GRAPHICS_PRESETS := ["minimum", "low", "medium", "high", "ultra"]
const LEGACY_GRAPHICS_ALIASES := {"legacy": "minimum"}
const DEFAULT_GRAPHICS := "medium"
## Terrain texture resolution. `auto` follows the graphics preset, or can be
## overridden explicitly between 16 px (`legacy`) and 256 px (`ultra`).
const TEXTURE_QUALITIES := GraphicsConfig.TEXTURE_QUALITIES
const DEFAULT_TEXTURE_QUALITY := GraphicsConfig.TEXTURE_QUALITY_AUTO
const VEGETATION_QUALITIES := GraphicsConfig.VEGETATION_QUALITIES
const DEFAULT_VEGETATION_QUALITY := "auto"
## Rendering distance is a machine preference: it never enters a save and never
## changes generated terrain. See [DrawDistance] for the presets.
const DEFAULT_DRAW_DISTANCE := DrawDistance.DEFAULT_KEY

## Independent audio categories. Values are linear gains in [0, 1]; the master
## bus scales every category, so a category at full volume still respects the
## master setting. Defaults are the standard mix for the game.
const AUDIO_KEYS := ["master", "music", "ambience", "sfx"]
const AUDIO_DEFAULTS := {"master": 0.65, "music": 0.30, "ambience": 0.30, "sfx": 0.35}

var preference_path: String
var legacy_display_path: String
var display_mode := "windowed"
var internal_resolution := DisplaySettings.DEFAULT_INTERNAL_RESOLUTION
var vsync_enabled := true
var fps_limit := 0
var hud_visible := true
var debug_overlay_visible := false
var graphics_preset := DEFAULT_GRAPHICS
var texture_quality := DEFAULT_TEXTURE_QUALITY
var vegetation_quality := DEFAULT_VEGETATION_QUALITY
var draw_distance := DEFAULT_DRAW_DISTANCE
var audio := AUDIO_DEFAULTS.duplicate()
const EFFECTS := {"ao": "Voxel AO (rebuilds terrain)", "fog": "Distance fog", "clouds": "Moving clouds", "wind": "Vegetation sway", "water": "Water animation"}
var effects := EFFECTS.duplicate()
var shadows_enabled := true

## Optional external-AI preferences. Credentials are never stored here.
var ai_provider := LlmConfig.DEFAULT_PROVIDER
var ai_model := ""
var ai_enabled := false
var ai_max_output_tokens := LlmConfig.MAX_OUTPUT_TOKENS
var ai_requests_per_minute := LlmConfig.DEFAULT_RPM
var ai_tokens_per_minute := LlmConfig.DEFAULT_TPM
var ai_session_token_budget := 0

func _init(path := PATH, legacy_path := LEGACY_DISPLAY_PATH) -> void:
	for key: String in EFFECTS:
		effects[key] = true
	audio = AUDIO_DEFAULTS.duplicate()
	preference_path = path
	legacy_display_path = legacy_path

## Loads every known preference. Returns "" on success (including a missing
## file, which simply keeps defaults) or a human-readable error.
func load_settings() -> String:
	display_mode = "windowed"
	internal_resolution = DisplaySettings.DEFAULT_INTERNAL_RESOLUTION
	vsync_enabled = true
	fps_limit = 0
	hud_visible = true
	debug_overlay_visible = false
	graphics_preset = DEFAULT_GRAPHICS
	texture_quality = DEFAULT_TEXTURE_QUALITY
	vegetation_quality = DEFAULT_VEGETATION_QUALITY
	draw_distance = DEFAULT_DRAW_DISTANCE
	audio = AUDIO_DEFAULTS.duplicate()
	shadows_enabled = true
	for key: String in EFFECTS:
		effects[key] = true
	ai_provider = LlmConfig.DEFAULT_PROVIDER
	ai_model = ""
	ai_enabled = false
	ai_max_output_tokens = LlmConfig.MAX_OUTPUT_TOKENS
	ai_requests_per_minute = LlmConfig.DEFAULT_RPM
	ai_tokens_per_minute = LlmConfig.DEFAULT_TPM
	ai_session_token_budget = 0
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
		var internal_resolution_value: Variant = config.get_value(SECTION, "internal_resolution", internal_resolution)
		if internal_resolution_value is String and DisplaySettings.INTERNAL_RESOLUTIONS.has(internal_resolution_value):
			internal_resolution = String(internal_resolution_value)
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
		if preset is String:
			var normalized_preset := String(LEGACY_GRAPHICS_ALIASES.get(preset, preset))
			if GRAPHICS_PRESETS.has(normalized_preset):
				graphics_preset = normalized_preset
		var shadows: Variant = config.get_value(SECTION, "shadows_enabled", shadows_enabled)
		if shadows is bool:
			shadows_enabled = shadows
		var distance: Variant = config.get_value(SECTION, "draw_distance", draw_distance)
		if distance is String and DrawDistance.is_key(String(distance)):
			draw_distance = String(distance)
		var quality: Variant = config.get_value(SECTION, "texture_quality", texture_quality)
		if quality is String and TEXTURE_QUALITIES.has(quality):
			texture_quality = String(quality)
		var veg_quality: Variant = config.get_value(SECTION, "vegetation_quality", vegetation_quality)
		if veg_quality is String and VEGETATION_QUALITIES.has(veg_quality):
			vegetation_quality = String(veg_quality)
		for audio_key: String in AUDIO_KEYS:
			var stored: Variant = config.get_value(SECTION, "audio_" + audio_key, audio[audio_key])
			if (stored is float or stored is int) and is_finite(float(stored)) and float(stored) >= 0.0 and float(stored) <= 1.0:
				audio[audio_key] = float(stored)
		var ai_provider_value: Variant = config.get_value(SECTION, "ai_provider", ai_provider)
		if ai_provider_value is String and LlmConfig.is_provider(ai_provider_value):
			ai_provider = String(ai_provider_value)
		var ai_model_value: Variant = config.get_value(SECTION, "ai_model", ai_model)
		if ai_model_value is String and String(ai_model_value).length() <= 120:
			ai_model = String(ai_model_value).strip_edges()
		var ai_enabled_value: Variant = config.get_value(SECTION, "ai_enabled", ai_enabled)
		if ai_enabled_value is bool:
			ai_enabled = bool(ai_enabled_value)
		var ai_output: Variant = config.get_value(SECTION, "ai_max_output_tokens", ai_max_output_tokens)
		if (ai_output is int or ai_output is float) and float(ai_output) == floorf(float(ai_output)):
			ai_max_output_tokens = clampi(int(ai_output), 32, 2048)
		var ai_rpm: Variant = config.get_value(SECTION, "ai_requests_per_minute", ai_requests_per_minute)
		if (ai_rpm is int or ai_rpm is float) and float(ai_rpm) == floorf(float(ai_rpm)):
			ai_requests_per_minute = clampi(int(ai_rpm), 1, 240)
		var ai_tpm: Variant = config.get_value(SECTION, "ai_tokens_per_minute", ai_tokens_per_minute)
		if (ai_tpm is int or ai_tpm is float) and float(ai_tpm) == floorf(float(ai_tpm)):
			ai_tokens_per_minute = clampi(int(ai_tpm), 256, 500000)
		var ai_session: Variant = config.get_value(SECTION, "ai_session_token_budget", ai_session_token_budget)
		if (ai_session is int or ai_session is float) and float(ai_session) == floorf(float(ai_session)):
			ai_session_token_budget = clampi(int(ai_session), 0, 10000000)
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
	config.set_value(SECTION, "internal_resolution", internal_resolution)
	config.set_value(SECTION, "vsync", vsync_enabled)
	config.set_value(SECTION, "fps_limit", fps_limit)
	config.set_value(SECTION, "hud_visible", hud_visible)
	config.set_value(SECTION, "debug_overlay_visible", debug_overlay_visible)
	config.set_value(SECTION, "graphics_preset", graphics_preset)
	config.set_value(SECTION, "texture_quality", texture_quality)
	config.set_value(SECTION, "vegetation_quality", vegetation_quality)
	config.set_value(SECTION, "draw_distance", draw_distance)
	config.set_value(SECTION, "shadows_enabled", shadows_enabled)
	for audio_key: String in AUDIO_KEYS:
		config.set_value(SECTION, "audio_" + audio_key, float(audio[audio_key]))
	config.set_value(SECTION, "ai_provider", ai_provider)
	config.set_value(SECTION, "ai_model", ai_model)
	config.set_value(SECTION, "ai_enabled", ai_enabled)
	config.set_value(SECTION, "ai_max_output_tokens", ai_max_output_tokens)
	config.set_value(SECTION, "ai_requests_per_minute", ai_requests_per_minute)
	config.set_value(SECTION, "ai_tokens_per_minute", ai_tokens_per_minute)
	config.set_value(SECTION, "ai_session_token_budget", ai_session_token_budget)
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

func set_internal_resolution(key: String) -> String:
	if not DisplaySettings.INTERNAL_RESOLUTIONS.has(key):
		return "Unknown internal resolution."
	internal_resolution = key
	return save_settings()

func internal_resolution_size() -> Vector2i:
	return DisplaySettings.INTERNAL_RESOLUTIONS.get(
		internal_resolution,
		DisplaySettings.INTERNAL_RESOLUTIONS[DisplaySettings.DEFAULT_INTERNAL_RESOLUTION]
	)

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

## Terrain atlas resolution preference. `auto` follows the graphics preset, so
## Low keeps the 16 px fallback without the player choosing it explicitly.
func set_texture_quality(value: String) -> String:
	if not TEXTURE_QUALITIES.has(value):
		return "Unknown texture quality."
	texture_quality = value
	return save_settings()

func set_vegetation_quality(value: String) -> String:
	if not VEGETATION_QUALITIES.has(value):
		return "Unknown vegetation quality."
	vegetation_quality = value
	return save_settings()

func set_draw_distance(key: String) -> String:
	if not DrawDistance.is_key(key):
		return "Unknown draw distance."
	draw_distance = key
	return save_settings()

## Updates one audio category (master, music, ambience or sfx) and persists it.
func set_audio_volume(key: String, value: float) -> String:
	if not AUDIO_KEYS.has(key):
		return "Unknown audio category."
	if not is_finite(value) or value < 0.0 or value > 1.0:
		return "Audio volume must be between 0 and 100 percent."
	audio[key] = value
	return save_settings()

func audio_volume(key: String) -> float:
	return float(audio.get(key, 0.0))

func set_ai_provider(value: String) -> String:
	if not LlmConfig.is_provider(value):
		return "Unknown AI provider."
	ai_provider = value
	return save_settings()

func set_ai_model(value: String) -> String:
	var clean := value.strip_edges()
	if clean.length() > 120:
		return "The model identifier is too long."
	for index in range(clean.length()):
		var code := clean.unicode_at(index)
		if code < 32 or (code >= 127 and code <= 159):
			return "The model identifier contains a control character."
	ai_model = clean
	return save_settings()

func set_ai_enabled(value: bool) -> String:
	ai_enabled = value
	return save_settings()

func set_ai_budget(key: String, value: int) -> String:
	match key:
		"max_output_tokens":
			ai_max_output_tokens = clampi(value, 32, 2048)
		"requests_per_minute":
			ai_requests_per_minute = clampi(value, 1, 240)
		"tokens_per_minute":
			ai_tokens_per_minute = clampi(value, 256, 500000)
		"session_token_budget":
			ai_session_token_budget = clampi(value, 0, 10000000)
		_:
			return "Unknown AI budget setting."
	return save_settings()

## Applies engine-level preferences. Display mode and internal resolution are
## applied by DisplaySettings because it owns the window transitions.
func apply_engine_preferences() -> void:
	Engine.max_fps = fps_limit
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_ENABLED if vsync_enabled else DisplayServer.VSYNC_DISABLED
		)

func as_dictionary() -> Dictionary:
	return {
		"display_mode": display_mode,
		"internal_resolution": internal_resolution,
		"vsync": vsync_enabled,
		"fps_limit": fps_limit,
		"hud_visible": hud_visible,
		"graphics_preset": graphics_preset,
		"texture_quality": texture_quality,
		"vegetation_quality": vegetation_quality,
		"draw_distance": draw_distance,
		"shadows_enabled": shadows_enabled,
		"audio": audio.duplicate(),
		"effects": effects.duplicate(),
		"debug_overlay_visible": debug_overlay_visible,
		"ai_provider": ai_provider,
		"ai_model": ai_model,
		"ai_enabled": ai_enabled,
		"ai_max_output_tokens": ai_max_output_tokens,
		"ai_requests_per_minute": ai_requests_per_minute,
		"ai_tokens_per_minute": ai_tokens_per_minute,
		"ai_session_token_budget": ai_session_token_budget,
	}
