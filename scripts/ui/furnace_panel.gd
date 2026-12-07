class_name FurnacePanel
extends CenterContainer
## Two-inventory furnace interface.
##
## The panel never owns item state. Every transfer goes through
## [ProcessingStation]'s validated deposit/withdraw paths, and progress is read
## from the live station each refresh. Closing the window only clears the
## selection: the station keeps processing in the world simulation.

signal closed

const PLAYER_COLUMNS := 8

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
var _feedback: Label
var _quantity: SpinBox
var _insert_button: Button
var _take_button: Button
var _station_slots := {}
var _player_slots: Array[HotbarSlot] = []
var _selection_side := ""
var _selection_key: Variant = null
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
		return "There is no furnace here."
	if target != terrain.stations.get_station(target.cell):
		return "That furnace is no longer there."
	player = actor
	world = terrain
	station = target
	_bag = actor.survival.inventory
	is_open = true
	_title.text = "Stone Furnace"
	_selection_side = ""
	_selection_key = null
	_quantity.set_value_no_signal(1)
	_set_feedback("Put wood in the input and fuel in the fuel slot.", "info")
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
	_selection_key = null
	hide()
	closed.emit()

func _connect_inventories(connect: bool) -> void:
	if station == null:
		return
	for name: String in ProcessingStation.SLOT_NAMES:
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

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 18)
	layout.add_child(columns)

	var station_column := VBoxContainer.new()
	station_column.add_theme_constant_override("separation", 6)
	columns.add_child(station_column)
	_label(station_column, "FURNACE", 12, HudTheme.ACCENT)
	var station_row := HBoxContainer.new()
	station_row.add_theme_constant_override("separation", 8)
	station_column.add_child(station_row)
	for slot_name: String in ProcessingStation.SLOT_NAMES:
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override("separation", 3)
		station_row.add_child(cell)
		_label(cell, slot_name.to_upper(), 11, HudTheme.MUTED)
		var slot := HotbarSlot.new()
		slot.interactive = true
		slot.setup(0)
		cell.add_child(slot)
		slot.activated.connect(_on_station_slot_activated.bind(slot_name))
		_station_slots[slot_name] = slot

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
		slot.activated.connect(_on_player_slot_activated.bind(index))
		_player_slots.append(slot)

	var status := PanelContainer.new()
	status.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_SOFT, HudTheme.BORDER_SOFT, 1, 5, 8))
	layout.add_child(status)
	var status_column := VBoxContainer.new()
	status_column.add_theme_constant_override("separation", 4)
	status.add_child(status_column)
	_recipe_label = _label(status_column, "", 12, HudTheme.MUTED)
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
	_label(actions, "Amount", 12, HudTheme.MUTED)
	_quantity = SpinBox.new()
	_quantity.min_value = 1
	_quantity.max_value = 32
	_quantity.value = 1
	_quantity.value_changed.connect(func(_value: float) -> void: _update_buttons())
	actions.add_child(_quantity)
	_insert_button = _button(actions, "Insert →", _insert_selected)
	_take_button = _button(actions, "← Take", _take_selected)
	_feedback = _label(actions, "", 13, HudTheme.MUTED)
	_feedback.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feedback.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

	_label(layout, "Click a slot to select it · Insert moves wood/fuel in · Take moves it back · Esc closes", 11, HudTheme.MUTED)

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

func _refresh() -> void:
	if not is_open or station == null:
		return
	for name: String in _station_slots:
		var slot: HotbarSlot = _station_slots[name]
		var stack := station.slot(name).slot_at(0)
		if stack.is_empty():
			slot.set_empty(0)
		else:
			slot.set_item(String(stack.item), int(stack.count))
		slot.set_selected(_selection_side == "station" and _selection_key == name)
	if _bag != null:
		for index in range(_player_slots.size()):
			var stack := _bag.slot_at(index)
			if stack.is_empty():
				_player_slots[index].set_empty(index)
			else:
				_player_slots[index].set_item(String(stack.item), int(stack.count))
			_player_slots[index].set_selected(_selection_side == "player" and int(_selection_key) == index)
	_refresh_status()
	_update_buttons()

func _refresh_status() -> void:
	if station == null:
		return
	var status := station.status()
	_recipe_label.text = "Recipe  ·  %s" % String(status.label)
	_progress.value = float(status.ratio) * 100.0
	_progress_label.text = "Processing — %d%% (%s left)" % [
		roundi(float(status.ratio) * 100.0), _duration(float(status.remaining)),
	] if String(status.state) == ProcessingStation.STATE_PROCESSING else _state_text(status)
	if String(status.state) == ProcessingStation.STATE_PROCESSING:
		_status_label.text = "Smelting charcoal."
	else:
		_status_label.text = String(status.reason)
	_fuel_label.text = "Fuel  ·  %s left" % _duration(float(status.fuel_remaining))

func _state_text(status: Dictionary) -> String:
	match String(status.state):
		ProcessingStation.STATE_READY:
			return "Processing — ready"
		ProcessingStation.STATE_OUT_OF_FUEL:
			return "Paused — out of fuel (%d%%)" % roundi(float(status.ratio) * 100.0)
		ProcessingStation.STATE_BLOCKED:
			return "Blocked — take the charcoal out"
	return "Idle"

func _update_buttons() -> void:
	if not is_open or station == null or _bag == null:
		_insert_button.disabled = true
		_take_button.disabled = true
		return
	if _selection_side == "player":
		var stack := _bag.slot_at(int(_selection_key))
		var item := String(stack.get("item", ""))
		var target := ProcessingStation.SLOT_INPUT if ProcessingRecipes.accepts_input(station.station_type, item) else ProcessingStation.SLOT_FUEL
		_insert_button.disabled = item == "" or station.can_accept(target, item) != "" or _bag.cursor_stack().size() > 0
		_quantity.max_value = maxi(1, int(stack.get("count", 1)))
		_insert_button.text = "Insert →"
	else:
		_insert_button.disabled = true
	if _selection_side == "station":
		var stack: Dictionary = station.slot(String(_selection_key)).slot_at(0)
		_take_button.disabled = stack.is_empty() or _bag.space_for(String(stack.item)) <= 0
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
	if station == null or world == null or world.stations.get_station(station.cell) != station:
		_set_feedback("That furnace is no longer there.", "warning")
		close()
		return
	_refresh_status()

# ---------------------------------------------------------------------------
# Selection and transfers
# ---------------------------------------------------------------------------

func _on_station_slot_activated(_index: int, _split: bool, _quick: bool, slot_name: String) -> void:
	_selection_side = "station"
	_selection_key = slot_name
	_refresh()

func _on_player_slot_activated(index: int, _split: bool, _quick: bool) -> void:
	_selection_side = "player"
	_selection_key = index
	_refresh()

func _insert_selected() -> void:
	if _selection_side == "player" and station != null and _bag != null:
		var error := station.deposit(_bag, int(_selection_key), int(_quantity.value))
		_set_feedback(error if error != "" else "Added to the furnace.", "warning" if error != "" else "success")
		_refresh()

func _take_selected() -> void:
	if _selection_side == "station" and station != null and _bag != null:
		var error := station.withdraw(_bag, String(_selection_key), int(_quantity.value))
		_set_feedback(error if error != "" else "Moved to your bag.", "warning" if error != "" else "success")
		_refresh()

## Test/inspection helpers: the same paths the buttons call.
func select_player_slot(index: int) -> void:
	_on_player_slot_activated(index, false, false)

func select_station_slot(name: String) -> void:
	_on_station_slot_activated(0, false, false, name)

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
