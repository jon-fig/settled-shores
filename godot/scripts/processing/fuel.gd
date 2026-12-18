class_name Fuel
extends RefCounted
## Central fuel table for processing stations.
##
## A unit of fuel is consumed one whole item at a time. Its burn time is a
## shared resource for every recipe at a station, so a long-smelting recipe and
## a quick one use the same seconds from the same log.

## Seconds of useful processing one unit provides. Higher tiers deliberately
## reward processing: charcoal lasts more than twice as long as the log it
## was made from, but costs a furnace cycle.
const BURN_SECONDS := {
	"stick": 3.0,
	"plank": 6.0,
	"log": 18.0,
	"charcoal": 40.0,
}

## Preferred order when an NPC or automatic helper tops up a furnace: the
## shortest fuel that still covers one charcoal cycle first, so charcoal and
## long logs are not wasted on an eight second job.
const PREFERENCE := ["plank", "stick", "log", "charcoal"]

static func is_fuel(item: String) -> bool:
	return BURN_SECONDS.has(item)

static func burn_seconds(item: String) -> float:
	return float(BURN_SECONDS.get(item, 0.0))

static func longest_burn() -> float:
	var longest := 0.0
	for seconds: float in BURN_SECONDS.values():
		longest = maxf(longest, seconds)
	return longest

static func label(item: String) -> String:
	return "%s · %s" % [Items.label(item), _duration_text(burn_seconds(item))]

static func _duration_text(seconds: float) -> String:
	if is_equal_approx(seconds, roundf(seconds)):
		return "%d s" % roundi(seconds)
	return "%.1f s" % seconds
