class_name LlmHttpClient
extends Node
## Non-blocking HTTP transport for OpenAI-compatible providers.
##
## One request per call. The service enforces the global concurrency limit.

signal completed(request_id: String, status: int, body: String, headers: PackedStringArray, error: String)

var _active: Dictionary = {}

func send(
	request_id: String,
	url: String,
	headers: PackedStringArray,
	body: String,
	timeout_seconds: float
) -> String:
	if not is_inside_tree():
		return "HTTP transport is not available outside the scene tree."
	if _active.has(request_id):
		return "A request with that id is already in flight."
	var http := HTTPRequest.new()
	http.name = "Request_" + request_id
	http.timeout = maxf(1.0, timeout_seconds)
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(http)
	_active[request_id] = http
	http.request_completed.connect(_on_completed.bind(request_id))
	var error := http.request(url, headers, HTTPClient.METHOD_POST, body)
	if error != OK:
		_active.erase(request_id)
		http.queue_free()
		return "HTTP request could not start (%s)." % error_string(error)
	return ""

func cancel_all() -> void:
	for http: HTTPRequest in _active.values():
		if is_instance_valid(http):
			http.cancel_request()
			http.queue_free()
	_active.clear()

func active_count() -> int:
	return _active.size()

func _on_completed(
	result: int,
	status: int,
	headers: PackedStringArray,
	body: PackedByteArray,
	request_id: String
) -> void:
	var http: HTTPRequest = _active.get(request_id, null)
	_active.erase(request_id)
	if http != null and is_instance_valid(http):
		http.queue_free()
	var error := ""
	match result:
		HTTPRequest.RESULT_SUCCESS:
			pass
		HTTPRequest.RESULT_TIMEOUT:
			error = "The provider request timed out."
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE, HTTPRequest.RESULT_CONNECTION_ERROR:
			error = "The provider could not be reached."
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			error = "The secure connection to the provider failed."
		_:
			error = "The provider request failed (result %d)." % result
	completed.emit(request_id, status, body.get_string_from_utf8(), headers, error)
