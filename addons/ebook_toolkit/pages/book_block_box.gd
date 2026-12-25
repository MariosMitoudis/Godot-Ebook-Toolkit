@tool
class_name BookBlockBox
extends RefCounted
## A block with a size: what a [BookBlockRenderer] measures and draws.

var block: BookBlock
var layout: BookLayout
var document: BookDocument
## Width of the text area of the page.
var width := 0.0
## Space kept free on both sides of the text.
var inset_left := 0.0
var inset_right := 0.0
## Empty space above and below. Neighbours share it, and it is dropped at the top of a page.
var space_before := 0.0
var space_after := 0.0
## Where the text starts on its first line, if that line is shared with the block before.
## See [member BookBlock.continues].
var lead := 0.0
## Where each line starts, from the top of the block, and at the end the total height.
## Pages break between lines, so a block with one line never gets split.
var tops := PackedFloat32Array([0.0])
## The text, once [method set_text] has been called.
var paragraph: TextParagraph
## The picture, for image blocks. Loaded when it is first needed.
var texture: Texture2D:
	get:
		if texture == null and block.image:
			var image := document.get_image(block.image)
			if image:
				image.generate_mipmaps()
				texture = ImageTexture.create_from_image(image)
		return texture

var _alignment := HORIZONTAL_ALIGNMENT_LEFT
var _inline := {} # Number in the paragraph -> picture name


func get_line_count() -> int:
	return tops.size() - 1


func get_height() -> float:
	return tops[-1]


## Makes the block one piece of this height.
func set_height(height: float) -> void:
	tops = PackedFloat32Array([0.0, height])


## Lays out the block's text between the insets, with its styling. [param size] and
## [param style] are for the whole block: 1.0 is normal, and see [member BookBlock.spans].
func set_text(size := 1.0, style := {}) -> void:
	paragraph = TextParagraph.new()
	paragraph.width = maxf(width - inset_left - inset_right, 16.0)
	paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND \
		| TextServer.BREAK_ADAPTIVE | TextServer.BREAK_TRIM_EDGE_SPACES
	_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if block.alignment >= 0 and (layout.use_book_styles or block.alignment == HORIZONTAL_ALIGNMENT_CENTER):
		_alignment = block.alignment as HorizontalAlignment
	if layout.justify and _alignment == HORIZONTAL_ALIGNMENT_LEFT and block.type != BookBlock.HEADING:
		_alignment = HORIZONTAL_ALIGNMENT_FILL
	if _alignment == HORIZONTAL_ALIGNMENT_FILL and "\n" in block.text:
		_alignment = HORIZONTAL_ALIGNMENT_LEFT # Lines of verse would be pulled apart.
	paragraph.alignment = _alignment
	# Godot also stretches a paragraph of one line, unless told not to.
	paragraph.justification_flags = TextServer.JUSTIFICATION_KASHIDA | TextServer.JUSTIFICATION_WORD_BOUND \
		| TextServer.JUSTIFICATION_SKIP_LAST_LINE
	if lead > 0.0:
		paragraph.add_object(-1, Vector2(minf(lead, paragraph.width), 1), INLINE_ALIGNMENT_CENTER, 0)
	elif block.first_line_indent and layout.first_line_indent > 0.0:
		paragraph.add_object(-1, Vector2(layout.first_line_indent * layout.font_size, 1), INLINE_ALIGNMENT_CENTER, 0)
	var at := 0
	for span in block.spans:
		_add_text(block.text.substr(at, span.start - at), size, style)
		var own := style.merged(span, true)
		if span.has("image"):
			_add_picture(span.image)
		else:
			_add_text(block.text.substr(span.start, span.end - span.start), span.get("size", size) if layout.use_book_styles else size, own)
		at = span.end
	_add_text(block.text.substr(at), size, style)
	if lead > 0.0 and not -1 in paragraph.get_line_objects(0):
		lead = 0.0 # No word fits behind it, so the text starts on a line of its own.
	tops = PackedFloat32Array([0.0])
	var extra := roundf(layout.font_size * layout.line_spacing)
	for i in paragraph.get_line_count():
		tops.append(tops[-1] + ceilf(paragraph.get_line_size(i).y) + extra)


func _add_text(text: String, size: float, style: Dictionary) -> void:
	if text:
		var pixels := layout.font_size * size * (0.65 if style.get("script", 0) else 1.0)
		paragraph.add_string(text, layout.get_font(style), maxi(roundi(pixels), 1))


func _add_picture(name: String) -> void:
	# Book pictures are sized for 16 pixel text.
	var size := document.get_image_size(name) * layout.font_size / 16.0
	var room := Vector2(paragraph.width, layout.get_content_rect().size.y * 0.5)
	size *= minf(1.0, minf(room.x / maxf(size.x, 1.0), room.y / maxf(size.y, 1.0)))
	_inline[_inline.size()] = name
	paragraph.add_object(_inline.size() - 1, size.max(Vector2.ONE), INLINE_ALIGNMENT_CENTER)


## Draws lines [param first] up to, not including, [param last]. [param at] is where the
## top left corner of the first of them goes.
func draw_text(canvas: CanvasItem, at: Vector2, first: int, last: int, color := layout.text_color) -> void:
	if paragraph == null:
		return
	for line in range(first, last):
		var corner := at + Vector2(inset_left + _get_line_offset(line), tops[line] - tops[first])
		paragraph.draw_line(canvas.get_canvas_item(), corner, line, color)
		var ascent := paragraph.get_line_ascent(line)
		var thickness := maxf(layout.font_size / 16.0, 1.0)
		for link in block.links:
			for x in _get_ranges(line, link.start, link.end):
				canvas.draw_rect(Rect2(corner + Vector2(x.x, ascent + thickness * 1.5), Vector2(x.y - x.x, thickness)), layout.link_color)
		for span in block.spans:
			for style in ["underline", "strike"]:
				if span.get(style, false):
					var y := ascent + thickness * 1.5 if style == "underline" else ascent * 0.7
					for x in _get_ranges(line, span.start, span.end):
						canvas.draw_rect(Rect2(corner + Vector2(x.x, y), Vector2(x.y - x.x, thickness)), color)
		for key in paragraph.get_line_objects(line):
			if key is int and _inline.has(key):
				var image := document.get_image(_inline[key])
				if image:
					var area := paragraph.get_line_object_rect(line, key)
					canvas.draw_texture_rect(ImageTexture.create_from_image(image), Rect2(corner + area.position + Vector2(0, ascent), area.size), false)


## The areas of characters [param from] up to [param to] in one line, from the top left
## corner of the block.
func get_text_rects(line: int, from: int, to: int) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	if paragraph:
		for x in _get_ranges(line, from, to):
			rects.append(Rect2(inset_left + _get_line_offset(line) + x.x, tops[line], x.y - x.x, tops[line + 1] - tops[line]))
	return rects


## The character of a line nearest to [param x], from the left edge of the block.
func get_character_at(line: int, x: float) -> int:
	if paragraph == null:
		return 0
	var hit := TextServerManager.get_primary_interface().shaped_text_hit_test_position(
		paragraph.get_line_rid(line), x - inset_left - _get_line_offset(line))
	return clampi(hit, 0, block.text.length())


## The first character of a line.
func get_line_start(line: int) -> int:
	return clampi(paragraph.get_line_range(line).x, 0, block.text.length()) if paragraph else 0


func _get_ranges(line: int, from: int, to: int) -> PackedVector2Array:
	var line_range := paragraph.get_line_range(line)
	from = maxi(from, line_range.x)
	to = mini(to, line_range.y)
	if from >= to:
		return PackedVector2Array()
	return TextServerManager.get_primary_interface().shaped_text_get_selection(paragraph.get_line_rid(line), from, to)


func _get_line_offset(line: int) -> float:
	var free := paragraph.width - paragraph.get_line_width(line)
	match _alignment:
		HORIZONTAL_ALIGNMENT_CENTER:
			return floorf(free / 2.0)
		HORIZONTAL_ALIGNMENT_RIGHT:
			return free
	return 0.0
