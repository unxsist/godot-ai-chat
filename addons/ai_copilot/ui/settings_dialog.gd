@tool
class_name AiCopilotSettingsDialog
extends AcceptDialog

signal changed()

# Context windows for well-known model families, used when the provider's
# /models response doesn't say. Values are capped at AUTO_CONTEXT_CAP so long
# chats get summarized before they become expensive.
const KNOWN_CONTEXT := [
	["claude-", 200000], ["gpt-5", 400000], ["gpt-4.1", 1000000], ["o3", 200000], ["o4", 200000],
	["gemini-", 1048576], ["deepseek", 128000], ["grok-4", 256000], ["grok-code", 256000],
	["kimi-k2", 256000], ["qwen3-coder", 262144], ["gpt-oss", 131072], ["mistral-large", 128000],
	["codestral", 256000], ["glm-4", 128000],
]
const AUTO_CONTEXT_CAP := 200000

var _settings_ref: AiCopilotSettings = null
var _client: AiCopilotLLMClient = null
var _fetched_context: Dictionary = {}
var _models: PackedStringArray = []

var _tabs: TabContainer
var _provider_btn: OptionButton
var _hint: RichTextLabel
var _base_url_row: Control
var _base_url: LineEdit
var _key_row: Control
var _api_key: LineEdit
var _model: LineEdit
var _fetch_btn: Button
var _browse_btn: Button
var _model_popup: PopupPanel
var _model_filter: LineEdit
var _model_list: ItemList
var _context: SpinBox
var _vision: CheckBox
var _test_btn: Button
var _test_status: RichTextLabel

var _approve: CheckBox
var _shell: CheckBox
var _open_files: CheckBox
var _auto_continue: CheckBox
var _instructions: TextEdit

var _max_tokens: SpinBox
var _temp_on: CheckBox
var _temp: SpinBox
var _compact: SpinBox
var _stream: CheckBox
var _verbose: CheckBox

var _mcp_on: CheckBox
var _mcp_port: SpinBox
var _mcp_status: Label
var _mcp_snippets: VBoxContainer
var _mcp_token_on: CheckBox
var _mcp_token := ""
# Set by the panel before the dialog opens: [running: bool, error: String].
var mcp_state: Array = [false, ""]

func _ready() -> void:
	title = "AI Copilot Settings"
	ok_button_text = "Save"
	add_cancel_button("Cancel")
	confirmed.connect(func(): changed.emit())
	if _tabs == null:
		_build()

func set_client(c: AiCopilotLLMClient) -> void:
	_client = c

# ------------------------------------------------------------------ layout

func _build() -> void:
	_tabs = TabContainer.new()
	_tabs.custom_minimum_size = Vector2(AiCopilotUI.scale(560), AiCopilotUI.scale(420))
	add_child(_tabs)
	_tabs.add_child(_connection_tab())
	_tabs.add_child(_behavior_tab())
	_tabs.add_child(_integrations_tab())
	_tabs.add_child(_advanced_tab())

func _page(name: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var mc := MarginContainer.new()
	mc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		mc.add_theme_constant_override("margin_" + side, AiCopilotUI.scale(12))
	scroll.add_child(mc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", AiCopilotUI.scale(10))
	mc.add_child(v)
	return v

func _row(parent: Control, label: String, tooltip: String = "") -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", AiCopilotUI.scale(8))
	var l := Label.new()
	l.text = label
	l.tooltip_text = tooltip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	l.custom_minimum_size.x = AiCopilotUI.scale(130)
	h.add_child(l)
	parent.add_child(h)
	return h

func _small(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	l.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	l.custom_minimum_size.x = AiCopilotUI.scale(400)
	return l

func _check(parent: Control, text: String, tooltip: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.tooltip_text = tooltip
	parent.add_child(c)
	var hint := _small(tooltip)
	hint.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left", AiCopilotUI.scale(28))
	mc.add_theme_constant_override("margin_top", -AiCopilotUI.scale(8))
	mc.add_child(hint)
	parent.add_child(mc)
	return c

func _spin(min_v: float, max_v: float, step: float) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.custom_minimum_size.x = AiCopilotUI.scale(150)
	return s

func _connection_tab() -> Control:
	var v := _page("Connection")
	var r := _row(v, "Provider")
	_provider_btn = OptionButton.new()
	_provider_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(_provider_btn)
	_fill_providers()
	_provider_btn.item_selected.connect(func(_i): _apply_provider_ui(_provider_id(), true))

	_hint = RichTextLabel.new()
	_hint.bbcode_enabled = true
	_hint.fit_content = true
	_hint.scroll_active = false
	_hint.add_theme_font_size_override("normal_font_size", AiCopilotUI.fs_small())
	_hint.add_theme_color_override("default_color", AiCopilotPalette.text_dim())
	_hint.meta_clicked.connect(func(m): OS.shell_open(str(m)))
	v.add_child(_hint)

	_base_url_row = _row(v, "Base URL", "The OpenAI-compatible API base, e.g. http://localhost:11434/v1")
	_base_url = LineEdit.new()
	_base_url.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_base_url.placeholder_text = "https://…/v1"
	_base_url_row.add_child(_base_url)

	_key_row = _row(v, "API key")
	_api_key = LineEdit.new()
	_api_key.secret = true
	_api_key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_api_key.placeholder_text = "Paste your API key"
	_key_row.add_child(_api_key)
	var show := Button.new()
	show.toggle_mode = true
	show.text = "Show"
	show.focus_mode = Control.FOCUS_NONE
	show.toggled.connect(func(on): _api_key.secret = not on)
	_key_row.add_child(show)

	var mr := _row(v, "Model")
	_model = LineEdit.new()
	_model.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_model.placeholder_text = "model id"
	_model.text_changed.connect(func(_t): _maybe_fill_context())
	mr.add_child(_model)
	_browse_btn = Button.new()
	_browse_btn.text = "Choose…"
	_browse_btn.tooltip_text = "Pick from the models your provider offers"
	_browse_btn.pressed.connect(_open_model_picker)
	mr.add_child(_browse_btn)
	_fetch_btn = Button.new()
	_fetch_btn.text = "Fetch"
	_fetch_btn.tooltip_text = "Load the list of models from the provider"
	_fetch_btn.pressed.connect(_fetch_models)
	mr.add_child(_fetch_btn)

	var cr := _row(v, "Context window", "How many tokens the model can read. Older messages are summarized automatically before this fills up.")
	_context = _spin(2048, 2000000, 1024)
	_context.suffix = "tokens"
	cr.add_child(_context)
	v.add_child(_small("Used to decide when to summarize older messages. Filled in automatically when the model is known; for local models use the context length you configured in Ollama / LM Studio."))

	_vision = _check(v, "Model can see images", "Enables the screenshot tool so the agent can look at the editor. Only turn on for vision-capable models.")

	var tr := HBoxContainer.new()
	tr.add_theme_constant_override("separation", AiCopilotUI.scale(8))
	_test_btn = Button.new()
	_test_btn.text = "Test connection"
	_test_btn.pressed.connect(_test_connection)
	tr.add_child(_test_btn)
	v.add_child(tr)
	_test_status = RichTextLabel.new()
	_test_status.bbcode_enabled = true
	_test_status.fit_content = true
	_test_status.scroll_active = false
	_test_status.add_theme_font_size_override("normal_font_size", AiCopilotUI.fs_small())
	v.add_child(_test_status)

	# Model picker popup with a filter (OpenRouter lists hundreds of models).
	_model_popup = PopupPanel.new()
	var pv := VBoxContainer.new()
	pv.custom_minimum_size = Vector2(AiCopilotUI.scale(420), AiCopilotUI.scale(360))
	_model_popup.add_child(pv)
	_model_filter = LineEdit.new()
	_model_filter.placeholder_text = "Filter models…"
	_model_filter.clear_button_enabled = true
	_model_filter.text_changed.connect(func(_t): _fill_model_list())
	_model_filter.text_submitted.connect(func(_t):
		if _model_list.item_count > 0:
			_pick_model(0))
	pv.add_child(_model_filter)
	_model_list = ItemList.new()
	_model_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_model_list.item_activated.connect(_pick_model)
	_model_list.item_clicked.connect(func(i, _p, _b): _pick_model(i))
	pv.add_child(_model_list)
	add_child(_model_popup)
	return v.get_parent().get_parent()

func _behavior_tab() -> Control:
	var v := _page("Behavior")
	_approve = _check(v, "Ask before making changes (default for new sessions)", "File edits, scene changes, settings and commands wait for your approval. You can switch between Ask and Auto in the toolbar at any time.")
	_shell = _check(v, "Allow shell commands", "Lets the agent run commands (git, formatters, build scripts) in the project folder. Commands always require approval in Ask mode.")
	_open_files = _check(v, "Open files the agent edits", "Shows edited scripts and scenes in the editor as the agent works.")
	_auto_continue = _check(v, "Nudge the model when it stops early", "If the model says it will do something but doesn't call a tool, it automatically gets one reminder to continue.")
	var l := Label.new()
	l.text = "Custom instructions"
	v.add_child(l)
	_instructions = TextEdit.new()
	_instructions.custom_minimum_size.y = AiCopilotUI.scale(110)
	_instructions.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_instructions.placeholder_text = "e.g. Always use static typing. Comment in English. Prefer signals over polling."
	v.add_child(_instructions)
	v.add_child(_small("Added to every chat in every project. For rules specific to one project, create res://AGENTS.md in that project."))
	return v.get_parent().get_parent()

func _integrations_tab() -> Control:
	var v := _page("Integrations")
	var head := Label.new()
	head.text = "Use Godot from other AI agents (MCP)"
	v.add_child(head)
	v.add_child(_small("Claude Code, Codex, Cursor, VS Code (Copilot), Gemini CLI and other MCP clients can use AI Copilot's Godot tools: inspect and edit scenes, look up the Godot API, check scripts, run the game and read its errors, take screenshots, change project settings. Their changes show up here with Review and Undo. No API key is needed for this."))
	_mcp_on = _check(v, "Run the MCP server while this project is open", "Listens on 127.0.0.1 only (your computer), and refuses requests from web pages.")
	var pr := _row(v, "Port", "Each open project needs its own port if you run several editors at once.")
	_mcp_port = _spin(1024, 65535, 1)
	_mcp_port.value = AiCopilotMcpServer.DEFAULT_PORT
	pr.add_child(_mcp_port)
	_mcp_token_on = _check(v, "Require a token", "For computers shared with other people: without the token in the URL, other users' programs can't use the server. Godot's own debugger and language server ports don't have this.")
	_mcp_token_on.toggled.connect(func(on):
		if on and _mcp_token == "":
			_mcp_token = AiCopilotMcpServer.new_token()
		_fill_mcp_snippets()
		_fill_mcp_status())
	_mcp_status = _small("")
	v.add_child(_mcp_status)
	_mcp_snippets = VBoxContainer.new()
	_mcp_snippets.add_theme_constant_override("separation", AiCopilotUI.scale(6))
	v.add_child(_mcp_snippets)
	_mcp_port.value_changed.connect(func(_v): _fill_mcp_snippets())
	_mcp_on.toggled.connect(func(_on): _fill_mcp_status())
	return v.get_parent().get_parent()

func _mcp_url() -> String:
	return AiCopilotMcpServer.make_url(int(_mcp_port.value), _mcp_token if _mcp_token_on.button_pressed else "")

func _fill_mcp_status() -> void:
	if _mcp_status == null:
		return
	if not _mcp_on.button_pressed:
		_mcp_status.text = "Off. Turn it on, press Save, then connect your agent with one of the commands below."
	elif bool(mcp_state[0]):
		_mcp_status.text = "Running at %s" % _mcp_url()
	elif String(mcp_state[1]) != "":
		_mcp_status.text = "⚠ " + String(mcp_state[1])
	else:
		_mcp_status.text = "Starts when you press Save."

func _fill_mcp_snippets() -> void:
	for c in _mcp_snippets.get_children():
		c.queue_free()
	var url := _mcp_url()
	var items := [
		["Claude Code", "claude mcp add --transport http godot \"%s\"" % url],
		["Codex CLI", "codex mcp add godot --url \"%s\"" % url],
		["Gemini CLI", "gemini mcp add --transport http godot \"%s\"" % url],
		["Cursor (.cursor/mcp.json)", JSON.stringify({"mcpServers": {"godot": {"url": url}}}, "  ")],
		["VS Code (.vscode/mcp.json)", JSON.stringify({"servers": {"godot": {"type": "http", "url": url}}}, "  ")],
	]
	for it in items:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", AiCopilotUI.scale(8))
		var l := Label.new()
		l.text = it[0]
		l.custom_minimum_size.x = AiCopilotUI.scale(170)
		l.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
		h.add_child(l)
		var code := TextEdit.new()
		code.text = it[1]
		code.editable = false
		code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		code.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		code.scroll_fit_content_height = true
		code.add_theme_font_size_override("font_size", AiCopilotUI.fs_mono())
		var mono := AiCopilotPalette.code_font()
		if mono:
			code.add_theme_font_override("font", mono)
		h.add_child(code)
		var copy := Button.new()
		copy.text = "Copy"
		var text: String = it[1]
		copy.pressed.connect(func():
			DisplayServer.clipboard_set(text)
			copy.text = "Copied ✓")
		h.add_child(copy)
		_mcp_snippets.add_child(h)

func _advanced_tab() -> Control:
	var v := _page("Advanced")
	var r1 := _row(v, "Max output tokens", "Upper limit for one model reply. Too low and large file writes get cut off.")
	_max_tokens = _spin(256, 200000, 256)
	r1.add_child(_max_tokens)
	var r2 := _row(v, "Temperature")
	_temp_on = CheckBox.new()
	_temp_on.text = "Override"
	_temp_on.tooltip_text = "Off = use the provider's default. Many current models (GPT-5, o-series, Claude 5) don't accept a custom temperature."
	r2.add_child(_temp_on)
	_temp = _spin(0.0, 2.0, 0.05)
	r2.add_child(_temp)
	_temp_on.toggled.connect(func(on): _temp.editable = on)
	var r3 := _row(v, "Summarize at", "Summarize older messages when the conversation reaches this fraction of the context window.")
	_compact = _spin(0.3, 0.95, 0.05)
	r3.add_child(_compact)
	_stream = _check(v, "Stream responses", "Show the answer as it is written. Turn off only if your server has trouble with streaming.")
	_verbose = _check(v, "Verbose logging", "Write request details to the log (API keys are redacted). Useful when reporting a problem.")
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", AiCopilotUI.scale(8))
	var logs := Button.new()
	logs.text = "Open log folder"
	logs.pressed.connect(func():
		DirAccess.make_dir_recursive_absolute(AiCopilotLogger.log_dir())
		OS.shell_open(ProjectSettings.globalize_path(AiCopilotLogger.log_dir())))
	br.add_child(logs)
	var quirks := Button.new()
	quirks.text = "Forget learned model quirks"
	quirks.tooltip_text = "AI Copilot remembers request adjustments a model needed (e.g. no temperature). Reset them if you changed servers."
	quirks.pressed.connect(func():
		if _settings_ref:
			_settings_ref.clear_quirks()
			quirks.text = "Forgotten ✓")
	br.add_child(quirks)
	v.add_child(br)
	var where := _small("")
	where.name = "Where"
	v.add_child(where)
	return v.get_parent().get_parent()

# ------------------------------------------------------------------ providers

func _fill_providers() -> void:
	_provider_btn.clear()
	var ordered: Array = []
	for p in AiCopilotProviders.all():
		if bool(p.get("recommended", false)):
			ordered.append(p)
	var first_other := ordered.size()
	for p in AiCopilotProviders.all():
		if not bool(p.get("recommended", false)):
			ordered.append(p)
	for i in ordered.size():
		if i == first_other:
			_provider_btn.add_separator()
		_provider_btn.add_item(String(ordered[i]["name"]))
		_provider_btn.set_item_metadata(_provider_btn.item_count - 1, String(ordered[i]["id"]))

func _provider_id() -> String:
	var i := _provider_btn.selected
	if i < 0:
		return AiCopilotProviders.DEFAULT_PROVIDER_ID
	var m = _provider_btn.get_item_metadata(i)
	return String(m) if m != null else AiCopilotProviders.DEFAULT_PROVIDER_ID

func _select_provider(pid: String) -> void:
	for i in _provider_btn.item_count:
		if _provider_btn.get_item_metadata(i) != null and String(_provider_btn.get_item_metadata(i)) == pid:
			_provider_btn.select(i)
			return

func _apply_provider_ui(pid: String, switched: bool) -> void:
	var p := AiCopilotProviders.get_provider(pid)
	if p.is_empty():
		return
	var editable := bool(p.get("editable_url", false))
	_base_url_row.visible = editable
	if switched:
		_base_url.text = String(p.get("base_url", "")) if editable else ""
		_models = PackedStringArray(p.get("models", []))
		_fetched_context = {}
		if _models.size() > 0:
			_model.text = _models[0]
		else:
			_model.text = ""
		_test_status.text = ""
		_maybe_fill_context()
	_key_row.visible = bool(p.get("needs_key", true)) or pid == "custom"
	_api_key.placeholder_text = "Paste your API key" if bool(p.get("needs_key", true)) else "Optional"
	var parts := PackedStringArray()
	var keys_url := String(p.get("keys_url", ""))
	if keys_url != "" and bool(p.get("needs_key", true)):
		parts.append("Get an API key: [url=%s]%s[/url]" % [keys_url, keys_url])
	elif keys_url != "":
		parts.append("[url=%s]%s[/url]" % [keys_url, keys_url])
	if String(p.get("hint", "")) != "":
		parts.append(String(p["hint"]))
	_hint.text = "\n".join(parts)
	_hint.visible = parts.size() > 0

# ------------------------------------------------------------------ models

func _temp_settings() -> AiCopilotSettings:
	var s := AiCopilotSettings.new()
	s.overrides = collect()
	return s

func _fetch_models() -> void:
	_fetch_btn.disabled = true
	_fetch_btn.text = "Fetching…"
	var tmp := _temp_settings()
	var client := AiCopilotLLMClient.new(tmp)
	add_child(client)
	var res: Dictionary = await client.fetch_models()
	client.queue_free()
	_fetch_btn.disabled = false
	_fetch_btn.text = "Fetch"
	if not bool(res.get("ok", false)):
		_status("[color=%s]Couldn't load models: %s[/color]" % [AiCopilotPalette.hex(AiCopilotPalette.error()), AiCopilotMDToBBCode._escape_bb(String(res.get("error", "unknown error")))])
		return
	_models = res.get("models", PackedStringArray())
	_fetched_context = res.get("context", {})
	if _models.is_empty():
		_status("The provider returned no models. You can still type a model id.")
		return
	_status("[color=%s]Loaded %d models.[/color]" % [AiCopilotPalette.hex(AiCopilotPalette.success()), _models.size()])
	_open_model_picker()

func _open_model_picker() -> void:
	if _models.is_empty():
		var p := AiCopilotProviders.get_provider(_provider_id())
		_models = PackedStringArray(p.get("models", []))
	if _models.is_empty():
		await _fetch_models()
		return
	_model_filter.text = ""
	_fill_model_list()
	_model_popup.popup_centered()
	_model_filter.grab_focus()

func _fill_model_list() -> void:
	_model_list.clear()
	var f := _model_filter.text.strip_edges().to_lower()
	for m in _models:
		if f == "" or m.to_lower().contains(f):
			var label := m
			if _fetched_context.has(m):
				label += "   (%dk)" % int(int(_fetched_context[m]) / 1000)
			_model_list.add_item(label)
			_model_list.set_item_metadata(_model_list.item_count - 1, m)

func _pick_model(i: int) -> void:
	if i < 0 or i >= _model_list.item_count:
		return
	_model.text = String(_model_list.get_item_metadata(i))
	_model_popup.hide()
	_maybe_fill_context()

func _maybe_fill_context() -> void:
	var m := _model.text.strip_edges()
	if m == "":
		return
	var ctx := 0
	if _fetched_context.has(m):
		ctx = int(_fetched_context[m])
	else:
		var low := m.to_lower().get_file()
		for kc in KNOWN_CONTEXT:
			if low.begins_with(kc[0]) or low.contains("/" + String(kc[0])) or low.contains(String(kc[0])):
				ctx = int(kc[1])
				break
	if ctx <= 0 and AiCopilotProviders.is_local(_provider_id(), _base_url.text):
		ctx = 32768
	if ctx > 0:
		_context.value = mini(ctx, AUTO_CONTEXT_CAP)

func _test_connection() -> void:
	_test_btn.disabled = true
	_status("Testing… (sends one tiny request)")
	var tmp := _temp_settings()
	var client := AiCopilotLLMClient.new(tmp)
	add_child(client)
	var res: Dictionary = await client.test_connection()
	client.queue_free()
	_test_btn.disabled = false
	var ok := bool(res.get("ok", false)) and bool(res.get("tools_ok", false))
	var color := AiCopilotPalette.success() if ok else (AiCopilotPalette.warning() if bool(res.get("ok", false)) else AiCopilotPalette.error())
	_status("[color=%s]%s %s[/color]" % [AiCopilotPalette.hex(color), "✓" if ok else "✕", AiCopilotMDToBBCode._escape_bb(String(res.get("message", "")))])

func _status(bb: String) -> void:
	_test_status.text = bb

# ------------------------------------------------------------------ load / save

func load_from(settings: AiCopilotSettings) -> void:
	if _tabs == null:
		_build()
	_settings_ref = settings
	var pid := String(settings.get_value("provider"))
	_select_provider(pid)
	_apply_provider_ui(pid, false)
	_base_url.text = String(settings.get_value("base_url"))
	if _base_url.text == "" and _base_url_row.visible:
		_base_url.text = AiCopilotProviders.base_url_for(pid, "")
	_api_key.text = String(settings.get_value("api_key"))
	_model.text = String(settings.get_value("model"))
	_models = PackedStringArray(AiCopilotProviders.get_provider(pid).get("models", []))
	_fetched_context = {}
	_context.value = int(settings.get_value("model_context_window"))
	_vision.button_pressed = settings.vision_enabled()
	_approve.button_pressed = bool(settings.get_value("approve_default"))
	_shell.button_pressed = bool(settings.get_value("allow_shell"))
	_open_files.button_pressed = bool(settings.get_value("open_edited_files"))
	_auto_continue.button_pressed = bool(settings.get_value("auto_continue"))
	_instructions.text = String(settings.get_value("custom_instructions"))
	_max_tokens.value = int(settings.get_value("max_tokens"))
	var t := float(settings.get_value("temperature"))
	_temp_on.button_pressed = t >= 0.0
	_temp.value = t if t >= 0.0 else 0.7
	_temp.editable = t >= 0.0
	_compact.value = float(settings.get_value("compact_threshold"))
	_stream.button_pressed = bool(settings.get_value("stream"))
	_verbose.button_pressed = bool(settings.get_value("verbose_logging"))
	_mcp_on.button_pressed = bool(settings.get_value("mcp_enabled"))
	_mcp_port.value = int(settings.get_value("mcp_port"))
	_mcp_token = String(settings.get_value("mcp_token"))
	_mcp_token_on.set_pressed_no_signal(bool(settings.get_value("mcp_require_token")))
	if _mcp_token_on.button_pressed and _mcp_token == "":
		_mcp_token = AiCopilotMcpServer.new_token()
	_fill_mcp_snippets()
	_fill_mcp_status()
	_test_status.text = ""
	var where: Label = find_child("Where", true, false)
	if where:
		where.text = "Settings are shared by all your projects and stored in %s (the API key is obfuscated, not encrypted — don't commit that folder)." % settings.file_path().get_base_dir()
	_tabs.current_tab = 0

func collect() -> Dictionary:
	var out := {
		"provider": _provider_id(),
		"base_url": _base_url.text.strip_edges() if _base_url_row.visible else "",
		"api_key": _api_key.text.strip_edges(),
		"model": _model.text.strip_edges(),
		"model_context_window": int(_context.value),
		"vision": _vision.button_pressed,
		"approve_default": _approve.button_pressed,
		"allow_shell": _shell.button_pressed,
		"open_edited_files": _open_files.button_pressed,
		"auto_continue": _auto_continue.button_pressed,
		"custom_instructions": _instructions.text.strip_edges(),
		"max_tokens": int(_max_tokens.value),
		"temperature": float(_temp.value) if _temp_on.button_pressed else -1.0,
		"compact_threshold": float(_compact.value),
		"stream": _stream.button_pressed,
		"verbose_logging": _verbose.button_pressed,
		"mcp_enabled": _mcp_on.button_pressed,
		"mcp_port": int(_mcp_port.value),
		"mcp_require_token": _mcp_token_on.button_pressed,
		"mcp_token": _mcp_token,
	}
	if not _vision.button_pressed:
		out["vision_model"] = ""
	return out

func show_tab(tab_name: String) -> void:
	for i in _tabs.get_tab_count():
		if _tabs.get_tab_control(i).name == tab_name:
			_tabs.current_tab = i
			return
