extends SceneTree
## Focused Milestone 6.0 runner:
##   godot --headless --path godot --script res://tests/run_llm.gd
##
## Runs the LLM unit checks, then the scene-level mock gather/chat integration.

const UNIT := preload("res://tests/test_llm.gd")
const SCENE := preload("res://tests/llm_smoke.gd")

var _tf: TestFramework
var _main: Node

func _initialize() -> void:
	print("=== Settled Shores LLM suite ===")
	InputActions.setup()
	_tf = TestFramework.new()
	UNIT.new().run(_tf)
	_run_scene.call_deferred()

func _run_scene() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	_main = packed.instantiate()
	var save_path := "user://test_llm_save_%d.json" % OS.get_process_id()
	var display_path := "user://test_llm_display_%d.cfg" % OS.get_process_id()
	var settings_path := "user://test_llm_session_%d.cfg" % OS.get_process_id()
	_main.save_path = save_path
	_main.display = DisplaySettings.new(display_path)
	_main.settings_path = settings_path
	root.add_child(_main)
	await SCENE.new().run(_tf, _main)
	_main.dev_console.close()
	root.remove_child(_main)
	_main.free()
	for path: String in [save_path, save_path + ".bak", save_path + ".tmp", display_path, settings_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	var failures: int = _tf.summary()
	if failures == 0:
		print("All LLM checks passed.")
	else:
		printerr("%d LLM check(s) failed." % failures)
	quit(0 if failures == 0 else 1)
