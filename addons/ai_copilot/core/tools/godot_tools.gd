@tool
class_name AiCopilotGodotTools
extends RefCounted

static func register_all(registry: AiCopilotToolRegistry) -> void:
	registry.register_tool(
		"run_project",
		"Play the project's main scene inside this editor (like pressing F5), so the user can try it. To check for runtime errors yourself, use run_and_capture instead.",
		{"type":"object","properties":{},"required":[]},
		Callable(AiCopilotGodotTools, "_run_project"), false)
	registry.register_tool(
		"run_scene",
		"Play a specific scene inside this editor (like F6) so the user can try it. Provide a res:// .tscn path.",
		{"type":"object","properties":{"path":{"type":"string","description":"res:// path to a .tscn scene"}},"required":["path"]},
		Callable(AiCopilotGodotTools, "_run_scene"), false)
	registry.register_tool(
		"stop_project",
		"Stop the game/scene that is currently playing in the editor.",
		{"type":"object","properties":{},"required":[]},
		Callable(AiCopilotGodotTools, "_stop_project"), false)
	registry.register_tool(
		"run_and_capture",
		"Run the game (or one scene) in a separate process for a few seconds and report its RUNTIME errors and warnings (null references, invalid calls, out-of-bounds, failed asserts, push_error/push_warning) with file:line and backtrace, plus the last lines it printed. Catches bugs check_scripts (compile-only) can't. Use after writing gameplay code, fix what it reports, and run again.",
		{"type":"object","properties":{
			"scene":{"type":"string","description":"Optional res:// .tscn to run. Omit to run the main scene."},
			"seconds":{"type":"number","description":"How long to let it run before stopping it (1-30, default 5)."},
			"headless":{"type":"boolean","description":"Run without a window (default false). Use true for logic-only checks."}
		},"required":[]},
		Callable(AiCopilotGodotTools, "_run_and_capture"), false)
	registry.register_tool(
		"get_game_log",
		"Errors, warnings and printed output from the most recent time the game ran: when the user played it from the editor (F5/F6) or a run_and_capture run. Use it first when the user says the game crashed, showed errors or misbehaved when they ran it.",
		{"type":"object","properties":{
			"lines":{"type":"integer","description":"How many of the last printed lines to include (default 40, max 200)."}
		},"required":[]},
		Callable(AiCopilotGodotTools, "_get_game_log"), false)
	registry.register_tool(
		"get_project_info",
		"Summary of the project: name, main scene, Godot version, renderer, window size, autoloads, input actions and global script classes.",
		{"type":"object","properties":{},"required":[]},
		Callable(AiCopilotGodotTools, "_get_project_info"), false)
	registry.register_tool(
		"get_scene_tree",
		"Show a scene's node tree: names, types, attached scripts, instanced sub-scenes, notable property values and signal connections. Much easier than reading .tscn text. Use it before modifying a scene.",
		{"type":"object","properties":{
			"scene":{"type":"string","description":"res:// path of the .tscn. Omit to use the scene currently open in the editor."}
		},"required":[]},
		Callable(AiCopilotGodotTools, "_get_scene_tree"), false)
	registry.register_tool(
		"create_scene",
		"Create a new scene file with a typed root node and save it as .tscn (safer than hand-writing scene text). Example: create_scene(path='res://player.tscn', root_type='CharacterBody2D', root_name='Player', script='res://player.gd').",
		{"type":"object","properties":{
			"path":{"type":"string","description":"res:// path for the new .tscn"},
			"root_type":{"type":"string","description":"Root node class, e.g. Node2D, Node3D, Control, CharacterBody2D"},
			"root_name":{"type":"string","description":"Name for the root node (default: derived from the file name)"},
			"script":{"type":"string","description":"Optional res:// script to attach to the root"}
		},"required":["path","root_type"]},
		Callable(AiCopilotGodotTools, "_create_scene"), true)
	registry.register_tool(
		"add_node",
		"Add a child node to a scene and save it. node_type is a class (Sprite2D, CollisionShape2D, Label…) or a res:// .tscn path to instance a sub-scene. If the scene is open in the editor the change is made live and can be undone with Ctrl+Z.",
		{"type":"object","properties":{
			"scene":{"type":"string","description":"res:// path of the .tscn to modify"},
			"node_type":{"type":"string","description":"Node class, or res:// path of a scene to instance"},
			"node_name":{"type":"string","description":"Name for the new node"},
			"parent":{"type":"string","description":"Parent node path inside the scene; '' or '.' = root, e.g. 'Player' or 'UI/HBox'"},
			"script":{"type":"string","description":"Optional res:// script to attach"},
			"properties":{"type":"string","description":"Optional JSON object of property values, e.g. {\"position\": [100, 50], \"text\": \"Score: 0\", \"modulate\": \"#ff8800\", \"shape\": \"RectangleShape2D\"}"}
		},"required":["scene","node_type","node_name"]},
		Callable(AiCopilotGodotTools, "_add_node"), true)
	registry.register_tool(
		"set_node_properties",
		"Change properties of an existing node in a scene and save it. Values: numbers, strings, booleans, [x, y] for Vector2, [x, y, z] for Vector3, \"#rrggbb\" or [r, g, b, a] for Color, res:// paths for resources, a class name like \"CircleShape2D\" to create a new resource, or Godot literals like \"Vector2(1, 2)\".",
		{"type":"object","properties":{
			"scene":{"type":"string","description":"res:// path of the .tscn"},
			"node":{"type":"string","description":"Node path inside the scene; '' or '.' = root"},
			"properties":{"type":"string","description":"JSON object mapping property name to value, e.g. {\"position\": [0, 0], \"visible\": false}"}
		},"required":["scene","node","properties"]},
		Callable(AiCopilotGodotTools, "_set_node_properties"), true)
	registry.register_tool(
		"remove_node",
		"Remove a node (and its children) from a scene and save it.",
		{"type":"object","properties":{
			"scene":{"type":"string","description":"res:// path of the .tscn"},
			"node":{"type":"string","description":"Node path inside the scene (not the root)"}
		},"required":["scene","node"]},
		Callable(AiCopilotGodotTools, "_remove_node"), true)
	registry.register_tool(
		"godot_docs",
		"Look up the Godot engine API for this exact Godot version: a class's inheritance, properties, methods (with argument types), signals and constants. Also works for the project's own class_name scripts. Use it whenever you're unsure of a Godot 4 API instead of guessing (many Godot 3 names changed).",
		{"type":"object","properties":{
			"class_name":{"type":"string","description":"e.g. CharacterBody2D, Tween, Input, AnimationPlayer"},
			"filter":{"type":"string","description":"Optional substring to filter member names (searches inherited members too), e.g. 'velocity' or 'tween_'"}
		},"required":["class_name"]},
		Callable(AiCopilotGodotTools, "_godot_docs"), false)

static func _err(msg: String) -> AiCopilotLLMTypes.ToolResult:
	return AiCopilotLLMTypes.ToolResult.new(msg, true)

static func _ok(msg: String, data: Dictionary = {}) -> AiCopilotLLMTypes.ToolResult:
	return AiCopilotLLMTypes.ToolResult.new(msg, false, data)

# ---------- run / stop ----------

static func _run_project(_c, _a) -> AiCopilotLLMTypes.ToolResult:
	if not Engine.is_editor_hint(): return _err("not in editor")
	var main := String(ProjectSettings.get_setting("application/run/main_scene", ""))
	if main == "":
		return _err("No main scene set. Set application/run/main_scene with project_set_setting, or use run_scene.")
	EditorInterface.play_main_scene()
	return _ok("Playing main scene %s in the editor. (To read runtime errors yourself use run_and_capture.)" % main)

static func _run_scene(_c, args) -> AiCopilotLLMTypes.ToolResult:
	if not Engine.is_editor_hint(): return _err("not in editor")
	var cpath := AiCopilotToolPath.canonicalize_in_res(String(args.get("path", "")))
	if cpath == "": return _err("path outside project")
	if not FileAccess.file_exists(cpath):
		return _err("scene does not exist: %s" % cpath)
	EditorInterface.play_custom_scene(cpath)
	return _ok("Playing scene %s in the editor." % cpath)

static func _stop_project(_c, _a) -> AiCopilotLLMTypes.ToolResult:
	if not Engine.is_editor_hint(): return _err("not in editor")
	EditorInterface.stop_playing_scene()
	return _ok("Stopped.")

# ---------- run & capture runtime errors ----------

# Runs the game in a separate, time-limited process (current editor binary +
# --quit-after) without blocking the editor, and parses runtime errors/warnings
# (with file:line + GDScript backtrace) out of its output.
static func _run_and_capture(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var exe := OS.get_executable_path()
	if exe == "":
		return _err("cannot locate the Godot executable")
	var project_dir := ProjectSettings.globalize_path("res://")
	var seconds := clampf(float(args.get("seconds", 5)), 1.0, 30.0)
	var run_args := PackedStringArray(["--path", project_dir])
	if bool(args.get("headless", false)):
		run_args.append("--headless")
	var scene := String(args.get("scene", "")).strip_edges()
	var target := "main scene"
	if scene != "":
		var cpath := AiCopilotToolPath.canonicalize_in_res(scene)
		if cpath == "":
			return _err("scene path outside project")
		if not FileAccess.file_exists(cpath):
			return _err("scene does not exist: %s" % cpath)
		run_args.append(cpath)
		target = cpath
	else:
		var main := String(ProjectSettings.get_setting("application/run/main_scene", ""))
		if main == "":
			return _err("No main scene set. Pass 'scene' or set application/run/main_scene.")
		target = main
	# Unsaved editor changes would not be visible to the child process.
	if Engine.is_editor_hint():
		EditorInterface.save_all_scenes()
	var res: Dictionary = await AiCopilotProcess.run(exe, run_args, seconds + 2.0)
	if String(res["error"]) != "":
		return _err("could not start the game: %s" % res["error"])
	var text := String(res["output"])
	var parsed := parse_runtime_errors(text)
	var errs: int = parsed["errors"]
	var warns: int = parsed["warnings"]
	var printed := _tail_of_prints(text, 25)
	var head := "Ran %s for %.0fs" % [target, seconds]
	if bool(res["killed"]):
		head += " (stopped early by the user)"
	var body := ""
	if errs == 0 and warns == 0:
		body = "%s — no runtime errors or warnings." % head
	else:
		body = "%s — %d error(s), %d warning(s):\n\n%s" % [head, errs, warns, parsed["text"]]
	if printed != "":
		body += "\n\nLast output printed by the game:\n" + printed
	return AiCopilotLLMTypes.ToolResult.new(body, errs > 0)

# Extract runtime error/warning blocks from Godot process output. Each block is
# an ERROR:/WARNING:/SCRIPT ERROR: line followed by indented "at:" and backtrace
# lines.
static func parse_runtime_errors(text: String) -> Dictionary:
	var lines := text.split("\n", false)
	var out: PackedStringArray = []
	var errors := 0
	var warnings := 0
	# Errors that come from the project (a GDScript error, push_error, or an
	# engine error with a res:// location), as opposed to driver/startup noise.
	var project_errors := 0
	var seen := {}
	var i := 0
	while i < lines.size():
		var line := lines[i]
		var stripped := line.strip_edges()
		var kind := ""
		var from_script := false
		for pre in ["SCRIPT ERROR:", "USER SCRIPT ERROR:", "ERROR:", "USER ERROR:"]:
			if stripped.begins_with(pre):
				kind = "ERROR"
				from_script = pre != "ERROR:"
				stripped = stripped.substr(pre.length()).strip_edges()
				break
		if kind == "":
			for pre in ["WARNING:", "USER WARNING:", "SCRIPT WARNING:"]:
				if stripped.begins_with(pre):
					kind = "WARNING"
					stripped = stripped.substr(pre.length()).strip_edges()
					break
		if kind == "":
			i += 1
			continue
		var ctx: PackedStringArray = []
		var at_loc := ""
		var res_loc := ""
		var j := i + 1
		while j < lines.size():
			var raw := lines[j]
			if raw.strip_edges() == "":
				break
			if not (raw.begins_with(" ") or raw.begins_with("\t")):
				break
			var c := raw.strip_edges()
			if c.begins_with("at:") and at_loc == "":
				at_loc = c.substr(3).strip_edges()
			if res_loc == "" and c.find("res://") != -1:
				res_loc = c.substr(c.find("res://")).rstrip(")")
			if ctx.size() < 8:
				ctx.append("    " + c)
			j += 1
		var loc := res_loc if res_loc != "" else at_loc
		var key := kind + stripped + loc
		if not seen.has(key):
			seen[key] = true
			if kind == "ERROR":
				errors += 1
				if from_script or res_loc != "":
					project_errors += 1
			else:
				warnings += 1
			out.append("[%s] %s%s" % [kind, stripped, ("  [%s]" % loc) if loc != "" else ""])
			out.append_array(ctx)
		i = j
	return {"errors": errors, "warnings": warnings, "project_errors": project_errors, "text": "\n".join(out)}

static func _tail_of_prints(text: String, n: int) -> String:
	var keep: PackedStringArray = []
	var skipping := false
	for raw in text.split("\n", false):
		var s := raw.strip_edges()
		if s.begins_with("Godot Engine v") or s.begins_with("Vulkan") or s.begins_with("OpenGL") or s.begins_with("D3D12") or s.begins_with("Metal") or s.begins_with("WARNING:") or s.begins_with("ERROR:") or s.begins_with("SCRIPT ERROR:") or s.begins_with("USER"):
			skipping = true
			continue
		if skipping and (raw.begins_with(" ") or raw.begins_with("\t")):
			continue
		skipping = false
		if s != "":
			keep.append(s)
	if keep.size() > n:
		keep = keep.slice(keep.size() - n)
	return "\n".join(keep)

# ---------- last game run ----------

static func game_log_path() -> String:
	return String(ProjectSettings.get_setting("debug/file_logging/log_path", "user://logs/godot.log"))

# The log Godot writes for every game run (user://logs/godot.log by default).
# Returns {found, text, errors, warnings, mtime}.
static func last_run_report(max_lines: int = 40) -> Dictionary:
	var p := game_log_path()
	if not FileAccess.file_exists(p):
		var why := "No game log found at %s; the game hasn't been run yet." % p
		if not bool(ProjectSettings.get_setting("debug/file_logging/enable_file_logging.pc", true)):
			why = "The game doesn't write a log file (Project Settings → Debug → File Logging is off). Use run_and_capture to run it and collect errors."
		return {"found": false, "text": why, "errors": 0, "warnings": 0, "project_errors": 0, "mtime": 0}
	var raw := FileAccess.get_file_as_string(p)
	var mtime := int(FileAccess.get_modified_time(p))
	var parsed := parse_runtime_errors(raw)
	var errs: int = parsed["errors"]
	var warns: int = parsed["warnings"]
	var printed := _tail_of_prints(raw, clampi(max_lines, 1, 200))
	var head := "Last game run: %s" % _ago(int(Time.get_unix_time_from_system()) - mtime)
	if Engine.is_editor_hint() and EditorInterface.is_playing_scene():
		head += " (still running, so the log may be incomplete)"
	var body := head + "\n"
	if errs == 0 and warns == 0:
		body += "No runtime errors or warnings were logged."
	else:
		body += "%d error(s), %d warning(s):\n\n%s" % [errs, warns, parsed["text"]]
	if printed != "":
		body += "\n\nLast output printed by the game:\n" + printed
	return {"found": true, "text": body, "errors": errs, "warnings": warns, "project_errors": int(parsed["project_errors"]), "mtime": mtime}

static func _ago(secs: int) -> String:
	if secs < 60:
		return "just now"
	if secs < 3600:
		return "%d min ago" % (secs / 60)
	if secs < 86400:
		return "%d h ago" % (secs / 3600)
	return "%d days ago" % (secs / 86400)

static func _get_game_log(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var r := last_run_report(int(args.get("lines", 40)))
	return AiCopilotLLMTypes.ToolResult.new(String(r["text"]), not bool(r["found"]))

# ---------- project info ----------

static func _get_project_info(_c, _a) -> AiCopilotLLMTypes.ToolResult:
	var lines := PackedStringArray()
	lines.append("Name: %s" % ProjectSettings.get_setting("application/config/name", "Unnamed"))
	lines.append("Godot: %s" % godot_version_string())
	lines.append("Main scene: %s" % ProjectSettings.get_setting("application/run/main_scene", "(none)"))
	lines.append("Renderer: %s" % ProjectSettings.get_setting("rendering/renderer/rendering_method", "?"))
	lines.append("Window: %sx%s (stretch: %s)" % [ProjectSettings.get_setting("display/window/size/viewport_width", "?"), ProjectSettings.get_setting("display/window/size/viewport_height", "?"), ProjectSettings.get_setting("display/window/stretch/mode", "disabled")])
	var autoloads := PackedStringArray()
	var actions := PackedStringArray()
	for p in ProjectSettings.get_property_list():
		var n := String(p.get("name", ""))
		if n.begins_with("autoload/"):
			autoloads.append("%s=%s" % [n.substr(9), String(ProjectSettings.get_setting(n)).trim_prefix("*")])
		elif n.begins_with("input/") and not n.begins_with("input/ui_"):
			actions.append(n.substr(6))
	lines.append("Autoloads: %s" % (", ".join(autoloads) if autoloads.size() > 0 else "(none)"))
	lines.append("Custom input actions: %s" % (", ".join(actions) if actions.size() > 0 else "(none; built-in ui_* actions exist)"))
	var classes := PackedStringArray()
	for c in ProjectSettings.get_global_class_list():
		var path := String(c.get("path", ""))
		if not path.begins_with(AiCopilotConst.SELF_BLOCK_PATH_PREFIX):
			classes.append("%s (%s, %s)" % [c.get("class", ""), c.get("base", ""), path])
	if classes.size() > 0:
		lines.append("Global classes: %s" % ", ".join(classes.slice(0, 60)))
	return _ok("\n".join(lines))

static func godot_version_string() -> String:
	var v := Engine.get_version_info()
	return "%s.%s%s (%s)" % [v.get("major", 4), v.get("minor", 0), (".%s" % v["patch"]) if int(v.get("patch", 0)) > 0 else "", v.get("status", "")]

# ---------- scene inspection ----------

const _SHOW_PROPS := ["text", "position", "size", "rotation_degrees", "scale", "visible", "texture", "modulate", "color", "z_index", "shape", "stream", "autoplay", "current", "zoom", "speed_scale", "anchors_preset", "layout_mode", "custom_minimum_size", "collision_layer", "collision_mask", "mesh", "material_override", "flip_h", "frame", "sprite_frames", "animation", "wait_time", "one_shot", "process_mode"]

static func _get_scene_tree(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var path := String(args.get("scene", "")).strip_edges()
	var root: Node = null
	var live := false
	var owned := false
	if path == "":
		if not Engine.is_editor_hint(): return _err("pass a scene path")
		root = EditorInterface.get_edited_scene_root()
		if root == null: return _err("no scene is open in the editor; pass a scene path")
		path = root.scene_file_path
		live = true
	else:
		path = AiCopilotToolPath.canonicalize_in_res(path)
		if path == "": return _err("path outside project")
		if not FileAccess.file_exists(path): return _err("scene does not exist: %s" % path)
		var lr := _live_root(path, false)
		if lr != null:
			root = lr
			live = true
		else:
			var packed = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
			if not (packed is PackedScene): return _err("failed to load scene: %s" % path)
			root = packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
			if root == null: return _err("failed to instantiate scene: %s" % path)
			owned = true
	var lines := PackedStringArray()
	lines.append("%s%s" % [path, "  (open in editor)" if live else ""])
	_dump_node(root, root, "", true, lines)
	var conns := PackedStringArray()
	_collect_connections(root, root, conns)
	if conns.size() > 0:
		lines.append("")
		lines.append("Signal connections (saved in the scene):")
		lines.append_array(conns)
	if owned:
		root.free()
	if lines.size() > 400:
		lines = lines.slice(0, 400)
		lines.append("… (truncated)")
	return _ok("\n".join(lines))

static func _dump_node(n: Node, root: Node, prefix: String, is_last: bool, out: PackedStringArray) -> void:
	var branch := "" if n == root else ("└─ " if is_last else "├─ ")
	var desc := "%s (%s)" % [n.name, n.get_class()]
	var scr = n.get_script()
	if scr is Script and String(scr.resource_path) != "":
		desc += " [script: %s]" % scr.resource_path
	if n != root and n.scene_file_path != "":
		desc += " [instance: %s]" % n.scene_file_path
	var props := PackedStringArray()
	for p in _SHOW_PROPS:
		if not (p in n):
			continue
		var v = n.get(p)
		var def = ClassDB.class_get_property_default_value(n.get_class(), p)
		if v == null or (def != null and typeof(v) == typeof(def) and v == def):
			continue
		if v is Resource:
			v = v.resource_path if String(v.resource_path) != "" and not String(v.resource_path).contains("::") else "<%s>" % v.get_class()
		props.append("%s=%s" % [p, str(v)])
	if props.size() > 0:
		desc += "  " + ", ".join(props)
	out.append(prefix + branch + desc)
	# Don't expand the internals of instanced sub-scenes.
	if n != root and n.scene_file_path != "":
		return
	var kids: Array = []
	for ch in n.get_children():
		if ch.owner == root or n == root and ch.owner == null:
			kids.append(ch)
	var child_prefix := prefix if n == root else prefix + ("   " if is_last else "│  ")
	for i in kids.size():
		_dump_node(kids[i], root, child_prefix, i == kids.size() - 1, out)

static func _collect_connections(n: Node, root: Node, out: PackedStringArray) -> void:
	for sig in n.get_signal_list():
		for c in n.get_signal_connection_list(sig["name"]):
			if int(c.get("flags", 0)) & Object.CONNECT_PERSIST == 0:
				continue
			var cb: Callable = c["callable"]
			var target = cb.get_object()
			if target is Node:
				out.append("  %s.%s → %s.%s()" % [root.get_path_to(n), sig["name"], root.get_path_to(target), cb.get_method()])
	for ch in n.get_children():
		if ch.owner == root:
			_collect_connections(ch, root, out)

# ---------- scene editing ----------

static func _undo_redo() -> EditorUndoRedoManager:
	var ur = Engine.get_meta("AiCopilotUndoRedo", null)
	return ur if ur is EditorUndoRedoManager else null

# The live root of `path` if it is open in the editor (switching to its tab).
static func _live_root(path: String, switch_tab: bool = true) -> Node:
	if not Engine.is_editor_hint():
		return null
	var cur := EditorInterface.get_edited_scene_root()
	if cur and cur.scene_file_path == path:
		return cur
	if not switch_tab or not (path in EditorInterface.get_open_scenes()):
		return null
	EditorInterface.open_scene_from_path(path)
	cur = EditorInterface.get_edited_scene_root()
	if cur and cur.scene_file_path == path:
		return cur
	return null

static func _find_node(root: Node, node_path: String) -> Node:
	var p := node_path.strip_edges().trim_prefix("/")
	if p == "" or p == "." or p == String(root.name):
		return root
	if p.begins_with(String(root.name) + "/"):
		p = p.substr(String(root.name).length() + 1)
	return root.get_node_or_null(NodePath(p))

static func _scene_path_arg(args: Dictionary, key: String = "scene") -> String:
	var cpath := AiCopilotToolPath.canonicalize_in_res(String(args.get(key, "")))
	if cpath == "" or AiCopilotToolPath.is_self_blocked(cpath):
		return ""
	return cpath

# Run `edit.call(root, live) -> ToolResult` against the scene: live (undoable)
# when it's open in the editor, otherwise on a loaded copy that is then saved.
static func _edit_scene(path: String, edit: Callable) -> AiCopilotLLMTypes.ToolResult:
	if not FileAccess.file_exists(path):
		return _err("scene does not exist: %s. Use create_scene first." % path)
	var live := _live_root(path)
	# The edit is saved together with whatever else is unsaved in that scene;
	# save the user's work first so the checkpoint (and Undo) keeps it.
	if live != null and EditorInterface.has_method("get_unsaved_scenes") and path in EditorInterface.get_unsaved_scenes():
		EditorInterface.save_scene()
	AiCopilotCheckpoints.before_change(path)
	if live != null and _undo_redo() != null:
		var r: AiCopilotLLMTypes.ToolResult = edit.call(live, true)
		if not r.is_error:
			EditorInterface.save_scene()
		return r
	var packed = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	if not (packed is PackedScene):
		return _err("failed to load scene: %s" % path)
	var root: Node = packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	if root == null:
		return _err("failed to instantiate scene: %s" % path)
	var res: AiCopilotLLMTypes.ToolResult = edit.call(root, false)
	if not res.is_error:
		var repacked := PackedScene.new()
		var perr := repacked.pack(root)
		if perr != OK:
			root.free()
			return _err("failed to pack scene (err %d)" % perr)
		var err := ResourceSaver.save(repacked, path)
		if err != OK:
			root.free()
			return _err("failed to save scene (err %d)" % err)
		_scan()
		if Engine.is_editor_hint() and path in EditorInterface.get_open_scenes():
			EditorInterface.reload_scene_from_path(path)
	root.free()
	return res

static func _create_scene(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var cpath := _scene_path_arg(args, "path")
	var root_type := String(args.get("root_type", "")).strip_edges()
	if cpath == "": return _err("invalid path (must be inside res:// and outside the plugin folder)")
	if not cpath.ends_with(".tscn"): return _err("path must end with .tscn")
	if FileAccess.file_exists(cpath): return _err("%s already exists. Use add_node/set_node_properties to modify it." % cpath)
	if not ClassDB.class_exists(root_type) or not ClassDB.can_instantiate(root_type) or not ClassDB.is_parent_class(root_type, "Node"):
		return _err("unknown or non-instantiable node type: %s" % root_type)
	var root: Node = ClassDB.instantiate(root_type)
	var rn := String(args.get("root_name", "")).strip_edges()
	if rn == "":
		rn = cpath.get_file().get_basename().to_pascal_case()
	root.name = rn
	var note := ""
	var sp := String(args.get("script", "")).strip_edges()
	if sp != "":
		var scr := _load_script(sp)
		if scr == null:
			note = " (script %s not found; not attached)" % sp
		else:
			root.set_script(scr)
	var packed := PackedScene.new()
	if packed.pack(root) != OK:
		root.free()
		return _err("failed to pack scene")
	AiCopilotCheckpoints.before_change(cpath)
	AiCopilotToolPath._ensure_parent_dir(cpath)
	var err := ResourceSaver.save(packed, cpath)
	root.free()
	if err != OK:
		return _err("failed to save scene (err %d)" % err)
	_scan()
	if Engine.is_editor_hint():
		EditorInterface.open_scene_from_path(cpath)
	return _ok("created %s with %s root '%s'%s" % [cpath, root_type, rn, note])

static func _add_node(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var scene_path := _scene_path_arg(args)
	if scene_path == "": return _err("invalid scene path")
	var node_type := String(args.get("node_type", "")).strip_edges()
	var node_name := String(args.get("node_name", "")).strip_edges()
	var parent_path := String(args.get("parent", ""))
	var script_path := String(args.get("script", "")).strip_edges()
	var props = _props_arg(args.get("properties", {}))
	if props == null: return _err("properties must be a JSON object")
	var instance_path := ""
	if node_type.begins_with("res://") or node_type.ends_with(".tscn"):
		instance_path = AiCopilotToolPath.canonicalize_in_res(node_type)
		if instance_path == "" or not FileAccess.file_exists(instance_path):
			return _err("scene to instance does not exist: %s" % node_type)
		if instance_path == scene_path:
			return _err("a scene can't contain itself")
	elif not ClassDB.class_exists(node_type) or not ClassDB.can_instantiate(node_type) or not ClassDB.is_parent_class(node_type, "Node"):
		return _err("unknown node type: %s (use a Node class name, or a res:// .tscn path to instance)" % node_type)
	return _edit_scene(scene_path, func(root: Node, live: bool) -> AiCopilotLLMTypes.ToolResult:
		var parent := _find_node(root, parent_path)
		if parent == null:
			return _err("parent node not found in scene: '%s'. Use get_scene_tree to see node paths." % parent_path)
		var child: Node
		if instance_path != "":
			var ps = ResourceLoader.load(instance_path, "PackedScene")
			if not (ps is PackedScene): return _err("failed to load %s" % instance_path)
			child = ps.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
		else:
			child = ClassDB.instantiate(node_type)
		child.name = node_name if node_name != "" else (node_type.get_file().get_basename() if instance_path != "" else node_type)
		if script_path != "":
			var scr := _load_script(script_path)
			if scr == null:
				child.free()
				return _err("script not found: %s" % script_path)
			child.set_script(scr)
		var applied := PackedStringArray()
		var problems := PackedStringArray()
		for k in props:
			var r := _apply_prop(child, String(k), props[k])
			if r == "":
				applied.append(String(k))
			else:
				problems.append(r)
		if live:
			var ur := _undo_redo()
			ur.create_action("AI Copilot: add %s" % child.name, UndoRedo.MERGE_DISABLE, root)
			ur.add_do_method(parent, "add_child", child, true)
			ur.add_do_method(child, "set_owner", root)
			ur.add_do_reference(child)
			ur.add_undo_method(parent, "remove_child", child)
			ur.commit_action()
			if instance_path == "":
				for d in child.get_children():
					_set_owner_recursive(d, root)
		else:
			parent.add_child(child, true)
			child.owner = root
			if instance_path == "":
				for d in child.get_children():
					_set_owner_recursive(d, root)
		var msg := "added %s '%s' under '%s' in %s" % [node_type, child.name, root.get_path_to(parent), scene_path]
		if applied.size() > 0: msg += "; set " + ", ".join(applied)
		if problems.size() > 0: msg += "\nproblems: " + "; ".join(problems)
		if live: msg += " (live edit, undoable)"
		return AiCopilotLLMTypes.ToolResult.new(msg, false))

static func _set_node_properties(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var scene_path := _scene_path_arg(args)
	if scene_path == "": return _err("invalid scene path")
	var node_path := String(args.get("node", ""))
	var props = _props_arg(args.get("properties", {}))
	if props == null or props.is_empty(): return _err("properties must be a non-empty JSON object")
	return _edit_scene(scene_path, func(root: Node, live: bool) -> AiCopilotLLMTypes.ToolResult:
		var node := _find_node(root, node_path)
		if node == null:
			return _err("node not found: '%s'. Use get_scene_tree to see node paths." % node_path)
		var applied := PackedStringArray()
		var problems := PackedStringArray()
		var ur := _undo_redo() if live else null
		if ur:
			ur.create_action("AI Copilot: set properties on %s" % node.name, UndoRedo.MERGE_DISABLE, root)
		for k in props:
			var key := String(k)
			if not (key in node):
				problems.append("%s has no property '%s'" % [node.get_class(), key])
				continue
			var old = node.get(key)
			var r := _apply_prop(node, key, props[k])
			if r != "":
				problems.append(r)
				continue
			applied.append("%s=%s" % [key, str(node.get(key)).left(60)])
			if ur:
				var newv = node.get(key)
				node.set(key, old)
				ur.add_do_property(node, key, newv)
				ur.add_undo_property(node, key, old)
		if ur:
			ur.commit_action()
		if applied.is_empty():
			return _err("nothing changed: " + "; ".join(problems))
		var msg := "updated %s in %s: %s" % [root.get_path_to(node), scene_path, ", ".join(applied)]
		if problems.size() > 0: msg += "\nproblems: " + "; ".join(problems)
		return AiCopilotLLMTypes.ToolResult.new(msg, false))

static func _remove_node(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var scene_path := _scene_path_arg(args)
	if scene_path == "": return _err("invalid scene path")
	var node_path := String(args.get("node", ""))
	return _edit_scene(scene_path, func(root: Node, live: bool) -> AiCopilotLLMTypes.ToolResult:
		var node := _find_node(root, node_path)
		if node == null: return _err("node not found: '%s'" % node_path)
		if node == root: return _err("can't remove the scene root")
		var parent := node.get_parent()
		var label := String(root.get_path_to(node))
		if live:
			var ur := _undo_redo()
			ur.create_action("AI Copilot: remove %s" % node.name, UndoRedo.MERGE_DISABLE, root)
			ur.add_do_method(parent, "remove_child", node)
			ur.add_undo_method(parent, "add_child", node, true)
			ur.add_undo_method(parent, "move_child", node, node.get_index())
			ur.add_undo_method(node, "set_owner", root)
			ur.add_undo_reference(node)
			ur.commit_action()
		else:
			parent.remove_child(node)
			node.free()
		return AiCopilotLLMTypes.ToolResult.new("removed %s from %s" % [label, scene_path], false))

static func _props_arg(v):
	if v is Dictionary:
		return v
	if v is String:
		if v.strip_edges() == "":
			return {}
		var p = AiCopilotLLMTypes.parse_json(v)
		return p if p is Dictionary else null
	if v == null:
		return {}
	return null

static func _load_script(p: String) -> Script:
	var sp := AiCopilotToolPath.canonicalize_in_res(p)
	if sp == "" or not FileAccess.file_exists(sp):
		return null
	var scr = ResourceLoader.load(sp, "Script")
	return scr if scr is Script else null

# Set a property, converting JSON-ish values to the property's Godot type.
# Returns "" on success or a problem description.
static func _apply_prop(node: Object, key: String, value) -> String:
	var ptype := TYPE_NIL
	var phint_string := ""
	for p in node.get_property_list():
		if p["name"] == key:
			ptype = int(p["type"])
			phint_string = String(p.get("hint_string", ""))
			break
	if ptype == TYPE_NIL and not (key in node):
		return "%s has no property '%s'" % [node.get_class(), key]
	var v = coerce_value(value, ptype, phint_string)
	if v is String and String(v).begins_with("!"):
		return "%s: %s" % [key, String(v).substr(1)]
	node.set(key, v)
	return ""

static func coerce_value(value, ptype: int, hint_string: String = ""):
	match ptype:
		TYPE_VECTOR2, TYPE_VECTOR2I:
			var a := _nums(value)
			if a.size() >= 2:
				return Vector2(a[0], a[1]) if ptype == TYPE_VECTOR2 else Vector2i(int(a[0]), int(a[1]))
		TYPE_VECTOR3, TYPE_VECTOR3I:
			var a := _nums(value)
			if a.size() >= 3:
				return Vector3(a[0], a[1], a[2]) if ptype == TYPE_VECTOR3 else Vector3i(int(a[0]), int(a[1]), int(a[2]))
		TYPE_RECT2:
			var a := _nums(value)
			if a.size() >= 4:
				return Rect2(a[0], a[1], a[2], a[3])
		TYPE_COLOR:
			if value is String and not String(value).begins_with("Color("):
				return Color.from_string(String(value), Color.WHITE)
			var a := _nums(value)
			if a.size() >= 3:
				return Color(a[0], a[1], a[2], a[3] if a.size() > 3 else 1.0)
		TYPE_INT:
			if value is float or value is bool:
				return int(value)
			if value is String and String(value).is_valid_int():
				return int(value)
		TYPE_FLOAT:
			if value is int or (value is String and String(value).is_valid_float()):
				return float(value)
		TYPE_BOOL:
			if value is String:
				return String(value).to_lower() in ["true", "1", "yes", "on"]
			if value is int or value is float:
				return value != 0
		TYPE_STRING_NAME:
			return StringName(AiCopilotLLMTypes.s(value))
		TYPE_NODE_PATH:
			return NodePath(AiCopilotLLMTypes.s(value))
		TYPE_OBJECT:
			if value == null:
				return null
			if value is String:
				var s := String(value).strip_edges()
				if s.begins_with("res://"):
					var cpath := AiCopilotToolPath.canonicalize_in_res(s)
					if cpath == "" or not ResourceLoader.exists(cpath):
						return "!resource not found: %s" % s
					return ResourceLoader.load(cpath)
				var cls := s.trim_suffix(".new()")
				if ClassDB.class_exists(cls) and ClassDB.can_instantiate(cls) and ClassDB.is_parent_class(cls, "Resource"):
					return ClassDB.instantiate(cls)
				return "!expected a res:// path or a Resource class name (e.g. %s)" % (hint_string if hint_string != "" else "RectangleShape2D")
	if value is String and ptype != TYPE_STRING and ptype != TYPE_NIL:
		var parsed = str_to_var(String(value))
		if parsed != null:
			return parsed
	return value

static func _nums(value) -> Array:
	var out: Array = []
	if value is Array:
		for x in value:
			if x is int or x is float:
				out.append(float(x))
	elif value is Dictionary:
		for k in ["x", "y", "z", "w"]:
			if value.has(k):
				out.append(float(value[k]))
		if out.is_empty():
			for k in ["r", "g", "b", "a"]:
				if value.has(k):
					out.append(float(value[k]))
	elif value is String:
		var re := RegEx.create_from_string("-?\\d+(?:\\.\\d+)?")
		for m in re.search_all(String(value)):
			out.append(float(m.get_string()))
	elif value is Vector2:
		out = [value.x, value.y]
	elif value is Vector3:
		out = [value.x, value.y, value.z]
	return out

static func _set_owner_recursive(node: Node, owner: Node) -> void:
	node.owner = owner
	if node.scene_file_path != "":
		return
	for c in node.get_children():
		_set_owner_recursive(c, owner)

# ---------- API docs ----------

static func _godot_docs(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var cls := String(args.get("class_name", "")).strip_edges()
	var filter := String(args.get("filter", "")).strip_edges().to_lower()
	if cls == "":
		return _err("class_name is required")
	if not ClassDB.class_exists(cls):
		# The project's own class_name scripts.
		for g in ProjectSettings.get_global_class_list():
			if String(g.get("class", "")) == cls:
				return _script_docs(cls, String(g.get("path", "")), filter)
		var near := PackedStringArray()
		var low := cls.to_lower()
		for c in ClassDB.get_class_list():
			if String(c).to_lower().contains(low):
				near.append(c)
		if near.size() > 0:
			return _err("No class '%s'. Did you mean: %s" % [cls, ", ".join(near.slice(0, 15))])
		return _err("No engine class '%s'. (Built-in Variant types like Vector2, Array, String aren't covered by this tool.)" % cls)
	var chain := PackedStringArray()
	var p := ClassDB.get_parent_class(cls)
	while p != "":
		chain.append(p)
		p = ClassDB.get_parent_class(p)
	var lines := PackedStringArray()
	lines.append("%s%s  (Godot %s)" % [cls, ("  inherits " + " < ".join(chain)) if chain.size() > 0 else "", godot_version_string()])
	if Engine.has_singleton(cls):
		lines.append("Singleton: use it directly, e.g. %s.method()" % cls)
	if not ClassDB.can_instantiate(cls):
		lines.append("(abstract / not instantiable)")
	var owners := [cls] if filter == "" else [cls] + Array(chain)
	for owner in owners:
		var section := _class_members(String(owner), filter)
		if section.size() > 0:
			if owner != cls:
				lines.append("")
				lines.append("— inherited from %s —" % owner)
			lines.append_array(section)
	if filter == "" and chain.size() > 0:
		lines.append("")
		lines.append("(Inherited members not shown; pass filter to search %s.)" % ", ".join(chain))
	var text := "\n".join(lines)
	if text.length() > 24000:
		text = text.left(24000) + "\n… (truncated; use filter)"
	return _ok(text)

static func _class_members(cls: String, filter: String) -> PackedStringArray:
	var out := PackedStringArray()
	var props := PackedStringArray()
	for pr in ClassDB.class_get_property_list(cls, true):
		var u := int(pr.get("usage", 0))
		if u & PROPERTY_USAGE_CATEGORY or u & PROPERTY_USAGE_GROUP or u & PROPERTY_USAGE_SUBGROUP:
			continue
		var n := String(pr["name"])
		if filter != "" and not n.to_lower().contains(filter):
			continue
		props.append("  %s: %s" % [n, _type_name(pr)])
	var methods := PackedStringArray()
	for m in ClassDB.class_get_method_list(cls, true):
		var n := String(m["name"])
		if filter != "" and not n.to_lower().contains(filter):
			continue
		if n.begins_with("_") and not (int(m.get("flags", 0)) & METHOD_FLAG_VIRTUAL):
			continue
		methods.append("  " + _method_sig(m))
	var sigs := PackedStringArray()
	for s in ClassDB.class_get_signal_list(cls, true):
		var n := String(s["name"])
		if filter != "" and not n.to_lower().contains(filter):
			continue
		sigs.append("  " + _method_sig(s, true))
	var consts := PackedStringArray()
	for e in ClassDB.class_get_enum_list(cls, true):
		var vals := ClassDB.class_get_enum_constants(cls, e, true)
		if filter != "" and not String(e).to_lower().contains(filter):
			var hit := false
			for v in vals:
				if String(v).to_lower().contains(filter):
					hit = true
			if not hit:
				continue
		consts.append("  enum %s { %s }" % [e, ", ".join(vals)])
	if props.size() > 0:
		out.append("Properties:")
		out.append_array(props)
	if methods.size() > 0:
		out.append("Methods:")
		out.append_array(methods)
	if sigs.size() > 0:
		out.append("Signals:")
		out.append_array(sigs)
	if consts.size() > 0:
		out.append("Enums:")
		out.append_array(consts)
	return out

static func _type_name(info: Dictionary) -> String:
	var t := int(info.get("type", TYPE_NIL))
	var cn := String(info.get("class_name", ""))
	if t == TYPE_OBJECT:
		return cn if cn != "" else "Object"
	if t == TYPE_NIL:
		return "Variant" if int(info.get("usage", 0)) & PROPERTY_USAGE_NIL_IS_VARIANT else "void"
	if t == TYPE_INT and cn != "":
		return cn # enum
	if t == TYPE_ARRAY and int(info.get("hint", 0)) == PROPERTY_HINT_ARRAY_TYPE:
		return "Array[%s]" % String(info.get("hint_string", ""))
	return type_string(t)

static func _method_sig(m: Dictionary, is_signal: bool = false) -> String:
	var args := PackedStringArray()
	var defaults: Array = m.get("default_args", [])
	var arg_list: Array = m.get("args", [])
	var first_default := arg_list.size() - defaults.size()
	for i in arg_list.size():
		var a: Dictionary = arg_list[i]
		var s := "%s: %s" % [a.get("name", "arg%d" % i), _type_name(a)]
		if i >= first_default and i - first_default < defaults.size():
			s += " = %s" % var_to_str(defaults[i - first_default])
		args.append(s)
	var flags := int(m.get("flags", 0))
	if flags & METHOD_FLAG_VARARG:
		args.append("...")
	var sig := "%s(%s)" % [m["name"], ", ".join(args)]
	if not is_signal:
		var ret: Dictionary = m.get("return", {})
		sig += " -> %s" % _type_name(ret)
		var tags := PackedStringArray()
		if flags & METHOD_FLAG_VIRTUAL: tags.append("virtual")
		if flags & METHOD_FLAG_STATIC: tags.append("static")
		if flags & METHOD_FLAG_CONST: tags.append("const")
		if tags.size() > 0:
			sig += "  [%s]" % ", ".join(tags)
	return sig

static func _script_docs(cls: String, path: String, filter: String) -> AiCopilotLLMTypes.ToolResult:
	var scr = ResourceLoader.load(path)
	if not (scr is Script):
		return _err("couldn't load %s" % path)
	var lines := PackedStringArray()
	lines.append("%s (project script %s, extends %s)" % [cls, path, scr.get_instance_base_type()])
	var props := PackedStringArray()
	for p in scr.get_script_property_list():
		var n := String(p["name"])
		if int(p.get("usage", 0)) & PROPERTY_USAGE_CATEGORY or n.ends_with(".gd"):
			continue
		if filter == "" or n.to_lower().contains(filter):
			props.append("  %s: %s" % [n, _type_name(p)])
	var methods := PackedStringArray()
	for m in scr.get_script_method_list():
		if filter == "" or String(m["name"]).to_lower().contains(filter):
			methods.append("  " + _method_sig(m))
	var sigs := PackedStringArray()
	for s in scr.get_script_signal_list():
		if filter == "" or String(s["name"]).to_lower().contains(filter):
			sigs.append("  " + _method_sig(s, true))
	if props.size() > 0:
		lines.append("Properties:"); lines.append_array(props)
	if methods.size() > 0:
		lines.append("Methods:"); lines.append_array(methods)
	if sigs.size() > 0:
		lines.append("Signals:"); lines.append_array(sigs)
	lines.append("(Read the source with read_file %s for details.)" % path)
	return _ok("\n".join(lines))

# ---------- helpers ----------

static func _scan() -> void:
	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()

static func _reload_open_scene(path: String) -> void:
	if not Engine.is_editor_hint(): return
	var root := EditorInterface.get_edited_scene_root()
	if root and root.scene_file_path == path:
		EditorInterface.reload_scene_from_path(path)
