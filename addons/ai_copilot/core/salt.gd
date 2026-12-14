@tool
class_name AiCopilotSalt
extends RefCounted

# Returns a 32-byte random salt stored at `path` (created on first use).
static func ensure_salt(path: String = AiCopilotConst.SALT_FILE) -> PackedByteArray:
	if FileAccess.file_exists(path):
		var existing := FileAccess.get_file_as_bytes(path)
		if existing.size() == 32:
			return existing
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var bytes := Crypto.new().generate_random_bytes(32)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("[ai_copilot] cannot open salt file %s (%d)" % [path, FileAccess.get_open_error()])
		return PackedByteArray()
	f.store_buffer(bytes)
	f.close()
	# Best-effort 0600 perms on Unix-like systems. Skipped on Windows (no chmod).
	if OS.get_name() in ["macOS", "Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD"]:
		var global := path if not path.begins_with("user://") and not path.begins_with("res://") else ProjectSettings.globalize_path(path)
		OS.execute("chmod", ["0600", global])
	return bytes
