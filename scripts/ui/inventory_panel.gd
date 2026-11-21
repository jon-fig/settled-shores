class_name InventoryPanel
extends CenterContainer
## Player bag, crafting, supplies and mode switch.
##
## The panel is a view over the existing Inventory/Recipes APIs. Craft
## validation stays in Recipes.craft(); this file only previews results and
## reports the returned error string.

signal closed
signal rest_requested
signal action_feedback(text: String, kind: String)

var player: Player
var world: VoxelWorld

var _bag: ItemList
var _recipes: ItemList
var _quantity: SpinBox
var _cost: RichTextLabel
var _summary: Label
var _feedback: Label
var _detail_icon: ItemIcon
var _detail_name: Label
var _detail_meta: Label
var _equipped_label: Label
var _mode: Button
var _use_button: Button
var _craft_button: Button
var _hotbar_slot: OptionButton
var _assign_button: Button
var _selected_item := ""

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = HudTheme.make_theme()
	_build()
	hide()

func _build() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", HudTheme.panel_style(
		Color(0.045, 0.060, 0.062, 0.985), HudTheme.BORDER, 2, 8, 18
	))
	add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 9)
	panel.add_child(column)

	var title := Label.new()
	title.text = "Inventory & crafting"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", HudTheme.ACCENT)
	column.add_child(title)

	_summary = Label.new()
	_summary.add_theme_font_size_override("font_size", 12)
	_summary.add_theme_color_override("font_color", HudTheme.MUTED)
	column.add_child(_summary)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 20)
	column.add_child(columns)

	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 336
	left.add_theme_constant_override("separation", 7)
	columns.add_child(left)
	left.add_child(_section_label("BAG"))
	_bag = ItemList.new()
	_bag.custom_minimum_size = Vector2(336, 198)
	_bag.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_bag.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_DEEP, HudTheme.BORDER_SOFT, 1, 5, 5))
	_bag.add_theme_stylebox_override("focus", HudTheme.panel_style(Color(0, 0, 0, 0), HudTheme.ACCENT_DIM, 1, 5, 5))
	left.add_child(_bag)
	_bag.item_selected.connect(func(_index: int) -> void: _refresh_detail())
	_bag.item_activated.connect(func(_index: int) -> void: _use_selected())

	var detail := PanelContainer.new()
	detail.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_SOFT, HudTheme.BORDER_SOFT, 1, 5, 8))
	left.add_child(detail)
	var detail_row := HBoxContainer.new()
	detail_row.add_theme_constant_override("separation", 10)
	detail.add_child(detail_row)
	_detail_icon = ItemIcon.new()
	_detail_icon.custom_minimum_size = Vector2(42, 42)
	detail_row.add_child(_detail_icon)
	var detail_text := VBoxContainer.new()
	detail_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_text.add_theme_constant_override("separation", 0)
	detail_row.add_child(detail_text)
	_detail_name = Label.new()
	_detail_name.add_theme_font_size_override("font_size", 16)
	detail_text.add_child(_detail_name)
	_detail_meta = Label.new()
	_detail_meta.add_theme_font_size_override("font_size", 12)
	_detail_meta.add_theme_color_override("font_color", HudTheme.MUTED)
	_detail_meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_text.add_child(_detail_meta)

	_use_button = _button(left, "Equip / use selected", _use_selected)
	var assignment := HBoxContainer.new()
	left.add_child(assignment)
	_hotbar_slot = OptionButton.new()
	for index in range(Hud.HOTBAR_SLOT_COUNT):
		_hotbar_slot.add_item("Slot %d" % (index + 1))
	assignment.add_child(_hotbar_slot)
	_assign_button = _button(assignment, "Assign to hotbar", _assign_hotbar)
	_button(assignment, "Clear slot", _clear_hotbar)
	_equipped_label = Label.new()
	_equipped_label.add_theme_font_size_override("font_size", 12)
	_equipped_label.add_theme_color_override("font_color", HudTheme.ACCENT)
	left.add_child(_equipped_label)

	var right := VBoxContainer.new()
	right.custom_minimum_size.x = 324
	right.add_theme_constant_override("separation", 7)
	columns.add_child(right)
	right.add_child(_section_label("CRAFT"))
	_recipes = ItemList.new()
	_recipes.custom_minimum_size = Vector2(324, 176)
	_recipes.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_DEEP, HudTheme.BORDER_SOFT, 1, 5, 5))
	_recipes.add_theme_stylebox_override("focus", HudTheme.panel_style(Color(0, 0, 0, 0), HudTheme.ACCENT_DIM, 1, 5, 5))
	right.add_child(_recipes)
	_recipes.item_selected.connect(func(_index: int) -> void: _update_recipe())

	_cost = RichTextLabel.new()
	_cost.bbcode_enabled = true
	_cost.fit_content = true
	_cost.scroll_active = false
	_cost.custom_minimum_size = Vector2(0, 68)
	_cost.add_theme_font_size_override("normal_font_size", 12)
	right.add_child(_cost)

	var batch := HBoxContainer.new()
	batch.add_theme_constant_override("separation", 8)
	right.add_child(batch)
	var batch_label := Label.new()
	batch_label.text = "Batches"
	batch_label.add_theme_font_size_override("font_size", 12)
	batch_label.add_theme_color_override("font_color", HudTheme.MUTED)
	batch.add_child(batch_label)
	_quantity = SpinBox.new()
	_quantity.min_value = 1
	_quantity.max_value = Recipes.MAX_BATCH
	_quantity.value = 1
	_quantity.editable = true
	batch.add_child(_quantity)
	_quantity.value_changed.connect(func(_value: float) -> void:
		_rebuild_recipes()
		_update_recipe())
	_craft_button = _button(right, "Craft", _craft)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 7)
	column.add_child(actions)
	_button(actions, "Refill flask", _refill)
	_button(actions, "Rest", func() -> void: rest_requested.emit())
	_mode = _button(actions, "Switch mode", _switch_mode)
	_button(actions, "Close", close)

	_feedback = Label.new()
	_feedback.add_theme_font_size_override("font_size", 13)
	_feedback.custom_minimum_size = Vector2(0, 18)
	column.add_child(_feedback)

func _section_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", HudTheme.MUTED)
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
	_selected_item = ""
	_set_feedback("", "info")
	refresh()
	show()
	_bag.grab_focus()

func close() -> void:
	if visible:
		hide()
		player = null
		world = null
		closed.emit()

func _input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("inventory") or event.is_action_pressed("release_mouse")):
		close()
		get_viewport().set_input_as_handled()

func show_message(text: String, kind := "info") -> void:
	_set_feedback(text, kind)

func refresh() -> void:
	if player == null:
		return
	var inventory := player.survival.inventory
	var selected := _selected_item
	if not _bag.get_selected_items().is_empty():
		selected = String(_bag.get_item_metadata(_bag.get_selected_items()[0]))
	_selected_item = selected
	var selected_index := -1
	_bag.clear()
	for stack: Dictionary in inventory.stacks():
		var id := String(stack.item)
		var text := "%s   ×%d" % [Items.label(id), int(stack.count)]
		if id == inventory.equipped:
			text = "●  " + text
		_bag.add_item(text)
		_bag.set_item_metadata(_bag.item_count - 1, id)
		_bag.set_item_custom_fg_color(
			_bag.item_count - 1,
			HudTheme.ACCENT if id == inventory.equipped else HudTheme.TEXT
		)
		if id == selected:
			selected_index = _bag.item_count - 1
	if _bag.item_count > 0:
		_bag.select(maxi(0, selected_index))
	var needs: Dictionary = player.survival.needs
	_summary.text = "BAG  %d / %d slots    ·    Food %d    Water %d    Energy %d    ·    I / Esc closes" % [
		_bag.item_count,
		inventory.capacity,
		roundi(needs.satiety),
		roundi(needs.hydration),
		roundi(needs.energy),
	]
	_mode.text = "Switch to creative" if player.survival_mode else "Switch to survival"
	_equipped_label.text = (
		"Equipped tool: %s" % Items.label(inventory.equipped)
		if inventory.equipped != ""
		else "Equipped tool: bare hands"
	)
	_refresh_slot_labels()
	_refresh_detail()
	_rebuild_recipes()

func _refresh_detail() -> void:
	if player == null or _bag == null:
		return
	var id := ""
	var selected := _bag.get_selected_items()
	if not selected.is_empty():
		id = String(_bag.get_item_metadata(selected[0]))
	_selected_item = id
	if id == "":
		_detail_icon.clear_icon()
		_detail_name.text = "No item selected"
		_detail_meta.text = "Gather resources, then choose a material to inspect it."
		_assign_button.disabled = true
		_use_button.disabled = true
		_use_button.text = "Equip / use selected"
		return
	_assign_button.disabled = false
	var inventory := player.survival.inventory
	var count := inventory.count(id)
	var definition: Dictionary = Items.DEFINITIONS.get(id, {})
	var category := String(definition.get("category", "material"))
	_detail_icon.show_item(id)
	_detail_name.text = Items.label(id)
	var meta := "%s   ·   %d in bag" % [category.capitalize(), count]
	if id == inventory.equipped:
		meta += "   ·   equipped"
	if Items.placeable_block(id) != Blocks.AIR:
		meta += "   ·   place with right click"
	if category == "material":
		meta += "   ·   use it in a recipe"
	elif category == "tool":
		meta += "   ·   speeds up matching harvests"
	elif category == "food" or category == "drink":
		meta += "   ·   restores a survival reserve"
	_detail_meta.text = meta
	_use_button.disabled = category in ["material", "block"]
	_use_button.text = _use_label(id, category)

func _assign_hotbar() -> void:
	if player == null or _selected_item == "":
		return
	for slot: int in player.hotbar_assignments.keys():
		if player.hotbar_assignments[slot] == _selected_item:
			player.hotbar_assignments.erase(slot)
	player.hotbar_assignments[_hotbar_slot.selected] = _selected_item
	player.hud.refresh_hotbar()
	_refresh_slot_labels()
	_set_feedback("%s assigned to slot %d." % [Items.label(_selected_item), _hotbar_slot.selected + 1], "success")

func _clear_hotbar() -> void:
	if player == null or not player.hotbar_assignments.erase(_hotbar_slot.selected):
		return
	player.hud.refresh_hotbar()
	_refresh_slot_labels()
	_set_feedback("Slot %d now fills automatically." % (_hotbar_slot.selected + 1), "success")

func _refresh_slot_labels() -> void:
	for index in range(Hud.HOTBAR_SLOT_COUNT):
		var id := String(player.hotbar_assignments.get(index, ""))
		var caption := "Slot %d" % (index + 1)
		_hotbar_slot.set_item_text(index, caption if id == "" else "%s · %s" % [caption, Items.label(id)])

func _use_label(id: String, category: String) -> String:
	if Items.placeable_block(id) != Blocks.AIR:
		return "Select a hotbar slot to place"
	if category == "tool":
		return "Unequip selected tool" if player != null and player.survival.inventory.equipped == id else "Equip selected tool"
	match id:
		"food":
			return "Eat selected berries"
		"water":
			return "Drink selected flask"
		"empty_flask":
			return "Refill selected flask"
		_:
			return "Use selected"

func _rebuild_recipes() -> void:
	if player == null or _recipes == null:
		return
	var inventory := player.survival.inventory
	var previous := ""
	var selected := _recipes.get_selected_items()
	if not selected.is_empty():
		previous = String(_recipes.get_item_metadata(selected[0]))
	var batches := int(_quantity.value) if _quantity != null else 1
	_recipes.clear()
	var select_index := -1
	for id: String in Recipes.DEFINITIONS:
		var preview := Recipes.preview(inventory, id, batches)
		var status := "craftable"
		if not bool(preview.ok):
			status = _preview_status(preview)
		_recipes.add_item("%s   —   %s" % [Items.label(id), status])
		var row := _recipes.item_count - 1
		_recipes.set_item_metadata(row, id)
		_recipes.set_item_custom_fg_color(
			row,
			HudTheme.GOOD if bool(preview.ok) else HudTheme.MUTED
		)
		if id == previous:
			select_index = row
	if _recipes.item_count > 0:
		_recipes.select(maxi(0, select_index))
	_update_recipe()

func _preview_status(preview: Dictionary) -> String:
	var missing: Dictionary = preview.get("missing", {})
	if not missing.is_empty():
		var parts := PackedStringArray()
		for id: String in missing:
			parts.append("%d × %s" % [int(missing[id]), Items.label(id)])
		return "missing " + ", ".join(parts)
	return String(preview.get("error", "unavailable")).to_lower()

func _update_recipe() -> void:
	if player == null or _recipes == null:
		return
	var selected := _recipes.get_selected_items()
	if selected.is_empty():
		_cost.text = ""
		if _craft_button != null:
			_craft_button.disabled = true
		return
	var id := String(_recipes.get_item_metadata(selected[0]))
	if not Recipes.DEFINITIONS.has(id):
		return
	var recipe: Dictionary = Recipes.DEFINITIONS[id]
	var batches := int(_quantity.value) if _quantity != null else 1
	var preview := Recipes.preview(player.survival.inventory, id, batches)
	var lines := PackedStringArray()
	for item: String in recipe.cost:
		var required := int(recipe.cost[item]) * batches
		var have := player.survival.inventory.count(item)
		var color := "#9be89b" if have >= required else "#ff8a7a"
		lines.append("[color=%s]%s   %d / %d[/color]" % [color, Items.label(item), have, required])
	lines.append("[color=#f2d679]Makes %d × %s[/color]" % [int(recipe["yield"]) * batches, Items.label(id)])
	if not bool(preview.ok):
		lines.append("[color=#ff8a7a]%s[/color]" % _preview_status(preview).capitalize())
	_cost.text = "\n".join(lines)
	if _craft_button != null:
		_craft_button.disabled = not bool(preview.ok)
		_craft_button.tooltip_text = "" if bool(preview.ok) else _preview_status(preview)

func _use_selected() -> void:
	if player == null:
		return
	var selected := _bag.get_selected_items()
	if selected.is_empty():
		return
	var id := String(_bag.get_item_metadata(selected[0]))
	var error: String
	var success := "Equipped %s." % Items.label(id)
	match id:
		"food":
			error = player.survival.recover("eat")
			success = "Ate wild berries."
		"water":
			error = player.survival.recover("drink")
			success = "Drank water. Empty flask returned to bag."
		"empty_flask":
			error = HarvestAction.refill(world, player.survival.inventory, player.camera.global_position)
			success = "Flask filled."
		_:
			if not Items.is_equippable(id):
				_set_feedback("Use this material in a recipe.", "warning")
				return
			if player.survival.inventory.equipped == id:
				error = player.survival.inventory.equip("")
				success = "Unequipped %s." % Items.label(id)
			else:
				player.building_tool.selected_survival_item = ""
				error = player.survival.inventory.equip(id)
	_set_feedback(error if error != "" else success, "warning" if error != "" else "success")
	refresh()

func _craft() -> void:
	if player == null or _recipes == null:
		return
	var selected := _recipes.get_selected_items()
	if selected.is_empty():
		_set_feedback("Choose a recipe first.", "warning")
		return
	var id := String(_recipes.get_item_metadata(selected[0]))
	var error := Recipes.craft(player.survival.inventory, id, int(_quantity.value))
	_set_feedback(error if error != "" else "Crafted %d × %s." % [int(Recipes.DEFINITIONS[id]["yield"]) * int(_quantity.value), Items.label(id)], "warning" if error != "" else "success")
	refresh()

func _refill() -> void:
	if player == null:
		return
	var error := HarvestAction.refill(world, player.survival.inventory, player.camera.global_position)
	_set_feedback(error if error != "" else "Flask filled.", "warning" if error != "" else "success")
	refresh()

func _switch_mode() -> void:
	if player == null:
		return
	player.set_survival_mode(not player.survival_mode)
	_set_feedback("Hold left click to gather." if player.survival_mode else "Creative block editing enabled.", "success")
	refresh()

func _set_feedback(text: String, kind := "info") -> void:
	if _feedback == null:
		return
	_feedback.text = text
	var color := HudTheme.TEXT
	match kind:
		"success":
			color = HudTheme.GOOD
		"warning", "error":
			color = HudTheme.BAD
	_feedback.add_theme_color_override("font_color", color)
	if text != "":
		action_feedback.emit(text, kind)
