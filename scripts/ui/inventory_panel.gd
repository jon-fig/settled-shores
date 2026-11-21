class_name InventoryPanel
extends CenterContainer
## Slot-based player inventory and recipe book. The inventory owns all mutations.

signal closed
signal rest_requested
signal action_feedback(text: String, kind: String)

var player: Player
var world: VoxelWorld
var station: Variant = null
var _bag: Inventory
var _slots: Array[HotbarSlot] = []
var _recipe_buttons: Dictionary = {}
var _recipe := "plank"
var _selected_slot := 0
var _title: Label
var _summary: Label
var _equipped_label: Label
var _detail_icon: ItemIcon
var _detail_name: Label
var _detail_meta: Label
var _cursor: HotbarSlot
var _held_label: Label
var _use_button: Button
var _mode: Button
var _craft_button: Button
var _quantity: SpinBox
var _cost: RichTextLabel
var _feedback: Label

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = HudTheme.make_theme()
	_build()
	hide()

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
	_title = _label(header, "Inventory", 24, HudTheme.ACCENT)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(header, "Close", close)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	layout.add_child(columns)
	_build_bag(columns)
	_build_recipes(columns)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	layout.add_child(actions)
	_button(actions, "Refill flask", _refill)
	_button(actions, "Rest", func() -> void:
		if _bag.cursor_stack().is_empty():
			rest_requested.emit()
		else:
			_set_feedback("Put down the held stack first.", "warning"))
	_mode = _button(actions, "Switch mode", _switch_mode)
	_feedback = _label(actions, "", 13, HudTheme.MUTED)
	_feedback.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feedback.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

	_cursor = HotbarSlot.new()
	_cursor.set_as_top_level(true)
	_cursor.custom_minimum_size = Vector2(42, 42)
	_cursor.z_index = 3
	add_child(_cursor)
	_cursor.hide()

func _build_bag(parent: Control) -> void:
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 7)
	parent.add_child(left)
	_summary = _label(left, "", 12, HudTheme.MUTED)
	_label(left, "HOTBAR  ·  1–8", 12, HudTheme.ACCENT)
	var hotbar := HBoxContainer.new()
	hotbar.add_theme_constant_override("separation", 4)
	left.add_child(hotbar)
	for index in range(Inventory.HOTBAR_SIZE):
		_add_slot(hotbar, index)
	_label(left, "BACKPACK", 12, HudTheme.MUTED)
	var backpack := GridContainer.new()
	backpack.columns = Inventory.HOTBAR_SIZE
	left.add_child(backpack)
	for index in range(Inventory.HOTBAR_SIZE, Inventory.PLAYER_CAPACITY):
		_add_slot(backpack, index)

	var detail := PanelContainer.new()
	detail.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_SOFT, HudTheme.BORDER_SOFT, 1, 5, 8))
	left.add_child(detail)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	detail.add_child(row)
	_detail_icon = ItemIcon.new()
	_detail_icon.custom_minimum_size = Vector2(42, 42)
	row.add_child(_detail_icon)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text)
	_detail_name = _label(text, "", 16, HudTheme.TEXT)
	_detail_meta = _label(text, "", 12, HudTheme.MUTED)
	_detail_meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_meta.custom_minimum_size.y = 30
	var controls := HBoxContainer.new()
	left.add_child(controls)
	_equipped_label = _label(controls, "", 12, HudTheme.ACCENT)
	_equipped_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_use_button = _button(controls, "Use selected", _use_selected)
	_held_label = _label(left, "", 12, HudTheme.ACCENT)
	_label(left, "Click to move  ·  Right-click to split or place one  ·  Shift-click to transfer", 11, HudTheme.MUTED)

func _add_slot(parent: Control, index: int) -> void:
	var slot := HotbarSlot.new()
	slot.interactive = true
	slot.setup(index)
	parent.add_child(slot)
	if index < Inventory.HOTBAR_SIZE:
		slot.set_key(str(index + 1))
	slot.activated.connect(_slot_clicked)
	slot.focus_entered.connect(_inspect_slot.bind(index))
	_slots.append(slot)

func _build_recipes(parent: Control) -> void:
	var right := VBoxContainer.new()
	right.custom_minimum_size.x = 300
	right.add_theme_constant_override("separation", 7)
	parent.add_child(right)
	_label(right, "RECIPE BOOK", 12, HudTheme.ACCENT)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 250
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	var group := ButtonGroup.new()
	for id: String in Recipes.DEFINITIONS:
		var button := _button(list, "", select_recipe.bind(id))
		button.toggle_mode = true
		button.button_group = group
		button.custom_minimum_size.y = 32
		var row := HBoxContainer.new()
		row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(row)
		var icon := ItemIcon.new()
		row.add_child(icon)
		icon.show_item(id)
		var name_label := _label(row, Items.label(id), 13, HudTheme.TEXT)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var status := _label(row, "", 11, HudTheme.MUTED)
		_recipe_buttons[id] = {"button": button, "status": status}
	_cost = RichTextLabel.new()
	_cost.bbcode_enabled = true
	_cost.fit_content = true
	_cost.scroll_active = false
	_cost.custom_minimum_size.y = 79
	_cost.add_theme_font_size_override("normal_font_size", 12)
	right.add_child(_cost)
	var batch := HBoxContainer.new()
	right.add_child(batch)
	_label(batch, "Batches", 12, HudTheme.MUTED)
	_quantity = SpinBox.new()
	_quantity.min_value = 1
	_quantity.max_value = Recipes.MAX_BATCH
	_quantity.value = 1
	_quantity.value_changed.connect(func(_value: float) -> void: _update_recipe())
	batch.add_child(_quantity)
	_craft_button = _button(batch, "Craft", _craft)
	_craft_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL

func _label(parent: Control, caption: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = caption
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label

func _button(parent: Control, caption: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.pressed.connect(handler)
	parent.add_child(button)
	return button

func open(actor: Player, terrain: VoxelWorld, cell: Variant = null) -> void:
	player = actor
	world = terrain
	station = cell
	_bag = player.survival.inventory
	_bag.changed.connect(refresh)
	world.block_changed.connect(_on_block_changed)
	_selected_slot = _bag.selected_slot
	_title.text = "Crafting table" if _access() == Recipes.Access.WORKBENCH else "Inventory"
	_quantity.set_value_no_signal(1)
	_set_feedback("", "info")
	show()
	refresh()
	_slots[_selected_slot].grab_focus()

func close() -> void:
	if not visible:
		return
	hide()
	_bag.changed.disconnect(refresh)
	world.block_changed.disconnect(_on_block_changed)
	_bag.settle_cursor()
	_cursor.hide()
	_bag = null
	player = null
	world = null
	station = null
	closed.emit()

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("inventory") or event.is_action_pressed("release_mouse"):
		close()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _cursor.visible:
		_move_cursor()

func _move_cursor() -> void:
	_cursor.global_position = get_global_mouse_position() + Vector2(16, 16)

func _slot_clicked(index: int, split: bool, quick: bool) -> void:
	_inspect_slot(index)
	var error := _bag.quick_transfer(index) if quick else _bag.click_slot(index, split)
	if error != "":
		_set_feedback(error, "warning")

func _inspect_slot(index: int) -> void:
	if _bag != null and _selected_slot != index:
		_slots[_selected_slot].set_selected(false)
		_selected_slot = index
		_slots[index].set_selected(true)
		_refresh_detail()

func refresh() -> void:
	if _bag == null:
		return
	for index in range(_slots.size()):
		var stack := _bag.displayed_slot(index)
		if stack.is_empty():
			_slots[index].set_empty(index)
		else:
			_slots[index].set_item(stack.item, stack.count)
		_slots[index].set_selected(index == _selected_slot)
		_slots[index].set_equipped(index == _bag.selected_slot and _bag.equipped != "")
	var held := _bag.cursor_stack()
	_cursor.visible = not held.is_empty()
	_held_label.text = "Held  ·  Empty" if held.is_empty() else "Held  ·  %s ×%d" % [Items.label(held.item), held.count]
	if not held.is_empty():
		_cursor.set_item(held.item, held.count)
		_move_cursor()
	var needs := player.survival.needs
	_summary.text = "%d / %d slots     Hunger %d     Thirst %d     Energy %d" % [
		_bag.stacks().size(), _bag.capacity, roundi(needs.satiety), roundi(needs.hydration), roundi(needs.energy),
	]
	_equipped_label.text = "Tool  ·  " + (Items.label(_bag.equipped) if _bag.equipped != "" else "Bare hands")
	_mode.text = "Switch to creative" if player.survival_mode else "Switch to survival"
	_refresh_detail()
	_update_recipe()

func _refresh_detail() -> void:
	var stack := _bag.displayed_slot(_selected_slot)
	if stack.is_empty():
		stack = _bag.cursor_stack()
	var id := String(stack.get("item", ""))
	if id == "":
		_detail_icon.clear_icon()
		_detail_name.text = "Empty slot"
		_detail_meta.text = ""
	else:
		_detail_icon.show_item(id)
		_detail_name.text = "%s   ×%d" % [Items.label(id), stack.count]
		_detail_meta.text = Items.description(id)
		if _bag.equipped == id and _selected_slot == _bag.selected_slot:
			_detail_meta.text = "Equipped · " + _detail_meta.text
	_use_button.disabled = not _bag.cursor_stack().is_empty() or (
		id not in ["food", "water", "empty_flask"] and not (Items.is_equippable(id) and _selected_slot < Inventory.HOTBAR_SIZE))
	_use_button.text = "Equip" if Items.is_equippable(id) else "Use selected"

func select_recipe(id: String) -> void:
	if _recipe_buttons.has(id):
		_recipe = id
		_update_recipe()

func _access() -> Recipes.Access:
	if station is Vector3i and world.get_block(station) == Blocks.CRAFTING_TABLE:
		var eye := player.camera.global_position
		if HarvestAction.can_reach(world, eye, station, HarvestAction.WORKBENCH_REACH):
			return Recipes.Access.WORKBENCH
	return Recipes.Access.PERSONAL

func _on_block_changed(_cell: Vector3i, _id: int) -> void:
	if station != null:
		_update_recipe()

func _update_recipe() -> void:
	if _bag == null:
		return
	var access := _access()
	var batches := int(_quantity.value)
	_title.text = "Crafting table" if access == Recipes.Access.WORKBENCH else "Inventory"
	var preview := Recipes.preview(_bag, _recipe, batches, access)
	for id: String in _recipe_buttons:
		var row: Dictionary = _recipe_buttons[id]
		var recipe_preview := preview if id == _recipe else Recipes.preview(_bag, id, batches, access)
		var blocked := Recipes.requires_workbench(id) and access != Recipes.Access.WORKBENCH
		var status: Label = row.status
		status.text = "Table  " if blocked else ("Ready  " if recipe_preview.ok else "Unavailable  ")
		status.add_theme_color_override("font_color", HudTheme.GOOD if recipe_preview.ok else HudTheme.MUTED)
		row.button.set_pressed_no_signal(id == _recipe)
	var required := "Crafting table" if Recipes.requires_workbench(_recipe) else "Personal crafting"
	var lines := PackedStringArray(["[color=#f2d679]%s  ·  Makes %d × %s[/color]" % [required, preview.output, Items.label(_recipe)]])
	for id: String in preview.cost:
		var have := _bag.count(id)
		var wanted := int(preview.cost[id])
		lines.append("[color=%s]%s   %d / %d[/color]" % [
			"#9be89b" if have >= wanted else "#ff8a7a", Items.label(id), have, wanted,
		])
	var error := "Put down the held stack first." if not _bag.cursor_stack().is_empty() else String(preview.error)
	if error != "":
		lines.append("[color=#ff8a7a]%s[/color]" % error)
	_cost.text = "\n".join(lines)
	_craft_button.disabled = error != ""
	_craft_button.tooltip_text = error

func _craft() -> void:
	if _bag == null or not _bag.cursor_stack().is_empty():
		return
	var batches := int(_quantity.value)
	var error := Recipes.craft(_bag, _recipe, batches, _access())
	var amount := int(Recipes.DEFINITIONS[_recipe]["yield"]) * batches
	_set_feedback(error if error != "" else "Crafted %d × %s." % [amount, Items.label(_recipe)], "warning" if error != "" else "success")

func _use_selected() -> void:
	if _bag == null or _use_button.disabled:
		return
	var id := String(_bag.slot_at(_selected_slot).get("item", ""))
	var error := ""
	match id:
		"food":
			error = player.survival.recover("eat", _selected_slot)
		"water":
			error = player.survival.recover("drink", _selected_slot)
		"empty_flask":
			error = HarvestAction.refill(world, _bag, player.camera.global_position, _selected_slot)
		_:
			if not Items.is_equippable(id):
				return
			_bag.select_hotbar(_selected_slot)
	var success := "Equipped %s." % Items.label(id) if Items.is_equippable(id) else "Used %s." % Items.label(id)
	_set_feedback(error if error != "" else success, "warning" if error != "" else "success")
	refresh()

func _refill() -> void:
	if not _bag.cursor_stack().is_empty():
		_set_feedback("Put down the held stack first.", "warning")
		return
	var error := HarvestAction.refill(world, _bag, player.camera.global_position)
	_set_feedback(error if error != "" else "Flask filled.", "warning" if error != "" else "success")

func _switch_mode() -> void:
	_bag.settle_cursor()
	player.set_survival_mode(not player.survival_mode)
	_set_feedback("Survival mode." if player.survival_mode else "Creative mode.", "success")
	refresh()

func show_message(text: String, kind := "info") -> void:
	_set_feedback(text, kind)

func _set_feedback(text: String, kind: String) -> void:
	_feedback.text = text
	_feedback.tooltip_text = text
	_feedback.add_theme_color_override("font_color", HudTheme.BAD if kind == "warning" else HudTheme.GOOD)
	if text != "":
		action_feedback.emit(text, kind)
