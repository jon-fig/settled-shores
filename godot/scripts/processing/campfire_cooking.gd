class_name CampfireCooking
extends RefCounted
## Cooking state for persistent campfires.
##
## Campfire visuals and ignition state remain owned by [FireSources]. This registry only
## stores the generic [ProcessingStation] state for a campfire cell and links it
## to the same [FireState] the fire already simulates. It has no fuel reserve,
## no visual node and no independent timer.
##
## A station is created lazily when a player or NPC first opens the cooking
## interface or asks a campfire to cook. An empty campfire never pays registry
## cost beyond its existing FireState.

const LIMIT := 64

var entries := {} # cell -> ProcessingStation
var revision := 0

func count() -> int:
	return entries.size()

func station_at(cell: Vector3i) -> ProcessingStation:
	return entries.get(cell, null)

## Creates or returns the cooking state for a placed campfire and binds it to
## that campfire's current persistent fire state.
func ensure(world: VoxelWorld, cell: Vector3i) -> ProcessingStation:
	if world == null or world.fire_sources.kind_at(cell) != "campfire":
		return null
	var state: FireState = world.fire_sources.get_state(cell)
	if state == null:
		return null
	if entries.size() >= LIMIT and not entries.has(cell):
		return null
	var station: ProcessingStation = entries.get(cell, null)
	if station == null:
		station = ProcessingStation.new()
		station.setup("campfire_cook_%d_%d_%d" % [cell.x, cell.y, cell.z], ProcessingRecipes.STATION_CAMPFIRE, cell, 0)
		entries[cell] = station
		revision += 1
	station.set_heat_source(state)
	return station

## Stored ingredients/products for a campfire, or an empty array.
func recover_stacks(cell: Vector3i) -> Array[Dictionary]:
	var station: ProcessingStation = entries.get(cell, null)
	if station == null:
		return []
	return station.recover_stacks()

func remove(cell: Vector3i) -> Array[Dictionary]:
	var station: ProcessingStation = entries.get(cell, null)
	if station == null:
		return []
	var recovered := station.recover_stacks()
	entries.erase(cell)
	revision += 1
	return recovered

func clear() -> void:
	entries.clear()
	revision += 1

## Cooking is stepped before [method FireSources.advance] so the station can use
## the portion of this frame that the persistent fire can still cover. It never
## consumes the fire itself; the fire simulation keeps burning independently.
func advance(seconds: float, fire_sources: FireSources) -> void:
	if seconds <= 0.0 or entries.is_empty():
		return
	for cell: Vector3i in entries:
		var station: ProcessingStation = entries[cell]
		station.set_heat_source(fire_sources.get_state(cell))
		station.advance(seconds)

func save_data() -> Array:
	var cells: Array = entries.keys()
	cells.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		if a.y != b.y:
			return a.y < b.y
		return a.z < b.z)
	var result: Array = []
	for cell: Vector3i in cells:
		result.append(entries[cell].save_data())
	return result

## Validates every row against the same campfire list before the session is
## replaced. Cooking state may only exist for a saved campfire of kind
## "campfire", and each campfire may appear once.
static func validate_saved(payload: Dictionary, _chunks: Dictionary = {}) -> String:
	var rows: Variant = payload.get("campfire_cooking", [])
	if not rows is Array or (rows as Array).size() > LIMIT:
		return "Invalid campfire cooking state."
	var fires := {}
	var fire_rows: Variant = payload.get("campfires", [])
	if fire_rows is Array:
		for entry: Variant in fire_rows:
			if not entry is Dictionary or String(entry.get("kind", "campfire")) != "campfire":
				continue
			var coords: Variant = entry.get("cell")
			if coords is Array and coords.size() == 3:
				fires[Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))] = true
	var seen := {}
	var ids := {}
	for row: Variant in rows:
		var error := ProcessingStation.validate_saved(row)
		if error != "":
			return error
		if String(row.type) != ProcessingRecipes.STATION_CAMPFIRE:
			return "Campfire cooking state has the wrong station type."
		var coords: Array = row.cell
		var cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
		if not fires.has(cell):
			return "Campfire cooking state has no saved campfire."
		if seen.has(cell):
			return "Duplicate campfire cooking state."
		seen[cell] = true
		if ids.has(String(row.id)):
			return "Duplicate campfire cooking identity."
		ids[String(row.id)] = true
	return ""

## Restores validated rows. Call after [method FireSources.restore] so every
## station can bind to its restored FireState.
func restore(fire_sources: FireSources, rows: Variant) -> String:
	clear()
	if not rows is Array:
		return "Invalid campfire cooking state."
	for raw: Variant in rows:
		var station := ProcessingStation.new()
		var error := station.restore(raw)
		if error != "":
			clear()
			return error
		if station.station_type != ProcessingRecipes.STATION_CAMPFIRE:
			clear()
			return "Campfire cooking state has the wrong station type."
		var state := fire_sources.get_state(station.cell)
		if state == null or fire_sources.kind_at(station.cell) != "campfire":
			clear()
			return "Campfire cooking state has no campfire."
		if entries.has(station.cell):
			clear()
			return "Duplicate campfire cooking state."
		station.set_heat_source(state)
		entries[station.cell] = station
	revision += 1
	return ""
