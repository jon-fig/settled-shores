extends SceneTree
## Focused runner for the Round 7 Custom-generation and balance work.
##
##   godot --headless --path godot --script res://tests/run_round7_tests.gd

const SUITES := [
	preload("res://tests/test_round7_world.gd"),
]

func _initialize() -> void:
	print("=== Round 7 Custom generation and balance checks ===")
	InputActions.setup()
	var tf := TestFramework.new()
	for suite_script: GDScript in SUITES:
		var suite: RefCounted = suite_script.new()
		suite.run(tf)
	var failures := tf.summary()
	quit(1 if failures > 0 else 0)
