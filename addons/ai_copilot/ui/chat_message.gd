@tool
class_name AiCopilotChatMessage
extends MarginContainer

# One entry in the chat: a user message, an assistant turn (text, reasoning and
# tool activity), an error card, a notice, or a summary divider.

# "retry", "settings", "copy"
signal action_requested(action: String)

const SPIN := ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

var _role := ""
var _built := false
var _master: VBoxContainer
var _status: Label
var _body: VBoxContainer
var _stream_rich: RichTextLabel
var _stream_raw := ""
var _final_raw := ""
var _stream_dirty := false
var _reason_box: VBoxContainer
var _reason_btn: Button
var _reason_rich: RichTextLabel
var _reason_raw := ""
var _reason_started := 0
var _tools: VBoxContainer
var _rows := {}
var _busy := false
var _spin_i := 0
var _spin_t := 0.0
var _render_t := 0.0
var _status_text := ""

func set_role(r: String) -> void:
	_role = r
	if is_inside_tree() and not _built:
		_build()

func get_role() -> String:
	return _role

func _ready() -> void:
	if not _built:
		_build()

func _build() -> void:
	_built = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("margin_left", AiCopilotUI.scale(10))
	add_theme_constant_override("margin_right", AiCopilotUI.scale(10))
	match _role:
		"user":
			_build_user()
		"error":
			_build_card(AiCopilotPalette.error())
		"notice":
			_build_notice()
		"summary":
			_build_notice()
		_:
			_build_assistant()

func _build_user() -> void:
	var outer := HBoxContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(outer)
	var lead := Control.new()
	lead.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lead.size_flags_stretch_ratio = 0.18
	outer.add_child(lead)
	var bubble := PanelContainer.new()
	bubble.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bubble.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.user_bubble(), AiCopilotPalette.user_border(), 10, 12, 8))
	outer.add_child(bubble)
	_master = VBoxContainer.new()
	_master.add_theme_constant_override("separation", AiCopilotUI.scale(4))
	bubble.add_child(_master)
	_body = VBoxContainer.new()
	_master.add_child(_body)

func _build_assistant() -> void:
	_master = VBoxContainer.new()
	_master.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_master.add_theme_constant_override("separation", AiCopilotUI.scale(6))
	add_child(_master)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	_status.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	_status.visible = false
	_master.add_child(_status)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", AiCopilotUI.scale(6))
	_master.add_child(_body)
	_tools = VBoxContainer.new()
	_tools.add_theme_constant_override("separation", AiCopilotUI.scale(3))
	_master.add_child(_tools)

func _build_card(color: Color) -> void:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", AiCopilotPalette.box(Color(color, 0.10), Color(color, 0.7), 8, 12, 10))
	add_child(card)
	_master = VBoxContainer.new()
	_master.add_theme_constant_override("separation", AiCopilotUI.scale(8))
	card.add_child(_master)
	_body = VBoxContainer.new()
	_master.add_child(_body)

func _build_notice() -> void:
	_master = VBoxContainer.new()
	_master.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_master)
	_body = VBoxContainer.new()
	_master.add_child(_body)

# ------------------------------------------------------------------ text

func _make_rich(dim: bool = false) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.selection_enabled = true
	r.context_menu_enabled = true
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var fs := AiCopilotUI.fs_small() if dim else AiCopilotUI.fs_body()
	for k in ["normal_font_size", "bold_font_size", "italics_font_size", "bold_italics_font_size"]:
		r.add_theme_font_size_override(k, fs)
	r.add_theme_font_size_override("mono_font_size", AiCopilotUI.fs_mono())
	var mono := AiCopilotPalette.code_font()
	if mono:
		r.add_theme_font_override("mono_font", mono)
	r.add_theme_color_override("default_color", AiCopilotPalette.text_dim() if dim else AiCopilotPalette.text())
	# The editor theme gives RichTextLabel a dark panel and a focus frame,
	# which nest awkwardly inside bubbles and cards.
	var none := StyleBoxEmpty.new()
	r.add_theme_stylebox_override("normal", none)
	r.add_theme_stylebox_override("focus", none)
	r.meta_clicked.connect(_on_meta)
	return r

func _on_meta(meta) -> void:
	var s := str(meta)
	if s.begins_with("res://"):
		var path := s
		var line := 0
		var m := RegEx.create_from_string(":(\\d+)$").search(s)
		if m:
			line = int(m.get_string(1))
			path = s.substr(0, m.get_start())
		if FileAccess.file_exists(path):
			AiCopilotEditorTools.open_resource_at(path, line, true)
			if Engine.is_editor_hint():
				EditorInterface.select_file(path)
	elif s.begins_with("http://") or s.begins_with("https://"):
		OS.shell_open(s)

# Live streaming: re-rendered at most ~20×/s.
func append_text(t: String) -> void:
	if not _built:
		_build()
	if _stream_rich == null:
		_stream_rich = _make_rich()
		_body.add_child(_stream_rich)
	_stream_raw += t
	_stream_dirty = true
	_collapse_reasoning()
	set_process(true)

func reset_stream() -> void:
	_stream_raw = ""
	if _stream_rich:
		_stream_rich.text = ""

func get_text() -> String:
	return _final_raw if _final_raw != "" else _stream_raw

func has_content() -> bool:
	return get_text().strip_edges() != "" or _reason_raw.strip_edges() != "" or not _rows.is_empty()

func append_reasoning(t: String) -> void:
	if not _built:
		_build()
	if _reason_box == null:
		_reason_started = Time.get_ticks_msec()
		_reason_box = VBoxContainer.new()
		_reason_btn = Button.new()
		_reason_btn.flat = true
		_reason_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_reason_btn.focus_mode = Control.FOCUS_NONE
		_reason_btn.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
		_reason_btn.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
		_reason_btn.text = "▾ Thinking…"
		_reason_box.add_child(_reason_btn)
		_reason_rich = _make_rich(true)
		_reason_box.add_child(_reason_rich)
		_reason_btn.pressed.connect(func():
			_reason_rich.visible = not _reason_rich.visible
			_reason_btn.text = ("▾ " if _reason_rich.visible else "▸ ") + _reason_btn.text.substr(2))
		_master.add_child(_reason_box)
		_master.move_child(_reason_box, _body.get_index())
	_reason_raw += t
	# Show only the tail while streaming; the full text when expanded later.
	_reason_rich.text = AiCopilotMDToBBCode._escape_bb(_reason_raw.right(1500))

func _collapse_reasoning() -> void:
	if _reason_box == null or not _reason_rich.visible or _reason_btn.text.begins_with("▸"):
		return
	var secs := maxi(1, int((Time.get_ticks_msec() - _reason_started) / 1000.0))
	_reason_rich.visible = false
	_reason_rich.text = AiCopilotMDToBBCode._escape_bb(_reason_raw)
	_reason_btn.text = "▸ Thought for %ds" % secs if _reason_started > 0 else "▸ Reasoning"

func set_reasoning(t: String) -> void:
	if t.strip_edges() == "":
		return
	append_reasoning(t)
	_reason_started = 0
	_collapse_reasoning()

# Final render: markdown with real code blocks.
func set_text(raw: String) -> void:
	if not _built:
		_build()
	_final_raw = raw
	_stream_raw = raw
	_stream_dirty = false
	for c in _body.get_children():
		c.queue_free()
	_stream_rich = null
	_collapse_reasoning()
	if _role == "user":
		var r := _make_rich()
		r.text = AiCopilotMDToBBCode._escape_bb(raw)
		_body.add_child(r)
		return
	for seg in AiCopilotMDToBBCode.convert_segments(raw):
		if seg.type == "code":
			_body.add_child(_make_code_block(seg))
		else:
			var r := _make_rich()
			r.text = seg.bbcode
			_body.add_child(r)

func set_queued(on: bool) -> void:
	if _master == null:
		return
	var tag: Label = _master.get_node_or_null("Queued")
	if on and tag == null:
		tag = Label.new()
		tag.name = "Queued"
		tag.text = "queued — sent when the current step finishes"
		tag.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
		tag.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
		_master.add_child(tag)
	elif not on and tag:
		tag.queue_free()

func _make_code_block(seg: Dictionary) -> Control:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.code_bg(), AiCopilotPalette.border(), 6, 8, 4))
	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 2)
	card.add_child(cv)
	var top := HBoxContainer.new()
	var lang := Label.new()
	var lang_name := String(seg.lang).strip_edges()
	lang.text = lang_name if lang_name != "" else "code"
	lang.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	lang.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	lang.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(lang)
	var copy := Button.new()
	copy.text = "Copy"
	copy.flat = true
	copy.focus_mode = Control.FOCUS_NONE
	copy.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	var code_text: String = seg.code
	copy.pressed.connect(func():
		DisplayServer.clipboard_set(code_text)
		copy.text = "Copied"
		get_tree().create_timer(1.2).timeout.connect(func():
			if is_instance_valid(copy):
				copy.text = "Copy"))
	top.add_child(copy)
	cv.add_child(top)
	var ce := CodeEdit.new()
	ce.text = code_text
	ce.editable = false
	ce.context_menu_enabled = true
	ce.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ce.scroll_fit_content_height = true
	# Wrapping breaks identifiers mid-word in a narrow dock; scroll sideways
	# instead (Shift+wheel), like code blocks everywhere else.
	ce.wrap_mode = TextEdit.LINE_WRAPPING_NONE
	ce.scroll_past_end_of_file = false
	ce.add_theme_font_size_override("font_size", AiCopilotUI.fs_mono())
	var mono := AiCopilotPalette.code_font()
	if mono:
		ce.add_theme_font_override("font", mono)
	var clear := StyleBoxEmpty.new()
	ce.add_theme_stylebox_override("normal", clear)
	ce.add_theme_stylebox_override("focus", clear)
	ce.add_theme_stylebox_override("read_only", clear)
	ce.add_theme_color_override("font_readonly_color", AiCopilotPalette.text())
	var lines := code_text.count("\n") + 1
	if lines > 24:
		ce.scroll_fit_content_height = false
		ce.custom_minimum_size.y = AiCopilotUI.scale(360)
	if lang_name == "" or lang_name.to_lower() in ["gdscript", "gd", "godot"]:
		ce.syntax_highlighter = AiCopilotPalette.gdscript_highlighter()
	cv.add_child(ce)
	# A horizontal scrollbar is drawn over the last line; make room for it.
	var hs := ce.get_h_scroll_bar()
	if hs and ce.scroll_fit_content_height:
		hs.visibility_changed.connect(func():
			if is_instance_valid(ce):
				ce.custom_minimum_size.y = (ce.get_minimum_size().y + hs.get_combined_minimum_size().y + AiCopilotUI.scale(2)) if hs.visible else 0.0)
	return card

# ------------------------------------------------------------------ status

func set_busy(on: bool, text: String = "") -> void:
	if not _built:
		_build()
	_busy = on
	_status_text = text
	if _status:
		_status.visible = on
		_status.text = "%s %s" % [SPIN[_spin_i], text if text != "" else "Thinking…"]
	set_process(on or _stream_dirty)

func _process(delta: float) -> void:
	if _busy and _status:
		_spin_t += delta
		if _spin_t >= 0.09:
			_spin_t = 0.0
			_spin_i = (_spin_i + 1) % SPIN.size()
			_status.text = "%s %s" % [SPIN[_spin_i], _status_text if _status_text != "" else "Thinking…"]
	for id in _rows:
		var row: Dictionary = _rows[id]
		if row["running"]:
			(row["state"] as Label).text = SPIN[_spin_i]
	if _stream_dirty:
		_render_t += delta
		if _render_t >= 0.05:
			_render_t = 0.0
			_stream_dirty = false
			if _stream_rich:
				_stream_rich.text = AiCopilotMDToBBCode.render_stream(_stream_raw)
	if not _busy and not _stream_dirty and not _any_running():
		set_process(false)

func _any_running() -> bool:
	for id in _rows:
		if _rows[id]["running"]:
			return true
	return false

# ------------------------------------------------------------------ tools

func add_tool_row(call: AiCopilotLLMTypes.ToolCall, running: bool = true) -> void:
	if not _built:
		_build()
	if _tools == null or _rows.has(call.id):
		return
	var pill := PanelContainer.new()
	pill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pill.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.surface(), AiCopilotPalette.border(), 6, 8, 4))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", AiCopilotUI.scale(4))
	pill.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", AiCopilotUI.scale(6))
	head.mouse_filter = Control.MOUSE_FILTER_STOP
	head.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	col.add_child(head)
	var state := Label.new()
	state.text = SPIN[0] if running else "•"
	state.custom_minimum_size.x = AiCopilotUI.scale(14)
	state.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	state.add_theme_color_override("font_color", AiCopilotPalette.warning())
	head.add_child(state)
	var ic := AiCopilotPalette.icon(AiCopilotToolSummary.icon_name(call))
	if ic:
		var tr := TextureRect.new()
		tr.texture = ic
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.custom_minimum_size = Vector2(AiCopilotUI.scale(16), AiCopilotUI.scale(16))
		tr.modulate = Color(1, 1, 1, 0.85)
		head.add_child(tr)
	var title := Label.new()
	title.text = AiCopilotToolSummary.describe(call, false)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.clip_text = true
	title.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	title.add_theme_color_override("font_color", AiCopilotPalette.text())
	title.tooltip_text = call.name
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	head.add_child(title)
	var hint := Label.new()
	hint.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	hint.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	head.add_child(hint)
	var chevron := Label.new()
	chevron.text = "▸"
	chevron.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	chevron.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	head.add_child(chevron)
	var details := VBoxContainer.new()
	details.visible = false
	details.add_theme_constant_override("separation", AiCopilotUI.scale(4))
	col.add_child(details)
	head.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			details.visible = not details.visible
			chevron.text = "▾" if details.visible else "▸"
			if details.visible and details.get_child_count() == 0:
				_fill_details(call.id))
	_tools.add_child(pill)
	_rows[call.id] = {"call": call, "pill": pill, "state": state, "title": title, "hint": hint, "details": details, "result": null, "running": running}
	if running:
		set_process(true)

func set_tool_result(call: AiCopilotLLMTypes.ToolCall, result: AiCopilotLLMTypes.ToolResult) -> void:
	if not _rows.has(call.id):
		add_tool_row(call, false)
	var row: Dictionary = _rows[call.id]
	row["running"] = false
	row["result"] = result
	var state: Label = row["state"]
	var warn := bool(result.data.get("warn", false))
	if result.is_error:
		state.text = "✕"
		state.add_theme_color_override("font_color", AiCopilotPalette.error())
	elif warn:
		state.text = "!"
		state.add_theme_color_override("font_color", AiCopilotPalette.warning())
	else:
		state.text = "✓"
		state.add_theme_color_override("font_color", AiCopilotPalette.success())
	(row["title"] as Label).text = AiCopilotToolSummary.describe(call, not result.is_error)
	var hint := AiCopilotToolSummary.result_hint(call, result)
	var hint_lbl: Label = row["hint"]
	hint_lbl.tooltip_text = hint
	if result.is_error:
		# The reason goes on its own wrapped line: a long one in the header
		# would force the whole dock wider.
		hint_lbl.add_theme_color_override("font_color", AiCopilotPalette.error())
		if call.name == "check_scripts" and result.content.begins_with("Errors found"):
			var n := result.content.strip_edges().split("\n", false).size() - 1
			hint_lbl.text = "%d error%s" % [n, "" if n == 1 else "s"]
			_refresh_details(row)
			return
		hint_lbl.text = "rejected" if result.content.contains("user rejected") else "failed"
		var why := Label.new()
		why.text = hint
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		why.custom_minimum_size.x = AiCopilotUI.scale(60)
		why.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
		why.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
		var col: Node = (row["details"] as Control).get_parent()
		col.add_child(why)
		col.move_child(why, 1)
	else:
		hint_lbl.text = hint if hint.length() <= 24 else hint.left(23) + "…"
	_refresh_details(row)

func _refresh_details(row: Dictionary) -> void:
	var details: VBoxContainer = row["details"]
	if details.visible:
		for c in details.get_children():
			c.queue_free()
		_fill_details((row["call"] as AiCopilotLLMTypes.ToolCall).id)

# Insert an approval card under the row of the call it belongs to.
func add_approval_card(call: AiCopilotLLMTypes.ToolCall, card: Control) -> void:
	if not _rows.has(call.id):
		add_tool_row(call, false)
	var pill: Control = _rows[call.id]["pill"]
	_tools.add_child(card)
	_tools.move_child(card, pill.get_index() + 1)
	(_rows[call.id]["state"] as Label).text = "?"

func _fill_details(id: String) -> void:
	var row: Dictionary = _rows[id]
	var call: AiCopilotLLMTypes.ToolCall = row["call"]
	var details: VBoxContainer = row["details"]
	var result: AiCopilotLLMTypes.ToolResult = row["result"]
	var args := call.arguments()
	# File edits: a diff is the most useful detail.
	if result != null and result.data.has("new") and result.data.has("old"):
		var rows := AiCopilotDiff.lines(String(result.data["old"]), String(result.data["new"]))
		if not rows.is_empty():
			details.add_child(AiCopilotDiff.make_view(rows, 120, 320))
		var path := String(result.data.get("path", ""))
		if path != "" and FileAccess.file_exists(path):
			var open := Button.new()
			open.text = "Open %s" % path.get_file()
			open.flat = true
			open.focus_mode = Control.FOCUS_NONE
			open.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
			open.pressed.connect(func(): AiCopilotEditorTools.open_resource_at(path, int(result.data.get("line", 0)), true))
			details.add_child(open)
	elif not args.is_empty() and call.name != "todowrite":
		details.add_child(_mono_label(_pretty_args(args), AiCopilotPalette.text_dim()))
	var text := result.content if result != null else "Running…"
	if result != null and result.data.has("new"):
		text = text.get_slice("\n", 0) if not bool(result.data.get("warn", false)) else text
	if text.strip_edges() != "":
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var lbl := _mono_label(text.left(20000), AiCopilotPalette.error() if (result and result.is_error) else AiCopilotPalette.text())
		scroll.add_child(lbl)
		details.add_child(scroll)
		var cap := AiCopilotUI.scale(260)
		lbl.resized.connect(func(): scroll.custom_minimum_size.y = mini(int(lbl.get_combined_minimum_size().y), cap))

func _mono_label(text: String, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	l.add_theme_color_override("font_color", color)
	var mono := AiCopilotPalette.code_font()
	if mono:
		l.add_theme_font_override("font", mono)
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l

static func _pretty_args(args: Dictionary) -> String:
	var out := PackedStringArray()
	for k in args:
		var v = args[k]
		var s: String = v if v is String else JSON.stringify(v)
		if s.length() > 600:
			s = s.left(600) + "…"
		out.append("%s: %s" % [k, s])
	return "\n".join(out)

# ------------------------------------------------------------------ cards

func set_error(message: String, kind: String) -> void:
	if not _built:
		_build()
	var title := Label.new()
	title.text = _error_title(kind)
	title.add_theme_color_override("font_color", AiCopilotPalette.error())
	title.add_theme_font_size_override("font_size", AiCopilotUI.fs_body())
	_body.add_child(title)
	var r := _make_rich()
	r.text = AiCopilotMDToBBCode._inline_format(message)
	_body.add_child(r)
	# Wraps onto a second line in a narrow dock instead of widening it.
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", AiCopilotUI.scale(8))
	actions.add_theme_constant_override("v_separation", AiCopilotUI.scale(6))
	if kind != "setup":
		actions.add_child(_action_button("Retry", "retry", "Reload"))
	if kind in ["setup", "auth", "not_found", "tools_unsupported", "billing", "bad_request", "network", "context"]:
		actions.add_child(_action_button("Open Settings", "settings", "Tools"))
	if kind in ["network", "server", "timeout", "bad_request", "empty"]:
		actions.add_child(_action_button("View log", "log", "FileList"))
	_master.add_child(actions)

static func _error_title(kind: String) -> String:
	match kind:
		"setup": return "Finish setup to start"
		"auth": return "The provider rejected your API key"
		"not_found": return "Model or endpoint not found"
		"billing": return "Out of credits / quota"
		"rate_limit": return "Rate limited"
		"network": return "Couldn't reach the provider"
		"timeout": return "The provider didn't respond in time"
		"server": return "The provider had a server error"
		"tools_unsupported": return "This model can't use tools"
		"context": return "The conversation is too long for this model"
		"empty": return "The model didn't answer"
	return "Something went wrong"

func _action_button(text: String, act: String, icon_name: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	var ic := AiCopilotPalette.icon(icon_name)
	if ic:
		b.icon = ic
	b.pressed.connect(func(): action_requested.emit(act))
	return b

func set_notice(text: String) -> void:
	if not _built:
		_build()
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	l.add_theme_color_override("font_color", AiCopilotPalette.warning() if text.begins_with("⚠") else AiCopilotPalette.text_faint())
	_body.add_child(l)

func set_summary(text: String) -> void:
	if not _built:
		_build()
	var b := Button.new()
	b.flat = true
	b.text = "▸ Earlier messages were summarized"
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	b.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	_body.add_child(b)
	var r := _make_rich(true)
	r.text = AiCopilotMDToBBCode.render_stream(text)
	r.visible = false
	_body.add_child(r)
	b.pressed.connect(func():
		r.visible = not r.visible
		b.text = ("▾ " if r.visible else "▸ ") + b.text.substr(2))

# Thumbnails of images attached to a user message.
func add_images(images: Array) -> void:
	if not _built:
		_build()
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", AiCopilotUI.scale(6))
	for img in images:
		if not (img is Image):
			continue
		var tr := TextureRect.new()
		tr.texture = ImageTexture.create_from_image(img)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
		var w := float(AiCopilotUI.scale(150))
		tr.custom_minimum_size = Vector2(w, w * float(img.get_height()) / maxf(1.0, float(img.get_width())))
		flow.add_child(tr)
	_master.add_child(flow)
