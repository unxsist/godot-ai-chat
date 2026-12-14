@tool
class_name AiCopilotMcpServer
extends Node

# A small Model Context Protocol server (Streamable HTTP transport, JSON
# responses) that lets external coding agents (Claude Code, Cursor, VS Code,
# Codex, Gemini CLI, …) use AI Copilot's Godot tools: scene editing, docs
# lookup, compile checks, running the game, screenshots and so on.
#
# It only listens on 127.0.0.1, only accepts JSON POSTs without a foreign (or
# "null") Origin, so web pages can't reach it, and can require a token.

# A tool call finished: client name, tool name, arguments, result, milliseconds.
signal tool_called(client: String, name: String, args: Dictionary, result: AiCopilotLLMTypes.ToolResult, ms: int)
# A client connected / initialized a session.
signal client_seen(client: String)
signal state_changed()

const DEFAULT_PORT := 6550
const PROTOCOL_VERSIONS := ["2025-06-18", "2025-03-26", "2024-11-05"]
# Not offered to external agents: they have their own shell and task list.
const EXCLUDED_TOOLS := ["todowrite", "run_command"]
const MAX_HEADER_BYTES := 32 * 1024
const MAX_BODY_BYTES := 16 * 1024 * 1024
const IDLE_CLOSE_MS := 120_000
# Read-only in the sense that they don't edit files, but they run the game.
const RUNS_GAME := ["run_project", "run_scene", "stop_project", "run_and_capture"]
const LOCAL_HOSTS := ["127.0.0.1", "localhost", "[::1]"]

const INSTRUCTIONS := "These tools operate inside the Godot editor that has the project open. Use them for anything Godot-specific: inspect and edit scenes (get_scene_tree, add_node, set_node_properties, remove_node, create_scene), look up the engine API for this exact Godot version (godot_docs), check scripts for errors (check_scripts), run the game and collect runtime errors (run_and_capture, get_game_log), take screenshots of the editor or game, and change project settings and input actions. Prefer write_file/edit_file from this server for project files: they keep the open editor tabs in sync and report compile errors immediately. Paths are res:// paths (relative paths are resolved against the project root)."

class Conn:
	extends RefCounted
	var peer: StreamPeerTCP
	var buf := PackedByteArray()
	var busy := false
	var last_ms := 0
	# Bytes still to send. Written without blocking, so a client that stops
	# reading can't freeze the editor.
	var out := PackedByteArray()
	var close_after := false

var _server: TCPServer = null
var _conns: Array = []
var _registry: AiCopilotToolRegistry = null
var _port := 0
var _error := ""
var _call_seq := 0
var _running_call := false
var _clients := {}
var last_client := ""
var calls_total := 0
# When not empty, every request must carry it (?token=… or a Bearer header).
var token := ""
# Tools offered over MCP even when the in-editor agent doesn't have them.
var _extra := {}

func set_registry(r: AiCopilotToolRegistry) -> void:
	_registry = r
	_extra.clear()
	# External agents can see images even if the configured model can't.
	if _registry and not _registry.has_tool("take_screenshot"):
		_extra["take_screenshot"] = AiCopilotToolRegistry.ToolDef.new("take_screenshot",
			"Take a screenshot of the Godot editor: 'editor' (whole window), '2d' or '3d' (the scene viewport).",
			{"type": "object", "properties": {"target": {"type": "string", "enum": ["editor", "2d", "3d"], "description": "What to capture (default: the viewport of the current main screen)"}}, "required": []},
			func(_c, a): return AiCopilotEditorTools.capture_screenshot(a))

func _def(name: String) -> AiCopilotToolRegistry.ToolDef:
	if name in EXCLUDED_TOOLS:
		return null
	if _registry and _registry.has_tool(name):
		return _registry.get_tool(name)
	return _extra.get(name, null)

func is_running() -> bool:
	return _server != null and _server.is_listening()

func port() -> int:
	return _port

func last_error() -> String:
	return _error

func url() -> String:
	return "http://127.0.0.1:%d/mcp" % _port

static func make_url(p_port: int, p_token: String = "") -> String:
	return "http://127.0.0.1:%d/mcp%s" % [p_port, ("?token=" + p_token) if p_token != "" else ""]

static func new_token() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()

func start(p_port: int) -> bool:
	stop()
	_server = TCPServer.new()
	var err := _server.listen(p_port, "127.0.0.1")
	if err != OK:
		_server = null
		_error = "Port %d is already in use (another Godot editor with AI Copilot, or another program). Pick a different port." % p_port if err == ERR_ALREADY_IN_USE or err == ERR_CANT_CREATE else "Couldn't listen on port %d (error %d)." % [p_port, err]
		AiCopilotLogger.warn("MCP server: " + _error)
		state_changed.emit()
		return false
	_port = p_port
	_error = ""
	set_process(true)
	AiCopilotLogger.info("MCP server listening on %s" % url())
	state_changed.emit()
	return true

func stop() -> void:
	for c in _conns:
		var conn: Conn = c
		_flush(conn)
		conn.peer.disconnect_from_host()
	_conns.clear()
	if _server:
		_server.stop()
		_server = null
		state_changed.emit()
	set_process(false)

func _exit_tree() -> void:
	stop()

func _process(_delta: float) -> void:
	if _server == null:
		return
	while _server.is_connection_available():
		var c := Conn.new()
		c.peer = _server.take_connection()
		c.last_ms = Time.get_ticks_msec()
		_conns.append(c)
	var now := Time.get_ticks_msec()
	for c in _conns.duplicate():
		var conn: Conn = c
		conn.peer.poll()
		if conn.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_conns.erase(conn)
			continue
		var avail := conn.peer.get_available_bytes()
		if avail > 0:
			var r := conn.peer.get_partial_data(avail)
			if int(r[0]) == OK:
				conn.buf.append_array(r[1])
				conn.last_ms = now
		if not conn.out.is_empty():
			_flush(conn)
			if not conn.out.is_empty():
				if now - conn.last_ms > IDLE_CLOSE_MS:
					_close(conn)
				continue
		if conn.close_after:
			_close(conn)
			continue
		if not conn.busy and conn.buf.size() > 0:
			_try_request(conn)
		if not conn.busy and conn.out.is_empty() and now - conn.last_ms > IDLE_CLOSE_MS:
			_close(conn)

func _close(c: Conn) -> void:
	c.peer.disconnect_from_host()
	_conns.erase(c)

func _flush(c: Conn) -> void:
	if c.out.is_empty():
		return
	var r := c.peer.put_partial_data(c.out)
	if int(r[0]) != OK:
		c.out = PackedByteArray()
		c.close_after = true
		return
	var sent := int(r[1])
	if sent > 0:
		c.out = c.out.slice(sent)
		c.last_ms = Time.get_ticks_msec()

# ------------------------------------------------------------------ HTTP

static func _find_header_end(buf: PackedByteArray) -> int:
	var n := mini(buf.size(), MAX_HEADER_BYTES + 4)
	for i in range(3, n):
		if buf[i] == 10 and buf[i - 1] == 13 and buf[i - 2] == 10 and buf[i - 3] == 13:
			return i + 1
	return -1

func _try_request(c: Conn) -> void:
	var hend := _find_header_end(c.buf)
	if hend == -1:
		if c.buf.size() > MAX_HEADER_BYTES:
			_respond(c, 431, "Request Header Fields Too Large", {}, "", true)
		return
	var head := c.buf.slice(0, hend).get_string_from_utf8()
	var lines := head.split("\r\n", false)
	if lines.is_empty():
		_respond(c, 400, "Bad Request", {}, "", true)
		return
	var first := lines[0].split(" ", false)
	if first.size() < 2:
		_respond(c, 400, "Bad Request", {}, "", true)
		return
	var method := first[0].to_upper()
	var path := first[1].get_slice("?", 0)
	var query := first[1].substr(first[1].find("?") + 1) if first[1].contains("?") else ""
	var headers := {}
	for i in range(1, lines.size()):
		var p := lines[i].find(":")
		if p > 0:
			headers[lines[i].substr(0, p).strip_edges().to_lower()] = lines[i].substr(p + 1).strip_edges()
	var body := PackedByteArray()
	var consumed := hend
	if String(headers.get("transfer-encoding", "")).to_lower().contains("chunked"):
		if c.buf.size() - hend > MAX_BODY_BYTES + 65536:
			_respond(c, 413, "Payload Too Large", {}, "", true)
			return
		var res := _dechunk(c.buf, hend)
		if res.is_empty():
			return # wait for more
		body = res[0]
		consumed = res[1]
	else:
		var length := int(headers.get("content-length", "0"))
		if length > MAX_BODY_BYTES:
			_respond(c, 413, "Payload Too Large", {}, "", true)
			return
		if c.buf.size() < hend + length:
			return # wait for more
		body = c.buf.slice(hend, hend + length)
		consumed = hend + length
	c.buf = c.buf.slice(consumed)
	_handle_http(c, method, path, query, headers, body)

# Decode a chunked body. Returns [body, consumed] or [] when incomplete.
static func _dechunk(buf: PackedByteArray, start: int) -> Array:
	var out := PackedByteArray()
	var i := start
	while true:
		var eol := -1
		for k in range(i, buf.size() - 1):
			if buf[k] == 13 and buf[k + 1] == 10:
				eol = k
				break
		if eol == -1:
			return []
		var size := buf.slice(i, eol).get_string_from_ascii().get_slice(";", 0).strip_edges().hex_to_int()
		i = eol + 2
		if size == 0:
			# Skip trailers up to the final CRLF.
			while true:
				var e := -1
				for k in range(i, buf.size() - 1):
					if buf[k] == 13 and buf[k + 1] == 10:
						e = k
						break
				if e == -1:
					return []
				var empty := e == i
				i = e + 2
				if empty:
					return [out, i]
		if buf.size() < i + size + 2:
			return []
		out.append_array(buf.slice(i, i + size))
		i += size + 2
	return []

static func _host_only(h: String) -> String:
	if h.begins_with("["):
		return h.substr(0, h.find("]") + 1)
	return h.get_slice(":", 0)

# Requests from web pages carry an Origin ("null" from sandboxed frames and
# some redirects), and a Host that isn't localhost when a page uses DNS
# rebinding. MCP clients send neither, so only local origins are allowed.
static func is_allowed_request(headers: Dictionary) -> bool:
	var host := String(headers.get("host", "")).strip_edges().to_lower()
	if host != "" and not (_host_only(host) in LOCAL_HOSTS):
		return false
	var origin := String(headers.get("origin", "")).strip_edges().to_lower()
	if origin == "":
		return true
	if not (origin.begins_with("http://") or origin.begins_with("https://")):
		return false
	return _host_only(origin.get_slice("://", 1).get_slice("/", 0)) in LOCAL_HOSTS

static func token_ok(expected: String, query: String, headers: Dictionary) -> bool:
	if expected == "":
		return true
	var auth := String(headers.get("authorization", "")).strip_edges()
	if auth.to_lower().begins_with("bearer ") and auth.substr(7).strip_edges() == expected:
		return true
	for pair in query.split("&", false):
		if pair.get_slice("=", 0) == "token" and pair.substr(pair.find("=") + 1).uri_decode() == expected:
			return true
	return false

func _cors(headers: Dictionary) -> Dictionary:
	var origin := String(headers.get("origin", ""))
	if origin == "":
		return {}
	return {
		"Access-Control-Allow-Origin": origin,
		"Access-Control-Allow-Methods": "GET, POST, DELETE, OPTIONS",
		"Access-Control-Allow-Headers": "content-type, accept, authorization, mcp-session-id, mcp-protocol-version, last-event-id",
		"Access-Control-Expose-Headers": "mcp-session-id",
		"Vary": "Origin",
	}

func _handle_http(c: Conn, method: String, path: String, query: String, headers: Dictionary, body: PackedByteArray) -> void:
	if not is_allowed_request(headers):
		_respond(c, 403, "Forbidden", {}, "Requests from web pages are not allowed.")
		return
	var cors := _cors(headers)
	if method == "OPTIONS":
		_respond(c, 204, "No Content", cors, "")
		return
	if not token_ok(token, query, headers):
		AiCopilotLogger.warn("MCP: refused a request with a missing or wrong token")
		_respond(c, 403, "Forbidden", cors, "This MCP server needs a token. Copy the URL from AI Copilot → Settings → Integrations (it ends in ?token=…).")
		return
	if path != "/mcp" and path != "/" and path != "/mcp/":
		_respond(c, 404, "Not Found", cors, "Not found. The MCP endpoint is /mcp")
		return
	if method == "GET":
		if String(headers.get("accept", "")).contains("text/event-stream"):
			# No server-initiated stream; clients fall back to plain responses.
			var h := cors.duplicate()
			h["Allow"] = "POST, DELETE, OPTIONS"
			_respond(c, 405, "Method Not Allowed", h, "")
		else:
			_respond(c, 200, "OK", cors, "AI Copilot MCP server for Godot %s is running.\nConnect your MCP client to %s\n" % [AiCopilotGodotTools.godot_version_string(), url()], false, "text/plain; charset=utf-8")
		return
	if method == "DELETE":
		_respond(c, 200, "OK", cors, "")
		return
	if method != "POST":
		_respond(c, 405, "Method Not Allowed", cors, "")
		return
	# Browsers can only send JSON cross-origin after a CORS preflight, which
	# we never approve for foreign origins.
	if not String(headers.get("content-type", "")).to_lower().strip_edges().begins_with("application/json"):
		_respond(c, 415, "Unsupported Media Type", cors, "Content-Type must be application/json")
		return
	var parsed = AiCopilotLLMTypes.parse_json(body.get_string_from_utf8())
	if parsed == null:
		_send_json(c, cors, _rpc_error(null, -32700, "Parse error"))
		return
	c.busy = true
	if parsed is Array:
		var replies := []
		for m in parsed:
			var r = await _handle_rpc(m, headers)
			if r != null:
				replies.append(r)
		if replies.is_empty():
			_respond(c, 202, "Accepted", cors, "")
		else:
			_send_json(c, cors, replies)
	else:
		var r = await _handle_rpc(parsed, headers)
		if r == null:
			_respond(c, 202, "Accepted", cors, "")
		else:
			_send_json(c, cors, r)
	c.busy = false
	c.last_ms = Time.get_ticks_msec()

func _send_json(c: Conn, extra: Dictionary, payload) -> void:
	_respond(c, 200, "OK", extra, JSON.stringify(payload), false, "application/json")

func _respond(c: Conn, code: int, reason: String, extra: Dictionary, body: String, close: bool = false, ctype: String = "text/plain; charset=utf-8") -> void:
	if c.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	var bytes := body.to_utf8_buffer()
	var head := "HTTP/1.1 %d %s\r\n" % [code, reason]
	var h := extra.duplicate()
	if bytes.size() > 0:
		h["Content-Type"] = ctype
	h["Content-Length"] = str(bytes.size())
	h["Connection"] = "close" if close else "keep-alive"
	h["Cache-Control"] = "no-store"
	for k in h:
		head += "%s: %s\r\n" % [k, h[k]]
	head += "\r\n"
	c.out.append_array(head.to_utf8_buffer())
	c.out.append_array(bytes)
	if close:
		c.close_after = true
	_flush(c)

# ------------------------------------------------------------------ JSON-RPC

static func _rpc_error(id, code: int, message: String) -> Dictionary:
	return {"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}}

static func _rpc_result(id, result) -> Dictionary:
	return {"jsonrpc": "2.0", "id": id, "result": result}

# Returns the reply for a request, or null for notifications and responses.
func _handle_rpc(m, headers: Dictionary):
	if not (m is Dictionary):
		return _rpc_error(null, -32600, "Invalid Request")
	var msg: Dictionary = m
	if not msg.has("method"):
		return null # a response to something we never sent
	var method := String(msg["method"])
	var has_id := msg.has("id") and msg["id"] != null
	var id = msg.get("id", null)
	# Godot's JSON parser reads every number as a float; echo integer ids back
	# as integers (1, not 1.0) or strict clients can't match the response.
	if id is float and is_equal_approx(id, roundf(id)) and absf(id) < 9.0e15:
		id = int(id)
	var params = msg.get("params", {})
	if not (params is Dictionary):
		params = {}
	if not has_id:
		if method == "notifications/initialized":
			client_seen.emit(last_client)
		return null
	match method:
		"initialize":
			var info = params.get("clientInfo", {})
			var cname := "MCP client"
			if info is Dictionary:
				cname = String(info.get("title", info.get("name", cname)))
			last_client = pretty_client_name(cname)
			_clients[last_client] = Time.get_unix_time_from_system()
			var want := String(params.get("protocolVersion", ""))
			var ver: String = want if want in PROTOCOL_VERSIONS else PROTOCOL_VERSIONS[0]
			AiCopilotLogger.info("MCP: %s connected (protocol %s)" % [last_client, ver])
			return _rpc_result(id, {
				"protocolVersion": ver,
				"capabilities": {"tools": {"listChanged": false}},
				"serverInfo": {"name": "godot-ai-copilot", "title": "Godot (AI Copilot)", "version": AiCopilotConst.PLUGIN_VERSION},
				"instructions": INSTRUCTIONS + "\nProject: %s (Godot %s)." % [String(ProjectSettings.get_setting("application/config/name", "")), AiCopilotGodotTools.godot_version_string()],
			})
		"ping":
			return _rpc_result(id, {})
		"tools/list":
			return _rpc_result(id, {"tools": list_tools()})
		"tools/call":
			return await _call_tool(id, params)
		"resources/list":
			return _rpc_result(id, {"resources": []})
		"resources/templates/list":
			return _rpc_result(id, {"resourceTemplates": []})
		"prompts/list":
			return _rpc_result(id, {"prompts": []})
		"logging/setLevel":
			return _rpc_result(id, {})
	return _rpc_error(id, -32601, "Method not found: %s" % method)

static func pretty_client_name(n: String) -> String:
	var l := n.to_lower()
	if l.contains("claude"):
		return "Claude Code" if l.contains("code") or l == "claude-ai" else n
	if l.contains("cursor"):
		return "Cursor"
	if l.contains("visual studio code") or l == "vscode" or l.begins_with("vscode"):
		return "VS Code"
	if l.contains("codex"):
		return "Codex"
	if l.contains("gemini"):
		return "Gemini CLI"
	if l.contains("windsurf"):
		return "Windsurf"
	if l.contains("zed"):
		return "Zed"
	return n

func list_tools() -> Array:
	var out := []
	if _registry == null:
		return out
	var names := _registry.list_names()
	for n in _extra:
		if not (n in names):
			names.append(n)
	names.sort()
	for n in names:
		var def := _def(n)
		if def == null:
			continue
		var schema: Dictionary = def.parameters.duplicate(true)
		if not schema.has("type"):
			schema["type"] = "object"
		var t := {"name": n, "description": def.description, "inputSchema": schema}
		var title := n.capitalize()
		t["title"] = title
		t["annotations"] = {"title": title, "readOnlyHint": not def.mutating and not (n in RUNS_GAME), "destructiveHint": n in ["delete_file", "remove_node", "write_file", "rename_file"], "openWorldHint": false}
		out.append(t)
	return out

func _call_tool(id, params: Dictionary):
	var name := String(params.get("name", ""))
	var args = params.get("arguments", {})
	if args == null:
		args = {}
	if not (args is Dictionary):
		return _rpc_error(id, -32602, "arguments must be an object")
	var def := _def(name)
	if def == null:
		return _rpc_error(id, -32602, "Unknown tool: %s" % name)
	# One tool call at a time: the editor tools aren't written for concurrency.
	while _running_call:
		await get_tree().process_frame
	_running_call = true
	_call_seq += 1
	var call := AiCopilotLLMTypes.ToolCall.new("mcp_%d" % _call_seq, name, JSON.stringify(args))
	var started := Time.get_ticks_msec()
	var result: AiCopilotLLMTypes.ToolResult = null
	var req = def.parameters.get("required", [])
	var missing := PackedStringArray()
	if req is Array:
		for r in req:
			if not args.has(r) or args[r] == null:
				missing.append(String(r))
	if not missing.is_empty():
		result = AiCopilotLLMTypes.ToolResult.new("Missing required argument(s): %s" % ", ".join(missing), true)
	else:
		if def.mutating:
			# Like a chat turn: save the user's open work first, so the
			# checkpoint holds it and Undo can't throw it away.
			AiCopilotEditorTools.save_open_editors()
			AiCopilotCheckpoints.ensure_external(last_client)
		AiCopilotLogger.log_tool_call(call)
		if _registry and _registry.has_tool(name):
			result = await _registry.execute(call)
		else:
			var out = await def.executor.call(call, args)
			result = out if out is AiCopilotLLMTypes.ToolResult else AiCopilotLLMTypes.ToolResult.new(AiCopilotLLMTypes.s(out), out == null)
		AiCopilotLogger.log_tool_result(result)
	_running_call = false
	calls_total += 1
	var ms := Time.get_ticks_msec() - started
	tool_called.emit(last_client, name, args, result, ms)
	var content := [{"type": "text", "text": result.content if result.content != "" else "(no output)"}]
	if result.data.has("_image_b64"):
		content.append({"type": "image", "data": String(result.data["_image_b64"]), "mimeType": "image/png"})
	return _rpc_result(id, {"content": content, "isError": result.is_error})
