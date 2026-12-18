class_name LlmProvider
extends RefCounted
## Shared OpenAI-compatible chat-completions adapter.
##
## Providers only describe their endpoint, credential variable and response
## envelope; request construction, error mapping and JSON extraction are shared.
## Structured-output modes are optional and off by default because not every
## OpenAI-compatible service supports them.

const DEFAULT_TEMPERATURE := 0.4

var provider_id := "base"
var base_url := ""
var env_var := ""
var model := ""
var max_output_tokens := 256
var temperature := DEFAULT_TEMPERATURE
var supports_json_mode := false

func is_mock() -> bool:
	return false

func endpoint() -> String:
	return base_url.trim_suffix("/") + "/chat/completions"

func api_key() -> String:
	if env_var == "":
		return ""
	return LlmConfig.credential_for(provider_id)

func has_credential() -> bool:
	return is_mock() or api_key() != ""

func build_messages(system_prompt: String, user_prompt: String) -> Array:
	return [
		{"role": "system", "content": system_prompt},
		{"role": "user", "content": user_prompt},
	]

func build_body(messages: Array) -> Dictionary:
	var body := {
		"model": model,
		"messages": messages,
		"temperature": temperature,
		"max_tokens": max_output_tokens,
	}
	if supports_json_mode:
		body["response_format"] = {"type": "json_object"}
	return body

## Returns {endpoint, headers, body}. The caller must not persist headers.
func build_request(system_prompt: String, user_prompt: String) -> Dictionary:
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
	])
	var key := api_key()
	if key != "":
		headers.append("Authorization: Bearer " + key)
	return {
		"endpoint": endpoint(),
		"headers": headers,
		"body": JSON.stringify(build_body(build_messages(system_prompt, user_prompt))),
	}

## Parses an OpenAI-compatible response. Returns
## {ok, error, code, text, usage:{input,output,total,reported}, retryable, retry_after, status}.
func parse_response(status: int, body: String, headers := PackedStringArray()) -> Dictionary:
	if status == 429:
		return _failure("rate_limit", "The provider rate-limited the request.", true, _retry_after(headers), status)
	if status == 401 or status == 403:
		return _failure("credentials", "The provider rejected the API credentials.", false, 0.0, status)
	if status == 404:
		return _failure("model", "The provider could not find the configured model or endpoint.", false, 0.0, status)
	if status == 400:
		return _failure("bad_request", "The provider rejected the request shape or model.", false, 0.0, status)
	if status >= 500:
		return _failure("server", "The provider reported a server error.", true, _retry_after(headers), status)
	if status < 200 or status >= 300:
		return _failure("http", "Unexpected provider response (%d)." % status, false, 0.0, status)

	var json := JSON.new()
	if json.parse(body) != OK:
		return _failure("malformed", "The provider response was not valid JSON.", true, 0.0, status)
	var payload: Variant = json.data
	if not payload is Dictionary:
		return _failure("malformed", "The provider response had an unexpected shape.", true, 0.0, status)
	var choices: Variant = payload.get("choices", [])
	if not choices is Array or (choices as Array).is_empty():
		return _failure("malformed", "The provider returned no choices.", true, 0.0, status)
	var first: Variant = (choices as Array)[0]
	if not first is Dictionary:
		return _failure("malformed", "The provider returned an invalid choice.", true, 0.0, status)
	var message: Variant = first.get("message", {})
	var finish_reason := String(first.get("finish_reason", "")).to_lower()
	if finish_reason in ["content_filter", "safety"]:
		return _failure("safety", "The provider blocked the decision response.", false, 0.0, status)
	if finish_reason in ["length", "max_tokens"]:
		return _failure("truncated", "The provider stopped before completing the decision.", false, 0.0, status)
	var content: Variant = message.get("content", "") if message is Dictionary else ""
	var text := _content_text(content)
	if text.strip_edges() == "":
		return _failure("empty", "The provider returned an empty decision.", false, 0.0, status)
	return {
		"ok": true,
		"error": "",
		"code": "",
		"text": text,
		"usage": _usage(payload),
		"retryable": false,
		"retry_after": 0.0,
		"status": status,
	}

func _content_text(content: Variant) -> String:
	if content is String:
		return content
	if content is Array:
		var parts: PackedStringArray = []
		for part: Variant in content:
			if part is Dictionary and part.get("text") is String:
				parts.append(String(part.text))
		return "".join(parts)
	return ""

func _usage(payload: Dictionary) -> Dictionary:
	var usage_value: Variant = payload.get("usage", {})
	if not usage_value is Dictionary:
		return {"input": 0, "output": 0, "reasoning": 0, "reasoning_reported": false, "total": 0, "reported": false}
	var usage: Dictionary = usage_value
	var input_tokens := int(usage.get("prompt_tokens", usage.get("input_tokens", 0)))
	var output_tokens := int(usage.get("completion_tokens", usage.get("output_tokens", 0)))
	var total := int(usage.get("total_tokens", input_tokens + output_tokens))
	var details: Variant = usage.get("completion_tokens_details", {})
	var reasoning_tokens := int(usage.get("reasoning_tokens", usage.get("thought_tokens", details.get("reasoning_tokens", 0) if details is Dictionary else 0)))
	var reported: bool = usage.has("prompt_tokens") or usage.has("completion_tokens") or usage.has("total_tokens")
	return {
		"input": maxi(0, input_tokens),
		"output": maxi(0, output_tokens),
		"reasoning": maxi(0, reasoning_tokens),
		"reasoning_reported": usage.has("reasoning_tokens") or usage.has("thought_tokens") or (details is Dictionary and details.has("reasoning_tokens")),
		"total": maxi(0, total),
		"reported": reported,
	}

func _failure(code: String, message: String, retryable: bool, retry_after: float, status: int) -> Dictionary:
	return {
		"ok": false,
		"error": message,
		"code": code,
		"text": "",
		"usage": {"input": 0, "output": 0, "reasoning": 0, "reasoning_reported": false, "total": 0, "reported": false},
		"retryable": retryable,
		"retry_after": retry_after,
		"status": status,
	}

func _retry_after(headers: PackedStringArray) -> float:
	for header: String in headers:
		var lower := header.to_lower()
		if lower.begins_with("retry-after:"):
			var value := header.split(":")[1].strip_edges()
			if value.is_valid_float():
				return clampf(value.to_float(), 0.0, 60.0)
	return 0.0

## Removes an accidental credential from diagnostic text.
static func redact_secret(text: String, secret: String) -> String:
	if secret == "":
		return text
	return text.replace(secret, "[redacted]")

## Extracts the first JSON object from model text, tolerating code fences.
static func extract_json(text: String) -> String:
	var clean := text.strip_edges()
	if clean.begins_with("```"):
		var lines := clean.split("\n")
		var kept: PackedStringArray = []
		for line: String in lines:
			if line.strip_edges().begins_with("```"):
				continue
			kept.append(line)
		clean = "\n".join(kept).strip_edges()
	var start := clean.find("{")
	var end := clean.rfind("}")
	if start >= 0 and end > start:
		return clean.substr(start, end - start + 1)
	return clean
