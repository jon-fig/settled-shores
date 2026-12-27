extends RefCounted
## Developer tooling: request building, validation and bridge restrictions that
## need no scene tree, window or socket.

func run(tf: TestFramework) -> void:
	_request_building(tf)
	_action_catalogue(tf)
	_screenshot_paths(tf)
	_recording_paths(tf)
	_bridge_allowlist(tf)

func _request_building(tf: TestFramework) -> void:
	tf.begin_suite("Developer action request building")
	var api := DevApi.new()

	var gather := api.build_request("gather", PackedStringArray(["wood", "2"]))
	tf.check(bool(gather["ok"]), "gather wood 2 builds a request")
	if bool(gather["ok"]):
		tf.equal(String(gather["request"]["action"]), "gather", "gather action name")
		tf.equal(String(gather["request"]["resource"]), "wood", "gather resource")
		tf.equal(int(gather["request"]["quantity"]), 2, "gather quantity")

	var default_quantity := api.build_request("gather", PackedStringArray(["food"]))
	tf.check(bool(default_quantity["ok"]), "gather without a quantity builds a request")
	tf.check(not (default_quantity["request"] as Dictionary).has("quantity"), "absent quantity stays absent")

	var move := api.build_request("move", PackedStringArray(["10", "12", "30"]))
	tf.check(bool(move["ok"]), "move with three coordinates builds a request")
	if bool(move["ok"]):
		tf.equal((move["request"]["destination"] as Array)[1], 12, "move destination parses numbers")

	var craft := api.build_request("craft", PackedStringArray(["stone_pickaxe"]))
	tf.check(bool(craft["ok"]), "craft accepts a defined recipe")

	for simple: String in ["eat", "drink", "rest"]:
		tf.check(bool(api.build_request(simple, PackedStringArray())["ok"]), "%s needs no arguments" % simple)

	tf.check(not bool(api.build_request("fly_away", PackedStringArray())["ok"]), "unknown actions are rejected")
	tf.check(String(api.build_request("fly_away", PackedStringArray())["error"]).contains("npc_actions"), "unknown action points at npc_actions")
	tf.check(not bool(api.build_request("gather", PackedStringArray(["gold"]))["ok"]), "unknown resources are rejected")
	tf.check(not bool(api.build_request("gather", PackedStringArray(["wood", "0"]))["ok"]), "zero quantity is rejected by the executor rules")
	tf.check(not bool(api.build_request("gather", PackedStringArray(["wood", "99"]))["ok"]), "out-of-range quantity is rejected by the executor rules")
	tf.check(not bool(api.build_request("gather", PackedStringArray(["wood", "two"]))["ok"]), "non-numeric quantity is rejected")
	tf.check(not bool(api.build_request("gather", PackedStringArray(["wood", "1", "2"]))["ok"]), "surplus gather arguments are rejected")
	tf.check(not bool(api.build_request("move", PackedStringArray(["1", "2"]))["ok"]), "move needs three coordinates")
	tf.check(not bool(api.build_request("move", PackedStringArray(["1", "2", "three"]))["ok"]), "move needs numeric coordinates")
	tf.check(not bool(api.build_request("move", PackedStringArray(["-4", "2", "3"]))["ok"]), "negative move coordinates are rejected")
	tf.check(not bool(api.build_request("craft", PackedStringArray(["not_a_recipe"]))["ok"]), "unknown recipes are rejected")
	tf.check(not bool(api.build_request("eat", PackedStringArray(["now"]))["ok"]), "argument-free actions reject arguments")
	# Uppercase input is normalised rather than rejected.
	tf.check(bool(api.build_request("GATHER", PackedStringArray(["WOOD"]))["ok"]), "action and resource names are case-insensitive")

func _action_catalogue(tf: TestFramework) -> void:
	tf.begin_suite("Developer action catalogue")
	var api := DevApi.new()
	var report := api.npc_actions()
	tf.check(bool(report["ok"]), "npc_actions reports through the API")
	var names: Array[String] = []
	for entry: Dictionary in report["actions"]:
		names.append(String(entry["action"]))
		tf.check(String(entry["description"]) != "", "%s documents itself" % String(entry["action"]))
	for expected: String in ["move", "gather", "craft", "eat", "drink", "rest", "plant", "till", "water", "harvest", "fill_bucket"]:
		tf.check(names.has(expected), "npc_actions lists %s" % expected)
	# Every catalogued action must survive request building, so the help text and
	# the executor cannot drift apart.
	for entry: Dictionary in report["actions"]:
		var action := String(entry["action"])
		var sample := PackedStringArray()
		match action:
			"plant":
				sample = PackedStringArray(["wheat", "1", "12", "1"])
			"move", "till", "water", "harvest":
				sample = PackedStringArray(["1", "12", "1"])
			"gather":
				sample = PackedStringArray(["wood"])
			"craft":
				sample = PackedStringArray(["stone_pickaxe"])
		tf.check(bool(api.build_request(action, sample)["ok"]), "documented action %s builds a request" % action)

func _screenshot_paths(tf: TestFramework) -> void:
	tf.begin_suite("Screenshot path restrictions")
	tf.equal(DevApi.validate_screenshot_path(""), "", "an empty path means the default location")
	tf.equal(
		DevApi.validate_screenshot_path(DevApi.SCREENSHOT_DIR + "/shot.png"),
		"",
		"the ignored screenshot directory is allowed"
	)
	tf.check(
		DevApi.validate_screenshot_path("/tmp/shot.png") != "",
		"absolute paths outside the project are rejected"
	)
	tf.check(
		DevApi.validate_screenshot_path("res://shot.png") != "",
		"the project root is rejected"
	)
	tf.check(
		DevApi.validate_screenshot_path(DevApi.SCREENSHOT_DIR + "/../shot.png") != "",
		"parent traversal out of the screenshot directory is rejected"
	)
	tf.check(
		DevApi.validate_screenshot_path(DevApi.SCREENSHOT_DIR + "/shot.jpg") != "",
		"only PNG files are accepted"
	)
	tf.check(
		DevApi.SCREENSHOT_DIR.begins_with("res://.godot/"),
		"screenshots live in the ignored .godot cache"
	)

func _recording_paths(tf: TestFramework) -> void:
	tf.begin_suite("Development recording paths")
	var recording_dir := RecordingPaths.recording_dir()
	var expected_dir := ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir().path_join("agents/recording")
	tf.equal(recording_dir, expected_dir, "JSONL recordings default to the ignored agents/recording directory")
	tf.equal(RecordingPaths.path_from_arguments([], "--activity-log", "activity"), "",
		"activity logging stays opt-in without its flag")
	var activity := RecordingPaths.path_from_arguments(["--activity-log"], "--activity-log", "activity")
	tf.check(activity.begins_with(recording_dir + "/activity_") and activity.ends_with(".jsonl"),
		"bare --activity-log selects a timestamped recording")
	var npc_state := RecordingPaths.path_from_arguments(["--npc-state-log"], "--npc-state-log", "npc_state")
	tf.check(npc_state.begins_with(recording_dir + "/npc_state_") and npc_state.ends_with(".jsonl"),
		"bare --npc-state-log selects a timestamped recording")
	tf.equal(
		RecordingPaths.path_from_arguments(["--activity-log=agents/recording/custom.jsonl"], "--activity-log", "activity"),
		"agents/recording/custom.jsonl",
		"an explicit --activity-log=path overrides the default"
	)
	tf.equal(
		RecordingPaths.path_from_arguments(["--npc-state-log", "agents/recording/custom_npc.jsonl"], "--npc-state-log", "npc_state"),
		"agents/recording/custom_npc.jsonl",
		"an explicit split --npc-state-log path overrides the default"
	)
	var separated := RecordingPaths.path_from_arguments(["--activity-log", "--npc-state-log"], "--activity-log", "activity")
	tf.check(separated.begins_with(recording_dir + "/activity_"),
		"a bare flag followed by another flag uses the default path")

func _bridge_allowlist(tf: TestFramework) -> void:
	tf.begin_suite("Developer bridge allowlist")
	for allowed: String in [
		"npc_list", "npc_status", "npc_action", "npc_cancel", "npc_control",
		"spectate", "profile", "screenshot", "farm_info", "farm_stats",
		"crop_list", "sim_speed", "time_advance",
	]:
		tf.check(DevBridge.ALLOWED_COMMANDS.has(allowed), "%s is allowlisted" % allowed)
	for blocked: String in ["dev_bridge", "save", "load", "mode", "npc_spawn", "clear", "help"]:
		tf.check(not DevBridge.ALLOWED_COMMANDS.has(blocked), "%s is not exposed to external agents" % blocked)
	tf.check(DevBridge.DEFAULT_PORT >= DevBridge.MIN_PORT, "the default port is a normal user port")
	tf.check(DevBridge.MAX_LINE_BYTES > 0, "requests are size limited")
