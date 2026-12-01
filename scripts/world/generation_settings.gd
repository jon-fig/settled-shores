class_name GenerationSettings
extends RefCounted
## User-facing natural-world controls for the default island generator (version 9).
##
## One normalized dictionary flows from the new-world menu through
## [VoxelWorld.generate], [WorldGenerator] and the save file. Values are
## deterministic inputs only: the same seed and settings always produce the same
## voxels. An empty [member allowed_biomes] means the Automatic palette, which
## is restricted to the two temperate climates of an ordinary island. Version 9
## changed the terrain composition, so the settings format is versioned too and
## Round 1 prototype settings are rejected on load instead of being reinterpreted.

const FORMAT_VERSION := 3

const BIOME_IDS := ["plains", "temperate_forest", "wetlands", "desert", "snowy_highlands"]
const BIOME_LABELS := {
	"plains": "Plains",
	"temperate_forest": "Temperate forest",
	"wetlands": "Wetlands",
	"desert": "Desert",
	"snowy_highlands": "Snowy highlands",
}
const WATER_FEATURES := ["none", "river", "lake", "mixed"]
const WATER_LABELS := {
	"none": "None (ocean only)",
	"river": "River",
	"lake": "Lake",
	"mixed": "Mixed (river and lake)",
}

## Balanced temperate island: broad lowlands, gentle hills and distinct woods.
const DEFAULTS := {
	"allowed_biomes": [],
	"land_coverage": 0.62,
	"relief": 0.18,
	"mountains": 0.0,
	"forest": 0.28,
	"vegetation": 0.30,
	"water": "river",
}

## Coherent island types shown by the normal creation menu. The individual
## values stay serializable for developer tooling and future advanced controls.
const PRESETS := {
	"temperate": {
		"label": "Temperate — Default",
		"allowed_biomes": [],
		"land_coverage": 0.62,
		"relief": 0.18,
		"mountains": 0.0,
		"forest": 0.28,
		"vegetation": 0.30,
		"water": "river",
	},
	"highland": {
		"label": "Highland",
		"allowed_biomes": ["plains", "temperate_forest", "snowy_highlands"],
		"land_coverage": 0.66,
		"relief": 0.42,
		"mountains": 0.45,
		"forest": 0.38,
		"vegetation": 0.24,
		"water": "mixed",
	},
	"tropical": {
		"label": "Tropical",
		"allowed_biomes": ["plains", "temperate_forest"],
		"land_coverage": 0.68,
		"relief": 0.16,
		"mountains": 0.0,
		"forest": 0.48,
		"vegetation": 0.40,
		"water": "mixed",
	},
	"arid": {
		"label": "Arid",
		"allowed_biomes": ["desert"],
		"land_coverage": 0.68,
		"relief": 0.20,
		"mountains": 0.10,
		"forest": 0.06,
		"vegetation": 0.08,
		"water": "lake",
	},
}
const PRESET_ORDER := ["temperate", "highland", "tropical", "arid"]

## Returns a fresh, complete defaults dictionary.
static func defaults() -> Dictionary:
	return DEFAULTS.duplicate(true)

## Returns a preset dictionary by key, or the defaults.
static func preset(key: String) -> Dictionary:
	if PRESETS.has(key):
		return normalized(PRESETS[key])
	return defaults()

## Coerces a partial or user-edited dictionary into the complete bounded schema.
## Unknown keys are dropped, numbers are clamped and invalid entries fall back.
static func normalized(raw: Variant) -> Dictionary:
	var result := defaults()
	result["format_version"] = FORMAT_VERSION
	if typeof(raw) != TYPE_DICTIONARY:
		return result
	var source: Dictionary = raw
	if source.has("allowed_biomes"):
		result["allowed_biomes"] = _normalize_biomes(source["allowed_biomes"])
	for key: String in ["land_coverage", "relief", "mountains", "forest", "vegetation"]:
		if source.has(key) and _is_number(source[key]):
			result[key] = clampf(float(source[key]), 0.0, 1.0)
	if source.has("water") and source["water"] is String and WATER_FEATURES.has(String(source["water"])):
		result["water"] = String(source["water"])
	return result

## Validates an already-serialised settings dictionary. Returns "" when valid.
static func validate(raw: Variant) -> String:
	if typeof(raw) != TYPE_DICTIONARY:
		return "generation settings are malformed"
	var source: Dictionary = raw
	if not Items.whole(source.get("format_version", -1), FORMAT_VERSION, FORMAT_VERSION):
		return "generation settings come from an incompatible terrain version"
	var allowed: Variant = source.get("allowed_biomes", [])
	if not allowed is Array or (allowed as Array).size() > BIOME_IDS.size():
		return "generation settings have an invalid biome list"
	var seen := {}
	for entry: Variant in allowed:
		if not entry is String or not BIOME_IDS.has(String(entry)) or seen.has(String(entry)):
			return "generation settings contain an unknown biome"
		seen[String(entry)] = true
	for key: String in ["land_coverage", "relief", "mountains", "forest", "vegetation"]:
		if not source.has(key) or not _is_number(source[key]):
			return "generation settings are missing '%s'" % key
		var value := float(source[key])
		if not is_finite(value) or value < 0.0 or value > 1.0:
			return "generation setting '%s' is out of range" % key
	if not WATER_FEATURES.has(String(source.get("water", ""))):
		return "generation settings have an unknown water feature"
	return ""

## Chooses the world-level biome palette before any local placement.
## Explicit lists are respected exactly. Automatic never introduces wetlands,
## desert or snow into an ordinary island: only plains and temperate forest may
## coexist there, with at most two entries for a small map.
static func choose_palette(settings: Dictionary, world_seed: int) -> Array:
	var normalized_settings := normalized(settings)
	var allowed: Array = (normalized_settings["allowed_biomes"] as Array).duplicate()
	if allowed.is_empty():
		allowed = ["plains", "temperate_forest"]
	var dominant_pool: Array = []
	for id: String in allowed:
		if id in ["plains", "temperate_forest"]:
			dominant_pool.append(id)
	if dominant_pool.is_empty():
		for id: String in allowed:
			if id == "wetlands":
				dominant_pool.append(id)
	if dominant_pool.is_empty():
		dominant_pool = allowed.duplicate()
	var dominant: String = String(dominant_pool[_index_from_seed(world_seed, 17, dominant_pool.size())])
	var palette: Array = [dominant]
	# An explicitly allowed snowy highlands region is always represented when the
	# player also allowed a temperate neighbour, so rugged presets reliably have
	# a climate+elevation zone where snow can appear.
	if allowed.size() > 1 and allowed.has("snowy_highlands") and not palette.has("snowy_highlands"):
		palette.append("snowy_highlands")
		return palette
	if allowed.size() > 1 and _hash01(world_seed, 29) < 0.55:
		# A compatible neighbour is chosen deterministically; never all the
		# remaining biomes at once. Automatic only ever sees the temperate pair.
		var candidates: Array = []
		var weights: Array = []
		for id: String in allowed:
			if id == dominant:
				continue
			candidates.append(id)
			weights.append(_secondary_weight(id, dominant))
		var total := 0.0
		for weight: Variant in weights:
			total += float(weight)
		var roll := _hash01(world_seed, 31) * total
		var picked := String(candidates[candidates.size() - 1])
		for index in range(candidates.size()):
			roll -= float(weights[index])
			if roll <= 0.0:
				picked = String(candidates[index])
				break
		palette.append(picked)
	return palette

## A readable summary for diagnostics and the developer overlay.
static func describe(settings: Dictionary) -> String:
	var value := normalized(settings)
	var biomes := "Automatic"
	if not (value["allowed_biomes"] as Array).is_empty():
		var labels: Array = []
		for id: String in value["allowed_biomes"]:
			labels.append(String(BIOME_LABELS.get(id, id)))
		biomes = ", ".join(labels)
	return "biomes %s; land %d%%, relief %d%%, mountains %d%%, forest %d%%, ground %d%%, water %s" % [
		biomes,
		roundi(float(value["land_coverage"]) * 100.0),
		roundi(float(value["relief"]) * 100.0),
		roundi(float(value["mountains"]) * 100.0),
		roundi(float(value["forest"]) * 100.0),
		roundi(float(value["vegetation"]) * 100.0),
		String(value["water"]),
	]

static func _normalize_biomes(raw: Variant) -> Array:
	var result: Array = []
	if not raw is Array:
		return result
	for entry: Variant in raw:
		if entry is String and BIOME_IDS.has(String(entry)) and not result.has(String(entry)):
			result.append(String(entry))
	# Preserve the canonical order so serialised settings are stable.
	var ordered: Array = []
	for id: String in BIOME_IDS:
		if result.has(id):
			ordered.append(id)
	return ordered

static func _secondary_weight(id: String, dominant: String) -> float:
	# Only used by the Automatic temperate palette. Explicit lists still pick a
	# secondary deterministically, but those weights keep exotic climates rare
	# even when a player allows several at once.
	match id:
		"temperate_forest":
			return 0.70 if dominant == "plains" else 0.28
		"plains":
			return 0.70
		"wetlands":
			return 0.16
		"desert":
			return 0.07
		"snowy_highlands":
			return 0.05
	return 0.05

static func _index_from_seed(world_seed: int, salt: int, size: int) -> int:
	if size <= 1:
		return 0
	return int(_hash01(world_seed, salt) * float(size)) % size

static func _is_number(value: Variant) -> bool:
	return value is float or value is int

## Stable 0..1 hash used for deterministic palette selection.
static func _hash01(world_seed: int, salt: int) -> float:
	var h: int = world_seed * 83492791 ^ salt * 2654435761
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0x7FFFFFFF) / float(0x7FFFFFFF)
