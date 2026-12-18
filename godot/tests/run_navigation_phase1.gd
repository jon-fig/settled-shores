extends SceneTree
const SUITES := [
	preload("res://tests/test_navigation_phase1.gd"),
	preload("res://tests/test_survival.gd"),
	preload("res://tests/test_villager_farming.gd"),
	preload("res://tests/test_farm_regressions.gd"),
	preload("res://tests/test_water.gd"),
]
func _initialize() -> void:
	InputActions.setup()
	var tf := TestFramework.new()
	for script: GDScript in SUITES:
		script.new().run(tf)
	quit(1 if tf.summary() else 0)
