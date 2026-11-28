class_name NpcSpectator
extends Node3D
## Developer spectator for watching villagers.
##
## Owns one [ThirdPersonCamera] and the lifecycle around it: choosing a target,
## restoring the player's camera, and surviving target removal, invalid IDs and
## world reloads. It never touches the followed villager, so behaviour,
## navigation and tasks continue exactly as they were.
##
## The camera itself is generic; only this controller knows about villagers.

var main: Node = null
var camera: ThirdPersonCamera = null
## Villager ID currently followed, or "" when the player camera is active.
var npc_id := ""

var _player_camera: Camera3D = null

func setup(p_main: Node) -> void:
	main = p_main
	camera = ThirdPersonCamera.new()
	camera.name = "SpectatorCamera"
	camera.current = false
	camera.input_enabled = false
	camera.target_lost.connect(_on_target_lost)
	add_child(camera)
	_connect_manager()

func is_spectating() -> bool:
	return npc_id != "" and camera != null and is_instance_valid(camera) and camera.has_target()

## Starts following one villager. Returns {ok, error, npc_id, already}.
func spectate(target_id: String) -> Dictionary:
	var manager := _manager()
	if manager == null:
		return {"ok": false, "error": "no game session is running.", "npc_id": ""}
	var villager: Villager = manager.get_by_id(target_id)
	if villager == null:
		return {
			"ok": false,
			"error": "unknown villager \"%s\". Use npc_list to list IDs." % target_id,
			"npc_id": "",
		}
	if is_spectating() and npc_id == villager.npc_id:
		return {"ok": true, "error": "", "npc_id": npc_id, "already": true}

	_detach_player_camera()
	npc_id = villager.npc_id
	camera.follow(villager, villager.world, npc_id)
	camera.input_enabled = true
	camera.current = true
	var player := _player()
	if player != null:
		_player_camera = player.get_camera() if player.has_method("get_camera") else null
		if _player_camera != null:
			_player_camera.current = false
		# The player keeps standing where they were; only their input is frozen.
		player.set_controls_enabled(false)
	return {"ok": true, "error": "", "npc_id": npc_id}

## Returns control to the player camera. Safe to call at any time.
func stop() -> Dictionary:
	var was_active := npc_id != ""
	npc_id = ""
	if camera != null and is_instance_valid(camera):
		camera.release()
		camera.current = false
		camera.input_enabled = false
	_detach_player_camera()
	return {"ok": true, "error": "", "was_active": was_active}

## Console focus is not camera focus: mouse orbit is disabled while typing.
func set_input_enabled(enabled: bool) -> void:
	if camera != null and is_instance_valid(camera):
		camera.input_enabled = enabled and npc_id != ""

func orbit(yaw: float, pitch: float, distance := NAN) -> Dictionary:
	if not is_spectating():
		return {"ok": false, "error": "not spectating. Use spectate <npc_id>."}
	camera.set_orbit(yaw, pitch, distance)
	return {"ok": true, "error": ""}

func status() -> Dictionary:
	return {
		"active": is_spectating(),
		"npc_id": npc_id,
		"camera": camera.describe() if camera != null and is_instance_valid(camera) else {},
	}

## Called by the session owner before villagers are replaced.
func reset() -> void:
	stop()

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

func _connect_manager() -> void:
	var manager := _manager()
	if manager == null:
		return
	if not manager.npc_removed.is_connected(_on_npc_removed):
		manager.npc_removed.connect(_on_npc_removed)

func _on_npc_removed(removed_id: String) -> void:
	if removed_id == npc_id:
		stop()

func _on_target_lost() -> void:
	stop()

func _detach_player_camera() -> void:
	var player := _player()
	if player == null:
		_player_camera = null
		return
	var cam: Camera3D = player.get_camera() if player.has_method("get_camera") else null
	if cam != null and is_instance_valid(cam):
		cam.current = true
	# Restoring input is the session owner's decision when the console or a
	# dialogue still owns it, so only re-enable when nothing else has focus.
	if cam != null and not _ui_owns_input():
		player.set_controls_enabled(true)
	_player_camera = null

func _ui_owns_input() -> bool:
	if main == null:
		return false
	if main.get("dev_console") != null and main.dev_console.is_open:
		return true
	if main.get("dialogue") != null and main.dialogue.is_open:
		return true
	if main.get("chat") != null and main.chat.is_open:
		return true
	return false

func _manager() -> NpcManager:
	if main == null:
		return null
	var manager: NpcManager = main.npc_manager
	if manager == null or not is_instance_valid(manager):
		return null
	return manager

func _player() -> Player:
	if main == null:
		return null
	var player: Player = main.player
	if player == null or not is_instance_valid(player):
		return null
	return player
