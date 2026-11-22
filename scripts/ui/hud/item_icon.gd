class_name ItemIcon
extends Control
## Inventory and hotbar share the terrain tiles and the silhouettes of held tools.

const ToolModel := preload("res://scripts/player/tool_model.gd")

var block_id := -1
var item_id := ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(32, 32)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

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
	show_block(-1)

func _draw() -> void:
	var side := minf(size.x, size.y)
	if side < 2.0:
		return
	var center := size * 0.5
	var extent := Vector2.ONE * maxf(1.0, roundf(side * 0.88))
	var rect := Rect2(((size - extent) * 0.5).round(), extent)
	if block_id >= 0:
		var across := Vector2(side * 0.37, 0.0)
		var rise := Vector2(0.0, -side * 0.18)
		var drop := Vector2(0.0, side * 0.36)
		var middle := center - drop * 0.5
		_draw_face([middle + rise, middle + across, middle - rise, middle - across], Vector3i.UP, 1.0)
		_draw_face([middle - across, middle - rise, middle - rise + drop, middle - across + drop], Vector3i.LEFT, 0.72)
		_draw_face([middle - rise, middle + across, middle + across + drop, middle - rise + drop], Vector3i.BACK, 0.88)
	elif item_id == "bed":
		draw_rect(Rect2(center + Vector2(-0.42, -0.04) * side, Vector2(0.84, 0.27) * side), Color("#845735"))
		draw_rect(Rect2(center + Vector2(-0.42, -0.19) * side, Vector2(0.25, 0.19) * side), Color("#f4e6c9"))
		draw_rect(Rect2(center + Vector2(-0.17, -0.19) * side, Vector2(0.59, 0.19) * side), Color("#397d73"))
	elif Items.is_equippable(item_id):
		# The tool sprites are already drawn on the diagonal.
		draw_texture_rect(ToolModel.icon(item_id), Rect2(center - extent * 0.5, extent), false)
	elif ToolModel.CONSUMABLE_CELLS.has(item_id) or item_id == "stick":
		draw_texture_rect(ToolModel.icon(item_id), rect, false)
	elif item_id != "":
		draw_rect(rect.grow(-side * 0.18), Color("#777a70"))

func _draw_face(points: PackedVector2Array, normal: Vector3i, shade: float) -> void:
	var tile := Blocks.face_uv_rect(block_id, normal)
	var uvs := PackedVector2Array([
		tile.position, tile.position + Vector2(tile.size.x, 0), tile.end, tile.position + Vector2(0, tile.size.y),
	])
	var tint := Color(shade, shade, shade)
	if block_id in [Blocks.SAND, Blocks.GRAVEL]:
		tint *= Blocks.get_color(block_id).lightened(0.22)
	draw_polygon(points, PackedColorArray([tint]), uvs, Blocks.TERRAIN_ATLAS)
