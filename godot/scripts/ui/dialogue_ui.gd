class_name DialogueUi
extends Control
## Minimal villager dialogue window.
##
## It only displays text supplied by the caller, so a future scripted or LLM
## dialogue controller can replace the content without touching this UI. The
## panel is keyboard-only: E or Escape dismisses it, and the player is frozen
## while it is open.

signal closed
signal opened(speaker_id: String, speaker_name: String)
signal order_requested(choice: String)
## Opens the two-inventory exchange; it does not replace this conversation.
signal trade_requested

const HINT_TEXT := "E or Esc — close"

var is_open := false
var speaker_id := ""
var speaker_name := ""

var _panel: PanelContainer
var _name_label: Label
var _text_label: Label

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	visible = false

func open(p_speaker_id: String, p_speaker_name: String, text: String) -> void:
	speaker_id = p_speaker_id
	speaker_name = p_speaker_name
	if _name_label != null:
		_name_label.text = p_speaker_name
	if _text_label != null:
		_text_label.text = text
	is_open = true
	visible = true
	opened.emit(speaker_id, speaker_name)

## Lets an external controller replace the current line (future LLM hook).
func set_text(text: String) -> void:
	if _text_label != null:
		_text_label.text = text

func close() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	speaker_id = ""
	speaker_name = ""
	closed.emit()

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.name = "DialoguePanel"
	_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_panel.offset_left = -380.0
	_panel.offset_right = 380.0
	_panel.offset_top = -340.0
	_panel.offset_bottom = -150.0
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.08, 0.92)
	style.set_border_width_all(1)
	style.border_color = Color(0.75, 0.68, 0.45, 0.7)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(16)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_name_label = Label.new()
	_name_label.add_theme_font_size_override("font_size", 20)
	_name_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.52))
	column.add_child(_name_label)

	_text_label = Label.new()
	_text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text_label.custom_minimum_size = Vector2(0, 48)
	_text_label.add_theme_font_size_override("font_size", 16)
	_text_label.add_theme_color_override("font_color", Color(0.94, 0.95, 0.97))
	column.add_child(_text_label)

	var actions := HBoxContainer.new()
	column.add_child(actions)
	for choice: String in ["Gather logs", "Mine stone", "Take log", "Give berries", "Cancel task"]:
		var button := Button.new()
		button.text = choice
		button.pressed.connect(func() -> void: order_requested.emit(choice))
		actions.add_child(button)
	var trade := Button.new()
	trade.text = "Trade items…"
	trade.tooltip_text = "Inspect both inventories and exchange items"
	trade.pressed.connect(func() -> void: trade_requested.emit())
	actions.add_child(trade)

	var hint := Label.new()
	hint.text = HINT_TEXT
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(0.62, 0.66, 0.72))
	column.add_child(hint)
