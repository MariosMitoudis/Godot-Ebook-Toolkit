@tool
extends BookFormat
## EPUB 2 and 3.

const Markup := preload("markup.gd")
const Css := preload("css.gd")
const ZipArchive := preload("zip_archive.gd")
const Writer := preload("epub_writer.gd")

const _FONT_SCRAMBLING := ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]

var _zip := ZipArchive.new()
var _files: PackedStringArray = [] # One for each chapter.
var _cover := ""
var _css_sources := {}
var _anchors := {} # chapter -> {id: block}


func _recognize(start: PackedByteArray, _path: String) -> bool:
	return start.slice(0, 2).get_string_from_ascii() == "PK"


func _open(bytes: PackedByteArray, _password: String) -> BookDocument.OpenError:
	if not _zip.open(bytes):
		return BookDocument.OpenError.DAMAGED
	for method in Markup.find_all(_read_markup("META-INF/encryption.xml"), "encryptionmethod"):
		if not method.attrs.get("algorithm", "") in _FONT_SCRAMBLING:
			return BookDocument.OpenError.PROTECTED
	if not _zip.has("META-INF/container.xml"):
		return BookDocument.OpenError.UNSUPPORTED # Some other kind of ZIP.
	var opf_path: String = Markup.find(_read_markup("META-INF/container.xml"), "rootfile").attrs.get("full-path", "")
	if not _zip.has(opf_path):
		return BookDocument.OpenError.DAMAGED
	var opf := _read_markup(opf_path)
	var dir := opf_path.get_base_dir()
	for key in ["title", "language", "publisher", "description", "date", "identifier"]:
		var node := Markup.find(opf, key)
		if node.name:
			metadata[key] = Markup.text_of(node).strip_edges()
	metadata.author = ", ".join(Markup.find_all(opf, "creator").map(
		func(n: Dictionary) -> String: return Markup.text_of(n).strip_edges()))

	var cover_id := ""
	for meta in Markup.find_all(opf, "meta"):
		if meta.attrs.get("name", "") == "cover":
			cover_id = meta.attrs.get("content", "")
	var by_id := {}
	var nav := ""
	var ncx := ""
	for item in Markup.find_all(Markup.find(opf, "manifest"), "item"):
		var file := Writer.resolve(dir, item.attrs.get("href", ""))
		var id: String = item.attrs.get("id", "")
		var props: PackedStringArray = item.attrs.get("properties", "").split(" ")
		by_id[id] = file
		if "nav" in props:
			nav = file
		if "cover-image" in props or (id == cover_id and _cover.is_empty()):
			_cover = file
		if item.attrs.get("media-type", "") == "application/x-dtbncx+xml":
			ncx = file
	for ref in Markup.find_all(Markup.find(opf, "spine"), "itemref"):
		var file: String = by_id.get(ref.attrs.get("idref", ""), "")
		if _zip.has(file):
			_files.append(file)
	if _files.is_empty():
		return BookDocument.OpenError.DAMAGED
	if _cover.is_empty() or _cover.get_extension().to_lower() in ["xhtml", "html", "htm"]:
		_cover = _first_image(_cover if _zip.has(_cover) else _files[0])
	if nav:
		_read_nav(nav)
	if contents.is_empty() and ncx:
		_read_ncx(Markup.find(_read_markup(ncx), "navmap"), ncx.get_base_dir(), 0)
	return BookDocument.OpenError.OK


func _get_chapter_count() -> int:
	return _files.size()


func _get_cover() -> Image:
	return _load_image(_cover)


func _load_image(name: String) -> Image:
	var bytes := _zip.read(name)
	if bytes.size() < 12:
		return null
	# Go by content: extensions in books are often wrong.
	var image := Image.new()
	var result := ERR_FILE_UNRECOGNIZED
	if bytes[0] == 0xff and bytes[1] == 0xd8:
		result = image.load_jpg_from_buffer(bytes)
	elif bytes[0] == 0x89 and bytes[1] == 0x50:
		result = image.load_png_from_buffer(bytes)
	elif bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
		result = image.load_webp_from_buffer(bytes)
	elif bytes.slice(0, 1024).get_string_from_utf8().contains("<svg") or name.get_extension().to_lower() == "svg":
		result = image.load_svg_from_buffer(bytes)
	return image if result == OK and not image.is_empty() else null


func _find_link(href: String, document: BookDocument) -> Vector2i:
	var chapter := -1
	var path := href.get_slice("#", 0).to_lower()
	for i in _files.size():
		if _files[i].to_lower() == path:
			chapter = i
			break
	if chapter < 0 or not "#" in href:
		return Vector2i(chapter, 0)
	document.get_chapter(chapter) # Finds the anchors.
	return Vector2i(chapter, _anchors.get(chapter, {}).get(href.get_slice("#", 1), 0))


func _load_chapter(index: int) -> Array[BookBlock]:
	var path := _files[index]
	var doc := _read_markup(path)
	var css := Css.new()
	for link in Markup.find_all(doc, "link"):
		if "stylesheet" in link.attrs.get("rel", ""):
			var css_path := Writer.resolve(path.get_base_dir(), link.attrs.get("href", ""))
			if not _css_sources.has(css_path):
				_css_sources[css_path] = Markup.decode(_zip.read(css_path))
			css.add(_css_sources[css_path])
	for style in Markup.find_all(doc, "style"):
		css.add(Markup.text_of(style))
	var writer := Writer.new()
	writer.css = css
	writer.file = path
	var body := Markup.find(doc, "body")
	writer.walk(body if body.name else doc, {"bold": false, "italic": false, "underline": false,
		"strike": false, "code": false, "pre": false, "script": 0, "size": 1.0, "base": 1.0, "align": -1,
		"first_line": false, "heading": 0, "list": 0, "quote": 0, "href": ""})
	writer.flush()
	for id in writer.waiting_anchors:
		writer.anchors[id] = maxi(writer.blocks.size() - 1, 0)
	_anchors[index] = writer.anchors
	return writer.blocks


func _read_nav(path: String) -> void:
	var navs := Markup.find_all(_read_markup(path), "nav")
	var picked := navs.filter(func(n: Dictionary) -> bool: return "toc" in str(n.attrs.get("type", "")).split(" "))
	if picked or navs:
		_read_nav_list(Markup.find((picked if picked else navs)[0], "ol"), path.get_base_dir(), 0)


func _read_nav_list(list: Dictionary, dir: String, level: int) -> void:
	for li in list.children:
		if not (li is Dictionary and li.name == "li"):
			continue
		for child in li.children:
			if child is Dictionary and child.name in ["a", "span"]:
				# A heading without a link leads to its first linked child.
				var href: String = child.attrs.get("href", Markup.find(li, "a").attrs.get("href", ""))
				_add_contents(Markup.text_of(child), href, dir, level)
			elif child is Dictionary and child.name == "ol":
				_read_nav_list(child, dir, level + 1)


func _read_ncx(parent: Dictionary, dir: String, level: int) -> void:
	for point in parent.children:
		if point is Dictionary and point.name == "navpoint":
			_add_contents(Markup.text_of(Markup.find(point, "navlabel")),
				Markup.find(point, "content").attrs.get("src", ""), dir, level)
			_read_ncx(point, dir, level + 1)


func _add_contents(text: String, href: String, dir: String, level: int) -> void:
	contents.append({"title": Writer.space_re.sub(text, " ", true).strip_edges(), "level": level, "href": Writer.full_href(dir, "", href)})


func _first_image(chapter: String) -> String:
	var doc := _read_markup(chapter)
	for name in ["img", "image"]:
		var node := Markup.find(doc, name)
		if node.name:
			return Writer.resolve(chapter.get_base_dir(), node.attrs.get("src", node.attrs.get("href", "")))
	return ""


func _read_markup(path: String) -> Dictionary:
	return Markup.parse(Markup.decode(_zip.read(path)))
