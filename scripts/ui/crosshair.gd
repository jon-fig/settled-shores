class_name Crosshair
extends Control
## Minimal drawn crosshair: four short lines around a gap.

const COLOR := Color(1.0, 1.0, 1.0, 0.9)
const OUTLINE := Color(0.0, 0.0, 0.0, 0.6)
const GAP := 3.0
const LENGTH := 6.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(18, 18)

func _draw() -> void:
	var center := size * 0.5
	for offset: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		var from := center + offset * GAP
		var to := center + offset * (GAP + LENGTH)
		draw_line(from, to, OUTLINE, 4.0)
		draw_line(from, to, COLOR, 2.0)
