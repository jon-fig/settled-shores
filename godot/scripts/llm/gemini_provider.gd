class_name GeminiProvider
extends LlmProvider
## Google's OpenAI-compatible chat-completions endpoint.

func _init() -> void:
	provider_id = "gemini"
	base_url = "https://generativelanguage.googleapis.com/v1beta/openai/"
	env_var = "GEMINI_API_KEY"
	supports_json_mode = true
