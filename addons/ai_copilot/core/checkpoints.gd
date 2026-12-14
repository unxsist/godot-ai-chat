@tool
class_name AiCopilotCheckpoints
extends RefCounted

# Checkpoints record what every file (and project setting) looked like before
# the agent first changed it in a turn, so a whole turn can be reviewed as a
# diff or undone with one click. Changes made by external agents over MCP are
# recorded the same way.
#
# Stored per project in user://ai_copilot/checkpoints/<id>/ (manifest.json plus
# the original file contents). Only the most recent MAX_KEEP are kept.
#
# Files larger than MAX_FILE_BYTES aren't copied: a rename is recorded as a
# move (undone by moving it back) and a deleted file is moved into the
# checkpoint folder instead of being removed. Overwriting one can't be undone.

const DIR := "user://ai_copilot/checkpoints/"
const MAX_KEEP := 60
const MAX_FILE_BYTES := 4 * 1024 * 1024
const COMPANIONS := [".uid", ".import"]

static var _active: Dictionary = {}

static func _new_id() -> String:
	return "cp_%d_%05d" % [int(Time.get_unix_time_from_system()), randi() % 100000]

# Start recording. Closes any checkpoint that's still open.
static func begin(label: String, kind: String = "turn") -> String:
	finish()
	var id := _new_id()
	_active = {
		"id": id, "label": label, "kind": kind,
		"created": Time.get_unix_time_from_system(),
		"files": {}, "settings": {}, "order": [], "reverted": false,
	}
	return id

static func is_recording() -> bool:
	return not _active.is_empty()

static func active_id() -> String:
	return String(_active.get("id", ""))

static func active_kind() -> String:
	return String(_active.get("kind", ""))

# The first change an external (MCP) agent makes opens a checkpoint for it,
# unless something is already being recorded.
static func ensure_external(client: String) -> void:
	if _active.is_empty():
		begin("Changes by %s" % client, "external")

# Call before writing a res:// file (or deleting one; see before_delete).
static func before_change(res_path: String) -> void:
	if _active.is_empty() or res_path == "":
		return
	if _capture(res_path):
		(_active["order"] as Array).append(res_path)
	else:
		_note_outside_edit(res_path)
	for ext in COMPANIONS:
		_capture(res_path + ext)
	_save(_active)

# Call before renaming src to dst.
static func before_move(src: String, dst: String) -> void:
	if _active.is_empty():
		return
	var files: Dictionary = _active["files"]
	if not files.has(src) and _size(src) > MAX_FILE_BYTES:
		files[src] = {"existed": true, "moved_to": dst, "md5": _hash_file(src)}
		(_active["order"] as Array).append(src)
		for ext in COMPANIONS:
			_capture(src + ext)
	else:
		before_change(src)
	before_change(dst)

# Call before deleting a res:// file. Returns "" when the caller should delete
# it, "moved" when the file was moved into the checkpoint (it's gone from the
# project already), or an error message when it can't be kept for Undo.
static func before_delete(res_path: String) -> String:
	if _active.is_empty() or _size(res_path) <= MAX_FILE_BYTES:
		before_change(res_path)
		return ""
	var files: Dictionary = _active["files"]
	# Whose content this is: the file itself, or a large file renamed to it
	# earlier in this checkpoint (rename, then delete).
	var owner := res_path
	if files.has(res_path):
		owner = ""
		for q in files:
			if String((files[q] as Dictionary).get("moved_to", "")) == res_path:
				owner = q
		if owner == "":
			var cur: Dictionary = files[res_path]
			if cur.has("blob"):
				return ""
			return "%s is too large to keep a copy for Undo; ask the user to delete it in the FileSystem dock." % res_path
	var dir := _dir(String(_active["id"]))
	DirAccess.make_dir_recursive_absolute(dir)
	var blob := "%d.bin" % files.size() if owner == res_path else "%s.bin" % String(owner).md5_text()
	var e := {"existed": true, "blob": blob, "big": true, "md5": _hash_file(res_path)}
	var from := ProjectSettings.globalize_path(res_path)
	var to := ProjectSettings.globalize_path(dir + blob)
	var moved := DirAccess.rename_absolute(from, to) == OK
	if not moved and DirAccess.copy_absolute(from, to) != OK:
		return "couldn't keep a copy of %s for Undo, so it wasn't deleted" % res_path
	if owner == res_path:
		files[res_path] = e
		(_active["order"] as Array).append(res_path)
	else:
		files[owner] = e
	for ext in COMPANIONS:
		_capture(res_path + ext)
	_save(_active)
	return "moved" if moved else ""

# After each tool call that may have changed files: remember how every
# recorded file and setting looks now, so Undo can tell what changed since.
static func after_tool() -> void:
	if _active.is_empty():
		return
	_active["final"] = _final_files(_active)
	_active["final_settings"] = _final_settings(_active)
	_save(_active)

static func _final_files(m: Dictionary) -> Dictionary:
	var fin := {}
	for p in m["files"]:
		fin[p] = _hash_file(p)
	return fin

static func _final_settings(m: Dictionary) -> Dictionary:
	var fin := {}
	for k in m["settings"]:
		fin[k] = _setting_now(k)
	return fin

static func _setting_now(k: String) -> String:
	return var_to_str(ProjectSettings.get_setting(k)) if ProjectSettings.has_setting(k) else "<none>"

# A file recorded earlier in this checkpoint changed by someone else before
# this write (likely the user, while an external agent's checkpoint is open).
static func _note_outside_edit(p: String) -> void:
	var fin: Dictionary = _active.get("final", {})
	var e: Dictionary = (_active["files"] as Dictionary).get(p, {})
	if fin.has(p) and not e.is_empty() and _hash_file(p) != String(fin[p]):
		e["outside_edits"] = true

# Call before changing a project setting.
static func before_setting(key: String) -> void:
	if _active.is_empty() or key == "":
		return
	var s: Dictionary = _active["settings"]
	if s.has(key):
		return
	var existed := ProjectSettings.has_setting(key)
	s[key] = {"existed": existed, "value": var_to_str(ProjectSettings.get_setting(key)) if existed else ""}
	_save(_active)

static func _capture(p: String) -> bool:
	var files: Dictionary = _active["files"]
	if files.has(p):
		return false
	var e := {"existed": FileAccess.file_exists(p)}
	if e["existed"]:
		if _size(p) > MAX_FILE_BYTES:
			e["skipped"] = true
			e["md5"] = _hash_file(p)
		else:
			var bytes := FileAccess.get_file_as_bytes(p)
			var dir := _dir(String(_active["id"]))
			DirAccess.make_dir_recursive_absolute(dir)
			var blob := "%d.bin" % files.size()
			var f := FileAccess.open(dir + blob, FileAccess.WRITE)
			if f == null:
				e["skipped"] = true
			else:
				f.store_buffer(bytes)
				f.close()
				e["blob"] = blob
				e["md5"] = _md5(bytes)
	files[p] = e
	return true

# Stop recording. Returns the manifest, or {} when nothing changed.
static func finish() -> Dictionary:
	if _active.is_empty():
		return {}
	var m := _active
	_active = {}
	if (m["files"] as Dictionary).is_empty() and (m["settings"] as Dictionary).is_empty():
		return {}
	var fin := _final_files(m)
	m["final"] = fin
	m["final_settings"] = _final_settings(m)
	_save(m)
	_prune()
	return m

# ------------------------------------------------------------------ queries

static func get_manifest(id: String) -> Dictionary:
	if id == "":
		return {}
	if active_id() == id:
		return _active
	var path := _dir(id) + "manifest.json"
	if not FileAccess.file_exists(path):
		return {}
	var d = AiCopilotLLMTypes.parse_json(FileAccess.get_file_as_string(path))
	return d if d is Dictionary else {}

static func exists(id: String) -> bool:
	return not get_manifest(id).is_empty()

# What a checkpoint changed, compared with the files as they are now:
# {"files": [{path, change: created|modified|deleted}], "settings": [keys]}.
static func summary(id: String) -> Dictionary:
	var m := get_manifest(id)
	var out := {"files": [], "settings": [], "reverted": bool(m.get("reverted", false)), "label": String(m.get("label", "")), "kind": String(m.get("kind", ""))}
	if m.is_empty():
		return out
	var files: Dictionary = m.get("files", {})
	for p in m.get("order", []):
		var e: Dictionary = files.get(p, {})
		var now := FileAccess.file_exists(p)
		var was := bool(e.get("existed", false))
		var change := ""
		if was and now:
			if e.has("md5") and _hash_file(p) == String(e["md5"]):
				continue
			change = "modified"
		elif now:
			change = "created"
		elif was:
			change = "deleted"
		else:
			continue
		out["files"].append({"path": p, "change": change})
	for k in m.get("settings", {}):
		out["settings"].append(k)
	return out

static func has_changes(id: String) -> bool:
	var s := summary(id)
	return not (s["files"] as Array).is_empty() or not (s["settings"] as Array).is_empty()

# The file's content before the checkpoint ("" when it didn't exist), or null
# when it wasn't recorded (too large).
static func original_text(id: String, path: String):
	var m := get_manifest(id)
	var e: Dictionary = (m.get("files", {}) as Dictionary).get(path, {})
	if e.is_empty() or e.get("skipped", false) or e.get("big", false) or e.has("moved_to"):
		return null
	if not bool(e.get("existed", false)):
		return ""
	var b := _dir(id) + String(e.get("blob", ""))
	return FileAccess.get_file_as_bytes(b).get_string_from_utf8() if FileAccess.file_exists(b) else null

# ------------------------------------------------------------------ undo

# Checkpoints `ids` (and nothing else) would be undone. Files changed since
# (by the user or a later turn not in `ids`) are reported as conflicts.
static func plan_undo(ids: Array) -> Dictionary:
	var files := {}
	var conflicts := []
	var settings := []
	var lost := []
	# Only the newest checkpoint touching a file or setting decides whether it
	# changed since: older ones are expected to differ.
	for m in _sorted_newest_first(ids):
		if bool(m.get("reverted", false)):
			continue
		var fin: Dictionary = m.get("final", {})
		var entries: Dictionary = m.get("files", {})
		for p in m.get("order", []):
			var e: Dictionary = entries.get(p, {})
			if e.get("skipped", false) and not (p in lost):
				lost.append(p)
			if bool(e.get("outside_edits", false)) and not (p in conflicts):
				conflicts.append(p)
			if files.has(p):
				continue
			files[p] = true
			if (not fin.has(p) or _hash_file(p) != String(fin[p])) and not (p in conflicts):
				conflicts.append(p)
		var fs: Dictionary = m.get("final_settings", {})
		for k in m.get("settings", {}):
			if k in settings:
				continue
			settings.append(k)
			if not fs.has(k) or _setting_now(k) != String(fs[k]):
				conflicts.append("setting " + String(k))
	return {"files": files.keys(), "conflicts": conflicts, "settings": settings, "cant_restore": lost}

# Restore every file and setting to how it was before the oldest of `ids`.
# Returns {"restored": [], "removed": [], "failed": [], "settings": []}.
static func undo(ids: Array) -> Dictionary:
	if ids.has(active_id()):
		finish()
	var report := {"restored": [], "removed": [], "failed": [], "settings": []}
	var final_state := {} # path -> existed before the oldest checkpoint
	var settings_changed := false
	var scripts_to_close := []
	for m in _sorted_newest_first(ids):
		if bool(m.get("reverted", false)):
			continue
		var id := String(m["id"])
		var files: Dictionary = m.get("files", {})
		for p in files:
			var e: Dictionary = files[p]
			if e.get("skipped", false):
				if not (p in report["failed"]):
					report["failed"].append(p)
				continue
			if e.has("moved_to"):
				# A large file that was renamed: move it back.
				var dst := String(e["moved_to"])
				if FileAccess.file_exists(p) and not FileAccess.file_exists(dst):
					final_state[p] = true
					continue
				if not FileAccess.file_exists(dst) or DirAccess.rename_absolute(ProjectSettings.globalize_path(dst), ProjectSettings.globalize_path(p)) != OK:
					if not (p in report["failed"]):
						report["failed"].append(p)
					continue
				final_state[p] = true
			elif bool(e.get("existed", false)):
				var blob := _dir(id) + String(e.get("blob", ""))
				if not FileAccess.file_exists(blob) or (not e.get("big", false) and _hash_file(blob) != String(e.get("md5", ""))):
					# The saved copy is missing or damaged: leave the file alone.
					if not (p in report["failed"]):
						report["failed"].append(p)
					continue
				AiCopilotToolPath._ensure_parent_dir(p)
				var ok := false
				if e.get("big", false):
					if FileAccess.file_exists(p):
						DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
					ok = DirAccess.rename_absolute(ProjectSettings.globalize_path(blob), ProjectSettings.globalize_path(p)) == OK or DirAccess.copy_absolute(ProjectSettings.globalize_path(blob), ProjectSettings.globalize_path(p)) == OK
				else:
					var f := FileAccess.open(p, FileAccess.WRITE)
					if f != null:
						f.store_buffer(FileAccess.get_file_as_bytes(blob))
						f.close()
						ok = true
				if not ok:
					if not (p in report["failed"]):
						report["failed"].append(p)
					continue
				final_state[p] = true
			else:
				if FileAccess.file_exists(p):
					if p.get_extension() == "gd":
						scripts_to_close.append(p)
					DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
				final_state[p] = false
		var settings: Dictionary = m.get("settings", {})
		for k in settings:
			var e: Dictionary = settings[k]
			ProjectSettings.set_setting(k, str_to_var(String(e["value"])) if bool(e.get("existed", false)) else null)
			settings_changed = true
			if not (k in report["settings"]):
				report["settings"].append(k)
		m["reverted"] = true
		_save(m)
	if settings_changed:
		ProjectSettings.save()
	for p in final_state:
		if String(p).get_extension() in ["uid", "import"]:
			continue
		if final_state[p]:
			report["restored"].append(p)
		else:
			report["removed"].append(p)
	if Engine.is_editor_hint():
		_sync_editor(report, scripts_to_close)
	return report

static func _sync_editor(report: Dictionary, scripts_to_close: Array) -> void:
	var se := EditorInterface.get_script_editor()
	for p in scripts_to_close:
		if se and se.has_method("close_file"):
			se.close_file(p)
	var open_scenes := EditorInterface.get_open_scenes()
	for p in report["removed"]:
		if p in open_scenes:
			EditorInterface.open_scene_from_path(p)
			if EditorInterface.has_method("close_scene"):
				EditorInterface.call("close_scene")
	var fs := EditorInterface.get_resource_filesystem()
	for p in report["restored"]:
		if fs:
			fs.update_file(p)
		AiCopilotEditorTools.sync_editor_after_write(p)
		if p in open_scenes:
			EditorInterface.reload_scene_from_path(p)
	if fs:
		fs.scan()

# Checkpoints at or after `id`, oldest first (for "undo this turn and later").
static func ids_from(id: String, candidates: Array) -> Array:
	var start := get_manifest(id)
	if start.is_empty():
		return []
	var t := float(start.get("created", 0))
	var out := []
	for c in candidates:
		var m := get_manifest(String(c))
		if not m.is_empty() and float(m.get("created", 0)) >= t and not bool(m.get("reverted", false)):
			out.append(String(c))
	return out

# ------------------------------------------------------------------ storage

static func _dir(id: String) -> String:
	return DIR + id + "/"

static func _save(m: Dictionary) -> void:
	var dir := _dir(String(m["id"]))
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir + "manifest.json", FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(m))
		f.close()

static func _sorted_newest_first(ids: Array) -> Array:
	var ms := []
	for id in ids:
		var m := get_manifest(String(id))
		if not m.is_empty():
			ms.append(m)
	ms.sort_custom(func(a, b): return float(a.get("created", 0)) > float(b.get("created", 0)) or (float(a.get("created", 0)) == float(b.get("created", 0)) and String(a["id"]) > String(b["id"])))
	return ms

static func _prune() -> void:
	var d := DirAccess.open(DIR)
	if d == null:
		return
	var ids := Array(d.get_directories())
	ids.sort()
	while ids.size() > MAX_KEEP:
		_remove_dir(DIR + String(ids.pop_front()))

static func _remove_dir(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(path)

static func _size(p: String) -> int:
	if not FileAccess.file_exists(p):
		return 0
	var f := FileAccess.open(p, FileAccess.READ)
	return f.get_length() if f else 0

static func _md5(bytes: PackedByteArray) -> String:
	if bytes.is_empty():
		return "empty"
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(bytes)
	return ctx.finish().hex_encode()

# md5 of the file ("empty" for an empty file, "" when it doesn't exist). Large
# files use size and modification time instead, which is enough to notice a
# change and avoids reading hundreds of MB after every tool call.
static func _hash_file(p: String) -> String:
	if not FileAccess.file_exists(p):
		return ""
	var n := _size(p)
	if n == 0:
		return "empty"
	if n > MAX_FILE_BYTES:
		return "big:%d:%d" % [n, FileAccess.get_modified_time(p)]
	return FileAccess.get_md5(p)
