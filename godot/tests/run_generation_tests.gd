extends SceneTree
## Focused runner for the natural-world generation suite.
##
##   godot --headless --path godot --script res://tests/run_generation_tests.gd
##
## The temporary world-overhaul testing policy avoids the full regression suite
## during intermediate rounds; this exercises the generator contract directly.

const SUITES := [
	preload("res://tests/test_generation_v8.gd"),
	preload("res://tests/test_natural_save.gd"),
	preload("res://tests/test_round4_vegetation.gd"),
]

func _initialize() -> void:
	print("=== Natural-world generation checks ===")
	InputActions.setup()
	var tf := TestFramework.new()
	for suite_script: GDScript in SUITES:
		var suite: RefCounted = suite_script.new()
		suite.run(tf)
	var failures := tf.summary()
	quit(1 if failures > 0 else 0)
