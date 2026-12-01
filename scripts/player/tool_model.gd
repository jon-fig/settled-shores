extends MeshInstance3D
## Shared item artwork and cached meshes for both equipment attachments.
const SHEET: Texture2D = preload("res://assets/items/family.svg")
const CELLS := ["stone_pickaxe", "stone_axe", "food", "water", "empty_flask",
	"stone", "log", "plank", "stick", "dirt", "leaves", "cobblestone",
	"sand", "gravel", "crafting_table", "bed",
	"bucket_empty", "bucket_water", "boat", "stone_hoe", "wheat_seed", "wheat", "carrot", "potato", "tomato_seed", "tomato",
	"coconut"]
const CONSUMABLE_CELLS := {"food": true, "water": true, "empty_flask": true, "carrot": true, "potato": true, "tomato": true, "coconut": true}
const PIXEL := 0.036
## Grip used by the viewmodel. The hoe builds its blade against this basis so
## the head points away from the player instead of broadside to the camera.
const FIRST_PERSON_ROTATION := Vector3(-0.06, -0.78, 0.04)
static var _icons: Dictionary = {}
static var _meshes: Dictionary = {}
static var _world_material: StandardMaterial3D
var first_person := false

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

static func has_model(id: String) -> bool:
	return Items.is_equippable(id) or CONSUMABLE_CELLS.has(id) or id in ["bucket_empty", "bucket_water", "wheat_seed", "tomato_seed", "wheat"]

func equip(id: String) -> void:
	visible = has_model(id)
	if not visible:
		mesh = null
		return
	var key := id
	if first_person and id == "stone_hoe":
		key = "stone_hoe/viewmodel"
	if not _meshes.has(key):
		if id in ["bucket_empty", "bucket_water"]:
			_meshes[key] = _bucket(id == "bucket_water")
		elif Items.is_equippable(id):
			_meshes[key] = _stone_tool(id, Basis.from_euler(FIRST_PERSON_ROTATION) if key != id else Basis.IDENTITY)
		else:
			var sprite := icon(id).get_image()
			sprite.resize(16, 16, Image.INTERPOLATE_LANCZOS)
			_meshes[key] = _extrude(sprite, Vector2(11, 12))
	mesh = _meshes[key]

## Build in handle-local coordinates, then tilt around the existing hand grip.
static func _stone_tool(id: String, view_basis := Basis.IDENTITY) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tilt := Basis(Vector3.BACK, 0.55)
	_add_wrap(surface, tilt, 0.13, 0.48, 0.032, Color("#b57943"))
	_add_wrap(surface, tilt, 0.31, 0.045, 0.047, Color("#80482e"))
	_add_wrap(surface, tilt, 0.265, 0.027, 0.043, Color("#a36843"))
	_add_wrap(surface, tilt, -0.06, 0.032, 0.039, Color("#865135"))
	_add_wrap(surface, tilt, 0.375, 0.027, 0.067, Color("#8f5336"), 0.68)
	_add_wrap(surface, tilt, -0.092, 0.024, 0.043, Color("#c79356"))
	_add_wrap(surface, tilt, 0.29, 0.013, 0.049, Color("#c19669"), -0.16)
	if id == "stone_hoe":
		# A hoe is a long handle with a flat blade. In the viewmodel the blade
		# is laid out in camera space so it points ahead of the player; the
		# villager version keeps the simpler handle-local head.
		if view_basis == Basis.IDENTITY:
			_hoe_blade(surface, tilt)
		else:
			_hoe_blade_forward(surface, tilt, view_basis)
		return surface.commit()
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
			# A narrow chipped bevel catches the light around the working edge.
			var inner_a := a.lerp(ridge, 0.19)
			var inner_b := b.lerp(ridge, 0.19)
			inner_a.z += sign_z * 0.009
			inner_b.z += sign_z * 0.009
			var face := Color("#998b8b")
			var edge := Color("#bbada4") if i%3 != 1 else Color("#ac9c97")
			if sign_z > 0:
				FacetedMesh.triangle(surface, tilt*a, tilt*inner_b, tilt*b, edge)
				FacetedMesh.triangle(surface, tilt*a, tilt*inner_a, tilt*inner_b, edge)
				FacetedMesh.triangle(surface, tilt*inner_a, tilt*ridge, tilt*inner_b, face)
			else:
				FacetedMesh.triangle(surface, tilt*a, tilt*b, tilt*inner_b, edge)
				FacetedMesh.triangle(surface, tilt*a, tilt*inner_b, tilt*inner_a, edge)
				FacetedMesh.triangle(surface, tilt*inner_a, tilt*inner_b, tilt*ridge, face)
	return surface.commit()

## Flat, wide blade across the handle: the silhouette that reads as a hoe.
static func _hoe_blade(surface: SurfaceTool, tilt: Basis) -> void:
	var face := Color("#9c9090")
	var shadow := Color("#7d7378")
	var edge := Color("#c8bab0")
	var front := [
		Vector3(-0.07, 0.35, 0.024), Vector3(0.27, 0.35, 0.024),
		Vector3(0.27, 0.46, 0.024), Vector3(-0.07, 0.46, 0.024),
	]
	var back := [
		Vector3(-0.07, 0.35, -0.024), Vector3(0.27, 0.35, -0.024),
		Vector3(0.27, 0.46, -0.024), Vector3(-0.07, 0.46, -0.024),
	]
	for i in range(4):
		var next := (i + 1) % 4
		FacetedMesh.triangle(surface, tilt * front[i], tilt * front[next], tilt * back[i], edge)
		FacetedMesh.triangle(surface, tilt * front[next], tilt * back[next], tilt * back[i], shadow)
	for triangle: Array in [[0, 1, 2], [0, 2, 3]]:
		FacetedMesh.triangle(surface, tilt * front[triangle[0]], tilt * front[triangle[1]], tilt * front[triangle[2]], face)
		FacetedMesh.triangle(surface, tilt * back[triangle[2]], tilt * back[triangle[1]], tilt * back[triangle[0]], face)

## Viewmodel hoe: a faceted plate seated on the end of the shaft. Directions are
## authored in camera space and converted back to the handle frame, so the blade
## tips toward the player instead of hiding edge-on or drifting away from the
## grip. A short socket keeps the plate visually part of the tool.
static func _hoe_blade_forward(surface: SurfaceTool, tilt: Basis, view: Basis) -> void:
	var to_author := (view * tilt).inverse()
	var ahead := to_author * Vector3.FORWARD
	var up := to_author * Vector3.UP
	var side := to_author * Vector3.RIGHT
	var neck := Vector3(0.0, 0.42, 0.0)
	var root := neck + ahead * 0.035
	# Rise up and slightly away: the plate stays compact while its steep face
	# still catches the eye instead of collapsing to a foreshortened line.
	var rise := (up * 0.75 + ahead * 0.66).normalized()
	var normal := side.cross(rise).normalized()
	var thick := normal * 0.012
	var near_half := 0.045
	var far_half := 0.100
	var depth := 0.16
	var p0 := root - side * near_half
	var p1 := root + side * near_half
	var p2 := root + side * far_half + rise * depth
	var p3 := root - side * far_half + rise * depth
	var top := [p0 + thick, p1 + thick, p2 + thick, p3 + thick]
	var bottom := [p0 - thick, p1 - thick, p2 - thick, p3 - thick]
	var face := Color("#8c807f")
	var light := Color("#a89b96")
	var shadow := Color("#655e64")
	var edge := Color("#b9aca2")
	# Face and back of the plate.
	FacetedMesh.triangle(surface, tilt * top[0], tilt * top[1], tilt * top[2], light)
	FacetedMesh.triangle(surface, tilt * top[0], tilt * top[2], tilt * top[3], light)
	FacetedMesh.triangle(surface, tilt * bottom[2], tilt * bottom[1], tilt * bottom[0], shadow)
	FacetedMesh.triangle(surface, tilt * bottom[3], tilt * bottom[2], tilt * bottom[0], face)
	# A bright bevel on the working edge and a dark collar where it meets the neck.
	var bevel := [
		top[2] - rise * 0.030, top[3] - rise * 0.030,
		bottom[2] + rise * 0.006, bottom[3] + rise * 0.006,
	]
	FacetedMesh.triangle(surface, tilt * bevel[0], tilt * top[2], tilt * bevel[1], edge)
	FacetedMesh.triangle(surface, tilt * top[2], tilt * top[3], tilt * bevel[1], edge)
	FacetedMesh.triangle(surface, tilt * bevel[2], tilt * bottom[3], tilt * bottom[2], shadow)
	FacetedMesh.triangle(surface, tilt * bevel[2], tilt * bevel[3], tilt * bottom[3], shadow)
	for i in range(4):
		var j := (i + 1) % 4
		FacetedMesh.triangle(surface, tilt * top[i], tilt * bottom[i], tilt * top[j], face)
		FacetedMesh.triangle(surface, tilt * top[j], tilt * bottom[i], tilt * bottom[j], face)
	# Socket: a tapered collar joining the plate root to the wooden shaft.
	var collar := [
		neck - side * 0.045 - up * 0.045, neck + side * 0.045 - up * 0.045,
		neck + side * 0.045 + up * 0.045, neck - side * 0.045 + up * 0.045,
	]
	var socket := [p0 - up * 0.038, p1 - up * 0.038, p1 + up * 0.038, p0 + up * 0.038]
	for i in range(4):
		var j := (i + 1) % 4
		FacetedMesh.triangle(surface, tilt * collar[i], tilt * socket[i], tilt * collar[j], Color("#7c6c68"))
		FacetedMesh.triangle(surface, tilt * collar[j], tilt * socket[i], tilt * socket[j], Color("#998b86"))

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

## Open, tapered wooden staves. The same rim and handle frame both states.
static func _bucket(filled: bool) -> ArrayMesh:
	var s := SurfaceTool.new()
	s.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rim := Vector3(-0.10, 0.12, 0)
	var base := rim - Vector3.UP * 0.235
	var wood := Color("#ac784a")
	var iron := Color("#817976")
	FacetedMesh.ring(s, base, rim, 0.13, 0.165, wood, 10)
	FacetedMesh.ring(s, base, base, 0, 0.13, wood.darkened(0.2), 10)
	FacetedMesh.ring(s, rim, rim, 0.165, 0.143, Color("#c69761"), 10)
	FacetedMesh.ring(s, rim, base + Vector3.UP*0.016, 0.143, 0.114, wood.darkened(0.35), 10)
	FacetedMesh.ring(s, base + Vector3.UP*0.016, base + Vector3.UP*0.016, 0.114, 0, wood.darkened(0.4), 10)
	for h: float in [0.04, 0.183]:
		var r := 0.134 + 0.035*h/0.235
		FacetedMesh.ring(s, base + Vector3.UP*h, base + Vector3.UP*(h+0.023), r, r+0.004, iron, 10)
	for side: float in [-1.0, 1.0]:
		var lug := rim + Vector3(side*0.155, -0.032, 0)
		var shoulder := rim + Vector3(side*0.14, 0.11, 0)
		var grip := rim + Vector3(side*0.054, 0.164, 0)
		FacetedMesh.ring(s, lug, shoulder, 0.014, 0.014, iron, 6)
		FacetedMesh.ring(s, shoulder, grip, 0.014, 0.016, iron, 6)
	FacetedMesh.fruit(s, rim + Vector3.UP*0.165, 0.055, 0.033, Color("#805738"))
	if filled:
		var level := rim - Vector3.UP * 0.025
		FacetedMesh.ring(s, level, level, 0.141, 0, Color("#488fa3"), 10)
		FacetedMesh.triangle(s, level+Vector3(-0.096,0.002,0.042), level+Vector3(-0.015,0.002,0.025), level+Vector3(-0.074,0.002,0.055), Color("#9ccbc5"))
	return s.commit()
