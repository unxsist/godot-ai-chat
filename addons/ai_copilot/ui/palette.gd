@tool
class_name AiCopilotPalette
extends RefCounted

# Colors derived from the editor theme, so the panel looks native with any
# editor theme (dark, light, custom accent) instead of a hard-coded dark look.

static var _cache: Dictionary = {}

static func refresh() -> void:
	_cache.clear()

# Changes whenever the colors the palette is derived from change.
static func signature() -> String:
	var th := _theme()
	var font := ""
	if th and th.has_color("font_color", "Editor"):
		font = str(th.get_color("font_color", "Editor"))
	return "%s|%s|%s|%s" % [_setting("interface/theme/base_color", Color()), _setting("interface/theme/accent_color", Color()), font, AiCopilotUI.editor_scale()]

static func _theme() -> Theme:
	if Engine.is_editor_hint():
		return EditorInterface.get_editor_theme()
	return null

static func _setting(name: String, fallback):
	if Engine.is_editor_hint():
		var es := EditorInterface.get_editor_settings()
		if es and es.has_setting(name):
			return es.get_setting(name)
	return fallback

static func _c(key: String) -> Color:
	if _cache.is_empty():
		_build()
	return _cache.get(key, Color.MAGENTA)

static func _build() -> void:
	var th := _theme()
	var base: Color = _setting("interface/theme/base_color", Color("1d2229"))
	var accent: Color = _setting("interface/theme/accent_color", Color("569eff"))
	var dark := base.get_luminance() < 0.5
	var font := Color("e0e0e0") if dark else Color("1a1a1a")
	if th and th.has_color("font_color", "Editor"):
		font = th.get_color("font_color", "Editor")
	elif th and th.has_color("font_color", "Label"):
		font = th.get_color("font_color", "Label")
	var bg := base
	if th and th.has_color("dark_color_2", "Editor"):
		bg = th.get_color("dark_color_2", "Editor")
	var surface := base.lerp(font, 0.04) if dark else base.lerp(Color.WHITE, 0.6)
	var surface2 := base.lerp(font, 0.08) if dark else base.lerp(Color.WHITE, 0.35)
	_cache = {
		"dark": Color.WHITE if dark else Color.BLACK,
		"bg": bg,
		"surface": surface,
		"surface2": surface2,
		"border": base.lerp(font, 0.16),
		"text": font,
		"text_dim": font.lerp(bg, 0.35),
		"text_faint": font.lerp(bg, 0.55),
		"accent": accent,
		"user_bubble": surface.lerp(accent, 0.20 if dark else 0.14),
		"user_border": surface.lerp(accent, 0.40 if dark else 0.30),
		"success": _theme_color(th, "success_color", Color("45d17f") if dark else Color("1e8a46")),
		"warning": _theme_color(th, "warning_color", Color("ffcc4d") if dark else Color("a36b00")),
		"error": _theme_color(th, "error_color", Color("ff6b6b") if dark else Color("c42b2b")),
		"code_bg": bg.lerp(Color.BLACK, 0.15) if dark else surface.lerp(Color.BLACK, 0.04),
	}

static func _theme_color(th: Theme, name: String, fallback: Color) -> Color:
	if th and th.has_color(name, "Editor"):
		return th.get_color(name, "Editor")
	return fallback

static func is_dark() -> bool:
	return _c("dark") == Color.WHITE

static func bg() -> Color: return _c("bg")
static func surface() -> Color: return _c("surface")
static func surface2() -> Color: return _c("surface2")
static func border() -> Color: return _c("border")
static func text() -> Color: return _c("text")
static func text_dim() -> Color: return _c("text_dim")
static func text_faint() -> Color: return _c("text_faint")
static func accent() -> Color: return _c("accent")
static func user_bubble() -> Color: return _c("user_bubble")
static func user_border() -> Color: return _c("user_border")
static func success() -> Color: return _c("success")
static func warning() -> Color: return _c("warning")
static func error() -> Color: return _c("error")
static func code_bg() -> Color: return _c("code_bg")

static func hex(c: Color) -> String:
	return "#" + c.to_html(false)

# A rounded panel style.
static func box(bg_color: Color, border_color: Color = Color(0, 0, 0, 0), radius: int = 8, pad_h: int = 10, pad_v: int = 8, border_w: int = 1) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg_color
	s.border_color = border_color
	s.set_border_width_all(border_w if border_color.a > 0.0 else 0)
	s.set_corner_radius_all(AiCopilotUI.scale(radius))
	s.content_margin_left = AiCopilotUI.scale(pad_h)
	s.content_margin_right = AiCopilotUI.scale(pad_h)
	s.content_margin_top = AiCopilotUI.scale(pad_v)
	s.content_margin_bottom = AiCopilotUI.scale(pad_v)
	return s

# Editor icon by name (e.g. "Script", "Reload"), or null outside the editor.
# The plugin's own 16px glyph (dock tab, context menus), rasterized at the
# editor scale and darkened on light editor themes.
static func plugin_glyph() -> Texture2D:
	if _cache.has("_glyph"):
		return _cache["_glyph"]
	var svg := FileAccess.get_file_as_string("res://addons/ai_copilot/ui/dock_icon.svg")
	if svg == "":
		return null
	if text().get_luminance() < 0.5:
		svg = svg.replace("#e0e0e0", "#4b4b4b")
	var img := Image.new()
	if img.load_svg_from_string(svg, maxf(AiCopilotUI.editor_scale(), 0.5)) != OK:
		return null
	var tex := ImageTexture.create_from_image(img)
	_cache["_glyph"] = tex
	return tex

static func icon(name: String) -> Texture2D:
	var th := _theme()
	if th and th.has_icon(name, "EditorIcons"):
		return th.get_icon(name, "EditorIcons")
	return null

static func code_font() -> Font:
	var th := _theme()
	if th and th.has_font("source", "EditorFonts"):
		return th.get_font("source", "EditorFonts")
	return null

# The editor's own GDScript highlighter (uses the user's syntax colors), with a
# small built-in fallback.
static func gdscript_highlighter() -> SyntaxHighlighter:
	if ClassDB.class_exists("GDScriptSyntaxHighlighter") and ClassDB.can_instantiate("GDScriptSyntaxHighlighter"):
		var h = ClassDB.instantiate("GDScriptSyntaxHighlighter")
		if h is SyntaxHighlighter:
			return h
	return AiCopilotGDHighlighter.new()
