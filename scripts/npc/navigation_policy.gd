class_name NavigationPolicy
extends RefCounted
## Central limits. Total exploration is independent of frame scheduling.
const STANDARD_NODES := 512
const EXTENDED_NODES := 1024
const FARM_NODES := 512
const STANDARD_FLOOD := 900
const EXTENDED_FLOOD := 1800
const CANDIDATES := 8
const RADIUS := 32
const FRAME_EXPANSIONS := 16
const QUANTUM := 1
const FRAME_USEC := 2500
const MAX_REQUESTS := 32

## Weighted round-robin classes. Lower numbers are more urgent. Weights are the
## maximum consecutive units one request may spend per turn; the aggregate
## frame allowance and CPU ceiling are unchanged. Weight 1 guarantees that
## nonessential requests still progress, and aging prevents starvation when
## urgent work saturates the queue.
const PRIORITY_URGENT := 0
const PRIORITY_PREVENTIVE := 1
const PRIORITY_WORK := 2
const PRIORITY_IDLE := 3
const PRIORITY_WEIGHTS := [4, 2, 1, 1]
const PRIORITY_NAMES := ["urgent", "preventive", "work", "idle"]
const STARVATION_FRAMES := 8
