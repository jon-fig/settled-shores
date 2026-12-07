class_name CampfireModel
extends Node3D
## Cached low-poly campfire model. Flame meshes are hidden when extinguished.

static var _stone_material: StandardMaterial3D
static var _wood_material: StandardMaterial3D
static var _flame_material: StandardMaterial3D
static var _body_mesh: ArrayMesh
static var _flame_mesh: PrismMesh
var flame_root: Node3D
var _phase := 0.0

func setup(active: bool) -> void:
	name = "CampfireModel"
	_ensure_materials()
	var body_mesh := MeshInstance3D.new()
	body_mesh.name = "StoneRingAndWood"
	body_mesh.mesh = _body_mesh
	body_mesh.material_override = _stone_material
	body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(body_mesh)
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.position = Vector3(0.5, 0.12, 0.5)
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.76, 0.24, 0.76)
	collider.shape = shape
	body.add_child(collider)
	add_child(body)
	flame_root = Node3D.new()
	flame_root.name = "Flames"
	flame_root.position = Vector3(0.5, 0.27, 0.5)
	add_child(flame_root)
	var flame := MeshInstance3D.new()
	flame.mesh = _flame_mesh
	flame.material_override = _flame_material
	flame.position = Vector3(0.0, 0.12, 0.0)
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flame_root.add_child(flame)
	set_active(active)

func set_active(active: bool) -> void:
	if flame_root != null:
		flame_root.visible = active

func _process(delta: float) -> void:
	if flame_root == null or not flame_root.visible:
		return
	_phase += delta
	flame_root.scale.y = 0.91 + 0.11 * sin(_phase * 8.0) + 0.035 * sin(_phase * 17.0)
	flame_root.rotation.y = 0.035 * sin(_phase * 5.0)

static func _ensure_materials() -> void:
	if _stone_material != null:
		return
	_stone_material = StandardMaterial3D.new()
	_stone_material.albedo_color = Color("#82766f")
	_stone_material.roughness = 1.0
	_wood_material = StandardMaterial3D.new()
	_wood_material.albedo_color = Color("#69452f")
	_wood_material.roughness = 1.0
	_flame_material = StandardMaterial3D.new()
	_flame_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flame_material.albedo_color = Color("#e77a31")
	_flame_material.emission_enabled = true
	_flame_material.emission = Color("#ff7b2c")
	_flame_material.emission_energy_multiplier = 1.1
	_body_mesh = _build_body()
	_flame_mesh = PrismMesh.new()
	_flame_mesh.size = Vector3(0.16, 0.34, 0.14)

static func _build_body() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for index in range(8):
		var angle := TAU * index / 8.0
		_append_box(surface, Vector3(0.5 + cos(angle) * 0.32, 0.10, 0.5 + sin(angle) * 0.32), Vector3(0.28, 0.19, 0.25), Color("#82766f"), -angle)
	for index in range(3):
		_append_box(surface, Vector3(0.5, 0.21, 0.5), Vector3(0.11, 0.12, 0.58), Color("#69452f"), index * PI / 3.0)
	return surface.commit()

static func _append_box(surface: SurfaceTool, center: Vector3, size: Vector3, color: Color, angle: float) -> void:
	var turn := Basis(Vector3.UP, angle)
	for face: Dictionary in ChunkMesher.FACES:
		var normal: Vector3 = turn * Vector3(face.normal)
		var shade := float(face.brightness)
		var tint := color.lightened(0.08) if shade > 0.97 else (color.darkened(0.12) if shade < 0.76 else color)
		for corner_index: int in ChunkMesher.QUAD_ORDER:
			var corner: Vector3 = face.corners[corner_index]
			var local := Vector3((corner.x - 0.5) * size.x, (corner.y - 0.5) * size.y, (corner.z - 0.5) * size.z)
			surface.set_color(tint)
			surface.set_normal(normal)
			surface.add_vertex(center + turn * local)
