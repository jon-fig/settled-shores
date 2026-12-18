extends SceneTree
## Focused Round 4 cooking suite.
## Run with: godot --headless --path godot --script res://tests/run_cooking_round4.gd

const SUITE := preload("res://tests/test_cooking_round4.gd")

func _initialize() -> void:
	InputActions.setup()
	var framework := TestFramework.new()
	SUITE.new().run(framework)
	quit(1 if framework.summary() > 0 else 0)
