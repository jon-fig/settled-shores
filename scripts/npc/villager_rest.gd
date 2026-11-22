class_name VillagerRest
extends RefCounted
## Executes one rest intention. Search probes are spread across physics ticks.

const SEARCH_RADIUS := 24.0
const MAX_PROBES := 16
const PATH_NODES := 256
const POSE_SECONDS := 0.32

var preferred := BedSites.NONE
var reserved := BedSites.NONE
var phase := ""
var rejection := ""
var known: Array[Vector3i] = []
var search_origin := BedSites.NONE
var candidate_count := 0
var last_probe_count := 0
var _registry_revision := -1
var _sleep_elapsed := 0.0
var _stand := BedSites.NONE
var _stands: Array[Vector3i] = []
var _site_index := 0
var _probes := 0
var _wait := 0.0

func reset(npc: Villager) -> void:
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
	_sleep_elapsed = 0.0
	_stands.clear()
	_site_index = 0
	_probes = 0
	_wait = 0.0

func _discover(npc: Villager) -> void:
	var from := npc.get_cell()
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
				if npc.world.is_walkable(_stand) and npc.move_to_cell(_stand, PATH_NODES) and sites.reserve(bed, npc):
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
				return _return_to_search(npc, "Bed route was blocked.")
			if npc.is_on_floor():
				phase = "entering"
				_wait = POSE_SECONDS
		"entering", "sleeping", "waking":
			if not npc.is_on_floor() or not npc.world.is_walkable(_stand):
				return _return_to_search(npc, "Bed approach lost its footing.")
			if phase == "sleeping":
				npc.survival.sleep_for(delta)
				_sleep_elapsed += delta
				if _sleep_elapsed < SurvivalState.BED_MIN_SLEEP_SECONDS or npc.survival.needs.energy < 99.99:
					return {}
				preferred = reserved
				phase = "waking"
				_wait = POSE_SECONDS
				return {}
			_wait -= delta
			if _wait <= 0.0:
				if phase == "waking":
					return {"mode": "bed", "bed": coordinates(reserved), "error": "", "probes": _probes}
				phase = "sleeping"
				_sleep_elapsed = 0.0
		"grounded":
			if npc.world.beds.revision != _registry_revision or npc.get_cell() != search_origin:
				_discover(npc)
				return {}
			if not npc.is_on_floor():
				_wait = 0.0
				return {}
			_wait += delta
			if _wait >= SurvivalState.REST_SECONDS:
				return {"mode": "ground", "bed_rejection": rejection, "error": npc.survival.recover("rest"), "probes": _probes}
	return {}

func _return_to_search(npc: Villager, reason: String) -> Dictionary:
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
