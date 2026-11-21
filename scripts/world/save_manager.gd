class_name SaveManager
extends RefCounted
## Save format and file IO. All state application lives in VoxelWorld.
##
## Format: JSON, one file in user://saves/. Only chunks whose blocks changed are
## stored (as base64 PackedByteArrays); everything else is regenerated from the
## seed on load, which keeps saves small.
##
## Writes go to "<path>.tmp" first and the previous save is kept as "<path>.bak",
## so a crash mid-save cannot destroy a valid save.

const FORMAT_VERSION := WorldConfig.SAVE_VERSION

static func build_payload(
	world_seed: int,
	chunks_x: int,
	chunks_z: int,
	spawn: Vector3,
	player_position: Vector3,
	player_look: Vector2,
	chunks: Dictionary
) -> Dictionary:
	var entries := {}
	for chunk_pos: Vector2i in chunks.keys():
		var chunk: Chunk = chunks[chunk_pos]
		if not chunk.modified:
			continue
		entries["%d,%d" % [chunk_pos.x, chunk_pos.y]] = Marshalls.raw_to_base64(chunk.blocks)

	return {
		"game": "Good Blocks",
		"format_version": FORMAT_VERSION,
		"saved_at": Time.get_datetime_string_from_system(true),
		"seed": world_seed,
		"chunks_x": chunks_x,
		"chunks_z": chunks_z,
		"chunk_size": WorldConfig.CHUNK_SIZE,
		"height": WorldConfig.WORLD_HEIGHT,
		"spawn": [spawn.x, spawn.y, spawn.z],
		"player": {
			"position": [player_position.x, player_position.y, player_position.z],
			"look": [player_look.x, player_look.y],
		},
		"chunks": entries,
	}

## Returns "" on success or a human readable error message.
static func write_payload(payload: Dictionary, path: String = WorldConfig.SAVE_PATH) -> String:
	var directory := path.get_base_dir()
	if directory != "" and not DirAccess.dir_exists_absolute(directory):
		var dir_error := DirAccess.make_dir_recursive_absolute(directory)
		if dir_error != OK:
			return "could not create save folder (%s)" % error_string(dir_error)

	var temp_path := path + ".tmp"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return "could not open temporary save (%s)" % error_string(FileAccess.get_open_error())
	file.store_string(JSON.stringify(payload, "\t"))
	file.close()

	var backup_path := path + ".bak"
	if FileAccess.file_exists(path):
		if FileAccess.file_exists(backup_path):
			DirAccess.remove_absolute(backup_path)
		var backup_error := DirAccess.rename_absolute(path, backup_path)
		if backup_error != OK:
			return "could not back up the previous save (%s)" % error_string(backup_error)

	var finalize_error := DirAccess.rename_absolute(temp_path, path)
	if finalize_error != OK:
		if FileAccess.file_exists(backup_path):
			DirAccess.rename_absolute(backup_path, path)
		return "could not finalize the save file (%s)" % error_string(finalize_error)
	return ""

## Reads and validates a save file. Returns {ok, error, data}.
static func load_file(path: String = WorldConfig.SAVE_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "no save file found", "data": {}}

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"error": "could not open the save file (%s)" % error_string(FileAccess.get_open_error()),
			"data": {},
		}
	var text := file.get_as_text()
	file.close()

	var json := JSON.new()
	if json.parse(text) != OK:
		return {
			"ok": false,
			"error": "save file is not valid JSON (line %d: %s)" % [json.get_error_line(), json.get_error_message()],
			"data": {},
		}

	var parsed: Variant = json.data
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "error": "save file is not valid JSON", "data": {}}

	var payload: Dictionary = parsed
	var validation_error := validate_payload(payload)
	if validation_error != "":
		return {"ok": false, "error": validation_error, "data": {}}
	return {"ok": true, "error": "", "data": payload}

## Checks structure and compatibility without touching any world state.
static func validate_payload(payload: Dictionary) -> String:
	if not payload.has("format_version"):
		return "save file is missing its format version"
	var version := int(payload["format_version"])
	if version < 1:
		return "save file has an invalid format version"
	if version > FORMAT_VERSION:
		return "save file uses format version %d, this build supports up to %d" % [version, FORMAT_VERSION]

	for key: String in ["seed", "chunks_x", "chunks_z", "chunks"]:
		if not payload.has(key):
			return "save file is missing '%s'" % key
	if typeof(payload["chunks"]) != TYPE_DICTIONARY:
		return "save chunk data is malformed"
	if int(payload["chunks_x"]) <= 0 or int(payload["chunks_z"]) <= 0:
		return "save file has invalid world dimensions"

	if payload.has("chunk_size") and int(payload["chunk_size"]) != WorldConfig.CHUNK_SIZE:
		return "save uses chunk size %d, this build uses %d" % [int(payload["chunk_size"]), WorldConfig.CHUNK_SIZE]
	if payload.has("height") and int(payload["height"]) != WorldConfig.WORLD_HEIGHT:
		return "save uses world height %d, this build uses %d" % [int(payload["height"]), WorldConfig.WORLD_HEIGHT]
	if payload.has("npcs"):
		return validate_npcs(payload["npcs"])
	return ""

## Validates the optional villager list without trusting any field.
## Version 1 saves have no list at all and are still accepted.
static func validate_npcs(entries: Variant) -> String:
	if typeof(entries) != TYPE_ARRAY:
		return "save villager list is malformed"
	var seen := {}
	for raw: Variant in entries:
		if typeof(raw) != TYPE_DICTIONARY:
			return "save contains a malformed villager"
		var entry: Dictionary = raw
		var npc_id := String(entry.get("id", "")).strip_edges()
		if npc_id == "":
			return "a saved villager is missing its id"
		if seen.has(npc_id):
			return "save contains duplicate villager id '%s'" % npc_id
		seen[npc_id] = true
		if entry.has("name") and typeof(entry["name"]) != TYPE_STRING:
			return "villager '%s' has an invalid name" % npc_id
		if entry.has("appearance") and typeof(entry["appearance"]) != TYPE_DICTIONARY:
			return "villager '%s' has an invalid appearance" % npc_id
		var position: Variant = entry.get("position", null)
		if typeof(position) != TYPE_ARRAY or (position as Array).size() < 3:
			return "villager '%s' has an invalid position" % npc_id
		for value: Variant in (position as Array).slice(0, 3):
			if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
				return "villager '%s' has a non-numeric position" % npc_id
			if not is_finite(float(value)):
				return "villager '%s' has a non-finite position" % npc_id
	return ""

## Decodes base64 chunk payloads. Returns {ok, error, chunks: {Vector2i: PackedByteArray}}.
static func decode_chunks(payload: Dictionary) -> Dictionary:
	var decoded := {}
	var expected := WorldConfig.chunk_byte_size()
	var chunks: Dictionary = payload["chunks"]

	for key: String in chunks.keys():
		var parts := String(key).split(",")
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return {"ok": false, "error": "save contains a malformed chunk key '%s'" % key, "chunks": {}}
		var chunk_pos := Vector2i(int(parts[0]), int(parts[1]))
		var raw := Marshalls.base64_to_raw(String(chunks[key]))
		if raw.size() != expected:
			return {
				"ok": false,
				"error": "save chunk %s has %d bytes, expected %d" % [key, raw.size(), expected],
				"chunks": {},
			}
		decoded[chunk_pos] = raw

	return {"ok": true, "error": "", "chunks": decoded}
