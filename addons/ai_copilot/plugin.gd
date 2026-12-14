@tool
class_name AiCopilotPlugin
extends EditorPlugin

const ContextMenu := preload("res://addons/ai_copilot/ui/context_menu.gd")

var _panel: AiCopilotChatPanel = null
var _dock: Control = null # EditorDock on Godot 4.6+
var _menus: Array = []

func _enter_tree() -> void:
	_remove_legacy_autoload()
	Engine.set_meta("AiCopilotUndoRedo", get_undo_redo())
	_panel = preload("res://addons/ai_copilot/ui/chat_panel.tscn").instantiate()
	_panel.name = "AI Copilot"
	if ClassDB.class_exists("EditorDock") and has_method("add_dock"):
		_dock = ClassDB.instantiate("EditorDock")
		_dock.name = "AICopilotDock"
		_dock.set("title", "AI Copilot")
		_dock.set("layout_key", "ai_copilot")
		_dock.set("default_slot", EditorPlugin.DOCK_SLOT_RIGHT_BR)
		var icon := AiCopilotPalette.plugin_glyph()
		if icon:
			_dock.set("dock_icon", icon)
		_dock.add_child(_panel)
		_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		call("add_dock", _dock)
	else:
		add_control_to_dock(EditorPlugin.DOCK_SLOT_RIGHT_BR, _panel)
	_panel.attention_needed.connect(show_panel)
	if ClassDB.class_exists("EditorContextMenuPlugin") and has_method("add_context_menu_plugin"):
		for slot in [ContextMenu.SLOT_CODE, ContextMenu.SLOT_FILES, ContextMenu.SLOT_NODES]:
			var m = ContextMenu.new()
			m.slot = slot
			m.plugin = self
			call("add_context_menu_plugin", slot, m)
			_menus.append(m)

func _exit_tree() -> void:
	for m in _menus:
		if has_method("remove_context_menu_plugin"):
			call("remove_context_menu_plugin", m)
	_menus.clear()
	if _dock:
		call("remove_dock", _dock)
		_dock.queue_free()
		_dock = null
	elif _panel:
		remove_control_from_docks(_panel)
	if _panel:
		_panel.queue_free()
		_panel = null
	if Engine.has_meta("AiCopilotUndoRedo"):
		Engine.remove_meta("AiCopilotUndoRedo")

func get_panel() -> AiCopilotChatPanel:
	return _panel

# Bring the AI Copilot tab to the front.
func show_panel() -> void:
	if _dock and _dock.has_method("make_visible"):
		_dock.call("make_visible")
		return
	var parent: Node = _panel.get_parent() if _panel else null
	if parent is TabContainer:
		var tc := parent as TabContainer
		tc.current_tab = tc.get_tab_idx_from_control(_panel)

# 1.0.x registered an autoload in the user's project (which also ran inside
# their game). It's no longer needed; remove it.
func _remove_legacy_autoload() -> void:
	if ProjectSettings.has_setting("autoload/AiCopilot"):
		var v := String(ProjectSettings.get_setting("autoload/AiCopilot"))
		if v.contains("addons/ai_copilot/"):
			remove_autoload_singleton("AiCopilot")
