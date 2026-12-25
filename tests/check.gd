extends SceneTree
## Checks the addon with the sample books. Run it from the project folder:
## godot --headless --script res://tests/check.gd

const BOOKS := "res://examples/books/"
const Pdf := preload("res://addons/ebook_toolkit/formats/pdf_format.gd")
const Writer := preload("res://addons/ebook_toolkit/formats/epub_writer.gd")

var _failed := 0


func _initialize() -> void:
	_check("page numbers count along", Pdf._compare_labels("Chapter 6 Rules 119", "118 Part Two", -1) == 0
		and Pdf._compare_labels("Chapter 6 Rules 119", "Chapter 6 Rules 121", 2) == 2
		and Pdf._compare_labels("12", "13", 1) == 2 and Pdf._compare_labels("12", "12", 1) == 0)
	_check("text sizes are read", Writer._size_of("1.1em", 1.0) == 1.1 and Writer._size_of("1.5rem", 2.0) == 1.5
		and Writer._size_of("80%", 1.0) == 0.8)
	for reflow in [true, false]:
		for file in ["sample.epub", "sample.pdf"]:
			await _check_book(file, reflow)
	_check("missing file", BookDocument.open("res://no.epub").error == BookDocument.OpenError.NOT_FOUND)
	var book := Ebook.new()
	book.open(BOOKS + "sample.epub") # Before it is in the tree.
	root.add_child(book)
	await book.opened
	_check("a book opened before it is ready opens once", book.page_count > 0 and book._request == 1)
	book.queue_free()
	BookPages.new(BookDocument.open(BOOKS + "sample.pdf"), BookLayout.new()).build.call() # Still going when this quits. That must not freeze.
	print("%d failed" % _failed if _failed else "All good")
	quit(mini(_failed, 1))


func _check_book(file: String, reflow: bool) -> void:
	var name := "%s, reflow %s: " % [file, reflow]
	var document := BookDocument.open(BOOKS + file)
	_check(name + "opens", document.error == BookDocument.OpenError.OK)
	var layout := BookLayout.new()
	layout.reflow = reflow
	layout.page_size = Vector2(400, 300)
	var pages := BookPages.new(document, layout)
	await pages.build()
	var shown := ""
	var turned_back := true
	for page in pages.page_count:
		shown += pages.get_page_text(page)
		turned_back = turned_back and pages.location_to_page(pages.page_to_location(page)) == page
	_check(name + "pages and locations match", pages.page_count > 0 and turned_back)
	var text := ""
	var missed := 0
	for chapter in document.chapter_count:
		for block in document.get_chapter(chapter):
			if block.type == BookBlock.IMAGE or block.is_decoration:
				continue
			text += block.text
			for i in range(0, block.text.length(), 7):
				var from := "%s:%d" % [block.id, i]
				var page := pages.location_to_page(from)
				var rects := pages.range_to_rects(page, from, "%s:%d" % [block.id, i + 1])
				if block.text[i] != " " and (rects.size() != 1 or pages.point_to_location(page, rects[0].get_center(), true) != from):
					missed += 1
	_check(name + "every letter is where it should be, %d missed" % missed, missed == 0)
	if reflow:
		_check(name + "no text is lost", _squash(shown) == _squash(text.replace(BookBlock.PICTURE, "")))


func _squash(text: String) -> String:
	return text.replace(" ", "").replace("\n", "")


func _check(what: String, good: bool) -> void:
	if not good:
		_failed += 1
	print("ok    " if good else "FAIL  ", what)
