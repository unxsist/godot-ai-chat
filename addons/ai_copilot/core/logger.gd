@tool
class_name AiCopilotLogger
extends RefCounted

# Daily log files in user://ai_copilot/ (per project). INFO/WARN/ERR are always
# written; DBG only with "Verbose logging" enabled. API keys are redacted.

const KEEP_DAYS := 7

static var _verbose: bool = false
static var _pruned := false

static func set_verbose(v: bool) -> void: _verbose = v
static func is_verbose() -> bool: return _verbose

static func info(msg: String) -> void: _write("INFO", msg)
static func warn(msg: String) -> void: _write("WARN", msg)
static func err(msg: String) -> void: _write("ERR ", msg)
static func debug(msg: String) -> void:
	if _verbose:
		_write("DBG ", msg)

static func log_dir() -> String:
	return AiCopilotConst.LOG_DIR

static func _write(level: String, msg: String) -> void:
	var ts := Time.get_datetime_string_from_system(false, true)
	var line := "%s | %s | %s" % [ts, level, _redact(msg)]
	DirAccess.make_dir_recursive_absolute(AiCopilotConst.LOG_DIR)
	var fname := AiCopilotConst.LOG_DIR.path_join("log_%s.log" % Time.get_date_string_from_system())
	var f: FileAccess
	if FileAccess.file_exists(fname):
		f = FileAccess.open(fname, FileAccess.READ_WRITE)
	else:
		f = FileAccess.open(fname, FileAccess.WRITE)
		_prune_old()
	if f == null:
		return
	f.seek_end()
	f.store_line(line)
	f.close()
	if _verbose and level != "DBG ":
		print("[ai_copilot] %s %s" % [level.strip_edges(), _redact(msg).left(300)])

static func _prune_old() -> void:
	if _pruned:
		return
	_pruned = true
	var d := DirAccess.open(AiCopilotConst.LOG_DIR)
	if d == null:
		return
	var logs: Array = []
	for n in d.get_files():
		if n.begins_with("log_") and n.ends_with(".log"):
			logs.append(n)
	logs.sort()
	while logs.size() > KEEP_DAYS:
		d.remove(logs.pop_front())

static func _redact(s: String) -> String:
	var out := s
	var re := RegEx.new()
	re.compile("(?i)(Bearer\\s+)([A-Za-z0-9_\\-\\.]{6,})")
	out = re.sub(out, "$1[REDACTED]", true)
	re.compile("(?i)(\"?(?:api_?key|x-api-key)\"?\\s*[:=]\\s*\"?)([^\"\\s,}]+)")
	out = re.sub(out, "$1[REDACTED]", true)
	re.compile("(sk-[A-Za-z0-9_\\-]{8})[A-Za-z0-9_\\-]+")
	out = re.sub(out, "$1…", true)
	return out

static func log_tool_call(call: AiCopilotLLMTypes.ToolCall) -> void:
	info("TOOL_CALL %s args=%s" % [call.name, _redact(call.arguments_raw.left(512))])

static func log_tool_result(result: AiCopilotLLMTypes.ToolResult) -> void:
	info("TOOL_RESULT err=%s content=%s" % [result.is_error, str(result.content).left(512)])
