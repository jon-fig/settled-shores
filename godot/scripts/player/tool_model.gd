extends MeshInstance3D
## Shared item artwork and cached meshes for both equipment attachments.
const SHEET: Texture2D = preload("res://assets/items/family.svg")
const CELLS := ["stone_pickaxe", "stone_axe", "food", "water", "empty_flask",
	"stone", "log", "plank", "stick", "dirt", "leaves", "cobblestone",
	"sand", "gravel", "crafting_table", "bed",
	"bucket_empty", "bucket_water", "boat", "stone_hoe", "wheat_seed", "wheat", "carrot", "potato", "tomato_seed", "tomato",
	"coconut", "furnace", "charcoal", "campfire", "torch", "lit_torch", "spent_torch", "used_torch",
	"wooden_bowl", "baked_potato", "bread", "vegetable_soup", "hearty_vegetable_stew", "settlement_hearth",
	"apple", "melon_slice", "melon_seeds"]
const CONSUMABLE_CELLS := {"food": true, "water": true, "empty_flask": true, "carrot": true, "potato": true, "tomato": true, "coconut": true,
	"apple": true, "melon_slice": true,
	"wooden_bowl": true, "baked_potato": true, "bread": true, "vegetable_soup": true, "hearty_vegetable_stew": true}
const PIXEL := 0.036
## Resting grip for first-person tools; the hoe uses its own angle in Viewmodel.
const FIRST_PERSON_ROTATION := Vector3(-0.06, -0.68, 0.04)
static var _icons: Dictionary = {}
static var _meshes: Dictionary = {}
static var _torch_mesh_cache: ArrayMesh
static var _world_material: StandardMaterial3D
var first_person := false
var _torch_flame: MeshInstance3D
var _flame_phase := 0.0

func _init() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _world_material == null:
		_world_material = StandardMaterial3D.new()
		_world_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_world_material.vertex_color_use_as_albedo = true
		_world_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = _world_material

static func icon(id: String) -> Texture2D:
	if id == "spent_campfire":
		id = "campfire"
	elif id == "used_torch":
		id = "torch"
	elif id in ["carrot_seeds", "potato_seeds"]:
		id = "wheat_seed"
	elif id == "tomato_seeds":
		id = "tomato_seed"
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
	return Items.is_equippable(id) or CONSUMABLE_CELLS.has(id) or id in ["bucket_empty", "bucket_water", "wheat_seed", "carrot_seeds", "potato_seeds", "tomato_seed", "tomato_seeds", "melon_seeds", "wheat", "torch", "lit_torch", "used_torch", "spent_torch", "settlement_hearth"]

func equip(id: String) -> void:
	visible = has_model(id)
	_set_torch_flame(id == "lit_torch")
	if not visible:
		mesh = null
		return
	var key := id
	if not _meshes.has(key):
		if id in ["bucket_empty", "bucket_water"]:
			_meshes[key] = _bucket(id == "bucket_water")
		elif id in ["torch", "lit_torch", "used_torch", "spent_torch"]:
			_meshes[key] = _torch_mesh(id == "lit_torch")
		elif Items.is_equippable(id):
			_meshes[key] = _stone_tool(id)
		else:
			var sprite := icon(id).get_image()
			sprite.resize(16, 16, Image.INTERPOLATE_LANCZOS)
			_meshes[key] = _extrude(sprite, Vector2(11, 12))
	mesh = _meshes[key]

func _process(delta: float) -> void:
	if _torch_flame == null or not _torch_flame.visible:
		return
	_flame_phase += delta
	_torch_flame.scale.y = 0.92 + 0.12 * sin(_flame_phase * 10.0)
	_torch_flame.rotation.z = 0.06 * sin(_flame_phase * 6.0)

func _set_torch_flame(active: bool) -> void:
	if active and _torch_flame == null:
		_torch_flame = MeshInstance3D.new()
		_torch_flame.name = "TorchFlame"
		var shape := PrismMesh.new()
		shape.size = Vector3(0.10, 0.18, 0.10)
		_torch_flame.mesh = shape
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color("#ffb13f")
		material.emission_enabled = true
		material.emission = Color("#ff7a28")
		material.emission_energy_multiplier = 1.0
		_torch_flame.material_override = material
		_torch_flame.position = Vector3(0.0, 0.46, 0.0)
		_torch_flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_torch_flame)
	if _torch_flame != null:
		_torch_flame.visible = active

static func _torch_mesh(lit: bool) -> ArrayMesh:
	if _torch_mesh_cache != null:
		return _torch_mesh_cache
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shaft := CylinderMesh.new()
	shaft.radial_segments = 6
	shaft.rings = 0
	shaft.height = 0.55
	shaft.top_radius = 0.025
	shaft.bottom_radius = 0.036
	var arrays := shaft.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	for index: int in arrays[Mesh.ARRAY_INDEX]:
		surface.set_color(Color("#8a5b36").darkened(0.07 * (1.0 - normals[index].x)))
		surface.set_normal(normals[index])
		surface.add_vertex(vertices[index] + Vector3(0.0, 0.13, 0.0))
	var wrap := BoxMesh.new()
	wrap.size = Vector3(0.09, 0.09, 0.09)
	var wrap_arrays := wrap.get_mesh_arrays()
	var wrap_vertices: PackedVector3Array = wrap_arrays[Mesh.ARRAY_VERTEX]
	var wrap_normals: PackedVector3Array = wrap_arrays[Mesh.ARRAY_NORMAL]
	for index: int in wrap_arrays[Mesh.ARRAY_INDEX]:
		surface.set_color(Color("#a27850"))
		surface.set_normal(wrap_normals[index])
		surface.add_vertex(wrap_vertices[index] + Vector3(0.0, 0.36, 0.0))
	_torch_mesh_cache = surface.commit()
	return _torch_mesh_cache

## Build in handle-local coordinates, then tilt around the existing hand grip.
static func _stone_tool(id: String) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tilt := Basis(Vector3.BACK, 0.55)
	_add_wrap(surface, tilt, 0.13, 0.48, 0.032, Color("#806042"))
	_add_wrap(surface, tilt, 0.31, 0.045, 0.047, Color("#59402e"))
	_add_wrap(surface, tilt, 0.265, 0.027, 0.043, Color("#705039"))
	_add_wrap(surface, tilt, -0.06, 0.032, 0.039, Color("#624732"))
	_add_wrap(surface, tilt, 0.375, 0.027, 0.067, Color("#684a33"), 0.68)
	_add_wrap(surface, tilt, -0.092, 0.024, 0.043, Color("#9d7750"))
	_add_wrap(surface, tilt, 0.29, 0.013, 0.049, Color("#a48969"), -0.16)
	if id == "stone_hoe":
		_hoe_blade(surface, tilt)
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
			var face := Color("#807c7a")
			var edge := Color("#a39d96") if i%3 != 1 else Color("#928d89")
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
	var face := Color("#716d6d")
	var shadow := Color("#555157")
	var edge := Color("#9e9892")
	# The socket sits on the shaft; a wider blade projects sideways and
	# slopes down to a broad working edge, like the reference silhouette.
	var front := [
		Vector3(-0.055, 0.39, 0.035), Vector3(0.245, 0.325, 0.035),
		Vector3(0.225, 0.425, 0.035), Vector3(-0.055, 0.475, 0.035),
	]
	var back := [
		Vector3(-0.055, 0.39, -0.035), Vector3(0.245, 0.325, -0.035),
		Vector3(0.225, 0.425, -0.035), Vector3(-0.055, 0.475, -0.035),
	]
	for i in range(4):
		var next := (i + 1) % 4
		FacetedMesh.triangle(surface, tilt * front[i], tilt * front[next], tilt * back[i], edge if i == 1 else shadow)
		FacetedMesh.triangle(surface, tilt * front[next], tilt * back[next], tilt * back[i], shadow)
	for triangle: Array in [[0, 1, 2], [0, 2, 3]]:
		FacetedMesh.triangle(surface, tilt * front[triangle[0]], tilt * front[triangle[1]], tilt * front[triangle[2]], face if triangle[1] == 1 else face.lightened(0.08))
		FacetedMesh.triangle(surface, tilt * back[triangle[2]], tilt * back[triangle[1]], tilt * back[triangle[0]], face)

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
	var wood := Color("#806044")
	var iron := Color("#817976")
	FacetedMesh.ring(s, base, rim, 0.13, 0.165, wood, 10)
	FacetedMesh.ring(s, base, base, 0, 0.13, wood.darkened(0.2), 10)
	FacetedMesh.ring(s, rim, rim, 0.165, 0.143, Color("#9c7953"), 10)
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
	FacetedMesh.fruit(s, rim + Vector3.UP*0.165, 0.055, 0.033, Color("#624934"))
	if filled:
		var level := rim - Vector3.UP * 0.025
		FacetedMesh.ring(s, level, level, 0.141, 0, Color("#397d80"), 10)
		FacetedMesh.triangle(s, level+Vector3(-0.096,0.002,0.042), level+Vector3(-0.015,0.002,0.025), level+Vector3(-0.074,0.002,0.055), Color("#9bbeb2"))
	return s.commit()
