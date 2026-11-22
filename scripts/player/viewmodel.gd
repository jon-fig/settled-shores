class_name Viewmodel
extends Node3D
## Camera-space grip. An equipped tool replaces the hand entirely: only the tool
## is drawn, swinging around the palm. Empty-handed the painted fist stays and
## keeps its own punch.
##
## The motion is deliberately simple, the way Minecraft does it: a sine bob
## while walking, a quick drop-and-inward tilt on every strike, and a short dip
## when the hotbar selection changes.

const SkinMesh := preload("res://scripts/core/skin_mesh.gd")
const ToolModel := preload("res://scripts/player/tool_model.gd")
const ARM_SKIN: Texture2D = preload("res://assets/characters/first_person.png")
const BASE_POSITION := Vector3(0.58, -0.435, -0.91)
## Grip point of a drawn tool: low and to the right, with the head up-left.
const TOOL_POSITION := Vector3(0.72, -0.50, -0.86)
const TOOL_ROTATION := Vector3(-0.06, 0.06, 0.04)
const TOOL_SCALE := Vector3.ONE
const HARVEST_PERIOD := 0.26
const IMPACT_TIME := HARVEST_PERIOD * 0.5
const WINDUP_TIME := HARVEST_PERIOD * 0.28
const SWING_DURATION := HARVEST_PERIOD
const EQUIP_TIME := 0.20
## Bobbing amplitudes (world units at camera-space depth).
const BOB_RATE := 7.4
const BOB_LIFT := 0.020
const BOB_SWAY := 0.012
## Hotbar swap: the new item starts low and rises into place.
const SWAP_DIP := 0.24
## Tool strike: a short rearward lift, then a fast downward and inward drop.
const SWING_LIFT := Vector3(0.0, 0.070, 0.030)
const SWING_LIFT_ANGLES := Vector3(0.34, -0.10, -0.06)
const SWING_DROP := Vector3(-0.12, -0.110, -0.120)
const SWING_DROP_ANGLES := Vector3(-0.58, 0.20, 0.10)

var player: CharacterBody3D = null
var _bob_time := 0.0
var _swing_time := 0.0
var _equip_time := 0.0
var _equipped := ""
var _arm: MeshInstance3D
var _thumb: MeshInstance3D
var _held: ToolModel
var motion := 0.0
var stance := "idle"
var use_slot := -1
var gesture := "swing"

func _ready() -> void:
	var skin := _overlay_material()
	skin.set_shader_parameter("albedo", ARM_SKIN)
	_arm = MeshInstance3D.new()
	_arm.mesh = SkinMesh.box(Vector3(0.225, 0.208, 0.72), Vector3i(5, 5, 13), Vector2i.ZERO, ARM_SKIN.get_size())
	_arm.material_override = skin
	_arm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_arm)
	_thumb = MeshInstance3D.new()
	_thumb.mesh = SkinMesh.box(Vector3(0.075, 0.083, 0.115), Vector3i(2, 2, 3), Vector2i(39, 0), ARM_SKIN.get_size())
	_thumb.material_override = skin
	_thumb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_arm.add_child(_thumb)
	position = BASE_POSITION
	_show_tool("")
	_aim_sleeve()

func setup(p_player: CharacterBody3D) -> void:
	player = p_player

func play_swing(action := "swing") -> void:
	if player != null and player.survival_mode and action == "swing":
		var selected: String = player.survival.inventory.active_item()
		_show_tool(selected if ToolModel.CONSUMABLE_CELLS.has(selected) else player.survival.inventory.equipped)
		if gesture == "swing" and _swing_time > 0.0:
			return
	gesture = action
	_swing_time = SWING_DURATION

func play_consumption(item: String, slot: int, action: String) -> void:
	use_slot = slot
	_show_tool(item)
	play_swing(action)

func _overlay_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://scripts/player/viewmodel.gdshader")
	return material

## Only one of the hand and the tool exists on screen at a time. The fist keeps
## its painted grip pose for bare-handed punching.
func _show_tool(id: String) -> void:
	_equipped = id
	var gripping := id != ""
	_arm.visible = not gripping
	_thumb.position = Vector3(-0.099, 0.055, -0.275) if gripping else Vector3(-0.099, 0.002, -0.264)
	_thumb.rotation.z = -0.14 if gripping else 0.06
	if gripping and _held == null:
		_held = ToolModel.new()
		_held.material_override = _overlay_material()
		_held.position = Vector3.ZERO
		_held.rotation = TOOL_ROTATION
		_held.scale = TOOL_SCALE
		add_child(_held)
	if _held != null:
		_held.equip(id)

func _rest_position() -> Vector3:
	return TOOL_POSITION if _equipped != "" else BASE_POSITION

func _aim_sleeve() -> void:
	# The forearm reaches back to the same offscreen shoulder throughout the
	# stroke, including at full extension. It also follows a hidden arm so the
	# stored pose never drifts.
	var gripping := _equipped != ""
	var shoulder := Vector3(0.88, -0.88, -0.47) if gripping else Vector3(0.94, -0.82, -0.48)
	var toward_shoulder := (shoulder - position).normalized()
	var wrist_roll := (-0.08 if gripping else -0.20) + rotation.z * 0.16
	var arm_axes := Basis.looking_at(-toward_shoulder, Vector3.UP) * Basis(Vector3.BACK, wrist_roll)
	_arm.basis = basis.inverse() * arm_axes
	_arm.position = _arm.basis.z * 0.275

## Wind-up and impact weights. Contact is halfway through a stroke, when
## BuildingTool emits material chips. Both weights reach zero at the seam.
static func stroke(elapsed: float) -> Vector2:
	var t := fposmod(elapsed, HARVEST_PERIOD)
	if t < WINDUP_TIME:
		return Vector2(smoothstep(0.0, WINDUP_TIME, t), 0.0)
	if t < IMPACT_TIME:
		var drive := smoothstep(WINDUP_TIME, IMPACT_TIME, t)
		return Vector2(1.0 - drive, drive)
	return Vector2(0.0, 1.0 - smoothstep(IMPACT_TIME, HARVEST_PERIOD, t))

func _process(delta: float) -> void:
	if player == null:
		return
	var tool: String = player.survival.inventory.equipped if player.survival_mode else ""
	var shown := tool
	if player.survival_mode:
		var bag: Inventory = player.survival.inventory
		var selected := bag.active_item()
		if ToolModel.CONSUMABLE_CELLS.has(selected):
			shown = selected
		if gesture in ["eat", "drink", "use"] and _swing_time > 0:
			if use_slot == bag.selected_slot:
				shown = _equipped
			else:
				_swing_time = 0.0
	if _equipped != shown:
		_swing_time = 0.0
		_show_tool(shown)
		if tool != "":
			_equip_time = EQUIP_TIME
	_equip_time = maxf(0.0, _equip_time - delta)
	if not player.controls_active:
		_swing_time = 0.0
		stance = "idle"
		position = _rest_position()
		rotation = Vector3.ZERO
		_aim_sleeve()
		return
	var speed := Vector2(player.velocity.x, player.velocity.z).length() if player.is_on_floor() else 0.0
	motion = move_toward(motion, speed / Player.WALK_SPEED, delta * 4.0)
	stance = "crouch" if player.crouched else ("sprint" if speed > Player.WALK_SPEED + 0.1 else ("walk" if speed > 0.1 else "idle"))

	# Sine bobbing: the item drops a little on each footstep and drifts side to
	# side at half the vertical rate. Standing still is dead steady, so a strike
	# aimed at one voxel does not wander and the same harvest beat always shows
	# the same pose.
	var walk := clampf(motion, 0.0, 1.0)
	if walk < 0.02:
		walk = 0.0
	if walk > 0.0:
		_bob_time += delta * BOB_RATE * walk
	var step := absf(sin(_bob_time))
	var sway := sin(_bob_time * 0.5) * BOB_SWAY
	var offset := _rest_position() + Vector3(sway * walk, -step * BOB_LIFT * walk, 0.0)
	var angles := Vector3(0.0, 0.0, sway * walk * 1.4)

	var work: HarvestAction = player.building_tool.work
	if (work.active and work.tool == tool) or (_swing_time > 0.0 and gesture == "swing"):
		var elapsed := SWING_DURATION - _swing_time + delta
		if work.active:
			elapsed = fposmod(work.duration - work.remaining, HARVEST_PERIOD)
			gesture = "swing"
		_swing_time = maxf(0.0, SWING_DURATION - elapsed)
		var beat := stroke(minf(elapsed, SWING_DURATION))
		stance = "punch" if tool == "" else ("mine" if tool.ends_with("pickaxe") else "chop")
		if tool == "":
			# The bare fist keeps its short forward jab.
			offset += Vector3(0.045, 0.045, 0.045) * beat.x
			angles += Vector3(0.30, 0.03, -0.22) * beat.x
			offset += Vector3(-0.16, 0.085, -0.25) * beat.y
			angles += Vector3(-0.20, 0.12, 0.10) * beat.y
		else:
			offset += SWING_LIFT * beat.x
			angles += SWING_LIFT_ANGLES * beat.x
			offset += SWING_DROP * beat.y
			var drop_angles := SWING_DROP_ANGLES
			if stance == "mine":
				drop_angles.x -= 0.14
			angles += drop_angles * beat.y
	elif _swing_time > 0.0:
		stance = gesture
		_swing_time = maxf(0.0, _swing_time - delta)
		var arc := sin(PI * (1.0 - _swing_time / SWING_DURATION))
		if gesture in ["eat", "drink", "use"]:
			offset += Vector3(-0.15, 0.20, 0.06) * arc
			angles.z += 0.28 * arc
			if gesture == "drink":
				angles.x -= 0.9 * arc
			elif gesture == "eat":
				offset.y += 0.03 * sin(arc * TAU)
		else:
			offset += Vector3(-0.10, -0.012, -0.14) * arc
			angles += Vector3(-0.42, 0.1, 0.18) * arc

	# Hotbar swap: drop out of the bottom of the frame and rise back in.
	if _equip_time > 0.0:
		var rise := ease(1.0 - _equip_time / EQUIP_TIME, 0.45)
		offset.y -= SWAP_DIP * (1.0 - rise)
		angles.x += 0.22 * (1.0 - rise)
		angles.z -= 0.16 * (1.0 - rise)

	position = offset
	rotation = angles
	_aim_sleeve()
