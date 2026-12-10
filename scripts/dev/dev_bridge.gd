class_name DevBridge
extends Node
## Localhost-only developer bridge for external coding agents.
##
## Off by default. When a developer explicitly enables it, a newline-delimited
## JSON socket on 127.0.0.1 accepts one request per line and answers with one
## JSON object per line. Every request needs the session token that was minted
## when the bridge started, and every command must be in [constant ALLOWED_COMMANDS]
## and is then executed by the same [DevConsole] handlers the in-game console
## uses. There is no expression evaluation, no shell and no arbitrary GDScript.
##
## Nothing here is written to a world save: the bridge, the token and manual NPC
## control are session state that disappears on quit or reload.

signal started(port: int)
signal stopped

const DEFAULT_PORT := 9080
const MIN_PORT := 1024
const MAX_PORT := 65535
## A request larger than this is refused instead of buffered indefinitely.
const MAX_LINE_BYTES := 8192
const MAX_CONNECTIONS := 2
## An idle socket is dropped so an abandoned agent cannot hold a slot forever.
const IDLE_TIMEOUT := 120.0
const PROTOCOL_VERSION := 1
## The token lives inside the ignored `.godot/` cache, never in the repository.
const TOKEN_PATH := "res://.godot/dev_bridge_token"
const SCREENSHOT_DIR := DevApi.SCREENSHOT_DIR

## Console commands an external agent may run. Anything else — including future
## console commands — is refused until it is added here on purpose.
const ALLOWED_COMMANDS := [
	"farm_info", "farm_stats", "crop_list", "sim_speed", "time_advance",
	"pos", "chunks", "seed", "biome_map", "boats", "water_info", "water_stats",
	"water_cell", "edit_stats", "profile", "fps", "sleep", "speech", "say",
	"nav_stats", "npc_list", "npcs", "npc_info", "npc_status", "npc_actions", "npc_action",
	"npc_cancel", "npc_control", "npc_controller", "npc_llm_info", "npc_llm_stats",
	"npc_llm_pause", "npc_llm_resume", "spectate", "spectate_orbit", "screenshot",
	"time", "fly", "coords", "tp", "unstuck", "spawn",
]

var enabled := false
var port := DEFAULT_PORT
var token := ""
var session_id := ""
var api: DevApi = null

var _server: TCPServer = null
var _peers: Array[Dictionary] = []

func setup(p_api: DevApi) -> void:
	api = p_api

## Starts the listener. Returns {ok, error, port, token, session}.
func start(requested_port := DEFAULT_PORT) -> Dictionary:
	if enabled:
		return {"ok": true, "error": "", "port": port, "token": token, "session": session_id, "already": true}
	if api == null:
		return {"ok": false, "error": "the developer API is unavailable."}
	if requested_port < MIN_PORT or requested_port > MAX_PORT:
		return {"ok": false, "error": "port must be between %d and %d." % [MIN_PORT, MAX_PORT]}

	var server := TCPServer.new()
	var status := server.listen(requested_port, "127.0.0.1")
	if status != OK:
		return {
			"ok": false,
			"error": "could not listen on 127.0.0.1:%d (%s). Another instance may be running." % [
				requested_port, error_string(status),
			],
		}
	_server = server
	port = requested_port
	token = _mint_token()
	session_id = token.substr(0, 6)
	_peers.clear()
	enabled = true
	_write_token()
	print("[dev bridge] listening on 127.0.0.1:%d  token=%s  session=%s" % [port, token, session_id])
	started.emit(port)
	return {"ok": true, "error": "", "port": port, "token": token, "session": session_id}

func stop() -> Dictionary:
	var was_enabled := enabled
	for entry: Dictionary in _peers:
		var peer: StreamPeerTCP = entry["peer"]
		if peer != null:
			peer.disconnect_from_host()
	_peers.clear()
	if _server != null:
		_server.stop()
		_server = null
	enabled = false
	port = DEFAULT_PORT
	token = ""
	session_id = ""
	_remove_token()
	if was_enabled:
		stopped.emit()
	return {"ok": true, "error": "", "was_enabled": was_enabled}

func status() -> Dictionary:
	return {
		"enabled": enabled,
		"port": port if enabled else 0,
		"host": "127.0.0.1" if enabled else "",
		"session": session_id,
		"protocol": PROTOCOL_VERSION,
		"connections": _peers.size(),
		"commands": ALLOWED_COMMANDS.size(),
		"token_path": ProjectSettings.globalize_path(TOKEN_PATH) if enabled else "",
	}

# ---------------------------------------------------------------------------
# Request handling (pure; also used by the tests)
# ---------------------------------------------------------------------------

## Validates one decoded request and runs it. Always returns a JSON-safe object.
func handle_request(request: Variant) -> Dictionary:
	if not enabled:
		return {"ok": false, "error": "the developer bridge is disabled."}
	if typeof(request) != TYPE_DICTIONARY:
		return {"ok": false, "error": "request must be a JSON object."}
	var message: Dictionary = request
	if not _token_matches(String(message.get("token", ""))):
		return {"ok": false, "error": "unauthorized."}

	var op := String(message.get("op", "")).to_lower()
	if op == "ping":
		return {"ok": true, "pong": true, "protocol": PROTOCOL_VERSION, "session": session_id}
	if op == "status":
		return {"ok": true, "bridge": status(), "game": game_status()}
	if op == "screenshot":
		var shot: Dictionary = api.screenshot(String(message.get("path", "")))
		return shot

	var line := String(message.get("command", "")).strip_edges()
	if line == "":
		return {"ok": false, "error": "expected a \"command\" string or a supported \"op\"."}
	var name := line.trim_prefix("/").split(" ", false)[0].to_lower() if not line.is_empty() else ""
	if not ALLOWED_COMMANDS.has(name):
		return {"ok": false, "error": "\"%s\" is not an allowlisted developer command." % name}
	var result: Dictionary = api.execute(line)
	result["request_id"] = String(message.get("request_id", ""))
	return result

## Read-only snapshot shared by the CLI's status and wait commands.
func game_status() -> Dictionary:
	if api == null:
		return {}
	var report: Dictionary = api.npc_list()
	var spectator: NpcSpectator = api._spectator()
	return {
		"playing": api.main != null and api.main.has_method("is_playing") and bool(api.main.is_playing()),
		"villagers": report.get("villagers", []),
		"spectator": spectator.status() if spectator != null else {"active": false},
		"manual_control": api.manual.controlled_ids(),
	}

# ---------------------------------------------------------------------------
# Socket pump
# ---------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if not enabled or _server == null:
		return
	while _server.is_connection_available() and _peers.size() < MAX_CONNECTIONS:
		var peer := _server.take_connection()
		if peer == null:
			continue
		_peers.append({"peer": peer, "buffer": PackedByteArray(), "idle": 0.0})

	var now := float(Time.get_ticks_msec()) / 1000.0
	var stale: Array[Dictionary] = []
	for entry: Dictionary in _peers:
		_pump(entry, now)
		if float(entry.get("last_seen", now)) + IDLE_TIMEOUT < now:
			stale.append(entry)
		elif bool(entry.get("closed", false)):
			stale.append(entry)
	for entry: Dictionary in stale:
		_peers.erase(entry)

func _pump(entry: Dictionary, now: float) -> void:
	var peer: StreamPeerTCP = entry["peer"]
	peer.poll()
	var status := peer.get_status()
	if status != StreamPeerTCP.STATUS_CONNECTED:
		entry["closed"] = true
		return
	var available := peer.get_available_bytes()
	if available > 0:
		var chunk := peer.get_partial_data(available)
		if int(chunk[0]) != OK:
			entry["closed"] = true
			return
		var buffer: PackedByteArray = entry["buffer"]
		buffer.append_array(chunk[1])
		entry["buffer"] = buffer
		entry["last_seen"] = now

	var bytes: PackedByteArray = entry["buffer"]
	var newline := bytes.find(10)
	while newline >= 0:
		var line := bytes.slice(0, newline).get_string_from_utf8().strip_edges()
		bytes = bytes.slice(newline + 1)
		entry["buffer"] = bytes
		if line != "":
			_respond(peer, line)
		newline = bytes.find(10)
	if bytes.size() > MAX_LINE_BYTES:
		_send(peer, {"ok": false, "error": "request exceeds %d bytes." % MAX_LINE_BYTES})
		entry["closed"] = true

func _respond(peer: StreamPeerTCP, line: String) -> void:
	if line.length() > MAX_LINE_BYTES:
		_send(peer, {"ok": false, "error": "request exceeds %d bytes." % MAX_LINE_BYTES})
		return
	var parsed: Variant = JSON.parse_string(line)
	if parsed == null:
		_send(peer, {"ok": false, "error": "invalid JSON request."})
		return
	var response := handle_request(parsed)
	response["ok"] = bool(response.get("ok", false))
	_send(peer, response)

func _send(peer: StreamPeerTCP, payload: Dictionary) -> void:
	peer.put_data((JSON.stringify(payload) + "\n").to_utf8_buffer())

# ---------------------------------------------------------------------------
# Token handling
# ---------------------------------------------------------------------------

func _mint_token() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	var text := ""
	for byte: int in bytes:
		text += "%02x" % byte
	return text

func _token_matches(candidate: String) -> bool:
	if token == "" or candidate.length() != token.length():
		return false
	# Constant-time comparison keeps the token out of timing side channels.
	var difference := 0
	for index in range(token.length()):
		difference |= token.unicode_at(index) ^ candidate.unicode_at(index)
	return difference == 0

func _write_token() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.godot"))
	var file := FileAccess.open(TOKEN_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("Dev bridge could not write %s" % TOKEN_PATH)
		return
	file.store_string(token + "\n")
	file.close()

func _remove_token() -> void:
	if FileAccess.file_exists(TOKEN_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TOKEN_PATH))
