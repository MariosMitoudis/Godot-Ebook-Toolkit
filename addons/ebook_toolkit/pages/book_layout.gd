@tool
class_name BookLayout
extends Resource
## How a book's pages look. Save it as a resource to share it between books.
##
## A PDF is laid out like an EPUB, unless [member reflow] is off.

@export_group("Page")
## Size of a page. Everything else is measured in the same units, and so are points on
## the page. Rendering can be at any resolution, so this is about shape and proportion.
@export var page_size := Vector2(800, 1120):
	set(value):
		page_size = value.max(Vector2(64, 64))
		emit_changed()
## Lay out the text of a PDF anew, with these fonts, sizes and margins. Turn it off for the
## pages exactly as in the file, which is better for tables, forms and drawings; then only
## [member page_size] applies, as the size a page has to fit in.
@export var reflow := true:
	set(value):
		reflow = value
		emit_changed()
@export var margin_left := 80.0:
	set(value):
		margin_left = value
		emit_changed()
@export var margin_top := 80.0:
	set(value):
		margin_top = value
		emit_changed()
@export var margin_right := 80.0:
	set(value):
		margin_right = value
		emit_changed()
@export var margin_bottom := 80.0:
	set(value):
		margin_bottom = value
		emit_changed()

@export_group("Text")
@export_range(4, 200) var font_size := 26:
	set(value):
		font_size = maxi(value, 4)
		emit_changed()
## Extra space between lines, compared to the text size.
@export_range(0.0, 3.0, 0.05) var line_spacing := 0.3:
	set(value):
		line_spacing = value
		emit_changed()
## Multiplies the space between paragraphs and other blocks.
@export_range(0.0, 5.0, 0.05) var block_spacing := 1.0:
	set(value):
		block_spacing = value
		emit_changed()
## Space before the first line, compared to the text size, in books that use it.
@export_range(0.0, 5.0, 0.05) var first_line_indent := 1.5:
	set(value):
		first_line_indent = value
		emit_changed()
## Make both edges of the text straight.
@export var justify := false:
	set(value):
		justify = value
		emit_changed()
## Follow the text sizes and alignment the book asks for.
@export var use_book_styles := true:
	set(value):
		use_book_styles = value
		emit_changed()

@export_group("Fonts")
## Leave a font empty to use a serif font of the system.
@export var font_regular: Font:
	set(value):
		font_regular = value
		emit_changed()
@export var font_bold: Font:
	set(value):
		font_bold = value
		emit_changed()
@export var font_italic: Font:
	set(value):
		font_italic = value
		emit_changed()
@export var font_bold_italic: Font:
	set(value):
		font_bold_italic = value
		emit_changed()
@export var font_code: Font:
	set(value):
		font_code = value
		emit_changed()

@export_group("Colors")
@export var text_color := Color("2b2420"):
	set(value):
		text_color = value
		emit_changed()
@export var link_color := Color("8a4b2a"):
	set(value):
		link_color = value
		emit_changed()
## Can be transparent, to put text on your own paper.
@export var paper_color := Color("fbf6ea"):
	set(value):
		paper_color = value
		emit_changed()

@export_group("Custom drawing")
## Replaces how a type of block is laid out and drawn. The keys are block types such as
## "quote"; see [BookBlock] and [BookBlockRenderer].
@export var renderers: Dictionary[StringName, BookBlockRenderer] = {}:
	set(value):
		renderers = value
		emit_changed()

static var _system_fonts := {}
static var _default_renderer := BookBlockRenderer.new()

var _raised_fonts := {}


## The area for text on a page.
func get_content_rect() -> Rect2:
	var start := Vector2(margin_left, margin_top)
	return Rect2(start, (page_size - start - Vector2(margin_right, margin_bottom)).max(Vector2(16, 16)))


## The renderer for a type of block.
func get_renderer(type: StringName) -> BookBlockRenderer:
	var renderer: BookBlockRenderer = renderers.get(type)
	return renderer if renderer else _default_renderer


## The font for a styled part of text; see [member BookBlock.spans].
func get_font(style: Dictionary) -> Font:
	var bold: bool = style.get("bold", false)
	var italic: bool = style.get("italic", false)
	var font: Font
	if style.get("code", false):
		font = font_code if font_code else _system_font("code")
	elif bold and italic:
		font = font_bold_italic if font_bold_italic else _system_font("bold_italic")
	elif bold:
		font = font_bold if font_bold else _system_font("bold")
	elif italic:
		font = font_italic if font_italic else _system_font("italic")
	else:
		font = font_regular if font_regular else _system_font("regular")
	var script: int = style.get("script", 0)
	return _raised_fonts.get([font, script], font) if script else font


# Makes everything that several threads are going to share.
func _prepare_fonts() -> void:
	for flags in 8:
		var style := {"bold": flags & 1 > 0, "italic": flags & 2 > 0, "code": flags & 4 > 0}
		var font := get_font(style)
		font.get_height(font_size)
		for script in [1, -1]:
			var raised := FontVariation.new()
			raised.base_font = font
			raised.baseline_offset = -0.5 if script > 0 else 0.2
			raised.get_height(font_size)
			_raised_fonts[[font, script]] = raised


static func _system_font(kind: String) -> Font:
	if not _system_fonts.has(kind):
		var font := SystemFont.new()
		font.font_names = ["Consolas", "Menlo", "DejaVu Sans Mono", "monospace"] if kind == "code" \
			else ["Georgia", "Noto Serif", "DejaVu Serif", "Times New Roman", "serif"]
		font.font_weight = 700 if "bold" in kind else 400
		font.font_italic = "italic" in kind
		_system_fonts[kind] = font
	return _system_fonts[kind]
