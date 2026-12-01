class_name DrawDistance
extends RefCounted
## Rendering-distance presets for the chunk visibility manager.
##
## The setting describes how far rendered chunk geometry is kept from the
## player. It never changes authoritative voxel data, generation or saves: a
## chunk outside the radius keeps its blocks in [VoxelWorld.chunks] and only
## releases its mesh, vegetation and water surface.
##
## Distances are expressed in chunk units internally because the renderer makes
## one decision per chunk, not one per block. Each preset also supplies the fog
## range that conceals the outer edge, so terrain is never cut off in clear air.
## The collision radius intentionally exceeds the visual radius: a player who
## crosses a chunk boundary must never fall through a chunk whose mesh has not
## been built yet.

const DEFAULT_KEY := "medium"

const PRESETS := {
	"low": {"label": "Low — 48 blocks", "chunks": 3},
	"medium": {"label": "Medium — 96 blocks", "chunks": 6},
	"high": {"label": "High — 144 blocks", "chunks": 9},
	"very_high": {"label": "Very High — 192 blocks", "chunks": 12},
}
const ORDER := ["low", "medium", "high", "very_high"]

## Extra chunks whose collision is retained beyond the visual radius. Collision
## is cheaper than geometry and protects the player from falling through a chunk
## whose mesh was just released.
const COLLISION_MARGIN_CHUNKS := 2
## Extra chunks a released visual may survive, so walking along a boundary does
## not rebuild the same chunk every frame.
const RELEASE_MARGIN_CHUNKS := 1
## Chunks prepared before gameplay starts. The rest of the radius streams in.
const INITIAL_CHUNKS := 2
## Chunks around the player that are always built synchronously in a streaming
## step, so normal movement never enters an unbuilt chunk.
const GUARANTEE_CHUNKS := 1

static func is_key(key: String) -> bool:
	return PRESETS.has(key)

## Coerces an unknown or missing key to the default preset.
static func normalized_key(key: String) -> String:
	return key if PRESETS.has(key) else DEFAULT_KEY

static func chunks(key: String) -> int:
	return int(PRESETS[normalized_key(key)]["chunks"])

static func blocks(key: String) -> float:
	return float(chunks(key) * WorldConfig.CHUNK_SIZE)

static func label(key: String) -> String:
	return String(PRESETS[normalized_key(key)]["label"])

## Fog begins inside the rendered radius and is fully opaque just before the
## geometry ends, so the boundary reads as distance haze instead of a cliff.
## Round 7 moved the start from 45% to 52% of the radius: the previous range
## hazed terrain that was still close to the player. The end stays at 95%, which
## still hides the last chunk boundary before geometry runs out.
static func fog_start(key: String) -> float:
	return blocks(key) * 0.52

static func fog_end(key: String) -> float:
	return blocks(key) * 0.95
