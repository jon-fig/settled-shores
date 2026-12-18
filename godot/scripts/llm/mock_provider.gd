class_name MockLlmProvider
extends LlmProvider
## Deterministic provider for tests and offline development. It never uses HTTP.
##
## Queue items:
##   {kind: "decision", text: "<json>"}
##   {kind: "raw", text: "..."}
##   {kind: "error", code, error, status, retryable, retry_after, delay}
## A queued item may include `delay` seconds to exercise pending responses.

var queue: Array = []
var delay_seconds := 0.0
var default_text := ""
var requests_seen := 0

func _init() -> void:
	provider_id = "mock"
	base_url = ""
	env_var = ""

func is_mock() -> bool:
	return true

func enqueue_decision(decision: Dictionary, delay := 0.0) -> void:
	queue.append({"kind": "decision", "text": JSON.stringify(decision), "delay": delay})

func enqueue_raw(text: String, delay := 0.0) -> void:
	queue.append({"kind": "raw", "text": text, "delay": delay})

func enqueue_error(
	message := "Simulated provider error.",
	code := "server",
	status := 500,
	retryable := true,
	retry_after := 0.0,
	delay := 0.0
) -> void:
	queue.append({
		"kind": "error", "error": message, "code": code, "status": status,
		"retryable": retryable, "retry_after": retry_after, "delay": delay,
	})

func queued_count() -> int:
	return queue.size()

func clear() -> void:
	queue.clear()

## Returns the next scripted provider result in the shared response shape.
func next_result() -> Dictionary:
	requests_seen += 1
	if queue.is_empty():
		if default_text != "":
			return _ok(default_text, 0.0)
		return _error("The mock provider has no scripted response.", "no_script", 500, false, 0.0, 0.0)
	var item: Dictionary = queue.pop_front()
	var delay := maxf(0.0, float(item.get("delay", 0.0)))
	match String(item.get("kind", "")):
		"decision", "raw":
			return _ok(String(item.get("text", "")), delay)
		"error":
			return _error(
				String(item.get("error", "Simulated provider error.")),
				String(item.get("code", "server")),
				int(item.get("status", 500)),
				bool(item.get("retryable", true)),
				float(item.get("retry_after", 0.0)),
				delay
			)
	return _error("The mock provider received an unknown queue item.", "no_script", 500, false, 0.0, delay)

func _ok(text: String, delay: float) -> Dictionary:
	return {
		"ok": true, "error": "", "code": "", "text": text,
		"usage": {"input": 0, "output": 0, "total": 0, "reported": false},
		"retryable": false, "retry_after": 0.0, "status": 200, "delay": delay,
	}

func _error(
	message: String,
	code: String,
	status: int,
	retryable: bool,
	retry_after: float,
	delay: float
) -> Dictionary:
	return {
		"ok": false, "error": message, "code": code, "text": "",
		"usage": {"input": 0, "output": 0, "total": 0, "reported": false},
		"retryable": retryable, "retry_after": retry_after, "status": status, "delay": delay,
	}
