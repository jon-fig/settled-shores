class_name DisplaySettings
extends RefCounted
## Fullscreen uses the platform's exclusive mode. Borderless uses Godot's
## standard desktop fullscreen. Preferences belong to the machine, not a world.

const MODES := {"windowed": Window.MODE_WINDOWED, "fullscreen": Window.MODE_EXCLUSIVE_FULLSCREEN, "borderless": Window.MODE_FULLSCREEN}
const PATH := "user://display.cfg"
var preference_path: String
var selected := "windowed"
var _window_rect := Rect2i()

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
		window.mode = MODES[choice]
		if choice == "windowed" and _window_rect.has_area():
			window.size = _window_rect.size
			window.position = _window_rect.position
	selected = choice
	if persist:
		var cfg := ConfigFile.new()
		cfg.set_value("display", "mode", selected)
		if cfg.save(preference_path) != OK:
			return "Display changed, but the preference could not be saved."
	return ""
