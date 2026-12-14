@tool
class_name AiCopilotToolRegistry
extends RefCounted

signal tool_registered(name: String)
signal tool_unregistered(name: String)

class ToolDef:
	extends RefCounted
	var name: String
	var description: String
	var parameters: Dictionary
	var executor: Callable
	# Mutating tools change the project and ask for approval in "Ask" mode.
	var mutating: bool

	func _init(n: String, d: String, p: Dictionary, e: Callable, m: bool = false) -> void:
		name = n
		description = d
		parameters = p
		executor = e
		mutating = m

var _tools: Dictionary = {}

# Register a tool the agent can call. `executor` is called as
# executor.call(call: AiCopilotLLMTypes.ToolCall, args: Dictionary) and must
# return an AiCopilotLLMTypes.ToolResult. It may be a coroutine (use await).
func register_tool(name: String, description: String, parameters: Dictionary, executor: Callable, mutating: bool = false) -> bool:
	if _tools.has(name):
		push_error("[ai_copilot] tool already registered: %s" % name)
		return false
	if not _validate_name(name):
		push_error("[ai_copilot] invalid tool name '%s': letters, digits, _ and - only, max 64 chars" % name)
		return false
	var params := parameters if not parameters.is_empty() else {"type": "object", "properties": {}}
	_tools[name] = ToolDef.new(name, description, params, executor, mutating)
	tool_registered.emit(name)
	return true

func unregister_tool(name: String) -> void:
	if _tools.erase(name):
		tool_unregistered.emit(name)

func has_tool(name: String) -> bool:
	return _tools.has(name)

func get_tool(name: String) -> ToolDef:
	return _tools.get(name, null)

func list_names() -> PackedStringArray:
	return PackedStringArray(_tools.keys())

# Tools that can change the project in ways a read-only (plan) turn must not.
func is_read_only_safe(name: String) -> bool:
	var def: ToolDef = _tools.get(name, null)
	return def != null and not def.mutating and not (name in ["run_command"])

func to_openai_tools(read_only: bool = false) -> Array:
	var arr := []
	for name in _tools:
		var def: ToolDef = _tools[name]
		if read_only and not is_read_only_safe(name):
			continue
		arr.append({
			"type": "function",
			"function": {
				"name": def.name,
				"description": def.description,
				"parameters": def.parameters,
			}
		})
	return arr

# Names of required parameters that are missing from the call.
func missing_required(call: AiCopilotLLMTypes.ToolCall) -> PackedStringArray:
	var out := PackedStringArray()
	var def: ToolDef = _tools.get(call.name, null)
	if def == null:
		return out
	var req = def.parameters.get("required", [])
	if not (req is Array):
		return out
	var args := call.arguments()
	for r in req:
		if not args.has(r) or args[r] == null:
			out.append(String(r))
	return out

func execute(call: AiCopilotLLMTypes.ToolCall) -> AiCopilotLLMTypes.ToolResult:
	var def: ToolDef = _tools.get(call.name, null)
	if def == null:
		return AiCopilotLLMTypes.ToolResult.new("unknown tool: %s" % call.name, true)
	if not def.executor.is_valid():
		return AiCopilotLLMTypes.ToolResult.new("tool '%s' is no longer available (its script was unloaded)" % call.name, true)
	var args := call.arguments()
	# Works for both plain functions and coroutines.
	var result = await def.executor.call(call, args)
	if def.mutating:
		AiCopilotCheckpoints.after_tool()
	if result is AiCopilotLLMTypes.ToolResult:
		return result
	if result == null:
		return AiCopilotLLMTypes.ToolResult.new("Tool '%s' failed with an internal error (see the Godot Output panel)." % call.name, true)
	# Be lenient with custom tools that return a plain value.
	return AiCopilotLLMTypes.ToolResult.new(AiCopilotLLMTypes.s(result), false)

func _validate_name(name: String) -> bool:
	if name.length() == 0 or name.length() > 64:
		return false
	for c in name:
		var ok := (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c == "_" or c == "-"
		if not ok:
			return false
	return true
