@tool
class_name AiCopilotShellTools
extends RefCounted

# Commands the agent must never run: it would start a second editor/game.
const GODOT_LAUNCH_PATTERNS := ["godot.app", "open -a godot"]

static func register_all(registry: AiCopilotToolRegistry) -> void:
	var shell := "PowerShell (Windows)" if OS.get_name() == "Windows" else "sh (%s)" % OS.get_name()
	registry.register_tool(
		"run_command",
		"Run a shell command in the project folder, e.g. git, a formatter/linter, or a build script. Shell: %s. Use project-relative paths only: changing directory, '..', '~' and absolute paths are refused. Never use it to start Godot or the game (use run_project / run_and_capture), and don't use it to read, search or edit files (use the file tools). Returns the output and exit code." % shell,
		{"type":"object","properties":{
			"command":{"type":"string","description":"The command line"},
			"timeout":{"type":"integer","description":"Seconds before the command is stopped (default 60, max 600)"}
		},"required":["command"]},
		Callable(AiCopilotShellTools, "_run"), true)

static func _run(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var cmd := String(args.get("command", "")).strip_edges()
	if cmd == "":
		return AiCopilotLLMTypes.ToolResult.new("command is required", true)
	var why := check_command(cmd)
	if why != "":
		return AiCopilotLLMTypes.ToolResult.new("Refused: " + why, true)
	var root := ProjectSettings.globalize_path("res://").trim_suffix("/")
	if not DirAccess.dir_exists_absolute(root):
		return AiCopilotLLMTypes.ToolResult.new("project folder not found", true)
	var timeout := clampi(int(args.get("timeout", 60)), 1, 600)
	var inv := AiCopilotProcess.shell_invocation(cmd, root)
	var res: Dictionary = await AiCopilotProcess.run(inv["path"], inv["args"], timeout, 60_000)
	if String(res["error"]) != "":
		return AiCopilotLLMTypes.ToolResult.new("could not run the command: %s" % res["error"], true)
	var text := String(res["output"]).strip_edges()
	var code := int(res["exit_code"])
	if bool(res["timed_out"]):
		return AiCopilotLLMTypes.ToolResult.new("%s\n[stopped after %ds timeout]" % [text, timeout], true, {"exit_code": -1})
	if bool(res["killed"]):
		return AiCopilotLLMTypes.ToolResult.new("%s\n[stopped by the user]" % text, true, {"exit_code": -1})
	if text == "":
		text = "(no output)"
	return AiCopilotLLMTypes.ToolResult.new("%s\n[exit code %d]" % [text, code], code != 0, {"exit_code": code})

# Returns "" when the command is allowed, else the reason it is refused.
static func check_command(cmd: String) -> String:
	var lower := cmd.to_lower()
	for p in AiCopilotConst.BANNED_SHELL_PATTERNS:
		if lower.contains(p):
			return "the command matches the destructive pattern '%s'." % p
	for p in GODOT_LAUNCH_PATTERNS:
		if lower.contains(p):
			return "never launch Godot or the game from run_command. Use run_project / run_and_capture."
	# `godot`, `./godot4`, `Godot_v4.x.exe` … used as the program being run.
	var godot_re := RegEx.create_from_string("(?:^|[;&|(]|&&|\\|\\|)\\s*(?:[\\w./\\\\-]*[/\\\\])?godot[\\w.-]*(?:\\.exe)?(?:\\s|$)")
	if godot_re.search(lower) != null:
		return "never launch Godot or the game from run_command. Use run_project / run_and_capture."
	# Leaving the project folder.
	var cd_re := RegEx.create_from_string("(?:^|[;&|({]|&&|\\|\\|)\\s*(?:cd|pushd|popd|chdir|set-location|sl|push-location)(?:\\s|$|;)")
	if cd_re.search(lower) != null:
		return "the command always runs in the project folder; don't change directory."
	var parent_re := RegEx.create_from_string("(?:^|[\\s/\\\\'\"=:(])\\.\\.(?:[/\\\\'\"\\s)]|$)")
	if parent_re.search(cmd) != null:
		return "'..' (leaving the project folder) isn't allowed. Use project-relative paths."
	var home_re := RegEx.create_from_string("(?:^|[\\s'\"=:(])~|\\$home\\b|\\$\\{home\\}|\\$env:userprofile|%userprofile%|\\$env:home")
	if home_re.search(lower) != null:
		return "the home folder is outside the project. Use project-relative paths."
	var abs_re := RegEx.create_from_string("(?:^|[\\s'\"=(<>|;&])(?:/(?!/)|[a-zA-Z]:[\\\\/]|\\\\\\\\)")
	if abs_re.search(cmd.replace("/dev/null", "").replace("/dev/stderr", "").replace("/dev/stdout", "")) != null:
		return "absolute paths aren't allowed (the command already runs in the project folder). Use project-relative paths."
	return ""
