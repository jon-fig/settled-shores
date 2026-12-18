class_name InventoryPanel
extends CenterContainer
## Slot-based player inventory and recipe book. The inventory owns all mutations.

signal closed
signal rest_requested
signal action_feedback(text: String, kind: String)

var player: Player
var world: VoxelWorld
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
var _drop_one_button: Button
var _drop_stack_button: Button
var _use_button: Button
var _craft_button: Button
var _quantity: SpinBox
var _cost: RichTextLabel
var _feedback: Label
var _craft_progress: ProgressBar
var _craft_label: Label
## Timed crafting: the recipe transaction runs once, when this completes.
var craft := CraftAction.new()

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
	var drop_controls := HBoxContainer.new()
	left.add_child(drop_controls)
	_drop_one_button = _button(drop_controls, "Drop 1", _drop_selected.bind(false))
	_drop_stack_button = _button(drop_controls, "Drop stack", _drop_selected.bind(true))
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
	# Crafting has its own progress meter inside this panel.
	_craft_progress = ProgressBar.new()
	_craft_progress.min_value = 0.0
	_craft_progress.max_value = 100.0
	_craft_progress.value = 0.0
	_craft_progress.show_percentage = false
	_craft_progress.custom_minimum_size = Vector2(0, 9)
	_craft_progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_craft_progress.add_theme_stylebox_override("background", HudTheme.progress_style(false))
	_craft_progress.add_theme_stylebox_override("fill", HudTheme.progress_style(true))
	_craft_progress.visible = false
	right.add_child(_craft_progress)
	_craft_label = _label(right, "", 11, HudTheme.MUTED)
	_craft_label.visible = false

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

func open(actor: Player, terrain: VoxelWorld) -> void:
	player = actor
	world = terrain
	_bag = player.survival.inventory
	_bag.changed.connect(refresh)
	_selected_slot = _bag.selected_slot
	_title.text = "Inventory"
	_quantity.set_value_no_signal(1)
	_set_feedback("", "info")
	craft.active = false
	_refresh_craft_ui()
	show()
	refresh()
	_slots[_selected_slot].grab_focus()

func close() -> void:
	if not visible:
		return
	# Leaving the panel interrupts crafting without spending anything.
	craft.cancel("Inventory closed.")
	_refresh_craft_ui()
	hide()
	_bag.changed.disconnect(refresh)
	_bag.settle_cursor()
	_cursor.hide()
	_bag = null
	player = null
	world = null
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
	_refresh_detail()
	_update_recipe()

func _refresh_detail() -> void:
	var stack := _bag.cursor_stack() if not _bag.cursor_stack().is_empty() else _bag.displayed_slot(_selected_slot)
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
		Items.DEFINITIONS.get(id, {}).get("category", "") not in ["food", "drink", "container"] and not (Items.is_equippable(id) and _selected_slot < Inventory.HOTBAR_SIZE))
	_drop_one_button.disabled = id == ""
	_drop_stack_button.disabled = _drop_one_button.disabled
	_use_button.text = "Equip" if Items.is_equippable(id) else "Use selected"

func _drop_selected(whole_stack: bool) -> void:
	if _bag == null:
		return
	var index := _bag.cursor_source_slot() if not _bag.cursor_stack().is_empty() else _selected_slot
	var stack := _bag.cursor_stack() if not _bag.cursor_stack().is_empty() else _bag.slot_at(index)
	if stack.is_empty():
		return
	var amount := int(stack.count) if whole_stack else 1
	var error := player.drop_inventory_item(index, amount)
	_set_feedback(error if error != "" else "Player: Dropped %d × %s." % [amount, Items.label(stack.item)],
		"warning" if error != "" else "success")

func select_recipe(id: String) -> void:
	if _recipe_buttons.has(id):
		_recipe = id
		_update_recipe()

func _update_recipe() -> void:
	if _bag == null:
		return
	var batches := int(_quantity.value)
	_title.text = "Inventory"
	var preview := Recipes.preview(_bag, _recipe, batches)
	for id: String in _recipe_buttons:
		var row: Dictionary = _recipe_buttons[id]
		var recipe_preview := preview if id == _recipe else Recipes.preview(_bag, id, batches)
		var status: Label = row.status
		status.text = "Ready  " if recipe_preview.ok else "Unavailable  "
		status.add_theme_color_override("font_color", HudTheme.GOOD if recipe_preview.ok else HudTheme.MUTED)
		row.button.set_pressed_no_signal(id == _recipe)
	var lines := PackedStringArray(["[color=#f2d679]Makes %d × %s[/color]" % [preview.output, Items.label(_recipe)]])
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
	_craft_button.disabled = error != "" or craft.active
	_craft_button.tooltip_text = error

func _craft() -> void:
	if _bag == null or not _bag.cursor_stack().is_empty() or craft.active:
		return
	var batches := int(_quantity.value)
	var error := craft.begin(_bag, _recipe, batches)
	if error != "":
		_set_feedback(error, "warning")
		return
	_set_feedback("Crafting %s…" % Items.label(_recipe), "info")
	_refresh_craft_ui()

## Advances the in-panel craft by real elapsed seconds. Exposed so tests can
## step the timer without waiting on wall-clock frames.
func advance_craft(seconds: float) -> Dictionary:
	if _bag == null or not craft.active:
		return {"status": "failed", "reason": "No craft running."}
	var result := craft.advance(_bag, seconds)
	if result.status == "running":
		_refresh_craft_ui()
		return result
	_refresh_craft_ui()
	if result.status == "completed":
		_set_feedback("Crafted %d × %s." % [int(result.output), Items.label(String(result.recipe))], "success")
	else:
		_set_feedback(String(result.reason), "warning")
	refresh()
	return result

func _process(delta: float) -> void:
	if not visible:
		if craft.active:
			craft.cancel("Inventory closed.")
			_refresh_craft_ui()
		return
	if craft.active:
		advance_craft(delta)

func _refresh_craft_ui() -> void:
	if _craft_progress == null:
		return
	_craft_progress.visible = craft.active
	_craft_label.visible = craft.active
	if craft.active:
		_craft_progress.value = craft.progress() * 100.0
		_craft_label.text = "Crafting — %d%%" % roundi(craft.progress() * 100.0)
	else:
		_craft_progress.value = 0.0
		_craft_label.text = ""
	if _craft_button != null:
		_craft_button.disabled = craft.active or _update_recipe_error()

## True when the current recipe preview would fail. Kept separate so the craft
## button can also stay disabled while a craft is running.
func _update_recipe_error() -> bool:
	if _bag == null:
		return true
	var preview := Recipes.preview(_bag, _recipe, int(_quantity.value))
	return not bool(preview["ok"]) or not _bag.cursor_stack().is_empty()

func _use_selected() -> void:
	if _bag == null or _use_button.disabled:
		return
	var id := String(_bag.slot_at(_selected_slot).get("item", ""))
	var error := ""
	match Items.DEFINITIONS.get(id, {}).get("category", ""):
		"food":
			error = player.survival.recover("eat", _selected_slot)
			if error == "":
				player.play_sfx("eat", 0.8)
		"drink":
			error = player.survival.recover("drink", _selected_slot)
			if error == "":
				player.play_sfx("drink", 0.8)
		"container":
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

func show_message(text: String, kind := "info") -> void:
	_set_feedback(text, kind)

func _set_feedback(text: String, kind: String) -> void:
	_feedback.text = text
	_feedback.tooltip_text = text
	_feedback.add_theme_color_override("font_color", HudTheme.BAD if kind == "warning" else HudTheme.GOOD)
	if text != "":
		action_feedback.emit(text, kind)
