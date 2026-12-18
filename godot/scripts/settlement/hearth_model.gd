class_name HearthModel
extends Node3D
## Cached low-poly settlement hearth model.
##
## The hearth is visually distinct from an ordinary campfire: a larger stone
## enclosure around a central stone core, with the same lightweight flame mesh
## the campfire model uses. The model only reflects the shared FireState; the
## FireSources registry owns ignition and fuel.

const STONE_COLORS := [
	Color("#6d665c"),
	Color("#756e63"),
	Color("#5f584f"),
]
const WALL_COLOR := Color("#57514a")
const CORE_COLOR := Color("#4a453e")

var flame_root: Node3D
var _phase := 0.0

func setup(active: bool) -> void:
	name = "HearthModel"
	_build_enclosure()
	_build_flames()
	set_active(active)

func set_active(active: bool) -> void:
	if flame_root != null:
		flame_root.visible = active

func _build_enclosure() -> void:
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.position = Vector3(0.5, 0.25, 0.5)
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.9, 0.5, 1.9)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	add_child(body)
	_add_piece(Vector3(0.5, 0.25, 0.5), Vector3(0.4, 0.5, 0.4), CORE_COLOR)
	_add_piece(Vector3(0.5, 0.25, 0.5 + 0.45), Vector3(1.0, 0.5, 0.1), STONE_COLORS[0])
	_add_piece(Vector3(0.5, 0.25, 0.5 - 0.45), Vector3(1.0, 0.5, 0.1), STONE_COLORS[1])
	_add_piece(Vector3(0.5 + 0.45, 0.25, 0.5), Vector3(0.1, 0.5, 0.8), STONE_COLORS[2])
	_add_piece(Vector3(0.5 - 0.45, 0.25, 0.5), Vector3(0.1, 0.5, 0.8), STONE_COLORS[0])
	# Corner posts make the enclosure read as a structure rather than a ring.
	_add_piece(Vector3(0.5 + 0.45, 0.25, 0.5 + 0.45), Vector3(0.1, 0.5, 0.1), WALL_COLOR)
	_add_piece(Vector3(0.5 + 0.45, 0.25, 0.5 - 0.45), Vector3(0.1, 0.5, 0.1), WALL_COLOR)
	_add_piece(Vector3(0.5 - 0.45, 0.25, 0.5 + 0.45), Vector3(0.1, 0.5, 0.1), WALL_COLOR)
	_add_piece(Vector3(0.5 - 0.45, 0.25, 0.5 - 0.45), Vector3(0.1, 0.5, 0.1), WALL_COLOR)

func _build_flames() -> void:
	CampfireModel._ensure_materials()
	flame_root = Node3D.new()
	flame_root.name = "Flames"
	flame_root.position = Vector3(0.5, 0.5, 0.5)
	var mesh: ArrayMesh = CampfireModel._build_flame_mesh()
	var flame := MeshInstance3D.new()
	flame.name = "FlameSpire"
	flame.mesh = mesh
	flame.material_override = CampfireModel._flame_material
	flame.position = Vector3(0.0, 0.12, 0.0)
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flame_root.add_child(flame)
	add_child(flame_root)

func _add_piece(at: Vector3, size: Vector3, color: Color) -> void:
	var piece := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 1.0
	box.material = material
	piece.mesh = box
	piece.position = at
	add_child(piece)

func _process(delta: float) -> void:
	if flame_root == null or not flame_root.visible:
		return
	_phase += delta
	flame_root.scale.y = 0.91 + 0.11 * sin(_phase * 8.0) + 0.035 * sin(_phase * 17.0)
	flame_root.rotation.y = 0.035 * sin(_phase * 5.0)
