@tool
class_name AiCopilotProviders
extends RefCounted

# Registry of LLM providers. Every provider here speaks the OpenAI
# /chat/completions protocol, so they differ only by base URL, auth, a few
# request-shape quirks and their suggested models.
#
# Fields per provider:
#   id              stable identifier (stored in settings)
#   name            display name
#   base_url        OpenAI-compatible base (we append /chat/completions and /models)
#   needs_key       whether an API key is required (false for local servers)
#   keys_url        where to get an API key (shown as a link)
#   models          suggested model ids (Fetch lists everything the endpoint has)
#   recommended     show in the top group of the provider picker
#   editable_url    allow the user to override base_url (custom/local)
#   local           runs on the user's machine (context-size hints apply)
#   max_tokens_param   "max_tokens" or "max_completion_tokens"
#   stream_usage    send stream_options.include_usage (token counts while streaming)
#   echo_reasoning  send reasoning_content back on assistant turns (required by
#                   DeepSeek / Kimi thinking models during tool calls)
#   headers         extra request headers
#   hint            short setup tip shown in Settings
#
# Suggested model lists go stale quickly; "Fetch models" in Settings always
# shows what the endpoint actually serves.

const PROVIDERS := [
	{
		"id": "openai", "name": "OpenAI", "base_url": "https://api.openai.com/v1",
		"needs_key": true, "keys_url": "https://platform.openai.com/api-keys",
		"models": ["gpt-5", "gpt-5-mini", "gpt-4.1"],
		"recommended": true, "editable_url": false,
		"max_tokens_param": "max_completion_tokens", "stream_usage": true,
	},
	{
		"id": "anthropic_openai", "name": "Anthropic (Claude)", "base_url": "https://api.anthropic.com/v1",
		"needs_key": true, "keys_url": "https://console.anthropic.com/settings/keys",
		"models": ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"],
		"recommended": true, "editable_url": false,
		"models_auth": "anthropic",
	},
	{
		"id": "openrouter", "name": "OpenRouter", "base_url": "https://openrouter.ai/api/v1",
		"needs_key": true, "keys_url": "https://openrouter.ai/keys",
		"models": [],
		"recommended": true, "editable_url": false, "stream_usage": true,
		"headers": {"HTTP-Referer": "https://github.com/unxsist/godot-ai-chat", "X-Title": "AI Copilot for Godot"},
		"hint": "OpenRouter serves hundreds of models — press Fetch and type to filter.",
	},
	{
		"id": "google", "name": "Google Gemini", "base_url": "https://generativelanguage.googleapis.com/v1beta/openai",
		"needs_key": true, "keys_url": "https://aistudio.google.com/apikey",
		"models": ["gemini-2.5-flash", "gemini-2.5-pro"],
		"recommended": true, "editable_url": false,
		"strip_model_prefix": "models/",
	},
	{
		"id": "deepseek", "name": "DeepSeek", "base_url": "https://api.deepseek.com/v1",
		"needs_key": true, "keys_url": "https://platform.deepseek.com/api_keys",
		"models": ["deepseek-chat", "deepseek-reasoner"],
		"recommended": true, "editable_url": false, "stream_usage": true, "echo_reasoning": true,
	},
	{
		"id": "ollama", "name": "Ollama (local)", "base_url": "http://localhost:11434/v1",
		"needs_key": false, "keys_url": "https://ollama.com",
		"models": [], "recommended": true, "editable_url": true, "local": true,
		"hint": "Use a tool-calling model (e.g. qwen3-coder, gpt-oss). Ollama's default context is too small for an agent — set OLLAMA_CONTEXT_LENGTH=32768 (or higher) before starting the server.",
	},
	{
		"id": "lmstudio", "name": "LM Studio (local)", "base_url": "http://localhost:1234/v1",
		"needs_key": false, "keys_url": "https://lmstudio.ai",
		"models": [], "recommended": false, "editable_url": true, "local": true,
		"hint": "Load a tool-calling model and raise its context length to 32k+ in LM Studio, then start the local server.",
	},
	{
		"id": "groq", "name": "Groq", "base_url": "https://api.groq.com/openai/v1",
		"needs_key": true, "keys_url": "https://console.groq.com/keys",
		"models": ["openai/gpt-oss-120b", "moonshotai/kimi-k2-instruct-0905"],
		"recommended": false, "editable_url": false,
	},
	{
		"id": "fireworks", "name": "Fireworks AI", "base_url": "https://api.fireworks.ai/inference/v1",
		"needs_key": true, "keys_url": "https://fireworks.ai/account/api-keys",
		"models": ["accounts/fireworks/models/kimi-k2-instruct-0905", "accounts/fireworks/models/qwen3-coder-480b-a35b-instruct"],
		"recommended": false, "editable_url": false, "stream_usage": true,
	},
	{
		"id": "togetherai", "name": "Together AI", "base_url": "https://api.together.xyz/v1",
		"needs_key": true, "keys_url": "https://api.together.ai/settings/api-keys",
		"models": ["Qwen/Qwen3-Coder-480B-A35B-Instruct-FP8", "moonshotai/Kimi-K2-Instruct-0905"],
		"recommended": false, "editable_url": false,
	},
	{
		"id": "xai", "name": "xAI (Grok)", "base_url": "https://api.x.ai/v1",
		"needs_key": true, "keys_url": "https://console.x.ai",
		"models": ["grok-code-fast-1", "grok-4"],
		"recommended": false, "editable_url": false,
	},
	{
		"id": "mistral", "name": "Mistral AI", "base_url": "https://api.mistral.ai/v1",
		"needs_key": true, "keys_url": "https://console.mistral.ai/api-keys",
		"models": ["mistral-large-latest", "mistral-medium-latest", "codestral-latest"],
		"recommended": false, "editable_url": false,
	},
	{
		"id": "cerebras", "name": "Cerebras", "base_url": "https://api.cerebras.ai/v1",
		"needs_key": true, "keys_url": "https://cloud.cerebras.ai",
		"models": ["gpt-oss-120b"],
		"recommended": false, "editable_url": false,
	},
	{
		"id": "deepinfra", "name": "DeepInfra", "base_url": "https://api.deepinfra.com/v1/openai",
		"needs_key": true, "keys_url": "https://deepinfra.com/dash/api_keys",
		"models": [], "recommended": false, "editable_url": false,
	},
	{
		"id": "moonshot", "name": "Moonshot (Kimi)", "base_url": "https://api.moonshot.ai/v1",
		"needs_key": true, "keys_url": "https://platform.moonshot.ai/console/api-keys",
		"models": ["kimi-k2-0905-preview", "kimi-k2-turbo-preview"],
		"recommended": false, "editable_url": false, "echo_reasoning": true,
	},
	{
		"id": "custom", "name": "OpenAI-compatible (custom URL)", "base_url": "",
		"needs_key": false, "keys_url": "",
		"models": [], "recommended": false, "editable_url": true,
		"hint": "Any server that implements the OpenAI /chat/completions API with tool calling (vLLM, llama.cpp server, LiteLLM, Azure, …).",
	},
]

const DEFAULT_PROVIDER_ID := "openai"

static func all() -> Array:
	return PROVIDERS

static func get_provider(id: String) -> Dictionary:
	for p in PROVIDERS:
		if p["id"] == id:
			return p
	return {}

static func ids() -> PackedStringArray:
	var out := PackedStringArray()
	for p in PROVIDERS:
		out.append(p["id"])
	return out

static func flag(id: String, key: String, default = false):
	return get_provider(id).get(key, default)

static func is_local(id: String, base_url: String = "") -> bool:
	if bool(flag(id, "local", false)):
		return true
	var u := base_url.to_lower()
	return u.contains("://localhost") or u.contains("://127.0.0.1") or u.contains("://0.0.0.0") or u.contains("://192.168.") or u.contains("://10.")

# Resolve the effective base URL for a provider, honoring a user override for
# custom/local providers.
static func base_url_for(id: String, override_url: String = "") -> String:
	var p := get_provider(id)
	var o := override_url.strip_edges().rstrip("/")
	if p.is_empty():
		return o
	if bool(p.get("editable_url", false)) and o != "":
		return o
	if p["id"] == "custom":
		return o
	return String(p["base_url"])

# Headers (name -> value) for chat requests.
static func auth_headers(id: String, key: String) -> Dictionary:
	var h := {}
	var k := key.strip_edges()
	if k != "":
		h["Authorization"] = "Bearer " + k
	var extra = flag(id, "headers", {})
	if extra is Dictionary:
		for n in extra:
			h[n] = extra[n]
	return h

# Headers for GET /models (Anthropic's model list wants x-api-key).
static func models_headers(id: String, key: String) -> Dictionary:
	if String(flag(id, "models_auth", "")) == "anthropic":
		var h := {"anthropic-version": "2023-06-01"}
		if key.strip_edges() != "":
			h["x-api-key"] = key.strip_edges()
		return h
	return auth_headers(id, key)

# Back-compat shim for callers of the 1.0 API.
static func auth_header_for(id: String, key: String) -> Dictionary:
	return {"name": "Authorization", "value": "Bearer " + key}
