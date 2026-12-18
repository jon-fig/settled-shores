extends SceneTree
## Focused runner for the Round 6 world-scale and chunk-management work.
##
##   godot --headless --path godot --script res://tests/run_round6_tests.gd

const SUITES := [
	preload("res://tests/test_round6_world_scale.gd"),
	preload("res://tests/test_generation_v8.gd"),
	preload("res://tests/test_natural_save.gd"),
	preload("res://tests/test_round4_vegetation.gd"),
	preload("res://tests/test_round5_world.gd"),
	preload("res://tests/test_water_surface.gd"),
]

func _initialize() -> void:
	print("=== Round 6 world scale checks ===")
	InputActions.setup()
	var tf := TestFramework.new()
	for suite_script: GDScript in SUITES:
		var suite: RefCounted = suite_script.new()
		suite.run(tf)
	var failures := tf.summary()
	quit(1 if failures > 0 else 0)
