@tool
class_name AiCopilotToolSummary
extends RefCounted

# Human-readable one-liners for tool calls ("Edited res://player.gd").

static func _short(p: String) -> String:
	return p.trim_prefix("res://")

static func describe(call: AiCopilotLLMTypes.ToolCall, done: bool = true) -> String:
	var a := call.arguments()
	var p := _short(String(a.get("path", "")))
	match call.name:
		"read_file":
			return ("Read " if done else "Reading ") + p
		"glob":
			return "Find files: %s" % a.get("pattern", "")
		"list_files":
			return "List %s" % (_short(String(a.get("path", "res://"))) if String(a.get("path", "")).trim_prefix("res://") != "" else "project folder")
		"grep":
			return "Search “%s”%s" % [String(a.get("pattern", "")).left(60), (" in " + String(a.get("include", ""))) if String(a.get("include", "")) != "" else ""]
		"write_file":
			return ("Write " if not done else "Wrote ") + p
		"edit_file":
			return ("Edit " if not done else "Edited ") + p
		"delete_file":
			return ("Delete " if not done else "Deleted ") + p
		"rename_file":
			return "Rename %s → %s" % [_short(String(a.get("src", ""))), _short(String(a.get("dst", "")))]
		"run_command":
			return "Run: %s" % String(a.get("command", "")).left(80)
		"run_project":
			return "Play the game"
		"run_scene":
			return "Play %s" % p
		"stop_project":
			return "Stop the game"
		"run_and_capture":
			var sc := _short(String(a.get("scene", "")))
			return "Test-run %s" % (sc if sc != "" else "the game")
		"get_project_info":
			return "Project info"
		"get_game_log":
			return "Read the last game run's log"
		"get_scene_tree":
			var s := _short(String(a.get("scene", "")))
			return "Inspect scene %s" % (s if s != "" else "(current)")
		"create_scene":
			return "Create scene %s" % p
		"add_node":
			return "Add %s “%s” to %s" % [_short(String(a.get("node_type", ""))), a.get("node_name", ""), _short(String(a.get("scene", "")))]
		"set_node_properties":
			var n := String(a.get("node", ""))
			return "Set properties of %s in %s" % [n if n != "" and n != "." else "root", _short(String(a.get("scene", "")))]
		"remove_node":
			return "Remove %s from %s" % [a.get("node", ""), _short(String(a.get("scene", "")))]
		"godot_docs":
			var f := String(a.get("filter", ""))
			return "Docs: %s%s" % [a.get("class_name", ""), (" (" + f + ")") if f != "" else ""]
		"get_editor_state":
			return "Check what's open in the editor"
		"open_in_editor":
			return "Open " + p
		"check_scripts":
			var cp := _short(String(a.get("path", "")))
			if cp == "":
				return "Check all scripts"
			return ("Check " if cp.get_extension() != "" else "Check scripts in ") + cp
		"take_screenshot":
			return "Screenshot (%s)" % a.get("target", "editor")
		"project_get_setting":
			return "Read setting %s" % a.get("setting", "")
		"project_set_setting":
			return "Set %s = %s" % [a.get("setting", ""), str(a.get("value", "")).left(40)]
		"project_add_input_action":
			return "Input action “%s”" % a.get("action", "")
		"todowrite":
			return "Update plan"
	var raw := call.arguments_raw.strip_edges()
	return "%s %s" % [call.name, raw.left(60) if raw != "{}" else ""]

static func icon_name(call: AiCopilotLLMTypes.ToolCall) -> String:
	match call.name:
		"read_file", "open_in_editor": return "Script"
		"glob", "list_files": return "Folder"
		"grep": return "Search"
		"write_file", "edit_file": return "Edit"
		"delete_file": return "Remove"
		"rename_file": return "Rename"
		"run_command": return "Terminal"
		"run_project", "run_scene", "run_and_capture": return "Play"
		"get_game_log": return "Debug"
		"stop_project": return "Stop"
		"get_scene_tree", "create_scene", "add_node", "set_node_properties", "remove_node": return "PackedScene"
		"godot_docs": return "Help"
		"check_scripts": return "Debug"
		"take_screenshot": return "Image"
		"project_get_setting", "project_set_setting", "project_add_input_action", "get_project_info": return "Tools"
		"todowrite": return "FileList"
	return "Tools"

# One short line describing a result ("3 matches", "2 errors").
static func result_hint(call: AiCopilotLLMTypes.ToolCall, result: AiCopilotLLMTypes.ToolResult) -> String:
	var c := result.content.strip_edges()
	if result.is_error:
		return c.trim_prefix("Refused: ").get_slice("\n", 0).left(140)
	match call.name:
		"grep":
			if c.begins_with("No matches"):
				return "no matches"
			var n := c.get_slice(" ", 0).to_int()
			return "%d match%s%s" % [n, "" if n == 1 else "es", "+" if c.contains("limit reached") else ""]
		"glob":
			if c.begins_with("No files"):
				return "no files"
			return "%d files" % c.split("\n", false).size()
		"read_file":
			var n := int(result.data.get("lines", 0))
			return "%d lines" % n if n > 0 else ""
		"write_file", "edit_file":
			if bool(result.data.get("warn", false)):
				return "has errors"
			var rows := AiCopilotDiff.lines(String(result.data.get("old", "")), String(result.data.get("new", "")), 0)
			var st := AiCopilotDiff.stats(rows)
			return "+%d −%d" % [st.x, st.y]
		"run_and_capture":
			return c.get_slice("\n", 0).get_slice("—", 1).strip_edges().left(80)
		"get_game_log":
			var line := c.get_slice("\n", 1)
			if line.begins_with("No runtime"):
				return "no errors"
			var m := RegEx.create_from_string("^(\\d+) error\\(s\\), (\\d+) warning").search(line)
			if m:
				var e := int(m.get_string(1))
				var w := int(m.get_string(2))
				return ("%d error%s" % [e, "" if e == 1 else "s"]) if e > 0 else ("%d warning%s" % [w, "" if w == 1 else "s"])
			return ""
		"check_scripts":
			if c.begins_with("OK") or c.begins_with("No scripts"):
				return "no errors"
			var m := RegEx.create_from_string("(\\d+) (error|problem)").search(c)
			return ("%s errors" % m.get_string(1)) if m else "errors"
		"run_command":
			var m := RegEx.create_from_string("\\[exit code (\\d+)\\]").search(c)
			return ("exit %s" % m.get_string(1)) if m else ""
	return ""
