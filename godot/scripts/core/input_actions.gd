class_name InputActions
extends RefCounted
## Registers the game's input actions at runtime.
##
## Registering in code keeps project.godot readable and avoids hand-written
## serialized input events. setup() is idempotent and uses physical key codes so
## the bindings work on non-QWERTY layouts too.

const BINDINGS := {
	"move_forward": [KEY_W],
	"move_back": [KEY_S],
	"move_left": [KEY_A],
	"move_right": [KEY_D],
	"jump": [KEY_SPACE],
	"sprint": [KEY_SHIFT],
	"crouch": [KEY_CTRL],
	"inventory": [KEY_I],
	"release_mouse": [KEY_ESCAPE],
	"save_world": [KEY_F5],
	"reload_world": [KEY_F9],
	"toggle_help": [KEY_H],
	"toggle_hud": [KEY_F1],
	"toggle_debug_overlay": [KEY_F3],
	"toggle_structure_mode": [KEY_B],
	"rotate_structure": [KEY_R],
	"toggle_viewmodel": [KEY_V],
	"interact": [KEY_E],
	"cook": [KEY_F],
	"chat": [KEY_T],
}

static func setup() -> void:
	for action: String in BINDINGS.keys():
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		if not InputMap.action_get_events(action).is_empty():
			continue
		for key: int in BINDINGS[action]:
			var event := InputEventKey.new()
			event.physical_keycode = key
			InputMap.action_add_event(action, event)
