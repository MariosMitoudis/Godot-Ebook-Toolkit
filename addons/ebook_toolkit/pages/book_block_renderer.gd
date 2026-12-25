@tool
class_name BookBlockRenderer
extends Resource
## Lays out and draws blocks. This one handles every standard type. To replace how a type
## looks, extend it, override either method, and put yours in [member BookLayout.renderers].


## Decides the size: set the box's insets and spaces, then call [method BookBlockBox.set_text]
## or [method BookBlockBox.set_height]. Runs on several threads at once, so don't touch
## nodes or change your own variables here.
func _measure(box: BookBlockBox) -> void:
	var block := box.block
	var em := float(box.layout.font_size)
	box.space_before = block.space_before * em * box.layout.block_spacing
	box.space_after = block.space_after * em * box.layout.block_spacing
	if box.lead > 0.0:
		box.space_before = 0.0
	match block.type:
		BookBlock.IMAGE:
			var size := _get_image_size(box)
			if size.y > 0.0:
				box.set_height(size.y)
			else:
				box.set_text(1.0, {"italic": true}) # The picture can't be read, so show its description.
		BookBlock.HEADING:
			var sizes := [1.7, 1.45, 1.25, 1.1, 1.0, 1.0]
			box.set_text(sizes[clampi(block.level, 1, 6) - 1], {"bold": true})
		BookBlock.QUOTE:
			box.inset_left = em * 1.5 * maxi(block.level, 1)
			box.inset_right = em * 1.5
			box.set_text()
		BookBlock.LIST:
			box.inset_left = em * 1.6 * maxi(block.level, 1)
			box.set_text()
		_:
			box.set_text()


## Draws lines [param first] up to, not including, [param last] on a page. [param at] is
## where the top left corner of the first of them goes. Use the canvas's draw methods.
func _draw(box: BookBlockBox, canvas: CanvasItem, at: Vector2, first: int, last: int) -> void:
	var block := box.block
	if block.type == BookBlock.IMAGE and box.paragraph == null:
		if box.texture:
			var size := _get_image_size(box)
			canvas.draw_texture_rect(box.texture, Rect2(at + Vector2((box.width - size.x) / 2.0, 0), size), false)
		return
	if block.marker and first == 0 and box.get_line_count() > 0:
		var font := box.layout.get_font({})
		var room := font.get_string_size(block.marker + " ", HORIZONTAL_ALIGNMENT_LEFT, -1, box.layout.font_size).x
		canvas.draw_string(font, at + Vector2(box.inset_left - room, box.paragraph.get_line_ascent(0)), block.marker,
			HORIZONTAL_ALIGNMENT_LEFT, -1, box.layout.font_size, box.layout.text_color)
	box.draw_text(canvas, at, first, last)


func _get_image_size(box: BookBlockBox) -> Vector2:
	var size := box.document.get_image_size(box.block.image) * box.layout.font_size / 16.0
	if size.x <= 0.0:
		return Vector2.ZERO
	var room := Vector2(box.width, box.layout.get_content_rect().size.y)
	return size * minf(1.0, minf(room.x / size.x, room.y / size.y))
