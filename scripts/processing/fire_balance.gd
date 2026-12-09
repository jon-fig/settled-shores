class_name FireBalance
extends RefCounted
## Centralized fire pacing and presentation values, in simulation seconds.

const CAMPFIRE_INITIAL_BURN := 180.0
const CAMPFIRE_FUEL_CAPACITY := 360.0
const CAMPFIRE_IGNITION_SECONDS := 2.0
const TORCH_BURN_SECONDS := 300.0
const HEARTH_INITIAL_FUEL := 360.0
const HEARTH_FUEL_CAPACITY := 900.0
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

## Item stacks whose combined burn time covers `seconds`, for recovery after a
## fire source is dismantled.
static func items_for_seconds(seconds: float) -> Array:
	var result: Array = []
	# Find the best integer-second combination rather than greedily consuming
	# small units first (900 seconds is exactly ten charcoal, while 112 sticks
	# would strand four seconds).
	var target := clampi(floori(maxf(0.0, seconds)), 0, int(HEARTH_FUEL_CAPACITY))
	var best := PackedInt32Array()
	var previous_amount := PackedInt32Array()
	var previous_item: Array[String] = []
	best.resize(target + 1)
	previous_amount.resize(target + 1)
	previous_item.resize(target + 1)
	best.fill(-1)
	best[0] = 0
	for amount in range(1, target + 1):
		best[amount] = best[amount - 1]
		previous_amount[amount] = amount - 1
		for item: String in ["charcoal", "log", "plank", "stick"]:
			var item_seconds := int(REFUEL_SECONDS.get(item, 0.0))
			if item_seconds <= 0 or amount < item_seconds or best[amount - item_seconds] < 0:
				continue
			var recovered := best[amount - item_seconds] + item_seconds
			if recovered > best[amount]:
				best[amount] = recovered
				previous_amount[amount] = amount - item_seconds
				previous_item[amount] = item
	var counts := {}
	var cursor := target
	while cursor > 0:
		var item := previous_item[cursor]
		if item != "":
			counts[item] = int(counts.get(item, 0)) + 1
		cursor = previous_amount[cursor]
	for item: String in ["charcoal", "log", "plank", "stick"]:
		var count := int(counts.get(item, 0))
		var stack_limit := int(Items.DEFINITIONS[item].get("stack", 64))
		while count > 0:
			var stack_count := mini(count, stack_limit)
			result.append({"item": item, "count": stack_count})
			count -= stack_count
	return result
