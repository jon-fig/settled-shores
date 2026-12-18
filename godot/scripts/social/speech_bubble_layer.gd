class_name SpeechBubbleLayer
extends Node3D
## Bounded presentation layer for the unified speech events.
##
## The layer only listens to [WorldEventBus]. It never creates events, changes a
## task or owns dialogue; deterministic NPCs, the player and a future controller
## all reach it through the same event stream. Bubbles are pooled and anchored to
## their live actor, and are retired when the actor leaves or the message expires.

const MAX_ACTIVE_BUBBLES := 8
const PLAYER_ID := SocialPipeline.PLAYER_ID

var manager: NpcManager = null
var player: Player = null

var _active: Dictionary = {}
var _actors: Dictionary = {}
var _pool: Array[SpeechBubble] = []
var _camera: Camera3D = null

func setup(p_manager: NpcManager, p_player: Player) -> void:
	manager = p_manager
	player = p_player
	if manager == null:
		return
	if manager.events.published.is_connected(_on_event_published):
		manager.events.published.disconnect(_on_event_published)
	manager.events.published.connect(_on_event_published)

func _exit_tree() -> void:
	if manager != null and manager.events.published.is_connected(_on_event_published):
		manager.events.published.disconnect(_on_event_published)
	for bubble: SpeechBubble in _active.values():
		if is_instance_valid(bubble):
			bubble.queue_free()
	_active.clear()
	_actors.clear()
	for bubble: SpeechBubble in _pool:
		if is_instance_valid(bubble):
			bubble.queue_free()
	_pool.clear()

func active_count() -> int:
	return _active.size()

func has_bubble(source_id: String) -> bool:
	var bubble: SpeechBubble = _active.get(source_id)
	return bubble != null and is_instance_valid(bubble) and bubble.is_active()

func get_bubble_text(source_id: String) -> String:
	var bubble: SpeechBubble = _active.get(source_id)
	return bubble.get_display_text() if bubble != null and is_instance_valid(bubble) else ""

func is_bubble_visible(source_id: String) -> bool:
	var bubble: SpeechBubble = _active.get(source_id)
	return bubble != null and is_instance_valid(bubble) and bubble.visible

func get_active_sources() -> Array[String]:
	var sources: Array[String] = []
	for source_id: String in _active.keys():
		sources.append(source_id)
	return sources

## Test and diagnostic hook: advances every live bubble by real seconds.
func advance(delta: float) -> void:
	for source_id: String in _active.keys():
		var bubble: SpeechBubble = _active[source_id]
		if is_instance_valid(bubble):
			bubble.tick(delta)
			if not bubble.is_active():
				_retire(source_id, false)

func _on_event_published(event: Dictionary) -> void:
	if String(event.get("type", "")) != WorldEvent.TYPE_SPEECH:
		return
	var source_id := String(event.get("source", ""))
	var actor := _actor_for(source_id)
	if actor == null:
		return
	var text := String(event.get("text", ""))
	if text.strip_edges().is_empty():
		return
	# Resolve once at publication time. Store only the instance ID so a freed
	# actor cannot become an invalid object reference in the frame loop, and the
	# per-frame presentation loop never scans the NPC roster.
	_actors[source_id] = actor.get_instance_id()
	var bubble := _acquire(source_id)
	bubble.show_message(text, _anchor_for(source_id, actor))
	bubble.source_id = source_id
	# Retire the oldest other speaker rather than growing without bound.
	while _active.size() > MAX_ACTIVE_BUBBLES:
		var oldest := String(_active.keys()[0])
		if oldest == source_id and _active.size() > 1:
			oldest = String(_active.keys()[1])
		_retire(oldest, true)

func _process(_delta: float) -> void:
	_camera = get_viewport().get_camera_3d() if is_inside_tree() else null
	var has_eye := _camera != null and is_instance_valid(_camera)
	var eye := _camera.global_position if has_eye else Vector3.ZERO
	for source_id: String in _active.keys():
		var actor := _cached_actor(source_id)
		if actor == null:
			_retire(source_id, true)
			continue
		var bubble: SpeechBubble = _active[source_id]
		if not is_instance_valid(bubble):
			_active.erase(source_id)
			continue
		bubble.set_anchor(_anchor_for(source_id, actor))
		if has_eye:
			bubble.visible = bubble.is_active() and eye.distance_to(bubble.position) <= SpeechBubble.VIEW_DISTANCE
		else:
			bubble.visible = bubble.is_active()

func _actor_for(source_id: String) -> Node3D:
	if manager == null or source_id.is_empty():
		return null
	var actor: Node3D = manager.speech_actor(source_id)
	if actor == null or not is_instance_valid(actor) or actor.is_queued_for_deletion():
		return null
	if not actor.is_inside_tree():
		return null
	return actor

## Presentation-only lookup. Never searches the NPC roster after publication.
func _cached_actor(source_id: String) -> Node3D:
	var instance_id: int = int(_actors.get(source_id, 0))
	if instance_id == 0:
		return null
	var object: Object = instance_from_id(instance_id)
	if object == null or not object is Node3D:
		_actors.erase(source_id)
		return null
	var actor := object as Node3D
	if actor.is_queued_for_deletion() or not actor.is_inside_tree():
		_actors.erase(source_id)
		return null
	return actor

func _anchor_for(source_id: String, actor: Node3D) -> Vector3:
	if source_id == PLAYER_ID:
		# First person has no visible body, so lift the bubble above the head and
		# tuck it behind the camera. A later third-person model can keep the same
		# event flow and only needs this anchor adjusted.
		return actor.global_position + Vector3.UP * 2.25 + actor.global_basis.z * 1.45
	return actor.get_world_position() + Vector3.UP * 2.20

func _acquire(source_id: String) -> SpeechBubble:
	var existing: SpeechBubble = _active.get(source_id)
	if existing != null and is_instance_valid(existing):
		return existing
	var bubble: SpeechBubble = _pool.pop_back() if not _pool.is_empty() else SpeechBubble.new()
	if bubble.get_parent() == null:
		add_child(bubble)
		bubble.expired.connect(_on_bubble_expired)
	_active[source_id] = bubble
	return bubble

func _retire(source_id: String, hide_bubble: bool) -> void:
	var bubble: SpeechBubble = _active.get(source_id)
	_active.erase(source_id)
	_actors.erase(source_id)
	if bubble == null or not is_instance_valid(bubble):
		return
	if hide_bubble:
		bubble.stop()
	if not _pool.has(bubble):
		_pool.append(bubble)

func _on_bubble_expired(bubble: SpeechBubble) -> void:
	var source_id := ""
	for key: String in _active.keys():
		if _active[key] == bubble:
			source_id = key
			break
	if source_id != "":
		_retire(source_id, false)
