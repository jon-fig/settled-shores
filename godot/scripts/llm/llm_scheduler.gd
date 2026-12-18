class_name LlmScheduler
extends RefCounted
## Shared request admission and token accounting.
##
## Estimates are used before dispatch; provider-reported usage replaces the
## estimate for completed requests and is tracked separately in the snapshot.

const WINDOW_SECONDS := 60.0
const MAX_CONCURRENT := 1

var max_concurrent := MAX_CONCURRENT
var requests_per_minute := LlmConfig.DEFAULT_RPM
var tokens_per_minute := LlmConfig.DEFAULT_TPM
var session_token_budget := 0

var active := 0
var total_requests := 0
var total_failures := 0
var rate_limit_events := 0
var estimated_input_tokens := 0
var estimated_output_tokens := 0
var reported_input_tokens := 0
var reported_output_tokens := 0
var session_tokens := 0
var retry_not_before := 0.0
var last_rejection := ""

var _request_times: Array[float] = []
var _token_events: Array[Dictionary] = []

static func now_seconds() -> float:
	return Time.get_ticks_msec() / 1000.0

## Returns {ok, reason}. [param estimated_input] and [param reserved_output]
## are both charged against the per-minute token budget.
func can_admit(estimated_input: int, reserved_output: int, now := -1.0) -> Dictionary:
	var at := now if now >= 0.0 else now_seconds()
	_prune(at)
	if at < retry_not_before:
		last_rejection = "BACKOFF"
		return {"ok": false, "reason": "BACKOFF"}
	if active >= maxi(1, max_concurrent):
		last_rejection = "BUSY"
		return {"ok": false, "reason": "BUSY"}
	if _request_times.size() >= maxi(1, requests_per_minute):
		last_rejection = "REQUESTS_PER_MINUTE"
		return {"ok": false, "reason": "REQUESTS_PER_MINUTE"}
	var projected := maxi(0, estimated_input) + maxi(0, reserved_output)
	var window_tokens := _window_tokens()
	if window_tokens + projected > maxi(1, tokens_per_minute):
		last_rejection = "TOKENS_PER_MINUTE"
		return {"ok": false, "reason": "TOKENS_PER_MINUTE"}
	if session_token_budget > 0 and session_tokens + projected > session_token_budget:
		last_rejection = "SESSION_BUDGET"
		return {"ok": false, "reason": "SESSION_BUDGET"}
	return {"ok": true, "reason": ""}

func admit(estimated_input: int, reserved_output: int, now := -1.0) -> void:
	var at := now if now >= 0.0 else now_seconds()
	_prune(at)
	active += 1
	total_requests += 1
	_request_times.append(at)
	var projected := maxi(0, estimated_input) + maxi(0, reserved_output)
	_token_events.append({"at": at, "tokens": projected, "estimated": true})
	estimated_input_tokens += maxi(0, estimated_input)
	estimated_output_tokens += maxi(0, reserved_output)
	session_tokens += projected

func release() -> void:
	active = maxi(0, active - 1)

## Records actual or estimated usage. [param reported] distinguishes provider
## usage from local estimates.
func record_usage(input_tokens: int, output_tokens: int, reported: bool, now := -1.0) -> void:
	var at := now if now >= 0.0 else now_seconds()
	if reported:
		reported_input_tokens += maxi(0, input_tokens)
		reported_output_tokens += maxi(0, output_tokens)
		session_tokens = maxi(0, session_tokens) + maxi(0, input_tokens) + maxi(0, output_tokens)
	else:
		estimated_input_tokens += maxi(0, input_tokens)
		estimated_output_tokens += maxi(0, output_tokens)
	_token_events.append({
		"at": at,
		"tokens": maxi(0, input_tokens) + maxi(0, output_tokens),
		"estimated": not reported,
	})

func record_failure() -> void:
	total_failures += 1

func record_rate_limit() -> void:
	rate_limit_events += 1

func backoff(seconds: float, now := -1.0) -> void:
	var at := now if now >= 0.0 else now_seconds()
	retry_not_before = maxf(retry_not_before, at + maxf(0.0, seconds))

func can_retry(now := -1.0) -> bool:
	var at := now if now >= 0.0 else now_seconds()
	return at >= retry_not_before

func snapshot() -> Dictionary:
	var at := now_seconds()
	_prune(at)
	return {
		"active": active,
		"max_concurrent": max_concurrent,
		"requests_last_minute": _request_times.size(),
		"requests_per_minute": requests_per_minute,
		"tokens_last_minute": _window_tokens(),
		"tokens_per_minute": tokens_per_minute,
		"session_tokens": session_tokens,
		"session_token_budget": session_token_budget,
		"total_requests": total_requests,
		"total_failures": total_failures,
		"rate_limit_events": rate_limit_events,
		"estimated_input_tokens": estimated_input_tokens,
		"estimated_output_tokens": estimated_output_tokens,
		"reported_input_tokens": reported_input_tokens,
		"reported_output_tokens": reported_output_tokens,
		"backoff_until": retry_not_before,
		"last_rejection": last_rejection,
	}

func reset() -> void:
	active = 0
	total_requests = 0
	total_failures = 0
	rate_limit_events = 0
	estimated_input_tokens = 0
	estimated_output_tokens = 0
	reported_input_tokens = 0
	reported_output_tokens = 0
	session_tokens = 0
	retry_not_before = 0.0
	last_rejection = ""
	_request_times.clear()
	_token_events.clear()

func _prune(now: float) -> void:
	var cutoff := now - WINDOW_SECONDS
	while not _request_times.is_empty() and _request_times[0] <= cutoff:
		_request_times.pop_front()
	while not _token_events.is_empty() and float(_token_events[0].get("at", 0.0)) <= cutoff:
		_token_events.pop_front()

func _window_tokens() -> int:
	var total := 0
	for event: Dictionary in _token_events:
		total += int(event.get("tokens", 0))
	return total
