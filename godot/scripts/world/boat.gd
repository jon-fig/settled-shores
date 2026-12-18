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
## Hull proportions. Parts overlap *inside* the hull volume instead of sharing a
## plane, so no two visible faces are coplanar and the hull cannot z-fight.
const HULL_FLOOR := 0.18
const RAIL_HEIGHT := 0.44
const RAIL_WIDTH := 0.12
const RAIL_INSET := 0.02
const HULL_OVERLAP := 0.02
## Walkable deck plate: top surface of the interior floor plus this clearance.
const DECK_PLATE := 0.06
## Top surface of the walkable interior floor.
const DECK_TOP := HULL_FLOOR + DECK_PLATE
## Extra horizontal room before a standing player is considered off the deck.
## This avoids attachment flicker at the rail while still clearing promptly
## after walking, jumping or falling away.
const DECK_SUPPORT_MARGIN := 0.18

const WOOD := Color("765537")
const WOOD_LIGHT := Color("9c774b")
const WOOD_DARK := Color("4a3427")
const SEAT := Color("8d704e")
const OAR := Color("77583b")
const WATER := Color("397d80")

var boat_id := ""
var world: VoxelWorld = null
var occupied_by: Node3D = null
var speed := 0.0
var heading := 0.0
## Latest rowing input, exposed for diagnostics and tests.
var throttle := 0.0
var steer := 0.0

## True while the hull is resting on a water surface.
var floating := false
## True while the player is seated and rowing. A boat someone is standing in is
## still occupied, but nobody is driving it, so buoyancy has to run itself.
var seated := false

var _left_paddle: Node3D
var _right_paddle: Node3D
var _row_phase := 0.0
var _paddling := 0.0
var _deck_body: AnimatableBody3D
var _deck_shape: CollisionShape3D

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
	# Hull: a flat bottom, four raised rails and a lighter interior floor. Every
	# part is inset or sunk slightly into its neighbour, so no two boxes share a
	# face plane. The previous layout had the rails flush with the hull sides and
	# the end planks flush with the hull ends, which is what flickered.
	var floor_y := HULL_FLOOR * 0.5
	_box(Vector3(WIDTH, HULL_FLOOR, LENGTH), Vector3(0, floor_y, 0), WOOD_DARK)
	var rail_y := HULL_FLOOR
	var rail_x := WIDTH * 0.5 - RAIL_INSET - RAIL_WIDTH * 0.5
	var rail_length := LENGTH - 0.26
	_box(Vector3(RAIL_WIDTH, RAIL_HEIGHT, rail_length), Vector3(-rail_x, rail_y + RAIL_HEIGHT * 0.5 - HULL_OVERLAP, 0), WOOD)
	_box(Vector3(RAIL_WIDTH, RAIL_HEIGHT, rail_length), Vector3(rail_x, rail_y + RAIL_HEIGHT * 0.5 - HULL_OVERLAP, 0), WOOD)
	# The end planks are narrower than the rails' inner faces and stop short of
	# the hull ends, so neither axis is coplanar with another part.
	var plank_width := WIDTH - 0.30
	var plank_depth := 0.13
	var plank_z := LENGTH * 0.5 - plank_depth * 0.5 - 0.005
	_box(Vector3(plank_width, RAIL_HEIGHT, plank_depth), Vector3(0, rail_y + RAIL_HEIGHT * 0.5 - HULL_OVERLAP, -plank_z), WOOD_LIGHT)
	_box(Vector3(plank_width, RAIL_HEIGHT, plank_depth), Vector3(0, rail_y + RAIL_HEIGHT * 0.5 - HULL_OVERLAP, plank_z), WOOD_LIGHT)
	# Interior floor and cross seats are inset from the rails and sunk into the
	# piece below them.
	var deck_y := HULL_FLOOR + DECK_PLATE * 0.5 - 0.01
	_box(Vector3(WIDTH - 0.30, DECK_PLATE, LENGTH - 0.34), Vector3(0, deck_y, 0), SEAT)
	var seat_center := SEAT_HEIGHT - 0.05
	_box(Vector3(WIDTH - 0.34, 0.17, 0.24), Vector3(0, seat_center, -0.55), SEAT)
	_box(Vector3(WIDTH - 0.34, 0.17, 0.24), Vector3(0, seat_center, 0.55), SEAT)
	# Original paddles: a shaft and blade on a pivot at each gunwale.
	_left_paddle = _paddle(Vector3(-WIDTH * 0.5 - 0.06, 0.46, 0.18), -1.0)
	_right_paddle = _paddle(Vector3(WIDTH * 0.5 + 0.06, 0.46, 0.18), 1.0)
	_build_deck_collision(deck_y)

func _paddle(at: Vector3, side: float) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = at
	add_child(pivot)
	_box(Vector3(0.055, 0.95, 0.055), Vector3(0, -0.32, 0.16), OAR, pivot)
	_box(Vector3(0.20, 0.32, 0.05), Vector3(0, -0.76, 0.34), WOOD_LIGHT, pivot)
	pivot.rotation = Vector3(-0.35, 0.22 * side, 0.30 * side)
	return pivot

## Walkable deck: one kinematic box on the world collision layer so a player who
## stands up inside the boat has a floor instead of falling through the hull.
func _build_deck_collision(_deck_y: float) -> void:
	_deck_body = AnimatableBody3D.new()
	_deck_body.name = "Deck"
	_deck_body.collision_layer = 1
	_deck_body.collision_mask = 0
	# Deliberately not sync_to_physics: that hands the transform to the physics
	# server, which reset the plate to the world origin and dropped the player
	# straight through the hull. A plain kinematic body follows the boat.
	_deck_body.sync_to_physics = false
	_deck_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(WIDTH - 0.30, 0.10, LENGTH - 0.34)
	_deck_shape.shape = box
	_deck_shape.position = Vector3(0, DECK_TOP - 0.05, 0)
	_deck_body.add_child(_deck_shape)
	add_child(_deck_body)

## World-space seat used by the player camera body while aboard.
func seat_position() -> Vector3:
	var basis := Basis(Vector3.UP, rotation.y)
	return position + basis * Vector3(0, SEAT_HEIGHT, 0.02)

## World-space standing position on the interior floor.
func deck_position() -> Vector3:
	var basis := Basis(Vector3.UP, rotation.y)
	return position + basis * Vector3(0, DECK_TOP + 0.04, 0)

## Whether [param point] is still physically supported by this boat's deck.
## Attachment state follows the player's real position, not merely a stored
## boat reference.
func supports_standing(point: Vector3) -> bool:
	var local := to_local(point)
	var half_width := (WIDTH - 0.30) * 0.5 + DECK_SUPPORT_MARGIN
	var half_length := (LENGTH - 0.34) * 0.5 + DECK_SUPPORT_MARGIN
	return (
		absf(local.x) <= half_width
		and absf(local.z) <= half_length
		and local.y >= DECK_TOP - 0.32
		and local.y <= DECK_TOP + 0.75
	)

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

## Keeps the hull on the local water surface. Runs for occupied and unoccupied
## boats and independent of throttle, so a moored boat still rises and falls
## with its water and a dismounted boat does not sink.
func track_surface(delta: float) -> void:
	var surface := water_surface_at(position + Vector3.UP * 0.5)
	floating = surface > -INF
	if not floating:
		return
	position.y = lerpf(position.y, surface - DRAFT, minf(1.0, maxf(0.0, delta) * 8.0))

## Unoccupied boats track the surface every physics step. A boat someone is
## standing in belongs to the player's physics instead.
func _physics_process(delta: float) -> void:
	if world == null or world.simulation_paused or world.sim_speed > 1:
		return
	if not seated:
		track_surface(delta)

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
	if not world.inside_offshore_limit(target):
		return true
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
	if world != null and world.profiler.enabled:
		var started_us := Time.get_ticks_usec()
		_drive(delta, p_throttle, p_steer)
		world.profiler.record("boat", Time.get_ticks_usec() - started_us)
		return
	_drive(delta, p_throttle, p_steer)

func _drive(delta: float, p_throttle: float, p_steer: float) -> void:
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
		# Buoyancy must keep running while the boat is stopped; the previous
		# early return here froze the hull in mid-air.
		track_surface(delta)
		return
	var step := forward() * speed * delta
	if not world.collision_ready_for_motion(position, step):
		speed = 0.0
		track_surface(delta)
		return
	var candidate := position + step
	# Check the bow as well as the centre so the long hull cannot clip a bank.
	var bow := candidate + forward() * (LENGTH * 0.42)
	if _blocked(candidate) or _blocked(bow):
		speed = 0.0
		track_surface(delta)
		return
	position = candidate
	track_surface(delta)

func _process(delta: float) -> void:
	# Residual hull inertia is not rowing. Paddle motion follows an occupied,
	# seated boat with active input and therefore stops as soon as the rower
	# releases movement, stands up or leaves.
	var rowing := (
		seated and occupied_by != null and is_instance_valid(occupied_by)
		and (absf(throttle) > 0.05 or absf(steer) > 0.05)
	)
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
