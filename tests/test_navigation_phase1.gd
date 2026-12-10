extends RefCounted

func run(tf: TestFramework) -> void:
	_adaptive(tf)
	_known_seed(tf)
	tf.begin_suite("Resumable navigation and shared scheduling")
	var world := preload("res://tests/test_villager_farming.gd").new()._world()
	var start := Vector3i(2, 12, 2)
	var goal := Vector3i(28, 12, 28)
	var expected := VoxelNavigation.find_path(world, start, goal)
	var search := VoxelNavigation.start_search(world, start, goal, 4)
	tf.equal(search.advance(2), 2, "A* respects a two-expansion slice")
	tf.equal(search.status, "searching", "unfinished A* remains resumable")
	search.advance(2)
	tf.equal(search.status, "budget_exhausted", "allowance exhaustion is explicit")
	search.extend_allowance(1500)
	tf.equal(search.expanded, 4, "extension preserves completed work")
	for _tick in range(1500):
		if search.status != "searching":
			break
		search.advance(3)
	tf.equal(search.status, "found", "extended search completes")
	tf.equal(search.result.path, expected.path, "sliced and synchronous paths are deterministic")
	tf.equal(search.result.cost, expected.cost, "sliced and synchronous movement costs match")
	tf.equal(search.expanded, expected.nodes, "continuation does not repeat expansions")
	tf.check(VoxelNavigation.validate_path(world, start, search.result.path), "result follows authoritative edges")
	var scheduler := world.navigation
	var jobs: Array[NavigationSearch] = []
	for i in range(6):
		var job := VoxelNavigation.start_search(world, start, goal)
		jobs.append(job)
		scheduler.submit(job, self)
	scheduler.advance_frame(1, true, 24, 0)
	tf.equal(scheduler.expanded_total, 0, "explicit pause spends no navigation work")
	scheduler.advance_frame(1, false, 24, 0)
	tf.equal(scheduler.expanded_last, 24, "aggregate allowance covers all six searches")
	for job: NavigationSearch in jobs:
		tf.equal(job.expanded, 4, "round robin gives each request one quantum")
	scheduler.advance_frame(1, false, 24, 0)
	tf.equal(scheduler.expanded_total, 24, "extra physics ticks cannot multiply the frame allowance")
	scheduler.cancel(jobs[0])
	tf.equal(jobs[0].status, "cancelled", "cancellation has a distinct outcome")
	tf.equal(scheduler.diagnostics().pending, 5, "cancel removes queued work immediately")
	world.set_block(Vector3i(10, 12, 10), Blocks.STONE)
	tf.equal(jobs[1].status, "invalidated", "terrain edits invalidate intersecting search state")
	scheduler.clear()
	tf.equal(scheduler.diagnostics().pending, 0, "world cleanup releases all queued requests")
	var stale := VoxelNavigation.start_search(world, start, goal)
	world.clear()
	stale.advance(4)
	tf.equal(stale.status, "invalidated", "world replacement invalidates unscheduled searches")
	world.free()
	world = VoxelWorld.new()
	world.chunks_x = 1
	world.chunks_z = 1
	world.chunks[Vector2i.ZERO] = Chunk.new(Vector2i.ZERO)
	world.set_block(Vector3i(2, 11, 2), Blocks.STONE)
	world.set_block(Vector3i(12, 11, 12), Blocks.STONE)
	var isolated := VoxelNavigation.start_search(world, Vector3i(2, 12, 2), Vector3i(12, 12, 12))
	isolated.advance(20)
	tf.equal(isolated.status, "unreachable", "empty frontier proves unreachability independently of the node cap")
	tf.check(isolated.heap.is_empty() and isolated.walkable_cache.is_empty(), "terminal search releases retained frontier and walkability cache")
	for index in range(NavigationPolicy.MAX_REQUESTS):
		world.navigation.submit(VoxelNavigation.start_search(world, Vector3i(2, 12, 2), Vector3i(12, 12, 12)), self)
	var overflow := VoxelNavigation.start_search(world, Vector3i(2, 12, 2), Vector3i(12, 12, 12))
	tf.check(not world.navigation.submit(overflow, self), "queue admission is bounded")
	tf.equal(overflow.status, "queue_full", "queue overload cannot masquerade as unreachable terrain")
	world.navigation.clear()
	world.set_block(Vector3i(13, 11, 12), Blocks.GRASS)
	world.set_block(Vector3i(13, 12, 12), Blocks.BERRY_BUSH)
	var unreachable := _resolve(ResourceSearch.new(Vector3i(2, 12, 2)), world, Blocks.BERRY_BUSH)
	tf.equal(unreachable.code, "RESOURCE_UNREACHABLE", "complete exploration with one isolated stand proves unreachability")
	world.remove_block(Vector3i(12, 11, 12))
	var no_stand := _resolve(ResourceSearch.new(Vector3i(2, 12, 2)), world, Blocks.BERRY_BUSH)
	tf.equal(no_stand.code, "NO_VALID_INTERACTION_POSITION", "complete discovery can prove absence of an interaction position")
	world.free()

func _adaptive(tf: TestFramework) -> void:
	tf.begin_suite("Adaptive resource discovery")
	var world := preload("res://tests/test_villager_farming.gd").new()._world()
	var origin := Vector3i(2, 12, 2)
	world.set_block(origin + Vector3i.RIGHT, Blocks.BERRY_BUSH)
	var nearby := ResourceSearch.new(origin)
	var found := _resolve(nearby, world, Blocks.BERRY_BUSH)
	tf.equal(found.status, "found", "adjacent food resolves cheaply")
	tf.equal(nearby.diagnostics().stage, "standard", "nearby discovery does not escalate")
	tf.equal(nearby.expanded_nodes, 0, "nearby flood result requires no duplicate A*")
	world.remove_block(origin + Vector3i.RIGHT)
	var absent := ResourceSearch.new(origin)
	var failure := _resolve(absent, world, Blocks.BERRY_BUSH)
	tf.equal(failure.code, "RESOURCE_NOT_FOUND", "complete absence is conclusive")
	tf.equal(absent.diagnostics().stage, "standard", "conclusive absence never escalates")
	tf.equal(absent.expanded_nodes, 0, "no candidates means no A* allowance is consumed")
	world.set_block(Vector3i(28, 12, 28), Blocks.BERRY_BUSH)
	var extended := ResourceSearch.new(origin, false, {"probe_nodes": 4, "extended_nodes": 1024, "limit": 1})
	found = _resolve(extended, world, Blocks.BERRY_BUSH)
	tf.equal(found.status, "found", "truncated standard probe continues to a distant resource")
	tf.equal(extended.diagnostics().stage, "extended", "diagnostics identify extended search")
	tf.equal(extended.diagnostics().path_probes, 1, "continuation does not consume a second candidate")
	tf.check(VoxelNavigation.validate_path(world, origin, found.get("path", [])), "resource result carries a reusable valid route")
	var fixed := ResourceSearch.new(origin, false, {"probe_nodes": 4, "limit": 1})
	failure = _resolve(fixed, world, Blocks.BERRY_BUSH)
	tf.equal(failure.code, "SEARCH_BUDGET_EXHAUSTED", "unresolved routes never imply absence")
	tf.check(fixed.diagnostics().path_probes <= NavigationPolicy.CANDIDATES, "candidate budget is shared across the whole search")
	tf.check(fixed.expanded_nodes <= 4 * NavigationPolicy.CANDIDATES, "total A* work has an explicit ceiling")
	var queued := ResourceSearch.new(origin)
	queued.schedule_with(world.navigation, self)
	queued.step(world, Blocks.BERRY_BUSH, {})
	queued.cancel()
	tf.equal(world.navigation.diagnostics().pending, 0, "resource cancellation immediately drops its queue entry")
	var water := origin + Vector3i(0, 0, 1)
	world.set_block(water, Blocks.FLOW_FIRST)
	var flowing := ResourceSearch.new(origin)
	tf.equal(_resolve(flowing, world, Blocks.SPRING).status, "found", "drink/flask discovery accepts flowing water")
	var bucket := ResourceSearch.new(origin, true)
	tf.equal(_resolve(bucket, world, Blocks.SPRING).code, "RESOURCE_NOT_FOUND", "bucket discovery requires a full source")
	world.free()

func _resolve(search: ResourceSearch, world: VoxelWorld, block: int) -> Dictionary:
	for _tick in range(2000):
		var result := search.step(world, block, {})
		if result.status != "searching":
			return result
	return {"status": "timeout", "code": "TIMEOUT"}

func _known_seed(tf: TestFramework) -> void:
	tf.begin_suite("Original water-search reproduction")
	var world := VoxelWorld.new()
	world.chunks_x = 8
	world.chunks_z = 8
	world.generation_version = 14
	for x in range(8):
		for z in range(8):
			world.chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	var spawn := WorldGenerator.generate(world.chunks, 3297930436, 8, 8, 14, GenerationSettings.preset("temperate"))
	var origin := VoxelNavigation.cell_of(spawn)
	var search := ResourceSearch.new(origin)
	var found := _resolve(search, world, Blocks.SPRING)
	tf.equal(found.status, "found", "seed 3297930436 medium v14 finds reachable water")
	tf.check(search.expanded_nodes <= 1024 * 8, "reproduction stays within total A* ceiling")
	tf.check(VoxelNavigation.validate_path(world, origin, found.get("path", [])), "reproduction returns a valid approach route")
	world.free()
