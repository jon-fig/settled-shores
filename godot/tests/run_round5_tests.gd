extends SceneTree
## Focused runner for the natural-world overhaul rounds. Deliberately excludes
## the full regression suite under the temporary overhaul testing policy.

const SUITES := [
	preload("res://tests/test_generation_v8.gd"),
	preload("res://tests/test_natural_save.gd"),
	preload("res://tests/test_round4_vegetation.gd"),
	preload("res://tests/test_round5_world.gd"),
	preload("res://tests/test_water_surface.gd"),
	preload("res://tests/test_water_rebuild.gd"),
	preload("res://tests/test_agriculture.gd"),
]

func _initialize() -> void:
	InputActions.setup()
	var tf := TestFramework.new()
	for suite_script: GDScript in SUITES:
		var suite: RefCounted = suite_script.new()
		suite.run(tf)
	var failures := tf.summary()
	quit(1 if failures > 0 else 0)
