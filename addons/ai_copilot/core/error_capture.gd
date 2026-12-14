@tool
class_name AiCopilotErrorCapture
extends Logger

# Collects engine errors while attached (OS.add_logger). Used to get exact
# GDScript parse/compile errors with line numbers by loading a script in-process
# — milliseconds per script, no subprocess, the editor never freezes.
#
# Logger callbacks can arrive from any thread, hence the mutex.

var _mutex := Mutex.new()
var _errors: Array = []

func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array) -> void:
	_mutex.lock()
	_errors.append({"function": function, "file": file, "line": line, "message": code if rationale == "" else "%s: %s" % [code, rationale], "type": error_type})
	_mutex.unlock()

func _log_message(_message: String, _error: bool) -> void:
	pass

func take() -> Array:
	_mutex.lock()
	var e := _errors.duplicate()
	_errors.clear()
	_mutex.unlock()
	return e

# Compile-check a resource (script/scene). Returns [] when OK, else a list of
# {file, line, message}. Only real parse/compile/load problems are returned.
static func check_resource(path: String) -> Array:
	var cap := AiCopilotErrorCapture.new()
	OS.add_logger(cap)
	var res = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	OS.remove_logger(cap)
	var raw := cap.take()
	var out: Array = []
	var seen := {}
	for e in raw:
		var msg := String(e["message"])
		var file := String(e["file"])
		# Skip the generic "Failed to load script … Parse error" summary line
		# that follows the real error, and C++ source locations.
		if msg.begins_with("Failed to load") or msg.begins_with("Failed loading resource") or file.ends_with(".cpp") or file.ends_with(".h"):
			continue
		msg = msg.trim_prefix("Parse Error: ").trim_prefix("Compile Error: ")
		var key := "%s:%d:%s" % [file, int(e["line"]), msg]
		if seen.has(key):
			continue
		seen[key] = true
		out.append({"file": file if file != "" else path, "line": int(e["line"]), "message": msg})
	if out.is_empty() and res == null:
		out.append({"file": path, "line": 0, "message": "failed to load"})
	# (Script.can_instantiate() is false for every non-@tool script inside the
	# editor, so it can't be used as a validity check here.)
	return out
