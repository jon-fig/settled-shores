class_name Boat
extends Node3D
## Original low-poly wooden boat. Geometry is a handful of boxes so it matches
## the blocky art style and costs no extra texture. Movement is a lightweight
## kinematic controller: no rigid body, no fluid simulation, and only a few
## localized water reads per physics tick.

const LENGTH := 2.6
const WIDTH := 1.4
const SEAT_HEIGHT := 0.34
const MAX_SPEED := 6.5
const REVERSE_SPEED := 2.2
const ACCELERATION := 4.5
const BRAKING := 6.0
const TURN_SPEED := 1.5
const DRAFT := 0.16
const MIN_DEPTH := 1
const PLACEMENT_RADIUS := 5

const WOOD := Color("a56233")
const WOOD_LIGHT := Color("d79651")
const WOOD_DARK := Color("70432f")
const SEAT := Color("c08a54")
const OAR := Color("b57943")
const WATER := Color("2b7f9e")

var boat_id := ""
var world: VoxelWorld = null
var occupied_by: Node3D = null
var speed := 0.0
var heading := 0.0
## Latest rowing input, exposed for diagnostics and tests.
var throttle := 0.0
var steer := 0.0

var _left_paddle: Node3D
var _right_paddle: Node3D
var _row_phase := 0.0
var _paddling := 0.0

func _init() -> void:
	_build_model()

func setup(p_world: VoxelWorld, p_id: String) -> void:
	world = p_world
	boat_id = p_id
	name = "Boat_" + p_id

func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.85
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	if world != null:
		material.vertex_color_use_as_albedo = false
	return material

func _box(size: Vector3, at: Vector3, color: Color, parent: Node3D = self) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = _material(color)
	instance.position = at
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
	return instance

func _build_model() -> void:
	# Hull: a flat bottom, four raised rails and a lighter interior floor.
	_box(Vector3(WIDTH, 0.18, LENGTH), Vector3(0, 0.09, 0), WOOD_DARK)
	_box(Vector3(0.12, 0.44, LENGTH), Vector3(-WIDTH * 0.5 + 0.06, 0.31, 0), WOOD)
	_box(Vector3(0.12, 0.44, LENGTH), Vector3(WIDTH * 0.5 - 0.06, 0.31, 0), WOOD)
	_box(Vector3(WIDTH, 0.44, 0.12), Vector3(0, 0.31, -LENGTH * 0.5 + 0.06), WOOD_LIGHT)
	_box(Vector3(WIDTH, 0.44, 0.12), Vector3(0, 0.31, LENGTH * 0.5 - 0.06), WOOD_LIGHT)
	_box(Vector3(WIDTH - 0.24, 0.06, LENGTH - 0.3), Vector3(0, 0.23, 0), SEAT)
	# Two cross seats leave a clear seating area between them.
	_box(Vector3(WIDTH - 0.26, 0.10, 0.24), Vector3(0, SEAT_HEIGHT, -0.55), SEAT)
	_box(Vector3(WIDTH - 0.26, 0.10, 0.24), Vector3(0, SEAT_HEIGHT, 0.55), SEAT)
	# Original paddles: a shaft and blade on a pivot at each gunwale.
	_left_paddle = _paddle(Vector3(-WIDTH * 0.5 - 0.06, 0.46, 0.18), -1.0)
	_right_paddle = _paddle(Vector3(WIDTH * 0.5 + 0.06, 0.46, 0.18), 1.0)

func _paddle(at: Vector3, side: float) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = at
	add_child(pivot)
	_box(Vector3(0.055, 0.95, 0.055), Vector3(0, -0.32, 0.16), OAR, pivot)
	_box(Vector3(0.20, 0.32, 0.05), Vector3(0, -0.76, 0.34), WOOD_LIGHT, pivot)
	pivot.rotation = Vector3(-0.35, 0.22 * side, 0.30 * side)
	return pivot

## World-space seat used by the player camera body while aboard.
func seat_position() -> Vector3:
	var basis := Basis(Vector3.UP, rotation.y)
	return position + basis * Vector3(0, SEAT_HEIGHT, 0.02)

func forward() -> Vector3:
	return Basis(Vector3.UP, rotation.y) * Vector3(0, 0, -1)

## Water surface height under [param point], or -INF when the point is dry.
## Only a short vertical window is scanned; no world-wide search is performed.
func water_surface_at(point: Vector3) -> float:
	if world == null:
		return -INF
	var cell := Vector3i(floori(point.x), floori(point.y), floori(point.z))
	for probe in range(0, 4):
		var search := cell - Vector3i(0, probe, 0)
		var id := world.get_block(search)
		if Blocks.is_water(id):
			return float(search.y) + WaterMesh.height(id)
		if Blocks.is_solid(id):
			return -INF
	return -INF

func is_floating() -> bool:
	return water_surface_at(position + Vector3.UP * 0.5) > -INF

func depth_below(point: Vector3) -> int:
	if world == null:
		return 0
	var cell := Vector3i(floori(point.x), floori(point.y), floori(point.z))
	var depth := 0
	for step in range(0, 4):
		var probe := cell - Vector3i(0, step + 1, 0)
		if Blocks.is_water(world.get_block(probe)):
			depth += 1
		else:
			break
	return depth

## True when the boat item may be placed on the water cell below [param cell].
static func can_place_at(world: VoxelWorld, cell: Vector3i) -> Dictionary:
	if world == null:
		return {"ok": false, "error": "No world is loaded."}
	if not world.is_inside(cell) or not world.is_inside(cell + Vector3i.UP):
		return {"ok": false, "error": "The boat does not fit here."}
	if world.get_block(cell) != Blocks.AIR or world.get_block(cell + Vector3i.UP) != Blocks.AIR:
		return {"ok": false, "error": "The boat needs two clear cells above the water."}
	var water := cell + Vector3i.DOWN
	if not Blocks.is_water(world.get_block(water)):
		return {"ok": false, "error": "Place the boat on open water."}
	# A supported water body: water rests on solid ground and has a shoreline
	# or further water nearby. Suspended or isolated water rejects placement.
	var depth := 1
	var bed := water + Vector3i.DOWN
	while depth < 4 and Blocks.is_water(world.get_block(bed)):
		depth += 1
		bed += Vector3i.DOWN
	if not Blocks.is_solid(world.get_block(bed)):
		return {"ok": false, "error": "The water is not deep enough to float a boat."}
	var open := 0
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for y in range(0, 2):
				if world.get_block(cell + Vector3i(dx, y, dz)) != Blocks.AIR:
					return {"ok": false, "error": "The boat needs clear space around it."}
			var under := world.get_block(cell + Vector3i(dx, -1, dz))
			if Blocks.is_water(under):
				open += 1
	if open < 4:
		return {"ok": false, "error": "The boat needs a wider patch of water."}
	if world.drops.has(cell) or world.beds.footprint.has(cell):
		return {"ok": false, "error": "Something is in the way."}
	if world.boat_near(cell, 1.6) != null:
		return {"ok": false, "error": "Another boat is already here."}
	return {"ok": true, "error": ""}

## Finds a land or water dismount position around the boat. Land is preferred;
## water is allowed so the player can always leave a boat over deep water.
static func find_dismount(world: VoxelWorld, boat_position: Vector3, heading: float, size := Vector3(0.7, 1.7, 0.7)) -> Dictionary:
	if world == null:
		return {"ok": false, "error": "No world is loaded."}
	var basis := Basis(Vector3.UP, heading)
	var offsets := [
		Vector3(-1.15, 0, 0), Vector3(1.15, 0, 0),
		Vector3(0, 0, 1.15), Vector3(0, 0, -1.15),
		Vector3(-1.1, 0, 1.1), Vector3(1.1, 0, 1.1),
		Vector3(-1.1, 0, -1.1), Vector3(1.1, 0, -1.1),
	]
	for offset: Vector3 in offsets:
		# The deck sits slightly below a bank top, so try the deck height, the
		# bank level and one step up before giving up on land.
		for lift: float in [0.16, 0.0, 1.0]:
			var feet := boat_position + basis * offset + Vector3.UP * lift
			if PlayerSafety.is_safe_standing_position(world, feet, size):
				return {"ok": true, "position": feet, "water": false, "error": ""}
	# Fall back to open water above the local surface.
	var center := boat_position + basis * Vector3(0, 0, 1.25)
	var surface := water_surface_static(world, center)
	if surface > -INF:
		var feet := Vector3(center.x, surface, center.z)
		if PlayerSafety.is_inside_world(world, feet, size) and not PlayerSafety.is_body_blocked(world, feet, size):
			return {"ok": true, "position": feet, "water": true, "error": ""}
	return {"ok": false, "error": "No safe place to step off the boat."}

static func water_surface_static(world: VoxelWorld, point: Vector3) -> float:
	var cell := Vector3i(floori(point.x), floori(point.y), floori(point.z))
	for probe in range(0, 4):
		var search := cell - Vector3i(0, probe, 0)
		var id := world.get_block(search)
		if Blocks.is_water(id):
			return float(search.y) + WaterMesh.height(id)
		if Blocks.is_solid(id):
			return -INF
	return -INF

## Approximate hull bounds used for aim picking.
func bounds() -> AABB:
	return AABB(position + Vector3(-WIDTH * 0.5, 0.0, -LENGTH * 0.5), Vector3(WIDTH, 0.9, LENGTH))

func can_board() -> bool:
	return occupied_by == null

## Rejects movement into solid terrain and off the edge of a water body.
func _blocked(target: Vector3) -> bool:
	var cell := Vector3i(floori(target.x), floori(target.y), floori(target.z))
	if not world.is_inside(cell):
		return true
	# The hull occupies roughly one block above the waterline, so check both.
	for dy in range(0, 2):
		var probe := cell + Vector3i(0, dy, 0)
		if Blocks.is_solid(world.get_block(probe)) or world.beds.footprint.has(probe):
			return true
	return water_surface_at(target + Vector3.UP * 0.5) == -INF

## Advances one physics step. [param p_throttle] and [param p_steer] are -1..1.
func drive(delta: float, p_throttle: float, p_steer: float) -> void:
	throttle = clampf(p_throttle, -1.0, 1.0)
	steer = clampf(p_steer, -1.0, 1.0)
	if world == null:
		return
	var target := MAX_SPEED * throttle if throttle >= 0.0 else REVERSE_SPEED * throttle
	var rate := ACCELERATION if absf(throttle) > 0.01 else BRAKING
	speed = move_toward(speed, target, rate * delta)
	var turn_scale := clampf(absf(speed) / 2.0, 0.25, 1.0)
	if speed < -0.05:
		turn_scale *= -1.0
	heading = wrapf(heading + steer * TURN_SPEED * delta * turn_scale, -PI, PI)
	rotation.y = heading
	if absf(speed) < 0.01:
		speed = 0.0
		return
	var step := forward() * speed * delta
	var candidate := position + step
	# Check the bow as well as the centre so the long hull cannot clip a bank.
	var bow := candidate + forward() * (LENGTH * 0.42)
	if _blocked(candidate) or _blocked(bow):
		speed = 0.0
		return
	position = candidate
	var surface := water_surface_at(candidate + Vector3.UP * 0.5)
	if surface > -INF:
		position.y = lerpf(position.y, surface - DRAFT, minf(1.0, delta * 8.0))

func _process(delta: float) -> void:
	var rowing := absf(speed) > 0.15 or absf(throttle) > 0.05
	_paddling = move_toward(_paddling, 1.0 if rowing else 0.0, delta * 3.0)
	_row_phase += delta * (3.4 + absf(speed) * 1.1) if rowing else 0.0
	var stroke := sin(_row_phase) * 0.52 * _paddling
	var steer_swing := steer * 0.22 * _paddling
	_left_paddle.rotation = Vector3(-0.35 + stroke, 0.22 - steer_swing, 0.30 - stroke * 0.18)
	_right_paddle.rotation = Vector3(-0.35 - stroke, -0.22 - steer_swing, -0.30 + stroke * 0.18)

func to_save_entry() -> Dictionary:
	return {
		"id": boat_id,
		"position": [position.x, position.y, position.z],
		"heading": heading,
	}
