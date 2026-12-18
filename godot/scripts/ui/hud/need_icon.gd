class_name NeedIcon
extends Control
## Tiny original glyph for each survival reserve: a berry, a droplet and a
## lightning bolt. Drawn, not textured.

var kind := "satiety"

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(18, 18)

func setup(p_kind: String) -> void:
	kind = p_kind
	queue_redraw()

func _draw() -> void:
	var center := size * 0.5
	var scale_value := minf(size.x, size.y) * 0.5
	match kind:
		"hydration":
			var droplet := _poly([
				center + Vector2(0.0, -scale_value * 0.95),
				center + Vector2(scale_value * 0.68, scale_value * 0.10),
				center + Vector2(scale_value * 0.46, scale_value * 0.78),
				center + Vector2(0.0, scale_value * 0.92),
				center + Vector2(-scale_value * 0.46, scale_value * 0.78),
				center + Vector2(-scale_value * 0.68, scale_value * 0.10),
			])
			draw_colored_polygon(droplet, Color(0.38, 0.70, 0.94))
			draw_polyline(_closed(droplet), Color(0.10, 0.24, 0.38, 0.8), 1.0, true)
			draw_circle(center + Vector2(-scale_value * 0.18, scale_value * 0.30), scale_value * 0.14, Color(0.80, 0.92, 1.0, 0.8))
		"energy":
			var bolt := _poly([
				center + Vector2(scale_value * 0.18, -scale_value * 0.96),
				center + Vector2(-scale_value * 0.56, scale_value * 0.08),
				center + Vector2(-scale_value * 0.10, scale_value * 0.08),
				center + Vector2(-scale_value * 0.24, scale_value * 0.96),
				center + Vector2(scale_value * 0.58, -scale_value * 0.14),
				center + Vector2(scale_value * 0.10, -scale_value * 0.14),
			])
			draw_colored_polygon(bolt, Color(0.55, 0.88, 0.48))
			draw_polyline(_closed(bolt), Color(0.14, 0.30, 0.12, 0.8), 1.0, true)
		_:
			draw_circle(center + Vector2(0.0, scale_value * 0.10), scale_value * 0.72, Color(0.88, 0.36, 0.32))
			draw_circle(center + Vector2(-scale_value * 0.22, scale_value * 0.02), scale_value * 0.28, Color(1.0, 0.62, 0.52, 0.75))
			draw_line(
				center + Vector2(0.0, -scale_value * 0.52),
				center + Vector2(scale_value * 0.16, -scale_value * 0.98),
				Color(0.34, 0.58, 0.26),
				1.5
			)
			var leaf := _poly([
				center + Vector2(scale_value * 0.10, -scale_value * 0.92),
				center + Vector2(scale_value * 0.70, -scale_value * 0.72),
				center + Vector2(scale_value * 0.24, -scale_value * 0.42),
			])
			draw_colored_polygon(leaf, Color(0.42, 0.70, 0.32))

static func _poly(points: Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	for point: Vector2 in points:
		result.append(point)
	return result

static func _closed(points: PackedVector2Array) -> PackedVector2Array:
	var result := points.duplicate()
	if not result.is_empty():
		result.append(result[0])
	return result
