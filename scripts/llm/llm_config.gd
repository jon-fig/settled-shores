class_name LlmConfig
extends RefCounted
## Session configuration for the optional external-AI villager controllers.
##
## Credentials are never stored here. They come from the provider's environment
## variable, with an optional per-user `user://llm.cfg` fallback (never a tracked
## file). This object only records whether a credential exists.

const PROVIDERS := ["groq", "nvidia", "gemini", "mock"]
const DEFAULT_PROVIDER := "groq"
const DEFAULT_MODEL := ""
const DEFAULT_RPM := 12
const DEFAULT_TPM := 12000
const MIN_DECISION_INTERVAL := 15.0
const TARGET_INPUT_TOKENS := 1000
const MAX_INPUT_TOKENS := 1400
const MAX_OUTPUT_TOKENS := 256
const REQUEST_TIMEOUT := 30.0
const MAX_CONCURRENT := 1
const DECISION_HISTORY := 5
const LOCAL_CONFIG_PATH := "user://llm.cfg"

const BASE_URLS := {
	"groq": "https://api.groq.com/openai/v1",
	"nvidia": "https://integrate.api.nvidia.com/v1",
	"gemini": "https://generativelanguage.googleapis.com/v1beta/openai/",
	"mock": "",
}
const ENV_VARS := {
	"groq": "GROQ_API_KEY",
	"nvidia": "NVIDIA_API_KEY",
	"gemini": "GEMINI_API_KEY",
	"mock": "",
}

var provider := DEFAULT_PROVIDER
var model := DEFAULT_MODEL
var enabled := false
var max_output_tokens := MAX_OUTPUT_TOKENS
var requests_per_minute := DEFAULT_RPM
var tokens_per_minute := DEFAULT_TPM
var session_token_budget := 0
var min_decision_interval := MIN_DECISION_INTERVAL
var request_timeout := REQUEST_TIMEOUT

static func is_provider(id: String) -> bool:
	return PROVIDERS.has(id)

static func base_url_for(id: String) -> String:
	return String(BASE_URLS.get(id, ""))

static func env_var_for(id: String) -> String:
	return String(ENV_VARS.get(id, ""))

## Reads a credential without ever writing it to disk, logs or diagnostics.
static func credential_for(id: String) -> String:
	if id == "mock":
		return ""
	var env_name := env_var_for(id)
	if env_name == "":
		return ""
	var from_env := OS.get_environment(env_name).strip_edges()
	if from_env != "":
		return from_env
	var config := ConfigFile.new()
	if config.load(LOCAL_CONFIG_PATH) != OK:
		return ""
	return String(config.get_value("llm", env_name, "")).strip_edges()

static func credential_available(id: String) -> bool:
	return id == "mock" or credential_for(id) != ""

## Status text that is safe to show in UI and console output.
static func credential_status(id: String) -> String:
	if id == "mock":
		return "mock (no key needed)"
	if not is_provider(id):
		return "unknown provider"
	return "key found" if credential_available(id) else "no key set"

func load_from_settings(settings: GameSettings) -> void:
	if settings == null:
		return
	if is_provider(settings.ai_provider):
		provider = settings.ai_provider
	model = settings.ai_model.strip_edges()
	enabled = settings.ai_enabled
	max_output_tokens = clampi(settings.ai_max_output_tokens, 32, 2048)
	requests_per_minute = clampi(settings.ai_requests_per_minute, 1, 240)
	tokens_per_minute = clampi(settings.ai_tokens_per_minute, 256, 500000)
	session_token_budget = clampi(settings.ai_session_token_budget, 0, 10000000)

## Returns "" when requests may be sent, or a player-readable reason.
func validate() -> String:
	if not is_provider(provider):
		return "unknown provider"
	if not enabled:
		return "external AI is disabled"
	if provider == "mock":
		return ""
	if model.strip_edges() == "":
		return "no model identifier is configured"
	if not credential_available(provider):
		return "%s is not set" % env_var_for(provider)
	return ""

## Safe diagnostic snapshot. Never contains a credential.
func describe() -> Dictionary:
	return {
		"provider": provider,
		"model": model,
		"enabled": enabled,
		"max_output_tokens": max_output_tokens,
		"requests_per_minute": requests_per_minute,
		"tokens_per_minute": tokens_per_minute,
		"session_token_budget": session_token_budget,
		"min_decision_interval": min_decision_interval,
		"request_timeout": request_timeout,
		"credential": credential_status(provider),
	}

## Rough estimate used for admission control before a response arrives.
static func estimate_tokens(text: String) -> int:
	return maxi(1, ceili(float(text.length()) / 4.0))
