class_name Viewmodel
extends Node3D
## Optional blocky first-person arm, parented to the player camera.
##
## Pure visual geometry: no collision shapes, no camera changes and no raycast
## involvement. It is a set of nested boxes (sleeve, elbow cuff, forearm, wrist
## band, hand, thumb, fingers) rather than a flat polygon, so it reads as a
## simple 3D arm from the first-person camera. It bobs while walking and swings
## briefly when a block is broken or placed. No skeletal animation, external
## assets or textures.

const BASE_POSITION := Vector3(0.46, -0.45, -0.88)
const BASE_ROTATION := Vector3(-0.08, -0.50, 0.04)
## The parts are modelled at a comfortable arm's length, then scaled down so the
## arm sits in the lower-right corner instead of covering the view.
const ARM_SCALE := 0.68
const SWING_DURATION := 0.32
const SLEEVE_COLOR := Color(0.24, 0.36, 0.50)
const CUFF_COLOR := Color(0.16, 0.25, 0.36)
const SKIN_COLOR := Color(0.87, 0.69, 0.51)
const HAND_SHADOW := Color(0.78, 0.58, 0.42)
const FINGER_COLOR := Color(0.82, 0.62, 0.45)

var player: CharacterBody3D = null
var _bob_time := 0.0
var _idle_time := 0.0
var _swing_time := 0.0
var _equipped := ""
var _held: Node3D
var _head: MeshInstance3D
var _edge: MeshInstance3D

func _ready() -> void:
	_build()

func setup(p_player: CharacterBody3D) -> void:
	player = p_player

func play_swing() -> void:
	_swing_time = SWING_DURATION

func _build() -> void:
	# The arm runs along -Z (camera forward), starting beside the right shoulder.
	# Short sleeve, long bare forearm, cuff and knuckles: the skin carries most
	# of the silhouette so the arm reads as an arm, not one blue plank.
	_box(Vector3(0.17, 0.17, 0.24), Vector3(0.0, 0.0, 0.10), SLEEVE_COLOR)
	_box(Vector3(0.19, 0.18, 0.07), Vector3(0.0, 0.0, -0.035), CUFF_COLOR)
	_box(Vector3(0.14, 0.14, 0.30), Vector3(0.0, 0.0, -0.22), SKIN_COLOR)
	_box(Vector3(0.16, 0.16, 0.04), Vector3(0.0, 0.0, -0.39), CUFF_COLOR)
	_box(Vector3(0.17, 0.13, 0.17), Vector3(0.0, -0.005, -0.49), SKIN_COLOR)
	# Thumb sits slightly inward and forward; fingers finish the hand silhouette.
	var thumb := _box(Vector3(0.06, 0.07, 0.11), Vector3(-0.10, 0.01, -0.47), HAND_SHADOW)
	thumb.rotation.z = 0.35
	_box(Vector3(0.15, 0.06, 0.12), Vector3(0.0, -0.05, -0.59), FINGER_COLOR)
	_box(Vector3(0.15, 0.035, 0.07), Vector3(0.0, -0.08, -0.53), HAND_SHADOW)

	scale = Vector3.ONE * ARM_SCALE
	position = BASE_POSITION
	rotation = BASE_ROTATION

func _box(size: Vector3, offset: Vector3, color: Color, parent: Node3D = null) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	node.mesh = mesh
	node.material_override = _material(color)
	node.position = offset
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(parent if parent != null else self).add_child(node)
	return node

func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.disable_receive_shadows = true
	return material

func _process(delta: float) -> void:
	var moving := false
	if player != null and is_instance_valid(player):
		moving = player.velocity.length() > 0.6 and player.is_on_floor()
		var tool: String = player.survival.inventory.equipped if player.survival_mode else ""
		if _equipped != tool:
			_show_tool(tool)

	_idle_time += delta
	_bob_time += delta * (9.0 if moving else 1.5)
	var bob := sin(_bob_time) * (0.018 if moving else 0.004)
	var sway := cos(_bob_time * 0.5) * (0.012 if moving else 0.003)
	var roll := sin(_bob_time * 0.5) * (0.02 if moving else 0.004)

	var offset := BASE_POSITION + Vector3(sway * ARM_SCALE, bob * ARM_SCALE, 0.0)
	var angles := BASE_ROTATION + Vector3(0.0, sway * 0.15, roll)

	if _swing_time > 0.0:
		_swing_time = maxf(0.0, _swing_time - delta)
		var progress := 1.0 - _swing_time / SWING_DURATION
		var arc := sin(progress * PI)
		# Short forward-down chop with a small inward pull, readable but quick.
		offset += Vector3(-0.035 * arc, -0.05 * arc, -0.10 * arc)
		angles += Vector3(-0.75 * arc, 0.10 * arc, -0.08 * arc)

	position = offset
	rotation = angles

func _show_tool(id: String) -> void:
	_equipped = id
	if _held == null:
		_held = Node3D.new()
		_held.position = Vector3(-0.05, 0.0, -0.54)
		_held.rotation = Vector3(-0.34, -0.36, 0.10)
		add_child(_held)
		_box(Vector3(0.055, 0.53, 0.055), Vector3(0,0.14,0), Color(0.39,0.25,0.14), _held)
		_head = _box(Vector3.ONE, Vector3(0,0.37,0), Color.WHITE, _held)
		_edge = _box(Vector3.ONE, Vector3.ZERO, Color.WHITE, _held)
	_held.visible = id != ""
	if id == "":
		return
	var pick: bool = Items.DEFINITIONS[id].kind == "pickaxe"
	var color := Color(0.49,0.54,0.56) if id.begins_with("stone_") else Color(0.67,0.47,0.28)
	(_head.material_override as StandardMaterial3D).albedo_color = color
	(_edge.material_override as StandardMaterial3D).albedo_color = color.lightened(0.15)
	_head.scale = Vector3(0.32,0.07,0.08) if pick else Vector3(0.16,0.13,0.08)
	_edge.scale = Vector3(0.10,0.055,0.065) if pick else Vector3(0.075,0.17,0.06)
	_edge.position = Vector3(-0.19,0.345,0) if pick else Vector3(-0.095,0.35,0)
	_edge.rotation.z = 0.45 if pick else -0.12
