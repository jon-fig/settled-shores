class_name Crops
extends RefCounted
## Growth and yields are expressed in wet calendar minutes. Stage zero is a
## seedling and the last stage is reached only at full maturity.

const DAY := SimulationClock.DAY_MINUTES
const TYPES := {
	"wheat": {"name": "Wheat", "block": Blocks.WHEAT, "seed": "wheat_seed", "minutes": 3 * DAY, "stages": 4, "min_moisture": 0, "yield": {"wheat": 2, "wheat_seed": 2}, "regrow_stage": -1},
	"carrot": {"name": "Carrots", "block": Blocks.CARROT, "seed": "carrot", "minutes": 2 * DAY, "stages": 4, "min_moisture": 0, "yield": {"carrot": 3}, "regrow_stage": -1},
	"potato": {"name": "Potatoes", "block": Blocks.POTATO, "seed": "potato", "minutes": 3 * DAY, "stages": 4, "min_moisture": 0, "yield": {"potato": 3}, "regrow_stage": -1},
	"tomato": {"name": "Tomatoes", "block": Blocks.TOMATO, "seed": "tomato_seed", "minutes": 4 * DAY, "stages": 4, "min_moisture": 0, "yield": {"tomato": 3, "tomato_seed": 1}, "regrow_stage": 2},
}

static func from_seed(item: String) -> String:
	for id: String in TYPES:
		if TYPES[id].seed == item:
			return id
	return ""

static func from_block(block: int) -> String:
	for id: String in TYPES:
		if TYPES[id].block == block:
			return id
	return ""
