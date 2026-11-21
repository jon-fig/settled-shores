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

const BASE_POSITION := Vector3(0.42, -0.39, -0.73)
const BASE_ROTATION := Vector3(-0.16, 0.38, -0.08)
## The parts are modelled at a comfortable arm's length, then scaled down so the
## arm sits in the lower-right corner instead of covering the view.
const ARM_SCALE := 0.96
const HARVEST_PERIOD := 0.52
const SWING_DURATION := 0.32
const SLEEVE_COLOR := Color(0.24, 0.36, 0.50)
const CUFF_COLOR := Color(0.16, 0.25, 0.36)
const SKIN_COLOR := Color(0.87, 0.69, 0.51)
const HAND_SHADOW := Color(0.78, 0.58, 0.42)
const FINGER_COLOR := Color(0.82, 0.62, 0.45)

var player: CharacterBody3D = null
var _bob_time := 0.0
var _swing_time := 0.0
var _equipped := ""
const ToolModel := preload("res://scripts/player/tool_model.gd")
var _held: ToolModel
var motion := 0.0
var stance := "idle"
var gesture := "swing"

func _ready() -> void:
	_build()

func setup(p_player: CharacterBody3D) -> void:
	player = p_player

func play_swing(action := "swing") -> void:
	gesture = action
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

func _material(color: Color) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://scripts/player/viewmodel.gdshader")
	material.set_shader_parameter("tint", color)
	return material

func _process(delta: float) -> void:
	if player == null:
		return
	var tool: String = player.survival.inventory.equipped if player.survival_mode else ""
	if _equipped != tool:
		_swing_time = 0.0
		_show_tool(tool)
	if not player.controls_active:
		_swing_time = 0.0
		stance = "idle"
		position = BASE_POSITION
		rotation = BASE_ROTATION
		return
	var speed := Vector2(player.velocity.x, player.velocity.z).length() if player.is_on_floor() else 0.0
	motion = move_toward(motion, speed / Player.WALK_SPEED, delta * 4.0)
	stance = "crouch" if player.crouched else ("sprint" if speed > Player.WALK_SPEED + 0.1 else ("walk" if speed > 0.1 else "idle"))
	_bob_time += delta * (1.5 + motion * 6.0)
	var bob := sin(_bob_time) * (0.004 + motion * 0.012)
	var sway := cos(_bob_time * 0.5) * (0.003 + motion * 0.008)
	var roll := sway
	var offset := BASE_POSITION + Vector3(sway * ARM_SCALE, bob * ARM_SCALE, 0.0)
	var angles := BASE_ROTATION + Vector3(0.0, sway * 0.15, roll)

	var work: HarvestAction = player.building_tool.work
	if work.active and work.tool == tool:
		_swing_time = 0.0
		stance = "punch" if tool == "" else ("mine" if tool.ends_with("pickaxe") else "chop")
		var strike := sin(fmod(work.duration - work.remaining, HARVEST_PERIOD) / HARVEST_PERIOD * PI)
		offset = BASE_POSITION + Vector3(-0.09, 0.04, -0.19) * strike
		angles = BASE_ROTATION
		if stance == "chop":
			angles += Vector3(-0.66, 0.18, -0.55) * strike
		elif stance == "mine":
			angles.x += 0.32 - 1.15 * strike
	elif _swing_time > 0.0:
		stance = gesture
		_swing_time = maxf(0.0, _swing_time - delta)
		var progress := 1.0 - _swing_time / SWING_DURATION
		var arc := sin(progress * PI)
		# Short forward-down chop with a small inward pull, readable but quick.
		offset += Vector3(-0.035 * arc, -0.05 * arc, -0.10 * arc)
		angles += Vector3(-0.75 * arc, 0.10 * arc, -0.08 * arc)

		if gesture == "use":
			offset += Vector3(-0.06, 0.17, 0.12) * arc

	position = offset
	rotation = angles

func _show_tool(id: String) -> void:
	_equipped = id
	if _held == null:
		_held = ToolModel.new()
		_held.position = Vector3(-0.05, 0.0, -0.54)
		_held.rotation = Vector3(-0.34, -0.36, 0.10)
		add_child(_held)
		_held.build(_box)
	_held.equip(id)
