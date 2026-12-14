@tool
class_name AiCopilotSettings
extends RefCounted

signal setting_changed(key: String, value)

# Settings are global (stored next to the editor's own settings), so the
# provider, key and model are configured once and shared by every project.
# 1.0.x stored them per project in user://; those are migrated on first run.

const KEYS := {
	"provider": AiCopilotProviders.DEFAULT_PROVIDER_ID,
	"base_url": "",
	"endpoint": AiCopilotConst.DEFAULT_ENDPOINT,
	"model": "",
	"vision_model": "",
	"vision": false,
	"model_context_window": 128000,
	"api_key": "",
	# < 0 means "don't send" (use the provider's default). Many current models
	# (OpenAI GPT-5/o-series, Claude 5.x) reject any explicit temperature.
	"temperature": -1.0,
	"max_tokens": 16384,
	"approve_default": true,
	"allow_shell": true,
	"compact_threshold": AiCopilotConst.COMPACT_THRESHOLD_DEFAULT,
	"verbose_logging": false,
	"stream": true,
	"open_edited_files": true,
	"auto_continue": true,
	"custom_instructions": "",
	"recent_models": [],
	# MCP server for external agents (Claude Code, Cursor, …).
	"mcp_enabled": false,
	"mcp_port": 6550,
	"mcp_require_token": false,
	"mcp_token": "",
}

const SCHEMA_VERSION := 2

# Unsaved values that take precedence over the stored ones (used by Settings
# to test a connection before you press Save).
var overrides: Dictionary = {}

var _config := ConfigFile.new()
var _salt: PackedByteArray = PackedByteArray()
var _path := ""

func _init() -> void:
	var dir := config_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	_path = dir.path_join("settings.cfg")
	_salt = AiCopilotSalt.ensure_salt(dir.path_join(".salt"))
	var err := _config.load(_path)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_error("[ai_copilot] settings load err=%d" % err)
	if err == ERR_FILE_NOT_FOUND:
		_import_legacy_project_settings()
	_migrate()

# Where settings live. AICOPILOT_CONFIG_DIR overrides it (used by tests).
static func config_dir() -> String:
	var env := OS.get_environment("AICOPILOT_CONFIG_DIR")
	if env != "":
		return env
	if Engine.is_editor_hint():
		var paths := EditorInterface.get_editor_paths()
		if paths:
			return paths.get_config_dir().path_join("ai_copilot")
	return OS.get_user_data_dir().path_join("ai_copilot")

func file_path() -> String:
	return _path

# 1.0.x kept settings per project in user://ai_copilot/settings.cfg with the key
# XOR'd against a per-project salt. Import them once.
func _import_legacy_project_settings() -> void:
	if not FileAccess.file_exists(AiCopilotConst.SETTINGS_FILE):
		return
	var old := ConfigFile.new()
	if old.load(AiCopilotConst.SETTINGS_FILE) != OK:
		return
	if old.has_section("general"):
		for k in old.get_section_keys("general"):
			_config.set_value("general", k, old.get_value("general", k))
	var enc := String(old.get_value("secrets", "api_key", ""))
	if enc != "" and FileAccess.file_exists(AiCopilotConst.SALT_FILE):
		var old_salt := FileAccess.get_file_as_bytes(AiCopilotConst.SALT_FILE)
		if old_salt.size() == 32:
			var key := _xor(Marshalls.base64_to_raw(enc), old_salt).get_string_from_utf8()
			_config.set_value("secrets", "api_key", _xor_encrypt(key))
	_config.save(_path)
	AiCopilotLogger.info("imported legacy per-project settings into %s" % _path)

func _migrate() -> void:
	var changed := false
	var ver := int(_config.get_value("meta", "schema", 1))
	# Pre-provider installs stored a raw `endpoint` with no `provider` key.
	if not _config.has_section_key("general", "provider"):
		var ep := String(_config.get_value("general", "endpoint", "")).strip_edges()
		if ep != "":
			var matched := ""
			for p in AiCopilotProviders.all():
				if String(p.get("base_url", "")) != "" and ep.rstrip("/") == String(p["base_url"]):
					matched = String(p["id"])
					break
			if matched != "":
				_config.set_value("general", "provider", matched)
			else:
				_config.set_value("general", "provider", "custom")
				_config.set_value("general", "base_url", ep)
			changed = true
	if ver < 2:
		# 1.0 defaults that break or cripple current models: an explicit
		# temperature (rejected by GPT-5 / Claude 5.x), a 4k output cap (truncates
		# whole-file writes mid-JSON) and a 32k context window (constant compaction).
		if _config.has_section_key("general", "temperature") and is_equal_approx(float(_config.get_value("general", "temperature")), 0.2):
			_config.set_value("general", "temperature", -1.0)
		if _config.has_section_key("general", "max_tokens") and int(_config.get_value("general", "max_tokens")) == 4096:
			_config.set_value("general", "max_tokens", 16384)
		if _config.has_section_key("general", "model_context_window") and int(_config.get_value("general", "model_context_window")) == 32000:
			_config.set_value("general", "model_context_window", 128000)
		if String(_config.get_value("general", "vision_model", "")).strip_edges() != "":
			_config.set_value("general", "vision", true)
		_config.set_value("meta", "schema", SCHEMA_VERSION)
		changed = true
	if changed:
		_config.save(_path)

# --- provider resolution -------------------------------------------------

func provider_id() -> String:
	return String(get_value("provider"))

# Base URL for the currently selected provider (honors custom/local override).
func effective_base_url() -> String:
	var url := AiCopilotProviders.base_url_for(provider_id(), String(get_value("base_url")))
	if url == "" and provider_id() == "custom":
		url = String(_config.get_value("general", "endpoint", "")).strip_edges()
	return url.rstrip("/")

func effective_headers() -> Dictionary:
	return AiCopilotProviders.auth_headers(provider_id(), String(get_value("api_key")))

func models_headers() -> Dictionary:
	return AiCopilotProviders.models_headers(provider_id(), String(get_value("api_key")))

# Back-compat for 1.0 callers.
func effective_auth_header() -> Dictionary:
	return AiCopilotProviders.auth_header_for(provider_id(), String(get_value("api_key")))

func is_local_provider() -> bool:
	return AiCopilotProviders.is_local(provider_id(), effective_base_url())

func vision_enabled() -> bool:
	return bool(get_value("vision")) or String(get_value("vision_model")).strip_edges() != ""

# Human-readable reason the plugin can't send yet, or "" when ready.
func setup_problem() -> String:
	var p := AiCopilotProviders.get_provider(provider_id())
	if p.is_empty():
		return "Pick a provider in Settings."
	if effective_base_url() == "":
		return "Set a Base URL for the custom provider in Settings."
	if bool(p.get("needs_key", true)) and String(get_value("api_key")).strip_edges() == "":
		return "Add your %s API key in Settings." % String(p["name"])
	if String(get_value("model")).strip_edges() == "":
		return "Choose a model in Settings (press Fetch to list what your provider offers)."
	return ""

func get_value(key: String):
	if overrides.has(key):
		return overrides[key]
	var default = KEYS.get(key, null)
	if key == "api_key":
		var stored := String(_config.get_value("secrets", "api_key", ""))
		if stored == "":
			return ""
		return _xor_decrypt(stored)
	return _config.get_value("general", key, default)

func set_value(key: String, value) -> void:
	if key == "api_key":
		_config.set_value("secrets", "api_key", _xor_encrypt(str(value).strip_edges()))
	else:
		_config.set_value("general", key, value)
	_config.save(_path)
	setting_changed.emit(key, value)

func clear_quirks() -> void:
	if _config.has_section("quirks"):
		_config.erase_section("quirks")
		_config.save(_path)

# Remembered per-model request quirks (e.g. "this model rejects temperature"),
# learned from API errors so we don't fail the same way twice.
func get_quirks(model_key: String) -> Dictionary:
	var q = _config.get_value("quirks", "m_" + model_key.md5_text(), {})
	return q if q is Dictionary else {}

func set_quirks(model_key: String, quirks: Dictionary) -> void:
	_config.set_value("quirks", "m_" + model_key.md5_text(), quirks)
	_config.save(_path)

# The API key is obfuscated with a per-install random salt so it isn't stored
# as plain text. (This is obfuscation, not encryption.)
func _xor_encrypt(plaintext: String) -> String:
	if _salt.size() != 32 or plaintext == "":
		return ""
	return Marshalls.raw_to_base64(_xor(plaintext.to_utf8_buffer(), _salt))

func _xor_decrypt(b64: String) -> String:
	if _salt.size() != 32 or b64 == "":
		return ""
	return _xor(Marshalls.base64_to_raw(b64), _salt).get_string_from_utf8()

static func _xor(bytes: PackedByteArray, salt: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(bytes.size())
	for i in bytes.size():
		out[i] = bytes[i] ^ salt[i % salt.size()]
	return out
