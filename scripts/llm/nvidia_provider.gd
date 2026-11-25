class_name NvidiaProvider
extends LlmProvider
## NVIDIA NIM's OpenAI-compatible endpoint.

func _init() -> void:
	provider_id = "nvidia"
	base_url = "https://integrate.api.nvidia.com/v1"
	env_var = "NVIDIA_API_KEY"
