class_name DisplaySettings
extends RefCounted
## Fullscreen uses the platform's exclusive mode. Borderless uses Godot's
## standard desktop fullscreen. Preferences belong to the machine, not a world.

const MODES := {"windowed": Window.MODE_WINDOWED, "fullscreen": Window.MODE_EXCLUSIVE_FULLSCREEN, "borderless": Window.MODE_FULLSCREEN}
## Internal presets cap the 3D render buffer, not the window. The window keeps
## the display mode's size; "native" renders at that size without scaling.
const INTERNAL_RESOLUTIONS := {
	"native": Vector2i.ZERO,
	"1280x720": Vector2i(1280, 720),
	"1366x768": Vector2i(1366, 768),
	"1600x900": Vector2i(1600, 900),
	"1920x1080": Vector2i(1920, 1080),
}
const INTERNAL_RESOLUTION_ORDER := ["native", "1280x720", "1366x768", "1600x900", "1920x1080"]
const DEFAULT_INTERNAL_RESOLUTION := "native"
const MIN_RENDER_SCALE := 0.1
const MAX_RENDER_SCALE := 2.0
const PATH := "user://display.cfg"
var preference_path: String
var selected := "windowed"
var _window_rect := Rect2i()
var _windowed_size := Vector2i(1280, 720)

func _init(path := PATH) -> void:
	preference_path = path

func restore(window: Window) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(preference_path) == OK:
		var value: Variant = cfg.get_value("display", "mode", "windowed")
		if MODES.has(value):
			apply(window, value, false)

func apply(window: Window, choice: String, persist := true) -> String:
	if not MODES.has(choice):
		return "Unknown display mode."
	if DisplayServer.get_name() != "headless":
		if window.mode == Window.MODE_WINDOWED and choice != "windowed":
			_window_rect = Rect2i(window.position, window.size)
			_windowed_size = window.size
		window.mode = MODES[choice]
		if choice == "windowed":
			window.size = _windowed_size
			if _window_rect.has_area():
				window.position = _window_rect.position
	selected = choice
	if persist:
		var cfg := ConfigFile.new()
		cfg.set_value("display", "mode", selected)
		if cfg.save(preference_path) != OK:
			return "Display changed, but the preference could not be saved."
	return ""

## Scales only the 3D render buffer. The window stays at its current size, so
## borderless can render above or below the desktop resolution while the UI
## remains at native window sharpness.
func apply_internal_resolution(window: Window, key: String) -> String:
	if not INTERNAL_RESOLUTIONS.has(key):
		return "Unknown internal resolution."
	if DisplayServer.get_name() != "headless":
		window.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		window.scaling_3d_scale = internal_resolution_scale(key, window.size)
	return ""

## The scale needed for a target internal size at the current window size.
## The smaller axis wins so the 3D buffer never exceeds the selected preset.
static func internal_resolution_scale(key: String, window_size: Vector2i) -> float:
	if key == DEFAULT_INTERNAL_RESOLUTION:
		return 1.0
	var target: Vector2i = INTERNAL_RESOLUTIONS.get(key, Vector2i.ZERO)
	if target.x <= 0 or target.y <= 0 or window_size.x <= 0 or window_size.y <= 0:
		return 1.0
	var scale := minf(
		float(target.x) / float(window_size.x),
		float(target.y) / float(window_size.y)
	)
	return clampf(scale, MIN_RENDER_SCALE, MAX_RENDER_SCALE)

static func internal_resolution_label(key: String) -> String:
	if key == DEFAULT_INTERNAL_RESOLUTION:
		return "Native (window size)"
	return key.replace("x", " × ")
