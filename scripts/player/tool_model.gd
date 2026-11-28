extends MeshInstance3D
## Shared item artwork and cached meshes for both equipment attachments.
const SHEET: Texture2D = preload("res://assets/items/family.svg")
const CELLS := ["stone_pickaxe", "stone_axe", "food", "water", "empty_flask",
	"stone", "log", "plank", "stick", "dirt", "leaves", "cobblestone",
	"sand", "gravel", "crafting_table", "bed",
	"bucket_empty", "bucket_water", "boat"]
const CONSUMABLE_CELLS := {"food": true, "water": true, "empty_flask": true}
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
		_world_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = _world_material

static func icon(id: String) -> Texture2D:
	if not _icons.has(id):
		var index := CELLS.find(id)
		if index < 0:
			return null
		var tile := AtlasTexture.new()
		tile.atlas = SHEET
		tile.region = Rect2((index % 6) * 64, floori(index / 6.0) * 64, 64, 64)
		_icons[id] = tile
	return _icons[id]

func equip(id: String) -> void:
	visible = Items.is_equippable(id) or CONSUMABLE_CELLS.has(id)
	if not visible:
		mesh = null
		return
	if not _meshes.has(id):
		if Items.is_equippable(id):
			_meshes[id] = _stone_tool(id)
		else:
			var sprite := icon(id).get_image()
			sprite.resize(16, 16, Image.INTERPOLATE_LANCZOS)
			_meshes[id] = _extrude(sprite, Vector2(11, 12))
	mesh = _meshes[id]

## Build in handle-local coordinates, then tilt around the existing hand grip.
static func _stone_tool(id: String) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tilt := Basis(Vector3.BACK, 0.55)
	_add_wrap(surface, tilt, 0.13, 0.48, 0.032, Color("#b57943"))
	_add_wrap(surface, tilt, 0.31, 0.045, 0.047, Color("#80482e"))
	_add_wrap(surface, tilt, 0.265, 0.027, 0.043, Color("#a36843"))
	_add_wrap(surface, tilt, -0.06, 0.032, 0.039, Color("#865135"))
	_add_wrap(surface, tilt, 0.375, 0.027, 0.067, Color("#8f5336"), 0.68)
	var rim := PackedVector2Array([
		Vector2(-0.24, -0.12), Vector2(-0.17, 0.012), Vector2(-0.06, 0.064),
		Vector2(0.08, 0.055), Vector2(0.18, 0.008), Vector2(0.22, -0.09),
		Vector2(0.09, -0.023), Vector2(-0.08, -0.012),
	])
	if id == "stone_axe":
		rim = PackedVector2Array([
			Vector2(-0.19, -0.10), Vector2(-0.22, 0.012), Vector2(-0.17, 0.11),
			Vector2(-0.07, 0.083), Vector2(0.10, 0.05), Vector2(0.09, -0.02),
			Vector2(-0.075, -0.016),
		])
	for i in range(rim.size()):
		var a := Vector3(rim[i].x, rim[i].y + 0.365, 0)
		var next := rim[(i + 1) % rim.size()]
		var b := Vector3(next.x, next.y + 0.365, 0)
		for sign_z: float in [-1.0, 1.0]:
			var ridge := Vector3(-0.035, 0.39, 0.058 * sign_z)
			var normal := (b - a).cross(ridge - a).normalized()
			if normal.z * sign_z < 0:
				normal = -normal
			var shade := clampf(0.52 + 0.34 * normal.y - 0.14 * normal.x, 0, 1)
			surface.set_color(Color("#706573").lerp(Color("#cfbfb1"), shade))
			for vertex: Vector3 in [a, b if sign_z > 0 else ridge, ridge if sign_z > 0 else b]:
				surface.set_normal(tilt * normal)
				surface.add_vertex(tilt * vertex)
	return surface.commit()

static func _add_wrap(surface: SurfaceTool, tilt: Basis, y: float, height: float, radius: float, color: Color, angle := 0.0) -> void:
	var ring := CylinderMesh.new()
	ring.radial_segments = 7
	ring.rings = 0
	ring.height = height
	ring.top_radius = radius
	ring.bottom_radius = radius * 0.94
	var arrays := ring.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var wrap := Basis(Vector3.BACK, angle)
	for index: int in arrays[Mesh.ARRAY_INDEX]:
		var shade := 0.07 * (1.0 - normals[index].x)
		surface.set_color(color.darkened(shade))
		surface.set_normal(tilt * wrap * normals[index])
		surface.add_vertex(tilt * (wrap * vertices[index] + Vector3.UP * y))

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
