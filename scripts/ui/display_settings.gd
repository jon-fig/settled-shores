class_name DisplaySettings
extends RefCounted
## Fullscreen uses the platform's exclusive mode. Borderless uses Godot's
## standard desktop fullscreen. Preferences belong to the machine, not a world.

const MODES := {"windowed": Window.MODE_WINDOWED, "fullscreen": Window.MODE_EXCLUSIVE_FULLSCREEN, "borderless": Window.MODE_FULLSCREEN}
## Windowed presets are capped at Full HD. Fullscreen modes use the display's
## own resolution; the selected preset is restored when returning to a window.
const RESOLUTIONS := {
	"1280x720": Vector2i(1280, 720),
	"1366x768": Vector2i(1366, 768),
	"1600x900": Vector2i(1600, 900),
	"1920x1080": Vector2i(1920, 1080),
}
const RESOLUTION_ORDER := ["1280x720", "1366x768", "1600x900", "1920x1080"]
const DEFAULT_RESOLUTION := "1280x720"
const PATH := "user://display.cfg"
var preference_path: String
var selected := "windowed"
var _window_rect := Rect2i()
var _windowed_size: Vector2i = RESOLUTIONS[DEFAULT_RESOLUTION]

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

## Applies a windowed-size preset. In fullscreen the chosen size is remembered
## for the next windowed transition instead of forcing an exclusive mode size.
func apply_resolution(window: Window, key: String) -> String:
	if not RESOLUTIONS.has(key):
		return "Unknown window resolution."
	_windowed_size = RESOLUTIONS[key]
	if _window_rect.has_area():
		_window_rect.size = _windowed_size
	if DisplayServer.get_name() != "headless" and window.mode == Window.MODE_WINDOWED:
		window.size = _windowed_size
	return ""

static func resolution_label(key: String) -> String:
	return key.replace("x", " × ")
