class_name Viewmodel
extends Node3D
## Camera-space grip. An equipped tool replaces the hand entirely: only the tool
## is drawn, swinging around the palm. Empty-handed the painted fist stays and
## keeps its own punch.
##
## Walking advances the bob phase by distance travelled. Swings use separate
## early and late envelopes for a quick strike and a slower recovery. Eating
## adds a short repeated lift before the held item lowers out of view.

const Humanoid := preload("res://scripts/npc/humanoid_geometry.gd")
const ToolModel := preload("res://scripts/player/tool_model.gd")
const BASE_POSITION := Vector3(0.58, -0.435, -0.91)
## Grip point of a drawn tool: low and to the right, with the head up-left.
const TOOL_POSITION := Vector3(0.83, -0.62, -0.91)
## Turn the held item toward the camera at the right-hand grip. Shared with
## ToolModel so the first-person hoe blade is authored against this same basis.
const TOOL_ROTATION := ToolModel.FIRST_PERSON_ROTATION
const TOOL_SCALE := Vector3(1.20, 1.20, 1.20)
## Camera-space presentation only. Meshes also serve world attachments, so
## apparent size and grip are tuned here without changing gameplay or pickups.
const ITEM_PRESENTATION := {
	"stone_pickaxe": {"position": Vector3(0.83, -0.62, -0.91), "scale": 1.20, "rotation": Vector3(-0.06, -0.68, 0.04)},
	"stone_axe": {"position": Vector3(0.84, -0.62, -0.91), "scale": 1.20, "rotation": Vector3(-0.06, -0.68, 0.04)},
	"stone_hoe": {"position": Vector3(0.88, -0.64, -0.91), "scale": 1.25, "rotation": Vector3(-0.06, -0.44, 0.04)},
	"bucket_empty": {"position": Vector3(0.78, -0.54, -0.91), "scale": 1.28, "rotation": Vector3(-0.06, -0.68, 0.04)},
	"bucket_water": {"position": Vector3(0.78, -0.54, -0.91), "scale": 1.28, "rotation": Vector3(-0.06, -0.68, 0.04)},
}
const HARVEST_PERIOD := 0.26
const IMPACT_TIME := HARVEST_PERIOD * 0.5
const WINDUP_TIME := HARVEST_PERIOD * 0.28
const SWING_DURATION := HARVEST_PERIOD
const EQUIP_TIME := 0.14
## Consumption lasts 0.62 seconds, with a 0.20-second vertical pulse.
const EAT_DURATION := 0.62
const EAT_BITE := 0.20
## Held-item travel in camera-space units.
const ITEM_SWING_SIDE := 0.40
const ITEM_SWING_RISE := 0.20
const ITEM_SWING_FORWARD := 0.20
## Held-item yaw, roll, and pitch in radians.
const ITEM_SWING_YAW := 0.35
const ITEM_SWING_ROLL := 0.35
const ITEM_SWING_PITCH := 1.40
## Bob phase advances with horizontal distance, so cadence follows speed.
const BOB_DISTANCE := 0.6
const BOB_LIFT := 0.021
const BOB_SWAY := 0.013
const BOB_ROLL := 0.05
## Hotbar swap lowers the grip and restores it over EQUIP_TIME.
const SWAP_DIP := 0.30

var player: CharacterBody3D = null
var _bob_phase := 0.0
var _swing_time := 0.0
var _eat_time := 0.0
var _equip_time := 0.0
var _equipped := ""
var _arm: MeshInstance3D
var _thumb: MeshInstance3D
var _held: ToolModel
var _tool_rest_basis := Basis.IDENTITY
var motion := 0.0
var stance := "idle"
var use_slot := -1
var gesture := "swing"

func _ready() -> void:
	var skin := _overlay_material()
	_arm = MeshInstance3D.new()
	_arm.mesh = Humanoid.forearm()
	_arm.material_override = skin
	_arm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_arm)
	_thumb = MeshInstance3D.new()
	_thumb.mesh = Humanoid.thumb()
	_thumb.material_override = skin
	_thumb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_arm.add_child(_thumb)
	_tool_rest_basis = Basis.from_euler(TOOL_ROTATION)
	position = BASE_POSITION
	_show_tool("")
	_aim_sleeve()

func setup(p_player: CharacterBody3D) -> void:
	player = p_player

func play_swing(action := "swing") -> void:
	if player != null and player.survival_mode and action == "swing":
		var selected: String = player.survival.inventory.active_item()
		_show_tool(selected if ToolModel.has_model(selected) else player.survival.inventory.equipped)
		if gesture == "swing" and _swing_time > 0.0:
			return
	gesture = action
	_eat_time = 0.0
	_swing_time = SWING_DURATION

func play_bucket_change(item: String) -> void:
	use_slot = -1
	_show_tool(item)
	play_swing("place")

func play_consumption(item: String, slot: int, action: String) -> void:
	use_slot = slot
	_show_tool(item)
	gesture = action
	_swing_time = 0.0
	if action in ["eat", "drink"]:
		_eat_time = EAT_DURATION
	else:
		_swing_time = SWING_DURATION

func _overlay_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://scripts/player/viewmodel.gdshader")
	material.set_shader_parameter("light", _world_light())
	return material

## The viewmodel shader is unshaded, so the world's hand-computed light is
## pushed in every frame. Tools and the bare fist then dim with shade and night
## instead of glowing at full albedo.
func _apply_world_light() -> void:
	var light := _world_light()
	if _held != null:
		var tool_material := _held.material_override as ShaderMaterial
		if tool_material != null:
			tool_material.set_shader_parameter("light", light)
	if _arm != null:
		var skin := _arm.material_override as ShaderMaterial
		if skin != null:
			skin.set_shader_parameter("light", light)

func _world_light() -> Color:
	if player != null and player.world != null and player.world.has_method("held_item_light"):
		return player.world.held_item_light()
	return Color.WHITE

## Only one of the hand and the tool exists on screen at a time. The fist keeps
## its closed grip pose for bare-handed punching.
func _show_tool(id: String) -> void:
	_equipped = id
	var gripping := id != ""
	_arm.visible = not gripping
	_thumb.position = Vector3(-0.099, 0.055, -0.275) if gripping else Vector3(-0.099, 0.002, -0.264)
	_thumb.rotation.z = -0.14 if gripping else 0.06
	if gripping and _held == null:
		_held = ToolModel.new()
		_held.first_person = true
		_held.material_override = _overlay_material()
		_held.position = Vector3.ZERO
		add_child(_held)
	if _held != null:
		var presentation: Dictionary = ITEM_PRESENTATION.get(id, {})
		var resting: Vector3 = presentation.get("rotation", TOOL_ROTATION)
		_tool_rest_basis = Basis.from_euler(resting)
		_held.basis = _tool_rest_basis
		var apparent: float = float(presentation.get("scale", TOOL_SCALE.x))
		_held.scale = Vector3.ONE * apparent
		_held.equip(id)

func _rest_position() -> Vector3:
	if _equipped == "":
		return BASE_POSITION
	return ITEM_PRESENTATION.get(_equipped, {}).get("position", TOOL_POSITION)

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

## Two overlapping envelopes: early travel moves the grip; later travel adds
## follow-through. Both return to rest at the end of the 0.26-second swing.
static func swing_curve(t: float) -> Vector2:
	t = clampf(t, 0.0, 1.0)
	return Vector2(smoothstep(0.08, 0.56, t) * (1.0 - smoothstep(0.65, 1.0, t)), smoothstep(0.0, 0.22, t) * (1.0 - smoothstep(0.38, 1.0, t)))

## Rotations are applied to the tool alone so the sleeve rig stays pointing at
## the shoulder. Yaw, roll, and pitch are composed after the resting grip.
func _swing_basis(arc: Vector2) -> Basis:
	return _tool_rest_basis \
		* Basis(Vector3.UP, -ITEM_SWING_YAW * arc.x) \
		* Basis(Vector3.BACK, -ITEM_SWING_ROLL * arc.y) \
		* Basis(Vector3.RIGHT, -ITEM_SWING_PITCH * arc.y)

func _process(delta: float) -> void:
	if player == null:
		return
	_apply_world_light()
	var tool: String = player.survival.inventory.equipped if player.survival_mode else ""
	var shown := tool
	if player.survival_mode:
		var bag: Inventory = player.survival.inventory
		var selected := bag.active_item()
		if ToolModel.has_model(selected):
			shown = selected
		if gesture in ["eat", "drink", "use"] and (_swing_time > 0.0 or _eat_time > 0.0):
			if use_slot == bag.selected_slot:
				shown = _equipped
			else:
				_swing_time = 0.0
				_eat_time = 0.0
	if _equipped != shown:
		_swing_time = 0.0
		_eat_time = 0.0
		_show_tool(shown)
		_equip_time = EQUIP_TIME
	_equip_time = maxf(0.0, _equip_time - delta)
	if not player.controls_active:
		_swing_time = 0.0
		_eat_time = 0.0
		stance = "idle"
		position = _rest_position()
		rotation = Vector3.ZERO
		if _held != null:
			_held.basis = _tool_rest_basis
		_aim_sleeve()
		return
	var speed := Vector2(player.velocity.x, player.velocity.z).length() if player.is_on_floor() else 0.0
	motion = move_toward(motion, speed / Player.WALK_SPEED, delta * 4.0)
	stance = "crouch" if player.crouched else ("sprint" if speed > Player.WALK_SPEED + 0.1 else ("walk" if speed > 0.1 else "idle"))

	# Distance-driven bob follows walking speed, with amplitude faded by motion.
	var walk := clampf(motion, 0.0, 1.0)
	if walk < 0.02:
		walk = 0.0
	if walk > 0.0 and player.is_on_floor():
		var travelled := Vector2(player.velocity.x, player.velocity.z).length() * delta
		_bob_phase = fposmod(_bob_phase + travelled * BOB_DISTANCE * PI, TAU)
	var sway := sin(_bob_phase) * walk
	var dip := absf(cos(_bob_phase)) * walk
	var offset := _rest_position() + Vector3(sway * BOB_SWAY, -dip * BOB_LIFT, 0.0)
	var angles := Vector3(0.0, 0.0, sway * BOB_ROLL)
	var held_basis := _tool_rest_basis

	var work: HarvestAction = player.building_tool.work
	var t := 0.0
	var swinging := false
	if (work.active and work.tool == tool) or (_swing_time > 0.0 and gesture == "swing"):
		var elapsed := SWING_DURATION - _swing_time + delta
		if work.active:
			elapsed = fposmod(work.duration - work.remaining, HARVEST_PERIOD)
			gesture = "swing"
		_swing_time = maxf(0.0, SWING_DURATION - elapsed)
		t = clampf(elapsed / SWING_DURATION, 0.0, 1.0)
		swinging = true
		stance = "punch" if tool == "" else ("mine" if tool.ends_with("pickaxe") else "chop")
	elif _swing_time > 0.0:
		stance = gesture
		_swing_time = maxf(0.0, _swing_time - delta)
		t = clampf(1.0 - _swing_time / SWING_DURATION, 0.0, 1.0)
		swinging = true

	if swinging:
		var arc := swing_curve(t)
		if tool == "":
			# The painted fist keeps its short forward jab, but with the same
			# sit-back and whip as a held item.
			offset += Vector3(0.06, 0.06, 0.03) * arc.y
			angles += Vector3(0.34, 0.04, -0.26) * arc.y
			offset += Vector3(-0.20, 0.09, -0.30) * arc.x
			angles += Vector3(-0.26, 0.14, 0.12) * arc.x
		elif gesture in ["place", "use"] and not work.active:
			# Placing a block is a light tap, not a full harvest stroke.
			offset += Vector3(-0.10 * arc.y, 0.0, -0.14 * arc.y)
			held_basis = _swing_basis(arc * 0.55)
		else:
			offset += Vector3(-ITEM_SWING_SIDE * arc.y, ITEM_SWING_RISE * (arc.y - 0.5 * arc.x), -ITEM_SWING_FORWARD * arc.x)
			held_basis = _swing_basis(arc)
	elif _eat_time > 0.0:
		stance = gesture
		_eat_time = maxf(0.0, _eat_time - delta)
		var remaining := _eat_time / EAT_DURATION
		var progress := 1.0 - remaining
		# Repeat a small lift after the initial raise.
		if progress > 0.2:
			offset.y += absf(cos(_eat_time / EAT_BITE * PI)) * 0.05
		# Lower and turn the item during the final fifth of consumption.
		var finish := smoothstep(0.78, 1.0, progress)
		offset += Vector3(0.26, -0.22, 0.0) * finish
		angles += Vector3(0.17, 1.57, 0.52) * finish

	# Hotbar swap: drop out of the bottom of the frame and rise back in.
	if _equip_time > 0.0:
		var rise := 1.0 - _equip_time / EQUIP_TIME
		offset.y -= SWAP_DIP * (1.0 - rise)

	position = offset
	rotation = angles
	if _held != null:
		_held.basis = held_basis
	_aim_sleeve()
