class_name EditProfiler
extends RefCounted
## Lightweight timings for the block-editing pipeline.
##
## Only the most recent edits are kept (a few KB at most), so this can stay on
## in normal play. Times are recorded with Time.get_ticks_usec() and exposed in
## milliseconds for the `edit_stats` console command.

const MAX_SAMPLES := 64

## Newest last: {total_us, mesh_us, collision_us, chunks}
var samples: Array[Dictionary] = []

func record(total_us: int, mesh_us: int, collision_us: int, chunks: int) -> void:
	samples.append({
		"total_us": total_us,
		"mesh_us": mesh_us,
		"collision_us": collision_us,
		"chunks": chunks,
	})
	while samples.size() > MAX_SAMPLES:
		samples.pop_front()

func clear() -> void:
	samples.clear()

func get_stats() -> Dictionary:
	if samples.is_empty():
		return {
			"count": 0,
			"last_ms": 0.0,
			"average_ms": 0.0,
			"worst_ms": 0.0,
			"mesh_ms": 0.0,
			"collision_ms": 0.0,
			"chunks": 0.0,
			"last_mesh_ms": 0.0,
			"last_collision_ms": 0.0,
			"last_chunks": 0,
		}

	var total := 0
	var mesh := 0
	var collision := 0
	var chunks := 0
	var worst := 0
	for sample: Dictionary in samples:
		total += int(sample["total_us"])
		mesh += int(sample["mesh_us"])
		collision += int(sample["collision_us"])
		chunks += int(sample["chunks"])
		worst = maxi(worst, int(sample["total_us"]))

	var last: Dictionary = samples[samples.size() - 1]
	var count := samples.size()
	return {
		"count": count,
		"last_ms": float(last["total_us"]) / 1000.0,
		"average_ms": float(total) / float(count) / 1000.0,
		"worst_ms": float(worst) / 1000.0,
		"mesh_ms": float(mesh) / float(count) / 1000.0,
		"collision_ms": float(collision) / float(count) / 1000.0,
		"chunks": float(chunks) / float(count),
		"last_mesh_ms": float(last["mesh_us"]) / 1000.0,
		"last_collision_ms": float(last["collision_us"]) / 1000.0,
		"last_chunks": int(last["chunks"]),
	}

## Text shown by the `edit_stats` command.
func report() -> String:
	var stats := get_stats()
	if int(stats["count"]) == 0:
		return "No block edits recorded yet."
	return "\n".join([
		"Edits: %d sampled (newest last)" % int(stats["count"]),
		"Last edit: %.2f ms (mesh %.2f, collision %.2f, %d chunk%s)" % [
			stats["last_ms"],
			stats["last_mesh_ms"],
			stats["last_collision_ms"],
			int(stats["last_chunks"]),
			"" if int(stats["last_chunks"]) == 1 else "s",
		],
		"Average: %.2f ms   worst: %.2f ms" % [stats["average_ms"], stats["worst_ms"]],
		"Average mesh: %.2f ms   collision: %.2f ms   chunks/edit: %.2f" % [
			stats["mesh_ms"], stats["collision_ms"], stats["chunks"],
		],
	])
