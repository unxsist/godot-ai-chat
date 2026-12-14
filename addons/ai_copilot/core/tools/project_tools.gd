@tool
class_name AiCopilotProjectTools
extends RefCounted

static func register_all(registry: AiCopilotToolRegistry) -> void:
	registry.register_tool(
		"project_get_setting",
		"Read a project setting by its path, e.g. 'application/run/main_scene', 'display/window/size/viewport_width', 'physics/2d/default_gravity'.",
		{"type":"object","properties":{
			"setting":{"type":"string","description":"ProjectSettings path"}
		},"required":["setting"]},
		Callable(AiCopilotProjectTools, "_get_setting"), false)
	registry.register_tool(
		"project_set_setting",
		"Change a project setting safely (saves project.godot). Examples: application/run/main_scene = \"res://main.tscn\"; display/window/size/viewport_width = 1280; autoload/GameState = \"*res://game_state.gd\" (adds an autoload; the * enables it as a singleton). Values may be JSON (numbers, booleans, strings, arrays) or Godot literals like \"Vector2(1, 2)\" / \"Color(1, 0, 0)\". Use value null to erase a setting.",
		{"type":"object","properties":{
			"setting":{"type":"string","description":"ProjectSettings path"},
			"value":{"type":"string","description":"New value, e.g. 1280, true, \"res://main.tscn\", Vector2(1, 2), null"}
		},"required":["setting","value"]},
		Callable(AiCopilotProjectTools, "_set_setting"), true)
	registry.register_tool(
		"project_add_input_action",
		"Create or replace an input action in the Input Map (saves project.godot). Inputs are key names (W, A, SPACE, UP, ENTER, ESCAPE, SHIFT, F1…), mouse buttons (MOUSE_LEFT, MOUSE_RIGHT, MOUSE_MIDDLE, WHEEL_UP, WHEEL_DOWN) or gamepad inputs (JOY_A, JOY_B, JOY_X, JOY_Y, JOY_START, JOY_DPAD_UP, JOY_LEFT_STICK_LEFT…).",
		{"type":"object","properties":{
			"action":{"type":"string","description":"Action name, e.g. move_left"},
			"keys":{"type":"array","description":"Inputs that trigger the action","items":{"type":"string"}},
			"deadzone":{"type":"number","description":"Deadzone (default 0.5)"}
		},"required":["action","keys"]},
		Callable(AiCopilotProjectTools, "_add_input_action"), true)

static func _err(msg: String) -> AiCopilotLLMTypes.ToolResult:
	return AiCopilotLLMTypes.ToolResult.new(msg, true)

static func _ok(msg: String) -> AiCopilotLLMTypes.ToolResult:
	return AiCopilotLLMTypes.ToolResult.new(msg, false)

static func _get_setting(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var key := String(args.get("setting", "")).strip_edges()
	if key == "":
		return _err("setting is required")
	if not ProjectSettings.has_setting(key):
		var near := PackedStringArray()
		var leaf := key.get_file().to_lower()
		for p in ProjectSettings.get_property_list():
			var n := String(p.get("name", ""))
			if leaf != "" and n.to_lower().contains(leaf):
				near.append(n)
		var hint := (" Similar settings: " + ", ".join(near.slice(0, 10))) if near.size() > 0 else ""
		return _ok("%s is not set (default value applies).%s" % [key, hint])
	return _ok("%s = %s" % [key, var_to_str(ProjectSettings.get_setting(key))])

static func _set_setting(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	if not Engine.is_editor_hint():
		return _err("not running in the editor")
	var key := String(args.get("setting", "")).strip_edges()
	if key == "":
		return _err("setting is required")
	if key.begins_with("editor_plugins/") or key.begins_with("autoload/AiCopilot"):
		return _err("that setting is managed by the editor/plugin and can't be changed here")
	var raw = args.get("value", null)
	var value = coerce(raw)
	if key.begins_with("autoload/"):
		var p := String(value).trim_prefix("*")
		if not FileAccess.file_exists(p):
			return _err("autoload target does not exist: %s" % p)
	if key == "application/run/main_scene" and value is String and not FileAccess.file_exists(String(value)) and not String(value).begins_with("uid://"):
		return _err("scene does not exist: %s" % value)
	AiCopilotCheckpoints.before_setting(key)
	if value == null:
		ProjectSettings.set_setting(key, null)
	else:
		# Keep the existing type when the model sends e.g. "800" for an int.
		if ProjectSettings.has_setting(key):
			var cur = ProjectSettings.get_setting(key)
			if typeof(cur) != typeof(value) and cur != null:
				value = AiCopilotGodotTools.coerce_value(value, typeof(cur))
		ProjectSettings.set_setting(key, value)
	var err := ProjectSettings.save()
	if err != OK:
		return _err("failed to save project.godot (error %d)" % err)
	var note := ""
	if key.begins_with("autoload/"):
		note = " The autoload is active the next time the game runs."
	if value == null:
		return _ok("erased %s and saved project.godot." % key)
	return _ok("set %s = %s and saved project.godot.%s" % [key, var_to_str(value), note])

static func coerce(raw):
	if raw == null:
		return null
	if not (raw is String):
		# JSON numbers arrive as floats; keep whole numbers as ints.
		if raw is float and raw == floor(raw) and absf(raw) < 1e15:
			return int(raw)
		return raw
	var s := String(raw).strip_edges()
	if s == "null":
		return null
	if s == "true" or s == "false":
		return s == "true"
	if s.is_valid_int():
		return int(s)
	if s.is_valid_float():
		return float(s)
	if s.begins_with("[") or s.begins_with("{"):
		var parsed = AiCopilotLLMTypes.parse_json(s)
		if parsed != null:
			return parsed
	# Godot literals: Vector2(1, 2), Color(1, 0, 0), …
	var re := RegEx.create_from_string("^[A-Z][A-Za-z0-9]*\\(.*\\)$")
	if re.search(s) != null:
		var v = str_to_var(s)
		if v != null:
			return v
	if s.length() >= 2 and s.begins_with("\"") and s.ends_with("\""):
		return s.substr(1, s.length() - 2)
	return String(raw)

const _MOUSE := {"MOUSE_LEFT": MOUSE_BUTTON_LEFT, "MOUSE_RIGHT": MOUSE_BUTTON_RIGHT, "MOUSE_MIDDLE": MOUSE_BUTTON_MIDDLE, "WHEEL_UP": MOUSE_BUTTON_WHEEL_UP, "WHEEL_DOWN": MOUSE_BUTTON_WHEEL_DOWN, "MOUSE_WHEEL_UP": MOUSE_BUTTON_WHEEL_UP, "MOUSE_WHEEL_DOWN": MOUSE_BUTTON_WHEEL_DOWN, "LEFT_CLICK": MOUSE_BUTTON_LEFT, "RIGHT_CLICK": MOUSE_BUTTON_RIGHT}
const _JOY_BUTTONS := {"JOY_A": JOY_BUTTON_A, "JOY_B": JOY_BUTTON_B, "JOY_X": JOY_BUTTON_X, "JOY_Y": JOY_BUTTON_Y, "JOY_START": JOY_BUTTON_START, "JOY_BACK": JOY_BUTTON_BACK, "JOY_SELECT": JOY_BUTTON_BACK, "JOY_LB": JOY_BUTTON_LEFT_SHOULDER, "JOY_RB": JOY_BUTTON_RIGHT_SHOULDER, "JOY_LEFT_SHOULDER": JOY_BUTTON_LEFT_SHOULDER, "JOY_RIGHT_SHOULDER": JOY_BUTTON_RIGHT_SHOULDER, "JOY_DPAD_UP": JOY_BUTTON_DPAD_UP, "JOY_DPAD_DOWN": JOY_BUTTON_DPAD_DOWN, "JOY_DPAD_LEFT": JOY_BUTTON_DPAD_LEFT, "JOY_DPAD_RIGHT": JOY_BUTTON_DPAD_RIGHT}
const _JOY_AXES := {"JOY_LEFT_STICK_LEFT": [JOY_AXIS_LEFT_X, -1.0], "JOY_LEFT_STICK_RIGHT": [JOY_AXIS_LEFT_X, 1.0], "JOY_LEFT_STICK_UP": [JOY_AXIS_LEFT_Y, -1.0], "JOY_LEFT_STICK_DOWN": [JOY_AXIS_LEFT_Y, 1.0], "JOY_RIGHT_STICK_LEFT": [JOY_AXIS_RIGHT_X, -1.0], "JOY_RIGHT_STICK_RIGHT": [JOY_AXIS_RIGHT_X, 1.0], "JOY_RIGHT_STICK_UP": [JOY_AXIS_RIGHT_Y, -1.0], "JOY_RIGHT_STICK_DOWN": [JOY_AXIS_RIGHT_Y, 1.0], "JOY_LT": [JOY_AXIS_TRIGGER_LEFT, 1.0], "JOY_RT": [JOY_AXIS_TRIGGER_RIGHT, 1.0]}

static func make_event(name: String) -> InputEvent:
	var n := name.strip_edges().to_upper().replace(" ", "_")
	if _MOUSE.has(n):
		var m := InputEventMouseButton.new()
		m.button_index = _MOUSE[n]
		return m
	if _JOY_BUTTONS.has(n):
		var j := InputEventJoypadButton.new()
		j.button_index = _JOY_BUTTONS[n]
		return j
	if _JOY_AXES.has(n):
		var a := InputEventJoypadMotion.new()
		a.axis = _JOY_AXES[n][0]
		a.axis_value = _JOY_AXES[n][1]
		return a
	var kname := name.strip_edges()
	var aliases := {"ESC": "Escape", "RETURN": "Enter", "CTRL": "Ctrl", "CONTROL": "Ctrl", "ARROW_UP": "Up", "ARROW_DOWN": "Down", "ARROW_LEFT": "Left", "ARROW_RIGHT": "Right", "KEY_SPACE": "Space", "SPACEBAR": "Space", "DEL": "Delete", "LEFT_ARROW": "Left", "RIGHT_ARROW": "Right", "UP_ARROW": "Up", "DOWN_ARROW": "Down"}
	if aliases.has(n):
		kname = aliases[n]
	kname = kname.trim_prefix("KEY_").trim_prefix("Key_")
	var kc := OS.find_keycode_from_string(kname)
	if kc == KEY_NONE:
		kc = OS.find_keycode_from_string(kname.capitalize())
	if kc == KEY_NONE:
		return null
	var ev := InputEventKey.new()
	ev.physical_keycode = kc
	return ev

static func _add_input_action(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	if not Engine.is_editor_hint():
		return _err("not running in the editor")
	var action := String(args.get("action", "")).strip_edges()
	var keys = args.get("keys", [])
	if keys is String:
		keys = String(keys).split(",", false)
	var deadzone := float(args.get("deadzone", 0.5))
	if action == "":
		return _err("action is required")
	if not (keys is Array or keys is PackedStringArray) or keys.is_empty():
		return _err("keys must be a non-empty list, e.g. [\"A\", \"LEFT\"]")
	var events: Array = []
	var bad: PackedStringArray = []
	for k in keys:
		var ev := make_event(str(k))
		if ev == null:
			bad.append(str(k))
		else:
			events.append(ev)
	if events.is_empty():
		return _err("no valid inputs (unrecognized: %s). Use names like W, UP, SPACE, MOUSE_LEFT, JOY_A." % ", ".join(bad))
	AiCopilotCheckpoints.before_setting("input/" + action)
	ProjectSettings.set_setting("input/" + action, {"deadzone": deadzone, "events": events})
	var err := ProjectSettings.save()
	if err != OK:
		return _err("failed to save project.godot (error %d)" % err)
	var note := (" (ignored unrecognized: %s)" % ", ".join(bad)) if bad.size() > 0 else ""
	return _ok("input action '%s' now has %d input(s)%s. Use Input.is_action_pressed(\"%s\") / Input.get_axis(...) in code." % [action, events.size(), note, action])
