class_name FurnacePanel
extends CenterContainer
## Shared cooking interface for furnaces and campfires.
##
## The panel never owns item state. Every transfer goes through
## [ProcessingStation]'s validated deposit/withdraw paths, and progress is read
## from the live station each refresh. Closing the window only clears the
## selection: the station keeps processing in the world simulation.
##
## Both station kinds use this one panel. A campfire simply has no fuel slot:
## its heat comes from the persistent [FireState] that already burns in the
## world, and refuelling stays on the existing campfire interaction.

signal closed

const PLAYER_COLUMNS := 8
const INPUT_COLUMNS := 4
const INTERACT_RANGE := 3.4

var player: Player = null
var world: VoxelWorld = null
var station: ProcessingStation = null
var is_open := false

var _bag: Inventory
var _title: Label
var _status_label: Label
var _progress: ProgressBar
var _progress_label: Label
var _fuel_label: Label
var _recipe_label: Label
var _recipe_select: OptionButton
var _feedback: Label
var _quantity: SpinBox
var _destination_select: OptionButton
var _insert_button: Button
var _take_button: Button
var _slot_caption: Label
var _slot_holder: VBoxContainer
var _station_slots := {}
var _player_slots: Array[HotbarSlot] = []
var _recipe_ids: Array[String] = []
var _selection_side := ""
var _selection_slot := ""
var _selection_index := 0
var _selection_player := -1
var _refresh_timer := 0.0

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = HudTheme.make_theme()
	_build()
	hide()

# ---------------------------------------------------------------------------
# Open / close
# ---------------------------------------------------------------------------

func open(actor: Player, terrain: VoxelWorld, target: ProcessingStation) -> String:
	if actor == null or terrain == null or target == null:
		return "There is no cooking station here."
	if _live_station(terrain, target) != target:
		return "That cooking station is no longer there."
	player = actor
	world = terrain
	station = target
	_bag = actor.survival.inventory
	is_open = true
	_title.text = "Campfire Cooking" if station.uses_shared_heat() else "Stone Furnace"
	_slot_caption.text = "CAMPFIRE" if station.uses_shared_heat() else "FURNACE"
	_configure_destinations()
	_selection_side = ""
	_selection_slot = ""
	_selection_index = 0
	_selection_player = -1
	_quantity.set_value_no_signal(1)
	_rebuild_recipe_select()
	_rebuild_station_slots()
	_set_feedback(
		"Choose a recipe and add ingredients. Light the campfire to cook." if station.uses_shared_heat()
		else "Choose a recipe and add ingredients and fuel.",
		"info")
	_connect_inventories(true)
	show()
	_refresh()
	return ""

func close() -> void:
	if not is_open:
		return
	is_open = false
	_connect_inventories(false)
	player = null
	world = null
	station = null
	_bag = null
	_selection_side = ""
	_selection_slot = ""
	_selection_index = 0
	_selection_player = -1
	hide()
	closed.emit()

func _live_station(terrain: VoxelWorld, target: ProcessingStation) -> ProcessingStation:
	if terrain == null or target == null:
		return null
	if target.uses_shared_heat():
		return terrain.campfire_cooking.station_at(target.cell)
	return terrain.stations.get_station(target.cell)

func _connect_inventories(connect: bool) -> void:
	if station == null:
		return
	for name: String in station.slot_names():
		var inventory: Inventory = station.slot(name)
		if connect and not inventory.changed.is_connected(_refresh):
			inventory.changed.connect(_refresh)
		elif not connect and inventory.changed.is_connected(_refresh):
			inventory.changed.disconnect(_refresh)
	if _bag != null:
		if connect and not _bag.changed.is_connected(_refresh):
			_bag.changed.connect(_refresh)
		elif not connect and _bag.changed.is_connected(_refresh):
			_bag.changed.disconnect(_refresh)

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func _build() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", HudTheme.panel_style(
		Color(0.045, 0.060, 0.062, 0.985), HudTheme.BORDER, 1, 8, 16
	))
	add_child(panel)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 10)
	panel.add_child(layout)

	var header := HBoxContainer.new()
	layout.add_child(header)
	_title = _label(header, "Stone Furnace", 24, HudTheme.ACCENT)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(header, "Close (Esc)", close)

	var recipes := HBoxContainer.new()
	recipes.add_theme_constant_override("separation", 8)
	layout.add_child(recipes)
	_label(recipes, "Recipe", 12, HudTheme.MUTED)
	_recipe_select = OptionButton.new()
	_recipe_select.custom_minimum_size = Vector2(210, 0)
	_recipe_select.item_selected.connect(_on_recipe_selected)
	recipes.add_child(_recipe_select)
	_recipe_label = _label(layout, "", 12, HudTheme.MUTED)
	_recipe_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recipe_label.custom_minimum_size.y = 28
	_recipe_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 18)
	layout.add_child(columns)

	var station_column := VBoxContainer.new()
	station_column.add_theme_constant_override("separation", 6)
	columns.add_child(station_column)
	_slot_caption = _label(station_column, "FURNACE", 12, HudTheme.ACCENT)
	_slot_holder = VBoxContainer.new()
	_slot_holder.add_theme_constant_override("separation", 6)
	station_column.add_child(_slot_holder)
	_station_slots = {}

	var player_column := VBoxContainer.new()
	player_column.add_theme_constant_override("separation", 6)
	columns.add_child(player_column)
	_label(player_column, "YOUR BAG", 12, HudTheme.ACCENT)
	var grid := GridContainer.new()
	grid.columns = PLAYER_COLUMNS
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	player_column.add_child(grid)
	for index in range(Inventory.PLAYER_CAPACITY):
		var slot := HotbarSlot.new()
		slot.interactive = true
		slot.setup(index)
		grid.add_child(slot)
		slot.activated.connect(_on_player_slot_activated)
		_bind_drag_slot(slot, "player", "", index)
		_player_slots.append(slot)

	var status := PanelContainer.new()
	status.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_SOFT, HudTheme.BORDER_SOFT, 1, 5, 8))
	layout.add_child(status)
	var status_column := VBoxContainer.new()
	status_column.add_theme_constant_override("separation", 4)
	status.add_child(status_column)
	_status_label = _label(status_column, "", 14, HudTheme.TEXT)
	_progress = ProgressBar.new()
	_progress.min_value = 0.0
	_progress.max_value = 100.0
	_progress.show_percentage = false
	_progress.custom_minimum_size = Vector2(0, 10)
	_progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress.add_theme_stylebox_override("background", HudTheme.progress_style(false))
	_progress.add_theme_stylebox_override("fill", HudTheme.progress_style(true))
	status_column.add_child(_progress)
	_progress_label = _label(status_column, "", 11, HudTheme.MUTED)
	_fuel_label = _label(status_column, "", 11, HudTheme.ACCENT)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	layout.add_child(actions)
	_label(actions, "Send to", 12, HudTheme.MUTED)
	_destination_select = OptionButton.new()
	_destination_select.custom_minimum_size = Vector2(130, 0)
	_destination_select.item_selected.connect(_on_destination_selected)
	actions.add_child(_destination_select)
	_label(actions, "Amount", 12, HudTheme.MUTED)
	_quantity = SpinBox.new()
	_quantity.min_value = 1
	_quantity.max_value = 32
	_quantity.value = 1
	_quantity.value_changed.connect(func(_value: float) -> void: _update_buttons())
	actions.add_child(_quantity)
	_insert_button = _button(actions, "Insert →", _insert_selected)
	_take_button = _button(actions, "← Take", _take_selected)
	_feedback = _label(layout, "", 13, HudTheme.MUTED)
	_feedback.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_label(layout, "Drag items between your bag and compatible station slots · Alt-drag one item · Green/red outlines show validity · Insert/Take also work · Esc closes", 11, HudTheme.MUTED)

func _configure_destinations() -> void:
	_destination_select.clear()
	_destination_select.add_item("Ingredients")
	if station != null and not station.uses_shared_heat():
		_destination_select.add_item("Furnace fuel")
	_destination_select.select(0)

func _selected_destination() -> String:
	return ProcessingStation.SLOT_FUEL if _destination_select.selected == 1 else ProcessingStation.SLOT_INPUT

## Recreates the station slot grids for the current station kind. Input stacks
## are shown individually so a soup can hold vegetables, water and a bowl at
## the same time; the output shows the meal and any returned container.
func _rebuild_station_slots() -> void:
	if station == null or _slot_holder == null:
		return
	for child: Node in _slot_holder.get_children():
		_slot_holder.remove_child(child)
		child.queue_free()
	_station_slots = {}
	for name: String in station.slot_names():
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override("separation", 3)
		_slot_holder.add_child(cell)
		_label(cell, name.to_upper(), 11, HudTheme.MUTED)
		var grid := GridContainer.new()
		grid.columns = INPUT_COLUMNS if name == ProcessingStation.SLOT_INPUT else station.slot_capacity(name)
		grid.add_theme_constant_override("h_separation", 4)
		grid.add_theme_constant_override("v_separation", 4)
		cell.add_child(grid)
		var slots: Array[HotbarSlot] = []
		for index in range(station.slot_capacity(name)):
			var slot := HotbarSlot.new()
			slot.interactive = true
			slot.setup(index)
			grid.add_child(slot)
			slot.activated.connect(_on_station_slot_activated.bind(name, index))
			_bind_drag_slot(slot, "station", name, index)
			slots.append(slot)
		_station_slots[name] = slots

func _rebuild_recipe_select() -> void:
	if station == null:
		return
	_recipe_select.clear()
	_recipe_ids = station.supported_recipes()
	_recipe_select.add_item("Automatic")
	for id: String in _recipe_ids:
		_recipe_select.add_item(ProcessingRecipes.label(id))
	var selected := _recipe_ids.find(station.selected_recipe) + 1 if station.selected_recipe != "" else 0
	_recipe_select.select(selected if selected >= 0 else 0)

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

func _refresh() -> void:
	if not is_open or station == null:
		return
	if _selection_side == "player" and (_bag == null or _selection_player < 0
		or _bag.slot_at(_selection_player).is_empty()):
		_selection_side = ""
		_selection_player = -1
	elif _selection_side == "station":
		var selected_inventory := station.slot(_selection_slot)
		if selected_inventory == null or selected_inventory.slot_at(_selection_index).is_empty():
			_selection_side = ""
			_selection_slot = ""
			_selection_index = 0
	if _station_slots.is_empty():
		_rebuild_station_slots()
	for name: String in _station_slots:
		var inventory := station.slot(name)
		var slots: Array = _station_slots[name]
		for index in range(slots.size()):
			var slot: HotbarSlot = slots[index]
			var stack := inventory.slot_at(index)
			if stack.is_empty():
				slot.set_empty(index)
			else:
				slot.set_item(String(stack.item), int(stack.count))
			slot.set_selected(_selection_side == "station" and _selection_slot == name and _selection_index == index)
	if _bag != null:
		for index in range(_player_slots.size()):
			var stack := _bag.slot_at(index)
			if stack.is_empty():
				_player_slots[index].set_empty(index)
			else:
				_player_slots[index].set_item(String(stack.item), int(stack.count))
			_player_slots[index].set_selected(_selection_side == "player" and _selection_player == index)
	_refresh_status()
	_update_buttons()

func _refresh_status() -> void:
	if station == null:
		return
	var status := station.status()
	_recipe_label.text = "%s  →  %s" % [ProcessingRecipes.ingredient_text(String(status.recipe)), ProcessingRecipes.output_text(String(status.recipe))] if String(status.recipe) != "" else "No recipe selected."
	_progress.value = float(status.ratio) * 100.0
	if String(status.state) == ProcessingStation.STATE_PROCESSING:
		_progress_label.text = "%s — %d%% (%s left)" % [
			_recipe_verb(String(status.recipe)),
			roundi(float(status.ratio) * 100.0), _duration(float(status.remaining)),
		]
		_status_label.text = "%s." % _recipe_verb(String(status.recipe))
	else:
		_progress_label.text = _state_text(status)
		_status_label.text = _status_reason(status)
	_fuel_label.text = _heat_text(status)

func _status_reason(status: Dictionary) -> String:
	if station.uses_shared_heat() and String(status.state) == ProcessingStation.STATE_EXTINGUISHED:
		if station.heat_source != null and station.heat_source.stored_fuel > FireState.EPSILON:
			return "Close the panel and hold E to relight the campfire."
		return "Close the panel, right-click the campfire to add fuel, then hold E to light it."
	var reason := String(status.reason)
	return reason if reason != "" else _state_text(status)

func _recipe_verb(recipe_id: String) -> String:
	match recipe_id:
		"charcoal":
			return "Producing charcoal"
		"baked_potato":
			return "Cooking baked potato"
		"bread":
			return "Baking bread"
		"vegetable_soup":
			return "Preparing vegetable soup"
		"hearty_vegetable_stew":
			return "Preparing hearty vegetable stew"
	return "Processing %s" % ProcessingRecipes.label(recipe_id).to_lower()

func _recipe_action(recipe_id: String) -> String:
	match recipe_id:
		"charcoal":
			return "produce charcoal"
		"baked_potato":
			return "cook baked potato"
		"bread":
			return "bake bread"
		"vegetable_soup":
			return "prepare vegetable soup"
		"hearty_vegetable_stew":
			return "prepare hearty vegetable stew"
	return "process %s" % ProcessingRecipes.label(recipe_id).to_lower()

func _heat_text(status: Dictionary) -> String:
	if station.uses_shared_heat():
		var fire: FireState = world.fire_sources.get_state(station.cell) if world != null else null
		if fire != null and fire.is_burning():
			return "Campfire heat  ·  %s left" % _duration(fire.burn_remaining)
		if fire != null and fire.stored_fuel > FireState.EPSILON:
			return "Campfire out  ·  %s stored fuel" % _duration(fire.stored_fuel)
		return "Campfire out  ·  add fuel and light it"
	return "Fuel  ·  %s left" % _duration(float(status.fuel_remaining))

func _state_text(status: Dictionary) -> String:
	match String(status.state):
		ProcessingStation.STATE_READY:
			return "Ready to %s." % _recipe_action(String(status.recipe))
		ProcessingStation.STATE_PROCESSING:
			return "%s — %d%%" % [_recipe_verb(String(status.recipe)), roundi(float(status.ratio) * 100.0)]
		ProcessingStation.STATE_COMPLETE:
			return "Finished output ready to take"
		ProcessingStation.STATE_MISSING:
			return "Waiting for ingredients"
		ProcessingStation.STATE_OUT_OF_FUEL:
			return "Paused — out of fuel (%d%%)" % roundi(float(status.ratio) * 100.0)
		ProcessingStation.STATE_EXTINGUISHED:
			if station.uses_shared_heat():
				if station.heat_source != null and station.heat_source.stored_fuel > FireState.EPSILON:
					return "Close the panel and hold E to relight the campfire."
				return "Close the panel, right-click the campfire to add fuel, then hold E to light it."
			return "Paused — light the campfire (%d%%)" % roundi(float(status.ratio) * 100.0)
		ProcessingStation.STATE_BLOCKED:
			return "Blocked — take the finished goods out"
	return "Idle"

func _update_buttons() -> void:
	if not is_open or station == null or _bag == null:
		_insert_button.disabled = true
		_take_button.disabled = true
		return
	if _selection_side == "player" and _selection_player >= 0:
		var stack := _bag.slot_at(_selection_player)
		var item := String(stack.get("item", ""))
		var target := _selected_destination()
		_insert_button.disabled = item == "" or station.can_accept(target, item) != "" or _bag.cursor_stack().size() > 0
		_quantity.max_value = maxi(1, int(stack.get("count", 1)))
		_insert_button.text = ("Insert fuel →" if target == ProcessingStation.SLOT_FUEL
			else "Insert ingredients →")
	else:
		_insert_button.disabled = true
	if _selection_side == "station" and _selection_slot != "":
		var inventory := station.slot(_selection_slot)
		var stack: Dictionary = inventory.slot_at(_selection_index)
		var item := String(stack.get("item", ""))
		_take_button.disabled = stack.is_empty() or _bag.space_for(item) <= 0
		_quantity.max_value = maxi(1, int(stack.get("count", 1)))
	else:
		_take_button.disabled = true

func _process(delta: float) -> void:
	if not is_open:
		return
	_refresh_timer += delta
	if _refresh_timer < 0.2:
		return
	_refresh_timer = 0.0
	# A station removed elsewhere (dismantled, or a reload) closes the window
	# without touching the station data it no longer owns.
	var target_error := _target_error()
	if target_error != "":
		_set_feedback(target_error, "warning")
		close()
		return
	_refresh_status()

func _target_error() -> String:
	if station == null or world == null or player == null:
		return "That cooking station is no longer there."
	if _live_station(world, station) != station:
		return "That cooking station is no longer there."
	var center := world.to_global(Vector3(station.cell) + Vector3(0.5, 0.5, 0.5))
	if player.global_position.distance_to(center) > INTERACT_RANGE:
		return "Move closer to the cooking station."
	return ""

# ---------------------------------------------------------------------------
# Selection and transfers
# ---------------------------------------------------------------------------

func _on_station_slot_activated(_index: int, _split: bool, _quick: bool, slot_name: String, stack_index: int) -> void:
	_selection_side = "station"
	_selection_slot = slot_name
	_selection_index = stack_index
	_refresh()
	if _split or _quick:
		var stack := station.slot(slot_name).slot_at(stack_index)
		_quantity.value = 1 if _split else int(stack.get("count", 1))
		_take_selected()

func _on_player_slot_activated(index: int, split: bool, quick: bool) -> void:
	_selection_side = "player"
	_selection_player = index
	_selection_slot = ""
	_refresh()
	if split or quick:
		var stack := _bag.slot_at(index)
		_quantity.value = 1 if split else int(stack.get("count", 1))
		_insert_selected()

func _insert_selected() -> void:
	var target_error := _target_error()
	if target_error != "":
		_set_feedback(target_error, "warning")
		close()
		return
	if _selection_side == "player" and station != null and _bag != null and _selection_player >= 0:
		var error := station.deposit(_bag, _selection_player, int(_quantity.value), _selected_destination())
		_set_feedback(error if error != "" else "Added to the %s." % ("campfire" if station.uses_shared_heat() else "furnace"), "warning" if error != "" else "success")
		_refresh()

func _on_destination_selected(_index: int) -> void:
	_update_buttons()

func _take_selected() -> void:
	var target_error := _target_error()
	if target_error != "":
		_set_feedback(target_error, "warning")
		close()
		return
	if _selection_side == "station" and station != null and _bag != null and _selection_slot != "":
		var error := station.withdraw(_bag, _selection_slot, int(_quantity.value), _selection_index)
		_set_feedback(error if error != "" else "Moved to your bag.", "warning" if error != "" else "success")
		_refresh()

func _bind_drag_slot(slot: HotbarSlot, side: String, slot_name: String, index: int) -> void:
	slot.drag_data_provider = Callable(self, "_drag_payload").bind(side, slot_name, index)
	slot.drop_validator = Callable(self, "_can_drop_on_slot").bind(side, slot_name, index)
	slot.drop_handler = Callable(self, "_drop_on_slot").bind(side, slot_name, index)

func _drag_payload(_slot: HotbarSlot, side: String, slot_name: String, index: int) -> Dictionary:
	if not is_open or station == null or _bag == null or _target_error() != "":
		return {}
	var inventory := _bag if side == "player" else station.slot(slot_name)
	if inventory == null:
		return {}
	var stack := inventory.slot_at(index)
	if stack.is_empty():
		return {}
	return {
		"panel_id": get_instance_id(),
		"source_side": side,
		"source_slot": slot_name,
		"source_index": index,
		"item": String(stack.get("item", "")),
		"count": 1 if Input.is_key_pressed(KEY_ALT) else int(stack.get("count", 0)),
	}

func _can_drop_on_slot(_slot: HotbarSlot, data: Dictionary, target_side: String, target_name: String, target_index: int) -> bool:
	if not is_open or station == null or _bag == null or _target_error() != "":
		return false
	if int(data.get("panel_id", 0)) != get_instance_id():
		return false
	var item := String(data.get("item", ""))
	var source_side := String(data.get("source_side", ""))
	var source_name := String(data.get("source_slot", ""))
	var source_index := int(data.get("source_index", -1))
	if item == "" or source_index < 0:
		return false
	var source_inventory := _bag if source_side == "player" else station.slot(source_name)
	if source_inventory == null or source_inventory.slot_at(source_index).get("item", "") != item:
		return false
	if source_side == target_side:
		return false
	if source_side == "player" and target_side == "station":
		if target_name not in [ProcessingStation.SLOT_INPUT, ProcessingStation.SLOT_FUEL]:
			return false
		var target_inventory := station.slot(target_name)
		if target_inventory == null or target_index < 0 or target_index >= target_inventory.capacity:
			return false
		var destination := target_inventory.slot_at(target_index)
		if not destination.is_empty() and String(destination.get("item", "")) != item:
			return false
		if int(destination.get("count", 0)) >= int(Items.DEFINITIONS.get(item, {}).get("stack", 1)):
			return false
		return station.can_accept(target_name, item) == ""
	if source_side == "station" and target_side == "player":
		if source_name not in [ProcessingStation.SLOT_INPUT, ProcessingStation.SLOT_FUEL, ProcessingStation.SLOT_OUTPUT]:
			return false
		if target_index < 0 or target_index >= _bag.capacity:
			return false
		var destination := _bag.slot_at(target_index)
		if not destination.is_empty() and String(destination.get("item", "")) != item:
			return false
		return int(destination.get("count", 0)) < int(Items.DEFINITIONS.get(item, {}).get("stack", 1))
	return false

func _drop_on_slot(slot: HotbarSlot, data: Dictionary, target_side: String, target_name: String, target_index: int) -> void:
	if not _can_drop_on_slot(slot, data, target_side, target_name, target_index):
		_set_feedback("That transfer is no longer valid.", "warning")
		return
	var amount := mini(int(data.get("count", 0)), int(_source_stack(data).get("count", 0)))
	var error := ""
	if String(data.source_side) == "player":
		# Destination section is explicit: an item dropped on FUEL never falls
		# through to automatic ingredient selection, even when both accept it.
		var target_inventory := station.slot(target_name)
		var destination := target_inventory.slot_at(target_index)
		var limit := int(Items.DEFINITIONS.get(String(data.item), {}).get("stack", 1))
		amount = mini(amount, limit - int(destination.get("count", 0)))
		error = station.deposit(_bag, int(data.source_index), amount, target_name, target_index)
	else:
		error = station.withdraw(_bag, String(data.source_slot), amount, int(data.source_index), target_index)
	_set_feedback(error if error != "" else "Moved %s." % Items.label(String(data.item)), "warning" if error != "" else "success")
	_refresh()

func _source_stack(data: Dictionary) -> Dictionary:
	if station == null or _bag == null:
		return {}
	var inventory := _bag if String(data.get("source_side", "")) == "player" else station.slot(String(data.get("source_slot", "")))
	var index := int(data.get("source_index", -1))
	return inventory.slot_at(index) if inventory != null and index >= 0 and index < inventory.capacity else {}

func _on_recipe_selected(index: int) -> void:
	if station == null:
		return
	var id := "" if index <= 0 or index > _recipe_ids.size() else _recipe_ids[index - 1]
	var error := station.select_recipe(id)
	_set_feedback(error if error != "" else ("Automatic recipe selection." if id == "" else "%s selected." % ProcessingRecipes.label(id)), "warning" if error != "" else "info")
	_refresh()

## Test/inspection helpers: the same paths the buttons call.
func select_recipe(id: String) -> void:
	if station == null:
		return
	var index := _recipe_ids.find(id) + 1 if id != "" else 0
	if index < 0 or index >= _recipe_select.item_count:
		index = 0
	_recipe_select.select(index)
	_on_recipe_selected(index)

func select_player_slot(index: int) -> void:
	_on_player_slot_activated(index, false, false)

func select_station_slot(name: String) -> void:
	_on_station_slot_activated(0, false, false, name, 0)

func select_station_stack(name: String, stack_index: int) -> void:
	_on_station_slot_activated(0, false, false, name, stack_index)

func insert_selected(quantity := 1) -> void:
	_quantity.value = quantity
	_insert_selected()

func take_selected(quantity := 1) -> void:
	_quantity.value = quantity
	_take_selected()

func get_status() -> Dictionary:
	return station.status() if station != null else {}

# ---------------------------------------------------------------------------
# Input and small helpers
# ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not is_open:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

static func _duration(seconds: float) -> String:
	if seconds <= 0.0:
		return "0.0 s"
	return "%.1f s" % seconds

func _label(parent: Control, text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label

func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _set_feedback(text: String, kind: String) -> void:
	_feedback.text = text
	_feedback.add_theme_color_override("font_color", HudTheme.kind_color(kind))
