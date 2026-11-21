class_name VillagerModel
extends Node3D
## Procedural blocky humanoid: head, torso, arms, legs, simple face and a name
## label. No external assets, no skeleton, no animation player: the limbs are
## plain pivots rotated by [method animate].
##
## All geometry is unshaded, matching the voxel terrain art and costing no
## lighting or shadow work. The model is purely visual; physics lives on
## [Villager].

const BODY_HEIGHT := 1.6
const WALK_SWING := 0.6
const IDLE_SWING := 0.045

var _materials: Dictionary = {}
var _appearance: Dictionary = {}
var _name_text := "Villager"

var _leg_left: Node3D
var _leg_right: Node3D
var _arm_left: Node3D
var _arm_right: Node3D
var _head: Node3D
var _torso: MeshInstance3D
var _name_label: Label3D

var _walk_time := 0.0
var _idle_time := 0.0
var _built := false

func _init() -> void:
	# Build immediately so a model is complete even in a headless test that never
	# adds the villager to a scene tree.
	_ensure_built()

func _ready() -> void:
	_ensure_built()
	_apply_appearance()
	_name_label.text = _name_text

func set_appearance(appearance: Dictionary) -> void:
	_appearance = appearance
	if _built:
		_apply_appearance()

func set_name_text(value: String) -> void:
	_name_text = value
	if _built and _name_label != null:
		_name_label.text = value

## [param moving] drives the walk cycle; [param speed] scales its pace.
func animate(delta: float, moving: bool, speed: float) -> void:
	_ensure_built()
	_idle_time += delta
	if moving:
		_walk_time += delta * clampf(3.6 + speed * 1.1, 3.6, 9.0)
		var swing := sin(_walk_time) * WALK_SWING
		_leg_left.rotation.x = swing
		_leg_right.rotation.x = -swing
		_arm_left.rotation.x = -swing * 0.8
		_arm_right.rotation.x = swing * 0.8
		_torso.position.y = 0.85 + absf(sin(_walk_time * 2.0)) * 0.018
		_head.rotation.y = lerp_angle(_head.rotation.y, 0.0, clampf(delta * 6.0, 0.0, 1.0))
	else:
		var idle := sin(_idle_time * 1.8) * IDLE_SWING
		_leg_left.rotation.x = lerp_angle(_leg_left.rotation.x, 0.0, clampf(delta * 8.0, 0.0, 1.0))
		_leg_right.rotation.x = lerp_angle(_leg_right.rotation.x, 0.0, clampf(delta * 8.0, 0.0, 1.0))
		_arm_left.rotation.x = lerp_angle(_arm_left.rotation.x, idle, clampf(delta * 6.0, 0.0, 1.0))
		_arm_right.rotation.x = lerp_angle(_arm_right.rotation.x, -idle, clampf(delta * 6.0, 0.0, 1.0))
		_torso.position.y = 0.85 + sin(_idle_time * 1.4) * 0.004
		_head.rotation.y = sin(_idle_time * 0.7) * 0.07

func _ensure_built() -> void:
	if _built:
		return
	_built = true

	_leg_left = _pivot("LeftLeg", Vector3(-0.14, 0.55, 0.0))
	_add_box(_leg_left, "Leg", Vector3(0.22, 0.5, 0.24), Vector3(0.0, -0.25, 0.0), _pants_color())
	_add_box(_leg_left, "Shoe", Vector3(0.24, 0.10, 0.30), Vector3(0.0, -0.48, 0.03), _shoe_color())
	_leg_right = _pivot("RightLeg", Vector3(0.14, 0.55, 0.0))
	_add_box(_leg_right, "Leg", Vector3(0.22, 0.5, 0.24), Vector3(0.0, -0.25, 0.0), _pants_color())
	_add_box(_leg_right, "Shoe", Vector3(0.24, 0.10, 0.30), Vector3(0.0, -0.48, 0.03), _shoe_color())

	_torso = _add_box(self, "Torso", Vector3(0.54, 0.60, 0.30), Vector3(0.0, 0.85, 0.0), _shirt_color())
	_add_box(self, "Collar", Vector3(0.42, 0.06, 0.32), Vector3(0.0, 1.13, 0.0), _shirt_color().darkened(0.2))

	_head = _pivot("Head", Vector3(0.0, 1.15, 0.0))
	_add_box(_head, "Skull", Vector3(0.40, 0.40, 0.36), Vector3(0.0, 0.20, 0.0), _skin_color())
	_add_box(_head, "Hair", Vector3(0.42, 0.11, 0.38), Vector3(0.0, 0.40, 0.015), _hair_color())
	_add_box(_head, "HairBack", Vector3(0.42, 0.20, 0.06), Vector3(0.0, 0.30, 0.17), _hair_color())
	_add_box(_head, "EyeLeft", Vector3(0.06, 0.07, 0.03), Vector3(-0.09, 0.24, -0.185), Color(0.10, 0.10, 0.12))
	_add_box(_head, "EyeRight", Vector3(0.06, 0.07, 0.03), Vector3(0.09, 0.24, -0.185), Color(0.10, 0.10, 0.12))
	_add_box(_head, "Mouth", Vector3(0.10, 0.025, 0.02), Vector3(0.0, 0.10, -0.185), Color(0.42, 0.24, 0.22))

	_arm_left = _pivot("LeftArm", Vector3(-0.35, 1.12, 0.0))
	_add_box(_arm_left, "Sleeve", Vector3(0.17, 0.30, 0.19), Vector3(0.0, -0.15, 0.0), _shirt_color())
	_add_box(_arm_left, "Forearm", Vector3(0.15, 0.24, 0.17), Vector3(0.0, -0.40, 0.0), _skin_color())
	_add_box(_arm_left, "Hand", Vector3(0.16, 0.11, 0.18), Vector3(0.0, -0.55, 0.0), _skin_color().darkened(0.05))
	_arm_right = _pivot("RightArm", Vector3(0.35, 1.12, 0.0))
	_add_box(_arm_right, "Sleeve", Vector3(0.17, 0.30, 0.19), Vector3(0.0, -0.15, 0.0), _shirt_color())
	_add_box(_arm_right, "Forearm", Vector3(0.15, 0.24, 0.17), Vector3(0.0, -0.40, 0.0), _skin_color())
	_add_box(_arm_right, "Hand", Vector3(0.16, 0.11, 0.18), Vector3(0.0, -0.55, 0.0), _skin_color().darkened(0.05))

	_arm_left.rotation.z = 0.05
	_arm_right.rotation.z = -0.05

	_name_label = Label3D.new()
	_name_label.name = "NameLabel"
	_name_label.text = _name_text
	_name_label.position = Vector3(0.0, 1.86, 0.0)
	_name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_name_label.font_size = 30
	_name_label.outline_size = 8
	_name_label.outline_modulate = Color(0.05, 0.06, 0.08, 0.9)
	_name_label.modulate = Color(1.0, 0.97, 0.85)
	_name_label.pixel_size = 0.005
	_name_label.no_depth_test = false
	add_child(_name_label)

	_apply_appearance()

func _pivot(node_name: String, position_value: Vector3) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = node_name
	pivot.position = position_value
	add_child(pivot)
	return pivot

func _add_box(
	parent: Node3D,
	node_name: String,
	size: Vector3,
	position_value: Vector3,
	color: Color
) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = node_name
	var box := BoxMesh.new()
	box.size = size
	node.mesh = box
	node.material_override = _material(color)
	node.position = position_value
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)
	return node

func _material(color: Color) -> StandardMaterial3D:
	var key := color.to_html(false)
	if _materials.has(key):
		return _materials[key]
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.disable_receive_shadows = true
	_materials[key] = material
	return material

func _apply_appearance() -> void:
	if not _built or _appearance.is_empty():
		return
	var skin := NpcDefinition.parse_color(_appearance.get("skin", NpcDefinition.SKIN_FALLBACK), Color(NpcDefinition.SKIN_FALLBACK))
	var shirt := NpcDefinition.parse_color(_appearance.get("shirt", NpcDefinition.SHIRT_FALLBACK), Color(NpcDefinition.SHIRT_FALLBACK))
	var pants := NpcDefinition.parse_color(_appearance.get("pants", NpcDefinition.PANTS_FALLBACK), Color(NpcDefinition.PANTS_FALLBACK))
	var hair := NpcDefinition.parse_color(_appearance.get("hair", NpcDefinition.HAIR_FALLBACK), Color(NpcDefinition.HAIR_FALLBACK))
	var shoes := NpcDefinition.parse_color(_appearance.get("shoes", NpcDefinition.SHOES_FALLBACK), Color(NpcDefinition.SHOES_FALLBACK))

	for node: Node in _leg_left.get_children():
		_apply_part_color(node, pants if node.name == "Leg" else shoes)
	for node: Node in _leg_right.get_children():
		_apply_part_color(node, pants if node.name == "Leg" else shoes)
	for node: Node in _head.get_children():
		match node.name:
			"Skull":
				_apply_part_color(node, skin)
			"Hair", "HairBack":
				_apply_part_color(node, hair)
	for node: Node in _arm_left.get_children():
		_apply_part_color(node, shirt if node.name == "Sleeve" else skin)
	for node: Node in _arm_right.get_children():
		_apply_part_color(node, shirt if node.name == "Sleeve" else skin)
	_apply_part_color(_torso, shirt)

func _apply_part_color(node: Node, color: Color) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).material_override = _material(color)

func _skin_color() -> Color:
	return NpcDefinition.parse_color(_appearance.get("skin", NpcDefinition.SKIN_FALLBACK), Color(NpcDefinition.SKIN_FALLBACK))
func _shirt_color() -> Color:
	return NpcDefinition.parse_color(_appearance.get("shirt", NpcDefinition.SHIRT_FALLBACK), Color(NpcDefinition.SHIRT_FALLBACK))
func _pants_color() -> Color:
	return NpcDefinition.parse_color(_appearance.get("pants", NpcDefinition.PANTS_FALLBACK), Color(NpcDefinition.PANTS_FALLBACK))
func _hair_color() -> Color:
	return NpcDefinition.parse_color(_appearance.get("hair", NpcDefinition.HAIR_FALLBACK), Color(NpcDefinition.HAIR_FALLBACK))
func _shoe_color() -> Color:
	return NpcDefinition.parse_color(_appearance.get("shoes", NpcDefinition.SHOES_FALLBACK), Color(NpcDefinition.SHOES_FALLBACK))
