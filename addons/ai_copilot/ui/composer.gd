@tool
class_name AiCopilotComposer
extends PanelContainer

signal send(text: String)
signal stop_requested()

# Slash commands offered by the autocomplete: [{name, desc, args}] (set by the panel).
var commands: Array = []

const MIN_LINES := 2
const MAX_LINES := 12

var _edit: TextEdit
var _btn_send: Button
var _btn_stop: Button
var _hint: Label
var _busy := false
var _last_sent := ""
var _sent_history: PackedStringArray = []
var _history_pos := -1
# What recall put in the box; once the user edits it, Up/Down stop recalling.
var _recalled := ""
var _suggest: PanelContainer
var _suggest_list: ItemList
var _suggest_kind := ""   # "cmd" | "file" | ""
var _suggest_from := 0    # column where the token being completed starts
var _suggest_items: Array = []
var _files_cache: PackedStringArray = []
var _files_cache_ms := -100000
const MAX_SUGGEST := 8
# Images pasted (Ctrl+V) or dropped into the message box.
var _attachments: Array = []
var _attach_row: HFlowContainer
const MAX_IMAGE_SIDE := 1568

func _ready() -> void:
	if _edit != null:
		return
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", AiCopilotUI.scale(4))
	add_child(v)
	_suggest = PanelContainer.new()
	_suggest.visible = false
	v.add_child(_suggest)
	_suggest_list = ItemList.new()
	_suggest_list.auto_height = true
	_suggest_list.focus_mode = Control.FOCUS_NONE
	_suggest_list.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	_suggest_list.item_clicked.connect(func(i, _pos, _btn):
		_suggest_list.select(i)
		_accept_suggestion(false))
	_suggest.add_child(_suggest_list)
	_attach_row = HFlowContainer.new()
	_attach_row.visible = false
	_attach_row.add_theme_constant_override("h_separation", AiCopilotUI.scale(6))
	v.add_child(_attach_row)
	_edit = TextEdit.new()
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_edit.placeholder_text = "Ask AI Copilot to build, fix or explain something…"
	_edit.add_theme_font_size_override("font_size", AiCopilotUI.fs_body())
	_edit.gui_input.connect(_on_edit_input)
	_edit.text_changed.connect(_on_text_changed)
	_edit.caret_changed.connect(_update_suggestions)
	v.add_child(_edit)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", AiCopilotUI.scale(6))
	v.add_child(row)
	_hint = Label.new()
	_hint.text = IDLE_HINT
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint.clip_text = true
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hint.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	row.add_child(_hint)
	_btn_stop = Button.new()
	_btn_stop.text = "Stop"
	_btn_stop.visible = false
	_btn_stop.focus_mode = Control.FOCUS_NONE
	_btn_stop.tooltip_text = "Stop the agent (Esc)"
	_btn_stop.pressed.connect(func(): stop_requested.emit())
	row.add_child(_btn_stop)
	_btn_send = Button.new()
	_btn_send.text = "Send"
	_btn_send.focus_mode = Control.FOCUS_NONE
	_btn_send.disabled = true
	_btn_send.pressed.connect(_do_send)
	row.add_child(_btn_send)
	apply_style()
	_resize_edit()

# Colors and icons from the editor theme; called again when it changes.
func apply_style() -> void:
	if _edit == null:
		return
	add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.surface(), AiCopilotPalette.border(), 0, 8, 6, 0))
	_edit.add_theme_stylebox_override("normal", AiCopilotPalette.box(AiCopilotPalette.bg(), AiCopilotPalette.border(), 6, 8, 6))
	_edit.add_theme_stylebox_override("focus", AiCopilotPalette.box(Color(0, 0, 0, 0), AiCopilotPalette.accent(), 6, 8, 6))
	_hint.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	_btn_stop.add_theme_color_override("font_color", AiCopilotPalette.error())
	_btn_stop.icon = AiCopilotPalette.icon("Stop")
	_suggest.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.bg(), AiCopilotPalette.border(), 6, 2, 2))
	_suggest_list.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_suggest_list.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_suggest_list.add_theme_color_override("font_color", AiCopilotPalette.text())

const IDLE_HINT := "Enter to send · / for commands · @ to mention a file"

func _on_edit_input(ev: InputEvent) -> void:
	if not (ev is InputEventKey) or not ev.pressed:
		return
	var k := ev as InputEventKey
	if _suggest.visible and _suggest_list.item_count > 0:
		var sel := _selected_suggestion()
		match k.keycode:
			KEY_UP:
				_suggest_list.select(posmod(sel - 1, _suggest_list.item_count))
				_suggest_list.ensure_current_is_visible()
				_edit.accept_event()
				return
			KEY_DOWN:
				_suggest_list.select(posmod(sel + 1, _suggest_list.item_count))
				_suggest_list.ensure_current_is_visible()
				_edit.accept_event()
				return
			KEY_TAB:
				_accept_suggestion(false)
				_edit.accept_event()
				return
			KEY_ENTER, KEY_KP_ENTER:
				if not k.shift_pressed:
					_accept_suggestion(true)
					_edit.accept_event()
					return
			KEY_ESCAPE:
				_hide_suggestions()
				_edit.accept_event()
				return
	if k.keycode == KEY_V and (k.ctrl_pressed or k.meta_pressed) and not k.shift_pressed and DisplayServer.clipboard_has_image():
		var img := DisplayServer.clipboard_get_image()
		if img and not img.is_empty():
			add_image(img)
			_edit.accept_event()
			return
	if (k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER) and not k.shift_pressed and not k.alt_pressed and not k.ctrl_pressed:
		_do_send()
		_edit.accept_event()
	elif k.keycode == KEY_ESCAPE and _busy:
		stop_requested.emit()
		_edit.accept_event()
	elif k.keycode == KEY_UP and _sent_history.size() > 0 and _edit.get_caret_line() == 0 and (_edit.text == "" or _recalling()):
		# Recall earlier messages, like a shell.
		if not _recalling():
			_history_pos = -1
		_history_pos = _sent_history.size() - 1 if _history_pos == -1 else maxi(0, _history_pos - 1)
		_recall(_sent_history[_history_pos])
		_edit.accept_event()
	elif k.keycode == KEY_DOWN and _recalling() and _edit.get_caret_line() == _edit.get_line_count() - 1:
		_history_pos += 1
		if _history_pos >= _sent_history.size():
			_history_pos = -1
			_recall("")
		else:
			_recall(_sent_history[_history_pos])
		_edit.accept_event()

func _recalling() -> bool:
	return _history_pos != -1 and _edit.text == _recalled

func _recall(t: String) -> void:
	_recalled = t
	set_text(t)

func _on_text_changed() -> void:
	_btn_send.disabled = _edit.text.strip_edges() == "" and _attachments.is_empty()
	_btn_send.text = "Queue" if _busy else "Send"
	_resize_edit()
	_update_suggestions()

func _resize_edit() -> void:
	if _edit == null:
		return
	var lines := clampi(_edit.get_total_visible_line_count() if _edit.text != "" else MIN_LINES, MIN_LINES, MAX_LINES)
	var lh := _edit.get_line_height()
	if lh <= 0:
		lh = AiCopilotUI.fs_body() + AiCopilotUI.scale(6)
	_edit.custom_minimum_size.y = lines * lh + AiCopilotUI.scale(14)

func _do_send() -> void:
	var t := _edit.text.strip_edges()
	if t == "" and not _attachments.is_empty():
		t = "(see the attached image)"
	if t == "":
		return
	_last_sent = t
	if _sent_history.is_empty() or _sent_history[_sent_history.size() - 1] != t:
		_sent_history.append(t)
		if _sent_history.size() > 50:
			_sent_history = _sent_history.slice(_sent_history.size() - 50)
	_history_pos = -1
	_hide_suggestions()
	_edit.text = ""
	_on_text_changed()
	send.emit(t)
	_edit.grab_focus()

func set_busy(on: bool) -> void:
	_busy = on
	if _btn_stop == null:
		return
	_btn_stop.visible = on
	_hint.text = "Working… Esc to stop · messages you send now are queued" if on else IDLE_HINT
	_on_text_changed()

func set_text(t: String) -> void:
	_edit.text = t
	_edit.set_caret_line(_edit.get_line_count() - 1)
	_edit.set_caret_column(_edit.get_line(_edit.get_line_count() - 1).length())
	_on_text_changed()

func insert_text(t: String) -> void:
	if _edit.text != "" and not _edit.text.ends_with("\n") and not _edit.text.ends_with(" "):
		_edit.insert_text_at_caret(" ")
	_edit.insert_text_at_caret(t)
	_on_text_changed()

# Let files/nodes dragged from the editor be dropped into the message box.
func set_drop_handlers(can_drop: Callable, drop: Callable) -> void:
	set_drag_forwarding(Callable(), can_drop, drop)
	if _edit:
		_edit.set_drag_forwarding(Callable(), can_drop, drop)

func get_text() -> String:
	return _edit.text

func focus_input() -> void:
	if _edit:
		_edit.grab_focus()

# 1.0 compatibility
func set_send_enabled(enabled: bool) -> void:
	set_busy(not enabled)

# ------------------------------------------------------------ autocomplete

func _hide_suggestions() -> void:
	_suggest_kind = ""
	if _suggest:
		_suggest.visible = false

func _selected_suggestion() -> int:
	var sel := _suggest_list.get_selected_items()
	return sel[0] if sel.size() > 0 else 0

# Look at the word before the caret: "/cmd" at the start of the message, or
# "@path" anywhere, and offer completions.
func _update_suggestions() -> void:
	if _edit == null or _suggest == null:
		return
	var line := _edit.get_caret_line()
	var col := _edit.get_caret_column()
	var before := _edit.get_line(line).left(col)
	var start := before.length()
	while start > 0 and not (before[start - 1] in [" ", "\t"]):
		start -= 1
	var token := before.substr(start)
	_suggest_items.clear()
	if token.begins_with("/") and line == 0 and start == 0 and not commands.is_empty():
		_suggest_kind = "cmd"
		var q := token.to_lower()
		for c in commands:
			if String(c["name"]).begins_with(q):
				_suggest_items.append({"text": "%s  —  %s" % [c["name"], c["desc"]], "insert": String(c["name"]), "args": bool(c.get("args", false)), "icon": ""})
	elif token.begins_with("@") and not token.begins_with("@res://") or (token.begins_with("@res://") and not FileAccess.file_exists(token.substr(1))):
		_suggest_kind = "file"
		for p in _match_files(token.substr(1).trim_prefix("res://")):
			var dir := p.get_base_dir().trim_prefix("res://")
			_suggest_items.append({"text": "%s%s" % [p.get_file(), ("   " + dir) if dir != "" else ""], "insert": "@" + p, "icon": _file_icon(p)})
	else:
		_hide_suggestions()
		return
	_suggest_from = start
	if _suggest_items.is_empty():
		_hide_suggestions()
		return
	_suggest_list.clear()
	for it in _suggest_items:
		var idx := _suggest_list.add_item(String(it["text"]))
		if String(it["icon"]) != "":
			var ic := AiCopilotPalette.icon(String(it["icon"]))
			if ic:
				_suggest_list.set_item_icon(idx, ic)
	_suggest_list.select(0)
	# Long lists scroll instead of covering the whole chat.
	_suggest_list.auto_height = _suggest_items.size() <= MAX_SUGGEST
	if not _suggest_list.auto_height:
		var row_h := AiCopilotUI.fs_small() + AiCopilotUI.scale(7)
		_suggest_list.custom_minimum_size.y = row_h * MAX_SUGGEST
	else:
		_suggest_list.custom_minimum_size.y = 0
	_suggest.visible = true

func _accept_suggestion(from_enter: bool) -> void:
	if _suggest_items.is_empty():
		_hide_suggestions()
		return
	var it: Dictionary = _suggest_items[clampi(_selected_suggestion(), 0, _suggest_items.size() - 1)]
	var kind := _suggest_kind
	var line := _edit.get_caret_line()
	var col := _edit.get_caret_column()
	var text := _edit.get_line(line)
	var ins := String(it["insert"]) + " "
	_edit.set_line(line, text.left(_suggest_from) + ins + text.substr(col).lstrip(" "))
	_edit.set_caret_line(line)
	_edit.set_caret_column(_suggest_from + ins.length())
	_hide_suggestions()
	_on_text_changed()
	_hide_suggestions()
	# A command without arguments runs straight away on Enter.
	if from_enter and kind == "cmd" and not bool(it.get("args", false)):
		_do_send()

func _match_files(q: String) -> PackedStringArray:
	if Time.get_ticks_msec() - _files_cache_ms > 10000:
		_files_cache = _project_files()
		_files_cache_ms = Time.get_ticks_msec()
	var ql := q.to_lower()
	var scored: Array = []
	for p in _files_cache:
		var name := p.get_file().to_lower()
		var rel := p.trim_prefix("res://").to_lower()
		var score := -1
		if ql == "":
			score = 0 if p.get_extension() in ["gd", "tscn"] else 1
		elif name.begins_with(ql):
			score = 0
		elif name.contains(ql):
			score = 1
		elif rel.contains(ql):
			score = 2
		elif _subsequence(ql, rel):
			score = 3
		if score >= 0:
			scored.append([score, rel.length(), p])
	scored.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and (a[1] < b[1] or (a[1] == b[1] and String(a[2]) < String(b[2])))))
	var out := PackedStringArray()
	for i in mini(MAX_SUGGEST, scored.size()):
		out.append(String(scored[i][2]))
	return out

static func _subsequence(q: String, s: String) -> bool:
	var i := 0
	for ch in s:
		if i < q.length() and ch == q[i]:
			i += 1
	return i == q.length()

static func _project_files() -> PackedStringArray:
	var out := PackedStringArray()
	if Engine.is_editor_hint():
		var fs := EditorInterface.get_resource_filesystem()
		if fs and fs.get_filesystem():
			_collect_fs(fs.get_filesystem(), out)
			return out
	return out

static func _collect_fs(d: EditorFileSystemDirectory, out: PackedStringArray) -> void:
	if out.size() > 5000:
		return
	var path := d.get_path()
	if path.begins_with(AiCopilotConst.SELF_BLOCK_PATH_PREFIX):
		return
	for i in d.get_file_count():
		out.append(d.get_file_path(i))
	for i in d.get_subdir_count():
		_collect_fs(d.get_subdir(i), out)

static func _file_icon(p: String) -> String:
	match p.get_extension().to_lower():
		"gd": return "GDScript"
		"tscn", "scn": return "PackedScene"
		"gdshader": return "Shader"
		"png", "svg", "jpg", "jpeg", "webp": return "ImageTexture"
		"tres", "res": return "Object"
		"wav", "ogg", "mp3": return "AudioStream"
		"md", "txt", "cfg", "json": return "TextFile"
	return "File"

# ------------------------------------------------------------ images

func add_image(img: Image) -> void:
	if img == null or img.is_empty():
		return
	var im := img.duplicate() as Image
	if im.is_compressed():
		im.decompress()
	var side := maxi(im.get_width(), im.get_height())
	if side > MAX_IMAGE_SIDE:
		var f := float(MAX_IMAGE_SIDE) / float(side)
		im.resize(maxi(1, int(im.get_width() * f)), maxi(1, int(im.get_height() * f)), Image.INTERPOLATE_LANCZOS)
	_attachments.append(im)
	_refresh_attachments()
	_on_text_changed()

func has_attachments() -> bool:
	return not _attachments.is_empty()

# Returns the attached images and clears them.
func take_attachments() -> Array:
	var a := _attachments
	_attachments = []
	_refresh_attachments()
	_on_text_changed()
	return a

func _refresh_attachments() -> void:
	if _attach_row == null:
		return
	for c in _attach_row.get_children():
		c.queue_free()
	_attach_row.visible = not _attachments.is_empty()
	for i in _attachments.size():
		var img: Image = _attachments[i]
		var box := PanelContainer.new()
		box.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.bg(), AiCopilotPalette.border(), 6, 2, 2))
		var h := HBoxContainer.new()
		box.add_child(h)
		var tr := TextureRect.new()
		tr.texture = ImageTexture.create_from_image(img)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.custom_minimum_size = Vector2(AiCopilotUI.scale(56), AiCopilotUI.scale(40))
		tr.tooltip_text = "%d×%d image" % [img.get_width(), img.get_height()]
		h.add_child(tr)
		var x := Button.new()
		x.text = "✕"
		x.flat = true
		x.focus_mode = Control.FOCUS_NONE
		x.tooltip_text = "Remove image"
		x.pressed.connect(func():
			_attachments.erase(img)
			_refresh_attachments()
			_on_text_changed())
		h.add_child(x)
		_attach_row.add_child(box)
