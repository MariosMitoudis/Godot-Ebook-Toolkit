@tool
extends BookFormat
## An example of adding a file format: plain text, with "# " for headings and "> " for
## quotes. Each heading starts a chapter.

var _chapters: Array[PackedStringArray] = []


func _recognize(_start: PackedByteArray, path: String) -> bool:
	return path.get_extension().to_lower() == "txt"


func _open(bytes: PackedByteArray, _password: String) -> BookDocument.OpenError:
	_chapters.append(PackedStringArray())
	for paragraph in bytes.get_string_from_utf8().replace("\r", "").split("\n\n", false):
		if paragraph.begins_with("# "):
			if _chapters[-1]:
				_chapters.append(PackedStringArray())
			contents.append({"title": paragraph.substr(2), "level": 0, "href": str(_chapters.size() - 1)})
		_chapters[-1].append(paragraph.replace("\n", " "))
	return BookDocument.OpenError.OK


func _get_chapter_count() -> int:
	return _chapters.size()


func _load_chapter(index: int) -> Array[BookBlock]:
	var blocks: Array[BookBlock] = []
	for paragraph in _chapters[index]:
		var block := BookBlock.new()
		block.text = paragraph
		if paragraph.begins_with("# "):
			block.type = BookBlock.HEADING
			block.level = 1
			block.text = paragraph.substr(2)
		elif paragraph.begins_with("> "):
			block.type = BookBlock.QUOTE
			block.text = paragraph.substr(2)
		blocks.append(block)
	return blocks


func _find_link(href: String, _document: BookDocument) -> Vector2i:
	return Vector2i(href.to_int(), 0)
