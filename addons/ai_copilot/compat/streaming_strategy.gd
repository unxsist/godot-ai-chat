@tool
class_name AiCopilotStreamingStrategy
extends RefCounted

# Deprecated: used by 1.0.x to probe for SSE support. Streaming problems are now
# detected and handled per request by AiCopilotLLMClient. This stub remains so an
# upgrade over an older install never leaves a stale, non-compiling script behind.

signal probe_done(works: bool)

func get_works() -> bool:
	return true

func probe(_host_node: Node, _settings = null) -> void:
	probe_done.emit(true)
