extends SceneTree

func _initialize() -> void:
	var tf := TestFramework.new()
	preload("res://tests/test_streaming_round3.gd").new().run(tf)
	quit(1 if tf.summary() != 0 else 0)
