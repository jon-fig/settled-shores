class_name Blocks
extends RefCounted
## Block registry.
##
## Blocks are plain integer ids stored in chunk data. All properties live here so
## new block types only need an entry in DEFINITIONS and a constant.
## Colors are original hand-picked values; no third-party texture is used.

const AIR := 0
const GRASS := 1
const DIRT := 2
const STONE := 3
const WOOD := 4
const LEAVES := 5
const PLANKS := 6
const COBBLESTONE := 7

## Decorative (non-solid) vegetation. They are stored as block ids so they
## generate deterministically and save with the world, but they are rendered as
## instanced quads instead of cubes and never produce collision.
const TALL_GRASS := 8
const FLOWER_RED := 9
const FLOWER_YELLOW := 10
const FLOWER_BLUE := 11
const BUSH := 12
const SPRING := 13
const CRAFTING_TABLE := 14
const SAND := 15
const GRAVEL := 16
const LOOSE_STONE := 17
const SNOW := 18
const MUD := 19
const FLOW_FIRST := 20
const FLOW_LAST := 27
const FARMLAND := 28
const WHEAT := 29
const CARROT := 30
const POTATO := 31
const TOMATO := 32
## Round 4 natural vegetation. IDs are appended so existing saves keep their
## original meaning; BUSH remains the legacy harvestable berry bush.
const SHORT_GRASS := 33
const DECOR_SHRUB := 34
const BERRY_BUSH := 35
const WILD_CARROT := 36
const WILD_POTATO := 37
const WILD_TOMATO := 38
const NATURAL_OAK := 39
const NATURAL_CONIFER := 40
const NATURAL_PALM := 41
const NATURAL_TRUNK := 42
## Round 5 vegetation variety (gated behind v12 generation).
const NATURAL_DEAD_TREE := 43
const NATURAL_CACTUS := 44
const NATURAL_BIRCH := 45
const NATURAL_WILLOW := 46
const NATURAL_REED := 47
const NATURAL_FERN := 48
## Part 2 foraging: solid melon blocks and their farmed crop use the same id.
const MELON := 49

## Block ids the player can select in the hotbar, in hotbar order.
const PLACEABLE := [GRASS, DIRT, STONE, WOOD, LEAVES, PLANKS, COBBLESTONE, SAND, GRAVEL]

const TABLE_TOP_COLOR := Color(0.83, 0.57, 0.30)
## Rich moss greens counter the warm daylight without pushing the terrain into
## the previous yellow, washed-out range. Atlas detail remains pixel-art scale.
const GRASS_TOP_COLOR := Color(0.25, 0.55, 0.29)
const GRASS_SIDE_COLOR := Color(0.31, 0.46, 0.25)

## Terrain textures live in a tiered atlas (see TerrainAtlas). Medium and High
## render the 64 px materials; Low keeps the original 16 px sheet as the
## lightweight fallback, and a face never samples a neighbour's padding.
static var TEXTURE_TIER := TerrainAtlas.Tier.DETAILED
static var TERRAIN_ATLAS: Texture2D = TerrainAtlas.build(TEXTURE_TIER)
enum Tile {
	GRASS_TOP, GRASS_SIDE, DIRT, STONE, BARK, END_GRAIN, LEAVES, LEAVES_ALT,
	BOARDS, COBBLE, WATER, TABLE_TOP, TABLE_SIDE, GRASS_TOP_ALT, SNOW, SAND,
	MELON_RIND, MELON_STRIPE,
}

static func face_uv_rect(id: int, normal: Vector3i, alternate := false) -> Rect2:
	var tile := Tile.DIRT
	match id:
		GRASS:
			if normal.y > 0:
				tile = Tile.GRASS_TOP_ALT if alternate else Tile.GRASS_TOP
			elif normal.y == 0:
				tile = Tile.GRASS_SIDE
		STONE: tile = Tile.STONE
		WOOD: tile = Tile.END_GRAIN if normal.y != 0 else Tile.BARK
		LEAVES: tile = Tile.LEAVES_ALT if alternate else Tile.LEAVES
		PLANKS: tile = Tile.BOARDS
		COBBLESTONE: tile = Tile.COBBLE
		SPRING: tile = Tile.WATER
		CRAFTING_TABLE:
			tile = Tile.TABLE_SIDE
			if normal.y != 0:
				tile = Tile.TABLE_TOP if normal.y > 0 else Tile.BOARDS
		SNOW: tile = Tile.SNOW
		SAND: tile = Tile.SAND
		MELON:
			tile = Tile.MELON_RIND if normal.y != 0 else Tile.MELON_STRIPE
		GRAVEL: tile = Tile.STONE
	return TerrainAtlas.uv_rect(tile, TEXTURE_TIER)

## Switches the terrain atlas resolution and returns true when the sheet was
## rebuilt. Block ids keep their meaning; callers only have to invalidate the
## cached face UVs and re-mesh visible chunks.
static func set_texture_tier(tier: int) -> bool:
	if not TerrainAtlas.has_texture(tier):
		return false
	if tier == TEXTURE_TIER and TERRAIN_ATLAS != null:
		return false
	TEXTURE_TIER = tier
	TERRAIN_ATLAS = TerrainAtlas.build(tier)
	return true

static var DEFINITIONS := _definitions()

static func _definitions() -> Dictionary:
	var result := BASE_DEFINITIONS.duplicate(true)
	for id in range(FLOW_FIRST, FLOW_LAST + 1):
		result[id] = {"id": id, "name": "Flowing water", "solid": false, "opaque": false, "placeable": false, "color": Color(0.12, 0.57, 0.78)}
	return result

const BASE_DEFINITIONS := {
	FARMLAND: {"id": FARMLAND, "name": "Tilled soil", "solid": true, "opaque": true, "placeable": false, "color": Color("#865e44")},
	WHEAT: {"id": WHEAT, "name": "Wheat", "solid": false, "opaque": false, "decoration": true, "placeable": false, "color": Color("#cda343")},
	CARROT: {"id": CARROT, "name": "Carrots", "solid": false, "opaque": false, "decoration": true, "placeable": false, "color": Color("#c77537")},
	POTATO: {"id": POTATO, "name": "Potatoes", "solid": false, "opaque": false, "decoration": true, "placeable": false, "color": Color("#be9b63")},
	TOMATO: {"id": TOMATO, "name": "Tomatoes", "solid": false, "opaque": false, "decoration": true, "placeable": false, "color": Color("#bb5039")},
	SNOW: {"id": SNOW, "name": "Snow", "solid": true, "opaque": true, "placeable": false, "color": Color(0.94, 0.97, 1.0)},
	MUD: {"id": MUD, "name": "Mud", "solid": true, "opaque": true, "placeable": false, "color": Color(0.32, 0.27, 0.19)},
	LOOSE_STONE: {"id": LOOSE_STONE, "name": "Loose stone", "solid": false, "opaque": false, "placeable": false, "decoration": true, "color": Color.GRAY},
	CRAFTING_TABLE: {
		"id": CRAFTING_TABLE, "name": "Crafting Table", "solid": true, "opaque": true,
		"placeable": true, "color": Color(0.48, 0.26, 0.13),
	},
	SAND: {"id": SAND, "name": "Sand", "solid": true, "opaque": true, "placeable": true, "color": Color(0.78, 0.70, 0.47)},
	GRAVEL: {"id": GRAVEL, "name": "Gravel", "solid": true, "opaque": true, "placeable": true, "color": Color(0.48, 0.49, 0.48)},
	SPRING: {
		"id": SPRING, "name": "Water source", "solid": false, "opaque": false,
		"placeable": false, "color": Color(0.12, 0.57, 0.78),
	},
	AIR: {
		"id": AIR,
		"name": "Air",
		"solid": false,
		"opaque": false,
		"placeable": false,
		"color": Color(0.0, 0.0, 0.0, 0.0),
	},
	GRASS: {
		"id": GRASS,
		"name": "Grass",
		"solid": true,
		"opaque": true,
		"placeable": true,
		"color": GRASS_TOP_COLOR,
	},
	DIRT: {
		"id": DIRT,
		"name": "Dirt",
		"solid": true,
		"opaque": true,
		"placeable": true,
		"color": Color(0.47, 0.35, 0.23),
	},
	STONE: {
		"id": STONE,
		"name": "Stone",
		"solid": true,
		"opaque": true,
		"placeable": true,
		"color": Color(0.52, 0.53, 0.55),
	},
	WOOD: {
		"id": WOOD,
		"name": "Wood",
		"solid": true,
		"opaque": true,
		"placeable": true,
		"color": Color(0.42, 0.30, 0.17),
	},
	LEAVES: {
		"id": LEAVES,
		"name": "Leaves",
		"solid": true,
		"opaque": true,
		"placeable": true,
		"color": Color(0.22, 0.49, 0.22),
	},
	PLANKS: {
		"id": PLANKS,
		"name": "Wooden Planks",
		"solid": true,
		"opaque": true,
		"placeable": true,
		"color": Color(0.70, 0.54, 0.32),
	},
	COBBLESTONE: {
		"id": COBBLESTONE,
		"name": "Cobblestone",
		"solid": true,
		"opaque": true,
		"placeable": true,
		"color": Color(0.44, 0.45, 0.46),
	},
	TALL_GRASS: {
		"id": TALL_GRASS,
		"name": "Tall Grass",
		"solid": false,
		"opaque": false,
		"placeable": false,
		"decoration": true,
		"color": Color(0.31, 0.60, 0.24),
	},
	FLOWER_RED: {
		"id": FLOWER_RED,
		"name": "Red Flower",
		"solid": false,
		"opaque": false,
		"placeable": false,
		"decoration": true,
		"color": Color(0.82, 0.28, 0.32),
	},
	FLOWER_YELLOW: {
		"id": FLOWER_YELLOW,
		"name": "Yellow Flower",
		"solid": false,
		"opaque": false,
		"placeable": false,
		"decoration": true,
		"color": Color(0.92, 0.82, 0.35),
	},
	FLOWER_BLUE: {
		"id": FLOWER_BLUE,
		"name": "Blue Flower",
		"solid": false,
		"opaque": false,
		"placeable": false,
		"decoration": true,
		"color": Color(0.42, 0.55, 0.88),
	},
	BUSH: {
		"id": BUSH,
		"name": "Bush",
		"solid": false,
		"opaque": false,
		"placeable": false,
		"decoration": true,
		"color": Color(0.24, 0.47, 0.25),
	},
	SHORT_GRASS: {
		"id": SHORT_GRASS, "name": "Short Grass", "solid": false, "opaque": false,
		"placeable": false, "decoration": true, "color": Color("#477b3c"),
	},
	DECOR_SHRUB: {
		"id": DECOR_SHRUB, "name": "Shrub", "solid": false, "opaque": false,
		"placeable": false, "decoration": true, "color": Color("#365f38"),
	},
	BERRY_BUSH: {
		"id": BERRY_BUSH, "name": "Berry Bush", "solid": false, "opaque": false,
		"placeable": false, "decoration": true, "color": Color("#355f35"),
	},
	WILD_CARROT: {
		"id": WILD_CARROT, "name": "Wild Carrot", "solid": false, "opaque": false,
		"placeable": false, "decoration": true, "color": Color("#4f843c"),
	},
	WILD_POTATO: {
		"id": WILD_POTATO, "name": "Wild Potato", "solid": false, "opaque": false,
		"placeable": false, "decoration": true, "color": Color("#52733d"),
	},
	WILD_TOMATO: {
		"id": WILD_TOMATO, "name": "Wild Tomato", "solid": false, "opaque": false,
		"placeable": false, "decoration": true, "color": Color("#47753c"),
	},
	NATURAL_OAK: {"id": NATURAL_OAK, "name": "Oak Tree", "solid": true, "opaque": false, "placeable": false, "tree": true, "color": Color("#76502e")},
	NATURAL_CONIFER: {"id": NATURAL_CONIFER, "name": "Conifer", "solid": true, "opaque": false, "placeable": false, "tree": true, "color": Color("#68462d")},
	NATURAL_PALM: {"id": NATURAL_PALM, "name": "Coconut Palm", "solid": true, "opaque": false, "placeable": false, "tree": true, "color": Color("#8b6034")},
	NATURAL_TRUNK: {"id": NATURAL_TRUNK, "name": "Tree Trunk", "solid": true, "opaque": false, "placeable": false, "tree": true, "color": Color("#76502e")},
	NATURAL_DEAD_TREE: {"id": NATURAL_DEAD_TREE, "name": "Dead Tree", "solid": true, "opaque": false, "placeable": false, "tree": true, "color": Color("#6b5a44")},
	NATURAL_CACTUS: {"id": NATURAL_CACTUS, "name": "Cactus", "solid": true, "opaque": false, "placeable": false, "tree": true, "color": Color("#4f7a45")},
	NATURAL_BIRCH: {"id": NATURAL_BIRCH, "name": "Birch", "solid": true, "opaque": false, "placeable": false, "tree": true, "color": Color("#d8c7a0")},
	NATURAL_WILLOW: {"id": NATURAL_WILLOW, "name": "Willow", "solid": true, "opaque": false, "placeable": false, "tree": true, "color": Color("#6f8a4a")},
	NATURAL_REED: {"id": NATURAL_REED, "name": "Reed", "solid": false, "opaque": false, "placeable": false, "tree": true, "color": Color("#7a9a55")},
	NATURAL_FERN: {"id": NATURAL_FERN, "name": "Fern", "solid": false, "opaque": false, "placeable": false, "tree": true, "color": Color("#4f7a40")},
	MELON: {"id": MELON, "name": "Melon", "solid": true, "opaque": true, "placeable": true, "color": Color("#4e6b3c")},
}

## id-indexed property tables. Generation and navigation ask for solid/opaque/
## decoration thousands of times per frame, so avoid nested dictionary lookups.
static var _solid_lookup := PackedByteArray()
static var _opaque_lookup := PackedByteArray()
static var _decoration_lookup := PackedByteArray()

static func _ensure_lookups() -> void:
	if _solid_lookup.size() == 256:
		return
	_solid_lookup.resize(256)
	_opaque_lookup.resize(256)
	_decoration_lookup.resize(256)
	for key: int in DEFINITIONS.keys():
		if bool(DEFINITIONS[key]["solid"]):
			_solid_lookup[key] = 1
		if bool(DEFINITIONS[key]["opaque"]):
			_opaque_lookup[key] = 1
		if bool(DEFINITIONS[key].get("decoration", false)):
			_decoration_lookup[key] = 1

static func is_valid(block_id: int) -> bool:
	return DEFINITIONS.has(block_id)

static func get_display_name(block_id: int) -> String:
	if not DEFINITIONS.has(block_id):
		return "Unknown"
	return String(DEFINITIONS[block_id]["name"])

static func is_solid(block_id: int) -> bool:
	_ensure_lookups()
	return block_id >= 0 and block_id < 256 and _solid_lookup[block_id] == 1

static func is_opaque(block_id: int) -> bool:
	_ensure_lookups()
	return block_id >= 0 and block_id < 256 and _opaque_lookup[block_id] == 1

## Decorations are non-solid vegetation rendered as instanced quads.
static func is_decoration(block_id: int) -> bool:
	_ensure_lookups()
	return block_id >= 0 and block_id < 256 and _decoration_lookup[block_id] == 1

static func is_tree(block_id: int) -> bool:
	return bool(DEFINITIONS.get(block_id, {}).get("tree", false))

## Air and decorations can be walked through.
static func is_passable(block_id: int) -> bool:
	return block_id == AIR or is_decoration(block_id)

static func is_placeable(block_id: int) -> bool:
	if not DEFINITIONS.has(block_id):
		return false
	return bool(DEFINITIONS[block_id]["placeable"])

static func get_color(block_id: int) -> Color:
	if not DEFINITIONS.has(block_id):
		return Color.MAGENTA
	return DEFINITIONS[block_id]["color"]

## Grass uses a green top, dirt-ish sides and a dirt bottom for a bit of variety.
static func get_face_color(block_id: int, face_normal: Vector3i) -> Color:
	if block_id == GRASS:
		if face_normal.y > 0:
			return GRASS_TOP_COLOR
		if face_normal.y < 0:
			return get_color(DIRT)
		return GRASS_SIDE_COLOR
	if block_id == CRAFTING_TABLE and face_normal.y > 0:
		return TABLE_TOP_COLOR
	return get_color(block_id)

static func is_crop(id: int) -> bool:
	return (id >= WHEAT and id <= TOMATO) or id == MELON

static func is_water(id: int) -> bool:
	return id == SPRING or is_flowing_water(id)

static func is_flowing_water(id: int) -> bool:
	return id >= FLOW_FIRST and id <= FLOW_LAST

static func water_level(id: int) -> int:
	return 8 if id == SPRING else (id - FLOW_FIRST + 1 if is_flowing_water(id) else 0)

static func flowing_water_id(level: int) -> int:
	return FLOW_FIRST + clampi(level, 1, 8) - 1 if level > 0 else AIR
