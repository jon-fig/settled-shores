extends RefCounted
## User data migration keeps existing saves and settings accessible after the
## Good Blocks -> Settled Shores rebranding.

func run(tf: TestFramework) -> void:
	tf.begin_suite("User data migration")

	var base := "user://test_user_data_migration_%d" % OS.get_process_id()
	var legacy := base + "/legacy"
	var current := base + "/current"
	_cleanup_tree(base)

	# Missing legacy directory is handled gracefully and marked complete.
	var missing_result: Dictionary = UserDataMigration.migrate(legacy, current, "marker.txt")
	tf.check(bool(missing_result.get("ok", false)), "missing legacy directory does not fail")
	tf.equal(String(missing_result.get("status", "")), "no_legacy_directory", "missing legacy is reported")
	tf.check(FileAccess.file_exists(current + "/marker.txt"), "a marker is written for a missing legacy directory")

	# Synthetic legacy data is copied without changing the source.
	_cleanup_tree(base)
	DirAccess.make_dir_recursive_absolute(legacy + "/saves")
	DirAccess.make_dir_recursive_absolute(legacy + "/cache")
	_write_text(legacy + "/settings.cfg", "display_mode=fullscreen")
	_write_text(legacy + "/saves/world_save.json", "{\"seed\":42}")
	_write_text(legacy + "/saves/world_save.json.bak", "{\"seed\":7}")
	_write_text(legacy + "/llm.cfg", "secret")
	_write_text(legacy + "/cache/atlas.bin", "atlas")
	var legacy_before := _snapshot(legacy)

	var copy_result: Dictionary = UserDataMigration.migrate(legacy, current, "marker.txt")
	tf.check(bool(copy_result.get("ok", false)), "synthetic legacy data migrates")
	tf.check(FileAccess.file_exists(current + "/settings.cfg"), "settings are copied")
	tf.check(FileAccess.file_exists(current + "/saves/world_save.json"), "primary saves are copied")
	tf.check(FileAccess.file_exists(current + "/saves/world_save.json.bak"), "backup saves are copied")
	tf.check(FileAccess.file_exists(current + "/llm.cfg"), "LLM configuration is copied")
	tf.check(FileAccess.file_exists(current + "/cache/atlas.bin"), "cache data is copied")
	tf.equal(_read_text(current + "/settings.cfg"), "display_mode=fullscreen", "settings content is preserved")
	tf.equal(_read_text(current + "/saves/world_save.json"), "{\"seed\":42}", "save content is preserved")
	tf.equal(_snapshot(legacy), legacy_before, "the legacy directory is not modified")

	# A marker prevents repeated migration work.
	var repeat_result: Dictionary = UserDataMigration.migrate(legacy, current, "marker.txt")
	tf.equal(String(repeat_result.get("status", "")), "already_migrated", "a marker skips repeated migration")

	# Existing destination data is never overwritten silently.
	_write_text(current + "/settings.cfg", "display_mode=windowed")
	var existing_result: Dictionary = UserDataMigration.migrate(legacy, current, "marker2.txt")
	tf.check(bool(existing_result.get("ok", false)), "migration with existing destination does not fail")
	# Remove marker to force a direct copy attempt while destination exists.
	if FileAccess.file_exists(current + "/marker.txt"):
		DirAccess.remove_absolute(current + "/marker.txt")
	var forced: Dictionary = UserDataMigration.migrate(legacy, current, "marker.txt")
	tf.check(bool(forced.get("ok", false)), "forced migration with existing destination does not fail")
	tf.equal(_read_text(current + "/settings.cfg"), "display_mode=windowed", "existing destination settings are preserved")

	# Empty legacy directory is handled gracefully.
	var empty_legacy := base + "/empty_legacy"
	var empty_current := base + "/empty_current"
	DirAccess.make_dir_recursive_absolute(empty_legacy)
	var empty_result: Dictionary = UserDataMigration.migrate(empty_legacy, empty_current, "marker.txt")
	tf.check(bool(empty_result.get("ok", false)), "empty legacy directory does not fail")
	tf.equal(String(empty_result.get("status", "")), "empty_legacy_directory", "empty legacy is reported")
	tf.check(FileAccess.file_exists(empty_current + "/marker.txt"), "empty legacy still receives a marker")

	_cleanup_tree(base)
	tf.check(not DirAccess.dir_exists_absolute(base), "migration test directories are cleaned up")

func _cleanup_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	_remove_recursive(path)

func _remove_recursive(path: String) -> void:
	if DirAccess.dir_exists_absolute(path):
		for hidden: String in ["marker.txt", ".settled_shores_migrated_from_good_blocks"]:
			var hidden_path := path.path_join(hidden)
			if FileAccess.file_exists(hidden_path):
				DirAccess.remove_absolute(hidden_path)
		var children: Array[String] = []
		var dir := DirAccess.open(path)
		if dir != null:
			dir.list_dir_begin()
			var name := dir.get_next()
			while name != "":
				if name != "." and name != "..":
					children.append(name)
				name = dir.get_next()
			dir.list_dir_end()
		for child: String in children:
			_remove_recursive(path.path_join(child))
		DirAccess.remove_absolute(path)
	elif FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

func _write_text(path: String, content: String) -> void:
	var parent := path.get_base_dir()
	if parent != "" and not DirAccess.dir_exists_absolute(parent):
		DirAccess.make_dir_recursive_absolute(parent)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(content)
	file.close()

func _read_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	var text := file.get_as_text()
	file.close()
	return text

func _snapshot(root: String) -> PackedStringArray:
	var entries: PackedStringArray = []
	_collect(root, root, entries)
	entries.sort()
	return entries

func _collect(root: String, current: String, entries: PackedStringArray) -> void:
	var dir := DirAccess.open(current)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var path := current.path_join(name)
			var relative := path.trim_prefix(root + "/")
			if DirAccess.dir_exists_absolute(path):
				entries.append("dir:" + relative)
				_collect(root, path, entries)
			elif FileAccess.file_exists(path):
				entries.append("file:" + relative + ":" + _read_text(path))
		name = dir.get_next()
	dir.list_dir_end()
