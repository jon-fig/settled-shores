class_name NavigationScheduler
extends RefCounted
## One world-owned FIFO round robin. Weak owners prevent orphaned requests.
## Each request gets one quantum before any request gets a second quantum.
var _queue: Array[Dictionary] = []
var _last_frame := -1
var expanded_last := 0
var usec_last := 0
var expanded_total := 0
var peak_pending := 0
var cancelled := 0
var invalidated := 0

func submit(search: RefCounted, owner: Object, extended := 0) -> bool:
	if _queue.size() >= NavigationPolicy.MAX_REQUESTS:
		search.cancel("queue_full")
		return false
	_queue.append({"search": search, "owner": weakref(owner), "extended": extended})
	peak_pending = maxi(peak_pending, _queue.size())
	return true

func remove(search: RefCounted) -> void:
	for index in range(_queue.size() - 1, -1, -1):
		if _queue[index].search == search:
			_queue.remove_at(index)

func cancel(search: RefCounted) -> void:
	remove(search)
	search.cancel()
	cancelled += 1

func clear() -> void:
	while not _queue.is_empty():
		var entry: Dictionary = _queue.pop_back()
		entry.search.cancel("invalidated")
		invalidated += 1
	_last_frame = -1

## Explicit frame IDs also make headless/manual simulation reproducible.
func advance_frame(frame: int, paused := false, allowance := NavigationPolicy.FRAME_EXPANSIONS,
	ceiling_usec := NavigationPolicy.FRAME_USEC) -> void:
	if paused or frame == _last_frame:
		return
	_last_frame = frame
	expanded_last = 0
	var started := Time.get_ticks_usec()
	var visits := 0
	var max_visits := _queue.size() + allowance
	while not _queue.is_empty() and expanded_last < allowance and visits < max_visits:
		visits += 1
		var entry: Dictionary = _queue.pop_front()
		var search: RefCounted = entry.search
		var owner: Object = entry.owner.get_ref()
		if owner == null or (owner is Node and owner.is_queued_for_deletion()):
			search.cancel()
			cancelled += 1
			continue
		expanded_last += search.advance(mini(NavigationPolicy.QUANTUM, allowance - expanded_last))
		if search.status == "budget_exhausted" and int(entry.extended) > search.max_nodes:
			search.call("extend_allowance", entry.extended)
		if search.status == "searching":
			_queue.append(entry)
		elif search.status == "invalidated":
			invalidated += 1
		if ceiling_usec > 0 and Time.get_ticks_usec() - started >= ceiling_usec:
			break
	usec_last = Time.get_ticks_usec() - started
	expanded_total += expanded_last

func diagnostics() -> Dictionary:
	return {"pending": _queue.size(), "peak_pending": peak_pending,
		"expanded_last": expanded_last, "expanded_total": expanded_total,
		"usec_last": usec_last, "cancelled": cancelled, "invalidated": invalidated,
		"frame_allowance": NavigationPolicy.FRAME_EXPANSIONS}
