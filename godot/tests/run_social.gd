extends SceneTree
## Focused runner for the social pipeline. The full suite still includes it.
##   godot --headless --path godot --script res://tests/run_social.gd

func _initialize() -> void:
	InputActions.setup()
	var framework := TestFramework.new()
	preload("res://tests/test_social.gd").new().run(framework)
	var failures := framework.summary()
	quit(1 if failures > 0 else 0)
