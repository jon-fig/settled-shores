class_name ActivityEventLogger
extends RefCounted
## Opt-in JSONL activity recorder. It owns no gameplay state and does no file
## work until a launch explicitly supplies --activity-log.

var path := ""
var clock: SimulationClock = null
var _file: FileAccess = null
var _started_usec := 0

func start(output_path: String, session_clock: SimulationClock = null) -> String:
	if output_path.strip_edges().is_empty():
		return "Choose an activity log path."
	path = output_path.strip_edges()
	var slash := path.rfind("/")
	var scheme := path.find("://")
	if slash > 0 and (scheme < 0 or slash > scheme + 2):
		var parent := path.substr(0, slash)
		var absolute_parent := ProjectSettings.globalize_path(parent)
		var directory_error := DirAccess.make_dir_recursive_absolute(absolute_parent)
		if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
			return "Could not create activity log directory (%d)." % directory_error
	_file = FileAccess.open(path, FileAccess.WRITE)
	if _file == null:
		return "Could not open activity log (%d)." % FileAccess.get_open_error()
	clock = session_clock
	_started_usec = Time.get_ticks_usec()
	return ""

func set_clock(session_clock: SimulationClock) -> void:
	clock = session_clock

func record(
	event_type: String,
	actor_id: String,
	actor_name: String,
	controller_mode: String,
	text: String,
	metadata: Dictionary = {}
) -> Dictionary:
	if _file == null:
		return {}
	var unix_now := Time.get_unix_time_from_system()
	var unix_seconds := floori(unix_now)
	var date := Time.get_datetime_dict_from_unix_time(unix_seconds)
	var millis := clampi(floori((unix_now - float(unix_seconds)) * 1000.0), 0, 999)
	var mode := "llm" if controller_mode == "llm" else "deterministic"
	var total_minutes := clock.total_minutes if clock != null else 0.0
	var record := {
		"wall_elapsed_sec": snappedf(float(Time.get_ticks_usec() - _started_usec) / 1000000.0, 0.001),
		"wall_iso": "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ" % [
			int(date.year), int(date.month), int(date.day), int(date.hour), int(date.minute), int(date.second), millis,
		],
		"sim_day": floori(total_minutes / SimulationClock.DAY_MINUTES) + 1,
		"sim_minute": posmod(floori(total_minutes), SimulationClock.DAY_MINUTES),
		"actor_id": actor_id,
		"actor_name": actor_name,
		"controller_mode": mode,
		"event_type": event_type,
		"text": text,
		"metadata": metadata.duplicate(true),
	}
	_file.store_line(JSON.stringify(record))
	_file.flush()
	return record.duplicate(true)

func flush() -> void:
	if _file != null:
		_file.flush()

func close() -> void:
	if _file != null:
		_file.flush()
		_file.close()
		_file = null
