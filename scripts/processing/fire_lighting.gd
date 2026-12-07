class_name FireLighting
extends Node3D
## Small, stable pool of real-time local lights for nearby active fires.
## All fire sources continue simulating even when this pool does not represent them.

const REFRESH_SECONDS := 0.20
const STICKY_MARGIN := 1.25

var world: VoxelWorld
var focus: Node3D
var player: Player
var _lights: Array[OmniLight3D] = []
var _assignments: Array[String] = []
var _refresh := 0.0
var _phase := 0.0

func setup(p_world: VoxelWorld, p_focus: Node3D, p_player: Player = null) -> void:
	world = p_world
	focus = p_focus
	player = p_player
	for index in range(FireBalance.MAX_LOCAL_LIGHTS):
		var light := OmniLight3D.new()
		light.name = "FireLight%d" % index
		light.light_color = Color("#ffb45e")
		light.light_energy = 0.90
		light.omni_range = FireBalance.CAMPFIRE_LIGHT_RANGE
		light.shadow_enabled = false
		light.visible = false
		add_child(light)
		_lights.append(light)
		_assignments.append("")

func _process(delta: float) -> void:
	if world == null or not is_instance_valid(world) or focus == null or not is_instance_valid(focus):
		_clear_lights()
		return
	_phase += delta
	_refresh -= delta
	if _refresh <= 0.0:
		_refresh = REFRESH_SECONDS
		_assign_nearby()
	for index in range(_lights.size()):
		if _lights[index].visible:
			_lights[index].light_energy = 0.87 + 0.06 * sin(_phase * 7.0 + index * 1.7)
			if _assignments[index] == "held_torch":
				_lights[index].global_position = _focus_position() - _focus_basis().z * 0.7 + _focus_basis().x * 0.24 - _focus_basis().y * 0.23

func active_count() -> int:
	var count := 0
	for light: OmniLight3D in _lights:
		if light.visible:
			count += 1
	return count

func _candidates() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if player != null and is_instance_valid(player) and player.survival.inventory.active_item() == "lit_torch":
		result.append({"key": "held_torch", "position": _focus_position() - _focus_basis().z * 0.7 + _focus_basis().x * 0.24 - _focus_basis().y * 0.23, "range": FireBalance.TORCH_LIGHT_RANGE, "distance": -1.0})
	for cell: Vector3i in world.fire_sources.entries:
		if world.fire_sources.is_burning(cell) and world.fire_sources.visual_for(cell) != null:
			var at := Vector3(cell) + Vector3(0.5, 0.43, 0.5)
			var torch := world.fire_sources.kind_at(cell) == "torch"
			result.append({"key": "%s:%d,%d,%d" % ["torch" if torch else "campfire", cell.x, cell.y, cell.z], "position": at, "range": FireBalance.TORCH_LIGHT_RANGE if torch else FireBalance.CAMPFIRE_LIGHT_RANGE, "distance": _focus_position().distance_squared_to(at)})
	for cell: Vector3i in world.stations.entries:
		var station: ProcessingStation = world.stations.entries[cell]
		if station.is_active() and world.stations.owns_visual(cell):
			var at := Vector3(cell) + Vector3(0.5, 0.45, 0.5)
			result.append({"key": "furnace:%d,%d,%d" % [cell.x, cell.y, cell.z], "position": at, "range": FireBalance.FURNACE_LIGHT_RANGE, "distance": _focus_position().distance_squared_to(at)})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.distance) < float(b.distance))
	return result

func _assign_nearby() -> void:
	var candidates := _candidates()
	var nearby: Array[Dictionary] = []
	for candidate: Dictionary in candidates:
		var max_distance := float(candidate.range) + 3.0
		if String(candidate.key) == "held_torch" or float(candidate.distance) <= max_distance * max_distance:
			nearby.append(candidate)
	candidates = nearby
	var by_key := {}
	for candidate: Dictionary in candidates:
		by_key[candidate.key] = candidate
	var selected: Array[Dictionary] = []
	# Keep a currently represented source if it remains nearly as relevant as
	# the closest source. This avoids visible swaps around the pool boundary.
	for key: String in _assignments:
		if key == "" or not by_key.has(key):
			continue
		var candidate: Dictionary = by_key[key]
		var cutoff := INF
		if selected.size() < _lights.size():
			cutoff = INF
		elif not candidates.is_empty():
			cutoff = float(candidates[min(candidates.size() - 1, _lights.size() - 1)].distance)
		if float(candidate.distance) <= cutoff + STICKY_MARGIN * STICKY_MARGIN:
			selected.append(candidate)
			by_key.erase(key)
	for candidate: Dictionary in candidates:
		if selected.size() >= _lights.size():
			break
		if by_key.has(candidate.key):
			selected.append(candidate)
			by_key.erase(candidate.key)
	for index in range(_lights.size()):
		if index >= selected.size():
			_lights[index].visible = false
			_assignments[index] = ""
			continue
		var candidate: Dictionary = selected[index]
		_lights[index].position = candidate.position
		_lights[index].omni_range = float(candidate.range)
		_lights[index].visible = true
		_assignments[index] = String(candidate.key)

func _clear_lights() -> void:
	for index in range(_lights.size()):
		_lights[index].visible = false
		_assignments[index] = ""

func _focus_position() -> Vector3:
	return focus.global_position if focus.is_inside_tree() else focus.position

func _focus_basis() -> Basis:
	return focus.global_basis if focus.is_inside_tree() else focus.basis
