class_name Player
extends CharacterBody3D
## First-person player: walking, sprinting, jumping and mouse look.
## Block editing lives in BuildingTool, a child node of this scene.

signal mouse_capture_changed(captured: bool)
signal survival_mode_changed(enabled: bool)
signal died(cause: String)

## Used by the inventory panel; world placement owns the authoritative debit.
func drop_inventory_item(index: int, amount: int) -> String:
	if world == null or is_dead:
		return "You cannot drop items right now."
	var feet := global_position if is_inside_tree() else position
	var forward := -global_transform.basis.z if is_inside_tree() else -transform.basis.z
	return world.drop_inventory_slot(survival.inventory, index, amount, feet, forward)

const WALK_SPEED := 5.2
const SPRINT_SPEED := 8.6
const GRAVITY := 26.0
const JUMP_VELOCITY := 8.4
const MOUSE_SENSITIVITY := 0.0022
const PITCH_LIMIT := 1.5533430342749535 # ~89 degrees in radians
const FALL_LIMIT := -16.0
const EYE_HEIGHT := 1.55
const BODY_SIZE := Vector3(0.7, 1.7, 0.7)
const CROUCH_HEIGHT := 0.92
const CROUCH_SPEED := 2.2
const POSTURE_SPEED := 4.8
## Horizontal slack when validating edits, so a block cannot clip the capsule.
const BODY_SAFETY_MARGIN := 0.05

@onready var camera: Camera3D = $Camera
@onready var building_tool: BuildingTool = $BuildingTool

var world: VoxelWorld = null
var hud: Hud = null
## Session audio, assigned by Main. Null in isolated tests and headless runs.
var audio: AudioDirector = null
var controls_active := false
## Destination preparation holds movement until its collision is installed.
var collision_preparing := false
var viewmodel: Viewmodel = null
var viewmodel_enabled := true
var _session_active := false
var _pitch := 0.0
var crouched := false
var mouse_captured := false
var survival := SurvivalState.new(Inventory.PLAYER_CAPACITY)
var survival_mode := true
var needs_frozen := false
var is_dead := false
## Developer-only free terrain editing. This is deliberately separate from
## survival_mode so normal survival state and inventory remain intact.
var terrain_placement_mode := false
var flying := false
var swimming := false
var head_submerged := false
## Non-null while the player is aboard a placed boat (seated or standing).
var boat: Boat = null
## True while aboard but on the deck instead of at the oars.
var boat_standing := false
@export var swim_speed := 3.0
@export var swim_vertical_speed := 3.5
var _water_tint: ColorRect
var resting_on_ground := false
var sleeping_bed := BedSites.NONE

func _ready() -> void:
	InputActions.setup()
	var layer := CanvasLayer.new()
	add_child(layer)
	_water_tint = ColorRect.new()
	_water_tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_water_tint.color = Color(0.06, 0.19, 0.22, 0.30)
	_water_tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_water_tint.visible = false
	layer.add_child(_water_tint)
	viewmodel = Viewmodel.new()
	viewmodel.name = "Viewmodel"
	camera.add_child(viewmodel)
	viewmodel.setup(self)
	viewmodel.visible = false

func setup(p_world: VoxelWorld, p_hud: Hud) -> void:
	world = p_world
	world.beds.removed.connect(_on_bed_removed)
	hud = p_hud
	if building_tool != null:
		building_tool.setup(world, self, hud)

## Called when a world becomes playable.
func activate() -> void:
	_session_active = true
	set_viewmodel_visible(viewmodel_enabled)
	set_controls_enabled(true)
	set_mouse_captured(true)

func deactivate() -> void:
	wake()
	_session_active = false
	set_viewmodel_visible(viewmodel_enabled)
	set_controls_enabled(false)
	set_mouse_captured(false)

## Freezes movement without changing mouse capture (used by the developer
## console so typing cannot move the player).
func set_controls_enabled(enabled: bool) -> void:
	controls_active = enabled
	if not enabled:
		velocity = Vector3.ZERO
		resting_on_ground = false
		if building_tool != null:
			building_tool.cancel_harvest()

## Toggles the first-person arm (V by default, or `viewmodel on|off`).
func set_viewmodel_visible(enabled: bool) -> void:
	viewmodel_enabled = enabled
	if viewmodel != null:
		viewmodel.visible = enabled and _session_active and not is_sleeping()

func is_viewmodel_visible() -> bool:
	return viewmodel != null and viewmodel.visible

## Plays the brief placement/breaking animation (purely visual).
func play_viewmodel_swing() -> void:
	if viewmodel != null and viewmodel.visible:
		viewmodel.play_swing()

func set_mouse_captured(captured: bool) -> void:
	mouse_captured = captured
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE
	mouse_capture_changed.emit(captured)

func is_controlling() -> bool:
	return controls_active and mouse_captured

## Plays a gameplay effect through the session audio director when present.
func play_sfx(key: String, gain := 1.0, pitch_variance := 0.08) -> void:
	if audio != null and is_instance_valid(audio):
		audio.play_sfx(key, gain, pitch_variance)

func set_flying(enabled: bool) -> String:
	if flying == enabled:
		return ""
	if not enabled and world != null and PlayerSafety.is_body_blocked(world, global_position, get_body_size()):
		var safe := PlayerSafety.find_safe_position(world, global_position, get_body_size(), 6, 6, true)
		if not safe.ok:
			return "Cannot disable flight safely here; move to clear space first."
		global_position = safe.position
	flying = enabled
	velocity = Vector3.ZERO
	return ""

func get_camera() -> Camera3D:
	return camera

## Size of the real collision capsule (width, height, depth).
func get_body_size() -> Vector3:
	var shape_node := get_node_or_null("Collision") as CollisionShape3D
	if shape_node != null and shape_node.shape is CapsuleShape3D:
		var capsule := shape_node.shape as CapsuleShape3D
		return Vector3(capsule.radius * 2.0, capsule.height, capsule.radius * 2.0)
	return BODY_SIZE

## World-space box of the player's collision capsule, derived from the real
## CollisionShape3D (not from the origin point alone) with a small horizontal
## safety margin so edits cannot clip the capsule.
func get_body_aabb() -> AABB:
	var shape_node := get_node_or_null("Collision") as CollisionShape3D
	var size := get_body_size()
	var feet := global_position
	if shape_node != null and shape_node.shape is CapsuleShape3D:
		var capsule := shape_node.shape as CapsuleShape3D
		var center := global_transform * shape_node.position
		feet = center - Vector3(0.0, capsule.height * 0.5, 0.0)
	var margin := BODY_SAFETY_MARGIN
	return PlayerSafety.body_aabb(feet, size + Vector3(margin * 2.0, 0.0, margin * 2.0))

## Kept for callers that only need the player's occupying box.
func get_block_aabb() -> AABB:
	return get_body_aabb()

## Moves the player without changing the look direction. Callers are
## responsible for validating the destination (see PlayerSafety).
func teleport_to(position_value: Vector3) -> void:
	wake()
	resting_on_ground = false
	global_position = position_value
	collision_preparing = world != null and not world.collision_ready_for_motion(position_value, Vector3.ZERO)
	velocity = Vector3.ZERO

func get_look_angles() -> Vector2:
	return Vector2(rotation.y, _pitch)

func apply_saved_transform(position_value: Vector3, look_values: Array) -> void:
	wake()
	resting_on_ground = false
	global_position = position_value
	collision_preparing = world != null and not world.collision_ready_for_motion(position_value, Vector3.ZERO)
	velocity = Vector3.ZERO
	var yaw := 0.0
	var pitch := 0.0
	if look_values.size() > 0:
		yaw = wrapf(float(look_values[0]), -PI, PI)
	if look_values.size() > 1:
		pitch = clampf(float(look_values[1]), -PITCH_LIMIT, PITCH_LIMIT)
	rotation = Vector3(0.0, yaw, 0.0)
	_pitch = pitch
	camera.rotation = Vector3(_pitch, 0.0, 0.0)

func _unhandled_input(event: InputEvent) -> void:
	if not controls_active:
		return
	if is_sleeping():
		return

	if event.is_action_pressed("toggle_viewmodel"):
		set_viewmodel_visible(not viewmodel_enabled)
		if hud != null:
			hud.show_message("Viewmodel %s." % ("visible" if viewmodel_enabled else "hidden"), 1.5)
		get_viewport().set_input_as_handled()
		return

	if not mouse_captured:
		if event is InputEventMouseButton and event.pressed:
			set_mouse_captured(true)
			get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseMotion:
		_look(event.relative)

func _look(relative: Vector2) -> void:
	rotate_y(-relative.x * MOUSE_SENSITIVITY)
	_pitch = clampf(_pitch - relative.y * MOUSE_SENSITIVITY, -PITCH_LIMIT, PITCH_LIMIT)
	camera.rotation.x = _pitch

func _physics_process(delta: float) -> void:
	if world != null and world.simulation_paused:
		velocity = Vector3.ZERO
		return
	if world != null:
		collision_preparing = not world.collision_ready_for_motion(global_position, Vector3.ZERO)
		if collision_preparing:
			velocity = Vector3.ZERO
			return
	if world != null and world.sim_speed > 1:
		velocity = Vector3.ZERO
		return
	if boat != null:
		if not is_instance_valid(boat) or not is_instance_valid(world):
			_detach_boat()
		elif not boat_standing:
			_drive_boat(delta)
			return
		# Standing aboard keeps ordinary walking so the deck body supports the
		# capsule; only the seated state takes over movement.
	if world != null:
		var was_swimming := swimming
		swimming = world.contains_water(global_position + Vector3.UP * (0.65 if swimming else 0.85))
		if swimming != was_swimming:
			if audio != null and is_instance_valid(audio):
				audio.play_water_transition("water_enter" if swimming else "water_exit", 0.42, 0.10)
		head_submerged = world.contains_water(camera.global_position)
		_water_tint.visible = head_submerged
	if not is_controlling():
		velocity = Vector3.ZERO
		return
	if is_sleeping():
		if world.beds.owner(sleeping_bed) != self or not is_on_floor():
			wake()
		else:
			velocity = Vector3.DOWN
			if world == null or world.collision_ready_for_motion(global_position, velocity * delta):
				move_and_slide()
			return

	if flying:
		var vertical := float(Input.is_action_pressed("jump")) - float(Input.is_action_pressed("crouch"))
		velocity.y = vertical * WALK_SPEED
	elif swimming:
		var vertical := float(Input.is_action_pressed("jump")) - float(Input.is_action_pressed("crouch"))
		velocity.y = move_toward(velocity.y, vertical * swim_vertical_speed + 0.4, 12.0 * delta)
		if vertical > 0.0 and is_on_wall():
			velocity.y = JUMP_VELOCITY
	else:
		update_posture(Input.is_action_pressed("crouch"), delta)
		if is_on_floor():
			if not crouched and Input.is_action_just_pressed("jump"):
				velocity.y = JUMP_VELOCITY
		else:
			velocity.y -= GRAVITY * delta

	var input_vector := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if resting_on_ground:
		if input_vector != Vector2.ZERO or Input.is_action_pressed("jump") or not is_on_floor():
			resting_on_ground = false
			hud.show_message("Rest interrupted.")
	var direction := (transform.basis * Vector3(input_vector.x, 0.0, input_vector.y)).normalized()
	var sprinting := Input.is_action_pressed("sprint") and (not survival_mode or survival.can_sprint())
	var speed := SPRINT_SPEED if sprinting else WALK_SPEED
	if crouched:
		speed = CROUCH_SPEED
	if swimming and not flying:
		speed = swim_speed
	velocity.x = direction.x * speed
	velocity.z = direction.z * speed
	if world == null or world.collision_ready_for_motion(global_position, velocity * delta):
		move_and_slide()
	else:
		velocity = Vector3.ZERO
	if world != null and not world.inside_offshore_limit(global_position):
		global_position.x = clampf(global_position.x, 2.0, world.chunks_x * WorldConfig.CHUNK_SIZE - 2.0)
		global_position.z = clampf(global_position.z, 2.0, world.chunks_z * WorldConfig.CHUNK_SIZE - 2.0)
		velocity.x = 0.0
		velocity.z = 0.0
		if hud != null:
			hud.show_message("Open sea — offshore travel limit.", 2.0)
	if boat_standing and boat != null and is_instance_valid(boat) and not boat.supports_standing(global_position):
		# Walking, jumping, falling or swimming away is a physical dismount. Keep
		# the player's actual position and release the boat without teleporting.
		_detach_boat()

	if global_position.y < FALL_LIMIT and world != null:
		return_to_spawn()

func is_sleeping() -> bool:
	return sleeping_bed != BedSites.NONE

# ---------------------------------------------------------------------------
# Boats
# ---------------------------------------------------------------------------

func is_in_boat() -> bool:
	return boat != null and is_instance_valid(boat)

## True while aboard but not rowing.
func is_standing_in_boat() -> bool:
	return is_in_boat() and boat_standing

func _detach_boat() -> void:
	if boat != null and is_instance_valid(boat):
		boat.occupied_by = null
		boat.seated = false
	boat = null
	boat_standing = false
	$Collision.set_deferred("disabled", false)

## Releases any boat attachment without moving the player. A world reload frees
## every boat entity, so the player must let go before the replacement boats are
## restored; otherwise the stale reference blocks boarding the loaded boat.
func detach_from_boat() -> void:
	if boat == null:
		return
	_detach_boat()

## Seats the player in an unoccupied boat. The capsule is disabled so the player
## rides the boat instead of fighting its hull with physics.
func board_boat(target: Boat) -> String:
	if world == null or target == null or not is_instance_valid(target):
		return "There is no boat to board."
	if boat != null:
		return "Step off the current boat first."
	if target.world != world:
		return "That boat belongs to another world."
	if not target.can_board():
		return "That boat is already occupied."
	if target.global_position.distance_to(global_position) > 3.4:
		return "Move closer to the boat."
	wake()
	target.occupied_by = self
	target.seated = true
	boat = target
	boat_standing = false
	resting_on_ground = false
	building_tool.cancel_harvest()
	building_tool.hide_target()
	$Collision.set_deferred("disabled", true)
	global_position = target.seat_position()
	velocity = Vector3.ZERO
	swimming = false
	return ""

## Stops rowing and stands on the deck. The capsule comes back so the deck body
## can support the player, which is what previously fell through the hull.
func stand_in_boat() -> String:
	if not is_in_boat():
		return "You are not in a boat."
	if boat_standing:
		return "You are already standing."
	boat.seated = false
	boat.drive(0.0, 0.0, 0.0)
	boat_standing = true
	$Collision.set_deferred("disabled", false)
	global_position = boat.deck_position()
	velocity = Vector3.ZERO
	resting_on_ground = false
	return ""

## Sits back down and resumes rowing.
func sit_in_boat() -> String:
	if not is_in_boat():
		return "You are not in a boat."
	if not boat_standing:
		return "You are already rowing."
	boat_standing = false
	boat.seated = true
	$Collision.set_deferred("disabled", true)
	global_position = boat.seat_position()
	velocity = Vector3.ZERO
	resting_on_ground = false
	return ""

## Steps out at the first safe land position, or into the water beside the boat
## when every bank is blocked. The boat stays afloat and is recoverable.
func leave_boat() -> String:
	if boat == null or not is_instance_valid(boat):
		_detach_boat()
		return "You are not in a boat."
	var spot := Boat.find_dismount(world, boat.global_position, boat.heading, get_body_size())
	if not bool(spot["ok"]):
		return String(spot["error"])
	_detach_boat()
	$Collision.set_deferred("disabled", false)
	global_position = spot["position"]
	velocity = Vector3.ZERO
	resting_on_ground = false
	return ""

func _drive_boat(delta: float) -> void:
	if not boat.seated:
		boat.seated = true
	var throttle := 0.0
	var steer := 0.0
	if is_controlling() and not is_sleeping():
		throttle = float(Input.is_action_pressed("move_forward")) - float(Input.is_action_pressed("move_back"))
		# Positive steer turns right; matching the boat's yaw convention.
		steer = float(Input.is_action_pressed("move_left")) - float(Input.is_action_pressed("move_right"))
	boat.drive(delta, throttle, steer)
	global_position = boat.seat_position()
	velocity = Vector3.ZERO
	swimming = false
	head_submerged = world.contains_water(camera.global_position)
	_water_tint.visible = head_submerged

## Called once with the minutes actually advanced by the session clock.
func advance_needs(minutes: float) -> void:
	if is_dead or needs_frozen:
		return
	var recovery := 0.0
	if is_sleeping() and world.beds.owner(sleeping_bed) == self and is_on_floor():
		recovery = SurvivalState.BED_GAIN_PER_HOUR
	elif resting_on_ground and is_on_floor() and Input.get_vector("move_left", "move_right", "move_forward", "move_back") == Vector2.ZERO and not Input.is_action_pressed("jump"):
		recovery = SurvivalState.GROUND_GAIN_PER_HOUR
	if not survival_mode:
		return
	var activity := 0.0
	if building_tool.work.active:
		activity = SurvivalState.WORKING_ENERGY_PER_HOUR
	elif Vector2(velocity.x, velocity.z).length_squared() > 0.01:
		activity = SurvivalState.MOVING_ENERGY_PER_HOUR
	survival.advance(minutes, activity, recovery, survival_mode)
	if survival.is_dead():
		is_dead = true
		set_controls_enabled(false)
		set_mouse_captured(false)
		died.emit("dehydration")
	if recovery > 0.0 and survival.needs.energy >= 100.0:
		if is_sleeping():
			wake()
		elif resting_on_ground:
			resting_on_ground = false
			hud.show_message("Rested.")

func _on_bed_removed(bed: Vector3i) -> void:
	if sleeping_bed == bed:
		wake()

func aimed_sleeping_place(reach: float) -> Vector3i:
	return world.aimed_bed(camera.global_position, -camera.global_basis.z, reach)

func begin_sleep(bed: Vector3i) -> String:
	if not is_controlling() or not is_on_floor():
		return "Stand on firm ground beside the bed."
	if aimed_sleeping_place(HarvestAction.WORKBENCH_REACH) != bed:
		return "Look at a reachable bed."
	if not world.beds.reserve(bed, self):
		return "That bed is in use."
	sleeping_bed = bed
	resting_on_ground = false
	velocity = Vector3.ZERO
	building_tool.cancel_harvest()
	set_viewmodel_visible(viewmodel_enabled)
	camera.rotation.z = 0.12
	hud.set_sleeping(true)
	return ""

func wake() -> void:
	if not is_sleeping():
		return
	if is_instance_valid(world):
		world.beds.release(sleeping_bed, self)
	sleeping_bed = BedSites.NONE
	camera.rotation.z = 0.0
	set_viewmodel_visible(viewmodel_enabled)
	if is_instance_valid(hud):
		hud.set_sleeping(false)

func return_to_spawn() -> bool:
	var result := PlayerSafety.resolve_teleport(world, world.spawn_position, get_body_size())
	if not result.ok:
		return false
	apply_saved_transform(result.position, [0.0, 0.0])
	return true

## Resizes upwards from the feet during a physics tick. The eye always stays
## inside the current collider, even while entering a one-block tunnel.
func update_posture(held: bool, delta: float) -> void:
	var capsule: CapsuleShape3D = $Collision.shape
	if not held and is_equal_approx(capsule.height, BODY_SIZE.y):
		crouched = false
		return
	var low := held or not can_stand()
	var height := move_toward(capsule.height, CROUCH_HEIGHT if low else BODY_SIZE.y, POSTURE_SPEED * delta)
	if not is_equal_approx(capsule.height, height):
		set_body_height(height)
	crouched = low or height < BODY_SIZE.y

func set_body_height(height: float) -> void:
	var capsule: CapsuleShape3D = $Collision.shape
	capsule.height = clampf(height, CROUCH_HEIGHT, BODY_SIZE.y)
	$Collision.position.y = capsule.height * 0.5
	camera.position.y = capsule.height - (BODY_SIZE.y - EYE_HEIGHT)
	crouched = capsule.height < BODY_SIZE.y

func can_stand() -> bool:
	if world == null or PlayerSafety.is_body_blocked(world, global_position, BODY_SIZE):
		return false
	# Terrain is checked against the voxel data above. Sweep the existing
	# capsule through the extra headroom to catch other physics bodies too.
	var rise := BODY_SIZE.y - get_body_size().y
	return rise <= 0.0001 or not test_move(global_transform, Vector3.UP * rise, null, 0.0001)

func set_survival_mode(enabled: bool) -> void:
	survival_mode = enabled
	if enabled:
		terrain_placement_mode = false
	building_tool.cancel_harvest()
	building_tool.structure_mode = false
	building_tool.mode_changed.emit(false, building_tool.get_mode_description())
	survival_mode_changed.emit(enabled)

func set_terrain_placement_mode(enabled: bool) -> void:
	terrain_placement_mode = enabled
	survival_mode = not enabled
	building_tool.cancel_harvest()
	building_tool.structure_mode = false
	building_tool.mode_changed.emit(false, building_tool.get_mode_description())
	survival_mode_changed.emit(not enabled)
