@tool
class_name AiCopilotChatPanel
extends Control

# The AI Copilot dock: chat transcript, composer and the glue between the UI,
# the agent loop, the LLM client and the tools.

signal attention_needed()

const EXAMPLES := [
	["Explain this project", "Give me a short overview of this project: its scenes, main scripts and how they fit together."],
	["Find and fix errors", "Check all scripts for errors, test-run the game, and fix any problems you find."],
	["Add a player", "Add a 2D player character that moves with WASD/arrow keys and jumps with Space, with a placeholder sprite and collision shape, in a new scene."],
	["Add a main menu", "Create a main menu scene with Play and Quit buttons and make it the main scene."],
]

# Slash commands (shown by the composer's autocomplete).
const COMMANDS := [
	{"name": "/new", "desc": "Start a new chat"},
	{"name": "/undo", "desc": "Undo the agent's last changes"},
	{"name": "/fix", "desc": "Fix the errors from the last game run"},
	{"name": "/plan", "desc": "Plan mode: investigate and propose, change nothing"},
	{"name": "/init", "desc": "Write an AGENTS.md describing this project"},
	{"name": "/compact", "desc": "Summarize the conversation to free up context"},
	{"name": "/retry", "desc": "Regenerate the last answer"},
	{"name": "/model", "desc": "Switch model: /model <name>", "args": true},
	{"name": "/copy", "desc": "Copy this chat as Markdown"},
	{"name": "/settings", "desc": "Open Settings"},
	{"name": "/help", "desc": "List the commands"},
]

const INIT_PROMPT := "Explore this project and write an AGENTS.md file at res://AGENTS.md for future AI sessions (you'll read it at the start of every chat). Look at the folder layout, main and important scenes, autoloads, input actions and a few key scripts first. Then write: one paragraph on what the game is; how the project is organized (folders, main scenes, autoloads); conventions you see in the code (naming, typing, signals, how scenes are wired); how to run and test it; and gotchas. Be concrete, use res:// paths, and keep it under about 60 lines. If an AGENTS.md already exists, improve it instead of replacing what's still accurate."
const FIX_PROMPT := "When I ran the game it logged the errors below. Find the cause of each one and fix it, then check your fix (check_scripts, and run_and_capture if it helps)."
const PLAN_NOTE := "PLAN MODE: the user wants a plan before any changes. You can't change files, scenes or settings in this turn (those tools are disabled). Investigate as much as you need, then reply with a concise, numbered implementation plan: the files and scenes you'd create or change and what you'd do in each, plus any open questions. Don't write out full code."

var _settings: AiCopilotSettings
var _client: AiCopilotLLMClient
var _registry: AiCopilotToolRegistry
var _agent: AiCopilotAgentLoop
var _repo: AiCopilotRepoContext
var _api: AiCopilotAPI
var _settings_dialog: AiCopilotSettingsDialog

var _toolbar: AiCopilotToolbar
var _composer: AiCopilotComposer
var _scroll: ScrollContainer
var _messages_box: VBoxContainer
var _welcome: Control
var _todo_panel: PanelContainer
var _todo_list: VBoxContainer
var _status_label: Label
var _usage_label: Label

var _history: Array = []
var _chat_id := ""
var _system_prompt := ""
var _live: AiCopilotChatMessage = null
var _approval_cards := {}
var _queued_bubbles: Array = []
var _running := false
var _approve_mode := true
var _stick_to_bottom := true
var _restyle_queued := false
var _rerender_after_turn := false
var _style_sig := ""
var _last_todos: Array = []
var _plan_mode := false
# Plan mode of the running turn, and messages sent in the other mode while it
# runs (they wait for the next turn instead of joining this one).
var _turn_plan := false
var _deferred: Array = []
var _last_reason := ""
var _mcp: AiCopilotMcpServer
var _review: AiCopilotReviewDialog
var _confirm: ConfirmationDialog
var _fix_bar: PanelContainer
var _fix_label: Label
var _ext_bar: VBoxContainer
var _ext_row: AiCopilotChangesRow
var _ext_status: Label
var _was_playing := false
var _play_started := 0
var _watch_timer: Timer
var _pending_images: Array = []

func _ready() -> void:
	if is_part_of_edited_scene():
		return
	custom_minimum_size = Vector2(AiCopilotUI.scale(300), AiCopilotUI.scale(240))
	DirAccess.make_dir_recursive_absolute(AiCopilotConst.USER_DIR)
	_settings = AiCopilotSettings.new()
	AiCopilotLogger.set_verbose(bool(_settings.get_value("verbose_logging")))
	_client = AiCopilotLLMClient.new(_settings)
	_client.name = "LLMClient"
	add_child(_client)
	_repo = AiCopilotRepoContext.new(_settings)
	_api = AiCopilotAPI.new()
	Engine.set_meta("AiCopilotAPI", _api)
	_registry = _build_registry()
	_agent = AiCopilotAgentLoop.new(_client, _registry, _settings)
	_agent.name = "Agent"
	add_child(_agent)
	_approve_mode = bool(_settings.get_value("approve_default"))
	_agent.set_approve_mode(_approve_mode)

	_client.text_delta.connect(_on_text_delta)
	_client.reasoning_delta.connect(_on_reasoning_delta)
	_client.stream_reset.connect(func():
		if _live_ok():
			_live.reset_stream())
	_client.usage_received.connect(_on_usage)
	_client.status_changed.connect(_set_status)
	_agent.step_started.connect(_on_step_started)
	_agent.assistant_message_complete.connect(_on_assistant_message)
	_agent.tool_call_started.connect(_on_tool_started)
	_agent.tool_call_awaiting_approval.connect(_on_tool_approve)
	_agent.tool_call_completed.connect(_on_tool_completed)
	_agent.error_occurred.connect(_on_error)
	_agent.status_changed.connect(_set_status)
	_agent.notice.connect(_add_notice)
	_agent.history_compacted.connect(func(_h): _save())
	_agent.queued_messages_sent.connect(_on_queued_sent)
	_agent.turn_finished.connect(func(r): _last_reason = r)

	_mcp = AiCopilotMcpServer.new()
	_mcp.name = "McpServer"
	add_child(_mcp)
	_mcp.set_registry(_registry)
	_mcp.tool_called.connect(_on_mcp_tool_called)
	_mcp.state_changed.connect(_update_mcp_status)

	_build_ui()

	_review = AiCopilotReviewDialog.new()
	add_child(_review)
	_confirm = ConfirmationDialog.new()
	_confirm.dialog_autowrap = true
	_confirm.min_size = Vector2i(AiCopilotUI.scale(420), 0)
	add_child(_confirm)
	_watch_timer = Timer.new()
	_watch_timer.wait_time = 0.5
	_watch_timer.autostart = true
	_watch_timer.timeout.connect(_watch_game)
	add_child(_watch_timer)
	_apply_mcp_settings()

	_settings_dialog = preload("res://addons/ai_copilot/ui/settings_dialog.tscn").instantiate()
	add_child(_settings_dialog)
	_settings_dialog.set_client(_client)
	_settings_dialog.changed.connect(_on_settings_saved)

	if Engine.is_editor_hint():
		var es := EditorInterface.get_editor_settings()
		if es and not es.settings_changed.is_connected(_on_editor_settings_changed):
			es.settings_changed.connect(_on_editor_settings_changed)

	_chat_id = AiCopilotSessionStore.current_id()
	_history = AiCopilotSessionStore.load_chat(_chat_id)
	if _chat_id == "":
		_chat_id = AiCopilotSessionStore.new_id()
	_refresh_toolbar()
	_style_sig = AiCopilotPalette.signature()
	_rerender()

func _exit_tree() -> void:
	if _agent and _agent.is_busy():
		_agent.request_stop()
	if _chat_id != "" and _settings != null:
		AiCopilotSessionStore.save_chat(_chat_id, _history)
	if Engine.has_meta("AiCopilotAPI") and Engine.get_meta("AiCopilotAPI") == _api:
		Engine.remove_meta("AiCopilotAPI")

func _build_registry() -> AiCopilotToolRegistry:
	var r := AiCopilotToolRegistry.new()
	AiCopilotFSTools.register_all(r)
	if bool(_settings.get_value("allow_shell")):
		AiCopilotShellTools.register_all(r)
	AiCopilotEditorTools.register_all(r, _settings)
	AiCopilotPlanTools.register_all(r)
	AiCopilotProjectTools.register_all(r)
	AiCopilotGodotTools.register_all(r)
	if _api:
		_api.reapply(r)
	return r

# ------------------------------------------------------------------ layout

func _build_ui() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 0)
	add_child(root)

	_toolbar = AiCopilotToolbar.new()
	root.add_child(_toolbar)
	_toolbar.settings_clicked.connect(open_settings)
	_toolbar.clear_clicked.connect(new_chat)
	_toolbar.mode_toggled.connect(func(on):
		_approve_mode = on
		_agent.set_approve_mode(on))
	_toolbar.plan_toggled.connect(func(on): _plan_mode = on)
	_toolbar.regenerate_requested.connect(_on_regenerate)
	_toolbar.model_selected.connect(_on_model_selected)
	_toolbar.chat_selected.connect(_load_chat)
	_toolbar.menu_action.connect(_on_menu_action)
	_toolbar.set_approve_mode(_approve_mode)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(_scroll)
	_scroll.get_v_scroll_bar().value_changed.connect(func(_v):
		var bar := _scroll.get_v_scroll_bar()
		_stick_to_bottom = bar.value + bar.page >= bar.max_value - AiCopilotUI.scale(40))

	var mm := MarginContainer.new()
	mm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mm.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mm.add_theme_constant_override("margin_top", AiCopilotUI.scale(8))
	mm.add_theme_constant_override("margin_bottom", AiCopilotUI.scale(8))
	_scroll.add_child(mm)
	_messages_box = VBoxContainer.new()
	_messages_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_messages_box.add_theme_constant_override("separation", AiCopilotUI.scale(10))
	mm.add_child(_messages_box)

	_todo_panel = PanelContainer.new()
	_todo_panel.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.surface(), Color(0, 0, 0, 0), 0, 12, 6, 0))
	_todo_panel.visible = false
	root.add_child(_todo_panel)
	_todo_list = VBoxContainer.new()
	_todo_list.add_theme_constant_override("separation", 2)
	_todo_panel.add_child(_todo_list)

	var status_row := HBoxContainer.new()
	var srm := MarginContainer.new()
	srm.add_theme_constant_override("margin_left", AiCopilotUI.scale(10))
	srm.add_theme_constant_override("margin_right", AiCopilotUI.scale(10))
	srm.add_child(status_row)
	root.add_child(srm)
	_status_label = Label.new()
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.clip_text = true
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_label.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	_status_label.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	status_row.add_child(_status_label)
	_usage_label = Label.new()
	_usage_label.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	_usage_label.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	_usage_label.mouse_filter = Control.MOUSE_FILTER_PASS
	status_row.add_child(_usage_label)

	_fix_bar = PanelContainer.new()
	_fix_bar.visible = false
	root.add_child(_fix_bar)
	var fh := HBoxContainer.new()
	fh.add_theme_constant_override("separation", AiCopilotUI.scale(6))
	_fix_bar.add_child(fh)
	_fix_label = Label.new()
	_fix_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fix_label.clip_text = true
	_fix_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_fix_label.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	fh.add_child(_fix_label)
	var fix_btn := Button.new()
	fix_btn.text = "Fix it"
	fix_btn.tooltip_text = "Ask the agent to fix the errors from the last run (/fix)"
	fix_btn.focus_mode = Control.FOCUS_NONE
	fix_btn.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	fix_btn.pressed.connect(func():
		_fix_bar.visible = false
		_on_send("/fix"))
	fh.add_child(fix_btn)
	var fix_x := Button.new()
	fix_x.text = "✕"
	fix_x.flat = true
	fix_x.tooltip_text = "Dismiss"
	fix_x.focus_mode = Control.FOCUS_NONE
	fix_x.pressed.connect(func(): _fix_bar.visible = false)
	fh.add_child(fix_x)

	_ext_bar = VBoxContainer.new()
	_ext_bar.visible = false
	var em := MarginContainer.new()
	for side in ["left", "right"]:
		em.add_theme_constant_override("margin_" + side, AiCopilotUI.scale(8))
	em.add_theme_constant_override("margin_bottom", AiCopilotUI.scale(4))
	em.add_child(_ext_bar)
	root.add_child(em)
	_ext_status = Label.new()
	_ext_status.clip_text = true
	_ext_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_ext_status.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	_ext_bar.add_child(_ext_status)
	_ext_row = AiCopilotChangesRow.new()
	_ext_row.visible = false
	_ext_row.review_requested.connect(_review_checkpoint)
	_ext_row.undo_requested.connect(_undo_from)
	_ext_bar.add_child(_ext_row)

	_composer = AiCopilotComposer.new()
	_composer.commands = COMMANDS
	root.add_child(_composer)
	_composer.send.connect(func(t):
		_pending_images = _composer.take_attachments()
		_on_send(t))
	_composer.stop_requested.connect(stop)
	_composer.set_drop_handlers(_can_drop, _drop)
	_scroll.set_drag_forwarding(Callable(), _can_drop, _drop)
	_apply_style()

func _refresh_toolbar() -> void:
	var recent: PackedStringArray = []
	for m in _settings.get_value("recent_models"):
		recent.append(String(m))
	var cur := String(_settings.get_value("model"))
	if cur != "" and not (cur in recent):
		recent.insert(0, cur)
	_toolbar.set_models(cur, recent)
	_toolbar.set_chats(AiCopilotSessionStore.list_chats())
	_toolbar.set_chat_title(AiCopilotSessionStore.title_for(_history) if not _history.is_empty() else "")

func _on_editor_settings_changed() -> void:
	var es := EditorInterface.get_editor_settings()
	if es and es.check_changed_settings_in_group("interface/theme"):
		_queue_restyle()

func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_queue_restyle()

# The editor rebuilds its theme a moment after the setting changes, so wait,
# then restyle only if the colors actually changed.
func _queue_restyle() -> void:
	if _restyle_queued or not is_inside_tree():
		return
	_restyle_queued = true
	await get_tree().create_timer(0.3).timeout
	_restyle_queued = false
	var sig := AiCopilotPalette.signature()
	if sig == _style_sig:
		return
	_style_sig = sig
	AiCopilotPalette.refresh()
	_toolbar.apply_style()
	_composer.apply_style()
	_apply_style()
	var dock := get_parent()
	if dock and dock.get_class() == "EditorDock":
		dock.set("dock_icon", AiCopilotPalette.plugin_glyph())
	if _running:
		_rerender_after_turn = true
	else:
		_rerender()

func _apply_style() -> void:
	_todo_panel.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.surface(), Color(0, 0, 0, 0), 0, 12, 6, 0))
	_fix_bar.add_theme_stylebox_override("panel", AiCopilotPalette.box(Color(AiCopilotPalette.error(), 0.12), Color(AiCopilotPalette.error(), 0.5), 0, 10, 4, 0))
	_fix_label.add_theme_color_override("font_color", AiCopilotPalette.text())
	_ext_status.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	if _ext_row.cp_id != "":
		_ext_row.apply_style()
	_status_label.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	_usage_label.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	if not _last_todos.is_empty():
		_update_todos(_last_todos)

# ------------------------------------------------------------------ public

func open_settings(tab: String = "") -> void:
	_settings_dialog.mcp_state = [_mcp.is_running(), _mcp.last_error()]
	_settings_dialog.load_from(_settings)
	if tab != "":
		_settings_dialog.show_tab(tab)
	_settings_dialog.popup_centered_clamped(Vector2i(AiCopilotUI.scale(620), AiCopilotUI.scale(560)), 0.9)

func is_busy() -> bool:
	return _running

func stop() -> void:
	if _agent.is_busy():
		_agent.request_stop()
		_set_status("Stopping…")

# Insert text (e.g. a code selection from the script editor) into the composer.
func add_to_prompt(text: String, send_now: bool = false) -> void:
	if send_now and not _running:
		_on_send(text)
		return
	_composer.insert_text(text)
	_composer.focus_input()

func new_chat() -> void:
	await _stop_and_wait()
	AiCopilotSessionStore.save_chat(_chat_id, _history)
	_chat_id = AiCopilotSessionStore.new_id()
	AiCopilotSessionStore.set_current(_chat_id)
	_history = []
	_system_prompt = ""
	_update_todos([])
	_usage_label.text = ""
	_refresh_toolbar()
	_rerender()
	_composer.focus_input()

func _load_chat(id: String) -> void:
	if id == _chat_id:
		return
	await _stop_and_wait()
	AiCopilotSessionStore.save_chat(_chat_id, _history)
	_chat_id = id
	AiCopilotSessionStore.set_current(id)
	_history = AiCopilotSessionStore.load_chat(id)
	_system_prompt = ""
	_update_todos([])
	_usage_label.text = ""
	_refresh_toolbar()
	_rerender()

func _stop_and_wait() -> void:
	if _agent.is_busy():
		_agent.request_stop()
	var guard := 0
	while _running and guard < 600:
		await get_tree().process_frame
		guard += 1

# ------------------------------------------------------------------ sending

func _on_send(text: String) -> void:
	var t := text.strip_edges()
	if t == "":
		return
	if t.begins_with("/") and _slash_command(t):
		_restore_attachments()
		return
	var problem := _settings.setup_problem()
	if problem != "":
		_composer.set_text(t)
		_restore_attachments()
		_hide_welcome()
		_add_error(problem + "\n\nYour message is still in the box below; press Enter again once you're set up.", "setup")
		return
	var images := _pending_images
	_pending_images = []
	if not images.is_empty() and not _settings.vision_enabled():
		_composer.set_text(t)
		for img in images:
			_composer.add_image(img)
		_hide_welcome()
		_add_error("The current model isn't set up to see images. If it can (GPT-4o/5, Claude, Gemini, …), turn on “Model can see images” in Settings → Connection; otherwise remove the image.", "setup")
		return
	var msg := AiCopilotLLMTypes.Message.new("user", t if images.is_empty() else image_content(t, images))
	msg.context = AiCopilotRepoContext.editor_context()
	var mentioned := mention_context(t)
	if mentioned != "":
		msg.context += "\n\n" + mentioned
	if _plan_mode:
		msg.context += "\n\n" + PLAN_NOTE
	_hide_welcome()
	var bubble := _add_message("user")
	bubble.set_text(t)
	if not images.is_empty():
		bubble.add_images(images)
	_stick_to_bottom = true
	_scroll_to_bottom()
	if _running:
		if _plan_mode != _turn_plan:
			_deferred.append(msg)
		else:
			_agent.queue_user_message(msg)
		bubble.set_queued(true)
		_queued_bubbles.append(bubble)
		return
	_history.append(msg)
	_save()
	await _run_turn()

# Put images taken from the composer back when the message wasn't sent.
func _restore_attachments() -> void:
	for img in _pending_images:
		_composer.add_image(img)
	_pending_images = []

func _slash_command(t: String) -> bool:
	var arg := t.substr(t.find(" ") + 1).strip_edges() if t.contains(" ") else ""
	match t.to_lower().get_slice(" ", 0):
		"/new", "/clear":
			new_chat()
		"/settings":
			open_settings()
		"/retry", "/regenerate":
			_on_regenerate()
		"/stop":
			stop()
		"/undo":
			_hide_welcome()
			var ids := _chat_checkpoints()
			for k in range(ids.size() - 1, -1, -1):
				if AiCopilotCheckpoints.has_changes(ids[k]) and not bool(AiCopilotCheckpoints.get_manifest(ids[k]).get("reverted", false)):
					_undo_from(ids[k])
					return true
			_add_notice("There are no changes from this chat to undo.")
		"/fix":
			var r := AiCopilotGodotTools.last_run_report(40)
			if not bool(r["found"]) or int(r["errors"]) + int(r["warnings"]) == 0:
				_hide_welcome()
				_add_notice(String(r["text"]).get_slice("\n", 0) + (" — no errors were logged." if bool(r["found"]) else ""))
				return true
			_send_prompt(FIX_PROMPT, "Fix the errors from the last game run", "<game_log>\n%s\n</game_log>" % r["text"])
		"/plan":
			_plan_mode = true if arg != "" else not _plan_mode
			_toolbar.set_plan_mode(_plan_mode)
			_hide_welcome()
			_add_notice("Plan mode is on: the agent investigates and proposes a plan without changing anything." if _plan_mode else "Plan mode is off.")
			if arg != "" and _plan_mode:
				_on_send(arg)
		"/init":
			_send_prompt(INIT_PROMPT, "Write AGENTS.md for this project")
		"/compact":
			_compact_now()
		"/model":
			if arg == "":
				_hide_welcome()
				_add_notice("Current model: %s. Use /model <name> to switch." % String(_settings.get_value("model")))
			else:
				_hide_welcome()
				_on_model_selected(arg)
		"/copy":
			_on_menu_action("copy")
		"/help":
			_hide_welcome()
			var lines := PackedStringArray()
			for c in COMMANDS:
				lines.append("%s — %s" % [c["name"], c["desc"]])
			_add_notice("\n".join(lines))
		_:
			return false
	return true

# Send a canned instruction, shown in the chat as a short line.
func _send_prompt(prompt: String, shown: String, extra_context: String = "") -> void:
	if _running:
		_add_notice("Wait until the agent is done, or press Stop.")
		return
	var problem := _settings.setup_problem()
	if problem != "":
		_hide_welcome()
		_add_error(problem, "setup")
		return
	var msg := AiCopilotLLMTypes.Message.new("user", prompt)
	msg.context = AiCopilotRepoContext.editor_context()
	if extra_context != "":
		msg.context += "\n\n" + extra_context
	if _plan_mode:
		msg.context += "\n\n" + PLAN_NOTE
	_hide_welcome()
	_add_message("user").set_text(shown if shown != "" else prompt)
	_stick_to_bottom = true
	_scroll_to_bottom()
	_history.append(msg)
	_save()
	await _run_turn()

func _compact_now() -> void:
	if _running or _history.size() < 4:
		_hide_welcome()
		_add_notice("Nothing to summarize yet." if not _running else "Wait until the agent is done.")
		return
	_running = true
	_composer.set_busy(true)
	_set_status("Summarizing the conversation…")
	var ok: bool = await AiCopilotCompactor.new().compact(_history, _client)
	_running = false
	_composer.set_busy(false)
	_set_status("")
	if ok:
		_save()
		_rerender()
		_add_notice("The conversation so far was summarized to free up context.")
	else:
		_add_notice("Couldn't summarize the conversation (see the log).")

# The contents of files mentioned as @res://path, for the model.
static func mention_context(text: String) -> String:
	var re := RegEx.create_from_string("@(res://[^\\s,;)\\]]+)")
	var out := PackedStringArray()
	var seen := {}
	var budget := 60000
	for m in re.search_all(text):
		var p := m.get_string(1).rstrip(".:!?'\"")
		if seen.has(p) or AiCopilotToolPath.is_self_blocked(p):
			continue
		seen[p] = true
		if DirAccess.dir_exists_absolute(p):
			var names := PackedStringArray()
			var d := DirAccess.open(p)
			if d:
				for sd in d.get_directories():
					names.append(sd + "/")
				for f in d.get_files():
					if not (f.ends_with(".import") or f.ends_with(".uid")):
						names.append(f)
			out.append("<folder path=\"%s\">\n%s\n</folder>" % [p, "\n".join(names.slice(0, 200))])
			continue
		if not FileAccess.file_exists(p):
			continue
		if p.get_extension().to_lower() in AiCopilotFSTools.BINARY_EXTS:
			out.append("<file path=\"%s\">(binary file)</file>" % p)
			continue
		var t := FileAccess.get_file_as_string(p)
		if t.length() > budget:
			out.append("<file path=\"%s\">(%d characters; too large to attach, read it with read_file)</file>" % [p, t.length()])
			continue
		budget -= t.length()
		out.append("<file path=\"%s\">\n%s\n</file>" % [p, t])
	if out.is_empty():
		return ""
	return "Files the user mentioned:\n" + "\n".join(out)

func _run_turn() -> void:
	if _running:
		return
	_running = true
	_composer.set_busy(true)
	AiCopilotEditorTools.save_open_editors()
	if _system_prompt == "":
		_system_prompt = _repo.build_system_prompt(_registry)
	_agent.set_system_prompt(_system_prompt)
	_agent.set_approve_mode(_approve_mode)
	_live = null
	var starter := _turn_starter()
	# An external agent's changes so far move into the chat, before this turn.
	var ext_id := AiCopilotCheckpoints.active_id() if AiCopilotCheckpoints.active_kind() == "external" else ""
	var cp := AiCopilotCheckpoints.begin(starter.text().get_slice("\n", 0).left(80) if starter else "Turn")
	if ext_id != "":
		if AiCopilotCheckpoints.has_changes(ext_id):
			if starter:
				starter.checkpoint = (starter.checkpoint + "," + ext_id).trim_prefix(",")
			_add_changes_row(ext_id)
		_ext_row.cp_id = ""
		_ext_row.visible = false
	if starter:
		starter.checkpoint = (starter.checkpoint + "," + cp).trim_prefix(",")
	var plan_turn := _plan_mode
	_turn_plan = plan_turn
	_last_reason = ""
	await _agent.run(_history, {"read_only": plan_turn})
	var finished := AiCopilotCheckpoints.finish() if AiCopilotCheckpoints.active_id() == cp else AiCopilotCheckpoints.get_manifest(cp)
	if finished.is_empty() and starter:
		starter.checkpoint = ",".join(PackedStringArray(Array(starter.checkpoint.split(",", false)).filter(func(x): return x != cp)))
	if _live_ok():
		_live.set_busy(false)
		if not _live.has_content():
			_live.queue_free()
	_live = null
	for id in _approval_cards:
		var card = _approval_cards[id]
		if is_instance_valid(card) and not card.is_decided():
			card.cancel()
	_approval_cards.clear()
	_running = false
	_composer.set_busy(false)
	_set_status("")
	if not finished.is_empty():
		_add_changes_row(cp)
	if plan_turn and _last_reason == "final_text":
		_add_implement_row()
	_request_attention()
	_save()
	if _rerender_after_turn:
		_rerender_after_turn = false
		_rerender()
	# Messages sent while the agent was finishing up.
	var q := _agent.take_queued()
	q.append_array(_deferred)
	_deferred = []
	if not q.is_empty():
		_history.append_array(q)
		_on_queued_sent(q)
		await _run_turn()

func _on_queued_sent(_msgs: Array) -> void:
	for b in _queued_bubbles:
		if is_instance_valid(b):
			b.set_queued(false)
	_queued_bubbles.clear()

func _on_regenerate() -> void:
	if _running:
		return
	var idx := _history.size() - 1
	while idx >= 0:
		var m: AiCopilotLLMTypes.Message = _history[idx]
		if m.role == "user" and not m.hidden:
			break
		idx -= 1
	if idx < 0:
		return
	_history.resize(idx + 1)
	_rerender()
	await _run_turn()

func _retry() -> void:
	if _running:
		return
	if _history.is_empty():
		return
	await _run_turn()

func _on_model_selected(m: String) -> void:
	_settings.set_value("model", m)
	_remember_model(m)
	_refresh_toolbar()
	_add_notice("Switched model to %s" % m)

func _remember_model(m: String) -> void:
	if m == "":
		return
	var recent: Array = (_settings.get_value("recent_models") as Array).duplicate()
	recent.erase(m)
	recent.insert(0, m)
	_settings.set_value("recent_models", recent.slice(0, 8))

# ------------------------------------------------------------------ agent events

func _live_ok() -> bool:
	return _live != null and is_instance_valid(_live) and not _live.is_queued_for_deletion()

func _ensure_live() -> AiCopilotChatMessage:
	if not _live_ok():
		_live = _add_message("assistant")
	return _live

func _on_step_started(_step: int, _max: int) -> void:
	if not _live_ok() or _live.has_content():
		_live = _add_message("assistant")
	_live.set_busy(true, "Thinking…")
	_scroll_to_bottom()

func _on_text_delta(t: String) -> void:
	if not _running:
		return
	var b := _ensure_live()
	b.set_busy(false)
	b.append_text(t)
	_scroll_to_bottom()

func _on_reasoning_delta(t: String) -> void:
	if not _running:
		return
	var b := _ensure_live()
	b.set_busy(true, "Thinking…")
	b.append_reasoning(t)
	_scroll_to_bottom()

func _on_assistant_message(msg: AiCopilotLLMTypes.Message) -> void:
	var b := _ensure_live()
	b.set_busy(false)
	if msg.reasoning != "" and b._reason_raw == "":
		b.set_reasoning(msg.reasoning)
	b.set_text(msg.text())
	_scroll_to_bottom()

func _on_tool_started(call: AiCopilotLLMTypes.ToolCall) -> void:
	var b := _ensure_live()
	b.set_busy(false)
	b.add_tool_row(call, true)
	_scroll_to_bottom()

func _on_tool_approve(call: AiCopilotLLMTypes.ToolCall) -> void:
	var view := AiCopilotToolView.new()
	view.set_call(call)
	view.accept.connect(func(c): _agent.approve(c.id))
	view.accept_all.connect(func(c):
		_agent.approve_all_for_turn(c.id)
		_add_notice("Approving all changes until this request is done."))
	view.rejected_with_feedback.connect(func(c, fb): _agent.reject(c.id, fb))
	_ensure_live().add_approval_card(call, view)
	_approval_cards[call.id] = view
	_stick_to_bottom = true
	_scroll_to_bottom()
	attention_needed.emit()

func _on_tool_completed(call: AiCopilotLLMTypes.ToolCall, result: AiCopilotLLMTypes.ToolResult) -> void:
	_ensure_live().set_tool_result(call, result)
	if call.name == "todowrite" and result.data.has("todos"):
		_update_todos(result.data["todos"])
	_save()

func _on_error(message: String, kind: String) -> void:
	_add_error(message, kind)

func _add_error(message: String, kind: String) -> void:
	var card := _add_message("error")
	card.set_error(message, kind)
	card.action_requested.connect(_on_card_action.bind(card))
	_stick_to_bottom = true
	_scroll_to_bottom()

func _on_card_action(act: String, card: AiCopilotChatMessage) -> void:
	match act:
		"retry":
			if not _running:
				card.queue_free()
				_retry()
		"settings":
			open_settings()
		"log":
			DirAccess.make_dir_recursive_absolute(AiCopilotLogger.log_dir())
			OS.shell_open(ProjectSettings.globalize_path(AiCopilotLogger.log_dir()))

func _add_notice(text: String) -> void:
	var n := _add_message("notice")
	n.set_notice(text)
	_scroll_to_bottom()

func _set_status(text: String) -> void:
	if _status_label:
		_status_label.text = text
	if _live_ok() and text != "" and _live.get_text() == "":
		_live.set_busy(_live._busy, text)

func _on_usage(u: AiCopilotLLMTypes.Usage) -> void:
	if u == null or u.prompt_tokens <= 0:
		return
	var ctx := int(_settings.get_value("model_context_window"))
	var used := u.prompt_tokens + u.completion_tokens
	_usage_label.text = "%s / %s" % [_k(used), _k(ctx)] if ctx > 0 else _k(used)
	_usage_label.tooltip_text = "Context used by the last request: %d tokens (prompt %d + reply %d). Older messages are summarized automatically near the limit." % [used, u.prompt_tokens, u.completion_tokens]
	var frac := float(used) / float(ctx) if ctx > 0 else 0.0
	_usage_label.add_theme_color_override("font_color", AiCopilotPalette.warning() if frac > 0.7 else AiCopilotPalette.text_faint())

static func _k(n: int) -> String:
	if n >= 1000:
		return "%.1fk" % (n / 1000.0)
	return str(n)

# ------------------------------------------------------------------ rendering

func _add_message(role: String) -> AiCopilotChatMessage:
	var b := AiCopilotChatMessage.new()
	b.set_role(role)
	_messages_box.add_child(b)
	return b

func _rerender() -> void:
	for c in _messages_box.get_children():
		_messages_box.remove_child(c)
		c.queue_free()
	_welcome = null
	_live = null
	if _history.is_empty():
		_show_welcome()
		return
	var results := {}
	for m in _history:
		if m.role == "tool":
			results[m.tool_call_id] = m
	var pending_cps := ""
	for m in _history:
		match m.role:
			"user":
				if m.hidden:
					continue
				# The previous turn's changes go right after its last reply.
				_flush_changes_rows(pending_cps)
				pending_cps = ""
				var ub := _add_message("user")
				ub.set_text(m.text())
				if m.content is Array:
					ub.add_images(images_of(m.content))
				var own := PackedStringArray()
				for id in m.checkpoint.split(",", false):
					# An external agent's changes from before this message.
					if String(AiCopilotCheckpoints.get_manifest(id).get("kind", "")) == "external":
						_flush_changes_rows(id)
					else:
						own.append(id)
				pending_cps = ",".join(own)
			"summary":
				_add_message("summary").set_summary(m.text())
				_flush_changes_rows(m.checkpoint)
			"assistant":
				var text: String = m.text()
				if text.strip_edges() == "" and m.tool_calls.is_empty() and m.reasoning == "":
					continue
				var b := _add_message("assistant")
				if m.reasoning != "":
					b.set_reasoning(m.reasoning)
				if text.strip_edges() != "":
					b.set_text(text)
				for tc in m.tool_calls:
					b.add_tool_row(tc, false)
					var r = results.get(tc.id, null)
					if r != null:
						b.set_tool_result(tc, AiCopilotLLMTypes.ToolResult.new(String(r.text()).trim_prefix("[ERROR] "), r.is_error))
	_flush_changes_rows(pending_cps)
	_stick_to_bottom = true
	_scroll_to_bottom()

func _show_welcome() -> void:
	if _welcome != null and is_instance_valid(_welcome):
		_welcome.queue_free()
	var mc := MarginContainer.new()
	for side in ["left", "right"]:
		mc.add_theme_constant_override("margin_" + side, AiCopilotUI.scale(14))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", AiCopilotUI.scale(10))
	mc.add_child(v)
	var title := Label.new()
	title.text = "AI Copilot"
	title.add_theme_font_size_override("font_size", int(AiCopilotUI.fs_body() * 1.5))
	title.add_theme_color_override("font_color", AiCopilotPalette.text())
	v.add_child(title)
	var sub := Label.new()
	sub.text = "An AI agent that works on this project with you: it reads and edits scripts, builds scenes, runs the game and fixes errors."
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
	sub.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
	v.add_child(sub)
	var problem := _settings.setup_problem()
	if problem != "":
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", AiCopilotPalette.box(Color(AiCopilotPalette.accent(), 0.10), AiCopilotPalette.accent(), 8, 12, 10))
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", AiCopilotUI.scale(8))
		card.add_child(cv)
		var h := Label.new()
		h.text = "Connect a model to get started"
		h.add_theme_color_override("font_color", AiCopilotPalette.text())
		cv.add_child(h)
		var d := Label.new()
		d.text = "Pick a provider (OpenAI, Anthropic, OpenRouter, Gemini, a local Ollama/LM Studio, …), paste an API key and choose a model. " + problem
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
		d.add_theme_color_override("font_color", AiCopilotPalette.text_dim())
		cv.add_child(d)
		var btn := Button.new()
		btn.text = "Open Settings"
		btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var ic := AiCopilotPalette.icon("Tools")
		if ic:
			btn.icon = ic
		btn.pressed.connect(open_settings)
		cv.add_child(btn)
		v.add_child(card)
	var try_l := Label.new()
	try_l.text = "Try:"
	try_l.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	try_l.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	v.add_child(try_l)
	for ex in EXAMPLES:
		var b := Button.new()
		b.text = ex[0]
		b.tooltip_text = ex[1]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
		var prompt: String = ex[1]
		b.pressed.connect(func(): _on_send(prompt))
		v.add_child(b)
	var tip := Label.new()
	tip.text = "Tips: “Ask” mode shows every change for approval; switch to “Auto” in the toolbar to let it work uninterrupted. Drag files or nodes into the message box to reference them. Type /help for commands."
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	tip.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	v.add_child(tip)
	_messages_box.add_child(mc)
	_welcome = mc

func _hide_welcome() -> void:
	if _welcome != null and is_instance_valid(_welcome):
		_welcome.queue_free()
	_welcome = null

func _update_todos(todos) -> void:
	_last_todos = todos if todos is Array else []
	for c in _todo_list.get_children():
		c.queue_free()
	if not (todos is Array) or todos.is_empty():
		_todo_panel.visible = false
		return
	var done := 0
	for t in todos:
		if t is Dictionary and String(t.get("status", "")) == "completed":
			done += 1
	_todo_panel.visible = done < todos.size()
	var header := Label.new()
	header.text = "Plan  %d/%d" % [done, todos.size()]
	header.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	header.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	_todo_list.add_child(header)
	for t in todos:
		if not (t is Dictionary):
			continue
		var status := String(t.get("status", "pending"))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var mark := Label.new()
		mark.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
		var color := AiCopilotPalette.text_dim()
		match status:
			"completed":
				mark.text = "✓"
				mark.add_theme_color_override("font_color", AiCopilotPalette.success())
				color = AiCopilotPalette.text_faint()
			"in_progress":
				mark.text = "▸"
				mark.add_theme_color_override("font_color", AiCopilotPalette.warning())
				color = AiCopilotPalette.text()
			"cancelled":
				mark.text = "✕"
				mark.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
				color = AiCopilotPalette.text_faint()
			_:
				mark.text = "○"
				mark.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
		row.add_child(mark)
		var lbl := Label.new()
		lbl.text = String(t.get("content", ""))
		lbl.add_theme_font_size_override("font_size", AiCopilotUI.fs_small())
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_color_override("font_color", color)
		row.add_child(lbl)
		_todo_list.add_child(row)

func _scroll_to_bottom() -> void:
	if _scroll == null or not _stick_to_bottom:
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if _scroll and _stick_to_bottom:
		var bar := _scroll.get_v_scroll_bar()
		_scroll.scroll_vertical = int(bar.max_value)

# ------------------------------------------------------------------ persistence & menu

func _save() -> void:
	AiCopilotSessionStore.save_chat(_chat_id, _history)
	_toolbar.set_chats(AiCopilotSessionStore.list_chats())
	_toolbar.set_chat_title(AiCopilotSessionStore.title_for(_history) if not _history.is_empty() else "")

func _on_menu_action(act: String) -> void:
	match act:
		"copy":
			DisplayServer.clipboard_set(_as_markdown())
			_add_notice("Chat copied to the clipboard as Markdown.")
		"logs":
			DirAccess.make_dir_recursive_absolute(AiCopilotLogger.log_dir())
			OS.shell_open(ProjectSettings.globalize_path(AiCopilotLogger.log_dir()))
		"issue":
			OS.shell_open(AiCopilotConst.ISSUES_URL)
		"help":
			OS.shell_open(AiCopilotConst.REPO_URL + "#troubleshooting")
		"undo":
			_slash_command("/undo")
		"init":
			_slash_command("/init")
		"mcp":
			open_settings("Integrations")
		"delete":
			await _stop_and_wait()
			AiCopilotSessionStore.delete_chat(_chat_id)
			_history = []
			_chat_id = AiCopilotSessionStore.new_id()
			_system_prompt = ""
			_update_todos([])
			_refresh_toolbar()
			_rerender()

func _as_markdown() -> String:
	var out := PackedStringArray()
	for m in _history:
		match m.role:
			"user":
				if not m.hidden:
					out.append("**You:** " + m.text())
			"assistant":
				var parts := PackedStringArray()
				if m.text().strip_edges() != "":
					parts.append(m.text())
				for tc in m.tool_calls:
					parts.append("- _%s_" % AiCopilotToolSummary.describe(tc, true))
				if parts.size() > 0:
					out.append("**AI Copilot:** " + "\n".join(parts))
			"summary":
				out.append("_(earlier messages summarized)_\n" + m.text())
	return "\n\n".join(out)

func _on_settings_saved() -> void:
	var data := _settings_dialog.collect()
	for key in data:
		_settings.set_value(key, data[key])
	apply_settings()

# Re-read settings after they changed (tools, system prompt, toolbar).
func apply_settings() -> void:
	_remember_model(String(_settings.get_value("model")))
	AiCopilotLogger.set_verbose(bool(_settings.get_value("verbose_logging")))
	_approve_mode = bool(_settings.get_value("approve_default"))
	_toolbar.set_approve_mode(_approve_mode)
	_agent.set_approve_mode(_approve_mode)
	if not _running:
		_registry = _build_registry()
		_agent.set_registry(_registry)
		_mcp.set_registry(_registry)
	_apply_mcp_settings()
	_system_prompt = ""
	_refresh_toolbar()
	if _history.is_empty():
		_rerender()

# ------------------------------------------------------------------ drag & drop

func _can_drop(_at: Vector2, data) -> bool:
	return data is Dictionary and String(data.get("type", "")) in ["files", "nodes", "resource", "script_list_element"]

func _drop(_at: Vector2, data) -> void:
	var refs := PackedStringArray()
	match String(data.get("type", "")):
		"files":
			for f in data.get("files", []):
				var img := _load_image_file(String(f)) if _settings.vision_enabled() else null
				if img:
					_composer.add_image(img)
				else:
					refs.append("@" + String(f))
		"resource":
			var r = data.get("resource")
			if r is Resource and r.resource_path != "":
				refs.append("@" + r.resource_path)
		"nodes":
			var root := EditorInterface.get_edited_scene_root() if Engine.is_editor_hint() else null
			for p in data.get("nodes", []):
				var n := get_tree().root.get_node_or_null(p)
				if n and root:
					refs.append("node `%s` (%s) in %s" % [root.get_path_to(n), n.get_class(), root.scene_file_path])
		"script_list_element":
			var se = data.get("script_list_element")
			if se and se.has_method("get_base_editor"):
				var s := EditorInterface.get_script_editor().get_current_script()
				if s:
					refs.append("@" + s.resource_path)
	if refs.size() > 0:
		_composer.insert_text(", ".join(refs) + " ")
		_composer.focus_input()

# ------------------------------------------------------------------ checkpoints

# The user message that started the current turn.
func _turn_starter() -> AiCopilotLLMTypes.Message:
	for k in range(_history.size() - 1, -1, -1):
		var m: AiCopilotLLMTypes.Message = _history[k]
		if m.role == "user" and not m.hidden:
			return m
	return null

func _chat_checkpoints() -> Array:
	var out := []
	for m in _history:
		if (m.role == "user" or m.role == "summary") and m.checkpoint != "":
			for id in m.checkpoint.split(",", false):
				out.append(id)
	return out

func _flush_changes_rows(ids: String) -> void:
	for id in ids.split(",", false):
		if AiCopilotCheckpoints.exists(id):
			_add_changes_row(id)

func _add_changes_row(id: String) -> void:
	var row := AiCopilotChangesRow.new()
	_messages_box.add_child(row)
	row.setup(id)
	row.review_requested.connect(_review_checkpoint)
	row.undo_requested.connect(_undo_from)
	_scroll_to_bottom()

func _review_checkpoint(id: String) -> void:
	_review.show_checkpoint(id)

# Undo the changes of checkpoint `id` and of every later turn in this chat.
func _undo_from(id: String) -> void:
	if _running:
		_add_notice("Wait until the agent is done (or press Stop) before undoing changes.")
		return
	var candidates := _chat_checkpoints()
	if not (id in candidates):
		candidates.append(id)
	var ids := AiCopilotCheckpoints.ids_from(id, candidates)
	if ids.is_empty():
		return
	# Unsaved edits in open tabs would be lost when the files are reloaded;
	# saved, they show up below as changes made since.
	AiCopilotEditorTools.save_open_editors()
	var plan := AiCopilotCheckpoints.plan_undo(ids)
	var files: Array = plan["files"]
	var names := PackedStringArray()
	for f in files.slice(0, 8):
		names.append(String(f).trim_prefix("res://"))
	var txt := "Undo the agent's changes%s?\n\n%s%s" % [
		"" if ids.size() == 1 else " from this request and %d later one%s" % [ids.size() - 1, "" if ids.size() == 2 else "s"],
		"\n".join(names), ("\n… and %d more" % (files.size() - 8)) if files.size() > 8 else ""]
	if not (plan["settings"] as Array).is_empty():
		txt += "\nProject settings: " + ", ".join(PackedStringArray(plan["settings"]))
	var conflicts: Array = plan["conflicts"]
	if not conflicts.is_empty():
		var cn := PackedStringArray()
		for c in conflicts.slice(0, 5):
			cn.append(String(c).trim_prefix("res://"))
		txt += "\n\n⚠ Changed since then (those later edits will be lost too): " + ", ".join(cn) + (" … and %d more" % (conflicts.size() - 5) if conflicts.size() > 5 else "")
	var lost: Array = plan.get("cant_restore", [])
	if not lost.is_empty():
		var ln := PackedStringArray()
		for c in lost.slice(0, 5):
			ln.append(String(c).trim_prefix("res://"))
		txt += "\n\n⚠ Too large to keep a copy of, so these stay as they are: " + ", ".join(ln)
	txt += "\n\nShell commands can't be undone."
	_confirm.title = "Undo changes"
	_confirm.dialog_text = txt
	_confirm.ok_button_text = "Undo changes"
	for c in _confirm.confirmed.get_connections():
		_confirm.confirmed.disconnect(c["callable"])
	_confirm.confirmed.connect(_do_undo.bind(ids), CONNECT_ONE_SHOT)
	_confirm.popup_centered()

func _do_undo(ids: Array) -> void:
	var report := AiCopilotCheckpoints.undo(ids)
	var restored: Array = report["restored"]
	var removed: Array = report["removed"]
	var failed: Array = report["failed"]
	var settings: Array = report["settings"]
	for row in _messages_box.get_children():
		if row is AiCopilotChangesRow and row.cp_id in ids:
			row.refresh()
	if _ext_row.cp_id != "" and _ext_row.cp_id in ids:
		_ext_row.refresh()
	var parts := PackedStringArray()
	if restored.size() > 0:
		parts.append("restored %d file%s" % [restored.size(), "" if restored.size() == 1 else "s"])
	if removed.size() > 0:
		parts.append("removed %d new file%s" % [removed.size(), "" if removed.size() == 1 else "s"])
	if settings.size() > 0:
		parts.append("reverted %d setting%s" % [settings.size(), "" if settings.size() == 1 else "s"])
	var msg := "Undid the changes: " + (", ".join(parts) if parts.size() > 0 else "nothing to do") + "."
	if failed.size() > 0:
		msg += " ⚠ Couldn't restore: " + ", ".join(PackedStringArray(failed))
	_hide_welcome()
	_add_notice(msg)
	# Tell the model, so it doesn't assume its earlier edits are still there.
	if not _history.is_empty():
		var note := PackedStringArray(["[Automatic note] The user undid file changes from earlier in this chat."])
		if restored.size() > 0:
			note.append("Restored to their previous content: " + ", ".join(PackedStringArray(restored)) + ".")
		if removed.size() > 0:
			note.append("Deleted (they didn't exist before): " + ", ".join(PackedStringArray(removed)) + ".")
		if settings.size() > 0:
			note.append("Project settings reverted: " + ", ".join(PackedStringArray(settings)) + ".")
		note.append("Those changes no longer exist; read files again before editing them.")
		var m := AiCopilotLLMTypes.Message.new("user", " ".join(note))
		m.hidden = true
		_history.append(m)
		_save()

# ------------------------------------------------------------------ plan mode

func _add_implement_row() -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", AiCopilotUI.scale(8))
	var b := Button.new()
	b.text = "Implement this plan"
	b.tooltip_text = "Leave Plan mode and let the agent make the changes (in %s mode)" % ("Ask" if _approve_mode else "Auto")
	b.focus_mode = Control.FOCUS_NONE
	var ic := AiCopilotPalette.icon("Play")
	if ic:
		b.icon = ic
	b.pressed.connect(func():
		if _running:
			return
		_plan_mode = false
		_toolbar.set_plan_mode(false)
		h.queue_free()
		_on_send("Implement the plan."))
	h.add_child(b)
	var l := Label.new()
	l.text = "or reply to change the plan"
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.add_theme_font_size_override("font_size", AiCopilotUI.fs_tiny())
	l.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	h.add_child(l)
	_messages_box.add_child(h)
	_scroll_to_bottom()

# ------------------------------------------------------------------ attention

# Flash the taskbar entry when the agent finishes or needs approval while the
# user is in another window.
func _request_attention() -> void:
	var w := get_window()
	if w and not w.has_focus():
		DisplayServer.window_request_attention(w.get_window_id())

# ------------------------------------------------------------------ last game run

# Notice when a game the user started from the editor stops, and offer to fix
# what it logged.
func _watch_game() -> void:
	if not Engine.is_editor_hint():
		return
	var playing := EditorInterface.is_playing_scene()
	if playing and not _was_playing:
		_play_started = int(Time.get_unix_time_from_system())
		_fix_bar.visible = false
	elif _was_playing and not playing:
		_check_last_run.call_deferred()
	_was_playing = playing

func _check_last_run() -> void:
	await get_tree().create_timer(0.6).timeout
	var r := AiCopilotGodotTools.last_run_report(10)
	if not bool(r["found"]) or int(r["mtime"]) < _play_started - 2:
		return
	var e := int(r["project_errors"])
	if e == 0:
		return
	_fix_label.text = "⚠ The game logged %d error%s" % [e, "" if e == 1 else "s"]
	_fix_label.tooltip_text = String(r["text"]).left(1500)
	_fix_bar.visible = true

# ------------------------------------------------------------------ MCP server

func _apply_mcp_settings() -> void:
	if _mcp == null:
		return
	var on := bool(_settings.get_value("mcp_enabled"))
	var port := int(_settings.get_value("mcp_port"))
	_mcp.token = String(_settings.get_value("mcp_token")) if bool(_settings.get_value("mcp_require_token")) else ""
	if on and not (_mcp.is_running() and _mcp.port() == port):
		_mcp.start(port)
	elif not on and _mcp.is_running():
		_mcp.stop()
	_update_mcp_status()

func _update_mcp_status() -> void:
	if _ext_bar == null:
		return
	var on := bool(_settings.get_value("mcp_enabled"))
	_ext_bar.visible = on
	if not on:
		return
	if not _mcp.is_running():
		_ext_status.text = "⚠ MCP server off: " + _mcp.last_error()
		_ext_status.tooltip_text = _mcp.last_error()
		_ext_status.add_theme_color_override("font_color", AiCopilotPalette.warning())
		return
	_ext_status.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
	if _mcp.calls_total == 0:
		_ext_status.text = "MCP server ready on port %d" % _mcp.port()
	else:
		_ext_status.text = "%s · %d tool call%s" % [_mcp.last_client if _mcp.last_client != "" else "MCP client", _mcp.calls_total, "" if _mcp.calls_total == 1 else "s"]
	_ext_status.tooltip_text = "External agents (Claude Code, Cursor, VS Code, …) can use the Godot tools at %s. See Settings → Integrations." % _mcp.url()

func _on_mcp_tool_called(client: String, tool: String, args: Dictionary, result: AiCopilotLLMTypes.ToolResult, _ms: int) -> void:
	var call := AiCopilotLLMTypes.ToolCall.new("", tool, JSON.stringify(args))
	_update_mcp_status()
	_ext_status.text += " · last: " + AiCopilotToolSummary.describe(call, true) + (" (failed)" if result.is_error else "")
	if AiCopilotCheckpoints.active_kind() == "external":
		var id := AiCopilotCheckpoints.active_id()
		if _ext_row.cp_id != id:
			_ext_row.setup(id)
		else:
			_ext_row.refresh()
		_ext_row.apply_style()

# ------------------------------------------------------------------ images

# Message content with text plus images, in the OpenAI-compatible format.
static func image_content(text: String, images: Array) -> Array:
	var parts: Array = [{"type": "text", "text": text}]
	for img in images:
		var im: Image = img
		var url := ""
		if im.detect_alpha() != Image.ALPHA_NONE:
			url = "data:image/png;base64," + Marshalls.raw_to_base64(im.save_png_to_buffer())
		else:
			url = "data:image/jpeg;base64," + Marshalls.raw_to_base64(im.save_jpg_to_buffer(0.88))
		parts.append({"type": "image_url", "image_url": {"url": url}})
	return parts

static func images_of(content: Array) -> Array:
	var out := []
	for p in content:
		if not (p is Dictionary) or String(p.get("type", "")) != "image_url":
			continue
		var url := String((p.get("image_url", {}) as Dictionary).get("url", ""))
		var comma := url.find(",")
		if not url.begins_with("data:image/") or comma == -1:
			continue
		var bytes := Marshalls.base64_to_raw(url.substr(comma + 1))
		var img := Image.new()
		var err := img.load_png_from_buffer(bytes) if url.begins_with("data:image/png") else img.load_jpg_from_buffer(bytes)
		if err == OK:
			out.append(img)
	return out

static func _load_image_file(path: String) -> Image:
	var ext := path.get_extension().to_lower()
	if not (ext in ["png", "jpg", "jpeg", "webp"]):
		return null
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	match ext:
		"png": err = img.load_png_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
		_: err = img.load_jpg_from_buffer(bytes)
	return img if err == OK else null
