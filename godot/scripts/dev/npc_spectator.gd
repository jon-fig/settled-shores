class_name NpcSpectator
extends Node3D
## Developer spectator for watching villagers.
##
## Owns one [ThirdPersonCamera] and the lifecycle around it: choosing a target,
## restoring the player's camera, and surviving target removal, invalid IDs and
## world reloads. Only the followed villager's nametag presentation changes;
## behaviour, navigation and tasks continue exactly as they were.
##
## The camera itself is generic; only this controller knows about villagers.

var main: Node = null
var camera: ThirdPersonCamera = null
## Villager ID currently followed, or "" when the player camera is active.
var npc_id := ""

var _player_camera: Camera3D = null
var shuffle_enabled := false
var shuffle_seconds := 18.0
var _next_shuffle_msec := 0
var _shown_npc: Villager = null
var _visited: Array[String] = []

func _process(_delta: float) -> void:
	if shuffle_enabled and (not is_instance_valid(_shown_npc) or _shown_npc.is_dead
		or Time.get_ticks_msec() >= _next_shuffle_msec):
		advance_shuffle()

func start_shuffle(seconds := 18.0) -> Dictionary:
	if not is_finite(seconds) or seconds <= 0.0:
		return {"ok": false, "error": "shuffle seconds must be a positive finite number."}
	shuffle_seconds = seconds
	shuffle_enabled = true
	_visited.clear()
	return advance_shuffle()

func advance_shuffle() -> Dictionary:
	var manager := _manager()
	var candidates: Array[Villager] = []
	if manager != null:
		for npc: Villager in manager.npcs:
			if is_instance_valid(npc) and not npc.is_dead:
				candidates.append(npc)
	if candidates.is_empty():
		stop()
		return {"ok": false, "error": "no living villagers to spectate."}
	var remaining: Array[Villager] = []
	for npc: Villager in candidates:
		if not _visited.has(npc.npc_id):
			remaining.append(npc)
	if remaining.is_empty():
		_visited.clear()
		remaining = candidates.duplicate()
	var chosen := remaining[0]
	for npc: Villager in remaining:
		if npc.npc_id != npc_id:
			chosen = npc
			break
	# Prefer work within each round, but visit every living villager before
	# repeating so idle villagers are never permanently starved of screen time.
	for npc: Villager in remaining:
		if npc.npc_id != npc_id and not npc.tasks.current.is_empty() and npc.tasks.current.get("request", {}).get("action", "") != "rest":
			chosen = npc
			break
	var result := spectate(chosen.npc_id, true)
	_visited.append(chosen.npc_id)
	_next_shuffle_msec = Time.get_ticks_msec() + int(shuffle_seconds * 1000.0)
	return result

func _showcase(npc: Villager) -> void:
	if is_instance_valid(_shown_npc) and is_instance_valid(_shown_npc.model):
		_shown_npc.model.set_showcase_hidden(false)
	_shown_npc = npc
	if is_instance_valid(npc) and is_instance_valid(npc.model):
		npc.model.set_showcase_hidden(true)
	if is_instance_valid(main) and main.get("hud") != null:
		main.hud.set_spectated_npc(npc)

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
func spectate(target_id: String, keep_shuffle := false) -> Dictionary:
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
	if not keep_shuffle:
		shuffle_enabled = false
		_visited.clear()
	if is_spectating() and npc_id == villager.npc_id:
		return {"ok": true, "error": "", "npc_id": npc_id, "already": true}

	_detach_player_camera()
	npc_id = villager.npc_id
	_showcase(villager)
	camera.follow(villager, villager.world, npc_id)
	camera.input_enabled = not _ui_owns_input()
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
	shuffle_enabled = false
	_next_shuffle_msec = 0
	_visited.clear()
	_showcase(null)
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
		"shuffle": shuffle_enabled,
		"shuffle_seconds": shuffle_seconds,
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
		if shuffle_enabled:
			advance_shuffle()
		else:
			stop()

func _on_target_lost() -> void:
	if shuffle_enabled:
		advance_shuffle()
	else:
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
