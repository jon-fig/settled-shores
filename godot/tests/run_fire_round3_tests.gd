extends SceneTree

func _initialize() -> void:
	InputActions.setup()
	var framework := TestFramework.new()
	var suite := preload("res://tests/test_fire_round3.gd").new()
	suite.run(framework)
	quit(framework.summary())
