@tool
class_name AiCopilotAPI
extends RefCounted

# Public extension point for other editor plugins:
#
#   var api = Engine.get_meta("AiCopilotAPI", null)
#   if api:
#       api.register_tool("my_tool", "What it does", {"type": "object", "properties": {}},
#               Callable(self, "_my_tool"), false)
#
# A tool callable receives (call: AiCopilotLLMTypes.ToolCall, args: Dictionary)
# and returns an AiCopilotLLMTypes.ToolResult (or a String). It may be async.

var registry: AiCopilotToolRegistry = null

func register_tool(name: String, description: String, parameters: Dictionary, executor: Callable, mutating: bool = false) -> void:
	if registry:
		registry.register_tool(name, description, parameters, executor, mutating)
		_extra[name] = [description, parameters, executor, mutating]

func unregister_tool(name: String) -> void:
	_extra.erase(name)
	if registry and registry.has_method("unregister_tool"):
		registry.unregister_tool(name)

# Tools registered through the API survive the registry being rebuilt (e.g.
# after a settings change).
var _extra := {}

func reapply(new_registry: AiCopilotToolRegistry) -> void:
	registry = new_registry
	for n in _extra:
		var e: Array = _extra[n]
		registry.register_tool(n, e[0], e[1], e[2], e[3])
