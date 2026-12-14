@tool
class_name AiCopilotHistory
extends RefCounted

# Conversation hygiene. Providers reject a conversation outright (HTTP 400) when
# an assistant tool call has no matching tool result, or a tool result has no
# call — which used to happen after pressing Stop mid-turn or closing the editor
# while the agent was working, and then broke every later message. These
# helpers repair a history so it is always valid to send.

const INTERRUPTED := "[ERROR] This tool call was not executed (the turn was stopped or interrupted)."

# Returns a repaired copy of `history`.
static func sanitize(history: Array) -> Array:
	var out: Array = []
	var n := history.size()
	var i := 0
	while i < n:
		var m = history[i]
		if not (m is AiCopilotLLMTypes.Message):
			i += 1
			continue
		if m.role == "assistant":
			# Drop empty assistant turns (no text, no tools): several providers
			# reject empty assistant content.
			if m.tool_calls.is_empty() and m.text().strip_edges() == "":
				i += 1
				continue
			out.append(m)
			if m.tool_calls.is_empty():
				i += 1
				continue
			var ids := {}
			for tc in m.tool_calls:
				ids[tc.id] = true
			var answered := {}
			var j := i + 1
			# Results for this call batch, possibly interleaved with injected
			# user messages (e.g. an attached screenshot).
			var deferred: Array = []
			while j < n and history[j] is AiCopilotLLMTypes.Message and history[j].role in ["tool", "user"] and history[j].role != "assistant":
				var t: AiCopilotLLMTypes.Message = history[j]
				if t.role == "user":
					if answered.size() >= ids.size():
						break
					deferred.append(t)
				elif ids.has(t.tool_call_id) and not answered.has(t.tool_call_id):
					out.append(t)
					answered[t.tool_call_id] = true
				j += 1
			for tc in m.tool_calls:
				if not answered.has(tc.id):
					var filler := AiCopilotLLMTypes.Message.new("tool", INTERRUPTED)
					filler.tool_call_id = tc.id
					filler.name = tc.name
					filler.is_error = true
					out.append(filler)
			out.append_array(deferred)
			i = j
			continue
		if m.role == "tool":
			i += 1 # orphan result without a preceding call: drop
			continue
		if m.role in ["user", "system", "summary"]:
			out.append(m)
		i += 1
	return out

static func repair_in_place(history: Array) -> bool:
	var fixed := sanitize(history)
	var changed := fixed.size() != history.size()
	if not changed:
		for k in fixed.size():
			if fixed[k] != history[k]:
				changed = true
				break
	if changed:
		history.clear()
		history.append_array(fixed)
	return changed

# The latest conversation summary (from compaction), or "".
static func summary_text(history: Array) -> String:
	for k in range(history.size() - 1, -1, -1):
		var m = history[k]
		if m is AiCopilotLLMTypes.Message and m.role == "summary":
			return m.text()
	return ""

# Build the API `messages` array: system prompt first (with any summary folded
# in, so role alternation stays valid for strict chat templates), then the
# conversation. Stray mid-conversation system notes become user notes because
# many local models' templates reject a system message after the first turn.
static func to_payload(history: Array, system_prompt: String, echo_reasoning: bool = false) -> Array:
	var clean := sanitize(history)
	var sys := system_prompt
	var summary := summary_text(clean)
	if summary != "":
		sys += "\n\n# Earlier in this conversation (summarized)\n" + summary
	var out: Array = [{"role": "system", "content": sys}]
	for m in clean:
		match m.role:
			"summary":
				continue
			"system":
				_append_merged(out, {"role": "user", "content": "[Note] " + m.text()})
			_:
				_append_merged(out, m.to_dict(echo_reasoning))
	return out

# Merge back-to-back user messages (queued messages, automatic notes, a text
# message after an image one): strict chat templates require user/assistant
# to alternate.
static func _append_merged(out: Array, d: Dictionary) -> void:
	var prev: Dictionary = out[out.size() - 1]
	if out.size() < 2 or d.get("role") != "user" or prev.get("role") != "user":
		out.append(d)
		return
	var a = prev.get("content", "")
	var b = d.get("content", "")
	if (a == null or a is String) and (b == null or b is String):
		prev["content"] = AiCopilotLLMTypes.s(a) + "\n\n" + AiCopilotLLMTypes.s(b)
		return
	prev["content"] = _as_parts(a) + _as_parts(b)

static func _as_parts(c) -> Array:
	if c is Array:
		return c.duplicate()
	var t := AiCopilotLLMTypes.s(c) if c != null else ""
	return [{"type": "text", "text": t}] if t != "" else []
