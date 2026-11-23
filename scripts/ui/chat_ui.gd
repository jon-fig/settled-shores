class_name ChatUi
extends Control
## Compact player chat entry. The UI validates only shape and length; delivery
## and cooldown rules stay in [SocialPipeline] so every speaker uses one path.

signal submitted(text: String)
signal opened
signal closed

const MAX_LENGTH := SocialPipeline.MAX_SPEECH_LENGTH
const PROMPT := "Say something to the village"
const HINT := "Enter — send     Esc — cancel"

var is_open := false
## Frame on which Escape last closed chat, so the same event cannot pause.
var last_closed_frame := -1

var _panel: PanelContainer
var _input_line: LineEdit
var _error: Label
var _hint: Label

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	visible = false

func open() -> void:
	if is_open:
		return
	is_open = true
	visible = true
	_error.text = ""
	if _input_line != null:
		_input_line.text = ""
		_input_line.grab_focus()
		_input_line.caret_column = 0
	opened.emit()

func close() -> void:
	if not is_open:
		return
	is_open = false
	last_closed_frame = Engine.get_process_frames()
	visible = false
	if _input_line != null:
		_input_line.release_focus()
		_input_line.text = ""
	closed.emit()

func show_error(message: String) -> void:
	if _error != null:
		_error.text = message
	if _input_line != null:
		_input_line.grab_focus()

func get_error_text() -> String:
	return _error.text if _error != null else ""

func get_input_text() -> String:
	return _input_line.text if _input_line != null else ""

func set_input_text(value: String) -> void:
	if _input_line == null:
		return
	_input_line.text = value
	_input_line.caret_column = value.length()

func _input(event: InputEvent) -> void:
	if not is_open or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

func _on_text_submitted(text: String) -> void:
	if not is_open:
		return
	var clean := text.strip_edges()
	if clean.is_empty():
		show_error("Message cannot be empty.")
		return
	if clean.length() > MAX_LENGTH:
		show_error("Message is too long (maximum %d characters)." % MAX_LENGTH)
		return
	_error.text = ""
	submitted.emit(clean)
	if is_open and _input_line != null:
		_input_line.grab_focus()

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.name = "ChatPanel"
	_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_panel.offset_left = -330.0
	_panel.offset_right = 330.0
	_panel.offset_top = -214.0
	_panel.offset_bottom = -128.0
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_DEEP, HudTheme.BORDER, 1, 6, 10))
	add_child(_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_panel.add_child(column)

	var header := Label.new()
	header.text = PROMPT
	header.add_theme_font_size_override("font_size", 12)
	header.add_theme_color_override("font_color", HudTheme.MUTED)
	column.add_child(header)

	_input_line = LineEdit.new()
	_input_line.name = "ChatInput"
	_input_line.max_length = MAX_LENGTH
	_input_line.placeholder_text = "Message…"
	_input_line.keep_editing_on_text_submit = true
	_input_line.custom_minimum_size = Vector2(0, 30)
	_input_line.add_theme_font_size_override("font_size", 16)
	_input_line.text_submitted.connect(_on_text_submitted)
	column.add_child(_input_line)

	_error = Label.new()
	_error.add_theme_font_size_override("font_size", 11)
	_error.add_theme_color_override("font_color", HudTheme.BAD)
	_error.text = ""
	column.add_child(_error)

	_hint = Label.new()
	_hint.text = HINT
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", HudTheme.MUTED)
	column.add_child(_hint)
