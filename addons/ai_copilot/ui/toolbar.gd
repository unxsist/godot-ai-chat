@tool
class_name AiCopilotToolbar
extends PanelContainer

signal settings_clicked()
signal clear_clicked()
signal stop_clicked()
signal mode_toggled(approve_mode: bool)
# Plan mode: the agent investigates and proposes a plan but changes nothing.
signal plan_toggled(on: bool)
signal regenerate_requested()
signal model_selected(model: String)
signal chat_selected(id: String)
signal chat_deleted(id: String)
signal menu_action(action: String)

const MENU_REGEN := 0
const MENU_NEW := 1
const MENU_SETTINGS := 2
const MENU_COPY := 3
const MENU_LOGS := 4
const MENU_ISSUE := 5
const MENU_DELETE := 6
const MENU_HELP := 7
const MENU_UNDO := 8
const MENU_MCP := 9
const MENU_INIT := 10

var _history_btn: MenuButton
var _title: Label
var _model_btn: MenuButton
var _mode_btn: MenuButton
var _new_btn: Button
var _menu: MenuButton
var _chats: Array = []
var _models: PackedStringArray = []
var _current_model := ""
var _model_label_text := ""
var _approve := true
var _plan := false

func _ready() -> void:
	if _title != null:
		return
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", AiCopilotUI.scale(2))
	add_child(h)

	_history_btn = MenuButton.new()
	_history_btn.flat = true
	_history_btn.tooltip_text = "Chat history"
	_history_btn.about_to_popup.connect(_fill_history)
	_history_btn.get_popup().id_pressed.connect(_on_history_pressed)
	h.add_child(_history_btn)

	_title = Label.new()
	_title.text = "AI Copilot"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	h.add_child(_title)

	_model_btn = MenuButton.new()
	_model_btn.flat = true
	_model_btn.text = "Set up a model"
	_model_btn.tooltip_text = "Model — click to switch"
	_model_btn.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	_model_btn.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	# Long model names must never push the toolbar wider than a narrow dock.
	_model_btn.clip_text = true
	_model_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_model_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_model_btn.size_flags_stretch_ratio = 1.4
	_model_btn.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_model_btn.about_to_popup.connect(_fill_models)
	_model_btn.get_popup().id_pressed.connect(_on_model_pressed)
	h.add_child(_model_btn)

	# A compact menu instead of an OptionButton: the latter reserves room for
	# its arrow and longest item, which squeezes the model name in a narrow dock.
	_mode_btn = MenuButton.new()
	_mode_btn.flat = true
	_mode_btn.focus_mode = Control.FOCUS_NONE
	_mode_btn.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	_mode_btn.tooltip_text = "Ask: approve each change · Auto: work without asking · Plan: propose a plan, change nothing"
	var mp := _mode_btn.get_popup()
	mp.add_radio_check_item("Ask — approve each change", 0)
	mp.set_item_tooltip(0, "Show every file edit, scene change and command for approval first.")
	mp.add_radio_check_item("Auto — work without asking", 1)
	mp.set_item_tooltip(1, "Make changes without asking. Reading and checking never asks.")
	mp.add_separator()
	mp.add_radio_check_item("Plan — investigate, change nothing", 2)
	mp.set_item_tooltip(mp.get_item_index(2), "The agent reads the project and proposes a plan without changing anything. Then press Implement.")
	mp.id_pressed.connect(func(id: int):
		if id == 2:
			set_plan_mode(true)
			plan_toggled.emit(true)
			return
		var was_plan := _plan
		_plan = false
		set_approve_mode(id == 0)
		if was_plan:
			plan_toggled.emit(false)
		mode_toggled.emit(id == 0))
	set_approve_mode(true)
	h.add_child(_mode_btn)

	_new_btn = Button.new()
	_new_btn.flat = true
	_new_btn.focus_mode = Control.FOCUS_NONE
	_new_btn.tooltip_text = "New chat"
	_new_btn.pressed.connect(func(): clear_clicked.emit())
	h.add_child(_new_btn)

	_menu = MenuButton.new()
	_menu.flat = true
	_menu.tooltip_text = "More"
	var pop := _menu.get_popup()
	pop.add_item("New chat", MENU_NEW)
	pop.add_item("Regenerate last answer", MENU_REGEN)
	pop.add_item("Copy chat as Markdown", MENU_COPY)
	pop.add_item("Undo last changes", MENU_UNDO)
	pop.add_item("Delete this chat", MENU_DELETE)
	pop.add_separator()
	pop.add_item("Write AGENTS.md for this project", MENU_INIT)
	pop.add_item("Connect Claude Code, Cursor, … (MCP)", MENU_MCP)
	pop.add_item("Settings…", MENU_SETTINGS)
	pop.add_item("Open log folder", MENU_LOGS)
	pop.add_item("Help & troubleshooting", MENU_HELP)
	pop.add_item("Report a problem…", MENU_ISSUE)
	pop.id_pressed.connect(_on_menu)
	h.add_child(_menu)
	apply_style()

# Colors and icons from the editor theme; called again when it changes.
func apply_style() -> void:
	if _title == null:
		return
	add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.surface(), Color(0, 0, 0, 0), 0, 6, 3, 0))
	_title.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	for pair in [[_history_btn, "History", "☰"], [_new_btn, "Add", "+"], [_menu, "GuiTabMenuHl", "⋮"]]:
		var b: Button = pair[0]
		b.icon = AiCopilotPalette.icon(pair[1])
		b.text = "" if b.icon else pair[2]
	set_model_label(_model_label_text)
	set_approve_mode(_approve)

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _title != null:
		# In a narrow dock the model name matters more than the chat title.
		var show_title := size.x > AiCopilotUI.scale(430)
		if _title.visible != show_title:
			_title.visible = show_title
			_model_btn.alignment = HORIZONTAL_ALIGNMENT_RIGHT if show_title else HORIZONTAL_ALIGNMENT_LEFT

func _on_menu(id: int) -> void:
	match id:
		MENU_REGEN: regenerate_requested.emit()
		MENU_NEW: clear_clicked.emit()
		MENU_SETTINGS: settings_clicked.emit()
		MENU_COPY: menu_action.emit("copy")
		MENU_LOGS: menu_action.emit("logs")
		MENU_ISSUE: menu_action.emit("issue")
		MENU_DELETE: menu_action.emit("delete")
		MENU_HELP: menu_action.emit("help")
		MENU_UNDO: menu_action.emit("undo")
		MENU_MCP: menu_action.emit("mcp")
		MENU_INIT: menu_action.emit("init")

# ----------------------------------------------------------------- history

func set_chats(chats: Array) -> void:
	_chats = chats

func _fill_history() -> void:
	var pop := _history_btn.get_popup()
	pop.clear()
	pop.add_item("New chat", 100000)
	if _chats.is_empty():
		pop.add_separator("No earlier chats")
		return
	pop.add_separator("Recent chats")
	var now := int(Time.get_unix_time_from_system())
	for i in mini(_chats.size(), 30):
		var c: Dictionary = _chats[i]
		pop.add_item("%s   ·  %s" % [String(c.get("title", "Chat")).left(48), _ago(now - int(c.get("updated", now)))], i)

func _on_history_pressed(id: int) -> void:
	if id == 100000:
		clear_clicked.emit()
		return
	if id >= 0 and id < _chats.size():
		chat_selected.emit(String(_chats[id].get("id", "")))

static func _ago(secs: int) -> String:
	if secs < 60: return "just now"
	if secs < 3600: return "%dm ago" % (secs / 60)
	if secs < 86400: return "%dh ago" % (secs / 3600)
	return "%dd ago" % (secs / 86400)

func set_chat_title(t: String) -> void:
	if _title:
		_title.text = t if t != "" else "AI Copilot"
		_title.tooltip_text = t
		_history_btn.tooltip_text = "Chat history" + ("\nCurrent: " + t if t != "" else "")

# ----------------------------------------------------------------- models

func set_models(current: String, recent: PackedStringArray) -> void:
	_current_model = current
	_models = recent
	set_model_label(current)

func set_model_label(text: String) -> void:
	_model_label_text = text
	if _model_btn == null:
		return
	if text == "":
		_model_btn.text = "Set up a model"
		_model_btn.add_theme_color_override("font_color", AiCopilotPalette.warning())
		return
	_model_btn.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	var short := text.get_file() if text.contains("/") else text
	if short.length() > 22:
		short = short.left(21) + "…"
	_model_btn.text = short + " ▾"
	_model_btn.tooltip_text = "Model: %s — click to switch" % text

func _fill_models() -> void:
	var pop := _model_btn.get_popup()
	pop.clear()
	var i := 0
	for m in _models:
		pop.add_radio_check_item(m, i)
		pop.set_item_checked(pop.get_item_count() - 1, m == _current_model)
		i += 1
	if i > 0:
		pop.add_separator()
	pop.add_item("Change provider or model…", 10000)

func _on_model_pressed(id: int) -> void:
	if id == 10000:
		settings_clicked.emit()
	elif id >= 0 and id < _models.size():
		model_selected.emit(_models[id])

# ----------------------------------------------------------------- state

func set_approve_mode(value: bool) -> void:
	_approve = value
	_update_mode_button()

func set_plan_mode(on: bool) -> void:
	_plan = on
	_update_mode_button()

func is_plan_mode() -> bool:
	return _plan

func _update_mode_button() -> void:
	if _mode_btn == null:
		return
	var mp := _mode_btn.get_popup()
	mp.set_item_checked(mp.get_item_index(0), _approve and not _plan)
	mp.set_item_checked(mp.get_item_index(1), not _approve and not _plan)
	mp.set_item_checked(mp.get_item_index(2), _plan)
	if _plan:
		_mode_btn.text = "Plan ▾"
		_mode_btn.add_theme_color_override("font_color", AiCopilotPalette.accent())
	else:
		_mode_btn.text = ("Ask" if _approve else "Auto") + " ▾"
		_mode_btn.add_theme_color_override("font_color", AiCopilotPalette.text_dim() if _approve else AiCopilotPalette.warning())

func set_stop_enabled(_enabled: bool) -> void:
	pass # Stop lives in the composer now.
