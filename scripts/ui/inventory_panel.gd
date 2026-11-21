class_name InventoryPanel
extends CenterContainer

signal closed
signal rest_requested

var player: Player
var world: VoxelWorld
var _bag: ItemList
var _recipes: OptionButton
var _quantity: SpinBox
var _cost: Label
var _summary: Label
var _feedback: Label
var _mode: Button

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.065, 0.085, 0.085, 0.99)
	style.border_color = Color(0.33, 0.46, 0.40)
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)
	var margin := MarginContainer.new()
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	panel.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 9)
	margin.add_child(column)
	var title := Label.new()
	title.text = "Inventory & crafting"
	title.add_theme_font_size_override("font_size", 24)
	column.add_child(title)
	_summary = Label.new()
	column.add_child(_summary)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 18)
	column.add_child(columns)
	var left := VBoxContainer.new()
	columns.add_child(left)
	_bag = ItemList.new()
	_bag.custom_minimum_size = Vector2(280, 185)
	left.add_child(_bag)
	_button(left, "Equip / use selected", _use_selected)
	var right := VBoxContainer.new()
	right.custom_minimum_size.x = 255
	columns.add_child(right)
	var heading := Label.new()
	heading.text = "Craft a recipe"
	right.add_child(heading)
	_recipes = OptionButton.new()
	for id: String in Recipes.DEFINITIONS:
		_recipes.add_item(Items.label(id))
		_recipes.set_item_metadata(_recipes.item_count - 1, id)
	right.add_child(_recipes)
	_recipes.item_selected.connect(func(_index: int) -> void: _update_recipe())
	_cost = Label.new()
	right.add_child(_cost)
	var batch := HBoxContainer.new()
	right.add_child(batch)
	var label := Label.new()
	label.text = "Batches"
	batch.add_child(label)
	_quantity = SpinBox.new()
	_quantity.min_value = 1
	_quantity.max_value = Recipes.MAX_BATCH
	_quantity.value = 1
	_quantity.editable = true
	batch.add_child(_quantity)
	_quantity.value_changed.connect(func(_value: float) -> void: _update_recipe())
	_button(right, "Craft", _craft)

	var actions := HBoxContainer.new()
	column.add_child(actions)
	_button(actions, "Refill flask", _refill)
	_button(actions, "Rest", func() -> void: rest_requested.emit())
	_mode = _button(actions, "Switch mode", _switch_mode)
	_button(actions, "Close", close)
	_feedback = Label.new()
	column.add_child(_feedback)
	hide()

func _button(parent: Control, caption: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.pressed.connect(handler)
	parent.add_child(button)
	return button

func open(actor: Player, terrain: VoxelWorld) -> void:
	player = actor
	world = terrain
	_feedback.text = ""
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

func show_message(text: String) -> void:
	_feedback.text = text

func refresh() -> void:
	var inventory := player.survival.inventory
	var index := 0
	if not _bag.get_selected_items().is_empty():
		index = _bag.get_selected_items()[0]
	_bag.clear()
	for stack: Dictionary in inventory.stacks():
		var text := "%s  ×%d" % [Items.label(stack.item), stack.count]
		if stack.item == inventory.equipped:
			text += "   (equipped)"
		_bag.add_item(text)
		_bag.set_item_metadata(_bag.item_count - 1, stack.item)
	if _bag.item_count > 0:
		_bag.select(mini(index, _bag.item_count - 1))
	var n := player.survival.needs
	_summary.text = "%d/%d slots     Food %d     Water %d     Energy %d" % [
		_bag.item_count, inventory.capacity, roundi(n.satiety), roundi(n.hydration), roundi(n.energy)]
	_mode.text = "Switch to creative" if player.survival_mode else "Switch to survival"
	_update_recipe()

func _update_recipe() -> void:
	var id: String = _recipes.get_selected_metadata()
	var recipe: Dictionary = Recipes.DEFINITIONS[id]
	var batches := int(_quantity.value)
	var lines := PackedStringArray()
	for item: String in recipe.cost:
		lines.append("%d × %s" % [int(recipe.cost[item]) * batches, Items.label(item)])
	_cost.text = "\n".join(lines) + "\nMakes %d × %s" % [int(recipe["yield"]) * batches, Items.label(id)]

func _use_selected() -> void:
	var selected := _bag.get_selected_items()
	if selected.is_empty():
		return
	var id: String = _bag.get_item_metadata(selected[0])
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
				_feedback.text = "Use this material in a recipe."
				return
			error = player.survival.inventory.equip(id)
	_feedback.text = error if error != "" else success
	refresh()

func _craft() -> void:
	var id: String = _recipes.get_selected_metadata()
	var error := Recipes.craft(player.survival.inventory, id, int(_quantity.value))
	_feedback.text = error if error != "" else "Crafted %s." % Items.label(id)
	refresh()

func _refill() -> void:
	var error := HarvestAction.refill(world, player.survival.inventory, player.camera.global_position)
	_feedback.text = error if error != "" else "Flask filled."
	refresh()

func _switch_mode() -> void:
	player.set_survival_mode(not player.survival_mode)
	_feedback.text = "Hold left click to gather." if player.survival_mode else "Creative block editing enabled."
	refresh()
