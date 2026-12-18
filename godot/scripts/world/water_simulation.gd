class_name WaterSimulation
extends RefCounted
## Queue-driven cellular simulation. Callbacks keep this independent of rendering.
##
## Rules (deliberately simple; there is no pressure or volume model):
##   - `SPRING` cells are stationary sources and are never changed.
##   - A cell with water above it receives that water's level, so falls and
##     excavated cavities beneath a lake or stream fill instead of staying dry.
##     The level is copied, not raised to full: treating any overhead water as a
##     full column turned a one-block-deep sheet into an endless flood.
##   - Otherwise a cell takes the highest horizontal neighbour's level minus one,
##     which makes flowing water spread downhill and recede when its supply is
##     removed.
##   - Horizontal spreading does not require solid ground under the receiving
##     cell: water must be able to run over a ledge and fall into a lower basin.
##     The receiving cell is only reachable if a water neighbour feeds it, and a
##     cell that gains water with open air below immediately feeds the cell
##     below, so a spread cell is never left floating.
##   - Work stops as soon as the queue is empty, and every write enqueues its
##     neighbours, so the simulation settles on its own.
const SIDES := [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]
const NEIGHBORS := [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.UP, Vector3i.DOWN, Vector3i.FORWARD, Vector3i.BACK]
var budget := 128
var interval := 0.1
var processed := 0
var pending: Dictionary = {}
var _queue: Array[Vector3i] = []
var _head := 0
var _elapsed := 0.0
var read: Callable
var inside: Callable
var write: Callable

func configure(get_block: Callable, is_inside: Callable, set_blocks: Callable) -> void:
	read = get_block
	inside = is_inside
	write = set_blocks

func clear() -> void:
	pending.clear()
	_queue.clear()
	_head = 0
	_elapsed = 0.0

func enqueue(cell: Vector3i) -> void:
	if pending.has(cell) or not inside.call(cell):
		return
	pending[cell] = true
	_queue.append(cell)

## Queues a changed cell and its six neighbours. Generated lake beds are not
## touched at runtime, so only real edits enter the queue.
func changed(cell: Vector3i) -> void:
	enqueue(cell)
	for offset: Vector3i in NEIGHBORS:
		enqueue(cell + offset)

## Number of cells waiting for a tick. Reports the real backlog for profiling.
func pending_count() -> int:
	return pending.size()

## Advances the tick clock. Returns true when a tick actually ran, so callers
## can profile the simulation without measuring idle frames.
func advance(delta: float) -> bool:
	_elapsed += delta
	if _elapsed < interval:
		return false
	# Keep the remainder so the tick rate does not drift below 1/interval.
	_elapsed = fmod(_elapsed, interval)
	tick()
	return true

func tick() -> void:
	processed = 0
	var edits: Array = []
	while _head < _queue.size() and processed < maxi(1, budget):
		var cell := _queue[_head]
		_head += 1
		pending.erase(cell)
		processed += 1
		var current := int(read.call(cell))
		if current == Blocks.SPRING or (current != Blocks.AIR and not Blocks.is_flowing_water(current)):
			continue
		var level := 0
		var above := int(read.call(cell + Vector3i.UP))
		if Blocks.is_water(above):
			# Falling water carries the level of the water above it, so excavated
			# space below an existing lake or stream fills instead of being
			# skipped without flattening the whole surface to level 8.
			level = Blocks.water_level(above)
		else:
			for side: Vector3i in SIDES:
				var neighbor := int(read.call(cell + side))
				# Sources can spill from a lake edge. Flowing water spreads sideways
				# only after reaching solid support; an unsupported falling column
				# therefore stays continuous instead of growing a transparent shelf
				# at every height on the way down.
				var below_neighbor := int(read.call(cell + side + Vector3i.DOWN))
				var supported := Blocks.is_solid(below_neighbor) or (neighbor == Blocks.SPRING and Blocks.is_water(below_neighbor))
				if Blocks.is_water(neighbor) and supported:
					level = maxi(level, Blocks.water_level(neighbor) - 1)
		var desired := Blocks.flowing_water_id(level)
		if desired != current:
			edits.append({"position": cell, "block": desired})
	if _head == _queue.size():
		_queue.clear()
		_head = 0
	elif _head > 4096:
		_queue = _queue.slice(_head)
		_head = 0
	if not edits.is_empty():
		write.call(edits)
