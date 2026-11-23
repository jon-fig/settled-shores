class_name VillagerModel
extends Node3D
## Rigid pixel-skinned limbs. Local -Z is the face, chest, and toe direction.

const AdaGeometry := preload("res://scripts/npc/ada_geometry.gd")
const SkinMesh := preload("res://scripts/core/skin_mesh.gd")
const ToolModel := preload("res://scripts/player/tool_model.gd")
const SKINS: Image = preload("res://assets/characters/villagers.png")
const SKIN_SIZE := Vector2i(64, 64)
const BODY_HEIGHT := 1.6
const HIP_HEIGHT := 0.575
const SHOULDER_HEIGHT := 1.109
const NECK_HEIGHT := 1.135
const STEP_LENGTH := 0.55
## A work stroke takes 0.36 seconds; the existing stroke envelope drives the
## arm and shoulder through wind-up, impact, and recovery.
const WORK_PERIOD := 0.36
const GESTURE_TIME := 0.70
## Editable source swatches run shadow to highlight. Trim and eye colors are fixed.
const SWATCHES := {
	"skin": [0xa26f55, 0xc38d67, 0xe3b287, 0xf5cb9b],
	"hair": [0x2d2223, 0x43302b, 0x5c4333, 0x77583f],
	"shirt": [0x3e5269, 0x516b86, 0x6483a1, 0x86a0b3],
	"pants": [0x363d4c, 0x444d59, 0x525e68, 0x65727a],
	"shoes": [0x282729, 0x353136, 0x453d3b, 0x645449],
}
## Back-of-head panels, painted per actor from the hair palette. The template
## pattern read as a face from behind, which made villagers look like they were
## walking backwards; these keep the hair fall plain and give each style one
## readable detail. Indices run darkest to lightest hair.
const BACK_HAIR := [
	[ # Ada: a single braid line down the centre
		[2, 2, 2, 3, 3, 2, 2, 2],
		[1, 2, 2, 3, 2, 2, 1, 2],
		[1, 1, 2, 3, 2, 1, 1, 2],
		[1, 1, 2, 3, 2, 1, 1, 1],
		[1, 1, 2, 3, 2, 1, 1, 1],
		[1, 1, 2, 2, 2, 1, 1, 1],
		[0, 1, 1, 2, 1, 1, 1, 0],
		[0, 0, 1, 1, 1, 0, 0, 0],
	],
	[ # Milo: short hair with a tuft on one side
		[2, 2, 2, 2, 2, 2, 2, 2],
		[2, 2, 2, 2, 3, 2, 2, 2],
		[1, 2, 2, 2, 2, 2, 2, 2],
		[1, 1, 2, 2, 2, 2, 1, 2],
		[1, 1, 1, 2, 2, 1, 1, 1],
		[1, 1, 1, 1, 1, 1, 1, 1],
		[0, 1, 1, 1, 1, 1, 1, 0],
		[0, 0, 0, 1, 1, 0, 0, 0],
	],
	[ # Tess: a hair-tie band below the bun
		[2, 2, 2, 2, 2, 2, 2, 2],
		[1, 2, 2, 2, 2, 2, 2, 2],
		[1, 1, 2, 2, 2, 2, 1, 2],
		[1, 1, 1, 2, 2, 1, 1, 1],
		[1, 1, 1, 2, 2, 1, 1, 1],
		[1, 2, 3, 3, 3, 2, 1, 1],
		[1, 1, 1, 2, 2, 1, 1, 1],
		[0, 0, 1, 1, 1, 0, 0, 0],
	],
]

var _skin := StandardMaterial3D.new()
var _ada_parts: Array[MeshInstance3D] = []
var _legacy_parts: Array[MeshInstance3D] = []
var _is_ada := false
var _appearance: Dictionary = {}
var _style := -1
var _leg_left: Node3D
var _leg_right: Node3D
var _arm_left: Node3D
var _arm_right: Node3D
var _head: Node3D
var _torso: MeshInstance3D
var _detail: MeshInstance3D
var _shadow: MeshInstance3D
var _name_label := Label3D.new()
var _sleep_indicator := Label3D.new()
var _sleep_eyes: Array[MeshInstance3D] = []
var _stride := 0.0
var _phase := 0.0
var _idle_time := 0.0
var _work_time := 0.0
var _gesture := ""
var _gesture_left := 0.0
var tool: ToolModel
var shown_tool := ""

func _init() -> void:
	_skin.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_skin.vertex_color_use_as_albedo = true
	_skin.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_leg_left = _make_leg("LeftLeg", -0.12)
	_leg_right = _make_leg("RightLeg", 0.12)
	_torso = _part(self, "Torso", Vector3(0, 0.855, 0), Vector3(0.49, 0.56, 0.30), Vector3i(8, 11, 5), Vector2i(0, 16))
	_head = _pivot("Head", Vector3(0, NECK_HEIGHT, 0))
	_part(_head, "HeadSkin", Vector3(0, 0.222, -0.007), Vector3(0.444, 0.444, 0.424), Vector3i(8, 8, 8), Vector2i.ZERO)
	_make_sleep_eyes()
	_arm_left = _make_arm("LeftArm", -0.343)
	_arm_right = _make_arm("RightArm", 0.343)
	_detail = _part(_head, "Accessory", Vector3.ZERO, Vector3(0.21, 0.235, 0.105), Vector3i(4, 5, 2), Vector2i(0, 40))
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
	set_appearance({})

func _pivot(node_name: String, at: Vector3) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = node_name
	pivot.position = at
	add_child(pivot)
	return pivot

func _part(parent: Node3D, node_name: String, at: Vector3, size: Vector3, pixels: Vector3i, uv: Vector2i) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = node_name
	part.position = at
	part.mesh = SkinMesh.box(size, pixels, uv, SKIN_SIZE)
	part.material_override = _skin
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	_legacy_parts.append(part)
	return part

func _make_leg(label: String, x: float) -> Node3D:
	var leg := _pivot(label, Vector3(x, HIP_HEIGHT, 0))
	_part(leg, "Trouser", Vector3(0, -0.247, 0), Vector3(0.216, 0.51, 0.214), Vector3i(4, 10, 4), Vector2i(32, 16))
	_part(leg, "Boot", Vector3(0, -0.488, -0.041), Vector3(0.226, 0.16, 0.288), Vector3i(4, 3, 5), Vector2i(32, 32))
	return leg

func _make_arm(label: String, x: float) -> Node3D:
	var arm := _pivot(label, Vector3(x, SHOULDER_HEIGHT, 0))
	_part(arm, "SleeveAndHand", Vector3(0, -0.27, 0), Vector3(0.188, 0.54, 0.20), Vector3i(4, 11, 4), Vector2i(32, 0))
	return arm

## Small overlays cover the atlas eyes only while asleep. The source skin stays
## intact, so palette swaps and individual facial pixels remain untouched.
func _make_sleep_eyes() -> void:
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color("#302527")
	ink.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	for x in [-0.139, 0.139]:
		var eyelid := MeshInstance3D.new()
		eyelid.name = "ClosedEye"
		var line := BoxMesh.new()
		line.size = Vector3(0.110, 0.044, 0.006)
		eyelid.mesh = line
		eyelid.position = Vector3(x, 0.222, -0.224)
		eyelid.material_override = ink
		eyelid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		eyelid.hide()
		_head.add_child(eyelid)
		_sleep_eyes.append(eyelid)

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
	_is_ada = actor_id == "villager_1"
	if _is_ada and _ada_parts.is_empty():
		_ada_parts = AdaGeometry.build(_torso, _head, [_arm_left, _arm_right], [_leg_left, _leg_right])
	for part: MeshInstance3D in _legacy_parts:
		if part != _torso:
			part.visible = not _is_ada
	# The torso remains the animation pivot for the prototype tunic.
	_torso.layers = 0 if _is_ada else 1
	_arm_left.position.x = -0.265 if _is_ada else -0.343
	_arm_right.position.x = 0.265 if _is_ada else 0.343
	for part: MeshInstance3D in _ada_parts:
		part.visible = _is_ada
	set_sleeping_indicator(_sleep_indicator.visible)
	if _is_ada:
		return
	var colors := NpcDefinition.sanitize_appearance(appearance)
	var style := posmod(actor_id.hash(), 3)
	match actor_id:
		"", "villager_1": style = 0
		"villager_2": style = 1
		"villager_3": style = 2
	if _style == style and _appearance == colors:
		return
	_appearance = colors
	_style = style
	# The CPU-imported template stays intact. Each actor gets their saved palette.
	var sheet := SKINS.get_region(Rect2i(Vector2i(style * SKIN_SIZE.x, 0), SKIN_SIZE))
	var palette := {}
	for role: String in SWATCHES:
		var base := Color(colors[role])
		var shades := [base.darkened(0.32), base.darkened(0.16), base, base.lightened(0.15)]
		for i in range(4):
			palette[(int(SWATCHES[role][i]) << 8) | 255] = shades[i]
	for y in range(sheet.get_height()):
		for x in range(sheet.get_width()):
			var key := sheet.get_pixel(x, y).to_rgba32()
			if palette.has(key):
				sheet.set_pixel(x, y, palette[key])
	var hair_shades := _shades(colors["hair"])
	var leather_shades := _shades(colors["shoes"])
	var shirt_shades := _shades(colors["shirt"])
	_paint_back_hair(sheet, style, hair_shades)
	_paint_accessory(sheet, style, hair_shades, leather_shades, shirt_shades)
	_skin.albedo_texture = ImageTexture.create_from_image(sheet)
	var parent := _torso if style == 1 else _head
	if _detail.get_parent() != parent:
		_detail.reparent(parent, false)
	match style:
		0: # Ada's plait falls past her collar
			_detail.position = Vector3(-0.012, -0.060, 0.226)
			_detail.scale = Vector3(0.50, 1.55, 1.0)
		1: # Milo's cross-body field bag sits proud of his lower back
			_detail.position = Vector3(-0.10, -0.145, 0.185)
			_detail.scale = Vector3(1.35, 0.95, 1.2)
		2: # Tess's bun sits high on her nape
			_detail.position = Vector3(0.0, 0.165, 0.258)
			_detail.scale = Vector3(1.35, 1.25, 1.4)

static func _shades(base: Color) -> Array:
	return [base.darkened(0.32), base.darkened(0.16), base, base.lightened(0.15)]

## Repaints the back of the head after the palette swap so every actor keeps a
## plain hair fall with one style detail of their own.
func _paint_back_hair(sheet: Image, style: int, hair: Array) -> void:
	var rows: Array = BACK_HAIR[style]
	for y in range(8):
		for x in range(8):
			sheet.set_pixel(24 + x, 8 + y, hair[rows[y][x]])

## Accessory swatch (origin 0,40): a solid piece with its own tie, coloured
## from the actor's hair, or leather for Milo's bag.
func _paint_accessory(sheet: Image, style: int, hair: Array, leather: Array, shirt: Array) -> void:
	var shades: Array = leather if style == 1 else hair
	for y in range(7):
		for x in range(12):
			var border := x == 0 or x == 11 or y == 0 or y == 6
			sheet.set_pixel(x, 40 + y, shades[1] if border else shades[2])
	if style == 0:
		# Shirt-coloured tie at the top of the plait.
		for x in range(2, 10):
			sheet.set_pixel(x, 42, shirt[2])
	elif style == 2:
		# A darker band at the root of the bun so it separates from the hair.
		for x in range(12):
			sheet.set_pixel(x, 45, shades[1])

func set_name_text(value: String) -> void:
	_name_label.text = value

func set_sleeping_indicator(sleeping: bool) -> void:
	_sleep_indicator.visible = sleeping
	for eyelid: MeshInstance3D in _sleep_eyes:
		eyelid.visible = sleeping and not _is_ada
	if _is_ada:
		_head.get_node("AdaOpenEyes").visible = not sleeping
		_head.get_node("AdaClosedEyes").visible = sleeping
	if sleeping:
		_sleep_indicator.modulate.a = 1.0
		_sleep_indicator.scale = Vector3.ONE

func show_tool(id: String) -> void:
	if id == shown_tool:
		return
	shown_tool = id
	if tool == null:
		tool = ToolModel.new()
		_arm_right.add_child(tool)
		tool.rotation = Vector3(-1.21, 0.18, -0.26)
		tool.scale = Vector3.ONE * 0.91
	tool.position = Vector3(-0.012, -0.47, -0.028) if _is_ada else Vector3(-0.012, -0.48, -0.035)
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
	_name_label.visible = _sleep_weight < 0.5
	_shadow.visible = _sleep_weight < 0.1

func animate(delta: float, moving: bool, speed: float, activity := "", look_pitch := 0.0, grounded := true) -> void:
	_idle_time += delta
	if _sleep_indicator.visible:
		# A restrained pulse keeps the billboard above the reclining head without
		# a per-NPC animation player or extra process loop.
		var pulse := 0.5 + 0.5 * sin(_idle_time * 2.2)
		_sleep_indicator.position = Vector3(0.04, 1.37, -0.80 - 0.045 * pulse)
		_sleep_indicator.scale = Vector3.ONE * (0.98 + 0.06 * pulse)
		_sleep_indicator.modulate.a = 0.82 + 0.18 * pulse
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
	if activity in ["wood", "stone", "food"]:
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
		elif activity == "stone":
			_arm_right.rotation.x = 1.15 + 0.85 * beat.x - 0.55 * beat.y
			_arm_right.rotation.z = 0.10 + 0.18 * beat.x - 0.22 * beat.y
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
	_name_label.position.y = 1.35 if activity == "rest" else 1.80
