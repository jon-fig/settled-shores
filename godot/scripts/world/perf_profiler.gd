class_name PerfProfiler
extends RefCounted
## Opt-in, aggregated timing for the main-thread systems that can stall a frame.
##
## Disabled by default: every recorder is a cheap branch plus two clock reads.
## Nothing prints per operation. `report()` returns aggregated averages, worst
## cases, live gauges and a bounded log of threshold spikes, which is what the
## `profile` developer command prints. Times are microseconds internally and
## milliseconds in reports.

const SPIKE_MS := 8.0
const MAX_SPIKES := 32
## Rendered frames slower than this keep their per-frame attribution. The
## aggregate timings cannot say which sections caused one bad frame, so the
## Round 3 harness reads these snapshots instead of guessing.
const FRAME_SPIKE_MS := 20.0
const MAX_FRAME_SPIKES := 24
const SECTIONS := [
	"terrain_queue", "terrain_shape_construct", "terrain_shape_attach",
	"terrain_mesh_construct", "terrain_mesh_attach",
	"terrain_snapshot", "terrain_worker", "terrain_apply", "terrain_apply_step",
	"terrain_collision_apply", "terrain_mesh_construct_assign",
	"water_tick", "water_mesh", "water_mesh_build", "water_worker_prepare",
	"water_result_apply", "terrain_mesh", "terrain_mesh_assign", "collision",
	"farm_growth", "farm_visuals", "simulation", "chunk_rebuild", "edit", "pathfinding",
	"npc_tick", "boat", "save", "preparation",
	# Round 1 streaming attribution.
	"stream_step", "stream_region", "guarantee_ring", "villager_ring",
	"collision_only", "collision_only_geometry", "collision_only_tree",
	"tree_scan", "tree_visuals", "tree_collision", "release",
	# Round 3 queue-management attribution.
	"terrain_queue_wanted", "terrain_queue_collect", "terrain_queue_sort",
	"water_sort",
	# Structure placement is separately timed because lazy first-use resource
	# initialization can stall even when terrain edits are cheap.
	"furnace_place", "campfire_place", "torch_place", "hearth_place",
	"placement_validate", "placement_registry", "placement_visual",
	"structure_model_init", "structure_visual_attach", "structure_vegetation_queue",
	"fire_model_init", "fire_visual_attach",
]
## Counters recorded with [method add_count]: how many operations happened, not
## how long they took. Reported separately so a count never pollutes a timing.
const COUNTERS := [
	"collision_readiness_waits",
	"visual_chunk_builds", "collision_chunk_builds", "synchronous_water_builds",
	"stream_water_requests", "async_water_requests", "water_duplicate_requests",
	"water_stale_results", "water_results_discarded", "water_chunks_built",
	"guarantee_ring_builds", "villager_collision_builds", "released_chunks",
]

var enabled := false
var frame_count := 0
var frame_total_us := 0
var frame_worst_us := 0

var _sections: Dictionary = {}
var _gauges: Dictionary = {}
var _spikes: Array[Dictionary] = []
## Per-frame attribution for slow frames, oldest first.
var frame_spikes: Array[Dictionary] = []
var _frame_sections: Dictionary = {}

func set_enabled(value: bool) -> void:
	enabled = value
	if not enabled:
		reset()

func reset() -> void:
	_sections.clear()
	_gauges.clear()
	_spikes.clear()
	frame_spikes.clear()
	_frame_sections.clear()
	frame_count = 0
	frame_total_us = 0
	frame_worst_us = 0

## Records one completed operation. Ignored while profiling is off.
func record(section: String, microseconds: int) -> void:
	if not enabled:
		return
	var entry: Dictionary = _sections.get(section, {"count": 0, "total_us": 0, "worst_us": 0, "last_us": 0})
	entry["count"] = int(entry["count"]) + 1
	entry["total_us"] = int(entry["total_us"]) + microseconds
	entry["last_us"] = microseconds
	entry["worst_us"] = maxi(int(entry["worst_us"]), microseconds)
	_sections[section] = entry
	_frame_sections[section] = int(_frame_sections.get(section, 0)) + microseconds
	if microseconds >= int(SPIKE_MS * 1000.0):
		_add_spike(section, microseconds)

## Records an operation of which only the count matters (for example cells or
## chunks processed), without adding a timing sample.
func add_count(section: String, amount: int) -> void:
	if not enabled or amount == 0:
		return
	var entry: Dictionary = _sections.get(section, {"count": 0, "total_us": 0, "worst_us": 0, "last_us": 0})
	entry["count"] = int(entry["count"]) + amount
	_sections[section] = entry
	_frame_sections[section] = int(_frame_sections.get(section, 0)) + amount

## Latest value of a queue or backlog, reported as a gauge.
func set_gauge(name: String, value: int) -> void:
	if not enabled:
		return
	_gauges[name] = value

func gauge(name: String) -> int:
	return int(_gauges.get(name, 0))

## Records one whole frame so the report can compare a section against the
## frame total. Only frames slower than the spike threshold are logged.
func record_frame(microseconds: int) -> void:
	if not enabled:
		return
	frame_count += 1
	frame_total_us += microseconds
	frame_worst_us = maxi(frame_worst_us, microseconds)
	if microseconds >= int(SPIKE_MS * 1000.0):
		_add_spike("frame", microseconds)
	if microseconds >= int(FRAME_SPIKE_MS * 1000.0):
		_capture_frame_spike(microseconds)
	_frame_sections.clear()

## Keeps the sections, gauges and engine monitors that belong to one slow
## frame. Costs a few dictionary copies, and only for frames over the
## threshold, so ordinary frames pay nothing.
func _capture_frame_spike(microseconds: int) -> void:
	var sections := {}
	for name: String in _frame_sections:
		if int(_frame_sections[name]) > 0:
			sections[name] = float(_frame_sections[name]) / 1000.0
	frame_spikes.append({
		"frame": frame_count,
		"ms": float(microseconds) / 1000.0,
		"sections": sections,
		"gauges": _gauges.duplicate(),
		"monitors": {
			"process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			"physics_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
			"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			"video_mem_mib": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
			"static_mem_mib": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		},
	})
	while frame_spikes.size() > MAX_FRAME_SPIKES:
		frame_spikes.pop_front()

func _add_spike(section: String, microseconds: int) -> void:
	_spikes.append({"section": section, "us": microseconds, "frame": frame_count})
	while _spikes.size() > MAX_SPIKES:
		_spikes.pop_front()

func section_stats(section: String) -> Dictionary:
	var entry: Dictionary = _sections.get(section, {})
	if entry.is_empty():
		return {"count": 0, "total_ms": 0.0, "average_ms": 0.0, "worst_ms": 0.0, "last_ms": 0.0}
	var count := int(entry["count"])
	return {
		"count": count,
		"total_ms": float(entry["total_us"]) / 1000.0,
		"average_ms": float(entry["total_us"]) / float(maxi(1, count)) / 1000.0,
		"worst_ms": float(entry["worst_us"]) / 1000.0,
		"last_ms": float(entry["last_us"]) / 1000.0,
	}

## Bounded machine-readable summary for tests and tooling.
func summary() -> Dictionary:
	var sections := {}
	for name: String in SECTIONS:
		if _sections.has(name):
			sections[name] = section_stats(name)
	var counters := {}
	for name: String in COUNTERS:
		if _sections.has(name):
			counters[name] = int(_sections[name]["count"])
	var spike_summary: Array = []
	for spike: Dictionary in _spikes:
		spike_summary.append(spike.duplicate())
	return {
		"enabled": enabled,
		"sections": sections,
		"counters": counters,
		"gauges": _gauges.duplicate(),
		"frames": frame_count,
		"average_frame_ms": float(frame_total_us) / float(maxi(1, frame_count)) / 1000.0,
		"worst_frame_ms": float(frame_worst_us) / 1000.0,
		"spikes": spike_summary,
		"frame_spikes": frame_spikes.duplicate(true),
	}

func report() -> String:
	if not enabled:
		return "Profiling is off. Use `profile on` to start."
	var lines: Array[String] = ["Profiling (threshold %.1f ms):" % SPIKE_MS]
	for name: String in SECTIONS:
		if not _sections.has(name):
			continue
		var stats := section_stats(name)
		lines.append("  %-14s count %-6d avg %7.2f ms  worst %7.2f ms  last %6.2f ms" % [
			name, int(stats["count"]), stats["average_ms"], stats["worst_ms"], stats["last_ms"],
		])
	var counter_parts: Array[String] = []
	for name: String in COUNTERS:
		if _sections.has(name):
			counter_parts.append("%s=%d" % [name, int(_sections[name]["count"])])
	if not counter_parts.is_empty():
		lines.append("  counters: " + ", ".join(counter_parts))
	if not _gauges.is_empty():
		var gauge_parts: Array[String] = []
		for key: String in _gauges.keys():
			gauge_parts.append("%s=%d" % [key, int(_gauges[key])])
		gauge_parts.sort()
		lines.append("  gauges: " + ", ".join(gauge_parts))
	if frame_count > 0:
		lines.append("  frames sampled %d, avg %.2f ms, worst %.2f ms" % [
			frame_count,
			float(frame_total_us) / float(frame_count) / 1000.0,
			float(frame_worst_us) / 1000.0,
		])
	if _spikes.is_empty():
		lines.append("  no spikes recorded")
	else:
		lines.append("  spikes (newest %d):" % _spikes.size())
		for spike: Dictionary in _spikes:
			lines.append("    %-14s %7.2f ms at frame %d" % [
				String(spike["section"]), float(spike["us"]) / 1000.0, int(spike["frame"]),
			])
	return "\n".join(lines)
