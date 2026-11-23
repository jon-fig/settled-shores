class_name SpeechBubble
extends Node3D
## One lightweight, camera-facing world-space speech bubble.
##
## A bubble owns only two drawables: a softly tinted quad and a Label3D with a
## strong outline. It never participates in physics, navigation or interaction
## and is pooled by [SpeechBubbleLayer].

signal expired(bubble: SpeechBubble)

const VIEW_DISTANCE := 20.0
const MAX_LINES := 4
const LINE_CHARS := 30
const MAX_CHARACTERS := MAX_LINES * LINE_CHARS
const FADE_IN_SECONDS := 0.12
const FADE_OUT_SECONDS := 0.45
const RISE_HEIGHT := 0.05
const PANEL_ALPHA := 0.86
const TEXT_COLOR := Color(0.95, 0.96, 0.97)
const PANEL_COLOR := Color(0.035, 0.048, 0.050, PANEL_ALPHA)
const OUTLINE_COLOR := Color(0.02, 0.03, 0.035, 0.95)
## Approximate world width of one character at the chosen font size.
const CHARACTER_WIDTH := 0.081

var source_id := ""
var lifetime := 4.0

var _age := 0.0
var _active := false
var _anchor := Vector3.ZERO
var _label := Label3D.new()
var _panel := MeshInstance3D.new()
var _quad := QuadMesh.new()
var _material := StandardMaterial3D.new()

func _init() -> void:
	name = "SpeechBubble"
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_material.albedo_color = PANEL_COLOR
	_material.disable_receive_shadows = true
	_material.no_depth_test = true
	_quad.material = _material
	_quad.size = Vector2(1.0, 0.4)
	_panel.mesh = _quad
	_panel.position.z = -0.015
	_panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_panel)

	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 44
	_label.pixel_size = 0.0042
	_label.outline_size = 12
	_label.outline_modulate = OUTLINE_COLOR
	_label.modulate = TEXT_COLOR
	_label.no_depth_test = true
	_label.render_priority = 1
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_label)
	hide()

## Starts or replaces the bubble content at [param anchor]. Long text is wrapped
## to four compact lines and truncated with an ellipsis.
func show_message(text: String, anchor: Vector3, seconds := 0.0) -> void:
	var display := _compact(text)
	_label.text = display
	var lines := display.split("\n")
	var longest := 1
	for line: String in lines:
		longest = maxi(longest, line.length())
	var width := clampf(longest * CHARACTER_WIDTH + 0.30, 0.55, 3.35)
	var height := clampf(lines.size() * 0.215 + 0.22, 0.36, 1.02)
	_quad.size = Vector2(width, height)
	_anchor = anchor
	position = anchor
	_age = 0.0
	lifetime = seconds if seconds > 0.0 else clampf(2.6 + text.length() * 0.032, 3.2, 7.0)
	_active = true
	show()
	_apply_alpha(0.0)

## Keeps the bubble attached while the speaker moves.
func set_anchor(anchor: Vector3) -> void:
	_anchor = anchor
	position = anchor + Vector3.UP * RISE_HEIGHT * clampf(_age, 0.0, 1.0)

func stop() -> void:
	_active = false
	hide()

func is_active() -> bool:
	return _active

func get_display_text() -> String:
	return _label.text

## Advances fade and lifetime. Kept separate from [method _process] so tests can
## step the presentation without waiting in real time.
func tick(delta: float) -> void:
	if not _active:
		return
	_age += delta
	if _age >= lifetime:
		stop()
		expired.emit(self)
		return
	var alpha := 1.0
	if _age < FADE_IN_SECONDS:
		alpha = _age / FADE_IN_SECONDS
	elif _age > lifetime - FADE_OUT_SECONDS:
		alpha = clampf((lifetime - _age) / FADE_OUT_SECONDS, 0.0, 1.0)
	_apply_alpha(alpha)
	position = _anchor + Vector3.UP * RISE_HEIGHT * clampf(_age, 0.0, 1.0)

func _process(delta: float) -> void:
	tick(delta)

func _apply_alpha(alpha: float) -> void:
	_label.modulate.a = alpha
	_material.albedo_color = Color(PANEL_COLOR, PANEL_ALPHA * alpha)

static func _compact(text: String) -> String:
	var clean := text.strip_edges().replace("\r", " ").replace("\n", " ").replace("\t", " ")
	while clean.contains("  "):
		clean = clean.replace("  ", " ")
	if clean.length() > MAX_CHARACTERS:
		clean = clean.left(MAX_CHARACTERS - 1).strip_edges() + "…"
	var words := clean.split(" ", false)
	var lines: Array[String] = []
	var line := ""
	for word: String in words:
		if line == "":
			line = word
		elif line.length() + 1 + word.length() <= LINE_CHARS:
			line += " " + word
		else:
			lines.append(line)
			line = word
			if lines.size() == MAX_LINES:
				break
	if not line.is_empty() and lines.size() < MAX_LINES:
		lines.append(line)
	if lines.is_empty():
		return ""
	if words.size() > 0 and lines.size() == MAX_LINES:
		var consumed := 0
		for row: String in lines:
			consumed += row.split(" ", false).size()
		if consumed < words.size():
			var last := lines[MAX_LINES - 1]
			if last.length() > LINE_CHARS - 1:
				last = last.left(LINE_CHARS - 1).strip_edges()
			lines[MAX_LINES - 1] = last + "…"
	return "\n".join(lines)
