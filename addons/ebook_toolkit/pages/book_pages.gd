@tool
class_name BookPages
extends RefCounted
## A document split into pages by a [BookLayout]. The [Ebook] node makes one for you;
## make your own to use pages without a node:
## [codeblock]
## var pages := BookPages.new(document, layout)
## await pages.build()
## var texture := await pages.render(0)
## [/codeblock]
## Points and rectangles are in the units of [member BookLayout.page_size], from the top
## left corner of the page. Pages count from 0.

## Emitted during [method build], from 0.0 to 1.0.
signal progress(ratio: float)
signal _unlocked

var document: BookDocument
## A copy of the layout the pages were made with.
var layout: BookLayout
var page_count := 0

var _fixed := false # Pages are as in the file.
# What is on each page: [{"chapter", "block", "first", "last", "y"}], where first and last
# are lines and y is from the top of the text area.
var _pages: Array[Array] = []
var _starts: Array[Vector3i] = [] # The location each page starts at,
var _ends: Array[Vector3i] = [] # and ends at.
var _measured: Array = [] # The size of every block, only while building.
var _cancelled := false
var _boxes := {} # Block id -> BookBlockBox, for recently used blocks.
var _viewport: SubViewport
var _canvas: Control
var _drawing := []
var _locked := false


func _init(book_document: BookDocument = null, book_layout: BookLayout = null) -> void:
	document = book_document
	layout = book_layout.duplicate() if book_layout else BookLayout.new()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_viewport):
		_viewport.queue_free()


## Works out the pages, on several threads. Use await. Returns false if it was cancelled.
func build() -> bool:
	var _keep: RefCounted = self # Lets this finish cleanly if it is dropped meanwhile.
	if document == null or document.error:
		return false
	_fixed = document.is_fixed_layout and not layout.reflow
	if _fixed:
		await BookDocument.run_in_thread(document.get_toc) # So that it is quick from now on.
		page_count = document.chapter_count
		return not _cancelled
	layout._prepare_fonts()
	_measured.resize(document.chapter_count)
	var tasks: Array[int] = []
	for chapter in document.chapter_count:
		tasks.append(BookDocument._start_task(_measure_chapter.bind(chapter)))
	for i in tasks.size():
		progress.emit(float(i) / tasks.size())
		await BookDocument._end_task(tasks[i])
	await BookDocument.run_in_thread(_paginate)
	_measured = []
	if _cancelled:
		return false
	page_count = _pages.size()
	progress.emit(1.0)
	return true


## Makes a running [method build] stop early.
func cancel() -> void:
	_cancelled = true


## The size of a page. All are the same, except in fixed-layout books.
func get_page_size(page: int) -> Vector2:
	if not _fixed:
		return layout.page_size
	var size := document._format._get_page_size(page)
	return size * minf(layout.page_size.x / maxf(size.x, 0.001), layout.page_size.y / maxf(size.y, 0.001))


## Draws a page. [param scale] is the number of pixels for each unit of the page size.
## Use await. Returns null if there is no such page.
func render(page: int, scale := 1.0) -> ImageTexture:
	var image := await render_image(page, scale)
	return ImageTexture.create_from_image(image) if image else null


## Same as [method render], as an Image you can change or save.
func render_image(page: int, scale := 1.0) -> Image:
	var _keep: RefCounted = self
	if page < 0 or page >= page_count:
		return null
	var pixels := Vector2i((get_page_size(page) * scale).round()).clampi(1, 16384)
	var result: Array[Image] = [null]
	if _fixed:
		await BookDocument.run_in_thread(func() -> void:
			result[0] = document._format._render_page(page, pixels)
			if result[0]:
				result[0].generate_mipmaps())
		return result[0]
	while _locked: # Pages share one viewport.
		await _unlocked
	_locked = true
	if not is_instance_valid(_viewport):
		_viewport = SubViewport.new()
		_viewport.disable_3d = true
		_viewport.transparent_bg = true
		_viewport.gui_disable_input = true
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_canvas = Control.new()
		_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		_canvas.draw.connect(_draw_page)
		_viewport.add_child(_canvas)
		# Deferred, because the tree refuses new children while a scene is loading.
		_tree().root.add_child.call_deferred(_viewport)
		await _viewport.ready
	_viewport.size = pixels
	_viewport.oversampling_override = scale # Sharp letters at any scale.
	_canvas.scale = Vector2(pixels) / layout.page_size
	_drawing = _pages[page]
	_canvas.queue_redraw()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	result[0] = _viewport.get_texture().get_image()
	_drawing = []
	_locked = false
	_unlocked.emit()
	if result[0] == null or result[0].is_empty():
		return null
	# Mipmaps keep text readable when a page is shown small or on a 3D model.
	await BookDocument.run_in_thread(func() -> void: result[0].generate_mipmaps())
	return result[0]


## The blocks on a page. The first and last may go on over the page's edge.
func get_page_blocks(page: int) -> Array[BookBlock]:
	var blocks: Array[BookBlock] = []
	if page < 0 or page >= page_count:
		return blocks
	if _fixed:
		return document.get_chapter(page)
	for item in _pages[page]:
		blocks.append(document.get_chapter(item.chapter)[item.block])
	return blocks


## The text on a page.
func get_page_text(page: int) -> String:
	if page < 0 or page >= page_count:
		return ""
	return document.get_text(page_to_location(page), get_page_end(page))


#region Locations, points and rectangles

## The location of the first character on a page.
func page_to_location(page: int) -> String:
	if _fixed or page < 0 or page >= page_count:
		return BookDocument.make_location(maxi(page, 0), 0, 0)
	return BookDocument.make_location(_starts[page].x, _starts[page].y, _starts[page].z)


## The location right after the last character on a page.
func get_page_end(page: int) -> String:
	if _fixed or page < 0 or page >= page_count:
		var blocks := document.get_chapter(page)
		return BookDocument.make_location(maxi(page, 0), maxi(blocks.size() - 1, 0), blocks[-1].text.length() if blocks else 0)
	return BookDocument.make_location(_ends[page].x, _ends[page].y, _ends[page].z)


## The page a location is on.
func location_to_page(location: String) -> int:
	var at := BookDocument._parse(location)
	return clampi(at.x if _fixed else _starts.bsearch(at, false) - 1, 0, maxi(page_count - 1, 0))


## The location of the character nearest to a point on a page. If [param exact], returns
## an empty string when there is no text under the point.
func point_to_location(page: int, point: Vector2, exact := false) -> String:
	if page < 0 or page >= page_count:
		return ""
	if _fixed:
		return _find_fixed(page, point, exact)
	var area := layout.get_content_rect()
	var best := {}
	for item in _pages[page]:
		var top: float = area.position.y + item.y
		if best and point.y < top:
			break
		var next := _get_box(item.chapter, item.block)
		if best and item.first == 0 and point.x < area.position.x + next.lead and point.y < top + next.tops[1]:
			break # The part of a shared line that belongs to the block before.
		best = item
	var box := _get_box(best.chapter, best.block)
	var y: float = point.y - area.position.y - best.y + box.tops[best.first]
	var line: int = best.first
	while line + 1 < best.last and y >= box.tops[line + 1]:
		line += 1
	var x := point.x - area.position.x
	var offset := box.get_character_at(line, x)
	if exact:
		var hit := y >= box.tops[line] and y < box.tops[line + 1] and box.get_text_rects(line, 0, box.block.text.length()).any(
			func(r: Rect2) -> bool: return x >= r.position.x and x < r.end.x)
		if not hit:
			return ""
		# The nearest edge may be the end of the character that was hit.
		if offset > 0 and box.get_text_rects(line, offset - 1, offset).any(
				func(r: Rect2) -> bool: return x >= r.position.x and x < r.end.x):
			offset -= 1
	return BookDocument.make_location(best.chapter, best.block, offset)


## The areas that the text between two locations takes on a page: one for each line.
func range_to_rects(page: int, from: String, to: String) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	if page < 0 or page >= page_count:
		return rects
	var a := BookDocument._parse(from)
	var b := BookDocument._parse(to)
	if b < a:
		return range_to_rects(page, to, from)
	if _fixed:
		return _get_fixed_rects(page, a, b)
	var corner := layout.get_content_rect().position
	for item in _pages[page]:
		var chapter: int = item.chapter
		var place := Vector2i(chapter, item.block)
		if place < Vector2i(a.x, a.y) or place > Vector2i(b.x, b.y):
			continue
		var box := _get_box(chapter, item.block)
		var start := a.z if chapter == a.x and item.block == a.y else 0
		var end := b.z if chapter == b.x and item.block == b.y else box.block.text.length()
		for line in range(item.first, item.last):
			for rect in box.get_text_rects(line, start, end):
				rect.position += corner + Vector2(0, item.y - box.tops[item.first])
				rects.append(rect)
	return rects


## The link under a point (see [member BookBlock.links]), or an empty dictionary.
func get_link_at(page: int, point: Vector2) -> Dictionary:
	var location := point_to_location(page, point, true)
	if location:
		var at := BookDocument._parse(location)
		for link in document.get_chapter(at.x)[at.y].links:
			if at.z >= link.start and at.z < link.end:
				return link
	return {}


func _find_fixed(page: int, point: Vector2, exact: bool) -> String:
	var size := get_page_size(page)
	var best := ""
	var nearest := INF
	var blocks := document.get_chapter(page)
	for i in blocks.size():
		if blocks[i].type == BookBlock.IMAGE:
			continue
		var rects := document._format._get_character_rects(page, i)
		for j in rects.size():
			var r := Rect2(rects[j].x * size.x, rects[j].y * size.y, rects[j].z * size.x, rects[j].w * size.y)
			if r.has_point(point):
				# Behind the middle of a letter counts as the next one, except for an exact hit.
				var after := 1 if not exact and point.x > r.get_center().x else 0
				return BookDocument.make_location(page, i, j + after)
			var away := (point - point.clamp(r.position, r.end)) * Vector2(1, 4) # Prefer the same line.
			if away.length_squared() < nearest:
				nearest = away.length_squared()
				best = BookDocument.make_location(page, i, j + (1 if point.x > r.get_center().x else 0))
	return "" if exact else best


func _get_fixed_rects(page: int, a: Vector3i, b: Vector3i) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	if page < a.x or page > b.x:
		return rects
	var size := get_page_size(page)
	var blocks := document.get_chapter(page)
	for i in blocks.size():
		if (page == a.x and i < a.y) or (page == b.x and i > b.y) or blocks[i].type == BookBlock.IMAGE:
			continue
		var characters := document._format._get_character_rects(page, i)
		var end := b.z if page == b.x and i == b.y else characters.size()
		var line := Rect2()
		for j in range(a.z if page == a.x and i == a.y else 0, mini(end, characters.size())):
			var c := characters[j]
			var r := Rect2(c.x * size.x, c.y * size.y, c.z * size.x, c.w * size.y)
			var overlap := minf(line.end.y, r.end.y) - maxf(line.position.y, r.position.y)
			if line.size.y > 0.0 and overlap > r.size.y * 0.3 and r.position.x > line.position.x - 1.0:
				line = line.merge(r)
			else:
				if line.size.x > 0.0:
					rects.append(line)
				line = r
		if line.size.x > 0.0:
			rects.append(line)
	return rects

#endregion


func _tree() -> SceneTree:
	return Engine.get_main_loop()


func _measure(chapter: int, index: int) -> BookBlockBox:
	var block := document.get_chapter(chapter)[index]
	var box := BookBlockBox.new()
	box.block = block
	box.layout = layout
	box.document = document
	box.width = layout.get_content_rect().size.x
	if block.continues:
		var before := document.get_chapter(chapter - 1)
		var last := before.size() - 1
		while last >= 0 and before[last].is_decoration:
			last -= 1
		if last >= 0 and before[last].type != BookBlock.IMAGE:
			var shared := _measure(chapter - 1, last)
			if shared.paragraph:
				box.lead = shared.inset_left + shared.paragraph.get_line_width(shared.get_line_count() - 1)
	layout.get_renderer(block.type)._measure(box)
	return box


func _get_box(chapter: int, block: int) -> BookBlockBox:
	var key := Vector2i(chapter, block)
	if not _boxes.has(key):
		if _boxes.size() > 300:
			_boxes.clear()
		_boxes[key] = _measure(chapter, block)
	return _boxes[key]


# Runs on a worker thread.
func _measure_chapter(chapter: int) -> void:
	if _cancelled or BookDocument._quitting:
		return
	var parts: Array[Dictionary] = []
	var blocks := document.get_chapter(chapter)
	for i in blocks.size():
		if _cancelled or BookDocument._quitting:
			break
		if blocks[i].is_decoration:
			continue
		var box := _measure(chapter, i)
		var starts := PackedInt32Array()
		for line in box.get_line_count():
			starts.append(box.get_line_start(line))
		if starts:
			parts.append({"block": i, "tops": box.tops, "starts": starts, "length": blocks[i].text.length(),
				"before": box.space_before, "after": box.space_after, "shares_line": box.lead > 0.0,
				"starts_page": blocks[i].starts_page, "is_heading": blocks[i].type == BookBlock.HEADING})
	_measured[chapter] = parts


# Runs on a worker thread.
func _paginate() -> void:
	var height := layout.get_content_rect().size.y
	var items := []
	var y := 0.0
	var gap := 0.0
	var last_line := 0.0
	for chapter in _measured.size():
		if _cancelled:
			return
		for part in _measured[chapter]:
			# Every EPUB chapter starts a page, but the pages of a PDF run on.
			if items and (part.starts_page or (not document.is_fixed_layout and items[-1].chapter != chapter)):
				_add_page(items)
				items = []
			if items.is_empty():
				y = 0.0
			elif part.shares_line:
				y -= last_line
			else:
				y += maxf(gap, part.before)
			gap = part.after
			var tops: PackedFloat32Array = part.tops
			var count := tops.size() - 1
			last_line = tops[count] - tops[count - 1]
			var first := 0
			while first < count:
				var last := first
				while last < count and y + tops[last + 1] - tops[first] <= height + 0.5:
					last += 1
				if part.is_heading and last < count and items:
					last = first # Keep its lines together.
				if last == first and items.is_empty():
					last += 1 # Taller than a page, so it can't be helped.
				if last > first:
					items.append({"chapter": chapter, "block": part.block, "first": first, "last": last, "y": y, "part": part})
					y += tops[last] - tops[first]
					first = last
				if first < count:
					# Don't leave a heading alone at the bottom of a page.
					var moved := []
					while last == 0 and items.size() > 1 and items[-1].part.is_heading:
						moved.push_front(items.pop_back())
					_add_page(items)
					items = moved
					y = 0.0
					if moved:
						var top: float = moved[0].y
						for item in moved:
							item.y -= top
						var heading: Dictionary = moved[-1].part
						y = moved[-1].y + heading.tops[-1] + maxf(heading.after, part.before)
	if items:
		_add_page(items)
	document.get_toc() # So that it is quick from now on.


func _add_page(items: Array) -> void:
	var from: Dictionary = items[0]
	var to: Dictionary = items[-1]
	_starts.append(Vector3i(from.chapter, from.block, from.part.starts[from.first] if from.first > 0 else 0))
	var is_done: bool = to.last >= to.part.starts.size()
	_ends.append(Vector3i(to.chapter, to.block, to.part.length if is_done else to.part.starts[to.last]))
	for item in items:
		item.erase("part")
	_pages.append(items)


func _draw_page() -> void:
	if _drawing.is_empty():
		return
	_canvas.draw_rect(Rect2(Vector2.ZERO, layout.page_size), layout.paper_color)
	var corner := layout.get_content_rect().position
	for item in _drawing:
		var box := _get_box(item.chapter, item.block)
		layout.get_renderer(box.block.type)._draw(box, _canvas, corner + Vector2(0, item.y), item.first, item.last)
