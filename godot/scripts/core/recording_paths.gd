class_name RecordingPaths
extends RefCounted
## Default local output paths for opt-in JSONL recordings.
## The ignored agents/ tree lives outside the Godot resource root.

const RECORDING_DIR := "agents/recording"

static func repo_root() -> String:
	return ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()

static func recording_dir() -> String:
	return repo_root().path_join(RECORDING_DIR)

static func default_recording_path(prefix: String) -> String:
	return recording_dir().path_join("%s_%s.jsonl" % [prefix, utc_stamp()])

static func path_from_arguments(arguments: Array, flag: String, prefix: String) -> String:
	for index in range(arguments.size()):
		var argument := String(arguments[index])
		if argument.begins_with(flag + "="):
			var value := argument.trim_prefix(flag + "=").strip_edges()
			return value if value != "" else default_recording_path(prefix)
		if argument == flag:
			if index + 1 < arguments.size():
				var candidate := String(arguments[index + 1]).strip_edges()
				if candidate != "" and not candidate.begins_with("--"):
					return candidate
			return default_recording_path(prefix)
	return ""

static func utc_stamp() -> String:
	var now := Time.get_datetime_dict_from_system(true)
	return "%04d%02d%02dT%02d%02d%02dZ" % [
		int(now["year"]), int(now["month"]), int(now["day"]),
		int(now["hour"]), int(now["minute"]), int(now["second"]),
	]
