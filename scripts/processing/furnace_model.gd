class_name FurnaceModel
extends Node3D
## Low-poly stone furnace that stands in one voxel cell.
##
## Warm mauve-gray stone, a chunky carved mass and a single dark front opening,
## matching the environment reference sheet. The body is one cached, shared
## vertex-colour mesh; only the coals and the inner mouth change material when
## the station starts or stops processing. No lights, flames or particles.

const BODY_COLOR := Color("#8a7d79")
const BODY_LIGHT := Color("#9a8c86")
const BODY_DARK := Color("#6d615d")
const CAP_COLOR := Color("#7c706c")
const FEET_COLOR := Color("#5f5450")
const MOUTH_COLOR := Color("#2a2321")
const COALS_COLD := Color("#3a2f2b")
const COALS_HOT := Color("#c9702f")

static var _body_material: StandardMaterial3D
static var _mouth_cold: StandardMaterial3D
static var _mouth_hot: StandardMaterial3D
static var _coals_cold: StandardMaterial3D
static var _coals_hot: StandardMaterial3D
static var _body_mesh: ArrayMesh
static var _coals_mesh: BoxMesh
static var _collision_shape: BoxShape3D

var _mouth: MeshInstance3D
var _coals: MeshInstance3D
var _active := false

func setup(facing: int) -> void:
	name = "FurnaceModel"
	rotation.y = posmod(facing, 4) * PI * 0.5
	_ensure_shared()
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = _body_mesh
	body.material_override = _body_material
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(body)

	_mouth = MeshInstance3D.new()
	_mouth.name = "Mouth"
	_mouth.mesh = _quad_mesh(Vector2(0.34, 0.32), Vector3(0.5, 0.46, 0.365))
	_mouth.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mouth)

	_coals = MeshInstance3D.new()
	_coals.name = "Coals"
	_coals.mesh = _coals_mesh
	_coals.position = Vector3(0.5, 0.335, 0.43)
	_coals.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_coals)

	var body_node := StaticBody3D.new()
	body_node.name = "Collision"
	body_node.position = Vector3(0.5, 0.49, 0.5)
	var collider := CollisionShape3D.new()
	collider.shape = _collision_shape
	body_node.add_child(collider)
	add_child(body_node)
	set_active(false)

func set_active(value: bool) -> void:
	if value == _active and _mouth != null:
		return
	_active = value
	if _mouth != null:
		_mouth.material_override = _mouth_hot if value else _mouth_cold
	if _coals != null:
		_coals.material_override = _coals_hot if value else _coals_cold

func is_active() -> bool:
	return _active

static func _ensure_shared() -> void:
	if _body_mesh != null:
		return
	_body_material = _vertex_material()
	_body_mesh = _build_body()
	_coals_mesh = BoxMesh.new()
	_coals_mesh.size = Vector3(0.26, 0.07, 0.12)
	_mouth_cold = _flat_material(MOUTH_COLOR)
	_mouth_hot = _flat_material(Color("#3a2620"))
	_coals_cold = _flat_material(COALS_COLD)
	_coals_hot = _emissive_material(COALS_HOT)
	_collision_shape = BoxShape3D.new()
	_collision_shape.size = Vector3(0.9, 0.98, 0.88)

static func _vertex_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 1.0
	material.cull_mode = BaseMaterial3D.CULL_BACK
	return material

## The mouth and coals are unshaded so the opening stays readable in shade and
## the active coals read as a warm glow without a light source.
static func _flat_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	return material

static func _emissive_material(color: Color) -> StandardMaterial3D:
	var material := _flat_material(color)
	material.emission_enabled = true
	material.emission = Color("#ff7a2a")
	material.emission_energy_multiplier = 0.9
	return material

static func _build_body() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Base slab and short feet give the mass a deliberate top-down footprint.
	_box(surface, Vector3(0.5, 0.07, 0.5), Vector3(0.98, 0.14, 0.94), BODY_DARK)
	for x: float in [0.16, 0.84]:
		for z: float in [0.16, 0.84]:
			_box(surface, Vector3(x, 0.02, z), Vector3(0.16, 0.04, 0.16), FEET_COLOR)
	# Side pillars frame a real recess rather than a painted opening.
	_box(surface, Vector3(0.20, 0.50, 0.5), Vector3(0.26, 0.72, 0.86), BODY_COLOR)
	_box(surface, Vector3(0.80, 0.50, 0.5), Vector3(0.26, 0.72, 0.86), BODY_COLOR)
	# Lintel and sill close the top and bottom of the mouth.
	_box(surface, Vector3(0.5, 0.75, 0.5), Vector3(0.86, 0.24, 0.86), BODY_LIGHT)
	_box(surface, Vector3(0.5, 0.21, 0.5), Vector3(0.34, 0.14, 0.86), BODY_DARK)
	# Back wall of the recess.
	_box(surface, Vector3(0.5, 0.32, 0.10), Vector3(0.34, 0.72, 0.20), BODY_DARK)
	# Capstone.
	_box(surface, Vector3(0.5, 0.91, 0.5), Vector3(0.92, 0.10, 0.90), CAP_COLOR)
	return surface.commit()

## One closed box with per-face brightness baked into vertex colours.
static func _box(surface: SurfaceTool, center: Vector3, size: Vector3, color: Color) -> void:
	var half := size * 0.5
	for face: Dictionary in ChunkMesher.FACES:
		var normal: Vector3i = face.normal
		var shade: float = float(face.brightness)
		var tint := color
		tint = tint.lightened(0.10) if shade > 0.97 else (tint.darkened(0.12) if shade < 0.76 else tint)
		for index: int in ChunkMesher.QUAD_ORDER:
			var corner: Vector3 = face.corners[index]
			surface.set_color(tint)
			surface.set_normal(Vector3(normal))
			surface.add_vertex(center + Vector3(
				(corner.x - 0.5) * size.x,
				(corner.y - 0.5) * size.y,
				(corner.z - 0.5) * size.z
			))

## Small flat quad in the XY plane at [param at], used for the recess mouth.
static func _quad_mesh(size: Vector2, at: Vector3) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := at + Vector3(-size.x * 0.5, -size.y * 0.5, 0)
	var b := at + Vector3(size.x * 0.5, -size.y * 0.5, 0)
	var c := at + Vector3(size.x * 0.5, size.y * 0.5, 0)
	var d := at + Vector3(-size.x * 0.5, size.y * 0.5, 0)
	var corners := [a, b, c, d]
	for index: int in ChunkMesher.QUAD_ORDER:
		surface.set_normal(Vector3.BACK)
		surface.set_color(Color.WHITE)
		surface.add_vertex(corners[index])
	return surface.commit()
