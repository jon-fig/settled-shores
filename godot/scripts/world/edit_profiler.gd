class_name EditProfiler
extends RefCounted
## Lightweight timings for the block-editing and pickup pipeline.
##
## Only the most recent edits are kept (a few KB at most), so this can stay on
## in normal play. Times are recorded with Time.get_ticks_usec() and exposed in
## milliseconds for the `edit_stats` console command.
##
## Edit latency is split into the parts that actually run on the main thread:
## validation/writes, chunk mesh generation, mesh assignment to the renderer,
## collision-shape replacement and optional vegetation rebuilding. Ground-item
## pickups are recorded separately so an expensive inventory transaction is not
## mistaken for a mesh cost.

const MAX_SAMPLES := 64
const MAX_PICKUP_SAMPLES := 32

## Newest last: {total_us, mesh_us, collision_us, chunks, vegetation_us,
## mesh_build_us, mesh_assign_us}
var samples: Array[Dictionary] = []
## Newest last: {total_us, stacks, units}
var pickup_samples: Array[Dictionary] = []

func record(
	total_us: int,
	mesh_us: int,
	collision_us: int,
	chunks: int,
	vegetation_us := 0,
	mesh_build_us := -1,
	mesh_assign_us := -1
) -> void:
	if mesh_build_us < 0:
		mesh_build_us = mesh_us
	if mesh_assign_us < 0:
		mesh_assign_us = 0
	samples.append({
		"total_us": total_us,
		"mesh_us": mesh_us,
		"collision_us": collision_us,
		"chunks": chunks,
		"vegetation_us": vegetation_us,
		"mesh_build_us": mesh_build_us,
		"mesh_assign_us": mesh_assign_us,
	})
	while samples.size() > MAX_SAMPLES:
		samples.pop_front()

func record_pickup(total_us: int, stacks: int, units: int) -> void:
	pickup_samples.append({"total_us": total_us, "stacks": stacks, "units": units})
	while pickup_samples.size() > MAX_PICKUP_SAMPLES:
		pickup_samples.pop_front()

func clear() -> void:
	samples.clear()
	pickup_samples.clear()

const _EMPTY_EDIT_STATS := {
	"count": 0,
	"last_ms": 0.0,
	"average_ms": 0.0,
	"worst_ms": 0.0,
	"mesh_ms": 0.0,
	"collision_ms": 0.0,
	"vegetation_ms": 0.0,
	"mesh_build_ms": 0.0,
	"mesh_assign_ms": 0.0,
	"chunks": 0.0,
	"last_mesh_ms": 0.0,
	"last_collision_ms": 0.0,
	"last_vegetation_ms": 0.0,
	"last_mesh_build_ms": 0.0,
	"last_mesh_assign_ms": 0.0,
	"last_chunks": 0,
	"pickup_count": 0,
	"pickup_last_ms": 0.0,
	"pickup_average_ms": 0.0,
	"pickup_worst_ms": 0.0,
	"last_pickup_stacks": 0,
	"last_pickup_units": 0,
}

func get_stats() -> Dictionary:
	if samples.is_empty() and pickup_samples.is_empty():
		return _EMPTY_EDIT_STATS.duplicate()

	var stats := _EMPTY_EDIT_STATS.duplicate()
	if not samples.is_empty():
		var total := 0
		var mesh := 0
		var collision := 0
		var vegetation := 0
		var mesh_build := 0
		var mesh_assign := 0
		var chunks := 0
		var worst := 0
		for sample: Dictionary in samples:
			total += int(sample["total_us"])
			mesh += int(sample["mesh_us"])
			collision += int(sample["collision_us"])
			vegetation += int(sample["vegetation_us"])
			mesh_build += int(sample["mesh_build_us"])
			mesh_assign += int(sample["mesh_assign_us"])
			chunks += int(sample["chunks"])
			worst = maxi(worst, int(sample["total_us"]))

		var last: Dictionary = samples[samples.size() - 1]
		var count := samples.size()
		stats["count"] = count
		stats["last_ms"] = float(last["total_us"]) / 1000.0
		stats["average_ms"] = float(total) / float(count) / 1000.0
		stats["worst_ms"] = float(worst) / 1000.0
		stats["mesh_ms"] = float(mesh) / float(count) / 1000.0
		stats["collision_ms"] = float(collision) / float(count) / 1000.0
		stats["vegetation_ms"] = float(vegetation) / float(count) / 1000.0
		stats["mesh_build_ms"] = float(mesh_build) / float(count) / 1000.0
		stats["mesh_assign_ms"] = float(mesh_assign) / float(count) / 1000.0
		stats["chunks"] = float(chunks) / float(count)
		stats["last_mesh_ms"] = float(last["mesh_us"]) / 1000.0
		stats["last_collision_ms"] = float(last["collision_us"]) / 1000.0
		stats["last_vegetation_ms"] = float(last["vegetation_us"]) / 1000.0
		stats["last_mesh_build_ms"] = float(last["mesh_build_us"]) / 1000.0
		stats["last_mesh_assign_ms"] = float(last["mesh_assign_us"]) / 1000.0
		stats["last_chunks"] = int(last["chunks"])

	if not pickup_samples.is_empty():
		var pickup_total := 0
		var pickup_worst := 0
		var stacks := 0
		var units := 0
		for sample: Dictionary in pickup_samples:
			pickup_total += int(sample["total_us"])
			pickup_worst = maxi(pickup_worst, int(sample["total_us"]))
			stacks += int(sample["stacks"])
			units += int(sample["units"])
		var pickup_count := pickup_samples.size()
		var last_pickup: Dictionary = pickup_samples[pickup_count - 1]
		stats["pickup_count"] = pickup_count
		stats["pickup_last_ms"] = float(last_pickup["total_us"]) / 1000.0
		stats["pickup_average_ms"] = float(pickup_total) / float(pickup_count) / 1000.0
		stats["pickup_worst_ms"] = float(pickup_worst) / 1000.0
		stats["last_pickup_stacks"] = int(last_pickup["stacks"])
		stats["last_pickup_units"] = int(last_pickup["units"])
	return stats

## Text shown by the `edit_stats` command.
func report() -> String:
	var stats := get_stats()
	if int(stats["count"]) == 0 and int(stats["pickup_count"]) == 0:
		return "No block edits recorded yet."
	var lines: Array[String] = []
	if int(stats["count"]) > 0:
		lines.append("Edits: %d sampled (newest last)" % int(stats["count"]))
		lines.append("Last edit: %.2f ms (build %.2f, assign %.2f, collision %.2f, vegetation %.2f, %d chunk%s)" % [
			stats["last_ms"],
			stats["last_mesh_build_ms"],
			stats["last_mesh_assign_ms"],
			stats["last_collision_ms"],
			stats["last_vegetation_ms"],
			int(stats["last_chunks"]),
			"" if int(stats["last_chunks"]) == 1 else "s",
		])
		lines.append("Average: %.2f ms   worst: %.2f ms" % [stats["average_ms"], stats["worst_ms"]])
		lines.append("Average build: %.2f ms   assign: %.2f ms   collision: %.2f ms   vegetation: %.2f ms   chunks/edit: %.2f" % [
			stats["mesh_build_ms"], stats["mesh_assign_ms"], stats["collision_ms"],
			stats["vegetation_ms"], stats["chunks"],
		])
	if int(stats["pickup_count"]) > 0:
		lines.append("Pickups: %d sampled   last %.2f ms (%d stack%s, %d unit%s)   avg %.2f ms   worst %.2f ms" % [
			int(stats["pickup_count"]), stats["pickup_last_ms"],
			int(stats["last_pickup_stacks"]), "" if int(stats["last_pickup_stacks"]) == 1 else "s",
			int(stats["last_pickup_units"]), "" if int(stats["last_pickup_units"]) == 1 else "s",
			stats["pickup_average_ms"], stats["pickup_worst_ms"],
		])
	return "\n".join(lines)
