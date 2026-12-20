class_name BuildingTool
extends Node
## Hybrid building tool: single-block editing plus structure placement.
##
## Everything goes through VoxelWorld's validated API. This node only decides
## *what* the player targets and renders the block highlight / structure preview.

signal selection_changed(index: int, block_id: int)
signal mode_changed(structure_mode: bool, description: String)
signal feedback(message: String)

const REACH := 6.0
const BED_HARVEST_SECONDS := SurvivalBalance.BED_HARVEST_SECONDS
const BOAT_RECOVER_SECONDS := SurvivalBalance.BOAT_RECOVER_SECONDS
const STATION_REMOVE_SECONDS := SurvivalBalance.STATION_REMOVE_SECONDS
const HIGHLIGHT_COLOR := Color(0.05, 0.05, 0.05, 0.85)
const WIREFRAME_VALID_COLOR := Color(0.35, 1.0, 0.45, 0.9)
const WIREFRAME_INVALID_COLOR := Color(1.0, 0.35, 0.35, 0.9)

const BLOCK_CORNERS := [
	Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1),
	Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(0, 1, 1),
]
const BLOCK_EDGES := [
	[0, 1], [1, 2], [2, 3], [3, 0],
	[4, 5], [5, 6], [6, 7], [7, 4],
	[0, 4], [1, 5], [2, 6], [3, 7],
]

var world: VoxelWorld = null
var player: Node3D = null
var hud: Node = null

var selected_index := 0
var structure_mode := false
var structure_rotation := 0
var template_id := StructureLibrary.SHELTER_ID

var _highlight: MeshInstance3D = null
var _fracture: MeshInstance3D
var _fracture_ink: StandardMaterial3D
var _preview: MeshInstance3D = null
var _preview_valid := false
var _preview_origin := Vector3i.ZERO
var _preview_error := ""
var _material_valid: StandardMaterial3D = null
var _material_invalid: StandardMaterial3D = null
var _wire_valid: StandardMaterial3D = null
var _wire_invalid: StandardMaterial3D = null
var _preview_meshes: Dictionary = {}
var _wireframe_meshes: Dictionary = {}
var _fire_item_preview_meshes: Dictionary = {}
var fragments: CPUParticles3D
var contact_face := Vector3i.UP
var work := HarvestAction.new()
## Sustained player work on a farm plot (tilling or harvesting a crop).
var farm := FarmWork.new()
## Short label for the HUD action indicator, cached while the action runs so the
## interface never rebuilds it per frame.
var _action_label := ""
var _bed_target := BedSites.NONE
var _bed_body: StaticBody3D
var _bed_remaining := 0.0
var _boat_target: Boat = null
var _boat_remaining := 0.0
var _station_target := ProcessingStations.NO_CELL
var _station_remaining := 0.0
var _campfire_target := FireSources.NO_CELL
var _campfire_remaining := 0.0

func setup(p_world: VoxelWorld, p_player: Node3D, p_hud: Node = null) -> void:
	world = p_world
	player = p_player
	hud = p_hud
	_build_visual_helpers()
	selection_changed.emit(selected_index, get_selected_block())
	mode_changed.emit(structure_mode, get_mode_description())

func get_selected_block() -> int:
	return Blocks.PLACEABLE[selected_index]

func select_index(index: int) -> void:
	var size := Blocks.PLACEABLE.size()
	selected_index = posmod(index, size)
	selection_changed.emit(selected_index, get_selected_block())

func toggle_structure_mode() -> void:
	structure_mode = not structure_mode
	mode_changed.emit(structure_mode, get_mode_description())

func rotate_structure() -> void:
	structure_rotation = posmod(structure_rotation + 1, 4)
	mode_changed.emit(structure_mode, get_mode_description())
	feedback.emit("Structure rotation: %d degrees" % (structure_rotation * 90))

func get_mode_description() -> String:
	if player != null and player.survival_mode and not player.terrain_placement_mode:
		var tool: String = player.survival.inventory.equipped
		return "Survival   ·   %s   ·   I  Inventory" % (Items.label(tool) if tool != "" else "Bare hands")
	if structure_mode:
		return "Structure: %s (R rotates)" % StructureLibrary.display_name(template_id)
	return "Creative   ·   Blocks: %s" % Blocks.get_display_name(get_selected_block())

# ---------------------------------------------------------------------------
# Frame update: highlight / preview
# ---------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if not _is_active():
		cancel_harvest()
		_set_visuals_visible(false)
		return
	var selected_item: String = player.survival.inventory.active_item() if player.survival_mode and not player.terrain_placement_mode else ""
	if selected_item in ["campfire", "spent_campfire", "torch", "lit_torch", "used_torch"]:
		_update_fire_item_preview(selected_item)
		return

	var hit := _current_target()
	if hit.is_empty():
		# A station stands in an otherwise empty cell, so it needs its own aim
		# check to receive the block highlight.
		var station := _aimed_station()
		if station != ProcessingStations.NO_CELL:
			_preview.visible = false
			_highlight.visible = true
			_highlight.scale = Vector3.ONE
			_highlight.global_position = Vector3(station)
			_fracture.hide()
			return
		var campfire := _aimed_campfire()
		if campfire != FireSources.NO_CELL:
			_preview.visible = false
			_highlight.visible = true
			_highlight.scale = Vector3.ONE
			_highlight.global_position = Vector3(campfire)
			_fracture.hide()
			return
		_set_visuals_visible(false)
		return
	if hit.has("bed"):
		var bed: Vector3i = hit.bed
		var area := BedSites.bounds(bed, world.beds.entries[bed].facing)
		_set_visuals_visible(false)
		_highlight.global_position = area.position
		_highlight.scale = area.size
		_highlight.show()
		return

	if structure_mode and player.terrain_placement_mode:
		_update_preview(hit)
	else:
		_update_highlight(hit)

func _is_active() -> bool:
	if world == null or player == null or not is_instance_valid(world) or not is_instance_valid(player):
		return false
	if world.sim_speed > 1 or player.get("boat") != null:
		return false
	return player.has_method("is_controlling") and player.is_controlling() and not player.is_sleeping()

func _current_target() -> Dictionary:
	if not _is_active():
		return {}
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return {}
	var origin := camera.global_position
	var direction := -camera.global_transform.basis.z
	return world.raycast_blocks(origin, direction, REACH, player.survival_mode and not player.terrain_placement_mode)

func _update_highlight(hit: Dictionary) -> void:
	if _highlight == null or _preview == null:
		return
	_preview.visible = false
	_highlight.visible = true
	_highlight.scale = Vector3.ONE
	_highlight.global_position = Vector3(hit["position"])
	var normal: Vector3i = hit.normal
	if not work.active or hit.position != work.cell or not Blocks.is_solid(work.block) or normal == Vector3i.ZERO:
		_fracture.hide()
		return
	contact_face = normal
	var elapsed := work.duration - work.remaining
	var first_crack := minf(Viewmodel.IMPACT_TIME, work.duration / 6.0)
	_fracture.visible = elapsed >= first_crack
	if _fracture.visible:
		var progress := (elapsed - first_crack) / (work.duration - first_crack)
		var stage := clampi(floori(progress * 5.0), 0, 4)
		_fracture_ink.uv1_offset.x = stage / 5.0
		_fracture.position = Vector3.ONE * 0.5 + Vector3(normal) * 0.502
		_fracture.basis = Basis.looking_at(-Vector3(normal), Vector3.BACK if normal.y != 0 else Vector3.UP)

func _update_preview(hit: Dictionary) -> void:
	if _highlight == null or _preview == null:
		return
	var origin: Vector3i = hit["position"] + hit["normal"]
	var check := world.can_place_structure(template_id, origin, structure_rotation, _player_avoid_box())
	_preview_valid = bool(check["ok"])
	_preview_origin = origin
	_preview_error = String(check["error"])

	_highlight.visible = false
	_preview.visible = true
	_preview.global_position = Vector3(origin)

	# A solid transparent hull seen from the inside floods the whole screen, so
	# inside the footprint (or right next to it) use a readable wireframe.
	var bounds: AABB = world.structure_bounds(template_id, origin, structure_rotation)
	if _preview_valid and _villager_in_bounds(bounds):
		_preview_valid = false
		_preview_error = "A villager is in the way."
	var camera: Camera3D = player.get_camera()
	var camera_inside := camera != null and bounds.grow(0.35).has_point(camera.global_position)
	if camera_inside:
		_preview.mesh = _get_wireframe_mesh(template_id, structure_rotation)
		_preview.material_override = _wire_valid if _preview_valid else _wire_invalid
	else:
		_preview.mesh = _get_preview_mesh(template_id, structure_rotation)
		_preview.material_override = _material_valid if _preview_valid else _material_invalid

func _update_fire_item_preview(item: String) -> void:
	var hit := _current_target()
	if hit.is_empty() or hit.get("normal") != Vector3i.UP:
		_set_visuals_visible(false)
		return
	var cell: Vector3i = hit.position + Vector3i.UP
	var check := world.fire_sources.can_place(world, cell)
	_preview_valid = bool(check.ok)
	_preview_origin = cell
	_preview_error = String(check.error)
	_preview.mesh = _fire_item_preview_mesh(item)
	_preview.global_position = Vector3(cell)
	_preview.material_override = _material_valid if _preview_valid else _material_invalid
	_preview.visible = true
	_highlight.visible = false
	_fracture.hide()

func _fire_item_preview_mesh(item: String) -> Mesh:
	var key := "torch" if item in ["torch", "lit_torch", "used_torch"] else "campfire"
	if _fire_item_preview_meshes.has(key):
		return _fire_item_preview_meshes[key]
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.20, 0.72, 0.20) if key == "torch" else Vector3(0.82, 0.48, 0.82)
	_fire_item_preview_meshes[key] = mesh
	return mesh

func _set_visuals_visible(visible_state: bool) -> void:
	if _highlight != null:
		_highlight.visible = visible_state and not structure_mode
	if _preview != null:
		_preview.visible = visible_state and structure_mode

# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not _is_active():
		return
	if player.survival_mode and not player.terrain_placement_mode:
		var bag: Inventory = player.survival.inventory
		if event is InputEventKey and event.pressed and not event.echo:
			var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
			if key >= KEY_1 and key < KEY_1 + Inventory.HOTBAR_SIZE:
				bag.select_hotbar(key - KEY_1)
				get_viewport().set_input_as_handled()
				return
		if event is InputEventMouseButton and event.pressed:
			if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				var direction := 1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1
				bag.select_hotbar(posmod(bag.selected_slot + direction, Inventory.HOTBAR_SIZE))
				get_viewport().set_input_as_handled()
				return
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
			_use_active_item()
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed and not player.resting_on_ground:
				_swing()
				player.play_sfx("swing", 0.5, 0.12)
				# Boats follow the bed recovery convention: hold left click on a
				# boat within reach to recover it as a ground item.
				var camera: Camera3D = player.get_camera()
				var aimed := world.aimed_boat(camera.global_position, -camera.global_basis.z, REACH)
				if aimed != null and aimed.occupied_by == null:
					cancel_harvest()
					_boat_target = aimed
					_boat_remaining = BOAT_RECOVER_SECONDS
					_action_label = "Recovering boat"
					get_viewport().set_input_as_handled()
					return
				var aimed_station := _aimed_station()
				if aimed_station != ProcessingStations.NO_CELL:
					cancel_harvest()
					_station_target = aimed_station
					_station_remaining = STATION_REMOVE_SECONDS
					_action_label = "Dismantling furnace"
					get_viewport().set_input_as_handled()
					return
				var aimed_fire := _aimed_campfire()
				if aimed_fire != FireSources.NO_CELL:
					if world.fire_sources.kind_at(aimed_fire) == "campfire" and world.fire_sources.is_burning(aimed_fire):
						cancel_harvest()
						feedback.emit("Extinguish the campfire with a water bucket before picking it up.")
						get_viewport().set_input_as_handled()
						return
					cancel_harvest()
					_campfire_target = aimed_fire
					_campfire_remaining = 1.0
					_action_label = _fire_dismantle_label(aimed_fire)
					get_viewport().set_input_as_handled()
					return
				var hit := _current_target()
				if hit.has("bed"):
					cancel_harvest()
					if hit.distance <= HarvestAction.REACH:
						_bed_target = hit.bed
						_bed_body = world.beds.entries[_bed_target].body
						_bed_remaining = BED_HARVEST_SECONDS
						_action_label = "Removing bed"
					get_viewport().set_input_as_handled()
					return
				var aimed_block: int = hit.get("block_id", Blocks.AIR)
				# A wild melon is both a solid food block and the melon crop block.
				# Only a crop growing over a real farm plot takes the farm-harvest
				# path; natural melons use ordinary voxel harvesting.
				if Blocks.is_crop(aimed_block) and hit.has("position") and world.farm.plots.has(hit.position + Vector3i.DOWN):
					# Farmed crops need the same sustained interaction as other
					# gathering. The atomic FarmActions transaction runs once, on
					# completion, so an interrupted stroke yields nothing.
					cancel_harvest()
					var soil: Vector3i = hit.position + Vector3i.DOWN
					var error := farm.begin(world, bag, player.get_camera().global_position, "harvest", soil, "", bag.selected_slot)
					if error != "":
						feedback.emit(error)
					else:
						_action_label = "Harvesting " + Blocks.get_display_name(hit.block_id).to_lower()
					get_viewport().set_input_as_handled()
					return
				if not hit.is_empty():
					cancel_harvest()
					contact_face = hit.normal
					var error := work.begin(world, player.survival.inventory, player.get_camera().global_position, hit.position)
					if error != "":
						feedback.emit(error)
					else:
						_action_label = _harvest_label(hit.position)
			else:
				cancel_harvest()
			get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("toggle_structure_mode"):
		toggle_structure_mode()
		get_viewport().set_input_as_handled()
		return

	if structure_mode and event.is_action_pressed("rotate_structure"):
		rotate_structure()
		get_viewport().set_input_as_handled()
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode
		if key >= KEY_1 and key < KEY_1 + Blocks.PLACEABLE.size():
			select_index(key - KEY_1)
			get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				select_index(selected_index - 1)
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_WHEEL_DOWN:
				select_index(selected_index + 1)
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_LEFT:
				if structure_mode:
					_place_structure()
				else:
					_break_block()
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_RIGHT:
				if not structure_mode:
					_place_block()
					get_viewport().set_input_as_handled()

func _break_block() -> void:
	_swing()
	var hit := _current_target()
	if hit.is_empty():
		return
	world.remove_block(hit["position"])

func _use_active_item() -> void:
	var bag: Inventory = player.survival.inventory
	var error := ""
	var message := ""
	var item := bag.active_item()
	var eye: Vector3 = player.get_camera().global_position
	var hit := _current_target()
	var block: int = hit.get("block_id", Blocks.AIR)
	if item == "bucket_water":
		var aimed_fire := world.aimed_campfire(eye, -player.get_camera().global_basis.z, REACH)
		if aimed_fire != FireSources.NO_CELL and world.fire_sources.is_burning(aimed_fire):
			error = world.fire_sources.extinguish_with_bucket(aimed_fire, bag, bag.selected_slot)
			if error == "":
				cancel_harvest()
				player.viewmodel.play_bucket_change(bag.active_item())
				feedback.emit("Campfire extinguished.")
			else:
				feedback.emit(error)
			return
	var farmed_crop := Blocks.is_crop(block) and hit.has("position") and world.farm.plots.has(hit.position + Vector3i.DOWN)
	var farming := item == "stone_hoe" or (item == "bucket_water" and (block == Blocks.FARMLAND or farmed_crop))
	var crop := Crops.from_seed(item)
	if crop != "" and (block == Blocks.FARMLAND or farmed_crop or Items.DEFINITIONS[item].category == "seed"):
		farming = true
	if farming:
		if not hit.has("position"):
			feedback.emit("Aim at a plot within reach.")
			return
		var soil: Vector3i = hit.position + Vector3i.DOWN if farmed_crop else hit.position
		var action := "plant" if crop != "" else ("water" if item == "bucket_water" else "till")
		if action == "till":
			# Tilling is a sustained hoe stroke: hold right-click until it finishes.
			cancel_harvest()
			error = farm.begin(world, bag, eye, "till", soil, "", bag.selected_slot)
			if error == "":
				_action_label = "Tilling soil"
				player.viewmodel.play_swing("place")
				player.play_sfx("hoe_till", 0.55)
			else:
				feedback.emit(error)
			return
		error = FarmActions.perform(world, bag, eye, action, soil, crop, bag.selected_slot)
		if error == "":
			cancel_harvest()
			if action == "water":
				player.viewmodel.play_bucket_change(bag.active_item())
			else:
				player.viewmodel.play_swing("place")
			if action == "till":
				player.play_sfx("hoe_till", 0.55)
			elif action == "plant":
				player.play_sfx("seed_plant", 0.55)
		feedback.emit(error if error != "" else {"till": "Soil tilled.", "water": "Soil watered.", "plant": "Crop planted."}[action])
		return
	if FireBalance.REFUEL_SECONDS.has(item):
		var fire_cell := world.aimed_fire_source(player.get_camera().global_position, -player.get_camera().global_basis.z, REACH)
		if fire_cell != FireSources.NO_CELL and world.fire_sources.kind_at(fire_cell) == "campfire":
			feedback.emit("Campfires burn permanently once lit and do not use fuel.")
			return
		if fire_cell == FireSources.NO_CELL or world.fire_sources.kind_at(fire_cell) != "hearth":
			feedback.emit("Aim at a settlement hearth to refuel it.")
			return
		error = world.fire_sources.refuel_with_inventory(fire_cell, bag, bag.selected_slot)
		feedback.emit("Fire refueled." if error == "" else error)
		return
	if item == "bucket_empty":
		var target := WaterActions.NONE
		if hit.has("position"):
			target = hit["position"]
			if hit.get("block_id") != Blocks.SPRING:
				feedback.emit("Aim at a full water source to fill the bucket.")
				return
		error = WaterActions.fill_bucket(world, bag, eye, target, bag.selected_slot)
		if error == "":
			cancel_harvest()
			player.viewmodel.play_bucket_change(bag.active_item())
			feedback.emit("Bucket filled.")
		else:
			feedback.emit(error)
		return
	if item == "bucket_water":
		if not hit.has("position") or hit.has("bed"):
			feedback.emit("Aim at a clear cell to pour the water.")
			return
		var target: Vector3i = hit["position"] + hit["normal"]
		error = WaterActions.place_bucket(world, bag, eye, target, bag.selected_slot)
		if error == "":
			cancel_harvest()
			player.viewmodel.play_bucket_change(bag.active_item())
			feedback.emit("Water poured.")
		else:
			feedback.emit(error)
		return
	if item == "boat":
		_place_boat(bag)
		return
	if item == "furnace":
		_place_furnace(bag)
		return
	if item == "settlement_hearth":
		_place_settlement_hearth(bag)
		return
	if item in ["campfire", "spent_campfire"]:
		_place_campfire(bag)
		return
	if item in ["torch", "lit_torch", "used_torch"]:
		_place_torch(bag)
		return
	var category: String = Items.DEFINITIONS.get(item, {}).get("category", "")
	match category:
		"furniture":
			_place_bed(bag)
			return
		"food":
			error = player.survival.recover("eat", bag.selected_slot)
			message = "Ate %s." % Items.label(item).to_lower()
		"drink":
			error = player.survival.recover("drink", bag.selected_slot)
			message = "Drank from the %s." % Items.label(item).to_lower()
		"container":
			error = HarvestAction.refill(world, bag, player.get_camera().global_position, bag.selected_slot)
			message = "Flask filled."
		_:
			_place_block()
			return
	if error == "":
		cancel_harvest()
		var consumption_key: String = String({"food": "eat", "drink": "drink"}.get(category, ""))
		player.viewmodel.play_consumption(item, bag.selected_slot, consumption_key if consumption_key != "" else "use")
		if consumption_key != "":
			player.play_sfx(consumption_key, 0.8)
	feedback.emit(error if error != "" else message)

func _place_bed(bag: Inventory) -> void:
	var hit := _current_target()
	if hit.get("normal") != Vector3i.UP:
		feedback.emit("Aim at a clear floor to place the bed.")
		return
	var cell: Vector3i = hit.position + Vector3i.UP
	var forward: Vector3 = -player.global_basis.z
	var facing := posmod(roundi(atan2(forward.x, forward.z) / (PI * 0.5)), 4)
	var area := BedSites.bounds(cell, facing)
	area.size.y = 2.0
	if not world.beds.can_place(world, cell, facing) or area.intersects(_player_avoid_box()) or _villager_in_bounds(area):
		feedback.emit("A bed needs two clear, supported cells and room above.")
		return
	var error := bag.exchange_with_edit({"bed": 1}, {}, world.place_bed.bind(cell, facing), bag.selected_slot)
	if error != "":
		feedback.emit(error)
		return
	cancel_harvest()
	player.viewmodel.play_swing("place")

## Places a Stone Furnace on the aimed floor. The item is consumed only after
## the station registry accepts the cell, so a refused placement loses nothing.
func _place_furnace(bag: Inventory) -> void:
	var hit := _current_target()
	if hit.is_empty() or hit.get("normal") != Vector3i.UP:
		feedback.emit("Aim at clear, solid ground to place the furnace.")
		return
	var cell: Vector3i = hit.position + Vector3i.UP
	var forward: Vector3 = -player.global_basis.z
	var facing := posmod(roundi(atan2(forward.x, forward.z) / (PI * 0.5)), 4)
	var check := world.stations.can_place(world, cell, facing)
	if not bool(check.ok):
		feedback.emit(String(check.error))
		return
	if world.block_intersects_aabb(cell, _player_avoid_box()) or _villager_in_bounds(AABB(Vector3(cell), Vector3.ONE)):
		feedback.emit("Something is in the way.")
		return
	var error := bag.exchange_with_edit({"furnace": 1}, {}, world.place_furnace.bind(cell, facing), bag.selected_slot)
	if error != "":
		feedback.emit(error)
		return
	cancel_harvest()
	player.viewmodel.play_swing("place")
	player.play_sfx("block_place", 0.65)
	feedback.emit("Stone furnace placed.")

## Places a Settlement Hearth on the aimed floor. The item is consumed only
## after the world registry accepts the cell.
func _place_settlement_hearth(bag: Inventory) -> void:
	var hit := _current_target()
	if hit.is_empty() or hit.get("normal") != Vector3i.UP:
		feedback.emit("Aim at clear, solid ground to place the settlement hearth.")
		return
	var cell: Vector3i = hit.position + Vector3i.UP
	var forward: Vector3 = -player.global_basis.z
	var facing := posmod(roundi(atan2(forward.x, forward.z) / (PI * 0.5)), 4)
	var check := world.fire_sources.can_place(world, cell)
	if not bool(check.ok):
		feedback.emit(String(check.error))
		return
	if world.block_intersects_aabb(cell, _player_avoid_box()) or _villager_in_bounds(AABB(Vector3(cell), Vector3.ONE)):
		feedback.emit("Something is in the way.")
		return
	var error := bag.exchange_with_edit({"settlement_hearth": 1}, {}, world.place_settlement_hearth.bind(cell, facing), bag.selected_slot)
	if error != "":
		feedback.emit(error)
		return
	cancel_harvest()
	player.viewmodel.play_swing("place")
	player.play_sfx("block_place", 0.65)
	feedback.emit("Settlement hearth placed.")

func _place_campfire(bag: Inventory) -> void:
	var hit := _current_target()
	if hit.is_empty() or hit.get("normal") != Vector3i.UP:
		feedback.emit("Aim at clear, solid ground to place the campfire.")
		return
	var cell: Vector3i = hit.position + Vector3i.UP
	var check := world.fire_sources.can_place(world, cell)
	if not check.ok:
		feedback.emit(String(check.error))
		return
	if world.block_intersects_aabb(cell, _player_avoid_box()) or _villager_in_bounds(AABB(Vector3(cell), Vector3.ONE)):
		feedback.emit("Something is in the way.")
		return
	var forward: Vector3 = -player.global_basis.z
	var facing := posmod(roundi(atan2(forward.x, forward.z) / (PI * 0.5)), 4)
	var error := bag.exchange_with_edit({bag.active_item(): 1}, {}, world.place_campfire.bind(cell, facing, 0.0), bag.selected_slot)
	if error != "":
		feedback.emit(error)
		return
	cancel_harvest()
	player.viewmodel.play_swing("place")
	player.play_sfx("block_place", 0.65)
	feedback.emit("Campfire placed. It needs lighting before it can burn.")

func _place_torch(bag: Inventory) -> void:
	var hit := _current_target()
	if hit.is_empty() or hit.get("normal") != Vector3i.UP:
		feedback.emit("Aim at clear, solid ground to place the torch.")
		return
	var cell: Vector3i = hit.position + Vector3i.UP
	var check := world.fire_sources.can_place(world, cell)
	if not check.ok:
		feedback.emit(String(check.error))
		return
	var area := AABB(Vector3(cell), Vector3(0.35, 0.8, 0.35))
	area.position += Vector3(0.325, 0.0, 0.325)
	if world.block_intersects_aabb(cell, _player_avoid_box()) or _villager_in_bounds(area):
		feedback.emit("Something is in the way.")
		return
	var item := bag.active_item()
	var stack := bag.slot_at(bag.selected_slot)
	var lit := item == "lit_torch"
	var remaining := FireBalance.TORCH_BURN_SECONDS if item == "torch" else float(stack.get("burn_remaining", 0.0))
	var forward: Vector3 = -player.global_basis.z
	var facing := posmod(roundi(atan2(forward.x, forward.z) / (PI * 0.5)), 4)
	var edit := world.place_torch.bind(cell, facing, lit, remaining)
	var error := bag.consume_torch_with_edit(bag.selected_slot, edit)
	if error != "":
		feedback.emit(error)
		return
	cancel_harvest()
	player.viewmodel.play_swing("place")
	player.play_sfx("block_place", 0.65)
	feedback.emit("Torch placed %s." % ("lit" if lit else "unlit"))

## Cell of the placed station under the crosshair, or NO_CELL.
func _aimed_station() -> Vector3i:
	if world == null or player == null or not is_instance_valid(player):
		return ProcessingStations.NO_CELL
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return ProcessingStations.NO_CELL
	return world.aimed_station(camera.global_position, -camera.global_basis.z, REACH)

func _aimed_campfire() -> Vector3i:
	if world == null or player == null or not is_instance_valid(player):
		return FireSources.NO_CELL
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return FireSources.NO_CELL
	return world.aimed_fire_source(camera.global_position, -camera.global_basis.z, REACH)

## Places a boat on the aimed water surface. The item is only consumed when the
## world accepts the placement, so a failed validation cannot lose it.
func _place_boat(bag: Inventory) -> void:
	var hit := _current_target()
	if hit.is_empty() or hit.get("normal") != Vector3i.UP or not Blocks.is_water(int(hit.get("block_id", Blocks.AIR))):
		feedback.emit("Aim at open water to place the boat.")
		return
	var cell: Vector3i = hit["position"] + Vector3i.UP
	var check := Boat.can_place_at(world, cell)
	if not check["ok"]:
		feedback.emit(String(check["error"]))
		return
	var forward: Vector3 = -player.global_basis.z
	var heading := atan2(-forward.x, -forward.z)
	var error := bag.exchange_with_edit({"boat": 1}, {}, world.place_boat.bind(cell, heading), bag.selected_slot)
	if error != "":
		feedback.emit(error)
		return
	cancel_harvest()
	player.viewmodel.play_swing("place")
	feedback.emit("Boat placed.")

func _place_block() -> void:
	var hit := _current_target()
	if not hit.has("position"):
		return
	var target: Vector3i = hit["position"] + hit["normal"]
	if world.drops.has(target) or not world.is_inside(target) or world.get_block(target) != Blocks.AIR:
		return
	if world.block_intersects_aabb(target, _player_avoid_box()):
		feedback.emit("You cannot place a block inside yourself.")
		return
	if _villager_in_bounds(AABB(Vector3(target), Vector3.ONE)):
		feedback.emit("A villager is in the way.")
		return
	if player.survival_mode and not player.terrain_placement_mode:
		var bag: Inventory = player.survival.inventory
		var item := bag.active_item()
		var block := Items.placeable_block(item)
		if block == Blocks.AIR:
			feedback.emit("Select a placeable block in the hotbar.")
			return
		var error := bag.exchange_with_edit(
			{item: 1}, {}, world.set_block.bind(target, block, true, true), bag.selected_slot
		)
		if error != "":
			feedback.emit(error)
			return
	elif not world.set_block(target, get_selected_block(), true):
		return
	cancel_harvest()
	player.viewmodel.play_swing("place")
	player.play_sfx("block_place", 0.65)

## Triggers the first-person arm animation (visual only) when the player has one.
func _swing() -> void:
	if player != null and is_instance_valid(player) and player.has_method("play_viewmodel_swing"):
		player.play_viewmodel_swing()

func hide_target() -> void:
	_set_visuals_visible(false)

## Farming cell currently aimed at, or BedSites.NONE when nothing farmable is.
func _aimed_soil() -> Vector3i:
	var hit := _current_target()
	if hit.is_empty() or not hit.has("position"):
		return BedSites.NONE
	var block: int = hit.get("block_id", Blocks.AIR)
	if Blocks.is_crop(block):
		if hit.has("position") and world.farm.plots.has(hit.position + Vector3i.DOWN):
			return hit.position + Vector3i.DOWN
		return BedSites.NONE
	if block in [Blocks.GRASS, Blocks.DIRT, Blocks.FARMLAND]:
		return hit.position
	return BedSites.NONE

func _harvest_label(cell: Vector3i) -> String:
	var block := world.get_block(cell)
	var name := Blocks.get_display_name(block).to_lower()
	if Items.yields_logs(block):
		return "Chopping " + name
	if block in [Blocks.STONE, Blocks.COBBLESTONE]:
		return "Mining " + name
	return "Gathering " + name

# ---------------------------------------------------------------------------
# Progress for the HUD action indicator (read-only)
# ---------------------------------------------------------------------------

func action_active() -> bool:
	return work.active or farm.active or _bed_target != BedSites.NONE or _boat_target != null or _station_target != ProcessingStations.NO_CELL or _campfire_target != FireSources.NO_CELL

func action_progress() -> float:
	if _station_target != ProcessingStations.NO_CELL:
		return clampf(1.0 - _station_remaining / STATION_REMOVE_SECONDS, 0.0, 1.0)
	if _campfire_target != FireSources.NO_CELL:
		return clampf(1.0 - _campfire_remaining, 0.0, 1.0)
	if _bed_target != BedSites.NONE:
		return clampf(1.0 - _bed_remaining / BED_HARVEST_SECONDS, 0.0, 1.0)
	if _boat_target != null:
		return clampf(1.0 - _boat_remaining / BOAT_RECOVER_SECONDS, 0.0, 1.0)
	if work.active:
		return work.progress()
	if farm.active:
		return farm.progress()
	return 0.0

func action_label() -> String:
	if _action_label != "":
		return _action_label
	if _bed_target != BedSites.NONE:
		return "Removing bed"
	if _boat_target != null:
		return "Recovering boat"
	if _station_target != ProcessingStations.NO_CELL:
		return "Dismantling furnace"
	if _campfire_target != FireSources.NO_CELL:
		return _fire_dismantle_label(_campfire_target)
	return ""

func _fire_dismantle_label(cell: Vector3i) -> String:
	if world == null:
		return "Dismantling fire source"
	match world.fire_sources.kind_at(cell):
		"hearth":
			return "Dismantling settlement hearth"
		"torch":
			return "Dismantling placed torch"
	return "Dismantling campfire"

func cancel_harvest() -> void:
	_bed_target = BedSites.NONE
	_bed_body = null
	_boat_target = null
	_station_target = ProcessingStations.NO_CELL
	_campfire_target = FireSources.NO_CELL
	work.active = false
	farm.active = false
	_action_label = ""
	if is_instance_valid(_fracture):
		_fracture.visible = false

var pickup_delay := 0.0

func _physics_process(delta: float) -> void:
	if _boat_target != null:
		var camera: Camera3D = player.get_camera()
		var still_aimed: Boat = world.aimed_boat(camera.global_position, -camera.global_basis.z, REACH) if _is_active() else null
		if still_aimed != _boat_target or _boat_target.occupied_by != null:
			_boat_target = null
			return
		_boat_remaining -= delta
		if _boat_remaining <= 0.0:
			var recovered := world.remove_boat(_boat_target)
			_boat_target = null
			feedback.emit("Recovered boat." if recovered else "The boat could not be recovered.")
		return
	if _is_active() and player.survival_mode and not player.terrain_placement_mode:
		pickup_delay -= delta
		if pickup_delay <= 0:
			pickup_delay = 0.15
			if world.collect_near(player.global_position, player.survival.inventory) > 0:
				player.play_sfx("pickup", 0.85)
	if _station_target != ProcessingStations.NO_CELL:
		var camera: Camera3D = player.get_camera()
		if not _is_active() or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or not world.stations.has_station(_station_target) or world.aimed_station(camera.global_position, -camera.global_basis.z, REACH) != _station_target:
			cancel_harvest()
			return
		_station_remaining -= delta
		if _station_remaining <= 0.0:
			var result := world.remove_furnace(_station_target)
			cancel_harvest()
			feedback.emit("Recovered furnace." if bool(result.ok) else String(result.error))
		return
	if _campfire_target != FireSources.NO_CELL:
		var camera: Camera3D = player.get_camera()
		if not _is_active() or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or not world.fire_sources.entries.has(_campfire_target) or world.aimed_fire_source(camera.global_position, -camera.global_basis.z, REACH) != _campfire_target:
			cancel_harvest()
			return
		_campfire_remaining -= delta
		if _campfire_remaining <= 0.0:
			var kind := world.fire_sources.kind_at(_campfire_target)
			var removed := false
			if kind == "hearth":
				removed = world.remove_settlement_hearth(_campfire_target)
			elif kind == "campfire":
				removed = world.remove_campfire(_campfire_target)
			else:
				removed = world.fire_sources.remove(world, _campfire_target)
			cancel_harvest()
			var recovery_message := "Recovered settlement hearth and fuel." if kind == "hearth" else ("Recovered placed torch." if kind == "torch" else "Recovered spent campfire.")
			feedback.emit(recovery_message if removed else "Collect ground items before dismantling more.")
		return
	if _bed_target != BedSites.NONE:
		var camera: Camera3D = player.get_camera()
		if not _is_active() or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or world.beds.entries.get(_bed_target, {}).get("body") != _bed_body or world.aimed_bed(camera.global_position, -camera.global_basis.z, HarvestAction.REACH) != _bed_target:
			cancel_harvest()
			return
		_bed_remaining -= delta
		if _bed_remaining <= 0.0:
			var removed := world.remove_bed(_bed_target)
			cancel_harvest()
			feedback.emit("Dropped Bed." if removed else "Collect ground items before harvesting more.")
		return
	if farm.active:
		var button := MOUSE_BUTTON_RIGHT if farm.action == "till" else MOUSE_BUTTON_LEFT
		if not _is_active() or not Input.is_mouse_button_pressed(button) or _aimed_soil() != farm.soil:
			cancel_harvest()
			return
		var finished_action := farm.action
		var farmed := farm.advance(world, player.survival.inventory, player.get_camera().global_position, delta)
		if farmed.status == "running":
			return
		farm.active = false
		if farmed.status == "completed":
			player.viewmodel.play_swing("place")
			player.play_sfx("pickup" if finished_action == "harvest" else "hoe_till", 0.6)
			feedback.emit("Harvested crop." if finished_action == "harvest" else "Soil tilled.")
		else:
			feedback.emit(String(farmed.reason))
		return
	if not work.active:
		return
	if not _is_active() or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or _current_target().get("position") != work.cell:
		cancel_harvest()
		return
	var before := work.duration - work.remaining
	var result := work.advance(world, player.survival.inventory, player.get_camera().global_position, delta, true)
	if result.status == "running":
		var after := work.duration - work.remaining
		if floori(before / Viewmodel.HARVEST_PERIOD + 0.5) != floori(after / Viewmodel.HARVEST_PERIOD + 0.5):
			_burst(3)
	elif result.status == "completed":
		_burst(8)
		feedback.emit("Dropped %s." % Items.label(result.item) if result.item != "" else "Cleared block.")
	elif result.status == "failed":
		feedback.emit(result.reason)

func _burst(count: int) -> void:
	if is_instance_valid(player):
		player.play_sfx("impact", 0.5 if count < 5 else 0.7, 0.14)
	if not is_instance_valid(fragments):
		fragments = CPUParticles3D.new()
		fragments.emitting = false
		fragments.one_shot = true
		fragments.explosiveness = 1.0
		fragments.lifetime = 0.24
		fragments.spread = 65.0
		fragments.initial_velocity_min = 1.2
		fragments.initial_velocity_max = 2.4
		fragments.gravity = Vector3.DOWN * 7.0
		var cube := BoxMesh.new()
		cube.size = Vector3.ONE * 0.055
		var material := StandardMaterial3D.new()
		material.vertex_color_use_as_albedo = true
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		cube.material = material
		fragments.mesh = cube
		fragments.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		world.add_child(fragments)
	fragments.global_position = Vector3(work.cell) + Vector3.ONE * 0.5 + Vector3(contact_face) * 0.53
	fragments.direction = Vector3(contact_face)
	fragments.amount = count
	fragments.color = Blocks.get_color(work.block)
	fragments.restart()

func _place_structure() -> void:
	var hit := _current_target()
	if hit.is_empty():
		return
	var origin: Vector3i = hit["position"] + hit["normal"]
	if _villager_in_bounds(world.structure_bounds(template_id, origin, structure_rotation)):
		feedback.emit("A villager is in the way.")
		return
	var result := world.place_structure(template_id, origin, structure_rotation, _player_avoid_box())
	if result["ok"]:
		_swing()
		feedback.emit("%s placed." % StructureLibrary.display_name(template_id))
	else:
		feedback.emit(String(_preview_error if _preview_error != "" else result["error"]))

func _villager_in_bounds(bounds: AABB) -> bool:
	var manager := world.get_node_or_null("NpcManager") as NpcManager
	if manager == null:
		return false
	for villager: Villager in manager.npcs:
		if is_instance_valid(villager) and not villager.is_queued_for_deletion():
			var size := Villager.BODY_SIZE
			var box := AABB(villager.global_position - Vector3(size.x, 0, size.z) * 0.5, size)
			if bounds.intersects(box):
				return true
	return false

# ---------------------------------------------------------------------------
# Visual helpers
# ---------------------------------------------------------------------------

func _build_visual_helpers() -> void:
	if world == null:
		return

	_material_valid = _make_preview_material(Color(0.35, 1.0, 0.45, 0.28))
	_material_invalid = _make_preview_material(Color(1.0, 0.35, 0.35, 0.28))
	_wire_valid = _make_preview_material(WIREFRAME_VALID_COLOR)
	_wire_invalid = _make_preview_material(WIREFRAME_INVALID_COLOR)

	_highlight = MeshInstance3D.new()
	_highlight.name = "BlockHighlight"
	_fracture = MeshInstance3D.new()
	_fracture.name = "Fracture"
	_fracture.mesh = QuadMesh.new()
	_fracture_ink = StandardMaterial3D.new()
	_fracture_ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_fracture_ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	_fracture_ink.albedo_texture = preload("res://assets/blocks/fractures.png")
	_fracture_ink.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_fracture_ink.uv1_scale = Vector3(0.2, 1, 1)
	_fracture.material_override = _fracture_ink
	_fracture.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fracture.visible = false
	_highlight.add_child(_fracture)
	_highlight.mesh = _build_outline_mesh()
	_highlight.material_override = _make_outline_material()
	_highlight.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_highlight.visible = false
	world.add_child(_highlight)

	_preview = MeshInstance3D.new()
	_preview.name = "StructurePreview"
	_preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_preview.visible = false
	world.add_child(_preview)

func _make_outline_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = HIGHLIGHT_COLOR
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material

func _make_preview_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.disable_receive_shadows = true
	return material

func _build_outline_mesh() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_LINES)
	var e := 0.003
	var corners := [
		Vector3(-e, -e, -e), Vector3(1.0 + e, -e, -e),
		Vector3(1.0 + e, -e, 1.0 + e), Vector3(-e, -e, 1.0 + e),
		Vector3(-e, 1.0 + e, -e), Vector3(1.0 + e, 1.0 + e, -e),
		Vector3(1.0 + e, 1.0 + e, 1.0 + e), Vector3(-e, 1.0 + e, 1.0 + e),
	]
	var edges := [
		[0, 1], [1, 2], [2, 3], [3, 0],
		[4, 5], [5, 6], [6, 7], [7, 4],
		[0, 4], [1, 5], [2, 6], [3, 7],
	]
	for edge: Array in edges:
		surface.add_vertex(corners[edge[0]])
		surface.add_vertex(corners[edge[1]])
	return surface.commit()

## The player's real collision box (falls back to an empty box).
func _player_avoid_box() -> AABB:
	if player == null or not is_instance_valid(player):
		return AABB()
	if player.has_method("get_body_aabb"):
		return player.get_body_aabb()
	return AABB()

## Edge-only mesh of a structure, used when the camera is inside the preview.
func _get_wireframe_mesh(structure_id: String, rotation: int) -> ArrayMesh:
	var key := "%s_%d" % [structure_id, rotation]
	if _wireframe_meshes.has(key):
		return _wireframe_meshes[key]
	var mesh := _build_wireframe_mesh(StructureLibrary.get_blocks(structure_id, rotation))
	_wireframe_meshes[key] = mesh
	return mesh

func _build_wireframe_mesh(blocks: Array) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_LINES)
	var seen := {}
	for entry: Dictionary in blocks:
		var base := Vector3(entry["offset"])
		for edge: Array in BLOCK_EDGES:
			var a: Vector3 = base + BLOCK_CORNERS[edge[0]]
			var b: Vector3 = base + BLOCK_CORNERS[edge[1]]
			var key := _edge_key(a, b)
			if seen.has(key):
				continue
			seen[key] = true
			surface.add_vertex(a)
			surface.add_vertex(b)
	return surface.commit()

func _edge_key(a: Vector3, b: Vector3) -> String:
	var first := Vector3i(a)
	var second := Vector3i(b)
	var low := first
	var high := second
	var swap := second.x < first.x
	if second.x == first.x:
		if second.y < first.y:
			swap = true
		elif second.y == first.y and second.z < first.z:
			swap = true
	if swap:
		low = second
		high = first
	return "%d,%d,%d|%d,%d,%d" % [low.x, low.y, low.z, high.x, high.y, high.z]

func _get_preview_mesh(structure_id: String, rotation: int) -> ArrayMesh:
	var key := "%s_%d" % [structure_id, rotation]
	if _preview_meshes.has(key):
		return _preview_meshes[key]
	var mesh := ChunkMesher.build_structure_mesh(StructureLibrary.get_blocks(structure_id, rotation))
	_preview_meshes[key] = mesh
	return mesh
