class_name VillagerRest
extends RefCounted
## Executes one rest intention. Search probes are spread across physics ticks.

signal sleeping_changed(sleeping: bool)

const SEARCH_RADIUS := 24.0
const MAX_PROBES := 16
const PATH_NODES := NavigationPolicy.STANDARD_NODES
const POSE_SECONDS := 0.32

var preferred := BedSites.NONE
var reserved := BedSites.NONE
var phase := "":
	set(value):
		var was_sleeping := phase == "sleeping"
		phase = value
		if was_sleeping != (phase == "sleeping"):
			sleeping_changed.emit(phase == "sleeping")
var rejection := ""
var known: Array[Vector3i] = []
var search_origin := BedSites.NONE
var candidate_count := 0
var last_probe_count := 0
var _registry_revision := -1
var slept_minutes := 0.0
var _route: NavigationSearch
var _route_bed := BedSites.NONE
var _route_scheduler: NavigationScheduler
var _stand := BedSites.NONE
var _stands: Array[Vector3i] = []
var _site_index := 0
var _probes := 0
var _wait := 0.0

func reset(npc: Villager) -> void:
	if _route != null:
		_route_scheduler.cancel(_route)
		_route = null
	if npc.world != null:
		npc.world.beds.release(reserved, npc)
	reserved = BedSites.NONE
	phase = ""
	rejection = ""
	known.clear()
	search_origin = BedSites.NONE
	candidate_count = 0
	last_probe_count = 0
	_registry_revision = -1
	slept_minutes = 0.0
	_stands.clear()
	_site_index = 0
	_probes = 0
	_wait = 0.0

func _discover(npc: Villager) -> void:
	var from := npc.get_cell()
	_stands.clear()
	_site_index = 0
	_probes = 0
	search_origin = from
	_registry_revision = npc.world.beds.revision
	if preferred != BedSites.NONE and not npc.world.beds.entries.has(preferred):
		preferred = BedSites.NONE
	known.clear()
	for cell: Vector3i in npc.world.beds.entries:
		if (cell - from).length_squared() <= SEARCH_RADIUS * SEARCH_RADIUS:
			known.append(cell)
	candidate_count = known.size()
	last_probe_count = 0
	if preferred == BedSites.NONE:
		var home := npc.world.home_settlement(npc.npc_id)
		if not home.is_empty():
			var hearth: Variant = home.get("cell", [])
			if hearth is Array and hearth.size() == 3:
				var hearth_cell := Vector3i(int(hearth[0]), int(hearth[1]), int(hearth[2]))
				for bed: Vector3i in known:
					if absf(hearth_cell.distance_to(bed)) <= int(home.get("radius", 0)):
						preferred = bed
						break
	known.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		if a == preferred or b == preferred:
			return a == preferred and b != preferred
		var da := (a - from).length_squared()
		var db := (b - from).length_squared()
		return a < b if da == db else da < db)
	phase = "searching"
	rejection = "No known bed in range."

func _search(npc: Villager) -> void:
	var sites := npc.world.beds
	if _route != null:
		if _route.status == "searching":
			return
		var result := _route.result
		_route = null
		# The bed stays reserved from the moment it is chosen, so a later
		# requester cannot win a race while this route is still resolving.
		if sites.entries.has(_route_bed) and sites.owner(_route_bed) == npc and npc.accept_route(result):
			rejection = ""
			npc.rest_decision = "bed selected"
			phase = "approaching"
			return
		sites.release(_route_bed, npc)
		reserved = BedSites.NONE
		npc.stop_moving()
		rejection = "Bed approach unreachable or occupied."
		return
	while _site_index < known.size() and _probes < MAX_PROBES:
		var bed := known[_site_index]
		if not sites.entries.has(bed) or sites.owner(bed) != null:
			rejection = "Bed occupied." if sites.entries.has(bed) else "Bed removed."
		else:
			if _stands.is_empty():
				_stands = sites.stands(npc.world, bed)
				if _stands.is_empty():
					rejection = "Bed has no clear approach."
			if not _stands.is_empty():
				_stand = _stands.pop_front()
				_probes += 1
				last_probe_count = _probes
				if _stands.is_empty():
					_site_index += 1
				if npc.world.is_walkable(_stand) and npc.is_inside_tree() and npc.world.is_inside_tree():
					if not sites.reserve(bed, npc):
						rejection = "Bed occupied."
						continue
					reserved = bed
					_route_bed = bed
					_route_scheduler = npc.world.navigation
					_route = VoxelNavigation.start_search(npc.world, npc.get_cell(), _stand, PATH_NODES)
					var rest_priority := NavigationPolicy.PRIORITY_URGENT if npc.survival.needs.energy <= SurvivalState.CRITICAL_RESERVE else NavigationPolicy.PRIORITY_PREVENTIVE
					if not _route_scheduler.submit(_route, npc, NavigationPolicy.EXTENDED_NODES, rest_priority):
						sites.release(bed, npc)
						reserved = BedSites.NONE
						_route = null
						rejection = "Bed approach queue is full."
						return
					return
				var rest_priority := NavigationPolicy.PRIORITY_URGENT if npc.survival.needs.energy <= SurvivalState.CRITICAL_RESERVE else NavigationPolicy.PRIORITY_PREVENTIVE
				if npc.world.is_walkable(_stand) and npc.move_to_cell(_stand, PATH_NODES, rest_priority) and sites.reserve(bed, npc):
					reserved = bed
					rejection = ""
					npc.rest_decision = "bed selected"
					phase = "approaching"
					return
				rejection = "Bed approach unreachable."
				return
		_site_index += 1
		_stands.clear()
	phase = "grounded"
	if candidate_count == 0:
		rejection = "No bed within 24 blocks."
	npc.rest_decision = "grounded fallback: " + rejection

## Empty means still running. A terminal dictionary contains the actual rest
## mode and any navigation rejection prior to using the ground fallback.
func tick(npc: Villager, delta: float) -> Dictionary:
	if phase == "":
		_discover(npc)
	if reserved != BedSites.NONE and npc.world.beds.owner(reserved) != npc:
		return _return_to_search(npc, "Bed was removed.")
	match phase:
		"searching":
			_search(npc)
		"approaching":
			if npc.is_walking():
				return {}
			if npc.get_cell() != _stand or not npc.world.is_walkable(_stand):
				npc.world.beds.release(reserved, npc)
				npc.stop_moving()
				reserved = BedSites.NONE
				rejection = "Bed route was blocked."
				phase = "searching"
				return {}
			if npc.is_on_floor():
				phase = "entering"
				_wait = POSE_SECONDS
		"entering", "sleeping", "waking":
			if not npc.is_on_floor() or not npc.world.is_walkable(_stand):
				return _return_to_search(npc, "Bed approach lost its footing.")
			if phase == "sleeping":
				var energy: float = npc.survival.needs.energy
				var routine := DailyRoutine.phase(npc.world.clock, npc.npc_id)
				if energy < 100.0 and not (npc.tasks.current.maintenance and DailyRoutine.rested_for_day(routine, energy)):
					return {}
				preferred = reserved
				phase = "waking"
				_wait = POSE_SECONDS
				return {}
			_wait -= delta
			if _wait <= 0.0:
				if phase == "waking":
					return {"mode": "bed", "bed": coordinates(reserved), "slept_hours": slept_minutes / 60.0, "error": "", "probes": _probes}
				phase = "sleeping"
				slept_minutes = 0.0
		"grounded":
			if npc.world.beds.revision != _registry_revision or npc.get_cell() != search_origin:
				_discover(npc)
				return {}
			if npc.is_on_floor() and npc.survival.needs.energy >= DailyRoutine.GROUND_WAKE_ENERGY:
				return {"mode": "ground", "bed_rejection": rejection, "error": "", "probes": _probes}
	return {}

func recovery_rate(npc: Villager) -> float:
	# The wake pose still holds the bed, so recovery continues through it and
	# does not lose energy to ordinary drain during the transition.
	if phase in ["sleeping", "waking"] and npc.is_on_floor() and npc.world.beds.owner(reserved) == npc:
		return SurvivalState.BED_GAIN_PER_HOUR
	if phase == "grounded" and npc.is_on_floor():
		return SurvivalState.GROUND_GAIN_PER_HOUR
	return 0.0

func bed_removed(npc: Villager, bed: Vector3i) -> void:
	if reserved == bed:
		_return_to_search(npc, "Bed was removed.")

func _return_to_search(npc: Villager, reason: String) -> Dictionary:
	if _route != null:
		_route_scheduler.cancel(_route)
		_route = null
	npc.world.beds.release(reserved, npc)
	npc.stop_moving()
	reserved = BedSites.NONE
	rejection = reason
	_wait = 0.0
	_discover(npc)
	return {}

func pose_active() -> bool:
	return phase in ["entering", "sleeping"]

static func coordinates(cell: Vector3i) -> Array:
	return [] if cell == BedSites.NONE else [cell.x, cell.y, cell.z]
