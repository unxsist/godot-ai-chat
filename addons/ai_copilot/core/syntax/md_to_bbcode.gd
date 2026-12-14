@tool
class_name AiCopilotMDToBBCode
extends RefCounted

# Markdown -> RichTextLabel bbcode. Block rules (headings, quotes, lists with
# proper hanging indents) live in _Blocks so streaming and final rendering
# look identical.

class _Blocks:
	extends RefCounted
	var out := PackedStringArray()
	var lists: Array = []          # open list tags, outermost first ("ul"/"ol")
	var pending_blank := false     # a blank line seen while a list is open

	func add(line: String) -> void:
		var stripped := line.strip_edges()
		if stripped == "":
			if lists.is_empty():
				out.append("")
			else:
				pending_blank = true  # loose list: only a non-item line ends it
			return
		var item := AiCopilotMDToBBCode._list_item(line)
		if item.is_empty():
			var blank := pending_blank
			close_lists()
			if blank:
				out.append("")
			out.append(AiCopilotMDToBBCode._block(stripped))
			return
		pending_blank = false
		var level := mini(int(item.level), lists.size())
		var opened := ""
		# Close deeper lists (closers go on the previous line, so no empty
		# paragraph — which would render as an empty bullet — is left behind).
		while lists.size() > level + 1:
			_close_last()
		# Numbered items are one-item lists whose bullet is the model's own
		# number, so "1." … code block … "2." keeps counting correctly.
		if lists.size() == level + 1 and (lists[level] != item.tag or item.tag == "ol"):
			_close_last()
		while lists.size() < level + 1:
			lists.append(item.tag)
			opened += "[ul bullet=•]" if item.tag == "ul" or lists.size() < level + 1 else "[ul bullet=%s.]" % item.num
		out.append(opened + AiCopilotMDToBBCode._inline_format(item.text))

	func _close_last() -> void:
		lists.pop_back()
		if out.is_empty():
			out.append("")
		out[out.size() - 1] += "[/ul]"

	func close_lists() -> void:
		while not lists.is_empty():
			_close_last()
		pending_blank = false

	func take() -> String:
		close_lists()
		var t := "\n".join(out)
		out.clear()
		return t

# Render markdown to a single bbcode string for LIVE streaming: code fences
# become inline [code] blocks, and a still-open fence shows what has arrived.
static func render_stream(md: String) -> String:
	var b := _Blocks.new()
	var lines := md.split("\n")
	var i := 0
	while i < lines.size():
		var stripped := lines[i].strip_edges()
		if stripped.begins_with("```"):
			b.close_lists()
			var code := PackedStringArray()
			i += 1
			while i < lines.size() and not lines[i].strip_edges().begins_with("```"):
				code.append(lines[i])
				i += 1
			i += 1
			b.out.append("[code]%s[/code]" % _escape_bb("\n".join(code)))
			continue
		b.add(lines[i])
		i += 1
	return b.take().strip_edges()

# Split markdown into [{type:"text", bbcode}, {type:"code", lang, code}] so
# code blocks can get their own widget (highlighting, Copy button).
static func convert_segments(md: String) -> Array:
	var segments: Array = []
	var b := _Blocks.new()
	var lines := md.split("\n")
	var i := 0
	var flush := func():
		var t: String = b.take().strip_edges()
		if t != "":
			segments.append({"type": "text", "bbcode": t})
	while i < lines.size():
		var stripped := lines[i].strip_edges()
		if stripped.begins_with("```"):
			flush.call()
			var lang := stripped.substr(3).strip_edges()
			var code := PackedStringArray()
			i += 1
			while i < lines.size() and not lines[i].strip_edges().begins_with("```"):
				code.append(lines[i])
				i += 1
			i += 1
			segments.append({"type": "code", "lang": lang, "code": "\n".join(code)})
			continue
		b.add(lines[i])
		i += 1
	flush.call()
	return segments

# {level, tag, text} for "- x", "* x", "+ x", "1. x" (indent = nesting), else {}.
static func _list_item(line: String) -> Dictionary:
	var indent := 0
	var k := 0
	while k < line.length() and (line[k] == " " or line[k] == "\t"):
		indent += 4 if line[k] == "\t" else 1
		k += 1
	var s := line.substr(k)
	var level := indent / 2
	if s.begins_with("- ") or s.begins_with("* ") or s.begins_with("+ "):
		if s.strip_edges() == "* * *" or s.strip_edges() == "- - -":
			return {}
		return {"level": level, "tag": "ul", "text": s.substr(2).strip_edges()}
	if _is_ordered_item(s):
		var dot := s.find(". ")
		return {"level": level, "tag": "ol", "num": s.substr(0, dot), "text": s.substr(dot + 2).strip_edges()}
	return {}

# One non-list markdown line (already stripped) -> bbcode.
static func _block(stripped: String) -> String:
	if stripped.begins_with("### ") or stripped.begins_with("#### "):
		return "[b][color=%s]%s[/color][/b]" % [_dim(), _inline_format(stripped.substr(stripped.find(" ") + 1))]
	if stripped.begins_with("## "):
		return "[b]%s[/b]" % _inline_format(stripped.substr(3))
	if stripped.begins_with("# "):
		return "[font_size=%d][b]%s[/b][/font_size]" % [AiCopilotUI.fs_body() + 2, _inline_format(stripped.substr(2))]
	if stripped == "---" or stripped == "***" or stripped == "___":
		return "[color=%s]────────[/color]" % _faint()
	if stripped.begins_with(">"):
		return "[color=%s]▏ %s[/color]" % [_dim(), _inline_format(stripped.substr(1).strip_edges())]
	return _inline_format(stripped)

# True for "1. text", "23. text", etc.
static func _is_ordered_item(s: String) -> bool:
	var dot := s.find(". ")
	if dot <= 0:
		return false
	var num := s.substr(0, dot)
	return num.is_valid_int()

# Inline markdown -> bbcode. Processes in a single left-to-right pass so that
# code spans are protected (their contents aren't re-formatted) and repeated
# text is handled positionally (no String.replace pitfalls).
# Supports: `code`, **bold**, __bold__, *italic*, _italic_, [text](url).
static func _inline_format(s: String) -> String:
	var out := ""
	var i := 0
	var n := s.length()
	while i < n:
		var c := s[i]
		# inline code span: `...`
		if c == "`":
			var end := s.find("`", i + 1)
			if end != -1:
				out += "[code]%s[/code]" % _escape_bb(s.substr(i + 1, end - i - 1))
				i = end + 1
				continue
		# links: [text](url)
		if c == "[":
			var close := s.find("]", i + 1)
			if close != -1 and close + 1 < n and s[close + 1] == "(":
				var paren := s.find(")", close + 2)
				if paren != -1:
					var label := s.substr(i + 1, close - i - 1)
					var url := s.substr(close + 2, paren - close - 2)
					out += "[url=%s]%s[/url]" % [url, _inline_format(label)]
					i = paren + 1
					continue
		# bold: ** ** or __ __
		if (c == "*" and i + 1 < n and s[i + 1] == "*") or (c == "_" and i + 1 < n and s[i + 1] == "_"):
			var marker := s.substr(i, 2)
			var end2 := s.find(marker, i + 2)
			if end2 != -1:
				out += "[b]%s[/b]" % _inline_format(s.substr(i + 2, end2 - i - 2))
				i = end2 + 2
				continue
			# Unclosed bold marker (common mid-stream): keep it literal and skip
			# both chars so the italic rule below doesn't treat it as empty italic.
			out += _escape_bb(marker)
			i += 2
			continue
		# italic: * * or _ _  (single, not part of a word for _)
		if c == "*" or (c == "_" and _is_word_boundary(s, i)):
			var end3 := _find_italic_close(s, i + 1, c)
			if end3 != -1:
				out += "[i]%s[/i]" % _inline_format(s.substr(i + 1, end3 - i - 1))
				i = end3 + 1
				continue
		out += _escape_bb(c)
		i += 1
	return out

# Underscore italics only at word boundaries so snake_case isn't italicized.
static func _is_word_boundary(s: String, i: int) -> bool:
	if i == 0:
		return true
	var prev := s[i - 1]
	return prev == " " or prev == "\t" or prev == "(" or prev == "\""

static func _find_italic_close(s: String, from: int, marker: String) -> int:
	var j := from
	while j < s.length():
		if s[j] == marker:
			# don't treat a doubled marker as a close (that's bold)
			if j + 1 < s.length() and s[j + 1] == marker:
				j += 2
				continue
			return j
		j += 1
	return -1

static func _dim() -> String:
	return AiCopilotPalette.hex(AiCopilotPalette.text_dim())

static func _faint() -> String:
	return AiCopilotPalette.hex(AiCopilotPalette.text_faint())

static func _escape_bb(s: String) -> String:
	return s.replace("[", "[lb]")
