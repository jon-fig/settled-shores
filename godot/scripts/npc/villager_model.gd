class_name VillagerModel
extends Node3D
## Rigid faceted villagers. Local -Z faces forward.
const Geometry := preload("res://scripts/npc/humanoid_geometry.gd")
const Appearance := preload("res://scripts/npc/villager_appearance.gd")
const ToolModel := preload("res://scripts/player/tool_model.gd")
const HIP_HEIGHT := 0.575
const SHOULDER_HEIGHT := 1.109
const NECK_HEIGHT := 1.135
const STEP_LENGTH := 0.55
const WORK_PERIOD := 0.36
const GESTURE_TIME := 0.70
## Seconds to blend between the walk cycle and the swim cycle.
const SWIM_BLEND := 0.22
## Render-only submersion and forward pitch while swimming. Buoyancy keeps the
## collision body at the surface; these put the visible torso in the water and
## leave only the head above it.
const SWIM_SINK := 0.85
const SWIM_PITCH := 0.45

var _parts: Array[MeshInstance3D] = []
var _world_material: Material
var _look: Dictionary
var _leg_left: Node3D
var _leg_right: Node3D
var _arm_left: Node3D
var _arm_right: Node3D
var _head: Node3D
var _torso: Node3D
var _shadow: MeshInstance3D
var _name_label := Label3D.new()
var showcase_hidden := false
var _sleep_indicator := Label3D.new()
var _stride := 0.0
var _phase := 0.0
## Swim pose blend and stroke clock. Exposed for diagnostics and tests.
var _swim_weight := 0.0
var _swim_phase := 0.0
var _idle_time := 0.0
var _work_time := 0.0
var _gesture := ""
var _gesture_left := 0.0
var _dead := false
var tool: ToolModel
var shown_tool := ""

func set_showcase_hidden(value: bool) -> void:
	showcase_hidden = value
	_name_label.visible = _sleep_weight < 0.5 and not value

func _init() -> void:
	_leg_left = _pivot("LeftLeg", Vector3(-0.12, HIP_HEIGHT, 0))
	_leg_right = _pivot("RightLeg", Vector3(0.12, HIP_HEIGHT, 0))
	_torso = _pivot("Torso", Vector3(0, 0.855, 0))
	_head = _pivot("Head", Vector3(0, NECK_HEIGHT, 0))
	_arm_left = _pivot("LeftArm", Vector3(-0.265, SHOULDER_HEIGHT, 0))
	_arm_right = _pivot("RightArm", Vector3(0.265, SHOULDER_HEIGHT, 0))
	_shadow = _make_shadow()
	_name_label.name = "NameLabel"
	_name_label.position.y = 1.80
	_name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_name_label.font_size = 30
	_name_label.outline_size = 6
	_name_label.outline_modulate = Color(0.05, 0.06, 0.08, 0.9)
	_name_label.modulate = Color(1, 0.97, 0.85)
	_name_label.pixel_size = 0.0038
	_name_label.text = "Villager"
	add_child(_name_label)
	_sleep_indicator.name = "SleepIndicator"
	_sleep_indicator.text = "Zzz"
	_sleep_indicator.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_sleep_indicator.font_size = 52
	_sleep_indicator.pixel_size = 0.0082
	_sleep_indicator.outline_size = 12
	_sleep_indicator.outline_modulate = Color("#19292d")
	_sleep_indicator.modulate = Color("#d8f0ec")
	_sleep_indicator.visibility_range_end = 22.0
	_sleep_indicator.hide()
	add_child(_sleep_indicator)
	set_appearance({}, "vlg_1")

func _pivot(node_name: String, at: Vector3) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = node_name
	pivot.position = at
	add_child(pivot)
	return pivot

func _make_shadow() -> MeshInstance3D:
	var surface := QuadMesh.new()
	surface.size = Vector2(0.68, 0.52)
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ink.albedo_texture = preload("res://assets/characters/contact.png")
	ink.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	var shadow := MeshInstance3D.new()
	shadow.name = "ContactShadow"
	shadow.mesh = surface
	shadow.material_override = ink
	shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shadow.rotation.x = -PI * 0.5
	shadow.position.y = 0.012
	add_child(shadow)
	return shadow

func set_appearance(appearance: Dictionary, actor_id := "") -> void:
	var look := Appearance.get_look(actor_id, appearance)
	if not _parts.is_empty() and _look == look:
		return
	for part: MeshInstance3D in _parts:
		part.free()
	_look = look
	_parts = Geometry.build(_torso, _head, [_arm_left, _arm_right], [_leg_left, _leg_right], look)
	set_world_material(_world_material)
	var width := float(look.get("build", 1.0))
	_torso.scale.x = width
	var height := float(look.get("height", 1.0))
	_head.scale = Vector3.ONE * height
	_torso.scale.y = height
	_arm_left.position.x = -0.265 * width
	_arm_right.position.x = 0.265 * width
	set_sleeping_indicator(_sleep_indicator.visible)

func set_world_material(material: Material) -> void:
	_world_material = material
	if material != null:
		for part: MeshInstance3D in _parts:
			part.material_override = material

func set_name_text(value: String) -> void:
	_name_label.text = value

func set_sleeping_indicator(sleeping: bool) -> void:
	if _dead:
		return
	_sleep_indicator.visible = sleeping
	_head.get_node("OpenEyes").visible = not sleeping
	_head.get_node("ClosedEyes").visible = sleeping
	if sleeping:
		_sleep_indicator.modulate.a = 1.0
		_sleep_indicator.scale = Vector3.ONE

func set_dead() -> void:
	_dead = true
	_sleep_indicator.hide()
	_head.get_node("OpenEyes").hide()
	_head.get_node("ClosedEyes").show()
	show_tool("")

func show_tool(id: String) -> void:
	if id == shown_tool:
		return
	shown_tool = id
	if tool == null:
		tool = ToolModel.new()
		_arm_right.add_child(tool)
		tool.rotation = Vector3(-1.21, 0.18, -0.26)
		tool.scale = Vector3.ONE * 0.91
	tool.position = Vector3(-0.012, -0.47, -0.028)
	tool.equip(id)

func on_task_finished(result: Dictionary) -> void:
	if result.status == "completed" and result.action in ["craft", "eat", "drink"]:
		_gesture = result.action
		_gesture_left = GESTURE_TIME
	else:
		_gesture_left = 0.0

var _sleep_weight := 0.0
var _sleep_pose := Transform3D.IDENTITY

func blend_sleep_pose(delta: float, pose: Transform3D, active: bool) -> void:
	if active:
		_sleep_pose = pose
	_sleep_weight = move_toward(_sleep_weight, 1.0 if active else 0.0, delta / VillagerRest.POSE_SECONDS)
	transform = Transform3D.IDENTITY.interpolate_with(_sleep_pose, smoothstep(0.0, 1.0, _sleep_weight))
	_name_label.visible = _sleep_weight < 0.5 and not showcase_hidden
	_shadow.visible = _sleep_weight < 0.1

func animate(delta: float, moving: bool, speed: float, activity := "", look_pitch := 0.0, grounded := true, swimming := false) -> void:
	_idle_time += delta
	if _sleep_indicator.visible:
		# A restrained pulse keeps the billboard above the reclining head without
		# a per-NPC animation player or extra process loop.
		var pulse := 0.5 + 0.5 * sin(_idle_time * 2.2)
		_sleep_indicator.position = Vector3(0.04, 1.37, -0.80 - 0.045 * pulse)
		_sleep_indicator.scale = Vector3.ONE * (0.98 + 0.06 * pulse)
		_sleep_indicator.modulate.a = 0.82 + 0.18 * pulse
	# Sleep owns the root transform and shadow; writing either here would erase
	# the bed anchor computed on the physics tick.
	if _sleep_weight < 0.001:
		_shadow.visible = grounded
	_gesture_left = maxf(_gesture_left - delta, 0.0)
	if moving or activity != "" or delta == 0.0:
		_gesture_left = 0.0
	elif _gesture_left > 0.0:
		activity = _gesture
	_stride = move_toward(_stride, 1.0 if moving else 0.0, delta * 12.0)
	if moving:
		_phase = fmod(_phase + speed * delta * PI / STEP_LENGTH, TAU)
	# Opposed leg and arm rotations follow distance-based phase. Positive cosine
	# lifts one foot at a time, while its absolute value bobs the upper body.
	var swing := sin(_phase) * _stride
	var lift := cos(_phase) * _stride
	_leg_left.rotation.x = swing * 0.70
	_leg_right.rotation.x = -swing * 0.70
	_leg_left.position.y = HIP_HEIGHT + maxf(lift, 0.0) * 0.070
	_leg_right.position.y = HIP_HEIGHT + maxf(-lift, 0.0) * 0.070
	var bob := absf(lift) * 0.028 + sin(_idle_time * 1.8) * 0.003 * (1.0 - _stride)
	_torso.position.y = 0.855 + bob
	_head.position.y = NECK_HEIGHT + bob
	_arm_left.position.y = SHOULDER_HEIGHT + bob
	_arm_right.position.y = SHOULDER_HEIGHT + bob
	_torso.rotation = Vector3(-0.055 * _stride, -swing * 0.12, 0)
	_head.rotation = Vector3(0, sin(_idle_time * 0.8) * 0.045 * (1.0 - _stride), 0)
	var idle := sin(_idle_time * 1.8) * 0.025 * (1.0 - _stride)
	_arm_left.rotation = Vector3(-swing * 0.62 + idle, 0, -0.04)
	_arm_right.rotation = Vector3(swing * 0.62 - idle, 0, 0.04)
	if activity in ["wood", "stone", "food"] or FarmActions.ACTIONS.has(activity):
		_work_time += delta
		var beat := Viewmodel.stroke(_work_time * Viewmodel.HARVEST_PERIOD / WORK_PERIOD)
		# The whole body faces the target (Villager._process), while the head
		# and shoulders add the wind-up and follow-through on top.
		_head.rotation.x = look_pitch
		_head.rotation.y = -0.10 * beat.x + 0.14 * beat.y
		_torso.rotation.x = -0.045 * _stride - 0.06 * beat.y
		_torso.rotation.y = -0.24 * beat.x + 0.30 * beat.y
		_arm_left.rotation.x = -0.22 * beat.x + 0.12 * beat.y
		_arm_left.rotation.z = -0.035 - 0.06 * beat.y
		if activity == "wood" and Items.DEFINITIONS.get(shown_tool, {}).get("kind") == "axe":
			_arm_right.rotation.x = 0.95 + 0.95 * beat.x - 0.45 * beat.y
			_arm_right.rotation.z = -0.22 - 0.45 * beat.x + 0.30 * beat.y
		elif activity in ["stone", "till"]:
			_arm_right.rotation.x = 1.15 + 0.85 * beat.x - 0.55 * beat.y
			_arm_right.rotation.z = 0.10 + 0.18 * beat.x - 0.22 * beat.y
		elif activity == "water":
			_arm_right.rotation = Vector3(0.86, -0.2, -0.38 - 0.48 * beat.y)
		else:
			_arm_right.rotation.x = 0.78 + 0.55 * beat.x - 0.30 * beat.y
			_arm_right.rotation.z = 0.05
	else:
		_work_time = 0.0
		match activity:
			"craft":
				_arm_left.rotation.x = 0.87 + sin(_idle_time * 18.0) * 0.28
				_arm_right.rotation.x = 0.87 - sin(_idle_time * 18.0) * 0.28
			"eat", "drink":
				# Raise and lower the hand over 0.70 seconds. A 0.24-second pulse
				# adds a small head motion while the hand is near the mouth.
				var phase := clampf(1.0 - _gesture_left / GESTURE_TIME, 0.0, 1.0)
				var raise := smoothstep(0.0, 0.22, phase) * (1.0 - smoothstep(0.82, 1.0, phase))
				var chew := sin(_idle_time * TAU / 0.24) * raise
				_arm_right.rotation.x = lerpf(_arm_right.rotation.x, 2.15, raise)
				_arm_right.rotation.y = -0.32 * raise
				_arm_right.rotation.z = 0.05
				_head.rotation.x = -0.22 * raise + chew * 0.03
				_head.rotation.y = 0.0
				_torso.rotation.x += 0.03 * raise
			"rest":
				# Lower the torso and shoulder pivots, and rotate both legs forward.
				_leg_left.rotation.x = 1.55
				_leg_right.rotation.x = 1.55
				_leg_left.position.y = HIP_HEIGHT - 0.36
				_leg_right.position.y = HIP_HEIGHT - 0.36
				_torso.position.y = 0.49
				_head.position.y = 0.77
				_arm_left.position.y = 0.67
				_arm_right.position.y = 0.67
				_torso.rotation.x = -0.10
				_arm_left.rotation.x = 0.24
				_arm_right.rotation.x = 0.24
				_head.rotation.x = -0.16
	# Swimming: blend towards a prone stroke pose driven by movement, and back to
	# the walk cycle on exit. The previous version jumped straight to a fixed
	# lean-back pose on a timer, which read as a static, incorrect stance.
	_swim_weight = move_toward(_swim_weight, 1.0 if swimming else 0.0, delta / SWIM_BLEND)
	if _swim_weight > 0.001:
		var pace := clampf(speed / 1.8, 0.0, 1.0)
		var tread := 1.0 - pace
		_swim_phase = fmod(_swim_phase + delta * (2.6 + pace * 3.4), TAU)
		var stroke := sin(_swim_phase)
		var kick := sin(_swim_phase * 2.0)
		var weight := smoothstep(0.0, 1.0, _swim_weight)
		_torso.position.y = lerpf(_torso.position.y, 0.74, weight)
		_head.position.y = lerpf(_head.position.y, NECK_HEIGHT - 0.06, weight)
		_arm_left.position.y = lerpf(_arm_left.position.y, SHOULDER_HEIGHT - 0.06, weight)
		_arm_right.position.y = lerpf(_arm_right.position.y, SHOULDER_HEIGHT - 0.06, weight)
		# Negative pitch leans the torso forward (the model faces -Z).
		_torso.rotation = _torso.rotation.lerp(
			Vector3(-0.55 + 0.40 * tread, -stroke * 0.06, 0.0), weight)
		_head.rotation = _head.rotation.lerp(Vector3(0.30 - 0.30 * tread, 0.0, 0.0), weight)
		# Legs trail behind the body at different phases of the flutter kick.
		_leg_left.rotation = _leg_left.rotation.lerp(
			Vector3(-0.85 + kick * 0.30 + tread * 0.55, 0.0, -0.05), weight)
		_leg_right.rotation = _leg_right.rotation.lerp(
			Vector3(-0.85 - kick * 0.30 + tread * 0.55, 0.0, 0.05), weight)
		# Alternating over-arm strokes; treading water sweeps them out sideways.
		var stroke_left := 0.85 + stroke * 1.30 * pace + 0.10 * tread
		var stroke_right := 0.85 - stroke * 1.30 * pace + 0.10 * tread
		_arm_left.rotation = _arm_left.rotation.lerp(
			Vector3(stroke_left, -0.10, -0.34 - 0.60 * tread), weight)
		_arm_right.rotation = _arm_right.rotation.lerp(
			Vector3(stroke_right, 0.10, 0.34 + 0.60 * tread), weight)
		_shadow.visible = false
	# Buoyancy keeps the collision/navigation body at the authoritative water
	# surface. Sink and pitch the rendered root so the torso and arms sit in the
	# water and only the head clears it, instead of leaving an upright villager
	# hovering above the lake. While the sleep pose is active it owns the root
	# transform, so this must not write it (or it would drop the bed anchor).
	if _sleep_weight < 0.001:
		var root_weight := smoothstep(0.0, 1.0, _swim_weight)
		transform = Transform3D(
			Basis(Vector3.RIGHT, -SWIM_PITCH * root_weight),
			Vector3(0.0, -SWIM_SINK * root_weight, 0.0))
	var rise := (float(_look.get("height", 1.0)) - 1.0) * 0.6
	_head.position.y += rise
	_arm_left.position.y += rise * 0.6
	_arm_right.position.y += rise * 0.6
	_name_label.position.y = (1.35 if activity == "rest" else 1.80) + rise
