@tool
class_name AiCopilotReviewDialog
extends AcceptDialog

# Shows what a checkpoint changed: a file list and a unified diff of
# "before the turn" → "now" for the selected file.

var _list: ItemList
var _view: CodeEdit
var _info: Label
var _cp := ""
var _files: Array = []

func _ready() -> void:
	ok_button_text = "Close"
	if _list == null:
		_build()

func _build() -> void:
	var split := HSplitContainer.new()
	split.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(split)
	_list = ItemList.new()
	_list.custom_minimum_size.x = AiCopilotUI.scale(200)
	_list.item_selected.connect(_show_file)
	split.add_child(_list)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(v)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	_info.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	v.add_child(_info)
	_view = CodeEdit.new()
	_view.editable = false
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_view.gutters_draw_line_numbers = false
	_view.add_theme_font_size_override("font_size", AiCopilotUI.fs_mono())
	var mono := AiCopilotPalette.code_font()
	if mono:
		_view.add_theme_font_override("font", mono)
	v.add_child(_view)

func show_checkpoint(cp_id: String) -> void:
	if _list == null:
		_build()
	_cp = cp_id
	var s := AiCopilotCheckpoints.summary(cp_id)
	title = "Changes — %s" % String(s["label"]).left(60) if String(s["label"]) != "" else "Changes"
	_files = s["files"]
	_list.clear()
	for f in _files:
		var idx := _list.add_item("%s %s" % [AiCopilotChangesRow._mark(String(f["change"])), String(f["path"]).trim_prefix("res://")])
		_list.set_item_custom_fg_color(idx, AiCopilotChangesRow._color(String(f["change"])))
		_list.set_item_tooltip(idx, String(f["path"]))
	if not _files.is_empty():
		_list.select(0)
		_show_file(0)
	popup_centered_clamped(Vector2i(AiCopilotUI.scale(900), AiCopilotUI.scale(600)), 0.85)

func _show_file(i: int) -> void:
	if i < 0 or i >= _files.size():
		return
	var path := String(_files[i]["path"])
	if path.get_extension().to_lower() in AiCopilotFSTools.BINARY_EXTS:
		_info.text = "%s — binary file" % path
		_view.text = ""
		return
	var before = AiCopilotCheckpoints.original_text(_cp, path)
	var now := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	if before == null:
		_info.text = "%s — too large to show" % path
		_view.text = ""
		return
	var rows := AiCopilotDiff.lines(String(before), now, 3)
	var st := AiCopilotDiff.stats(rows)
	_info.text = "%s   +%d −%d   (before → now)" % [path, st.x, st.y]
	var out := PackedStringArray()
	for r in rows:
		match String(r["kind"]):
			"add": out.append("+ " + String(r["text"]))
			"del": out.append("- " + String(r["text"]))
			"gap": out.append("  ⋯")
			_: out.append("  " + String(r["text"]))
	_view.text = "\n".join(out)
	for li in rows.size():
		match String(rows[li]["kind"]):
			"add": _view.set_line_background_color(li, Color(AiCopilotPalette.success(), 0.16))
			"del": _view.set_line_background_color(li, Color(AiCopilotPalette.error(), 0.16))
	for li in rows.size():
		if String(rows[li]["kind"]) in ["add", "del"]:
			_view.set_line_as_first_visible(maxi(0, li - 3))
			break
