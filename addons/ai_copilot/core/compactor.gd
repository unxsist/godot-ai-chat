@tool
class_name AiCopilotCompactor
extends RefCounted

# Keeps long conversations inside the model's context window, in two stages:
#  1. prune: shorten old tool outputs (file dumps, grep results). Free, no API call.
#  2. summarize: replace everything before the current request with a summary.
# The split point is always a user message, so a tool call and its result are
# never separated (that would make the provider reject the conversation).

const KEEP_RECENT_TOOL_RESULTS := 8
const PRUNED_PREFIX := "[older tool output trimmed to save context]"
const CHARS_PER_TOKEN := 3.5

const SUMMARY_SYSTEM := "You compress conversations between a game developer and an AI coding agent working inside a Godot project, so the agent can continue the work seamlessly."
const SUMMARY_PROMPT := "Summarize the conversation below. Keep it under 400 words, as bullet points under these headings:\n- Goals & requests (what the user asked for, constraints, preferences)\n- Work done (files created/modified with res:// paths and what changed; scenes, settings, input actions)\n- Findings (project structure, errors encountered and how they were fixed)\n- Open items (anything unfinished or promised)\n\nConversation:\n"

static func estimate_tokens(history: Array, system_prompt: String = "", tools: Array = []) -> int:
	var chars := system_prompt.length()
	if not tools.is_empty():
		chars += JSON.stringify(tools).length()
	for m in history:
		if not (m is AiCopilotLLMTypes.Message):
			continue
		var c = m.content
		if c is String:
			chars += c.length()
		elif c is Array:
			for part in c:
				if part is Dictionary:
					if part.get("type") == "text":
						chars += String(part.get("text", "")).length()
					elif part.get("type") == "image_url":
						chars += 4000
		for tc in m.tool_calls:
			chars += tc.arguments_raw.length() + tc.name.length() + 20
		chars += 12
	return int(chars / CHARS_PER_TOKEN)

# Back-compat (1.0 API).
func should_compact(history: Array, threshold: float, context_window: int) -> bool:
	return estimate_tokens(history) > int(context_window * threshold)

# Shorten all but the most recent tool results. Returns the number of chars saved.
static func prune_tool_results(history: Array, keep_recent: int = KEEP_RECENT_TOOL_RESULTS) -> int:
	var idx: Array = []
	for i in history.size():
		var m = history[i]
		if m is AiCopilotLLMTypes.Message and m.role == "tool":
			idx.append(i)
	var saved := 0
	for k in range(maxi(0, idx.size() - keep_recent)):
		var m: AiCopilotLLMTypes.Message = history[idx[k]]
		var t := m.text()
		if t.length() > 700 and not t.begins_with(PRUNED_PREFIX):
			var short := PRUNED_PREFIX + "\n" + t.left(400) + "\n…"
			saved += t.length() - short.length()
			m.content = short
	return saved

# Summarize everything before the current request. Returns true on success;
# on failure the history is left untouched.
func compact(history: Array, client: AiCopilotLLMClient, _model: String = "") -> bool:
	var boundary := -1
	for i in range(history.size() - 1, -1, -1):
		var m = history[i]
		if m is AiCopilotLLMTypes.Message and m.role == "user" and not m.hidden:
			boundary = i
			break
	if boundary <= 0:
		return false
	var older: Array = history.slice(0, boundary)
	var dump := _text_dump(older)
	var resp = await client.chat([
		{"role": "system", "content": SUMMARY_SYSTEM},
		{"role": "user", "content": SUMMARY_PROMPT + dump},
	], {"quiet": true, "max_tokens": 2000})
	if resp == null or not resp.ok or resp.message == null or resp.message.text().strip_edges() == "":
		AiCopilotLogger.warn("compaction failed: %s" % ("" if resp == null else resp.error))
		return false
	var summary := AiCopilotLLMTypes.Message.new("summary", resp.message.text().strip_edges())
	# Keep the summarized turns' checkpoints, so their changes stay reviewable
	# and "undo this and later" still covers every turn.
	var cps := PackedStringArray()
	for m in older:
		if m is AiCopilotLLMTypes.Message and m.checkpoint != "":
			cps.append(m.checkpoint)
	summary.checkpoint = ",".join(cps)
	var tail: Array = history.slice(boundary)
	history.clear()
	history.append(summary)
	history.append_array(tail)
	return true

static func _text_dump(history: Array, max_chars: int = 80000) -> String:
	var parts := PackedStringArray()
	for m in history:
		if not (m is AiCopilotLLMTypes.Message):
			continue
		var t: String = m.text()
		if m.role == "summary":
			parts.append("[earlier summary]\n" + t)
			continue
		if m.role == "tool":
			parts.append("[tool result: %s] %s" % [m.name, t.left(600)])
			continue
		if t.strip_edges() != "":
			parts.append("[%s] %s" % [m.role, t.left(3000)])
		for tc in m.tool_calls:
			parts.append("  → %s(%s)" % [tc.name, tc.arguments_raw.left(300)])
	var s := "\n".join(parts)
	if s.length() > max_chars:
		s = "…(older part omitted)…\n" + s.right(max_chars)
	return s
