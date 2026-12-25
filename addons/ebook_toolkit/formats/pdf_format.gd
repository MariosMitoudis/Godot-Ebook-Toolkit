@tool
extends BookFormat
## PDF, read by PDFium through the native part in addons/ebook_toolkit/bin. Each page is a
## chapter. PDFs store loose lines, so what is a heading, a paragraph or a page number is
## worked out.

const _WRONG_PASSWORD := 4 # FPDF_ERR_PASSWORD
const _UNSUPPORTED_SECURITY := 5 # FPDF_ERR_SECURITY
const _INFO := {"Title": "title", "Author": "author", "Subject": "description", "CreationDate": "date"}

const _ENDS := [".", "!", "?", ":", "”", "\"", "’", ")"]
const _EDGE := 0.12 # Running headers and page numbers are this close to the top or bottom.

static var _bullet_re := RegEx.create_from_string("^[•▪◦‣●■○]\\s*")
static var _roman_re := RegEx.create_from_string("^[ivxlc]+$")
static var _digits_re := RegEx.create_from_string("[0-9]+")
static var _number_re := RegEx.create_from_string("^([0-9]{1,5})\\b|\\b([0-9]{1,5})$")
static var _symbols_re := RegEx.create_from_string("[^\\p{L}\\p{N}]+")

var _pdf: RefCounted
var _rects := {} # page -> Array of PackedVector4Array, one for each block
var _mutex := Mutex.new()
var _lines := {} # page -> lines, for the pages read last
var _image_sizes := {}
var _sections := {} # page -> outline entries that lead there


func _recognize(start: PackedByteArray, _path: String) -> bool:
	return start.hex_encode().contains("255044462d") # "%PDF-"


func _open(bytes: PackedByteArray, password: String) -> BookDocument.OpenError:
	if not ClassDB.class_exists("EbookPdf"):
		push_error("PDF support is not included for this system. See the addon's README.")
		return BookDocument.OpenError.UNSUPPORTED
	_pdf = ClassDB.instantiate("EbookPdf")
	match _pdf.open(bytes, password):
		0:
			pass
		_WRONG_PASSWORD:
			return BookDocument.OpenError.PASSWORD_NEEDED
		_UNSUPPORTED_SECURITY:
			return BookDocument.OpenError.PROTECTED
		_:
			return BookDocument.OpenError.DAMAGED
	for key in _INFO:
		var value: String = _pdf.get_info(key).strip_edges()
		if key == "Title" and value.get_extension().to_lower() in ["pdf", "doc", "docx", "indd", "qxd"]:
			continue # A leftover file name.
		if value:
			metadata[_INFO[key]] = value
	for entry in _pdf.get_outline():
		contents.append(entry)
		_sections.get_or_add(entry.href.get_slice(":", 1).to_int(), []).append(entry)
	return BookDocument.OpenError.OK


func _get_chapter_count() -> int:
	return _pdf.get_page_count()


func _get_cover() -> Image:
	var size := _get_page_size(0)
	var zoom := 1200.0 / maxf(maxf(size.x, size.y), 1.0)
	return _render_page(0, Vector2i((size * zoom).ceil()))


func _is_fixed_layout() -> bool:
	return true


func _get_page_size(page: int) -> Vector2:
	return _pdf.get_page_size(page)


func _render_page(page: int, size: Vector2i) -> Image:
	return _pdf.render(page, size)


func _find_link(href: String, document: BookDocument) -> Vector2i:
	if not href.begins_with("page:"):
		return Vector2i(-1, -1)
	var page := href.get_slice(":", 1).to_int()
	if href.get_slice_count(":") > 2:
		var height := href.get_slice(":", 2).to_float()
		var blocks := document.get_chapter(page)
		for i in blocks.size():
			var rects := _get_character_rects(page, i)
			if not blocks[i].is_decoration and rects and rects[-1].y + rects[-1].w / 2.0 > height:
				return Vector2i(page, i)
	return Vector2i(page, 0)


## Pictures are called "page/number", or "page/all" for a picture of the whole page.
func _load_image(name: String) -> Image:
	var page := name.get_slice("/", 0).to_int()
	if name.ends_with("/all"):
		var size := _get_page_size(page)
		return _render_page(page, Vector2i((size * 1600.0 / maxf(maxf(size.x, size.y), 1.0)).ceil()))
	return _pdf.get_image(page, name.get_slice("/", 1).to_int())


func _get_image_size(name: String) -> Vector2:
	_mutex.lock()
	var size: Vector2 = _image_sizes.get(name, Vector2.ZERO)
	_mutex.unlock()
	return size


func _get_character_rects(page: int, block: int) -> PackedVector4Array:
	_mutex.lock()
	var rects: Array = _rects.get(page, [])
	_mutex.unlock()
	return rects[block] if block < rects.size() else PackedVector4Array()


func _load_chapter(index: int) -> Array[BookBlock]:
	var points := _get_page_size(index)
	var text := []
	var decoration := []
	for line in _get_lines(index):
		(decoration if _is_decoration(index, line) else text).append(line)
	var body := _get_body_size(index)
	var continues := _continues(index, body)
	var found := _join_lines(text, points, body) # [block, rects]
	if continues and found:
		_continue_text(found[0], _get_text_lines(index - 1)[-1].hyphen)
	var sizes := {}
	var areas: Array = _pdf.get_image_rects(index)
	for i in areas.size():
		var pair := _make_picture("%d/%d" % [index, i], areas[i])
		sizes[pair[0].image] = areas[i].size * points * 16.0 / body
		if maxf(areas[i].size.x, areas[i].size.y) < 0.03 or (text and areas[i].get_area() > 0.8):
			pair[0].is_decoration = true
			decoration.append(pair)
			continue
		# Before the first text that starts below the middle of the picture.
		var at := found.size()
		for j in found.size():
			if found[j][1][0].y >= areas[i].get_center().y:
				at = j
				break
		found.insert(at, pair)
	if found.is_empty() and _pdf.get_object_count(index) > 0:
		# Made of lines and shapes only.
		found.append(_make_picture("%d/all" % index, Rect2(0, 0, 1, 1)))
		sizes["%d/all" % index] = points * 16.0 / body
	if found and not continues and _starts_section(index, found[0][0].text):
		found[0][0].starts_page = true
	for part in decoration:
		if part is Array:
			found.append(part)
			continue
		for pair in _join_lines([part], points, body):
			pair[0].is_decoration = true
			found.append(pair)
	for link in _pdf.get_links(index):
		_add_link(found, link)
	var blocks: Array[BookBlock] = []
	var rects := []
	for pair in found:
		blocks.append(pair[0])
		rects.append(pair[1])
	_mutex.lock()
	_rects[index] = rects
	_image_sizes.merge(sizes)
	_mutex.unlock()
	return blocks


# Only called while a chapter loads, which happens one at a time.
func _get_lines(page: int) -> Array:
	if page < 0 or page >= _pdf.get_page_count():
		return []
	if not _lines.has(page):
		if _lines.size() > 32:
			_lines.erase(_lines.keys()[0])
		# Printers' marks are outside the visible page.
		_lines[page] = _pdf.get_text_lines(page).filter(func(line: Dictionary) -> bool:
			return Rect2(0, 0, 1, 1).has_point(line.rect.get_center()) and line.text.strip_edges())
	return _lines[page]


func _get_text_lines(page: int) -> Array:
	return _get_lines(page).filter(func(line: Dictionary) -> bool: return not _is_decoration(page, line))


# Running headers and page numbers: near the edge, and the pages around have the same, or
# a number that counts along.
func _is_decoration(page: int, line: Dictionary) -> bool:
	if not line.has("decoration"):
		var y: float = line.rect.get_center().y
		var text: String = line.text.strip_edges()
		line.decoration = false
		if y < _EDGE or y > 1.0 - _EDGE:
			line.decoration = _roman_re.search(text) != null
			var matches := 0
			for distance in [-1, 1, -2, 2]:
				for other in _get_lines(page + distance):
					if absf(other.rect.get_center().y - y) < 0.015:
						matches += _compare_labels(text, other.text.strip_edges(), distance)
			line.decoration = line.decoration or matches >= 2
	return line.decoration


# 2 is a sure match. 1 could also be two lines of an index, with numbers by accident.
static func _compare_labels(text: String, other: String, distance: int) -> int:
	var words := _digits_re.sub(text, "", true).strip_edges()
	if words.length() > 2 and words == _digits_re.sub(other, "", true).strip_edges():
		return 2
	for a in _number_re.search_all(text):
		for b in _number_re.search_all(other):
			if a.get_string().to_int() + distance == b.get_string().to_int() and (a.get_start() == 0) == (b.get_start() == 0):
				return 1 if words else 2
	return 0


# The size of most of the text around a page, since one page can be all title.
func _get_body_size(page: int) -> float:
	var weights := {} # text size -> number of characters
	for near in range(page - 2, page + 3):
		for line in _get_lines(near):
			var size := maxf(snappedf(line.size, 0.5), 1.0)
			weights[size] = weights.get(size, 0) + line.text.length()
	var body := 12.0
	for size in weights:
		if weights[size] > weights.get(body, 0):
			body = size
	return body


# shortcut: a paragraph is not joined over a footnote or picture at the end of a page,
# sort those behind the text if that turns out to matter.
func _continues(page: int, body: float) -> bool:
	var before := _get_text_lines(page - 1)
	var text := _get_text_lines(page)
	if before.is_empty() or text.is_empty():
		return false
	var last: Dictionary = before[-1]
	var first: Dictionary = text[0]
	var end: String = last.text.strip_edges().right(1)
	var right := 0.0
	for line in before:
		right = maxf(right, line.rect.end.x)
	return last.hyphen or not (end in _ENDS or end.is_valid_int() or last.rect.end.x < right - 0.15
		or first.size > body * 1.15 or absf(first.size - last.size) > body * 0.15
		or _is_all_bold(first) != _is_all_bold(last) or _bullet_re.search(first.text.strip_edges()))


# The space goes in the text, so that joining it to the page before gives whole words.
static func _continue_text(pair: Array, is_split_word: bool) -> void:
	var block: BookBlock = pair[0]
	block.type = BookBlock.PARAGRAPH
	block.continues = true
	block.first_line_indent = false
	block.space_before = 0.0
	if is_split_word:
		return
	block.text = " " + block.text
	var first: Vector4 = pair[1][0]
	pair[1].insert(0, Vector4(first.x, first.y, 0, first.w))
	for span in block.spans:
		span.start += 1
		span.end += 1


# Whether the outline has an entry for the top of this page.
func _starts_section(page: int, text: String) -> bool:
	var start := _symbols_re.sub(text, "", true).to_lower()
	for entry in _sections.get(page, []):
		var title := _symbols_re.sub(entry.title, "", true).to_lower()
		if entry.level == 0 or (start.length() > 2 and (start in title or title in start)):
			return true
	return false


static func _make_picture(name: String, area: Rect2) -> Array:
	var block := BookBlock.new()
	block.type = BookBlock.IMAGE
	block.image = name
	return [block, PackedVector4Array([Vector4(area.position.x, area.position.y, area.size.x, area.size.y)])]


static func _add_link(found: Array, link: Dictionary) -> void:
	for pair in found:
		if pair[0].type == BookBlock.IMAGE:
			continue
		var start := -1
		var end := -1
		for i in pair[1].size():
			var r: Vector4 = pair[1][i]
			if link.rect.has_point(Vector2(r.x + r.z / 2.0, r.y + r.w / 2.0)):
				start = i if start < 0 else start
				end = i + 1
		if start >= 0:
			var links: Array[Dictionary] = pair[0].links
			if links and links[-1].href == link.href and links[-1].end >= start - 1:
				links[-1].end = maxi(end, links[-1].end) # One link over two lines.
			else:
				links.append({"start": start, "end": end, "href": link.href})
			links.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.start < b.start)
			return


static func _join_lines(lines: Array, points: Vector2, body: float) -> Array:
	var out := []
	if lines.is_empty():
		return out
	var steps := []
	var left := INF
	for i in lines.size():
		var line: Dictionary = lines[i]
		line.area = Rect2(line.rect.position * points, line.rect.size * points)
		left = minf(left, line.area.position.x)
		if i > 0:
			var step: float = (line.baseline - lines[i - 1].last_baseline) * points.y
			if step > line.size * 0.7 and step < line.size * 2.5:
				steps.append(step / maxf(line.size, 1.0))
	steps.sort()
	@warning_ignore("integer_division")
	var spacing: float = steps[steps.size() / 2] if steps else 1.2
	var group := []
	var gap := 0.5 # Extra space above the group, compared to its text size.
	for i in lines.size():
		if i > 0 and _starts_paragraph(lines[i - 1], lines[i], spacing, points):
			_add_paragraph(out, group, body, left, gap)
			group = []
			gap = (lines[i].baseline - lines[i - 1].last_baseline) * points.y / maxf(lines[i].size, 1.0) - spacing
			gap = clampf(gap, 0.0, 1.5) if gap > 0.15 else 0.0
		group.append(lines[i])
	_add_paragraph(out, group, body, left, gap)
	return out


static func _add_paragraph(out: Array, lines: Array, body: float, left: float, gap: float) -> void:
	var block := BookBlock.new()
	var rects := PackedVector4Array()
	for i in lines.size():
		var line: Dictionary = lines[i]
		if i > 0 and not lines[i - 1].hyphen and not block.text.ends_with(" "):
			var end := rects[-1]
			block.text += " "
			rects.append(Vector4(end.x + end.z, end.y, 0, end.w))
		for span in line.spans:
			var start: int = block.text.length() + span.start
			var stop: int = block.text.length() + span.end
			var last: Dictionary = block.spans[-1] if block.spans else {}
			if last and last.end >= start - 1 and last.get("bold", false) == span.bold and last.get("italic", false) == span.italic:
				last.end = stop
			else:
				var style := {"start": start, "end": stop}
				if span.bold:
					style.bold = true
				if span.italic:
					style.italic = true
				block.spans.append(style)
		block.text += line.text
		rects.append_array(line.rects)
	# Trim both ends, and the bullet of a list item, keeping text and rects in step.
	var cut := block.text.length() - block.text.lstrip(" \t").length()
	var bullet := _bullet_re.search(block.text.substr(cut))
	if bullet:
		block.type = BookBlock.LIST
		block.level = 1
		block.marker = "•"
		cut += bullet.get_end()
	var length := block.text.rstrip(" \t").length() - cut
	if length <= 0:
		return
	block.text = block.text.substr(cut, length)
	rects = rects.slice(cut, cut + length)
	var spans: Array[Dictionary] = []
	for span in block.spans:
		span.start = clampi(span.start - cut, 0, length)
		span.end = clampi(span.end - cut, 0, length)
		if span.end > span.start:
			spans.append(span)
	block.spans = spans
	var size: float = lines[0].size / body
	var is_bold := lines.all(_is_all_bold) and length < 120 and not block.text.right(1) in _ENDS
	var indent: float = (lines[0].area.position.x - (lines[1].area.position.x if lines.size() > 1 else left)) / maxf(lines[0].size, 1.0)
	block.first_line_indent = indent > 0.8 and indent < 4.0 and not bullet
	block.space_before = 0.0 if block.first_line_indent and gap == 0.5 else gap
	block.space_after = 0.0
	if (size >= 1.15 or (is_bold and size >= 0.95)) and length < 200 and not bullet:
		block.type = BookBlock.HEADING
		block.level = 1 if size >= 1.6 else 2 if size >= 1.35 else 3
		block.first_line_indent = false
		block.space_before = maxf(gap, 0.8)
		block.space_after = 0.4
	out.append([block, rects])


static func _starts_paragraph(before: Dictionary, line: Dictionary, spacing: float, points: Vector2) -> bool:
	if before.hyphen:
		return false
	var a: Rect2 = before.area
	var b: Rect2 = line.area
	var size := maxf(line.size, 1.0)
	if absf(line.size - before.size) > size * 0.15:
		return true
	var step: float = (line.baseline - before.last_baseline) * points.y
	if absf(step) < size * 0.5:
		return false # Same row.
	if _bullet_re.search(line.text.strip_edges()):
		return true
	var finished: bool = before.text.strip_edges().right(1) in _ENDS
	if step < 0.0:
		return finished or b.position.x < a.end.x # Otherwise it goes on in the next column.
	return step > size * spacing * 1.3 \
		or (b.position.x - a.position.x > size * 0.8 and not _bullet_re.search(before.text.strip_edges())) \
		or (finished and a.end.x < b.end.x - size * 3.0) \
		or _is_all_bold(line) != _is_all_bold(before) and (_is_all_bold(line) or _is_all_bold(before)) \
			and line.spans.size() < 2 and before.spans.size() < 2


static func _is_all_bold(line: Dictionary) -> bool:
	return line.spans.size() == 1 and line.spans[0].bold and line.spans[0].end - line.spans[0].start >= line.text.strip_edges().length()
