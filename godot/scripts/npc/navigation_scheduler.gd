class_name NavigationScheduler
extends RefCounted
## One world-owned FIFO round robin. Weak owners prevent orphaned requests.
## Each request gets one quantum before any request gets a second quantum.
var _queue: Array[Dictionary] = []
var _last_frame := -1
var expanded_last := 0
var usec_last := 0
var expanded_total := 0
var astar_nodes_total := 0
var first_service_usec_max := 0
var completed := 0
var peak_pending := 0
var cancelled := 0
var invalidated := 0
var priority_units := {"urgent": 0, "preventive": 0, "work": 0, "idle": 0}
var priority_frames_waited_max := 0

func submit(search: RefCounted, owner: Object, extended := 0, priority := NavigationPolicy.PRIORITY_WORK) -> bool:
	if _queue.size() >= NavigationPolicy.MAX_REQUESTS:
		search.cancel("queue_full")
		return false
	_queue.append({
		"search": search, "owner": weakref(owner), "extended": extended,
		"queued_usec": Time.get_ticks_usec(), "serviced": false,
		"priority": clampi(int(priority), NavigationPolicy.PRIORITY_URGENT, NavigationPolicy.PRIORITY_IDLE),
		"waited": 0,
	})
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
	for queued: Dictionary in _queue:
		queued.waited = int(queued.get("waited", 0)) + 1
		priority_frames_waited_max = maxi(priority_frames_waited_max, int(queued.waited))
	var started := Time.get_ticks_usec()
	var visits := 0
	var max_visits := _queue.size() * 2 + allowance
	while not _queue.is_empty() and expanded_last < allowance and visits < max_visits:
		visits += 1
		var entry: Dictionary = _queue.pop_front()
		var search: RefCounted = entry.search
		var owner: Object = entry.owner.get_ref()
		if owner == null or (owner is Node and owner.is_queued_for_deletion()):
			search.cancel()
			cancelled += 1
			continue
		if not entry.serviced:
			first_service_usec_max = maxi(first_service_usec_max, Time.get_ticks_usec() - int(entry.queued_usec))
			entry.serviced = true
		# Aging: a request that has waited many frames is promoted one class at
		# a time so nonessential work cannot starve under sustained urgent load.
		var priority := int(entry.get("priority", NavigationPolicy.PRIORITY_WORK))
		var promotion := int(entry.get("waited", 0)) / NavigationPolicy.STARVATION_FRAMES
		var effective := maxi(NavigationPolicy.PRIORITY_URGENT, priority - promotion)
		var quota := mini(int(NavigationPolicy.PRIORITY_WEIGHTS[effective]), allowance - expanded_last)
		var nodes_before: int = search.expanded if search is NavigationSearch else search.expanded_nodes
		var spent := int(search.advance(maxi(1, quota)))
		expanded_last += spent
		var nodes_after: int = search.expanded if search is NavigationSearch else search.expanded_nodes
		astar_nodes_total += maxi(0, nodes_after - nodes_before)
		priority_units[NavigationPolicy.PRIORITY_NAMES[priority]] = int(priority_units[NavigationPolicy.PRIORITY_NAMES[priority]]) + spent
		if search.status == "budget_exhausted" and int(entry.extended) > search.max_nodes:
			search.call("extend_allowance", entry.extended)
		if search.status == "searching":
			_queue.append(entry)
		else:
			completed += 1
			if search.status == "invalidated":
				invalidated += 1
		if ceiling_usec > 0 and Time.get_ticks_usec() - started >= ceiling_usec:
			break
	usec_last = Time.get_ticks_usec() - started
	expanded_total += expanded_last

func diagnostics() -> Dictionary:
	return {"pending": _queue.size(), "peak_pending": peak_pending,
		"expanded_last": expanded_last, "expanded_total": expanded_total,
		"work_units_last": expanded_last, "work_units_total": expanded_total,
		"astar_nodes_total": astar_nodes_total, "completed": completed,
		"first_service_usec_max": first_service_usec_max,
		"usec_last": usec_last, "cancelled": cancelled, "invalidated": invalidated,
		"frame_allowance": NavigationPolicy.FRAME_EXPANSIONS,
		"priority_units": priority_units.duplicate(),
		"priority_frames_waited_max": priority_frames_waited_max}
