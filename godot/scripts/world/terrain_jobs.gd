class_name TerrainJobs
extends RefCounted
## Main-thread owner of bounded terrain jobs. Workers only own private snapshots.
var limit := 2
var epoch := 0
var pending: Dictionary = {}
var active: Dictionary = {}
var ready: Dictionary = {}
var tickets: Dictionary = {}
var stale := 0
var discarded := 0
var snapshot_us := 0
var failures := 0

func invalidate(coord: Vector2i) -> void:
	tickets[coord] = int(tickets.get(coord, 0)) + 1
	pending.erase(coord)
	if ready.has(coord):
		discarded += 1
	ready.erase(coord)

func request(coord: Vector2i) -> void:
	if active.has(coord) or ready.has(coord):
		return
	pending[coord] = true

func dispatch(
	chunks: Dictionary,
	revisions: Dictionary,
	ao: bool,
	other_jobs: int,
	grass_quality := GrassCover.QUALITY_OFF,
	biome_env: Dictionary = {},
	excluded_cells: Dictionary = {},
	bed_revision := 0,
	footprint_revision := 0
) -> void:
	ChunkMesher.warm_up()
	if grass_quality != GrassCover.QUALITY_OFF:
		GrassCover.warm_up()
	for coord: Vector2i in pending.keys():
		if active.size() + ready.size() + other_jobs >= limit:
			break
		if active.has(coord) or ready.has(coord):
			continue
		pending.erase(coord)
		if not chunks.has(coord):
			continue
		var job := ChunkMesher.Job.new()
		job.coord = coord
		job.ao = ao
		job.grass_quality = grass_quality
		job.biome_env = biome_env
		job.excluded_cells = excluded_cells
		job.bed_revision = bed_revision
		job.footprint_revision = footprint_revision
		var started := Time.get_ticks_usec()
		job.chunks = ChunkMesher.snapshot(chunks, coord)
		snapshot_us += Time.get_ticks_usec() - started
		var checked := {}
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var pos := coord + Vector2i(dx, dz)
				checked[pos] = revisions.get(pos, 0)
		active[coord] = {"job": job, "epoch": epoch, "revisions": checked, "coord": coord,
			"ticket": tickets.get(coord, 0),
			"task": WorkerThreadPool.add_task(Callable(job, "build"), false, "terrain")}

func collect(revisions: Dictionary) -> void:
	for coord: Vector2i in active.keys():
		var entry: Dictionary = active[coord]
		if not WorkerThreadPool.is_task_completed(entry.task):
			continue
		WorkerThreadPool.wait_for_task_completion(entry.task)
		active.erase(coord)
		if not entry.job.completed:
			failures += 1
			request(coord)
		elif matches(entry, revisions) and not pending.has(coord):
			ready[coord] = entry
		else:
			stale += 1
			request(coord)

func matches(entry: Dictionary, revisions: Dictionary) -> bool:
	if entry.epoch != epoch or entry.ticket != tickets.get(entry.coord, 0):
		return false
	for coord: Vector2i in entry.revisions:
		if entry.revisions[coord] != revisions.get(coord, 0):
			return false
	return true

func cancel() -> void:
	epoch += 1
	for entry: Dictionary in active.values():
		WorkerThreadPool.wait_for_task_completion(entry.task)
	discarded += active.size() + ready.size()
	active.clear()
	ready.clear()
	pending.clear()
	tickets.clear()
