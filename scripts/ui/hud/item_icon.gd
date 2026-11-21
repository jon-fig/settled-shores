class_name ItemIcon
extends Control
## Tiny original item/block preview drawn with primitives.
##
## Blocks use a small isometric cube built from three flat polygons. Items use
## simple silhouettes (log, planks, stick, tool heads, berries, flask). No
## textures or third-party art are involved, so icons scale cleanly at any HUD
## resolution.

var block_id := -1
var item_id := ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(32, 32)

func show_block(id: int) -> void:
	block_id = id
	item_id = ""
	queue_redraw()

func show_item(id: String) -> void:
	item_id = id
	var voxel := Items.placeable_block(id)
	block_id = voxel if voxel != Blocks.AIR else -1
	queue_redraw()

func clear_icon() -> void:
	block_id = -1
	item_id = ""
	queue_redraw()

func _draw() -> void:
	if size.x <= 1.0 or size.y <= 1.0:
		return
	if block_id >= 0:
		_draw_block(block_id)
	elif item_id != "":
		_draw_item(item_id)

# ---------------------------------------------------------------------------
# Blocks
# ---------------------------------------------------------------------------

func _draw_block(id: int) -> void:
	var base := Blocks.get_color(id)
	var top := base.lightened(0.16)
	var left := base.darkened(0.24)
	var right := base.darkened(0.06)
	if id == Blocks.GRASS:
		top = Blocks.GRASS_TOP_COLOR
		left = Blocks.GRASS_SIDE_COLOR.darkened(0.22)
		right = Blocks.GRASS_SIDE_COLOR.darkened(0.04)
	elif id == Blocks.LEAVES:
		top = base.lightened(0.22)
		left = base.darkened(0.26)
		right = base.darkened(0.10)

	if id == Blocks.CRAFTING_TABLE:
		top = Blocks.TABLE_TOP_COLOR
	var center := size * 0.5
	var w := minf(size.x, size.y) * 0.36
	var top_half := w * 0.52
	var side_h := w * 0.92
	var top_y := center.y - side_h * 0.52 - top_half * 0.5

	var top_points := _poly([
		Vector2(center.x, top_y - top_half),
		Vector2(center.x + w, top_y),
		Vector2(center.x, top_y + top_half),
		Vector2(center.x - w, top_y),
	])
	var left_points := _poly([
		Vector2(center.x - w, top_y),
		Vector2(center.x, top_y + top_half),
		Vector2(center.x, top_y + top_half + side_h),
		Vector2(center.x - w, top_y + side_h),
	])
	var right_points := _poly([
		Vector2(center.x, top_y + top_half),
		Vector2(center.x + w, top_y),
		Vector2(center.x + w, top_y + side_h),
		Vector2(center.x, top_y + top_half + side_h),
	])

	var outline := Color(0.02, 0.025, 0.025, 0.55)
	draw_colored_polygon(top_points, top)
	draw_colored_polygon(left_points, left)
	draw_colored_polygon(right_points, right)
	_outline(top_points, outline)
	_outline(left_points, outline)
	_outline(right_points, outline)
	if id == Blocks.CRAFTING_TABLE:
		for shift: float in [0.33, 0.66]:
			draw_line(top_points[0].lerp(top_points[1], shift), top_points[3].lerp(top_points[2], shift), outline)
			draw_line(top_points[0].lerp(top_points[3], shift), top_points[1].lerp(top_points[2], shift), outline)
	# A faint top-face glint keeps the cube readable against dark slots.
	draw_line(
		Vector2(center.x - w * 0.55, top_y - top_half * 0.08),
		Vector2(center.x, top_y - top_half * 0.62),
		Color(1.0, 1.0, 1.0, 0.22),
		1.0
	)

# ---------------------------------------------------------------------------
# Items
# ---------------------------------------------------------------------------

func _draw_item(id: String) -> void:
	match id:
		"log":
			_draw_log()
		"plank":
			_draw_planks()
		"stick":
			_draw_stick()
		"stone":
			_draw_stone()
		"wooden_axe", "stone_axe":
			_draw_tool("axe", id.begins_with("stone"))
		"wooden_pickaxe", "stone_pickaxe":
			_draw_tool("pickaxe", id.begins_with("stone"))
		"food":
			_draw_berries()
		"water":
			_draw_flask(true)
		"empty_flask":
			_draw_flask(false)
		_:
			_draw_fallback()

func _draw_log() -> void:
	var cx := size.x * 0.5
	var top := size.y * 0.20
	var bottom := size.y * 0.80
	var radius := size.x * 0.17
	var bark := Color(0.36, 0.25, 0.14)
	var bark_light := Color(0.50, 0.36, 0.20)
	draw_rect(Rect2(cx - radius, top, radius * 2.0, bottom - top), bark)
	draw_rect(Rect2(cx - radius * 0.55, top + 2.0, radius * 0.5, bottom - top - 4.0), bark_light)
	draw_circle(Vector2(cx, top), radius, bark_light)
	draw_circle(Vector2(cx, top), radius * 0.62, Color(0.72, 0.57, 0.34))
	draw_arc(Vector2(cx, top), radius * 0.42, 0.0, TAU, 12, Color(0.48, 0.36, 0.21), 1.0)
	draw_circle(Vector2(cx, bottom), radius, bark.darkened(0.2))
	_outline(_circle_points(Vector2(cx, bottom), radius), Color(0.02, 0.02, 0.02, 0.4))

func _draw_planks() -> void:
	var base := Blocks.get_color(Blocks.PLANKS)
	for index in range(3):
		var y := size.y * (0.22 + index * 0.22)
		var offset := size.x * (0.02 if index % 2 == 0 else -0.03)
		var board := _poly([
			Vector2(size.x * 0.18 + offset, y),
			Vector2(size.x * 0.84 + offset, y),
			Vector2(size.x * 0.86 + offset, y + size.y * 0.16),
			Vector2(size.x * 0.20 + offset, y + size.y * 0.16),
		])
		draw_colored_polygon(board, base.darkened(0.10 if index % 2 == 0 else 0.0))
		_outline(board, Color(0.16, 0.11, 0.05, 0.6))
		draw_line(
			Vector2(size.x * 0.26 + offset, y + size.y * 0.08),
			Vector2(size.x * 0.78 + offset, y + size.y * 0.08),
			base.lightened(0.18),
			1.0
		)

func _draw_stick() -> void:
	var from := Vector2(size.x * 0.30, size.y * 0.82)
	var to := Vector2(size.x * 0.72, size.y * 0.18)
	draw_line(from, to, Color(0.15, 0.10, 0.05, 0.6), 6.0)
	draw_line(from, to, Color(0.62, 0.46, 0.25), 4.0)
	draw_line(from, to, Color(0.76, 0.60, 0.35), 1.5)

func _draw_stone() -> void:
	var base := Blocks.get_color(Blocks.COBBLESTONE)
	var points := _poly([
		Vector2(size.x * 0.20, size.y * 0.62),
		Vector2(size.x * 0.30, size.y * 0.30),
		Vector2(size.x * 0.64, size.y * 0.20),
		Vector2(size.x * 0.84, size.y * 0.46),
		Vector2(size.x * 0.74, size.y * 0.80),
		Vector2(size.x * 0.36, size.y * 0.84),
	])
	draw_colored_polygon(points, base)
	_outline(points, Color(0.10, 0.11, 0.12, 0.6))
	var glint := _poly([
		Vector2(size.x * 0.36, size.y * 0.40),
		Vector2(size.x * 0.56, size.y * 0.28),
		Vector2(size.x * 0.64, size.y * 0.36),
		Vector2(size.x * 0.42, size.y * 0.48),
	])
	draw_colored_polygon(glint, base.lightened(0.22))

func _draw_tool(kind: String, stone: bool) -> void:
	var handle_from := Vector2(size.x * 0.28, size.y * 0.86)
	var handle_to := Vector2(size.x * 0.70, size.y * 0.22)
	draw_line(handle_from, handle_to, Color(0.14, 0.09, 0.04, 0.7), 6.0)
	draw_line(handle_from, handle_to, Color(0.60, 0.43, 0.23), 4.0)
	var head_color := Color(0.62, 0.64, 0.66) if stone else Color(0.78, 0.62, 0.34)
	var head_dark := head_color.darkened(0.28)
	if kind == "axe":
		var head := _poly([
			Vector2(size.x * 0.48, size.y * 0.10),
			Vector2(size.x * 0.82, size.y * 0.06),
			Vector2(size.x * 0.88, size.y * 0.30),
			Vector2(size.x * 0.70, size.y * 0.38),
			Vector2(size.x * 0.56, size.y * 0.28),
		])
		draw_colored_polygon(head, head_color)
		_outline(head, head_dark)
	else:
		var head := _poly([
			Vector2(size.x * 0.22, size.y * 0.34),
			Vector2(size.x * 0.52, size.y * 0.14),
			Vector2(size.x * 0.86, size.y * 0.18),
			Vector2(size.x * 0.64, size.y * 0.30),
			Vector2(size.x * 0.44, size.y * 0.44),
			Vector2(size.x * 0.28, size.y * 0.46),
		])
		draw_colored_polygon(head, head_color)
		_outline(head, head_dark)

func _draw_berries() -> void:
	var red := Color(0.82, 0.26, 0.28)
	for entry: Dictionary in [
		{"at": Vector2(0.36, 0.60), "r": 0.15},
		{"at": Vector2(0.62, 0.55), "r": 0.16},
		{"at": Vector2(0.48, 0.78), "r": 0.14},
	]:
		var center := Vector2(size.x * float(entry.at.x), size.y * float(entry.at.y))
		var radius := size.x * float(entry.r)
		draw_circle(center, radius, red)
		draw_circle(center + Vector2(-radius * 0.25, -radius * 0.3), radius * 0.35, Color(1.0, 0.55, 0.50, 0.7))
	draw_line(Vector2(size.x * 0.48, size.y * 0.32), Vector2(size.x * 0.52, size.y * 0.52), Color(0.30, 0.55, 0.24), 2.0)
	var leaf := _poly([
		Vector2(size.x * 0.50, size.y * 0.32),
		Vector2(size.x * 0.68, size.y * 0.20),
		Vector2(size.x * 0.60, size.y * 0.36),
	])
	draw_colored_polygon(leaf, Color(0.36, 0.66, 0.30))

func _draw_flask(filled: bool) -> void:
	var glass := Color(0.70, 0.78, 0.80, 0.42)
	var outline := Color(0.88, 0.93, 0.94, 0.85)
	var neck := Rect2(size.x * 0.42, size.y * 0.12, size.x * 0.16, size.y * 0.24)
	var body := _poly([
		Vector2(size.x * 0.36, size.y * 0.34),
		Vector2(size.x * 0.64, size.y * 0.34),
		Vector2(size.x * 0.74, size.y * 0.50),
		Vector2(size.x * 0.74, size.y * 0.84),
		Vector2(size.x * 0.62, size.y * 0.90),
		Vector2(size.x * 0.38, size.y * 0.90),
		Vector2(size.x * 0.26, size.y * 0.84),
		Vector2(size.x * 0.26, size.y * 0.50),
	])
	draw_colored_polygon(body, glass)
	draw_rect(neck, glass)
	_outline(body, outline)
	draw_rect(neck, outline, false, 1.0)
	draw_rect(Rect2(size.x * 0.39, size.y * 0.06, size.x * 0.22, size.y * 0.08), Color(0.52, 0.54, 0.50))
	if filled:
		var water := _poly([
			Vector2(size.x * 0.31, size.y * 0.56),
			Vector2(size.x * 0.69, size.y * 0.56),
			Vector2(size.x * 0.71, size.y * 0.84),
			Vector2(size.x * 0.61, size.y * 0.88),
			Vector2(size.x * 0.39, size.y * 0.88),
			Vector2(size.x * 0.29, size.y * 0.84),
		])
		draw_colored_polygon(water, Color(0.24, 0.60, 0.86, 0.86))
		draw_line(Vector2(size.x * 0.34, size.y * 0.60), Vector2(size.x * 0.66, size.y * 0.60), Color(0.55, 0.82, 1.0, 0.55), 1.0)

func _draw_fallback() -> void:
	var rect := Rect2(size.x * 0.22, size.y * 0.22, size.x * 0.56, size.y * 0.56)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.42, 0.44, 0.42)
	style.border_color = Color(0.72, 0.70, 0.58, 0.7)
	style.set_border_width_all(1)
	style.set_corner_radius_all(3)
	draw_style_box(style, rect)

# ---------------------------------------------------------------------------
# Small draw helpers
# ---------------------------------------------------------------------------

static func _poly(points: Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	for point: Vector2 in points:
		result.append(point)
	return result

static func _circle_points(center: Vector2, radius: float, segments := 12) -> PackedVector2Array:
	var result := PackedVector2Array()
	for index in range(segments):
		var angle := TAU * float(index) / float(segments)
		result.append(center + Vector2(cos(angle), sin(angle)) * radius)
	return result

func _outline(points: PackedVector2Array, color: Color) -> void:
	if points.size() < 2:
		return
	var closed := points.duplicate()
	closed.append(points[0])
	draw_polyline(closed, color, 1.0, true)
