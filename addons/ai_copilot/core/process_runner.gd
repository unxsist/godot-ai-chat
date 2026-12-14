@tool
class_name AiCopilotProcess
extends RefCounted

# Run an external process without freezing the editor: output is read through
# non-blocking pipes while we yield frames, and the process is killed if it
# exceeds its time limit or the user presses Stop.
#
# Returns {output: String, exit_code: int, timed_out: bool, killed: bool, error: String}.

# Bumped by cancel_all() (the agent's Stop button); running processes notice
# the change and are killed.
static var _generation := 0

static func cancel_all() -> void:
	_generation += 1

static func run(path: String, args: PackedStringArray, timeout_s: float, max_output_chars: int = 200_000, cancel_check: Callable = Callable()) -> Dictionary:
	var res := {"output": "", "exit_code": -1, "timed_out": false, "killed": false, "error": ""}
	var gen := _generation
	var info := OS.execute_with_pipe(path, args, false)
	if info.is_empty():
		res["error"] = "could not start '%s'" % path
		return res
	var pid := int(info["pid"])
	var io: FileAccess = info["stdio"]
	var er: FileAccess = info["stderr"]
	var out := PackedByteArray()
	var start := Time.get_ticks_msec()
	var tree := Engine.get_main_loop() as SceneTree
	while true:
		var got := false
		for f in [io, er]:
			if f == null:
				continue
			var b: PackedByteArray = f.get_buffer(65536)
			if b.size() > 0:
				got = true
				if out.size() < max_output_chars * 2:
					out.append_array(b)
		var running := OS.is_process_running(pid)
		if not running and not got:
			break
		if Time.get_ticks_msec() - start > int(timeout_s * 1000.0):
			res["timed_out"] = true
			OS.kill(pid)
			break
		if gen != _generation or (cancel_check.is_valid() and bool(cancel_check.call())):
			res["killed"] = true
			OS.kill(pid)
			break
		if not got:
			await tree.process_frame
	# Drain anything left in the pipes.
	for f in [io, er]:
		if f != null:
			var rest: PackedByteArray = f.get_buffer(1 << 20)
			if rest.size() > 0 and out.size() < max_output_chars * 2:
				out.append_array(rest)
			f.close()
	if not res["timed_out"] and not res["killed"]:
		res["exit_code"] = OS.get_process_exit_code(pid)
	var text := out.get_string_from_utf8()
	if text.length() > max_output_chars:
		text = "…(output truncated)…\n" + text.right(max_output_chars)
	res["output"] = text
	return res

# Command line to run `command` through the platform shell, starting in `cwd`.
static func shell_invocation(command: String, cwd: String) -> Dictionary:
	if OS.get_name() == "Windows":
		var script := "$ErrorActionPreference='Continue'; Set-Location -LiteralPath '%s'; %s" % [cwd.replace("'", "''"), command]
		return {"path": "powershell.exe", "args": PackedStringArray(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script])}
	return {"path": "/bin/sh", "args": PackedStringArray(["-c", "cd '%s' && ( %s ) 2>&1" % [cwd.replace("'", "'\\''"), command]])}
