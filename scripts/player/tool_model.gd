extends MeshInstance3D
## The hotbar and the two 3D owners use the same 16px sprite. Only exposed
## faces of the extruded pixels are emitted, in a single cached mesh per item.

const SHEET: Image = preload("res://assets/items/tools.png")
const SPRITE_CELLS := {
	"wooden_axe": Vector2i(0, 0), "wooden_pickaxe": Vector2i(1, 0),
	"stone_axe": Vector2i(0, 1), "stone_pickaxe": Vector2i(1, 1),
}
const SUPPLIES: Image = preload("res://assets/items/supplies.png")
const CONSUMABLE_CELLS := {"food": 1, "water": 2, "empty_flask": 3}
const PIXEL := 0.036
static var _icons: Dictionary = {}
static var _meshes: Dictionary = {}
static var _world_material: StandardMaterial3D

func _init() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _world_material == null:
		_world_material = StandardMaterial3D.new()
		_world_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_world_material.vertex_color_use_as_albedo = true
	material_override = _world_material

static func _sprite(id: String) -> Image:
	if id == "stick":
		return SUPPLIES.get_region(Rect2i(0, 0, 16, 16))
	if CONSUMABLE_CELLS.has(id):
		return SUPPLIES.get_region(Rect2i(int(CONSUMABLE_CELLS[id]) * 16, 0, 16, 16))
	return SHEET.get_region(Rect2i(Vector2i(SPRITE_CELLS[id]) * 16, Vector2i(16, 16)))

static func icon(id: String) -> Texture2D:
	if not _icons.has(id):
		_icons[id] = ImageTexture.create_from_image(_sprite(id))
	return _icons[id]

func equip(id: String) -> void:
	visible = SPRITE_CELLS.has(id) or CONSUMABLE_CELLS.has(id)
	if not visible:
		mesh = null
		return
	if not _meshes.has(id):
		# Both sprites share the same diagonal handle; the grip sits on it.
		_meshes[id] = _extrude(_sprite(id), Vector2(11.0, 12.0))
	mesh = _meshes[id]

static func _extrude(sprite: Image, grip: Vector2) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bounds := Rect2i(Vector2i.ZERO, sprite.get_size())
	for y in range(bounds.size.y):
		for x in range(bounds.size.x):
			var color := sprite.get_pixel(x, y)
			if color.a < 0.5:
				continue
			var origin := Vector3(x - grip.x, grip.y - y - 1.0, -1.0)
			for face: Dictionary in ChunkMesher.FACES:
				var normal: Vector3i = face.normal
				var neighbour := Vector2i(x + normal.x, y - normal.y)
				if normal.z == 0 and bounds.has_point(neighbour) and sprite.get_pixelv(neighbour).a > 0.5:
					continue
				var value := 1.0 if normal.z != 0 else (0.91 if normal.y > 0 else 0.73)
				var face_color := color.darkened(1.0 - value)
				for index: int in ChunkMesher.QUAD_ORDER:
					var corner: Vector3 = face.corners[index]
					surface.set_color(face_color)
					surface.set_normal(Vector3(normal))
					surface.add_vertex((origin + corner * Vector3(1, 1, 1.6)) * PIXEL)
	return surface.commit()
