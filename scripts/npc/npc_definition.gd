class_name NpcDefinition
extends RefCounted
## Data-driven villager definitions (names, appearance, dialogue).
##
## Appearances are plain dictionaries of hex color strings so they serialize to
## JSON without engine-specific value types. The model parses them; invalid
## values fall back to safe defaults, so a save cannot produce invisible or
## invalid characters.

const SKIN_FALLBACK := "#e0b088"
const SHIRT_FALLBACK := "#5f7fa8"
const PANTS_FALLBACK := "#3b4256"
const HAIR_FALLBACK := "#3a2a20"
const SHOES_FALLBACK := "#2b2b2f"

const DEFAULT_VILLAGERS := [
	{
		"id": "vlg_1",
		"name": "Ada",
		"appearance": {
			"skin": "#e6b78c",
			"shirt": "#b8544a",
			"pants": "#36445f",
			"hair": "#4a2f20",
			"shoes": "#2c2b2e",
		},
		"greeting": "The hills are quiet today. Good weather for building.",
		"responses": [
			"Ada: I keep an eye on the taller trees. Their leaves are solid, so mind your head.",
			"Ada: If you get wedged in a canopy, break a leaf or use unstuck in the console.",
		],
	},
	{
		"id": "vlg_2",
		"name": "Milo",
		"appearance": {
			"skin": "#c98d63",
			"shirt": "#4f7b57",
			"pants": "#5a4632",
			"hair": "#7a5a34",
			"shoes": "#332f28",
		},
		"greeting": "Morning! Have you seen the tall trees up on the ridge?",
		"responses": [
			"Milo: I walked the whole plateau this morning. No cliffs worth falling off, thankfully.",
			"Milo: Strange, the world feels bigger every time I look at it.",
		],
	},
	{
		"id": "vlg_3",
		"name": "Tess",
		"appearance": {
			"skin": "#f0c9a6",
			"shirt": "#8a6bb0",
			"pants": "#3d4b4a",
			"hair": "#232323",
			"shoes": "#3a3a3f",
		},
		"greeting": "Hello there. Careful where you jump — some canopies are taller than they look.",
		"responses": [
			"Tess: I'm testing the paths between the trees. The ground changes when you least expect it.",
			"Tess: If a route closes, I find another. That's the whole trick, really.",
		],
	},
]

## Extra names used by `npc_spawn` after the three named villagers.
const EXTRA_NAMES := ["Nia", "Rook", "Pip", "Juno", "Bram", "Ivy", "Sol", "Leo"]

const SHIRT_PALETTE := [
	"#b8544a", "#4f7b57", "#8a6bb0", "#3f7f9e", "#c08a3e", "#9e5b7d",
]
const SKIN_PALETTE := ["#f0c9a6", "#e6b78c", "#c98d63", "#a9704a", "#7d5236"]
const HAIR_PALETTE := ["#232323", "#3a2a20", "#4a2f20", "#7a5a34", "#8d8d8d"]
const PANTS_PALETTE := ["#36445f", "#5a4632", "#3d4b4a", "#3b4256"]

static func count() -> int:
	return DEFAULT_VILLAGERS.size()

## Deep copy so callers can modify ids without touching the constants.
static func default_entry(index: int) -> Dictionary:
	var safe_index := posmod(index, DEFAULT_VILLAGERS.size())
	return (DEFAULT_VILLAGERS[safe_index] as Dictionary).duplicate(true)

static func default_entries() -> Array:
	var entries: Array = []
	for index in range(DEFAULT_VILLAGERS.size()):
		entries.append(default_entry(index))
	return entries

static func extra_name(index: int) -> String:
	return String(EXTRA_NAMES[posmod(index, EXTRA_NAMES.size())])

## Builds a complete, valid appearance dictionary from arbitrary input.
static func sanitize_appearance(value: Variant) -> Dictionary:
	var source: Dictionary = value if typeof(value) == TYPE_DICTIONARY else {}
	return to_hex({
		"skin": parse_color(source.get("skin", SKIN_FALLBACK), Color(SKIN_FALLBACK)),
		"shirt": parse_color(source.get("shirt", SHIRT_FALLBACK), Color(SHIRT_FALLBACK)),
		"pants": parse_color(source.get("pants", PANTS_FALLBACK), Color(PANTS_FALLBACK)),
		"hair": parse_color(source.get("hair", HAIR_FALLBACK), Color(HAIR_FALLBACK)),
		"shoes": parse_color(source.get("shoes", SHOES_FALLBACK), Color(SHOES_FALLBACK)),
	})

## Deterministic appearance for console-spawned villagers.
static func random_appearance(seed_value: int) -> Dictionary:
	return {
		"skin": SKIN_PALETTE[absi(seed_value) % SKIN_PALETTE.size()],
		"shirt": SHIRT_PALETTE[absi(seed_value / 7) % SHIRT_PALETTE.size()],
		"pants": PANTS_PALETTE[absi(seed_value / 13) % PANTS_PALETTE.size()],
		"hair": HAIR_PALETTE[absi(seed_value / 3) % HAIR_PALETTE.size()],
		"shoes": SHOES_FALLBACK,
	}

## Parses a Color, a "#rrggbb" string or falls back.
static func parse_color(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value
	if typeof(value) == TYPE_STRING:
		var text := String(value).strip_edges()
		if text.is_valid_html_color():
			return Color.from_string(text, fallback)
		if text.begins_with("#") and text.length() == 7:
			return Color.from_string(text, fallback)
	return fallback

## Converts an appearance with Color values into JSON-safe hex strings.
static func to_hex(appearance: Dictionary) -> Dictionary:
	var result := {}
	for key: String in appearance.keys():
		var value: Variant = appearance[key]
		if value is Color:
			result[key] = "#" + (value as Color).to_html(false)
		else:
			result[key] = String(value)
	return result

static func canonical_id(id: String) -> String:
	var suffix := id.trim_prefix("villager_")
	if suffix != id and suffix.is_valid_int() and int(suffix) > 0:
		return "vlg_%d" % int(suffix)
	return id

## Preserve seeded behavior for existing numeric identities.
static func seed_id(id: String) -> String:
	var suffix := id.trim_prefix("vlg_")
	return "villager_" + suffix if suffix != id and suffix.is_valid_int() else id
