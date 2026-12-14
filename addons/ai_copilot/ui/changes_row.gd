@tool
class_name AiCopilotChangesRow
extends PanelContainer

# "3 files changed · Review · Undo" shown after a turn (or an external agent's
# session) that changed the project. Backed by an AiCopilotCheckpoints entry.

signal review_requested(cp_id: String)
signal undo_requested(cp_id: String)

var cp_id := ""
var _header: Button
var _btn_review: Button
var _btn_undo: Button
var _list: VBoxContainer
var _expanded := false

func setup(id: String) -> void:
	if id != cp_id:
		_expanded = false
	cp_id = id
	if _header == null:
		_build()
	refresh()

func _build() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", AiCopilotUI.scale(2))
	add_child(v)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", AiCopilotUI.scale(4))
	v.add_child(h)
	_header = Button.new()
	_header.flat = true
	_header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header.clip_text = true
	_header.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_header.focus_mode = Control.FOCUS_NONE
	_header.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	_header.pressed.connect(func():
		_expanded = not _expanded
		refresh())
	h.add_child(_header)
	_btn_review = _small_button("Review", "Show what changed, file by file")
	_btn_review.pressed.connect(func(): review_requested.emit(cp_id))
	h.add_child(_btn_review)
	_btn_undo = _small_button("Undo", "Put these files back the way they were before")
	_btn_undo.pressed.connect(func(): undo_requested.emit(cp_id))
	h.add_child(_btn_undo)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 0)
	_list.visible = false
	v.add_child(_list)
	apply_style()

func _small_button(text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	return b

func apply_style() -> void:
	add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.surface(), AiCopilotPalette.border(), 8, 6, 3))
	_header.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	_header.add_theme_color_override("font_hover_color", AiCopilotPalette.text())
	var ic := AiCopilotPalette.icon("Edit")
	if ic:
		_header.icon = ic
		_header.add_theme_constant_override("icon_max_width", AiCopilotUI.scale(14))
	var ui := AiCopilotPalette.icon("UndoRedo")
	if ui:
		_btn_undo.icon = ui
		_btn_undo.add_theme_constant_override("icon_max_width", AiCopilotUI.scale(14))

func refresh() -> void:
	if _header == null or cp_id == "":
		return
	var s := AiCopilotCheckpoints.summary(cp_id)
	var files: Array = s["files"]
	var settings: Array = s["settings"]
	for c in _list.get_children():
		c.queue_free()
	if bool(s["reverted"]):
		var m := AiCopilotCheckpoints.get_manifest(cp_id)
		var n := (m.get("order", []) as Array).size() + (m.get("settings", {}) as Dictionary).size()
		_header.text = "Changes undone (%d %s)" % [n, "item" if n == 1 else "items"]
		_header.disabled = true
		_btn_review.visible = false
		_btn_undo.visible = false
		_list.visible = false
		return
	if files.is_empty() and settings.is_empty():
		visible = false
		return
	visible = true
	_header.disabled = false
	var parts := PackedStringArray()
	if files.size() > 0:
		parts.append("%d file%s changed" % [files.size(), "" if files.size() == 1 else "s"])
	if settings.size() > 0:
		parts.append("%d setting%s" % [settings.size(), "" if settings.size() == 1 else "s"])
	_header.text = "%s %s" % [", ".join(parts), "▾" if _expanded else "▸"]
	var tip := PackedStringArray()
	for f in files:
		tip.append("%s  %s" % [_mark(String(f["change"])), String(f["path"]).trim_prefix("res://")])
	for k in settings:
		tip.append("⚙  " + String(k))
	_header.tooltip_text = "\n".join(tip)
	_btn_review.visible = files.size() > 0
	_btn_undo.visible = true
	_list.visible = _expanded
	if not _expanded:
		return
	for f in files:
		var b := Button.new()
		b.flat = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.focus_mode = Control.FOCUS_NONE
		b.text = "%s  %s" % [_mark(String(f["change"])), String(f["path"]).trim_prefix("res://")]
		b.tooltip_text = "%s — click to open" % String(f["change"]).capitalize()
		b.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
		b.add_theme_color_override("font_color", _color(String(f["change"])))
		var path := String(f["path"])
		b.disabled = String(f["change"]) == "deleted"
		b.pressed.connect(func(): AiCopilotEditorTools.open_resource_at(path, 0, true))
		_list.add_child(b)
	for k in settings:
		var l := Label.new()
		l.text = "⚙  " + String(k)
		l.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
		l.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
		_list.add_child(l)

static func _mark(change: String) -> String:
	match change:
		"created": return "+"
		"deleted": return "−"
	return "~"

static func _color(change: String) -> Color:
	match change:
		"created": return AiCopilotPalette.success()
		"deleted": return AiCopilotPalette.error()
	return AiCopilotPalette.text_dim()
