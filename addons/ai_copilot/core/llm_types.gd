@tool
class_name AiCopilotLLMTypes
extends RefCounted

# Null-safe string coercion. JSON from providers is full of explicit nulls
# ("content": null, "id": null, ...); assigning those to typed String vars is a
# runtime error in GDScript, so every value read from a response goes through here.
static func s(v) -> String:
	if v == null:
		return ""
	if v is String:
		return v
	if v is StringName:
		return String(v)
	if v is Dictionary or v is Array:
		return JSON.stringify(v)
	return str(v)

# JSON.parse_string() logs an error to the Output panel for every failed parse;
# model output is often partial or broken JSON, so parse quietly instead.
static func parse_json(text: String):
	var j := JSON.new()
	if j.parse(text) != OK:
		return null
	return j.data

class Message:
	extends RefCounted
	var role: String
	var content: Variant
	var tool_calls: Array
	var tool_call_id: String
	var name: String
	# Model "thinking" text (reasoning_content). Shown in the UI; only echoed back
	# to providers that require it (DeepSeek/Kimi thinking + tools).
	var reasoning: String = ""
	# Internal messages (e.g. an automatic "please continue" nudge) that are sent
	# to the model but not rendered as user bubbles.
	var hidden: bool = false
	# For role == "tool": whether the tool call failed.
	var is_error: bool = false
	# For role == "user": editor state captured when the message was sent (open
	# scene, current script, …). Sent to the model, not shown in the bubble.
	var context: String = ""
	# For role == "user": the checkpoint recording the changes of the turn this
	# message started (see AiCopilotCheckpoints). UI only.
	var checkpoint: String = ""

	func _init(p_role: String = "", p_content: Variant = "") -> void:
		role = p_role
		content = p_content
		tool_calls = []
		tool_call_id = ""
		name = ""

	func text() -> String:
		if content == null:
			return ""
		if content is String:
			return content
		if content is Array:
			var parts := PackedStringArray()
			for p in content:
				if p is Dictionary and String(p.get("type", "")) == "text":
					parts.append(AiCopilotLLMTypes.s(p.get("text", "")))
			return "\n".join(parts)
		return str(content)

	# Wire format for the OpenAI-compatible /chat/completions API.
	func to_dict(echo_reasoning: bool = false) -> Dictionary:
		var d := {"role": role}
		if role == "assistant":
			if tool_calls.size() > 0:
				var arr := []
				for tc in tool_calls:
					if tc is AiCopilotLLMTypes.ToolCall:
						arr.append({
							"id": tc.id,
							"type": "function",
							"function": {"name": tc.name, "arguments": tc.wire_arguments()}
						})
				d["tool_calls"] = arr
				d["content"] = null if _content_is_empty() else content
			else:
				d["content"] = "" if content == null else content
			if echo_reasoning and reasoning != "":
				d["reasoning_content"] = reasoning
		elif role == "tool":
			d["content"] = AiCopilotLLMTypes.s(content)
			d["tool_call_id"] = tool_call_id
		else:
			d["content"] = "" if content == null else content
			if role == "user" and context != "":
				var note := "\n\n<editor_context>\n%s\n</editor_context>" % context
				if d["content"] is String:
					d["content"] = String(d["content"]) + note
				elif d["content"] is Array:
					var parts: Array = d["content"].duplicate()
					parts.append({"type": "text", "text": note.strip_edges()})
					d["content"] = parts
		return d

	# Persistence format: wire format plus UI-only metadata.
	func to_session_dict() -> Dictionary:
		var saved_context := context
		context = ""
		var d := to_dict(false)
		context = saved_context
		if context != "":
			d["_context"] = context
		if content is Array:
			# Images are not persisted (they bloat the session file).
			d["content"] = text() + "\n[image omitted]"
		if reasoning != "":
			d["_reasoning"] = reasoning
		if hidden:
			d["_hidden"] = true
		if is_error:
			d["_is_error"] = true
		if role == "tool" and name != "":
			d["_name"] = name
		if checkpoint != "":
			d["_checkpoint"] = checkpoint
		return d

	func _content_is_empty() -> bool:
		if content == null:
			return true
		if content is String:
			return content == ""
		if content is Array:
			return content.is_empty()
		return false

	static func from_dict(d: Dictionary):
		var c = d.get("content", "")
		var msg = Message.new(AiCopilotLLMTypes.s(d.get("role", "")), c if c != null else "")
		var tcs = d.get("tool_calls", null)
		if tcs is Array:
			for tc in tcs:
				if not (tc is Dictionary):
					continue
				var fn = tc.get("function", {})
				if not (fn is Dictionary):
					fn = {}
				var call := ToolCall.new(
					AiCopilotLLMTypes.s(tc.get("id", "")),
					AiCopilotLLMTypes.s(fn.get("name", "")),
					AiCopilotLLMTypes.s(fn.get("arguments", ""))
				)
				msg.tool_calls.append(call)
		msg.tool_call_id = AiCopilotLLMTypes.s(d.get("tool_call_id", ""))
		msg.name = AiCopilotLLMTypes.s(d.get("_name", d.get("name", "")))
		msg.reasoning = AiCopilotLLMTypes.s(d.get("_reasoning", d.get("reasoning_content", "")))
		msg.hidden = bool(d.get("_hidden", false))
		msg.is_error = bool(d.get("_is_error", false))
		msg.context = AiCopilotLLMTypes.s(d.get("_context", ""))
		msg.checkpoint = AiCopilotLLMTypes.s(d.get("_checkpoint", ""))
		if msg.role == "tool" and not msg.is_error and msg.text().begins_with("[ERROR]"):
			msg.is_error = true
		return msg

	func clone():
		var m := Message.new(role, content)
		m.tool_call_id = tool_call_id
		m.name = name
		m.reasoning = reasoning
		m.hidden = hidden
		m.is_error = is_error
		m.context = context
		m.checkpoint = checkpoint
		for tc in tool_calls:
			m.tool_calls.append(tc.clone())
		return m

class ToolCall:
	extends RefCounted
	var id: String
	var name: String
	var arguments_raw: String

	func _init(p_id: String = "", p_name: String = "", p_args: String = "") -> void:
		id = p_id
		name = p_name
		arguments_raw = p_args

	func arguments() -> Dictionary:
		var raw := arguments_raw.strip_edges()
		if raw == "":
			return {}
		var parsed = AiCopilotLLMTypes.parse_json(raw)
		if parsed is Dictionary:
			return parsed
		# Some models double-encode arguments as a JSON string.
		if parsed is String:
			var inner = AiCopilotLLMTypes.parse_json(parsed)
			if inner is Dictionary:
				return inner
		return {}

	# Arguments as sent back to the provider: always a valid JSON object string.
	# (A reply cut off mid-call leaves broken JSON, which strict providers reject
	# in the history of every following request.)
	func wire_arguments() -> String:
		var raw := arguments_raw.strip_edges()
		if raw == "":
			return "{}"
		if AiCopilotLLMTypes.parse_json(raw) is Dictionary:
			return raw
		var d := arguments()
		return JSON.stringify(d) if not d.is_empty() else "{}"

	# True only when arguments_raw is a real JSON parse failure (not empty, not valid).
	func args_malformed() -> bool:
		var raw := arguments_raw.strip_edges()
		if raw == "" or raw == "{}":
			return false
		var parsed = AiCopilotLLMTypes.parse_json(raw)
		if parsed is Dictionary:
			return false
		if parsed is String and AiCopilotLLMTypes.parse_json(parsed) is Dictionary:
			return false
		return true

	func clone():
		return ToolCall.new(id, name, arguments_raw)

class ToolResult:
	extends RefCounted
	var content: String
	var is_error: bool
	var data: Dictionary

	func _init(p_content: String = "", p_err: bool = false, p_data: Dictionary = {}) -> void:
		content = p_content
		is_error = p_err
		data = p_data

class ResponseChunk:
	extends RefCounted
	var delta_text: String
	var tool_call_index: int = -1
	var tool_call_id_delta: String
	var tool_call_name_delta: String
	var tool_call_args_delta: String
	var finish_reason: String

	func _init() -> void:
		delta_text = ""
		tool_call_id_delta = ""
		tool_call_name_delta = ""
		tool_call_args_delta = ""
		finish_reason = ""

class Usage:
	extends RefCounted
	var prompt_tokens: int
	var completion_tokens: int
	var total_tokens: int

	func _init(p: int = 0, c: int = 0) -> void:
		prompt_tokens = p
		completion_tokens = c
		total_tokens = p + c

	func to_dict() -> Dictionary:
		return {"prompt_tokens": prompt_tokens, "completion_tokens": completion_tokens, "total_tokens": total_tokens}
