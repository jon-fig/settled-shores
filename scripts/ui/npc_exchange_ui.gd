class_name NpcExchangeUi
extends CenterContainer
## Two-inventory exchange window for one nearby villager.
##
## The UI never owns item state: every transfer goes through
## [method Inventory.transfer], which validates source, destination, quantity,
## stack limits and free space against the live inventories, then applies both
## sides together. The window can be open while the world runs, so the selected
## quantity is re-read from the inventory at the moment of transfer rather than
## trusted from the drawn snapshot.
##
## It is deliberately usable with deterministic controllers: no LLM provider,
## network request or NPC dialogue is involved.

signal closed

const INTERACT_RANGE := 3.4
const PLAYER_COLUMNS := 8
const NPC_COLUMNS := 6

var villager: Villager = null
var player: Player = null
var is_open := false

var _panel: PanelContainer
var _title: Label
var _player_grid: GridContainer
var _npc_grid: GridContainer
var _player_bag: Inventory
var _npc_bag: Inventory
var _player_slots: Array[HotbarSlot] = []
var _npc_slots: Array[HotbarSlot] = []
var _selection_side := ""
var _selection_index := -1
var _quantity: SpinBox
var _detail: Label
var _feedback: Label
var _give_button: Button
var _request_button: Button
var _npc_heading: Label
var _validity_timer := 0.0

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = HudTheme.make_theme()
	_build()
	hide()

# ---------------------------------------------------------------------------
# Open / close
# ---------------------------------------------------------------------------

func open(p_villager: Villager, p_player: Player) -> void:
	if p_villager == null or p_player == null:
		return
	villager = p_villager
	player = p_player
	_player_bag = p_player.survival.inventory
	_npc_bag = p_villager.survival.inventory
	_selection_side = ""
	_selection_index = -1
	is_open = true
	visible = true
	_title.text = "%s — Inventory" % villager.display_name
	_npc_heading.text = villager.display_name.to_upper()
	_feedback.text = "Choose an item on either side. Give transfers from you; Request transfers from %s." % villager.display_name
	_feedback.add_theme_color_override("font_color", HudTheme.MUTED)
	_build_slots()
	_refresh()
	if _player_bag != null and not _player_bag.changed.is_connected(_refresh):
		_player_bag.changed.connect(_refresh)
	if _npc_bag != null and not _npc_bag.changed.is_connected(_refresh):
		_npc_bag.changed.connect(_refresh)

func close() -> void:
	if not is_open:
		return
	is_open = false
	villager = null
	player = null
	if _player_bag != null and _player_bag.changed.is_connected(_refresh):
		_player_bag.changed.disconnect(_refresh)
	if _npc_bag != null and _npc_bag.changed.is_connected(_refresh):
		_npc_bag.changed.disconnect(_refresh)
	_player_bag = null
	_npc_bag = null
	_selection_side = ""
	_selection_index = -1
	hide()
	closed.emit()

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", HudTheme.panel_style(
		Color(0.045, 0.060, 0.062, 0.985), HudTheme.BORDER, 1, 8, 16
	))
	add_child(_panel)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 10)
	_panel.add_child(layout)

	var header := HBoxContainer.new()
	layout.add_child(header)
	_title = _label(header, "Villager — Inventory", 22, HudTheme.ACCENT)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(header, "Close (Esc)", close)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 18)
	layout.add_child(columns)
	_player_grid = _inventory_column(columns, "YOU", PLAYER_COLUMNS, _player_slots)
	_npc_heading = null
	var npc_column := VBoxContainer.new()
	npc_column.add_theme_constant_override("separation", 6)
	columns.add_child(npc_column)
	_npc_heading = _label(npc_column, "VILLAGER", 12, HudTheme.ACCENT)
	_npc_grid = GridContainer.new()
	_npc_grid.columns = NPC_COLUMNS
	_npc_grid.add_theme_constant_override("h_separation", 4)
	_npc_grid.add_theme_constant_override("v_separation", 4)
	npc_column.add_child(_npc_grid)

	var trade := HBoxContainer.new()
	trade.add_theme_constant_override("separation", 10)
	layout.add_child(trade)
	_quantity = SpinBox.new()
	_quantity.min_value = 1
	_quantity.max_value = 1
	_quantity.step = 1
	_quantity.value = 1
	_quantity.custom_minimum_size = Vector2(120, 0)
	_quantity.tooltip_text = "Number of items to transfer"
	_quantity.value_changed.connect(func(_value: float) -> void: _update_detail())
	trade.add_child(_quantity)
	_give_button = _button(trade, "Give →", _give)
	_give_button.tooltip_text = "Move the selected item from your inventory to the villager"
	_request_button = _button(trade, "← Request", _request)
	_request_button.tooltip_text = "Ask the villager for the selected item"
	_detail = _label(trade, "", 13, HudTheme.TEXT)
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_feedback = _label(layout, "", 13, HudTheme.MUTED)
	_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_feedback.custom_minimum_size.y = 34
	var hint := _label(layout, "Enter on a slot selects it · Give/Request transfers · Esc closes", 11, HudTheme.MUTED)

func _inventory_column(parent: Control, heading: String, columns: int, slots: Array[HotbarSlot]) -> GridContainer:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	parent.add_child(column)
	_label(column, heading, 12, HudTheme.ACCENT)
	var grid := GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	column.add_child(grid)
	return grid

func _build_slots() -> void:
	_clear_slots(_player_slots, _player_grid)
	_clear_slots(_npc_slots, _npc_grid)
	_add_slots(_player_grid, _player_slots, _player_bag.capacity, "player")
	_add_slots(_npc_grid, _npc_slots, _npc_bag.capacity, "npc")

func _clear_slots(slots: Array[HotbarSlot], grid: GridContainer) -> void:
	for slot: HotbarSlot in slots:
		if is_instance_valid(slot):
			grid.remove_child(slot)
			slot.queue_free()
	slots.clear()

func _add_slots(grid: GridContainer, slots: Array[HotbarSlot], count: int, side: String) -> void:
	for index in range(count):
		var slot := HotbarSlot.new()
		slot.interactive = true
		slot.setup(index)
		grid.add_child(slot)
		slot.activated.connect(_on_slot_activated.bind(side, index))
		slots.append(slot)

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

func _refresh() -> void:
	if not is_open or _player_bag == null or _npc_bag == null:
		return
	# A selection can disappear while the window is open (an NPC task consumed
	# it). Validate it against the live inventory instead of trusting the draw.
	if _selection_side != "" and _selected_stack().is_empty():
		_selection_side = ""
		_selection_index = -1
	_fill_slots(_player_slots, _player_bag, "player")
	_fill_slots(_npc_slots, _npc_bag, "npc")
	_update_detail()

func _fill_slots(slots: Array[HotbarSlot], bag: Inventory, side: String) -> void:
	for index in range(slots.size()):
		var stack := bag.slot_at(index)
		var slot := slots[index]
		if stack.is_empty():
			slot.set_empty(index)
		else:
			slot.set_item(String(stack.item), int(stack.count))
		slot.set_selected(side == _selection_side and index == _selection_index)

func _on_slot_activated(_index: int, _split: bool, _quick: bool, side: String, index: int) -> void:
	var stack := _bag_for(side).slot_at(index)
	if stack.is_empty():
		return
	_selection_side = side
	_selection_index = index
	_quantity.max_value = int(stack.count)
	_quantity.value = 1
	_refresh()

func _selected_stack() -> Dictionary:
	if _selection_side == "":
		return {}
	return _bag_for(_selection_side).slot_at(_selection_index)

func _bag_for(side: String) -> Inventory:
	return _player_bag if side == "player" else _npc_bag

func _update_detail() -> void:
	var stack := _selected_stack()
	var movable := not stack.is_empty()
	if not movable:
		_detail.text = "No item selected"
		_give_button.disabled = true
		_request_button.disabled = true
		return
	var id := String(stack.item)
	_detail.text = "%s ×%d" % [Items.label(id), int(stack.count)]
	# Give needs free space on the villager side; Request needs it on ours.
	_give_button.disabled = _selection_side != "player" or _bag_for("npc").space_for(id) <= 0
	_request_button.disabled = _selection_side != "npc" or _bag_for("player").space_for(id) <= 0
	var maximum := maxi(1, int(stack.count))
	if _quantity.max_value != maximum:
		_quantity.max_value = maximum
	_quantity.value = clampf(_quantity.value, 1.0, float(maximum))

# ---------------------------------------------------------------------------
# Transfers
# ---------------------------------------------------------------------------

func _give() -> void:
	_transfer("player", "npc")

func _request() -> void:
	_transfer("npc", "player")

func _transfer(from_side: String, to_side: String) -> void:
	if not _valid_session("The exchange was closed."):
		return
	if _selection_side != from_side:
		_set_feedback("Select an item from %s before transferring it." % (
			"your inventory" if from_side == "player" else "%s's inventory" % villager.display_name
		), "warning")
		return
	var stack := _selected_stack()
	if stack.is_empty():
		_set_feedback("Select an item first.", "warning")
		return
	var id := String(stack.item)
	var quantity := int(_quantity.value)
	var source := _bag_for(from_side)
	var destination := _bag_for(to_side)
	# Revalidate every value at execution time: the inventories may have changed
	# while the window was open.
	if quantity < 1:
		_set_feedback("Choose a quantity of at least one.", "warning")
		return
	var available := source.count(id)
	if available < quantity:
		_set_feedback("Only %d × %s is available now." % [available, Items.label(id)], "warning")
		_refresh()
		return
	if destination.space_for(id) <= 0:
		_set_feedback("%s has no room for %s." % [
			"You" if to_side == "player" else "The villager", Items.label(id),
		], "warning")
		return
	var error := source.transfer(destination, id, quantity)
	if error != "":
		_set_feedback(error, "error")
	elif from_side == "player":
		_set_feedback("You gave %s %d × %s." % [villager.display_name, quantity, Items.label(id)], "success")
	else:
		_set_feedback("%s gave you %d × %s." % [villager.display_name, quantity, Items.label(id)], "success")
	_refresh()

func _set_feedback(text: String, kind: String) -> void:
	_feedback.text = text
	_feedback.add_theme_color_override("font_color", HudTheme.kind_color(kind))

# ---------------------------------------------------------------------------
# Validity and input
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not is_open:
		return
	_validity_timer += delta
	if _validity_timer < 0.25:
		return
	_validity_timer = 0.0
	_valid_session("")

## Returns true while the villager is alive and within interaction range. A
## failed check closes the window and reports why, so no stale exchange can
## complete after the villager walks away.
func _valid_session(reason: String) -> bool:
	var valid := villager != null and is_instance_valid(villager) and player != null and is_instance_valid(player)
	if valid:
		valid = villager.get_world_position().distance_to(player.global_position) <= INTERACT_RANGE
	if not valid:
		if reason != "":
			_set_feedback(reason, "warning")
		close()
		return false
	return true

func _input(event: InputEvent) -> void:
	if not is_open:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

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
