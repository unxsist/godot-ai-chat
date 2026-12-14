@tool
class_name AiCopilotAgentLoop
extends Node

# The agentic loop: ask the model, run the tools it calls (with approval for
# changes), feed results back, repeat until it answers with text only.

signal assistant_message_complete(message: AiCopilotLLMTypes.Message)
signal tool_call_started(call: AiCopilotLLMTypes.ToolCall)
signal tool_call_completed(call: AiCopilotLLMTypes.ToolCall, result: AiCopilotLLMTypes.ToolResult)
signal tool_call_awaiting_approval(call: AiCopilotLLMTypes.ToolCall)
signal step_started(step_num: int, max_steps: int)
signal turn_finished(reason: String)
# message, kind (auth, network, not_found, tools_unsupported, context, empty, …)
signal error_occurred(message: String, kind: String)
signal error_emitted(message: String) # 1.0 compatibility
signal status_changed(text: String)
# Non-fatal information shown inline in the chat.
signal notice(text: String)
signal history_compacted(history: Array)
# Messages the user sent while the agent was working, now handed to the model.
signal queued_messages_sent(messages: Array)

const NUDGE := "[Automatic message] You described what you were going to do but didn't call any tools, so nothing has happened yet. If you intended to act, do it now by calling the appropriate tools. If you're finished or need input from the user, reply briefly saying so."

var _client: AiCopilotLLMClient
var _registry: AiCopilotToolRegistry
var _settings: AiCopilotSettings
var _repo_context: String = ""
var _max_steps: int = AiCopilotConst.SAFETY_STEP_CAP
var _stop_requested: bool = false
var _busy: bool = false
var _approve_mode: bool = true
var _approve_all_turn := false
var _pending_approval: Dictionary = {}
var _pending_image: Dictionary = {}
var _last_prompt_tokens := 0
var _warned_truncation := false
var _compactor := AiCopilotCompactor.new()
var _queued: Array = []
var _read_only := false

func _init(p_client: AiCopilotLLMClient, p_registry: AiCopilotToolRegistry, p_settings: AiCopilotSettings) -> void:
	_client = p_client
	_registry = p_registry
	_settings = p_settings

func configure(approve_mode: bool, system_prompt: String) -> void:
	_approve_mode = approve_mode
	_repo_context = system_prompt

func set_system_prompt(p: String) -> void:
	_repo_context = p

func set_approve_mode(on: bool) -> void:
	_approve_mode = on

func is_busy() -> bool:
	return _busy

func request_stop() -> void:
	if not _busy:
		return
	_stop_requested = true
	_client.cancel()
	AiCopilotProcess.cancel_all()
	for id in _pending_approval:
		if int(_pending_approval[id]["verdict"]) == 0:
			_pending_approval[id]["verdict"] = -1

func approve(call_id: String) -> void:
	if _pending_approval.has(call_id):
		_pending_approval[call_id]["verdict"] = 1

func reject(call_id: String, feedback: String = "") -> void:
	if _pending_approval.has(call_id):
		_pending_approval[call_id]["verdict"] = -1
		_pending_approval[call_id]["feedback"] = feedback

# Approve this call and every further change until the turn ends.
func approve_all_for_turn(call_id: String = "") -> void:
	_approve_all_turn = true
	if call_id != "":
		approve(call_id)

func last_prompt_tokens() -> int:
	return _last_prompt_tokens

func set_registry(r: AiCopilotToolRegistry) -> void:
	_registry = r

# A message the user sent while the agent is busy. It is given to the model
# before its next step (or picked up by the caller after the turn).
func queue_user_message(m: AiCopilotLLMTypes.Message) -> void:
	_queued.append(m)

func take_queued() -> Array:
	var q := _queued
	_queued = []
	return q

# ------------------------------------------------------------------- loop

func run(history: Array, options: Dictionary = {}) -> void:
	if _busy:
		error_occurred.emit("The agent is already working on something.", "busy")
		return
	_busy = true
	_stop_requested = false
	_approve_all_turn = false
	AiCopilotHistory.repair_in_place(history)
	_read_only = bool(options.get("read_only", false))
	var tools := _registry.to_openai_tools(_read_only)
	var max_steps := int(options.get("max_steps", _max_steps))
	var echo := bool(AiCopilotProviders.flag(_settings.provider_id(), "echo_reasoning", false))
	var nudged := false
	var context_retry := false
	var step := 0
	var reason := "max_steps"
	while step < max_steps:
		if _stop_requested:
			reason = "cancelled"
			break
		step += 1
		step_started.emit(step, max_steps)
		await _maybe_compact(history, tools)
		if _stop_requested:
			reason = "cancelled"
			break
		if not _queued.is_empty() and step > 1:
			var q := take_queued()
			history.append_array(q)
			queued_messages_sent.emit(q)
			nudged = false
		if _pending_image.has("base64"):
			var img := AiCopilotLLMTypes.Message.new("user", [
				{"type": "text", "text": "Screenshot from the previous tool call:"},
				{"type": "image_url", "image_url": {"url": "data:image/png;base64," + String(_pending_image["base64"])}},
			])
			img.hidden = true
			history.append(img)
			_pending_image.clear()
		var payload := AiCopilotHistory.to_payload(history, _repo_context, echo)
		var is_last := step >= max_steps
		if is_last:
			payload.append({"role": "user", "content": AiCopilotConst.MAX_STEPS_PROMPT})
		status_changed.emit("Thinking…")
		var resp: AiCopilotLLMClient.Response = await _client.chat(payload, {"tools": tools})
		if resp.cancelled or _stop_requested:
			reason = "cancelled"
			break
		if not resp.ok:
			if resp.kind == "context" and not context_retry:
				context_retry = true
				notice.emit("The conversation got too long for the model — compacting and retrying…")
				await _maybe_compact(history, tools, true)
				step -= 1
				continue
			error_occurred.emit(resp.error, resp.kind)
			error_emitted.emit(resp.error)
			reason = "error"
			break
		context_retry = false
		if resp.usage != null and resp.usage.prompt_tokens > 0:
			_last_prompt_tokens = resp.usage.prompt_tokens
			_check_truncation(resp.usage.prompt_tokens, AiCopilotCompactor.estimate_tokens(history, _repo_context, tools))
		var msg := resp.message
		var text := msg.text().strip_edges()
		if msg.tool_calls.is_empty() and text == "":
			var why := "The model returned an empty response."
			if resp.finish_reason == "length":
				why = "The model used up its output limit before answering (finish_reason: length). Raise Max tokens in Settings, or pick a non-reasoning model."
			elif resp.finish_reason == "content_filter":
				why = "The provider's content filter blocked the response."
			elif msg.reasoning != "":
				why = "The model only produced reasoning and no answer. Try again, or raise Max tokens in Settings."
			if msg.reasoning != "":
				# Keep the reasoning visible for context.
				assistant_message_complete.emit(msg)
			error_occurred.emit(why, "empty")
			error_emitted.emit(why)
			reason = "empty_response"
			break
		history.append(msg)
		assistant_message_complete.emit(msg)
		if msg.tool_calls.is_empty():
			if resp.finish_reason == "length":
				notice.emit("The reply was cut off at the Max tokens limit (Settings → Advanced).")
			if not nudged and not is_last and bool(_settings.get_value("auto_continue")) and should_nudge(text):
				nudged = true
				var note := AiCopilotLLMTypes.Message.new("user", NUDGE)
				note.hidden = true
				history.append(note)
				AiCopilotLogger.info("auto-continue nudge (model announced work without calling tools)")
				continue
			reason = "final_text"
			break
		var truncated := resp.finish_reason == "length"
		for i in msg.tool_calls.size():
			var tc: AiCopilotLLMTypes.ToolCall = msg.tool_calls[i]
			if _stop_requested:
				for k in range(i, msg.tool_calls.size()):
					var skipped := AiCopilotLLMTypes.ToolResult.new("Not executed: the user stopped the agent.", true)
					tool_call_completed.emit(msg.tool_calls[k], skipped)
					history.append(_make_tool_msg(msg.tool_calls[k], skipped))
				break
			var result := await _execute_tool(tc, truncated)
			history.append(_make_tool_msg(tc, result))
		if _stop_requested:
			reason = "cancelled"
			break
		if is_last:
			reason = "max_steps"
			notice.emit("Stopped after %d steps (safety limit). Send a message to let the agent continue." % max_steps)
			break
	_busy = false
	_pending_approval.clear()
	status_changed.emit("")
	turn_finished.emit(reason)

# True when a text-only reply announces work instead of doing it ("Let me
# create the player script now:"), which weaker models do instead of calling a
# tool. The agent then gets one automatic nudge to continue.
static func should_nudge(text: String) -> bool:
	var tail := text.strip_edges().right(280).to_lower()
	if tail == "" or tail.ends_with("?"):
		return false
	var last := tail
	for sep in ["\n", ". ", "! "]:
		var p := last.rfind(sep)
		if p != -1 and p < last.length() - 2:
			last = last.substr(p + sep.length())
	last = last.strip_edges()
	for no in ["let me know", "i'll wait", "i will wait", "i'll be here", "i'll be happy", "i'll be glad", "i'd be happy", "happy to help", "feel free"]:
		if last.contains(no):
			return false
	if tail.ends_with(":") or tail.ends_with("…") or tail.ends_with("..."):
		return true
	var re := RegEx.create_from_string("^(?:\\W*)(?:(?:now|next|first|then|ok(?:ay)?|sure|great|alright|perfect),?\\s+)?(?:let me|let's|i'll|i will|i'm going to|i am going to|i'm now going to|i need to|we need to)\\b")
	return re.search(last) != null

func _execute_tool(tc: AiCopilotLLMTypes.ToolCall, truncated: bool) -> AiCopilotLLMTypes.ToolResult:
	tool_call_started.emit(tc)
	var result: AiCopilotLLMTypes.ToolResult = null
	var def := _registry.get_tool(tc.name)
	if def == null:
		var names := _registry.list_names()
		names.sort()
		result = AiCopilotLLMTypes.ToolResult.new("Unknown tool '%s'. Available tools: %s" % [tc.name, ", ".join(names)], true)
	elif tc.args_malformed():
		var why := "Your arguments for %s were not valid JSON" % tc.name
		if truncated:
			why += " — your reply was cut off by the output token limit. Write large files in smaller pieces (write a short file first, then add to it with edit_file)."
		else:
			why += ". Retry with a single valid JSON object."
		result = AiCopilotLLMTypes.ToolResult.new(why, true)
	elif _read_only and not _registry.is_read_only_safe(tc.name):
		result = AiCopilotLLMTypes.ToolResult.new("Plan mode is on, so %s isn't available: you can investigate but not change anything. Finish your plan instead." % tc.name, true)
	else:
		var missing := _registry.missing_required(tc)
		if not missing.is_empty():
			result = AiCopilotLLMTypes.ToolResult.new("Missing required argument(s) for %s: %s" % [tc.name, ", ".join(missing)], true)
	if result == null and def.mutating and _approve_mode and not _approve_all_turn:
		status_changed.emit("Waiting for your approval…")
		tool_call_awaiting_approval.emit(tc)
		var v := await _wait_for_approval(tc)
		if int(v["verdict"]) != 1:
			var fb := String(v.get("feedback", "")).strip_edges()
			var txt := "The user rejected this action."
			if _stop_requested:
				txt = "Not executed: the user stopped the agent."
			elif fb != "":
				txt += " Their feedback: " + fb
			else:
				txt += " Don't retry the same thing; adjust your approach or ask what they want."
			result = AiCopilotLLMTypes.ToolResult.new(txt, true)
	if result == null:
		status_changed.emit("Running %s…" % tc.name)
		AiCopilotLogger.log_tool_call(tc)
		result = await _registry.execute(tc)
		AiCopilotLogger.log_tool_result(result)
		if result.data.has("_image_b64") and _settings.vision_enabled():
			_pending_image["base64"] = result.data["_image_b64"]
	tool_call_completed.emit(tc, result)
	return result

func _wait_for_approval(call: AiCopilotLLMTypes.ToolCall) -> Dictionary:
	_pending_approval[call.id] = {"verdict": 0, "feedback": ""}
	while int(_pending_approval[call.id]["verdict"]) == 0:
		if _stop_requested:
			_pending_approval[call.id]["verdict"] = -1
			break
		if _approve_all_turn:
			_pending_approval[call.id]["verdict"] = 1
			break
		await get_tree().process_frame
	var v: Dictionary = _pending_approval[call.id]
	_pending_approval.erase(call.id)
	return v

func _make_tool_msg(call: AiCopilotLLMTypes.ToolCall, result: AiCopilotLLMTypes.ToolResult) -> AiCopilotLLMTypes.Message:
	var content := result.content
	if content.length() > AiCopilotConst.MAX_TOOL_RESULT_CHARS:
		var omitted := content.length() - AiCopilotConst.MAX_TOOL_RESULT_CHARS
		content = content.left(AiCopilotConst.MAX_TOOL_RESULT_CHARS) + "\n…[%d more characters truncated — narrow the request (offset/limit, a more specific pattern) to see the rest]" % omitted
	if result.is_error:
		content = "[ERROR] " + content
	var m := AiCopilotLLMTypes.Message.new("tool", content)
	m.tool_call_id = call.id
	m.name = call.name
	m.is_error = result.is_error
	return m

# ------------------------------------------------------------- context mgmt

func _maybe_compact(history: Array, tools: Array, force: bool = false) -> void:
	var ctx := int(_settings.get_value("model_context_window"))
	var thr := clampf(float(_settings.get_value("compact_threshold")), 0.3, 0.95)
	if ctx <= 0:
		return
	var limit := int(ctx * thr)
	var est := AiCopilotCompactor.estimate_tokens(history, _repo_context, tools)
	if not force and est < limit:
		return
	AiCopilotCompactor.prune_tool_results(history, 4 if force else AiCopilotCompactor.KEEP_RECENT_TOOL_RESULTS)
	est = AiCopilotCompactor.estimate_tokens(history, _repo_context, tools)
	if not force and est < int(limit * 0.9):
		AiCopilotLogger.info("pruned old tool output (est %d tokens)" % est)
		return
	status_changed.emit("Summarizing earlier conversation…")
	var ok: bool = await _compactor.compact(history, _client)
	if ok:
		notice.emit("Earlier messages were summarized to stay within the model's context window.")
		history_compacted.emit(history)
	elif force:
		notice.emit("Couldn't summarize the conversation. If this keeps failing, start a New chat.")

# Local servers (Ollama / LM Studio) silently drop the start of the prompt when
# it exceeds their context size — the model then loses its instructions and
# tools, and just chats. Detect that from the reported prompt size.
func _check_truncation(prompt_tokens: int, estimated: int) -> void:
	if _warned_truncation or estimated < 3000:
		return
	if not _settings.is_local_provider():
		return
	if prompt_tokens < int(estimated * 0.55):
		_warned_truncation = true
		notice.emit("⚠ Your local model server only read ~%d of ~%d prompt tokens, so it is cutting off the agent's instructions and tools. Increase the model's context length (Ollama: set OLLAMA_CONTEXT_LENGTH=32768 before starting the server; LM Studio: raise Context Length when loading the model)." % [prompt_tokens, estimated])
