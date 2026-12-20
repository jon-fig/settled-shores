class_name Crops
extends RefCounted
## Growth and yields are expressed in wet calendar minutes. Stage zero is a
## seedling and the last stage is reached only at full maturity.

const DAY := SimulationClock.DAY_MINUTES
const TYPES := {
	"wheat": {"name": "Wheat", "block": Blocks.WHEAT, "seed": "wheat_seed", "minutes": 3 * DAY, "stages": 4, "min_moisture": 0, "yield": {"wheat": 2, "wheat_seed": 2}, "regrow_stage": -1},
	"carrot": {"name": "Carrots", "block": Blocks.CARROT, "seed": "carrot_seeds", "minutes": 2 * DAY, "stages": 4, "min_moisture": 0, "yield": {"carrot": 3, "carrot_seeds": 1}, "regrow_stage": -1},
	"potato": {"name": "Potatoes", "block": Blocks.POTATO, "seed": "potato_seeds", "minutes": 3 * DAY, "stages": 4, "min_moisture": 0, "yield": {"potato": 3, "potato_seeds": 1}, "regrow_stage": -1},
	"tomato": {"name": "Tomatoes", "block": Blocks.TOMATO, "seed": "tomato_seeds", "minutes": 4 * DAY, "stages": 4, "min_moisture": 0, "yield": {"tomato": 3, "tomato_seeds": 1}, "regrow_stage": 2},
	"melon": {"name": "Melons", "block": Blocks.MELON, "seed": "melon_seeds", "minutes": 5 * DAY, "stages": 4, "min_moisture": 0, "yield": {"melon_slice": 3, "melon_seeds": 1}, "regrow_stage": -1},
}

static func from_seed(item: String) -> String:
	# Keep tomato seeds already present in older saves plantable.
	if item == "tomato_seed":
		return "tomato"
	for id: String in TYPES:
		if TYPES[id].seed == item:
			return id
	return ""

## Crop harvests return one seed plus a stable cell/seed-based chance at a
## second seed, matching wild harvest's deterministic yield convention.
static func harvest_yield(crop: String, cell: Vector3i, world_seed: int) -> Dictionary:
	if not TYPES.has(crop):
		return {}
	var result: Dictionary = TYPES[crop]["yield"].duplicate()
	if crop != "wheat" and Items._yield_roll(cell, world_seed, 43) < 0.5:
		var seed := String(TYPES[crop].seed)
		result[seed] = int(result.get(seed, 0)) + 1
	return result

static func from_block(block: int) -> String:
	for id: String in TYPES:
		if TYPES[id].block == block:
			return id
	return ""
