class_name FireBalance
extends RefCounted
## Centralized fire pacing and presentation values, in simulation seconds.

const CAMPFIRE_INITIAL_BURN := 180.0
const CAMPFIRE_FUEL_CAPACITY := 360.0
const CAMPFIRE_IGNITION_SECONDS := 2.0
const TORCH_BURN_SECONDS := 300.0
const TORCH_IGNITION_SECONDS := 0.8
const TORCH_LIGHT_RANGE := 6.0
const CAMPFIRE_LIGHT_RANGE := 10.0
const FURNACE_LIGHT_RANGE := 4.0
const MAX_LOCAL_LIGHTS := 4

const REFUEL_SECONDS := {
	"stick": 8.0,
	"plank": 20.0,
	"log": 60.0,
	"charcoal": 90.0,
}

static func fuel_seconds(item: String) -> float:
	return float(REFUEL_SECONDS.get(item, 0.0))
