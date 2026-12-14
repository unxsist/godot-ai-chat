@tool
class_name AiCopilotDiffDialog
extends AcceptDialog

func _ready() -> void:
	title = "Proposed change"
	ok_button_text = "Close"

func show_diff(path: String, old_text: String, new_text: String) -> void:
	title = "Proposed change — %s" % path
	var box := HBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.add_theme_constant_override("separation", AiCopilotUI.scale(10))
	add_child(box)
	var left := _pane("Current", old_text, AiCopilotPalette.error())
	var right := _pane("Proposed", new_text, AiCopilotPalette.success())
	box.add_child(left[0])
	box.add_child(right[0])
	# Highlight changed lines and keep both sides scrolled together.
	var rows := AiCopilotDiff.lines(old_text, new_text, 0)
	var a: CodeEdit = left[1]
	var b: CodeEdit = right[1]
	for r in rows:
		if r["kind"] == "del" and int(r["old_no"]) > 0:
			a.set_line_background_color(int(r["old_no"]) - 1, Color(AiCopilotPalette.error(), 0.18))
		elif r["kind"] == "add" and int(r["new_no"]) > 0:
			b.set_line_background_color(int(r["new_no"]) - 1, Color(AiCopilotPalette.success(), 0.18))
	for r in rows:
		if r["kind"] == "add":
			b.set_line_as_first_visible(maxi(0, int(r["new_no"]) - 4))
			break
		if r["kind"] == "del":
			a.set_line_as_first_visible(maxi(0, int(r["old_no"]) - 4))
			break

func _pane(heading: String, text: String, accent: Color) -> Array:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var lbl := Label.new()
	lbl.text = heading
	lbl.add_theme_color_override("font_color", accent)
	v.add_child(lbl)
	var ce := CodeEdit.new()
	ce.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ce.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ce.editable = false
	ce.text = text
	ce.gutters_draw_line_numbers = true
	ce.add_theme_font_size_override("font_size", AiCopilotUI.fs_mono())
	var mono := AiCopilotPalette.code_font()
	if mono:
		ce.add_theme_font_override("font", mono)
	ce.syntax_highlighter = AiCopilotPalette.gdscript_highlighter()
	v.add_child(ce)
	return [v, ce]
