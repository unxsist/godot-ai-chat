@tool
class_name AiCopilotRepoContext
extends RefCounted

# Builds the system prompt. It is kept stable for a whole chat (so providers can
# cache it); what changes per message (open scene, current script, selection)
# is attached to each user message instead, see editor_context().

const MAX_ENTRIES := 150
const RULE_FILES := ["res://AGENTS.md", "res://AI_COPILOT.md", "res://.ai_copilot.md", "res://CLAUDE.md"]
const MAX_RULES_CHARS := 12000

var _settings: AiCopilotSettings

func _init(settings: AiCopilotSettings = null) -> void:
	_settings = settings

func build_system_prompt(registry: AiCopilotToolRegistry = null) -> String:
	var s := PackedStringArray()
	var ver := AiCopilotGodotTools.godot_version_string()
	s.append("You are AI Copilot, a coding agent inside the Godot %s editor. You work directly on the user's open project through your tools: you read and edit files, build scenes, run the game and check for errors. Be concise; the chat panel is narrow." % ver)
	s.append("")
	s.append("# Project")
	s.append("Name: %s" % ProjectSettings.get_setting("application/config/name", "Unnamed"))
	var main := String(ProjectSettings.get_setting("application/run/main_scene", ""))
	s.append("Main scene: %s" % (main if main != "" else "(none set)"))
	s.append("Renderer: %s" % ProjectSettings.get_setting("rendering/renderer/rendering_method", "forward_plus"))
	s.append("Files (res://, partial):")
	s.append(_build_tree())
	s.append("")
	s.append("# How to work")
	s.append("- Act, don't announce. When the user asks for a change, make it with tool calls in this same reply. Never end a reply with \"Let me…\" or \"I'll now…\" without calling the tool.")
	s.append("- Find things with grep (contents), glob (file names) and read_file. Use get_scene_tree to understand a scene and godot_docs to check an engine API instead of guessing.")
	s.append("- Edit with edit_file (small, exact replacements) or write_file (new files / full rewrites). Both report GDScript compile errors: fix every reported error before you finish.")
	s.append("- Build and change scenes with create_scene, add_node, set_node_properties and remove_node rather than hand-writing .tscn text.")
	s.append("- Change project.godot only through project_set_setting and project_add_input_action.")
	s.append("- After changing gameplay code, use run_and_capture to catch runtime errors when it makes sense, and fix what it reports. When the user says something went wrong when *they* ran the game, read get_game_log first.")
	s.append("- For work with 3+ steps, keep a plan with todowrite and update it as you go.")
	s.append("- Files under res://addons/ai_copilot/ belong to this plugin and are off-limits.")
	s.append("- Ask a question only when the request is genuinely ambiguous; otherwise make reasonable choices and say what you chose.")
	s.append("- Finish with a short summary: what you changed (files/scenes) and how the user can try it.")
	s.append("")
	s.append("# GDScript (Godot 4, not Godot 3)")
	s.append("- Indent with tabs. Use static types where they help (var speed: float = 200.0); `:=` only when the type can be inferred.")
	s.append("- Godot 4 APIs: @export, @onready, signal_name.connect(callable), emit(), CharacterBody2D/3D with the built-in `velocity` and move_and_slide() (no arguments), create_tween(), PackedScene.instantiate(), Time, FileAccess/DirAccess, super(). Not: yield, export var, onready var, KinematicBody, instance(), connect(\"sig\", obj, \"method\").")
	var rules := _project_rules()
	if rules != "":
		s.append("")
		s.append("# Project rules (from the project's instruction file)")
		s.append(rules)
	var custom := String(_settings.get_value("custom_instructions")).strip_edges() if _settings else ""
	if custom != "":
		s.append("")
		s.append("# Instructions from the user")
		s.append(custom)
	return "\n".join(s)

# Per-message editor context: what the user is looking at right now.
static func editor_context() -> String:
	if not Engine.is_editor_hint():
		return ""
	return AiCopilotEditorTools.editor_state_text(false)

func _project_rules() -> String:
	for p in RULE_FILES:
		if FileAccess.file_exists(p):
			var t := FileAccess.get_file_as_string(p).strip_edges()
			if t == "":
				continue
			if t.length() > MAX_RULES_CHARS:
				t = t.left(MAX_RULES_CHARS) + "\n…(truncated)"
			return "(%s)\n%s" % [p, t]
	return ""

func _build_tree() -> String:
	var entries: Array = []
	_walk("res://", 0, 3, entries)
	if entries.is_empty():
		return "  (empty project)"
	if entries.size() >= MAX_ENTRIES:
		entries.append("  … (more files; use glob to find them)")
	return "\n".join(PackedStringArray(entries))

func _walk(dir_path: String, depth: int, max_depth: int, out: Array) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	var indent := "  ".repeat(depth + 1)
	for d in dir.get_directories():
		if out.size() >= MAX_ENTRIES:
			return
		if d.begins_with(".") or d in AiCopilotFSTools.SKIP_DIRS:
			continue
		var full := dir_path.trim_suffix("/") + "/" + d
		if FileAccess.file_exists(full + "/.gdignore"):
			continue
		if full == "res://addons":
			# List installed addons without their contents.
			var names := PackedStringArray()
			var ad := DirAccess.open(full)
			if ad:
				for a in ad.get_directories():
					if a != "ai_copilot":
						names.append(a)
			out.append("%saddons/%s" % [indent, (" (" + ", ".join(names) + ")") if names.size() > 0 else ""])
			continue
		out.append("%s%s/" % [indent, d])
		if depth + 1 < max_depth:
			_walk(full, depth + 1, max_depth, out)
	var files := dir.get_files()
	var shown := 0
	for f in files:
		if out.size() >= MAX_ENTRIES:
			return
		if f.ends_with(".import") or f.ends_with(".uid"):
			continue
		# Keep big asset folders from flooding the tree.
		if shown >= 25:
			out.append("%s… (%d more files)" % [indent, files.size() - shown])
			return
		out.append("%s%s" % [indent, f])
		shown += 1
