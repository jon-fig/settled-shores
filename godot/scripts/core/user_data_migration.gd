class_name UserDataMigration
extends RefCounted
## One-time, conservative migration of application data from the previous
## "Good Blocks" user data directory into the renamed "Settled Shores" directory.
##
## The migration never overwrites an existing destination file or directory and
## never deletes the legacy directory. A marker file prevents repeated work on
## every startup.

const LEGACY_PROJECT_NAME := "Good Blocks"
const MARKER_NAME := ".settled_shores_migrated_from_good_blocks"

## Returns the legacy application data directory that belongs to the previous
## project name. It is derived from the current user data directory, so no
## platform-specific absolute path is hardcoded.
static func default_legacy_dir() -> String:
	var current := OS.get_user_data_dir()
	return current.get_base_dir().path_join(LEGACY_PROJECT_NAME)

## Returns the current application data directory.
static func default_current_dir() -> String:
	return OS.get_user_data_dir()

## Runs the default one-time migration. Safe to call during application startup.
## Returns a dictionary describing what happened.
static func migrate_default() -> Dictionary:
	var current := default_current_dir()
	var legacy := default_legacy_dir()
	if current == legacy:
		return {"ok": true, "status": "same_directory", "copied": [], "error": ""}
	return migrate(legacy, current, MARKER_NAME)

## Migrates from `legacy_dir` to `current_dir` without overwriting existing
## destination paths. `marker_name` is created in `current_dir` after a
## successful or no-op pass so the work is not repeated.
static func migrate(legacy_dir: String, current_dir: String, marker_name: String = MARKER_NAME) -> Dictionary:
	var result := {
		"ok": true,
		"status": "skipped",
		"copied": [],
		"error": "",
	}

	if legacy_dir.strip_edges() == "" or current_dir.strip_edges() == "":
		result["ok"] = false
		result["error"] = "a migration directory is empty"
		return result
	if legacy_dir == current_dir:
		result["status"] = "same_directory"
		return result

	# Make sure the destination exists so marker and copy targets can be created.
	var make_error := DirAccess.make_dir_recursive_absolute(current_dir)
	if make_error != OK and make_error != ERR_ALREADY_EXISTS:
		result["ok"] = false
		result["error"] = "could not create the destination directory (%s)" % error_string(make_error)
		return result

	var marker_path := current_dir.path_join(marker_name)
	if FileAccess.file_exists(marker_path):
		result["status"] = "already_migrated"
		return result

	if not DirAccess.dir_exists_absolute(legacy_dir):
		_write_marker(marker_path)
		result["status"] = "no_legacy_directory"
		return result

	var legacy_entries := _list_entries(legacy_dir)
	if legacy_entries.is_empty():
		_write_marker(marker_path)
		result["status"] = "empty_legacy_directory"
		return result

	var copied: Array = []
	for entry_name: String in legacy_entries:
		var source := legacy_dir.path_join(entry_name)
		var destination := current_dir.path_join(entry_name)
		if _path_exists(destination):
			# Never overwrite data that is already present in the new directory.
			continue
		var copy_error := _copy_recursive(source, destination)
		if copy_error != OK:
			result["ok"] = false
			result["error"] = "could not copy '%s' (%s)" % [entry_name, error_string(copy_error)]
			return result
		copied.append(entry_name)

	_write_marker(marker_path)
	result["status"] = "migrated" if not copied.is_empty() else "nothing_to_copy"
	result["copied"] = copied
	return result

## Returns the names of the immediate children of a directory.
static func _list_entries(directory: String) -> Array[String]:
	var names: Array[String] = []
	var dir := DirAccess.open(directory)
	if dir == null:
		return names
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			names.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	return names

static func _path_exists(path: String) -> bool:
	return FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)

## Recursively copies a file or directory without overwriting existing paths.
static func _copy_recursive(source: String, destination: String) -> Error:
	if _path_exists(destination):
		return OK
	if DirAccess.dir_exists_absolute(source):
		var make_error := DirAccess.make_dir_absolute(destination)
		if make_error != OK and make_error != ERR_ALREADY_EXISTS:
			return make_error
		var dir := DirAccess.open(source)
		if dir == null:
			return ERR_CANT_OPEN
		dir.list_dir_begin()
		var name := dir.get_next()
		while name != "":
			if name != "." and name != "..":
				var nested_error := _copy_recursive(
					source.path_join(name),
					destination.path_join(name)
				)
				if nested_error != OK:
					dir.list_dir_end()
					return nested_error
			name = dir.get_next()
		dir.list_dir_end()
		return OK
	var parent := destination.get_base_dir()
	if parent != "" and not DirAccess.dir_exists_absolute(parent):
		var parent_error := DirAccess.make_dir_recursive_absolute(parent)
		if parent_error != OK and parent_error != ERR_ALREADY_EXISTS:
			return parent_error
	return DirAccess.copy_absolute(source, destination)

static func _write_marker(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string("migrated from Good Blocks\n")
	file.close()
