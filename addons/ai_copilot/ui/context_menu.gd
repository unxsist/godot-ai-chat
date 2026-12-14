@tool
extends EditorContextMenuPlugin

# "AI Copilot" entries in the script editor, FileSystem dock and Scene tree
# context menus. Only loaded on Godot versions that have EditorContextMenuPlugin.

const SLOT_CODE := 4   # CONTEXT_SLOT_SCRIPT_EDITOR_CODE
const SLOT_FILES := 1  # CONTEXT_SLOT_FILESYSTEM
const SLOT_NODES := 0  # CONTEXT_SLOT_SCENE_TREE

var slot := SLOT_CODE
var plugin = null

func _icon() -> Texture2D:
	return AiCopilotPalette.plugin_glyph()

func _panel():
	return plugin.get_panel() if plugin else null

func _popup_menu(paths: PackedStringArray) -> void:
	match slot:
		SLOT_CODE:
			var pm := PopupMenu.new()
			pm.add_item("Explain this code", 0)
			pm.add_item("Find and fix problems", 1)
			pm.add_item("Add to chat", 2)
			var ce: CodeEdit = null
			if paths.size() > 0:
				ce = Engine.get_main_loop().root.get_node_or_null(NodePath(paths[0])) as CodeEdit
			pm.id_pressed.connect(func(id: int): _on_code(id, ce))
			add_context_submenu_item("AI Copilot", pm, _icon())
		SLOT_FILES:
			if paths.size() > 0:
				add_context_menu_item("Add to AI Copilot chat", _on_files, _icon())
		SLOT_NODES:
			if paths.size() > 0:
				add_context_menu_item("Add to AI Copilot chat", _on_nodes, _icon())

func _on_code(id: int, ce: CodeEdit) -> void:
	var panel = _panel()
	if panel == null or ce == null:
		return
	var script := EditorInterface.get_script_editor().get_current_script()
	var path := script.resource_path if script else "the current script"
	var text := ce.get_selected_text()
	var from := ce.get_selection_from_line() + 1 if ce.has_selection() else ce.get_caret_line() + 1
	var to := ce.get_selection_to_line() + 1 if ce.has_selection() else from
	if text.strip_edges() == "":
		text = ce.get_line(ce.get_caret_line())
	var ref := "%s (lines %d-%d)" % [path, from, to] if to != from else "%s (line %d)" % [path, from]
	var block := "```gdscript\n%s\n```" % text
	plugin.show_panel()
	match id:
		0:
			panel.add_to_prompt("Explain this code from %s:\n%s" % [ref, block], true)
		1:
			panel.add_to_prompt("Find problems in this code from %s and fix them:\n%s" % [ref, block], true)
		_:
			panel.add_to_prompt("%s:\n%s\n" % [ref, block])

func _on_files(files) -> void:
	var panel = _panel()
	if panel == null:
		return
	plugin.show_panel()
	panel.add_to_prompt(", ".join(PackedStringArray(files)) + " ")

func _on_nodes(nodes) -> void:
	var panel = _panel()
	if panel == null:
		return
	var root := EditorInterface.get_edited_scene_root()
	var refs := PackedStringArray()
	for n in nodes:
		if n is Node and root:
			refs.append("node `%s` (%s)" % [root.get_path_to(n), n.get_class()])
	if refs.is_empty():
		return
	plugin.show_panel()
	panel.add_to_prompt("%s in %s " % [", ".join(refs), root.scene_file_path])
