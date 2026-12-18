class_name GroqProvider
extends LlmProvider
## Groq's OpenAI-compatible endpoint.

func _init() -> void:
	provider_id = "groq"
	base_url = "https://api.groq.com/openai/v1"
	env_var = "GROQ_API_KEY"
