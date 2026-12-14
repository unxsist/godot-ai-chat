@tool
class_name AiCopilotDiff
extends RefCounted

# Line diff for previews. Returns rows {kind: "ctx"|"add"|"del"|"gap", text,
# old_no, new_no}. Uses an LCS on the changed middle part (bounded so huge
# rewrites stay fast; beyond the bound it falls back to delete+add).

const MAX_CELLS := 400_000

static func lines(old_text: String, new_text: String, context: int = 3) -> Array:
	var o := old_text.replace("\r\n", "\n").split("\n")
	var n := new_text.replace("\r\n", "\n").split("\n")
	if old_text == "":
		o = PackedStringArray()
	var start := 0
	while start < o.size() and start < n.size() and o[start] == n[start]:
		start += 1
	var oe := o.size()
	var ne := n.size()
	while oe > start and ne > start and o[oe - 1] == n[ne - 1]:
		oe -= 1
		ne -= 1
	var ops: Array = [] # [kind, old_index, new_index]
	for i in range(0, start):
		ops.append(["ctx", i, i])
	var a := o.slice(start, oe)
	var b := n.slice(start, ne)
	if a.size() * b.size() <= MAX_CELLS and a.size() > 0 and b.size() > 0:
		ops.append_array(_lcs_ops(a, b, start, start))
	else:
		for i in a.size():
			ops.append(["del", start + i, -1])
		for j in b.size():
			ops.append(["add", -1, start + j])
	for k in range(0, o.size() - oe):
		ops.append(["ctx", oe + k, ne + k])
	# Keep only `context` unchanged lines around changes.
	var keep := PackedByteArray()
	keep.resize(ops.size())
	for i in ops.size():
		if ops[i][0] != "ctx":
			for j in range(maxi(0, i - context), mini(ops.size(), i + context + 1)):
				keep[j] = 1
	var out: Array = []
	var gap := false
	for i in ops.size():
		if keep[i] == 0:
			gap = true
			continue
		if gap and not out.is_empty():
			out.append({"kind": "gap", "text": "", "old_no": -1, "new_no": -1})
		gap = false
		var op: Array = ops[i]
		var text: String = o[op[1]] if op[0] != "add" else n[op[2]]
		out.append({"kind": op[0], "text": text, "old_no": op[1] + 1 if op[1] >= 0 else -1, "new_no": op[2] + 1 if op[2] >= 0 else -1})
	return out

static func _lcs_ops(a: PackedStringArray, b: PackedStringArray, ao: int, bo: int) -> Array:
	var na := a.size()
	var nb := b.size()
	var w := nb + 1
	var dp := PackedInt32Array()
	dp.resize((na + 1) * w)
	for i in range(na - 1, -1, -1):
		for j in range(nb - 1, -1, -1):
			if a[i] == b[j]:
				dp[i * w + j] = dp[(i + 1) * w + j + 1] + 1
			else:
				dp[i * w + j] = maxi(dp[(i + 1) * w + j], dp[i * w + j + 1])
	var ops: Array = []
	var i := 0
	var j := 0
	while i < na and j < nb:
		if a[i] == b[j]:
			ops.append(["ctx", ao + i, bo + j])
			i += 1
			j += 1
		elif dp[(i + 1) * w + j] >= dp[i * w + j + 1]:
			ops.append(["del", ao + i, -1])
			i += 1
		else:
			ops.append(["add", -1, bo + j])
			j += 1
	while i < na:
		ops.append(["del", ao + i, -1])
		i += 1
	while j < nb:
		ops.append(["add", -1, bo + j])
		j += 1
	return ops

# (+added, -removed) line counts.
static func stats(rows: Array) -> Vector2i:
	var add := 0
	var del := 0
	for r in rows:
		if r["kind"] == "add":
			add += 1
		elif r["kind"] == "del":
			del += 1
	return Vector2i(add, del)

# A scrollable diff view for the chat (max_height in unscaled px).
static func make_view(rows: Array, max_rows: int = 80, max_height: int = 280) -> Control:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", AiCopilotPalette.box(AiCopilotPalette.code_bg(), AiCopilotPalette.border(), 6, 0, 4))
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Long lines scroll sideways (wrapping them mid-token is unreadable).
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	card.add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 0)
	scroll.add_child(col)
	var font := AiCopilotPalette.code_font()
	var fs := AiCopilotUI.fs_mono()
	var shown := 0
	for r in rows:
		if shown >= max_rows:
			var more := Label.new()
			more.text = "   … %d more lines" % (rows.size() - shown)
			more.add_theme_color_override("font_color", AiCopilotPalette.text_faint())
			more.add_theme_font_size_override("font_size", fs)
			col.add_child(more)
			break
		col.add_child(_row(r, font, fs))
		shown += 1
	var cap := AiCopilotUI.scale(max_height)
	var fit := func():
		var h := mini(int(col.get_combined_minimum_size().y), cap)
		if col.get_combined_minimum_size().x > scroll.size.x:
			h += int(scroll.get_h_scroll_bar().get_combined_minimum_size().y)
		scroll.custom_minimum_size.y = h
	col.resized.connect(fit)
	scroll.resized.connect(fit)
	return card

static func _row(r: Dictionary, font: Font, fs: int) -> Control:
	var kind: String = r["kind"]
	var row := PanelContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var s := StyleBoxFlat.new()
	s.content_margin_left = AiCopilotUI.scale(6)
	s.content_margin_right = AiCopilotUI.scale(6)
	var fg := AiCopilotPalette.text_dim()
	var prefix := "  "
	match kind:
		"add":
			s.bg_color = Color(AiCopilotPalette.success(), 0.14)
			fg = AiCopilotPalette.text()
			prefix = "+ "
		"del":
			s.bg_color = Color(AiCopilotPalette.error(), 0.14)
			fg = AiCopilotPalette.text()
			prefix = "- "
		"gap":
			s.bg_color = Color(0, 0, 0, 0)
			fg = AiCopilotPalette.text_faint()
		_:
			s.bg_color = Color(0, 0, 0, 0)
	row.add_theme_stylebox_override("panel", s)
	var lbl := Label.new()
	lbl.text = "  ⋯" if kind == "gap" else prefix + String(r["text"]).replace("\t", "    ")
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_color_override("font_color", fg)
	lbl.add_theme_font_size_override("font_size", fs)
	if font:
		lbl.add_theme_font_override("font", font)
	row.add_child(lbl)
	return row
