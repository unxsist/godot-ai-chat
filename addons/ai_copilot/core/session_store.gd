@tool
class_name AiCopilotSessionStore
extends RefCounted

# Chats are stored per project in user://ai_copilot/chats/<id>.json, so you can
# go back to earlier conversations. 1.0.x kept a single session.json; it is
# imported as the first chat.

const CHATS_DIR := "user://ai_copilot/chats/"
const INDEX_FILE := "user://ai_copilot/chats/index.json"
const MAX_CHATS := 50

static func _ensure_dir() -> void:
	DirAccess.make_dir_recursive_absolute(CHATS_DIR)
	_import_legacy()

static func _import_legacy() -> void:
	if not FileAccess.file_exists(AiCopilotConst.SESSION_FILE):
		return
	var parsed = AiCopilotLLMTypes.parse_json(FileAccess.get_file_as_string(AiCopilotConst.SESSION_FILE))
	DirAccess.remove_absolute(AiCopilotConst.SESSION_FILE)
	if not (parsed is Array) or parsed.is_empty():
		return
	var history := _from_array(parsed)
	if history.is_empty():
		return
	var id := new_id()
	_write_chat(id, history)
	var idx := _read_index()
	idx["chats"].append({"id": id, "title": title_for(history), "updated": int(Time.get_unix_time_from_system())})
	idx["current"] = id
	_write_index(idx)

static func new_id() -> String:
	return "%d_%04x" % [int(Time.get_unix_time_from_system()), randi() % 0xffff]

static func _read_index() -> Dictionary:
	var idx := {"current": "", "chats": []}
	if FileAccess.file_exists(INDEX_FILE):
		var p = AiCopilotLLMTypes.parse_json(FileAccess.get_file_as_string(INDEX_FILE))
		if p is Dictionary:
			idx["current"] = AiCopilotLLMTypes.s(p.get("current", ""))
			if p.get("chats") is Array:
				for c in p["chats"]:
					if c is Dictionary and AiCopilotLLMTypes.s(c.get("id", "")) != "":
						idx["chats"].append(c)
	return idx

static func _write_index(idx: Dictionary) -> void:
	var f := FileAccess.open(INDEX_FILE, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(idx, "  "))
		f.close()

static func _chat_path(id: String) -> String:
	return CHATS_DIR + id.validate_filename() + ".json"

static func _write_chat(id: String, history: Array) -> void:
	var payload: Array = []
	for m in history:
		if m is AiCopilotLLMTypes.Message:
			payload.append(m.to_session_dict())
	var f := FileAccess.open(_chat_path(id), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(payload))
		f.close()

static func _from_array(arr: Array) -> Array:
	var out: Array = []
	for d in arr:
		if d is Dictionary:
			out.append(AiCopilotLLMTypes.Message.from_dict(d))
	AiCopilotHistory.repair_in_place(out)
	return out

# A short title from the first visible user message.
static func title_for(history: Array) -> String:
	for m in history:
		if m is AiCopilotLLMTypes.Message and m.role == "user" and not m.hidden:
			var t: String = m.text().strip_edges().replace("\n", " ")
			if t != "":
				return t.left(60) + ("…" if t.length() > 60 else "")
	return "New chat"

# --------------------------------------------------------------- public API

static func list_chats() -> Array:
	_ensure_dir()
	var chats: Array = _read_index()["chats"]
	chats.sort_custom(func(a, b): return int(a.get("updated", 0)) > int(b.get("updated", 0)))
	return chats

static func current_id() -> String:
	_ensure_dir()
	return String(_read_index()["current"])

static func set_current(id: String) -> void:
	_ensure_dir()
	var idx := _read_index()
	idx["current"] = id
	_write_index(idx)

static func save_chat(id: String, history: Array) -> void:
	if id == "":
		return
	_ensure_dir()
	var has_user := false
	for m in history:
		if m is AiCopilotLLMTypes.Message and m.role == "user" and not m.hidden:
			has_user = true
			break
	var idx := _read_index()
	var chats: Array = idx["chats"]
	var entry: Dictionary = {}
	for c in chats:
		if String(c.get("id", "")) == id:
			entry = c
	if not has_user:
		# Don't keep empty chats around.
		if not entry.is_empty():
			chats.erase(entry)
			DirAccess.remove_absolute(_chat_path(id))
		idx["current"] = id
		_write_index(idx)
		return
	_write_chat(id, history)
	if entry.is_empty():
		entry = {"id": id}
		chats.append(entry)
	entry["title"] = title_for(history)
	entry["updated"] = int(Time.get_unix_time_from_system())
	idx["current"] = id
	# Drop the oldest chats beyond the limit.
	chats.sort_custom(func(a, b): return int(a.get("updated", 0)) > int(b.get("updated", 0)))
	while chats.size() > MAX_CHATS:
		var old: Dictionary = chats.pop_back()
		DirAccess.remove_absolute(_chat_path(String(old.get("id", ""))))
	_write_index(idx)

static func load_chat(id: String) -> Array:
	_ensure_dir()
	if id == "" or not FileAccess.file_exists(_chat_path(id)):
		return []
	var parsed = AiCopilotLLMTypes.parse_json(FileAccess.get_file_as_string(_chat_path(id)))
	if not (parsed is Array):
		return []
	return _from_array(parsed)

static func delete_chat(id: String) -> void:
	_ensure_dir()
	var idx := _read_index()
	var keep: Array = []
	for c in idx["chats"]:
		if String(c.get("id", "")) != id:
			keep.append(c)
	idx["chats"] = keep
	if String(idx["current"]) == id:
		idx["current"] = ""
	_write_index(idx)
	if FileAccess.file_exists(_chat_path(id)):
		DirAccess.remove_absolute(_chat_path(id))

# 1.0 compatibility helpers (single implicit chat).
static func save(history: Array) -> void:
	var id := current_id()
	if id == "":
		id = new_id()
	save_chat(id, history)

static func load_history() -> Array:
	return load_chat(current_id())

static func clear() -> void:
	set_current("")
