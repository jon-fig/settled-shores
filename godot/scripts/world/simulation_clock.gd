class_name SimulationClock
extends RefCounted
## Time advances only by an explicit simulation tick. Setting the displayed
## hour does not apply elapsed time to hunger or other systems.

const DAY_MINUTES := 1440
const DEFAULT_DURATION := 1200.0
var total_minutes := 480.0
## Monotonic session time for expiring observations and conversations.
var active_seconds := 0.0
var day_seconds := DEFAULT_DURATION:
	set(value):
		if is_finite(value) and value >= 1.0 and value <= 86400.0:
			day_seconds = value

func advance(seconds: float, paused := false) -> float:
	if paused or not is_finite(seconds) or seconds <= 0.0:
		return 0.0
	var minutes := minutes_for(seconds)
	total_minutes += minutes
	active_seconds += seconds
	return minutes

func minutes_for(seconds: float) -> float:
	return seconds * DAY_MINUTES / day_seconds

func minute_of_day() -> int:
	return floori(total_minutes) % DAY_MINUTES

func day() -> int:
	return floori(total_minutes / DAY_MINUTES) + 1

func label() -> String:
	return "Day %d   %02d:%02d" % [day(), minute_of_day() / 60, minute_of_day() % 60]

func set_time(hour: int, minute: int) -> bool:
	if hour < 0 or hour > 23 or minute < 0 or minute > 59:
		return false
	total_minutes = (day() - 1) * DAY_MINUTES + hour * 60 + minute
	return true

func save_data() -> Dictionary:
	return {"minutes": total_minutes, "day_seconds": day_seconds}

func restore(raw: Variant) -> String:
	if not raw is Dictionary:
		return "Invalid world clock."
	for key: String in ["minutes", "day_seconds"]:
		var n: Variant = raw.get(key)
		if not (n is float or n is int) or not is_finite(float(n)):
			return "Invalid world clock."
	if raw.minutes < 0 or raw.minutes > 1e12 or raw.day_seconds < 1 or raw.day_seconds > 86400:
		return "World clock outside supported range."
	total_minutes = raw.minutes
	day_seconds = raw.day_seconds
	return ""
