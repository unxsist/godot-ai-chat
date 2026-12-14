@tool
class_name AiCopilotFSTools
extends RefCounted

const READ_LIMIT := AiCopilotConst.LARGE_FILE_BYTES
const READ_DEFAULT_LINES := 2000
const MAX_LINE_LEN := 2000
const SKIP_DIRS := [".godot", ".git", ".import", ".vscode", ".idea", "node_modules"]

static func register_all(registry: AiCopilotToolRegistry) -> void:
	registry.register_tool(
		"read_file",
		"Read a text file (scripts, scenes, resources, shaders, json, md…). Returns numbered lines formatted `<line>: <text>` (the `<line>: ` prefix is NOT part of the file). Reads up to 2000 lines; use offset/limit to page through bigger files.",
		{"type":"object","properties":{
			"path":{"type":"string","description":"res:// path (or project-relative path)"},
			"offset":{"type":"integer","description":"1-based line to start from (default 1)"},
			"limit":{"type":"integer","description":"Max lines to read (default 2000)"}
		},"required":["path"]},
		Callable(AiCopilotFSTools, "_read_file"), false)
	registry.register_tool(
		"glob",
		"Find files by name pattern, e.g. `**/*.gd`, `scenes/*.tscn`, `**/player*`. Returns matching res:// paths, one per line.",
		{"type":"object","properties":{
			"pattern":{"type":"string","description":"Glob pattern; ** matches any folders, * any characters except /"},
			"path":{"type":"string","description":"Folder to search under (default res://)"},
			"limit":{"type":"integer","description":"Max results (default 200)"}
		},"required":["pattern"]},
		Callable(AiCopilotFSTools, "_glob"), false)
	registry.register_tool(
		"list_files",
		"List the files and folders in one directory (folders end with /). Use glob/grep to search.",
		{"type":"object","properties":{
			"path":{"type":"string","description":"res:// folder (default res://)"},
			"recursive":{"type":"boolean","description":"Include sub-folders (default false)"}
		},"required":[]},
		Callable(AiCopilotFSTools, "_list_files"), false)
	registry.register_tool(
		"grep",
		"Search file contents with a regular expression. Returns matching lines grouped by file, with line numbers. The fastest way to find where something is defined or used.",
		{"type":"object","properties":{
			"pattern":{"type":"string","description":"Regex (PCRE), e.g. `func _ready` or `signal\\s+\\w+`"},
			"path":{"type":"string","description":"Folder or single file to search (default res://)"},
			"include":{"type":"string","description":"Only files matching this glob, e.g. *.gd or *.{gd,tscn}"},
			"ignore_case":{"type":"boolean","description":"Case-insensitive (default false)"},
			"limit":{"type":"integer","description":"Max matching lines (default 200)"}
		},"required":["pattern"]},
		Callable(AiCopilotFSTools, "_grep"), false)
	registry.register_tool(
		"write_file",
		"Create a new file or completely replace an existing one with the given content. For changes to an existing file prefer edit_file. GDScript files are compile-checked automatically and any errors are reported back. Never write project.godot (use project_set_setting).",
		{"type":"object","properties":{
			"path":{"type":"string","description":"res:// path"},
			"content":{"type":"string","description":"The complete file content"}
		},"required":["path","content"]},
		Callable(AiCopilotFSTools, "_write_file"), true)
	registry.register_tool(
		"edit_file",
		"Replace an exact piece of text in a file. old_string must match the file exactly (same indentation — GDScript usually uses tabs) and be unique, unless replace_all is true; include a few surrounding lines to make it unique. Do not include read_file's `<line>: ` prefixes. GDScript files are compile-checked automatically after the edit.",
		{"type":"object","properties":{
			"path":{"type":"string","description":"res:// path"},
			"old_string":{"type":"string","description":"Exact text to replace"},
			"new_string":{"type":"string","description":"Replacement text"},
			"replace_all":{"type":"boolean","description":"Replace every occurrence (default false)"}
		},"required":["path","old_string","new_string"]},
		Callable(AiCopilotFSTools, "_edit_file"), true)
	registry.register_tool(
		"delete_file",
		"Delete a file from the project.",
		{"type":"object","properties":{"path":{"type":"string","description":"res:// path of the file"}},"required":["path"]},
		Callable(AiCopilotFSTools, "_delete_file"), true)
	registry.register_tool(
		"rename_file",
		"Move or rename a file inside the project (its .uid/.import companions move with it).",
		{"type":"object","properties":{"src":{"type":"string","description":"Current res:// path"},"dst":{"type":"string","description":"New res:// path"}},"required":["src","dst"]},
		Callable(AiCopilotFSTools, "_rename_file"), true)

static func _err(msg: String) -> AiCopilotLLMTypes.ToolResult:
	return AiCopilotLLMTypes.ToolResult.new(msg, true)

static func _ok(msg: String, data: Dictionary = {}) -> AiCopilotLLMTypes.ToolResult:
	return AiCopilotLLMTypes.ToolResult.new(msg, false, data)

# Shared path validation. Returns [canonical_path, error_message].
static func _resolve(path_arg: String, for_write: bool) -> Array:
	var p := path_arg.strip_edges()
	if p == "":
		return ["", "path is required"]
	var cpath := AiCopilotToolPath.canonicalize_in_res(p)
	if cpath == "":
		return ["", "path is outside the project: %s (only res:// paths are allowed)" % p]
	if AiCopilotToolPath.is_self_blocked(cpath):
		return ["", "the AI Copilot plugin's own files are off-limits"]
	if for_write and cpath == "res://project.godot":
		return ["", "Don't write project.godot directly; use project_set_setting / project_add_input_action instead."]
	return [cpath, ""]

# ---------- read ----------

static func _read_file(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var r := _resolve(String(args.get("path", "")), false)
	if r[1] != "": return _err(r[1])
	var cpath: String = r[0]
	if DirAccess.dir_exists_absolute(cpath):
		return _err("%s is a folder; use list_files" % cpath)
	if not FileAccess.file_exists(cpath):
		return _err("file does not exist: %s. Use glob or grep to find the right path." % cpath)
	if _looks_binary(cpath):
		return _err("%s is a binary file and can't be read as text" % cpath)
	var offset := maxi(1, int(args.get("offset", 1)))
	var limit := int(args.get("limit", READ_DEFAULT_LINES))
	if limit < 1: limit = READ_DEFAULT_LINES
	var content := read_text(cpath)
	if content == "" and AiCopilotToolPath.file_size(cpath) > 0:
		return _err("could not read %s" % cpath)
	if content == "":
		return _ok("(%s is empty)" % cpath, {"path": cpath, "lines": 0})
	var lines := content.split("\n")
	var total := lines.size()
	if content.ends_with("\n"):
		total -= 1
	var start := offset - 1
	if start >= total:
		return _err("offset %d is past the end of the file (%d lines)" % [offset, total])
	var end := mini(start + limit, total)
	var out := PackedStringArray()
	for i in range(start, end):
		var line := lines[i]
		if line.length() > MAX_LINE_LEN:
			line = line.substr(0, MAX_LINE_LEN) + "…"
		out.append("%d: %s" % [i + 1, line])
	var body := "\n".join(out)
	if end < total:
		body += "\n\n[lines %d-%d of %d. Call read_file with offset=%d to continue.]" % [offset, end, total, end + 1]
	return _ok(body, {"path": cpath, "lines": total})

static func read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var t := f.get_as_text()
	f.close()
	return t.replace("\r\n", "\n")

# ---------- glob ----------

static func _glob(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var pattern := String(args.get("pattern", "")).strip_edges()
	if pattern == "":
		return _err("pattern is required")
	var cpath := AiCopilotToolPath.canonicalize_in_res(String(args.get("path", "res://")))
	if cpath == "":
		return _err("path outside project")
	var limit := clampi(int(args.get("limit", 200)), 1, 2000)
	var regex := glob_to_regex(pattern)
	var results: PackedStringArray = []
	_walk(cpath, func(full: String) -> bool:
		if regex.search(full) != null:
			results.append(full)
		return results.size() < limit)
	if results.is_empty():
		return _ok("No files match %s under %s" % [pattern, cpath])
	var msg := "\n".join(results)
	if results.size() >= limit:
		msg += "\n[stopped at %d results; narrow the pattern]" % limit
	return _ok(msg, {"count": results.size()})

# Walk files under dir_path (skipping hidden/editor folders and the plugin),
# calling visit(full_path) -> bool (false stops the walk).
static func _walk(dir_path: String, visit: Callable) -> bool:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return true
	dir.include_hidden = false
	var files := dir.get_files()
	var dirs := dir.get_directories()
	for f in files:
		var full := dir_path.trim_suffix("/") + "/" + f
		if f.ends_with(".uid") or f.ends_with(".import"):
			continue
		if not bool(visit.call(full)):
			return false
	for d in dirs:
		if d.begins_with(".") or d in SKIP_DIRS:
			continue
		var full := dir_path.trim_suffix("/") + "/" + d
		if AiCopilotToolPath.is_self_blocked(full + "/"):
			continue
		if FileAccess.file_exists(full + "/.gdignore"):
			continue
		if not _walk(full, visit):
			return false
	return true

# Convert a glob (**, *, ?, {a,b}) to a RegEx matched against full res:// paths.
static func glob_to_regex(glob: String) -> RegEx:
	var g := glob.trim_prefix("res://").trim_prefix("/")
	var rx := ""
	var i := 0
	var in_brace := false
	while i < g.length():
		var c := g[i]
		match c:
			"*":
				if i + 1 < g.length() and g[i + 1] == "*":
					if i + 2 < g.length() and g[i + 2] == "/":
						rx += "(?:.*/)?"
						i += 2
					else:
						rx += ".*"
						i += 1
				else:
					rx += "[^/]*"
			"?":
				rx += "[^/]"
			"{":
				in_brace = true
				rx += "(?:"
			"}":
				in_brace = false
				rx += ")"
			",":
				rx += "|" if in_brace else ","
			".", "(", ")", "+", "^", "$", "|", "\\", "[", "]":
				rx += "\\" + c
			_:
				rx += c
		i += 1
	var re := RegEx.new()
	re.compile("(?:^res://|/)" + rx + "$")
	return re

# ---------- list_files ----------

static func _list_files(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var cpath := AiCopilotToolPath.canonicalize_in_res(String(args.get("path", "res://")))
	if cpath == "":
		return _err("path outside project")
	if not DirAccess.dir_exists_absolute(cpath):
		return _err("not a folder: %s" % cpath)
	var recursive := bool(args.get("recursive", false))
	var out := PackedStringArray()
	_list_inner(cpath, recursive, out, 400, 0)
	if out.is_empty():
		return _ok("(%s is empty)" % cpath)
	var content := "\n".join(out)
	if out.size() >= 400:
		content += "\n… (truncated; use glob to narrow)"
	return _ok(content, {"path": cpath, "count": out.size()})

static func _list_inner(base: String, recursive: bool, out: PackedStringArray, cap: int, depth: int) -> void:
	var dir := DirAccess.open(base)
	if dir == null:
		return
	var indent := "  ".repeat(depth) if recursive else ""
	for d in dir.get_directories():
		if out.size() >= cap: return
		if d.begins_with(".") or d in SKIP_DIRS:
			continue
		var full := base.trim_suffix("/") + "/" + d
		if AiCopilotToolPath.is_self_blocked(full + "/"):
			continue
		out.append(indent + (full if not recursive or depth == 0 else d) + "/")
		if recursive:
			_list_inner(full, recursive, out, cap, depth + 1)
	for f in dir.get_files():
		if out.size() >= cap: return
		if f.ends_with(".uid") or f.ends_with(".import"):
			continue
		var full := base.trim_suffix("/") + "/" + f
		out.append(indent + (full if not recursive or depth == 0 else f))

# ---------- grep ----------

static func _grep(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var pattern := String(args.get("pattern", ""))
	if pattern == "":
		return _err("pattern is required")
	var cpath := AiCopilotToolPath.canonicalize_in_res(String(args.get("path", "res://")))
	if cpath == "":
		return _err("path outside project")
	var limit := clampi(int(args.get("limit", 200)), 1, 2000)
	var regex := RegEx.new()
	var src := ("(?i)" if bool(args.get("ignore_case", false)) else "") + pattern
	if regex.compile(src, false) != OK:
		# Fall back to a literal search for patterns that aren't valid regex.
		regex = RegEx.new()
		if regex.compile(("(?i)" if bool(args.get("ignore_case", false)) else "") + _regex_escape(pattern), false) != OK:
			return _err("invalid regex: %s" % pattern)
	var include := String(args.get("include", "")).strip_edges()
	var inc_regex: RegEx = glob_to_regex(include if include.contains("/") else "**/" + include) if include != "" else null
	var by_file := {}
	var order: PackedStringArray = []
	var count := [0]
	var visit := func(full: String) -> bool:
		if inc_regex != null and inc_regex.search(full) == null:
			return true
		_grep_file(full, regex, by_file, order, count, limit)
		return count[0] < limit
	if FileAccess.file_exists(cpath):
		visit.call(cpath)
	else:
		_walk(cpath, visit)
	if count[0] == 0:
		return _ok("No matches for %s" % pattern)
	var lines := PackedStringArray(["%d match(es)%s:" % [count[0], " (limit reached)" if count[0] >= limit else ""]])
	for f in order:
		lines.append("")
		lines.append(f)
		for l in by_file[f]:
			lines.append(l)
	return _ok("\n".join(lines), {"count": count[0]})

static func _grep_file(file_path: String, regex: RegEx, by_file: Dictionary, order: PackedStringArray, count: Array, cap: int) -> void:
	if _looks_binary(file_path) or AiCopilotToolPath.is_self_blocked(file_path):
		return
	var f := FileAccess.open(file_path, FileAccess.READ)
	if f == null: return
	if f.get_length() > 5 * 1024 * 1024:
		f.close()
		return
	var line_num := 0
	while not f.eof_reached() and count[0] < cap:
		var line := f.get_line()
		line_num += 1
		if regex.search(line) != null:
			var preview := line.strip_edges()
			if preview.length() > 300:
				preview = preview.substr(0, 300) + "…"
			if not by_file.has(file_path):
				by_file[file_path] = []
				order.append(file_path)
			by_file[file_path].append("  %d: %s" % [line_num, preview])
			count[0] += 1
	f.close()

static func _regex_escape(s: String) -> String:
	var out := ""
	for c in s:
		if c in ".^$*+?()[]{}|\\":
			out += "\\"
		out += c
	return out

const BINARY_EXTS := ["png", "jpg", "jpeg", "webp", "bmp", "tga", "svg", "import", "ttf", "otf", "woff", "woff2", "wav", "ogg", "mp3", "res", "scn", "ctex", "bin", "exr", "hdr", "glb", "gltf", "fbx", "blend", "obj", "zip", "pck", "exe", "dll", "so", "dylib", "uid", "mp4", "ogv", "webm"]

static func _looks_binary(path: String) -> bool:
	return path.get_extension().to_lower() in BINARY_EXTS

# ---------- write ----------

static func _write_file(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var r := _resolve(String(args.get("path", "")), true)
	if r[1] != "": return _err(r[1])
	var cpath: String = r[0]
	if not args.has("content"):
		return _err("content is required (the full file text)")
	var content := AiCopilotLLMTypes.s(args.get("content", ""))
	var existed := FileAccess.file_exists(cpath)
	var old := read_text(cpath) if existed else ""
	var werr := write_text(cpath, content)
	if werr != "":
		return _err(werr)
	var msg := "%s %s (%d lines)" % ["updated" if existed else "created", cpath, content.count("\n") + (0 if content.ends_with("\n") else 1)]
	msg += after_write(cpath)
	return _ok(msg, {"path": cpath, "old": old, "new": content, "created": not existed, "warn": msg.contains("⚠ ")})

# ---------- edit ----------

static func _edit_file(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var r := _resolve(String(args.get("path", "")), true)
	if r[1] != "": return _err(r[1])
	var cpath: String = r[0]
	var old := AiCopilotLLMTypes.s(args.get("old_string", "")).replace("\r\n", "\n")
	var new_s := AiCopilotLLMTypes.s(args.get("new_string", "")).replace("\r\n", "\n")
	var replace_all := bool(args.get("replace_all", false))
	if not FileAccess.file_exists(cpath):
		return _err("file does not exist: %s. Use glob/grep to find it, or write_file to create it." % cpath)
	if old == "":
		return _err("old_string must not be empty. Use write_file to create or overwrite a whole file.")
	if old == new_s:
		return _err("old_string and new_string are identical; nothing to change.")
	var cont := read_text(cpath)
	var m := find_match(cont, old, new_s)
	if m.is_empty():
		return _err(_no_match_hint(cont, old, cpath))
	var found_old: String = m["old"]
	var found_new: String = m["new"]
	var count := cont.count(found_old)
	if count > 1 and not replace_all:
		return _err("old_string occurs %d times in %s. Include more surrounding lines to make it unique, or set replace_all=true." % [count, cpath])
	var new_content := cont.replace(found_old, found_new) if replace_all else _replace_first(cont, found_old, found_new)
	var werr := write_text(cpath, new_content)
	if werr != "":
		return _err(werr)
	var line := cont.substr(0, cont.find(found_old)).count("\n") + 1
	var msg := "edited %s at line %d%s" % [cpath, line, (" (%d replacements)" % count) if replace_all and count > 1 else ""]
	if String(m["note"]) != "":
		msg += " (%s)" % m["note"]
	msg += after_write(cpath)
	return _ok(msg, {"path": cpath, "old": cont, "new": new_content, "line": line, "warn": msg.contains("⚠ ")})

static func _replace_first(s: String, what: String, with: String) -> String:
	var i := s.find(what)
	if i == -1:
		return s
	return s.substr(0, i) + with + s.substr(i + what.length())

# Find old_string in the file, tolerating the most common model mistakes:
# copied line-number prefixes, spaces instead of tabs, and trailing whitespace.
# Returns {old, new, note} with the strings adjusted to the file, or {}.
static func find_match(content: String, old: String, new_s: String) -> Dictionary:
	if content.contains(old):
		return {"old": old, "new": new_s, "note": ""}
	# 1) read_file line-number prefixes ("12: code")
	var prefix_re := RegEx.create_from_string("(?m)^\\s*\\d+: ?")
	var o_lines := old.split("\n")
	var all_prefixed := true
	for l in o_lines:
		if l != "" and prefix_re.search(l) == null:
			all_prefixed = false
			break
	if all_prefixed:
		var o2 := prefix_re.sub(old, "", true)
		var n2 := prefix_re.sub(new_s, "", true)
		if content.contains(o2):
			return {"old": o2, "new": n2, "note": "ignored line-number prefixes"}
		old = o2
		new_s = n2
	# 2) indentation: spaces vs tabs
	for width in [4, 2]:
		var o3 := _spaces_to_tabs(old, width)
		if o3 != old and content.contains(o3):
			return {"old": o3, "new": _spaces_to_tabs(new_s, width), "note": "converted %d-space indentation to tabs" % width}
	var o4 := _tabs_to_spaces(old, 4)
	if o4 != old and content.contains(o4):
		return {"old": o4, "new": _tabs_to_spaces(new_s, 4), "note": "converted tab indentation to spaces"}
	# 3) trailing whitespace differences, matched line by line
	var c_lines := content.split("\n")
	var want := old.split("\n")
	while want.size() > 0 and want[want.size() - 1].strip_edges() == "":
		want.remove_at(want.size() - 1)
	if want.is_empty():
		return {}
	for i in range(0, c_lines.size() - want.size() + 1):
		var ok := true
		for j in want.size():
			if c_lines[i + j].strip_edges(false, true) != want[j].strip_edges(false, true):
				ok = false
				break
		if ok:
			var actual := "\n".join(c_lines.slice(i, i + want.size()))
			if content.count(actual) >= 1:
				return {"old": actual, "new": new_s.rstrip("\n") if not old.ends_with("\n") else new_s, "note": "ignored trailing whitespace"}
	return {}

static func _spaces_to_tabs(s: String, width: int) -> String:
	var out := PackedStringArray()
	for l in s.split("\n"):
		var n := 0
		while n < l.length() and l[n] == " ":
			n += 1
		var tabs := n / width
		out.append("\t".repeat(tabs) + " ".repeat(n - tabs * width) + l.substr(n))
	return "\n".join(out)

static func _tabs_to_spaces(s: String, width: int) -> String:
	var out := PackedStringArray()
	for l in s.split("\n"):
		var n := 0
		while n < l.length() and l[n] == "\t":
			n += 1
		out.append(" ".repeat(n * width) + l.substr(n))
	return "\n".join(out)

static func _no_match_hint(content: String, old: String, path: String) -> String:
	var msg := "old_string was not found in %s. It must match the file exactly. " % path
	# Point at the most similar line to help the model recover.
	var first := ""
	for l in old.split("\n"):
		if l.strip_edges() != "":
			first = l.strip_edges()
			break
	if first != "":
		var lines := content.split("\n")
		var best := -1
		var best_score := 0.0
		for i in lines.size():
			var t := lines[i].strip_edges()
			if t == "":
				continue
			var score := t.similarity(first)
			if score > best_score:
				best_score = score
				best = i
		if best >= 0 and best_score > 0.5:
			var from := maxi(0, best - 2)
			var to := mini(lines.size(), best + 3)
			var ctx := PackedStringArray()
			for i in range(from, to):
				ctx.append("%d: %s" % [i + 1, lines[i]])
			msg += "The closest text is around line %d:\n%s\n" % [best + 1, "\n".join(ctx)]
	msg += "Read the file again and copy the text exactly (without line-number prefixes)."
	return msg

# ---------- delete / rename ----------

static func _delete_file(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var r := _resolve(String(args.get("path", "")), true)
	if r[1] != "": return _err(r[1])
	var cpath: String = r[0]
	if DirAccess.dir_exists_absolute(cpath):
		return _err("%s is a folder; delete_file only deletes files" % cpath)
	if not FileAccess.file_exists(cpath):
		return _err("file does not exist: %s" % cpath)
	if Engine.is_editor_hint():
		var se := EditorInterface.get_script_editor()
		if se and se.has_method("close_file"):
			se.close_file(cpath)
		if cpath in EditorInterface.get_open_scenes():
			return _err("%s is open in the editor; close its tab first, or ask the user to." % cpath)
	# For the diff shown in the chat; skip large (binary) files.
	var old := read_text(cpath) if AiCopilotCheckpoints._size(cpath) <= 1024 * 1024 else ""
	var kept := AiCopilotCheckpoints.before_delete(cpath)
	if kept != "" and kept != "moved":
		return _err(kept)
	if kept != "moved":
		var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(cpath))
		if err != OK:
			return _err("could not delete %s (error %d)" % [cpath, err])
	for extra in [".uid", ".import"]:
		if FileAccess.file_exists(cpath + extra):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(cpath + extra))
	_scan()
	return _ok("deleted %s" % cpath, {"path": cpath, "old": old, "new": ""})

static func _rename_file(_call, args: Dictionary) -> AiCopilotLLMTypes.ToolResult:
	var a := _resolve(String(args.get("src", "")), true)
	if a[1] != "": return _err(a[1])
	var b := _resolve(String(args.get("dst", "")), true)
	if b[1] != "": return _err(b[1])
	var src: String = a[0]
	var dst: String = b[0]
	if not FileAccess.file_exists(src):
		return _err("source does not exist: %s" % src)
	if FileAccess.file_exists(dst):
		return _err("destination already exists: %s" % dst)
	if Engine.is_editor_hint():
		var se := EditorInterface.get_script_editor()
		if se and se.has_method("close_file"):
			se.close_file(src)
	AiCopilotCheckpoints.before_move(src, dst)
	AiCopilotToolPath._ensure_parent_dir(dst)
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(src), ProjectSettings.globalize_path(dst))
	if err != OK:
		return _err("could not rename %s → %s (error %d)" % [src, dst, err])
	for extra in [".uid", ".import"]:
		if FileAccess.file_exists(src + extra):
			DirAccess.rename_absolute(ProjectSettings.globalize_path(src + extra), ProjectSettings.globalize_path(dst + extra))
	_scan()
	var note := ""
	var refs := _count_references(src)
	if refs > 0:
		note = "\nNote: %d file(s) still reference %s by path; update them (grep for the old path)." % [refs, src]
	return _ok("renamed %s → %s%s" % [src, dst, note])

static func _count_references(path: String) -> int:
	var n := [0]
	_walk("res://", func(full: String) -> bool:
		if full.get_extension() in ["gd", "tscn", "tres", "cfg", "godot", "gdshader"]:
			if read_text(full).contains(path):
				n[0] += 1
		return n[0] < 50)
	return n[0]

# ---------- shared write path ----------

# Write text to a res:// file. Returns "" or an error message.
static func write_text(cpath: String, content: String) -> String:
	AiCopilotCheckpoints.before_change(cpath)
	AiCopilotToolPath._ensure_parent_dir(cpath)
	var f := FileAccess.open(cpath, FileAccess.WRITE)
	if f == null:
		return "cannot write %s (error %d)" % [cpath, FileAccess.get_open_error()]
	f.store_string(content)
	f.close()
	return ""

# Bring the editor in sync with a file we just wrote and report compile errors.
static func after_write(cpath: String) -> String:
	var ext := cpath.get_extension().to_lower()
	var note := ""
	if Engine.is_editor_hint():
		AiCopilotEditorTools.sync_editor_after_write(cpath)
	if ext == "gd":
		var errs := AiCopilotErrorCapture.check_resource(cpath)
		if errs.is_empty():
			note = "\nCompiles OK."
		else:
			note = "\n⚠ The script has errors — fix them:\n" + AiCopilotEditorTools.format_errors(errs)
	elif ext in ["tscn", "tres"]:
		var errs := AiCopilotErrorCapture.check_resource(cpath)
		if not errs.is_empty():
			note = "\n⚠ The file doesn't load — fix it:\n" + AiCopilotEditorTools.format_errors(errs)
	return note

static func _scan() -> void:
	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()
