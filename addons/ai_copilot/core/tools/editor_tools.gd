@tool
class_name AiCopilotEditorTools
extends RefCounted

static var _settings: AiCopilotSettings = null

static func register_all(registry: AiCopilotToolRegistry, settings: AiCopilotSettings = null) -> void:
	_settings = settings
	registry.register_tool(
		"get_editor_state",
		"What the user is looking at in the Godot editor right now: open scenes, the scene being edited, selected nodes, open scripts, the current script with caret line and selected text, and selected files in the FileSystem dock. Use it when the user says 'this', 'here', 'the selected node', etc.",
		{"type":"object","properties":{},"required":[]},
		Callable(AiCopilotEditorTools, "_get_editor_state"), false)
	registry.register_tool(
		"open_in_editor",
		"Open a file in the editor so the user can see it: scripts open in the script editor (optionally at a line), scenes open as a scene tab, resources in the inspector.",
		{"type":"object","properties":{
			"path":{"type":"string","description":"res:// path"},
			"line":{"type":"integer","description":"Optional line to jump to (scripts)"}
		},"required":["path"]},
		Callable(AiCopilotEditorTools, "_open_in_editor"), false)
	registry.register_tool(
		"check_scripts",
		"Compile-check GDScript files (and optionally scenes/resources) and report errors with file and line. Omit 'path' to check the whole project. write_file/edit_file already check the file they change, so use this after larger refactors (renamed functions, classes or signals that other scripts use).",
		{"type":"object","properties":{
			"path":{"type":"string","description":"Optional res:// file or folder to check (default: whole project)"},
			"include_scenes":{"type":"boolean","description":"Also check that .tscn/.tres files load (default false)"}
		},"required":[]},
		Callable(AiCopilotEditorTools, "_check_scripts"), false)
	# Only offer screenshots when the configured model can see images; a
	# text-only model would just get confused by it.
	if settings != null and settings.vision_enabled():
		registry.register_tool(
			"take_screenshot",
			"Take a screenshot of the editor so you can see it: 'editor' (whole window), '2d' or '3d' (the scene viewport).",
			{"type":"object","properties":{
				"target":{"type":"string","enum":["editor","2d","3d"],"description":"What to capture (default: the viewport of the current main screen)"}
			},"required":[]},
			Callable(AiCopilotEditorTools, "_take_screenshot"), false)

static func _err(msg: String) -> AiCopilotLLMTypes.ToolResult:
	return AiCopilotLLMTypes.ToolResult.new(msg, true)

static func _ok(msg: String, data: Dictionary = {}) -> AiCopilotLLMTypes.ToolResult:
	return AiCopilotLLMTypes.ToolResult.new(msg, false, data)

# ------------------------------------------------------------ editor state

static func _get_editor_state(_c, _a) -> AiCopilotLLMTypes.ToolResult:
	if not Engine.is_editor_hint():
		return _err("not running in the editor")
	return _ok(editor_state_text(true))

# A compact description of the editor state. `full` adds selected text and
# FileSystem selection; the short version is used in the system prompt.
static func editor_state_text(full: bool) -> String:
	if not Engine.is_editor_hint():
		return ""
	var lines := PackedStringArray()
	var root := EditorInterface.get_edited_scene_root()
	if root and root.scene_file_path != "":
		lines.append("Scene being edited: %s (root: %s %s)" % [root.scene_file_path, root.name, root.get_class()])
	elif root:
		lines.append("Scene being edited: (unsaved) root %s %s" % [root.name, root.get_class()])
	var open_scenes := EditorInterface.get_open_scenes()
	if open_scenes.size() > 1 or (open_scenes.size() == 1 and root == null):
		lines.append("Open scenes: %s" % ", ".join(open_scenes))
	var sel := EditorInterface.get_selection()
	if sel and root:
		var names := PackedStringArray()
		for n in sel.get_selected_nodes():
			if n is Node and (n == root or root.is_ancestor_of(n)):
				names.append("%s (%s)" % [root.get_path_to(n), n.get_class()])
		if names.size() > 0:
			lines.append("Selected nodes: %s" % ", ".join(names.slice(0, 20)))
	var se := EditorInterface.get_script_editor()
	if se:
		var cur := se.get_current_script()
		var scripts := PackedStringArray()
		for s in se.get_open_scripts():
			if s is Script and String(s.resource_path).begins_with("res://") and not String(s.resource_path).contains("::"):
				scripts.append(s.resource_path)
		if scripts.size() > 0:
			lines.append("Open scripts: %s" % ", ".join(scripts.slice(0, 20)))
		if cur and String(cur.resource_path) != "":
			var where := ""
			var ed := se.get_current_editor()
			var ce: Control = ed.get_base_editor() if ed else null
			if ce is TextEdit:
				var te := ce as TextEdit
				where = " (caret at line %d)" % (te.get_caret_line() + 1)
				if full and te.has_selection():
					var t := te.get_selected_text()
					if t.length() > 4000:
						t = t.left(4000) + "\n…"
					where += "\nSelected text (lines %d-%d):\n%s" % [te.get_selection_from_line() + 1, te.get_selection_to_line() + 1, t]
			lines.append("Current script: %s%s" % [cur.resource_path, where])
	if full:
		var files := EditorInterface.get_selected_paths()
		if files.size() > 0:
			lines.append("Selected in FileSystem dock: %s" % ", ".join(files.slice(0, 20)))
		var screen := _main_screen_name()
		if screen != "":
			lines.append("Main screen: %s" % screen)
		if EditorInterface.is_playing_scene():
			lines.append("Game is currently running: %s" % EditorInterface.get_playing_scene())
	if lines.is_empty():
		return "Nothing is open in the editor."
	return "\n".join(lines)

static func _main_screen_name() -> String:
	var ms := EditorInterface.get_editor_main_screen()
	if ms == null:
		return ""
	for c in ms.get_children():
		if c is Control and c.visible:
			var n := String(c.get_class())
			if n.contains("CanvasItemEditor"): return "2D"
			if n.contains("Node3DEditor"): return "3D"
			if n.contains("ScriptEditor"): return "Script"
			if n.contains("AssetLib"): return "AssetLib"
			if n.contains("Game"): return "Game"
	return ""

# ------------------------------------------------------------ open

static func _open_in_editor(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var cpath := AiCopilotToolPath.canonicalize_in_res(String(args.get("path", "")))
	if cpath == "": return _err("path outside project")
	if AiCopilotToolPath.is_self_blocked(cpath): return _err("the plugin's own files are off-limits")
	if not FileAccess.file_exists(cpath): return _err("file does not exist: %s" % cpath)
	open_resource_at(cpath, int(args.get("line", 0)), true)
	return _ok("opened %s" % cpath)

# Show a file in the editor. Scripts reuse the cached Script instance so the
# editor never ends up with two copies of the same file.
static func open_resource_at(path: String, line: int = 0, force: bool = false) -> void:
	if not Engine.is_editor_hint():
		return
	if not force and _settings != null and not bool(_settings.get_value("open_edited_files")):
		return
	var ext := path.get_extension().to_lower()
	if ext in ["tscn", "scn"]:
		EditorInterface.open_scene_from_path(path)
		return
	if not ResourceLoader.exists(path):
		return
	var r = ResourceLoader.load(path)
	if r is Script:
		EditorInterface.edit_script(r, maxi(line, 1) if line > 0 else -1, 0, false)
	elif r is Resource:
		EditorInterface.edit_resource(r)

static func open_script_at(path: String, line: int = 0) -> void:
	open_resource_at(path, line, true)

# After a tool wrote a file: register it with the FileSystem dock, refresh the
# in-memory resource, and refresh any open editor tab, without popping the
# "files changed on disk" dialog.
static func sync_editor_after_write(path: String) -> void:
	if not Engine.is_editor_hint():
		return
	var fs := EditorInterface.get_resource_filesystem()
	var ext := path.get_extension().to_lower()
	if ResourceLoader.has_cached(path):
		var r = ResourceLoader.load(path)
		if r is Script and ext != "cs":
			var src := FileAccess.get_file_as_string(path)
			if r.source_code != src:
				r.source_code = src
				r.reload(true)
		elif r is Shader:
			r.code = FileAccess.get_file_as_string(path)
		elif r is Resource and ext in ["tres", "res"]:
			ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	if fs:
		fs.update_file(path)
	var se := EditorInterface.get_script_editor()
	if se and se.has_method("reload_open_files"):
		se.reload_open_files()
	_refresh_open_buffer(se, path)
	if ext in ["tscn", "scn"] and path in EditorInterface.get_open_scenes():
		EditorInterface.reload_scene_from_path(path)
	if fs and not fs.is_scanning():
		fs.scan_sources()
	open_resource_at(path)

# reload_open_files() skips a file whose modification time (whole seconds) has
# not changed, so a second edit within the same second would leave the script
# tab showing stale text — which the user could then save over the agent's
# work. Put the new text into the open tab directly, like Godot's own reload.
static func _refresh_open_buffer(se: ScriptEditor, path: String) -> void:
	if se == null or not se.has_method("get_open_script_editors"):
		return
	if path in se.get_unsaved_files():
		return  # The user is typing in it; don't clobber their changes.
	var scripts: Array = se.get_open_scripts()
	var editors: Array = []
	for ed in se.get_open_script_editors():
		if ed.get_class() == "ScriptTextEditor":
			editors.append(ed)
	if editors.size() != scripts.size():
		return
	var src := FileAccess.get_file_as_string(path)
	for i in scripts.size():
		if scripts[i] == null or scripts[i].resource_path != path:
			continue
		var te = editors[i].get_base_editor()
		if not (te is TextEdit) or te.text == src:
			continue
		var line: int = te.get_caret_line()
		var col: int = te.get_caret_column()
		var v: float = te.get_v_scroll()
		var h: int = te.get_h_scroll()
		te.text = src
		te.set_caret_line(mini(line, te.get_line_count() - 1))
		te.set_caret_column(col)
		te.set_v_scroll(v)
		te.set_h_scroll(h)
		te.tag_saved_version()

# Save open scripts and scenes so the agent reads what the user sees (Godot
# does the same before running the game).
static func save_open_editors() -> void:
	if not Engine.is_editor_hint():
		return
	var se := EditorInterface.get_script_editor()
	if se and se.has_method("save_all_scripts"):
		var unsaved: PackedStringArray = se.get_unsaved_files() if se.has_method("get_unsaved_files") else PackedStringArray()
		if unsaved.size() > 0:
			se.save_all_scripts()
	if EditorInterface.has_method("get_unsaved_scenes"):
		var scenes: PackedStringArray = EditorInterface.get_unsaved_scenes()
		var named := false
		for s in scenes:
			if s != "":
				named = true
		# Only save when every unsaved scene already has a file; an untitled
		# scene would pop up a Save As dialog.
		if named and not ("" in scenes):
			EditorInterface.save_all_scenes()

# ------------------------------------------------------------ check_scripts

static func _check_scripts(_c, args) -> AiCopilotLLMTypes.ToolResult:
	var arg := String(args.get("path", "")).strip_edges()
	var include_scenes := bool(args.get("include_scenes", false))
	var paths: Array = []
	if arg != "":
		var cpath := AiCopilotToolPath.canonicalize_in_res(arg)
		if cpath == "": return _err("path outside project")
		if FileAccess.file_exists(cpath):
			paths.append(cpath)
		elif DirAccess.dir_exists_absolute(cpath):
			_collect(cpath, paths, include_scenes)
		else:
			return _err("does not exist: %s" % cpath)
	else:
		_collect("res://", paths, include_scenes)
	if paths.is_empty():
		return _ok("No scripts found to check.")
	var problems: Array = []
	var checked := 0
	for p in paths:
		if checked >= 600:
			break
		checked += 1
		var errs := AiCopilotErrorCapture.check_resource(p)
		for e in errs:
			problems.append(e)
	if problems.is_empty():
		return _ok("OK: %d file(s) checked, no errors." % checked)
	return _err("Errors found (%d file(s) checked):\n%s" % [checked, format_errors(problems)])

static func format_errors(errs: Array) -> String:
	var out := PackedStringArray()
	for e in errs.slice(0, 40):
		var line := int(e.get("line", 0))
		out.append("- %s%s: %s" % [e.get("file", ""), (":%d" % line) if line > 0 else "", e.get("message", "")])
	if errs.size() > 40:
		out.append("… and %d more" % (errs.size() - 40))
	return "\n".join(out)

static func _collect(dir_path: String, out: Array, include_scenes: bool) -> void:
	AiCopilotFSTools._walk(dir_path, func(full: String) -> bool:
		var ext := full.get_extension().to_lower()
		if ext == "gd" or (include_scenes and ext in ["tscn", "tres"]):
			out.append(full)
		return true)

# ------------------------------------------------------------ screenshot

static func _take_screenshot(_c, args) -> AiCopilotLLMTypes.ToolResult:
	if not Engine.is_editor_hint():
		return _err("not running in the editor")
	if _settings != null and not _settings.vision_enabled():
		return _err("Screenshots are disabled because the model can't see images. Don't call this again.")
	return capture_screenshot(args)

# Also used by the MCP server, whose clients can see images regardless of the
# model configured here.
static func capture_screenshot(args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var target := String(args.get("target", ""))
	if target == "":
		var screen := _main_screen_name()
		target = "2d" if screen == "2D" else ("3d" if screen == "3D" else "editor")
	var img: Image = null
	match target:
		"2d":
			var vp := EditorInterface.get_editor_viewport_2d()
			if vp: img = vp.get_texture().get_image()
		"3d":
			var vp := EditorInterface.get_editor_viewport_3d(0)
			if vp: img = vp.get_texture().get_image()
		_:
			img = EditorInterface.get_base_control().get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		return _err("couldn't capture the %s view" % target)
	if img.get_width() > 1280:
		img.resize(1280, int(float(img.get_height()) * 1280.0 / float(img.get_width())), Image.INTERPOLATE_BILINEAR)
	var png := img.save_png_to_buffer()
	return _ok("Screenshot of the %s view (%dx%d) attached below." % [target, img.get_width(), img.get_height()], {"_image_b64": Marshalls.raw_to_base64(png)})
