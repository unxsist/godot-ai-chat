@tool
class_name AiCopilotToolView
extends MarginContainer

# Approval card shown for a change the agent wants to make in "Ask" mode.

signal accept(call: AiCopilotLLMTypes.ToolCall)
signal reject(call: AiCopilotLLMTypes.ToolCall)
signal rejected_with_feedback(call: AiCopilotLLMTypes.ToolCall, feedback: String)
signal accept_all(call: AiCopilotLLMTypes.ToolCall)

var _call: AiCopilotLLMTypes.ToolCall
var _built := false
var _card: PanelContainer
var _title: Label
var _preview: VBoxContainer
var _actions: HFlowContainer
var _feedback: LineEdit
var _reject_btn: Button
var _decided := false
var _old_text := ""
var _new_text := ""

func _ready() -> void:
	if not _built:
		_build()
	_refresh()

func set_call(call: AiCopilotLLMTypes.ToolCall, _approve_mode: bool = true) -> void:
	_call = call
	if not _built:
		_build()
	_refresh()

func _build() -> void:
	_built = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_card = PanelContainer.new()
	_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_card.add_theme_stylebox_override("panel", AiCopilotPalette.box(Color(AiCopilotPalette.warning(), 0.07), AiCopilotPalette.warning(), 8, 10, 8))
	add_child(_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", AiCopilotUI.scale(6))
	_card.add_child(v)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	_title.add_theme_color_override("font_color", AiCopilotPalette.warning())
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_title)
	_preview = VBoxContainer.new()
	_preview.add_theme_constant_override("separation", AiCopilotUI.scale(4))
	v.add_child(_preview)
	_feedback = LineEdit.new()
	_feedback.placeholder_text = "What should it do instead? (optional, Enter to send)"
	_feedback.visible = false
	_feedback.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	_feedback.text_submitted.connect(func(_t): _do_reject())
	v.add_child(_feedback)
	_actions = HFlowContainer.new()
	_actions.add_theme_constant_override("h_separation", AiCopilotUI.scale(6))
	_actions.add_theme_constant_override("v_separation", AiCopilotUI.scale(6))
	v.add_child(_actions)
	var ok := _button("Approve", "ImportCheck")
	ok.tooltip_text = "Let the agent make this change."
	ok.pressed.connect(_do_accept)
	_actions.add_child(ok)
	var all := _button("Approve all", "")
	all.tooltip_text = "Approve this and every other change until the agent finishes this request."
	all.pressed.connect(_do_accept_all)
	_actions.add_child(all)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_actions.add_child(spacer)
	_reject_btn = _button("Reject", "")
	_reject_btn.tooltip_text = "Don't make this change. Click once to add feedback, again to reject."
	_reject_btn.pressed.connect(func():
		if not _feedback.visible:
			_feedback.visible = true
			_feedback.grab_focus()
			_reject_btn.text = "Reject now"
		else:
			_do_reject())
	_actions.add_child(_reject_btn)

func _button(text: String, icon_name: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	if icon_name != "":
		var ic := AiCopilotPalette.icon(icon_name)
		if ic:
			b.icon = ic
	return b

func _refresh() -> void:
	if _call == null or not _built:
		return
	_title.text = "Allow: %s?" % AiCopilotToolSummary.describe(_call, false)
	for c in _preview.get_children():
		c.queue_free()
	var args := _call.arguments()
	match _call.name:
		"write_file", "edit_file":
			_build_file_preview(args)
		"delete_file":
			_preview.add_child(_note("This file will be deleted: %s" % args.get("path", "")))
		"run_command":
			_preview.add_child(_mono(String(args.get("command", ""))))
			_preview.add_child(_note("Runs in the project folder."))
		_:
			var t := AiCopilotChatMessage._pretty_args(args)
			if t.strip_edges() != "":
				_preview.add_child(_mono(t))

func _build_file_preview(args: Dictionary) -> void:
	var path := AiCopilotToolPath.canonicalize_in_res(String(args.get("path", "")))
	_old_text = AiCopilotFSTools.read_text(path) if path != "" and FileAccess.file_exists(path) else ""
	if _call.name == "write_file":
		_new_text = AiCopilotLLMTypes.s(args.get("content", ""))
	else:
		var m := AiCopilotFSTools.find_match(_old_text, AiCopilotLLMTypes.s(args.get("old_string", "")).replace("\r\n", "\n"), AiCopilotLLMTypes.s(args.get("new_string", "")).replace("\r\n", "\n"))
		if m.is_empty():
			_preview.add_child(_note("The text to replace wasn't found in the file, so this edit will fail and the agent will retry."))
			_new_text = _old_text
			return
		if bool(args.get("replace_all", false)):
			_new_text = _old_text.replace(m["old"], m["new"])
		else:
			_new_text = AiCopilotFSTools._replace_first(_old_text, m["old"], m["new"])
	var rows := AiCopilotDiff.lines(_old_text, _new_text)
	var st := AiCopilotDiff.stats(rows)
	var head := HBoxContainer.new()
	var info := Label.new()
	info.text = "%s  %s" % [("new file" if _old_text == "" and not FileAccess.file_exists(path) else "+%d −%d" % [st.x, st.y]), path]
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.clip_text = true
	info.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	info.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	head.add_child(info)
	var expand := Button.new()
	expand.text = "Side by side"
	expand.flat = true
	expand.focus_mode = Control.FOCUS_NONE
	expand.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	expand.pressed.connect(func(): _open_diff_dialog(path))
	head.add_child(expand)
	_preview.add_child(head)
	if not rows.is_empty():
		_preview.add_child(AiCopilotDiff.make_view(rows, 80, 260))

func _open_diff_dialog(path: String) -> void:
	var dlg: AiCopilotDiffDialog = preload("res://addons/ai_copilot/ui/diff_dialog.tscn").instantiate()
	add_child(dlg)
	dlg.show_diff(path, _old_text, _new_text)
	dlg.close_requested.connect(dlg.queue_free)
	dlg.confirmed.connect(dlg.queue_free)
	dlg.popup_centered_ratio(0.75)

func _note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	l.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	return l

func _mono(text: String) -> Control:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.code_bg(), Color(0, 0, 0, 0), 6, 8, 6))
	var l := Label.new()
	l.text = text.left(4000)
	l.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	l.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	l.add_theme_color_override("font_color", AiCopilotPalette.text())
	var mono := AiCopilotPalette.code_font()
	if mono:
		l.add_theme_font_override("font", mono)
	p.add_child(l)
	return p

func _do_accept() -> void:
	if _decided: return
	accept.emit(_call)
	_lock("Approved", AiCopilotPalette.success())

func _do_accept_all() -> void:
	if _decided: return
	accept_all.emit(_call)
	_lock("Approved (and the rest of this request)", AiCopilotPalette.success())

func _do_reject() -> void:
	if _decided: return
	var fb := _feedback.text.strip_edges()
	rejected_with_feedback.emit(_call, fb)
	reject.emit(_call)
	_lock("Rejected" + ((": " + fb) if fb != "" else ""), AiCopilotPalette.error())

# Called when the agent stops while waiting.
func cancel() -> void:
	if _decided: return
	_lock("Not run (stopped)", AiCopilotPalette.text_faint())

func is_decided() -> bool:
	return _decided

func _lock(verdict: String, color: Color) -> void:
	_decided = true
	_actions.visible = false
	_feedback.visible = false
	_preview.visible = false
	_title.text = "%s — %s" % [verdict, AiCopilotToolSummary.describe(_call, false)]
	_title.add_theme_color_override("font_color", color)
	_card.add_theme_stylebox_override("panel", AiCopilotPalette.box(Color(0, 0, 0, 0), AiCopilotPalette.border(), 8, 10, 4))
