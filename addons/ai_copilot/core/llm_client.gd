@tool
class_name AiCopilotLLMClient
extends Node

# OpenAI-compatible /chat/completions client built on HTTPClient so requests can
# stream, be cancelled, time out, and retry. Every provider quirk we know about
# is normalized here so the agent loop only ever sees a clean Message.

signal text_delta(text: String)
signal reasoning_delta(text: String)
# A retry is about to start: discard any partially streamed output.
signal stream_reset()
signal usage_received(usage: AiCopilotLLMTypes.Usage)
signal status_changed(text: String)

# 1.0 signals, kept for compatibility.
signal chunk_received(chunk: AiCopilotLLMTypes.ResponseChunk)
signal reasoning_received(text: String)
signal request_completed(response: AiCopilotLLMTypes.Message)
signal request_failed(http_status: int, body: String)

class Response:
	extends RefCounted
	var ok := false
	var message: AiCopilotLLMTypes.Message = null
	var finish_reason := ""
	# Short, user-facing explanation and the provider's own message.
	var error := ""
	var detail := ""
	# auth | not_found | billing | rate_limit | network | timeout | server |
	# context | tools_unsupported | bad_request | cancelled
	var kind := ""
	var status_code := 0
	var cancelled := false
	var retry_after := 0.0
	var usage: AiCopilotLLMTypes.Usage = null
	var elapsed_ms := 0

var _settings: AiCopilotSettings
var _chat_token: Dictionary = {}

func _init(p_settings: AiCopilotSettings) -> void:
	_settings = p_settings

func cancel() -> void:
	_chat_token["cancelled"] = true

# --------------------------------------------------------------------- chat

# Send a chat completion. options: tools (Array), model, max_tokens, temperature,
# quiet (don't emit streaming signals), no_stream.
func chat(messages: Array, p_options: Dictionary = {}) -> Response:
	var options := p_options.duplicate()
	var token := {"cancelled": false}
	var quiet := bool(options.get("quiet", false))
	if not quiet:
		_chat_token = token
	var model := String(options.get("model", _settings.get_value("model"))).strip_edges()
	var qkey := _settings.effective_base_url() + "|" + model
	var quirks := _settings.get_quirks(qkey).duplicate()
	var attempt := 0
	var fixes := 0
	var started := Time.get_ticks_msec()
	while true:
		var stream := bool(_settings.get_value("stream")) and not bool(quirks.get("no_stream", false)) and not bool(options.get("no_stream", false))
		var payload := _build_payload(messages, options, model, stream, quirks)
		var resp: Response = await _send_chat(payload, stream, token, quiet)
		resp.elapsed_ms = Time.get_ticks_msec() - started
		if resp.ok or resp.cancelled:
			if resp.ok and not quiet:
				request_completed.emit(resp.message)
			return resp
		# Request-shape problems we can fix by ourselves (and remember).
		var fix := _adapt_request(resp, payload, quirks, options)
		if fix != "" and fixes < 5:
			fixes += 1
			AiCopilotLogger.warn("adapting request for '%s': %s" % [model, fix])
			if not quirks.is_empty():
				_settings.set_quirks(qkey, quirks)
			if not quiet:
				stream_reset.emit()
			continue
		if _is_retryable(resp) and attempt < AiCopilotConst.MAX_RETRIES:
			attempt += 1
			var wait := _retry_delay(resp, attempt)
			if not quiet:
				status_changed.emit("%s — retrying in %ds (%d/%d)…" % [resp.error.get_slice(".", 0), int(wait), attempt, AiCopilotConst.MAX_RETRIES])
				stream_reset.emit()
			AiCopilotLogger.warn("retry %d after %s (%s)" % [attempt, resp.kind, resp.detail.left(200)])
			if await _sleep(wait, token):
				var c := Response.new()
				c.cancelled = true
				c.kind = "cancelled"
				return c
			continue
		if not quiet:
			request_failed.emit(resp.status_code, resp.detail)
		AiCopilotLogger.err("chat failed: %s | %s" % [resp.error, resp.detail.left(500)])
		return resp
	return Response.new() # unreachable

func _build_payload(messages: Array, options: Dictionary, model: String, stream: bool, quirks: Dictionary) -> Dictionary:
	var pid := _settings.provider_id()
	var out := {"model": model, "messages": messages, "stream": stream}
	var temp := float(options.get("temperature", _settings.get_value("temperature")))
	if temp >= 0.0 and not bool(quirks.get("no_temperature", false)):
		out["temperature"] = temp
	var mt := int(options.get("max_tokens", _settings.get_value("max_tokens")))
	if quirks.has("max_tokens_cap"):
		mt = mini(mt, int(quirks["max_tokens_cap"]))
	if options.has("_max_tokens_override"):
		mt = int(options["_max_tokens_override"])
	if mt > 0 and not bool(quirks.get("no_max_tokens", false)):
		var param := String(quirks.get("max_tokens_param", AiCopilotProviders.flag(pid, "max_tokens_param", "max_tokens")))
		out[param] = mt
	var tools = options.get("tools", [])
	if tools is Array and tools.size() > 0:
		out["tools"] = tools
	if stream and bool(AiCopilotProviders.flag(pid, "stream_usage", false)) and not bool(quirks.get("no_stream_options", false)):
		out["stream_options"] = {"include_usage": true}
	return out

func _send_chat(payload: Dictionary, stream: bool, token: Dictionary, quiet: bool) -> Response:
	var resp := Response.new()
	var base := _settings.effective_base_url()
	if base == "":
		resp.kind = "bad_request"
		resp.error = "No API base URL is configured. Open Settings and pick a provider."
		return resp
	var url := base + AiCopilotConst.CHAT_COMPLETIONS_PATH
	var headers := _settings.effective_headers()
	headers["Content-Type"] = "application/json"
	headers["Accept"] = "text/event-stream" if stream else "application/json"
	var acc := _Accumulator.new(self, quiet)
	var parser := AiCopilotSSEStream.new()
	var sink := func(bytes: PackedByteArray) -> void:
		for ev in parser.feed(bytes):
			_handle_event(ev, acc)
	var body := JSON.stringify(payload, "", false)
	if AiCopilotLogger.is_verbose():
		AiCopilotLogger.debug("POST %s (%d bytes, stream=%s)" % [url, body.length(), str(stream)])
	var r: Dictionary = await http_request(HTTPClient.METHOD_POST, url, headers, body, token, sink if stream else Callable())
	resp.status_code = int(r.get("code", 0))
	if bool(r.get("cancelled", false)):
		resp.cancelled = true
		resp.kind = "cancelled"
		return resp
	if bool(r.get("streamed", false)):
		for ev in parser.finish():
			_handle_event(ev, acc)
	var transport_err := String(r.get("error", ""))
	if transport_err != "":
		# A stream that already delivered a complete answer before the socket
		# dropped is still usable.
		if acc.finish_reason != "" and (acc.text != "" or not acc.calls.is_empty()):
			pass
		else:
			resp.kind = "timeout" if bool(r.get("timed_out", false)) else "network"
			resp.error = transport_err
			resp.detail = transport_err
			return resp
	var code := resp.status_code
	var body_bytes: PackedByteArray = r.get("body", PackedByteArray())
	if code < 200 or code >= 300:
		var body_text := body_bytes.get_string_from_utf8()
		_classify_http_error(resp, code, body_text, url)
		resp.retry_after = float(r.get("retry_after", 0.0))
		return resp
	if not bool(r.get("streamed", false)):
		var text := body_bytes.get_string_from_utf8()
		var trimmed := text.strip_edges()
		if trimmed.begins_with("data:") or trimmed.begins_with(":") or trimmed.begins_with("event:"):
			# SSE without an event-stream content type.
			var p2 := AiCopilotSSEStream.new()
			for ev in p2.feed(text.to_utf8_buffer() + PackedByteArray([10])):
				_handle_event(ev, acc)
			for ev in p2.finish():
				_handle_event(ev, acc)
		else:
			var obj = AiCopilotLLMTypes.parse_json(trimmed)
			if obj is Dictionary:
				if obj.get("error") != null and not obj.has("choices"):
					acc.error = _error_text(obj)
				else:
					_apply_completion(obj, acc, false)
			elif trimmed != "":
				resp.kind = "bad_request"
				resp.error = "The provider returned something that isn't a chat completion. Check the Base URL."
				resp.detail = trimmed.left(400)
				return resp
	acc.flush()
	if acc.error != "" and acc.text == "" and acc.calls.is_empty():
		_classify_http_error(resp, 400, JSON.stringify({"error": {"message": acc.error}}), url)
		if resp.kind == "bad_request":
			resp.kind = "server"
		return resp
	resp.message = acc.build_message()
	resp.finish_reason = acc.finish_reason
	resp.usage = acc.usage
	if acc.usage != null and not quiet:
		usage_received.emit(acc.usage)
	resp.ok = true
	return resp

# --------------------------------------------------------- response parsing

func _handle_event(ev: Dictionary, acc: _Accumulator) -> void:
	if String(ev.get("raw", "")) == "[DONE]":
		acc.done = true
		return
	var obj = ev.get("data")
	if not (obj is Dictionary):
		return
	if String(ev.get("event", "")) == "error" or (obj.get("error") != null and not obj.has("choices")):
		acc.error = _error_text(obj)
		return
	_apply_completion(obj, acc, true)

func _apply_completion(obj: Dictionary, acc: _Accumulator, streaming: bool) -> void:
	var u = obj.get("usage")
	if u is Dictionary:
		acc.usage = AiCopilotLLMTypes.Usage.new(_i(u.get("prompt_tokens")), _i(u.get("completion_tokens")))
	var choices = obj.get("choices")
	if not (choices is Array) or choices.is_empty():
		return
	var ch = choices[0]
	if not (ch is Dictionary):
		return
	var d = ch.get("delta") if streaming else ch.get("message")
	if not (d is Dictionary):
		d = ch.get("message") if streaming else ch.get("delta")
	if d is Dictionary:
		_feed_content(d.get("content"), acc)
		var r := ""
		for key in ["reasoning_content", "reasoning", "thinking"]:
			var v = d.get(key)
			if v is String and v != "":
				r = v
				break
		if r == "" and d.get("reasoning_details") is Array:
			for item in d["reasoning_details"]:
				if item is Dictionary:
					r += AiCopilotLLMTypes.s(item.get("text", item.get("summary", "")))
		if r != "":
			acc.add_reasoning(r)
		var tcs = d.get("tool_calls")
		if tcs is Array:
			for i in tcs.size():
				if tcs[i] is Dictionary:
					acc.feed_tool_call(i, tcs[i], streaming)
		var fc = d.get("function_call") # legacy single-function format
		if fc is Dictionary:
			acc.feed_tool_call(0, {"index": 0, "function": fc}, streaming)
	var fr = ch.get("finish_reason")
	if fr is String and fr != "":
		acc.finish_reason = fr

func _feed_content(c, acc: _Accumulator) -> void:
	if c is String:
		if c != "":
			acc.add_text(c)
	elif c is Array:
		for part in c:
			if part is String:
				acc.add_text(part)
			elif part is Dictionary:
				var t := String(part.get("type", "text"))
				if t == "thinking" or t == "reasoning":
					var th = part.get("thinking", part.get("text", ""))
					if th is Array:
						for x in th:
							if x is Dictionary:
								acc.add_reasoning(AiCopilotLLMTypes.s(x.get("text", "")))
					else:
						acc.add_reasoning(AiCopilotLLMTypes.s(th))
				else:
					acc.add_text(AiCopilotLLMTypes.s(part.get("text", "")))

static func _i(v) -> int:
	if v is int or v is float:
		return int(v)
	return 0

# -------------------------------------------------------------- error logic

static func _error_text(obj: Dictionary) -> String:
	var e = obj.get("error")
	if e is Dictionary:
		var m := AiCopilotLLMTypes.s(e.get("message", ""))
		var meta = e.get("metadata")
		if meta is Dictionary and meta.get("raw") != null:
			m += " — " + AiCopilotLLMTypes.s(meta["raw"]).left(300)
		return m if m != "" else JSON.stringify(e).left(400)
	if e is String:
		return e
	for k in ["message", "detail", "msg"]:
		if obj.get(k) != null:
			return AiCopilotLLMTypes.s(obj[k])
	return JSON.stringify(obj).left(400)

static func extract_error_message(body: String) -> String:
	var b := body.strip_edges()
	var parsed = AiCopilotLLMTypes.parse_json(b)
	if parsed is Array and parsed.size() > 0 and parsed[0] is Dictionary:
		parsed = parsed[0]
	if parsed is Dictionary:
		return _error_text(parsed)
	# HTML error pages etc.: strip tags and keep it short.
	var re := RegEx.create_from_string("<[^>]+>")
	return re.sub(b, " ", true).strip_edges().left(300)

func _classify_http_error(resp: Response, code: int, body: String, url: String) -> void:
	var detail := extract_error_message(body)
	var low := detail.to_lower()
	resp.status_code = code
	resp.detail = detail
	var host := _parse_url(url).get("host", url)
	if _matches_any(low, ["does not support tools", "tool use is not supported", "tools are not supported", "tools is not supported", "tool calling is not supported", "function calling is not", "does not support function", "no endpoints found that support tool", "support tool use"]):
		resp.kind = "tools_unsupported"
		resp.error = "This model doesn't support tool calling, which the agent needs to read and edit your project. Choose a model with tool/function-calling support in Settings."
	elif _matches_any(low, ["context length", "context_length", "maximum context", "context window", "prompt is too long", "too many tokens", "reduce the length", "exceeds the context", "input is too long", "input length", "tokens per minute", "request too large", "maximum prompt length"]):
		resp.kind = "context"
		resp.error = "The conversation is too long for this model's context window."
	elif code == 401 or code == 403:
		resp.kind = "auth"
		resp.error = "%s rejected the API key (HTTP %d). Check the key in Settings." % [host, code]
	elif code == 404:
		resp.kind = "not_found"
		if low.contains("model"):
			resp.error = "The model wasn't found (HTTP 404). Check the model id — use Fetch in Settings to list available models."
		else:
			resp.error = "Endpoint not found (HTTP 404) at %s. Check the Base URL in Settings." % url
	elif code == 402 or (code == 429 and _matches_any(low, ["quota", "billing", "insufficient", "credit", "balance"])):
		resp.kind = "billing"
		resp.error = "Your account at %s is out of credits or quota (HTTP %d)." % [host, code]
	elif code == 429:
		resp.kind = "rate_limit"
		resp.error = "Rate limited by %s (HTTP 429)." % host
	elif code >= 500 or _matches_any(low, ["overloaded"]):
		resp.kind = "server"
		resp.error = "%s had a server error (HTTP %d)." % [host, code]
	else:
		resp.kind = "bad_request"
		resp.error = "The provider rejected the request (HTTP %d)." % code
	if detail != "" and resp.kind != "context":
		resp.error += "\n" + detail.left(400)

static func _matches_any(s: String, needles: Array) -> bool:
	for n in needles:
		if s.contains(n):
			return true
	return false

func _is_retryable(resp: Response) -> bool:
	if resp.cancelled:
		return false
	if resp.kind in ["network", "timeout", "rate_limit", "server"]:
		return true
	return resp.status_code in [408, 409, 425, 429, 500, 502, 503, 504, 520, 522, 524, 529]

func _retry_delay(resp: Response, attempt: int) -> float:
	if resp.retry_after > 0.0:
		return clampf(resp.retry_after, 1.0, 30.0)
	return [2.0, 5.0, 12.0][clampi(attempt - 1, 0, 2)]

# Fix request parameters a provider/model rejected. Returns a description of the
# change, or "" when nothing can be fixed automatically.
func _adapt_request(resp: Response, payload: Dictionary, quirks: Dictionary, options: Dictionary) -> String:
	if not (resp.status_code in [400, 422] or resp.kind == "context"):
		return ""
	var t := (resp.detail + " " + resp.error).to_lower()
	var mt_param := "max_completion_tokens" if payload.has("max_completion_tokens") else ("max_tokens" if payload.has("max_tokens") else "")
	var mt := int(payload.get(mt_param, 0)) if mt_param != "" else 0
	# "maximum context length is X tokens ... (Y in the messages, Z in the completion)"
	if mt > 0 and not options.has("_max_tokens_override"):
		var ctx := _first_int(t, ["maximum context length is (\\d+)", "context length is (\\d+)", "context window of (\\d+)", "context_length of (\\d+)"])
		var used := _first_int(t, ["(\\d+) in the messages", "(\\d+) tokens? in the prompt", "prompt contains (\\d+)", "input tokens \\((\\d+)\\)", "requested (\\d+) input"])
		if ctx > 0 and used > 0 and used < ctx - 512:
			options["_max_tokens_override"] = ctx - used - 256
			return "max output tokens reduced to %d to fit the context window" % (ctx - used - 256)
	if resp.kind == "context":
		return ""
	if payload.has("temperature") and t.contains("temperature"):
		quirks["no_temperature"] = true
		return "model rejects 'temperature'; omitting it"
	if payload.has("stream_options") and t.contains("stream_options"):
		quirks["no_stream_options"] = true
		return "provider rejects 'stream_options'; omitting it"
	if mt_param == "max_tokens" and t.contains("max_completion_tokens"):
		quirks["max_tokens_param"] = "max_completion_tokens"
		return "using 'max_completion_tokens' instead of 'max_tokens'"
	if mt_param == "max_completion_tokens" and t.contains("max_completion_tokens") and _matches_any(t, ["unrecognized", "unknown", "not support", "unsupported", "extra", "unexpected", "not permitted", "not allowed"]):
		quirks["max_tokens_param"] = "max_tokens"
		return "using 'max_tokens' instead of 'max_completion_tokens'"
	if mt > 0 and (t.contains("max_tokens") or t.contains("max_completion_tokens") or t.contains("max_output_tokens") or t.contains("output tokens")):
		var cap := _extract_token_cap(t, mt)
		if cap > 0 and cap < mt:
			quirks["max_tokens_cap"] = cap
			return "max output tokens capped at %d for this model" % cap
	if bool(payload.get("stream", false)) and t.contains("stream") and _matches_any(t, ["not support", "unsupported", "not available", "not allowed"]):
		quirks["no_stream"] = true
		return "model doesn't support streaming; using non-streaming requests"
	return ""

static func _first_int(t: String, patterns: Array) -> int:
	for p in patterns:
		var m := RegEx.create_from_string(p).search(t)
		if m:
			return int(m.get_string(1))
	return 0

static func _extract_token_cap(t: String, current: int) -> int:
	var patterns := [
		"\\[1,\\s*(\\d+)\\]",
		"\\d+\\s*>\\s*(\\d+)",
		"(?:less than or equal to|<=|at most|up to|no more than|cannot exceed|must not exceed|maximum value for [`'\"]?\\w+[`'\"]? is|maximum allowed (?:value|number of output tokens)? ?(?:is|of)?|max(?:imum)? (?:is|of))\\s*[`'\"]?(\\d{3,7})",
	]
	for p in patterns:
		var re := RegEx.create_from_string(p)
		for m in re.search_all(t):
			var n := int(m.get_string(1))
			if n >= 256 and n < current:
				return n
	return 0

func _sleep(seconds: float, token: Dictionary) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		if bool(token.get("cancelled", false)):
			return true
		await get_tree().process_frame
	return false

# ---------------------------------------------------------------- HTTP core

static func _parse_url(url: String) -> Dictionary:
	var s := url.strip_edges()
	var tls := true
	if s.begins_with("https://"):
		s = s.substr(8)
	elif s.begins_with("http://"):
		s = s.substr(7)
		tls = false
	var slash := s.find("/")
	var hostport := s if slash == -1 else s.substr(0, slash)
	var path := "/" if slash == -1 else s.substr(slash)
	var host := hostport
	var port := -1
	var colon := hostport.rfind(":")
	if colon != -1 and not hostport.ends_with("]"):
		host = hostport.substr(0, colon)
		port = int(hostport.substr(colon + 1))
	return {"tls": tls, "host": host, "port": port, "path": path}

# Low-level request. If `sink` is valid and the response is a 2xx event stream,
# body bytes are handed to `sink` as they arrive instead of being buffered.
# Returns {code, headers, body, streamed, error, timed_out, cancelled, retry_after}.
func http_request(method: int, url: String, headers: Dictionary, body: String, token: Dictionary, sink: Callable = Callable()) -> Dictionary:
	var u := _parse_url(url)
	var out := {"code": 0, "headers": {}, "body": PackedByteArray(), "streamed": false, "error": "", "timed_out": false, "cancelled": false, "retry_after": 0.0}
	if String(u["host"]) == "":
		out["error"] = "Invalid URL: %s" % url
		return out
	var http := HTTPClient.new()
	var err := http.connect_to_host(u["host"], u["port"], TLSOptions.client() if u["tls"] else null)
	if err != OK:
		out["error"] = "Couldn't connect to %s (%s)." % [u["host"], error_string(err)]
		return out
	var t0 := Time.get_ticks_msec()
	while http.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
		http.poll()
		if bool(token.get("cancelled", false)):
			http.close()
			out["cancelled"] = true
			return out
		if Time.get_ticks_msec() - t0 > int(AiCopilotConst.CONNECT_TIMEOUT_S * 1000.0):
			http.close()
			out["error"] = "Timed out connecting to %s." % u["host"]
			out["timed_out"] = true
			return out
		await get_tree().process_frame
	var st := http.get_status()
	if st != HTTPClient.STATUS_CONNECTED:
		http.close()
		match st:
			HTTPClient.STATUS_CANT_RESOLVE:
				out["error"] = "Couldn't resolve host '%s'. Check the Base URL and your internet connection." % u["host"]
			HTTPClient.STATUS_CANT_CONNECT:
				out["error"] = "Couldn't connect to %s%s. Is the server running and reachable?" % [u["host"], (":%d" % u["port"]) if int(u["port"]) > 0 else ""]
			HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
				out["error"] = "Secure (TLS) connection to %s failed. If this is a local server, use an http:// URL." % u["host"]
			_:
				out["error"] = "Connection to %s failed (status %d)." % [u["host"], st]
		return out
	var hdrs := PackedStringArray()
	for k in headers:
		hdrs.append("%s: %s" % [k, headers[k]])
	err = http.request(method, u["path"], hdrs, body)
	if err != OK:
		http.close()
		out["error"] = "Request to %s failed to start (%s)." % [u["host"], error_string(err)]
		return out
	t0 = Time.get_ticks_msec()
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		http.poll()
		if bool(token.get("cancelled", false)):
			http.close()
			out["cancelled"] = true
			return out
		if Time.get_ticks_msec() - t0 > int(AiCopilotConst.FIRST_BYTE_TIMEOUT_S * 1000.0):
			http.close()
			out["error"] = "%s didn't respond within %d seconds." % [u["host"], int(AiCopilotConst.FIRST_BYTE_TIMEOUT_S)]
			out["timed_out"] = true
			return out
		await get_tree().process_frame
	if not http.has_response():
		http.close()
		out["error"] = "%s closed the connection without a response." % u["host"]
		return out
	var code := http.get_response_code()
	out["code"] = code
	var rh := {}
	var raw_headers := http.get_response_headers_as_dictionary()
	for k in raw_headers:
		rh[String(k).to_lower()] = raw_headers[k]
	out["headers"] = rh
	if rh.has("retry-after"):
		out["retry_after"] = float(String(rh["retry-after"]).to_float())
	var ctype := String(rh.get("content-type", "")).to_lower()
	var streaming := sink.is_valid() and code >= 200 and code < 300 and (ctype.contains("event-stream") or ctype == "")
	out["streamed"] = streaming
	var buf := PackedByteArray()
	var last := Time.get_ticks_msec()
	var first_chunk := true
	while http.get_status() == HTTPClient.STATUS_BODY:
		http.poll()
		var chunk := http.read_response_body_chunk()
		if chunk.size() > 0:
			last = Time.get_ticks_msec()
			# A 2xx JSON body when we asked for a stream: buffer it instead.
			if streaming and first_chunk and ctype == "":
				var head := chunk.slice(0, 16).get_string_from_utf8().strip_edges()
				if head.begins_with("{"):
					streaming = false
					out["streamed"] = false
			first_chunk = false
			if streaming:
				sink.call(chunk)
			else:
				buf.append_array(chunk)
			continue
		if bool(token.get("cancelled", false)):
			http.close()
			out["cancelled"] = true
			return out
		var limit := AiCopilotConst.STREAM_IDLE_TIMEOUT_S if not first_chunk else AiCopilotConst.FIRST_BYTE_TIMEOUT_S
		if Time.get_ticks_msec() - last > int(limit * 1000.0):
			http.close()
			out["error"] = "The response from %s stalled (no data for %d seconds)." % [u["host"], int(limit)]
			out["timed_out"] = true
			out["body"] = buf
			return out
		await get_tree().process_frame
	http.close()
	out["body"] = buf
	return out

# --------------------------------------------------------------- utilities

# GET /models. Returns {ok, models: PackedStringArray, context: {id: tokens}, error, status}.
func fetch_models() -> Dictionary:
	var base := _settings.effective_base_url()
	if base == "":
		return {"ok": false, "models": PackedStringArray(), "context": {}, "error": "no base URL set", "status": 0}
	var headers := _settings.models_headers()
	headers["Accept"] = "application/json"
	var r: Dictionary = await http_request(HTTPClient.METHOD_GET, base + "/models", headers, "", {"cancelled": false})
	var code := int(r.get("code", 0))
	if String(r.get("error", "")) != "":
		return {"ok": false, "models": PackedStringArray(), "context": {}, "error": String(r["error"]), "status": code}
	var body_str := (r.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
	if code < 200 or code >= 300:
		var msg := extract_error_message(body_str)
		var hint := ""
		if code == 401 or code == 403:
			hint = " — check your API key."
		return {"ok": false, "models": PackedStringArray(), "context": {}, "error": "HTTP %d: %s%s" % [code, msg.left(200), hint], "status": code}
	var parsed = AiCopilotLLMTypes.parse_json(body_str)
	var items: Array = []
	if parsed is Dictionary:
		for key in ["data", "models"]:
			if parsed.get(key) is Array:
				items = parsed[key]
				break
	elif parsed is Array:
		items = parsed
	var strip := String(AiCopilotProviders.flag(_settings.provider_id(), "strip_model_prefix", ""))
	var out := PackedStringArray()
	var ctx := {}
	var seen := {}
	for item in items:
		var mid := ""
		if item is Dictionary:
			mid = AiCopilotLLMTypes.s(item.get("id", item.get("name", item.get("model", "")))).strip_edges()
		elif item is String:
			mid = item
		if strip != "" and mid.begins_with(strip):
			mid = mid.substr(strip.length())
		if mid == "" or seen.has(mid):
			continue
		seen[mid] = true
		out.append(mid)
		if item is Dictionary:
			for ck in ["context_length", "max_input_tokens", "context_window", "max_model_len", "max_context_length", "inputTokenLimit"]:
				if item.get(ck) is int or item.get(ck) is float:
					ctx[mid] = int(item[ck])
					break
			if not ctx.has(mid) and item.get("top_provider") is Dictionary and (item["top_provider"].get("context_length") is int or item["top_provider"].get("context_length") is float):
				ctx[mid] = int(item["top_provider"]["context_length"])
	out.sort()
	return {"ok": true, "models": out, "context": ctx, "error": "", "status": code}

# End-to-end check: can we reach the endpoint, authenticate, use the model, and
# does it call tools? Returns {ok, tools_ok, message, elapsed_ms}.
func test_connection() -> Dictionary:
	var problem := _settings.setup_problem()
	if problem != "":
		return {"ok": false, "tools_ok": false, "message": problem}
	var tool := {"type": "function", "function": {
		"name": "report_status",
		"description": "Report that the connection test succeeded.",
		"parameters": {"type": "object", "properties": {"ok": {"type": "boolean", "description": "Always true"}}, "required": ["ok"]},
	}}
	var msgs := [
		{"role": "system", "content": "You are a connection test. Respond only by calling the report_status tool."},
		{"role": "user", "content": "Call report_status with ok=true. Do not write any text."},
	]
	var resp: Response = await chat(msgs, {"tools": [tool], "quiet": true, "max_tokens": 2048})
	var secs := resp.elapsed_ms / 1000.0
	if not resp.ok:
		return {"ok": false, "tools_ok": resp.kind != "tools_unsupported", "message": resp.error, "elapsed_ms": resp.elapsed_ms}
	var called := false
	for tc in resp.message.tool_calls:
		if tc.name == "report_status":
			called = true
	if called:
		return {"ok": true, "tools_ok": true, "message": "Connected — %s answered in %.1fs and supports tool calling." % [String(_settings.get_value("model")), secs], "elapsed_ms": resp.elapsed_ms}
	return {"ok": true, "tools_ok": false, "message": "Connected, but the model answered with text instead of calling a tool. It may not support tool calling, which the agent needs — try another model.", "elapsed_ms": resp.elapsed_ms}

# ------------------------------------------------------- 1.0 compatibility

func send_messages_batch(messages: Array, options: Dictionary = {}) -> AiCopilotLLMTypes.Message:
	var o := options.duplicate()
	o["no_stream"] = true
	o["quiet"] = true
	var resp: Response = await chat(messages, o)
	return resp.message if resp.ok else AiCopilotLLMTypes.Message.new("assistant", "")

func send_messages_stream(messages: Array, options: Dictionary = {}) -> AiCopilotLLMTypes.Message:
	var resp: Response = await chat(messages, options)
	return resp.message if resp.ok else AiCopilotLLMTypes.Message.new("assistant", "")

func send_messages_fake_stream(messages: Array, options: Dictionary = {}) -> AiCopilotLLMTypes.Message:
	return await send_messages_stream(messages, options)

# ------------------------------------------------------------- accumulator

class _Accumulator:
	extends RefCounted
	var client
	var quiet := false
	var text := ""
	var reasoning := ""
	var calls: Dictionary = {} # key -> {id, name, args, args_obj}
	var order: Array = []
	var _last_key := -1
	var finish_reason := ""
	var done := false
	var error := ""
	var usage: AiCopilotLLMTypes.Usage = null
	# Inline <think>…</think> handling (Qwen/DeepSeek-R1 style local models).
	var _pending := ""
	var _in_think := false
	var _think_checked := false

	func _init(p_client, p_quiet: bool) -> void:
		client = p_client
		quiet = p_quiet

	func add_text(t: String) -> void:
		if t == "":
			return
		_pending += t
		_drain_pending(false)

	func flush() -> void:
		_drain_pending(true)

	func _drain_pending(final: bool) -> void:
		while _pending != "":
			if not _think_checked:
				var lead := _pending.strip_edges(true, false)
				if lead == "" or ("<think>".begins_with(lead) and not final):
					return # still could be the start of a <think> tag
				_think_checked = true
				if lead.begins_with("<think>"):
					_in_think = true
					_pending = lead.substr(7)
					continue
			if _in_think:
				var close := _pending.find("</think>")
				if close == -1:
					# keep a possible partial closing tag in the buffer
					var keep := 0 if final else mini(_pending.length(), 8)
					var emit := _pending.substr(0, _pending.length() - keep)
					if emit != "":
						add_reasoning(emit)
					_pending = _pending.substr(_pending.length() - keep)
					if final:
						_pending = ""
					return
				add_reasoning(_pending.substr(0, close))
				_pending = _pending.substr(close + 8).lstrip("\n")
				_in_think = false
				continue
			_emit_text(_pending)
			_pending = ""

	func _emit_text(t: String) -> void:
		text += t
		if not quiet:
			client.text_delta.emit(t)
			var ch := AiCopilotLLMTypes.ResponseChunk.new()
			ch.delta_text = t
			client.chunk_received.emit(ch)

	func add_reasoning(r: String) -> void:
		if r == "":
			return
		reasoning += r
		if not quiet:
			client.reasoning_delta.emit(r)
			client.reasoning_received.emit(r)

	func feed_tool_call(pos: int, tc: Dictionary, streaming: bool) -> void:
		var id := AiCopilotLLMTypes.s(tc.get("id"))
		var idx = tc.get("index")
		var key := -1
		if idx is int or idx is float:
			key = int(idx)
		elif not streaming:
			key = pos
		else:
			# No index (e.g. Gemini): a new id starts a new call, otherwise it
			# continues the most recent one.
			if id != "":
				for k in calls:
					if calls[k]["id"] == id:
						key = k
				if key == -1:
					key = order.size()
			else:
				key = _last_key if _last_key != -1 else 0
		if not calls.has(key):
			calls[key] = {"id": "", "name": "", "args": ""}
			order.append(key)
		_last_key = key
		var e: Dictionary = calls[key]
		if id != "":
			e["id"] = id
		var fn = tc.get("function")
		if not (fn is Dictionary):
			fn = {}
		var nm := AiCopilotLLMTypes.s(fn.get("name"))
		if nm != "":
			e["name"] = nm
		var a = fn.get("arguments")
		if a is Dictionary or a is Array:
			e["args"] = JSON.stringify(a)
		elif a != null:
			e["args"] += AiCopilotLLMTypes.s(a)

	func build_message() -> AiCopilotLLMTypes.Message:
		var m := AiCopilotLLMTypes.Message.new("assistant", text)
		m.reasoning = reasoning
		var i := 0
		for key in order:
			var e: Dictionary = calls[key]
			if String(e["name"]).strip_edges() == "":
				AiCopilotLogger.warn("dropping tool call without a name (args=%s)" % String(e["args"]).left(200))
				continue
			var cid := String(e["id"])
			if cid == "":
				cid = "call_%d_%s" % [i, str(randi()).md5_text().left(8)]
			var args := String(e["args"]).strip_edges()
			m.tool_calls.append(AiCopilotLLMTypes.ToolCall.new(cid, String(e["name"]).strip_edges(), args if args != "" else "{}"))
			i += 1
		return m
