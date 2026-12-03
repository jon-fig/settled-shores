class_name WorldConfig
extends RefCounted
## Shared world constants and coordinate conversion helpers.
##
## Coordinate systems used by Settled Shores:
##   - World space: integer block cells, origin at (0, 0, 0), +Y is up.
##   - Chunk space: 2D integer chunk grid over X/Z only; the world is a single
##     vertical stack of blocks, so chunks are columns (no vertical chunks yet).
##   - Local space: integer block cells inside a chunk, always 0..CHUNK_SIZE-1
##     on X/Z and 0..WORLD_HEIGHT-1 on Y.

const CHUNK_SIZE := 16
const WORLD_HEIGHT := 64
const DEFAULT_CHUNKS_X := 4
const DEFAULT_CHUNKS_Z := 4

## World-size presets for newly created worlds (chunks per horizontal axis).
## The vertical size stays a single 64-block column. The grid describes the
## playable island rectangle only; the decorative ocean is not counted.
##
## Generation is deterministic from seed + settings + grid, so changing a preset
## never alters an existing world: the save records its own dimensions, and
## [method preset_key_for] reports "custom" for grids that match no preset.
## Huge is experimental: its data generation is quadratic in area.
const WORLD_PRESETS := {
	"small": {"label": "Small — 64x64 blocks", "chunks_x": 4, "chunks_z": 4},
	"medium": {"label": "Medium — 128x128 blocks", "chunks_x": 8, "chunks_z": 8},
	"large": {"label": "Large — 256x256 blocks", "chunks_x": 16, "chunks_z": 16},
	"huge": {"label": "Huge (experimental) — 512x512 blocks", "chunks_x": 32, "chunks_z": 32},
}
const PRESET_ORDER := ["small", "medium", "large", "huge"]
const DEFAULT_PRESET := "medium"
## Save validation accepts historical custom grids up to the largest offered
## preset. Keep this bound with the creation menu when presets change.
const MAX_SAVED_CHUNKS_PER_AXIS := 32

## Sparse vegetation densities, as a chance per grass column.
const TREE_CHANCE := 0.012
const GRASS_CHANCE := 0.08
const FLOWER_CHANCE := 0.022
const BUSH_CHANCE := 0.010

## 3 adds actor inventories, needs, task checkpoints and simulation time.
## Boat entities and the player-boat attachment are additive optional fields, so
## the format stays at 4 and every existing save still loads unchanged.
const SAVE_VERSION := 4
const SAVE_PATH := "user://saves/world_save.json"

## Maps a world block coordinate to the chunk that stores it.
## Uses floor division so negative coordinates map to negative chunks.
static func world_to_chunk(world_pos: Vector3i) -> Vector2i:
	return Vector2i(
		floori(float(world_pos.x) / float(CHUNK_SIZE)),
		floori(float(world_pos.z) / float(CHUNK_SIZE))
	)

## World-space position of the minimum corner of a chunk.
static func chunk_origin(chunk_pos: Vector2i) -> Vector3i:
	return Vector3i(chunk_pos.x * CHUNK_SIZE, 0, chunk_pos.y * CHUNK_SIZE)

## Converts a world coordinate to a chunk-local coordinate.
static func local_from_world(world_pos: Vector3i) -> Vector3i:
	return Vector3i(
		posmod(world_pos.x, CHUNK_SIZE),
		world_pos.y,
		posmod(world_pos.z, CHUNK_SIZE)
	)

## Flat index used by Chunk.blocks: (y * CHUNK_SIZE + z) * CHUNK_SIZE + x.
static func chunk_index(local: Vector3i) -> int:
	return (local.y * CHUNK_SIZE + local.z) * CHUNK_SIZE + local.x

## Number of bytes one chunk occupies in memory and in save files.
static func chunk_byte_size() -> int:
	return CHUNK_SIZE * CHUNK_SIZE * WORLD_HEIGHT

## Chunk grid size for a preset key (falls back to the default preset).
static func preset_chunks(key: String) -> Vector2i:
	var preset: Dictionary = WORLD_PRESETS.get(key, WORLD_PRESETS[DEFAULT_PRESET])
	return Vector2i(int(preset["chunks_x"]), int(preset["chunks_z"]))

## Preset key matching a chunk grid, or "custom" when it matches none.
static func preset_key_for(chunks_x: int, chunks_z: int) -> String:
	for key: String in PRESET_ORDER:
		var dims := preset_chunks(key)
		if dims.x == chunks_x and dims.y == chunks_z:
			return key
	return "custom"

static func preset_label(key: String, chunks_x: int, chunks_z: int) -> String:
	if WORLD_PRESETS.has(key):
		return String(WORLD_PRESETS[key]["label"])
	return "Custom — %dx%d chunks (%dx%d blocks)" % [
		chunks_x, chunks_z, chunks_x * CHUNK_SIZE, chunks_z * CHUNK_SIZE,
	]

static func is_valid_local(local: Vector3i) -> bool:
	return (
		local.x >= 0 and local.x < CHUNK_SIZE
		and local.y >= 0 and local.y < WORLD_HEIGHT
		and local.z >= 0 and local.z < CHUNK_SIZE
	)
