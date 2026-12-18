class_name TimedAction
extends RefCounted
## Shared timing core for sustained survival interactions.
##
## An instance represents exactly one action: its type, target, configurable
## duration and elapsed time. Callers add the real elapsed seconds of each tick,
## so behaviour is identical at any frame rate. The core never awards anything
## itself; subclasses validate the target and perform their atomic transaction
## once, when `advance_timed()` first reports completion. A completed action
## refuses a second completion, which prevents duplicated rewards.

var action := ""
var target := Vector3i.ZERO
var duration := 0.0
var elapsed := 0.0
var active := false
var completed := false
var failure := ""

## Time still required. Read-only so elapsed time is the single source of truth.
var remaining: float:
	get:
		return maxf(0.0, duration - elapsed)

## Starts (or restarts) the timer. Returns "" or a concise reason.
func begin_timed(seconds: float, action_type := "", target_cell := Vector3i.ZERO) -> String:
	if not is_finite(seconds) or seconds <= 0.0:
		return "Invalid action duration."
	action = action_type
	target = target_cell
	duration = seconds
	elapsed = 0.0
	active = true
	completed = false
	failure = ""
	return ""

## Adds one tick of elapsed seconds. Returns running, completed or failed.
func advance_timed(seconds: float) -> String:
	if not active:
		failure = "Action is inactive."
		return "failed"
	if not is_finite(seconds) or seconds < 0.0:
		active = false
		failure = "Invalid action duration."
		return "failed"
	if completed:
		failure = "Action already completed."
		return "failed"
	elapsed = minf(duration, elapsed + seconds)
	if elapsed < duration:
		return "running"
	completed = true
	active = false
	failure = ""
	return "completed"

## Stops the action without completing it. No reward is ever granted here.
func cancel(reason := "Cancelled.") -> void:
	active = false
	failure = reason

## Normalized progress in [0, 1] for the interface.
func progress() -> float:
	if duration <= 0.0:
		return 0.0
	return clampf(elapsed / duration, 0.0, 1.0)

## Remaining fraction, used by the fracture effect on a partially broken block.
func fraction_left() -> float:
	if duration <= 0.0:
		return 0.0
	return clampf(remaining / duration, 0.0, 1.0)
