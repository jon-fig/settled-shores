class_name ThirdPersonCamera
extends Camera3D
## Reusable orbiting third-person follow camera.
##
## It is deliberately generic: it follows any [Node3D] through [method follow],
## keeps its own orbit state and pulls itself in front of terrain. Nothing here
## knows about villagers, the console or the player — the developer spectator
## controller and a future third-person player camera can both drive it.
##
## The camera never moves its target. It only reads the target's transform and,
## when [member avoid_terrain] is on, samples authoritative voxel data so the
## view does not end up inside a hill.

## Emitted when the follow target disappears (freed or removed from the tree).
signal target_lost

const DEFAULT_DISTANCE := 4.6
const MIN_DISTANCE := 1.4
const MAX_DISTANCE := 16.0
const MIN_PITCH := -1.25
const MAX_PITCH := 0.95
const DEFAULT_PITCH := -0.26
const TARGET_HEIGHT := 1.35
const MOUSE_SENSITIVITY := 0.0022
const ZOOM_STEP := 0.8
## Distance kept between the lens and the first solid voxel in the way.
const TERRAIN_CLEARANCE := 0.30
const FLOOR_CLEARANCE := 0.35
## Higher values snap faster; the value is a rate, not a fraction per frame.
const DEFAULT_SMOOTHING := 9.0

var world: VoxelWorld = null
## Node currently followed, or null.
var target: Node3D = null
## Stable identifier of the followed actor, for reports and tests.
var target_id := ""
var yaw := 0.0
var pitch := DEFAULT_PITCH
var distance := DEFAULT_DISTANCE
var avoid_terrain := true
var input_enabled := true
var smoothing := DEFAULT_SMOOTHING

var _focus := Vector3.ZERO
var _initialised := false

## Starts following [param node]. A null world only disables terrain avoidance.
func follow(node: Node3D, p_world: VoxelWorld = null, p_id := "") -> void:
	target = node
	world = p_world
	target_id = p_id
	_initialised = false
	if node != null and is_instance_valid(node):
		yaw = node.rotation.y
	_update_transform(0.0, true)

## Stops following and clears the orbit state.
func release() -> void:
	target = null
	target_id = ""
	world = null
	_initialised = false

func has_target() -> bool:
	return target != null and is_instance_valid(target) and target.is_inside_tree()

## World position the camera looks at (the target's head, not its feet).
func focus_point() -> Vector3:
	if not has_target():
		return _focus
	return target.global_position + Vector3.UP * TARGET_HEIGHT

## Orbit and zoom in one call, used by the external bridge and by tests.
## Values are clamped to the same limits as mouse input.
func set_orbit(p_yaw: float, p_pitch: float, p_distance := NAN) -> void:
	if is_finite(p_yaw):
		yaw = wrapf(p_yaw, -PI, PI)
	if is_finite(p_pitch):
		pitch = clampf(p_pitch, MIN_PITCH, MAX_PITCH)
	if is_finite(p_distance):
		distance = clampf(p_distance, MIN_DISTANCE, MAX_DISTANCE)

func orbit_by(yaw_delta: float, pitch_delta: float) -> void:
	set_orbit(yaw + yaw_delta, pitch + pitch_delta)

func zoom_by(steps: float) -> void:
	set_orbit(yaw, pitch, distance + steps * ZOOM_STEP)

## Advances the camera. Called every frame while spectating, and directly by
## tests so a follow can be verified without waiting for real frames.
func _update_transform(delta: float, snap := false) -> void:
	if not has_target():
		return
	var focus := focus_point()
	if snap or not _initialised:
		_focus = focus
		_initialised = true
		global_position = _solve_position(focus)
	elif delta > 0.0:
		# Exponential smoothing is frame-rate independent and keeps the follow
		# soft without the camera drifting behind a walking villager.
		var weight := 1.0 - exp(-smoothing * delta)
		_focus = _focus.lerp(focus, weight)
		global_position = global_position.lerp(_solve_position(_focus), weight)
	else:
		global_position = _solve_position(focus)
	_look_at_focus(_focus)

func _process(delta: float) -> void:
	if not has_target():
		if target != null and not is_instance_valid(target):
			release()
			target_lost.emit()
		return
	_update_transform(delta)

func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled or not has_target() or not current:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		orbit_by(-event.relative.x * MOUSE_SENSITIVITY, -event.relative.y * MOUSE_SENSITIVITY)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(-1.0)
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(1.0)
			get_viewport().set_input_as_handled()

# ---------------------------------------------------------------------------
# Placement
# ---------------------------------------------------------------------------

func _look_at_focus(focus: Vector3) -> void:
	var offset := global_position - focus
	if offset.length_squared() < 0.0001:
		return
	# Keep the up vector stable so an almost vertical orbit cannot flip the view.
	look_at(focus, Vector3.UP)

## Offset of the lens from the focus point for the current orbit state.
func _boom_direction() -> Vector3:
	var horizontal := cos(pitch)
	return Vector3(sin(yaw) * horizontal, -sin(pitch), cos(yaw) * horizontal).normalized()

func _solve_position(focus: Vector3) -> Vector3:
	var direction := _boom_direction()
	var allowed := distance
	if avoid_terrain and world != null:
		allowed = _clear_distance(focus, direction, distance)
	var point := focus + direction * allowed
	if avoid_terrain and world != null:
		point.y = maxf(point.y, _floor_height(point))
	return point

## Shortens the boom so the lens stays in front of the first solid voxel.
func _clear_distance(focus: Vector3, direction: Vector3, wanted: float) -> float:
	var hit: Dictionary = world.raycast_blocks(focus, direction, wanted)
	if hit.is_empty():
		return wanted
	var hit_distance := float(hit.get("distance", 0.0))
	return clampf(hit_distance - TERRAIN_CLEARANCE, MIN_DISTANCE * 0.5, wanted)

## Lowest height that keeps the lens out of the ground below it.
func _floor_height(point: Vector3) -> float:
	var cell := Vector3i(floori(point.x), floori(point.y), floori(point.z))
	for probe in range(0, 3):
		var column := Vector3i(cell.x, cell.y - probe, cell.z)
		if world.is_inside(column) and Blocks.is_solid(world.get_block(column)):
			return float(column.y + 1) + FLOOR_CLEARANCE
	return point.y - 100.0

## Serializable snapshot for reports and the external bridge.
func describe() -> Dictionary:
	return {
		"target": target_id,
		"active": has_target(),
		"position": [global_position.x, global_position.y, global_position.z],
		"focus": [focus_point().x, focus_point().y, focus_point().z],
		"yaw": yaw,
		"pitch": pitch,
		"distance": global_position.distance_to(focus_point()) if has_target() else distance,
		"avoid_terrain": avoid_terrain,
	}
