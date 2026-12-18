class_name NeedMeter
extends Control
## Compact horizontal meter. Draws its own track, fill and critical marker so no
## ProgressBar theme overrides are needed.

const TRACK := Color(0.02, 0.03, 0.035, 0.82)
const CRITICAL := 0.12

var ratio := 1.0
## Pending restoration drawn as a subtle secondary segment after the fill, so
## gradual nutrition is visible without replacing the live reserve reading.
var pending_ratio := 0.0
var fill_color := Color(0.9, 0.7, 0.35)

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(84, 10)

func set_ratio(value: float) -> void:
	ratio = clampf(value, 0.0, 1.0)
	queue_redraw()

func set_pending(value: float) -> void:
	pending_ratio = clampf(value, 0.0, 1.0)
	queue_redraw()

func set_fill_color(color: Color) -> void:
	fill_color = color
	queue_redraw()

func _draw() -> void:
	var bar := Rect2(0.0, 0.0, maxf(1.0, size.x), maxf(4.0, size.y))
	draw_rect(bar, TRACK)
	if ratio > 0.0:
		var fill := Rect2(bar.position, Vector2(bar.size.x * ratio, bar.size.y))
		draw_rect(fill, fill_color)
		draw_rect(Rect2(fill.position, Vector2(fill.size.x, maxf(1.0, fill.size.y * 0.30))), fill_color.lightened(0.28))
	var pending_end := minf(1.0, ratio + pending_ratio)
	if pending_ratio > 0.0 and pending_end > ratio:
		var segment := Rect2(bar.position.x + bar.size.x * ratio, bar.position.y, bar.size.x * (pending_end - ratio), bar.size.y)
		draw_rect(segment, Color(fill_color.lightened(0.35), 0.42))
		draw_rect(Rect2(segment.position, Vector2(segment.size.x, maxf(1.0, segment.size.y * 0.35))), Color(fill_color.lightened(0.55), 0.7))
	var marker_x := bar.position.x + bar.size.x * CRITICAL
	draw_line(
		Vector2(marker_x, bar.position.y - 1.0),
		Vector2(marker_x, bar.end.y + 1.0),
		Color(1.0, 1.0, 1.0, 0.28),
		1.0
	)
