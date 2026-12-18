class_name DailyRoutine
extends RefCounted
## Seeded clock preferences supplement the executor's reserve priorities.

const EVENING_ENERGY := 50.0
const NIGHT_ENERGY := 72.0
const DAYTIME_WAKE_ENERGY := 88.0
const GROUND_WAKE_ENERGY := 80.0

static func phase(clock: SimulationClock, actor_id: String) -> String:
	var offset := int(NpcDefinition.seed_id(actor_id).hash() % 61) - 30
	var minute := posmod(clock.minute_of_day() + offset, SimulationClock.DAY_MINUTES)
	if minute < 360 or minute >= 1320:
		return "night"
	if minute < 540:
		return "morning"
	if minute < 1140:
		return "day"
	return "evening"

static func prefers_sleep(phase_name: String, energy: float) -> bool:
	return (phase_name == "night" and energy <= NIGHT_ENERGY) or (phase_name == "evening" and energy <= EVENING_ENERGY)

static func rested_for_day(phase_name: String, energy: float) -> bool:
	return energy >= DAYTIME_WAKE_ENERGY and phase_name in ["morning", "day"]
