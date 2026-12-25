@tool
class_name BookDocument
extends RefCounted
## An open book: its content, without any idea of pages or looks.
##
## A location is a string made of a block's id and a character offset, such as
## "4.12:80". It stays right when the text size, the page size or anything else about
## the layout changes, so it is what to save for bookmarks and the reading place.

enum OpenError {
	OK, ## The book is open.
	NOT_FOUND, ## The file doesn't exist or can't be read.
	UNSUPPORTED, ## Not a format that any [BookFormat] knows.
	DAMAGED, ## The right format, but broken.
	PROTECTED, ## Locked with copy protection (DRM).
	PASSWORD_NEEDED, ## Needs a password, or the one given was wrong.
}

const _MESSAGES := {
	OpenError.OK: "",
	OpenError.NOT_FOUND: "The file could not be found or read.",
	OpenError.UNSUPPORTED: "This kind of file is not supported.",
	OpenError.DAMAGED: "The file is damaged and can't be read.",
	OpenError.PROTECTED: "The book is copy-protected (DRM) and can't be opened.",
	OpenError.PASSWORD_NEEDED: "The book needs a password, or the password is wrong.",
}

static var _formats: Array[Script] = []

## Why the book could not be opened, or [constant OpenError.OK].
var error := OpenError.OK
## [member error] as a sentence in English. Empty if the book is open.
var error_message: String:
	get:
		return get_error_text(error)
## Title, author, language, publisher, description, date and identifier, if known.
var metadata: Dictionary:
	get:
		return _format.metadata if _format else {}
var title: String:
	get:
		return metadata.get("title", "")
var author: String:
	get:
		return metadata.get("author", "")
## How many chapters (or files, or PDF pages) the book is made of.
var chapter_count := 0
## True if the file has pages with a fixed look, as in PDF. Each is a chapter then. See
## [member BookLayout.reflow] for showing them that way or not.
var is_fixed_layout := false

static var _tasks: Array[int] = [] # Running in other threads.
static var _quitting := false # Long tasks stop early.

var _format: BookFormat
var _chapters := {} # index -> Array[BookBlock]
var _toc: Array[Dictionary] = []
var _toc_ready := false
var _image_sizes := {}
var _mutex := Mutex.new() # Content may be asked for from several threads at once.


## An error as a sentence in English.
static func get_error_text(code: OpenError) -> String:
	return _MESSAGES[code]


## Adds a file format. Formats added last are tried first.
static func add_format(format: Script) -> void:
	if not format in _formats:
		_formats.push_front(format)


static func remove_format(format: Script) -> void:
	_formats.erase(format)


## Opens a res://, user:// or absolute path. Always returns a document: check
## [member error] before using it.
static func open(path: String, password := "") -> BookDocument:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		if path.begins_with("res://") and not OS.has_feature("editor"):
			push_warning("Books are only exported if the Ebook Toolkit plugin is on in Project Settings > Plugins.")
		var failed := BookDocument.new()
		failed.error = OpenError.NOT_FOUND
		return failed
	return open_buffer(file.get_buffer(file.get_length()), password, path)


## Opens a book that is already in memory. [param path] is only a hint for the format
## and the title.
static func open_buffer(bytes: PackedByteArray, password := "", path := "") -> BookDocument:
	var document := BookDocument.new()
	var start := bytes.slice(0, 1024)
	var known: Array[Script] = _formats.duplicate()
	known.append_array([preload("../formats/epub_format.gd"), preload("../formats/pdf_format.gd")])
	document.error = OpenError.UNSUPPORTED
	for script in known:
		var format: BookFormat = script.new()
		if format._recognize(start, path):
			document.error = format._open(bytes, password)
			if document.error == OpenError.OK:
				document._format = format
				document.chapter_count = format._get_chapter_count()
				document.is_fixed_layout = format._is_fixed_layout()
				if document.title.is_empty():
					format.metadata.title = path.get_file().get_basename()
			break
	return document


## Same as [method open], on another thread so the game doesn't stutter. Use await.
static func open_async(path: String, password := "") -> BookDocument:
	var result: Array[BookDocument] = [null]
	await run_in_thread(func() -> void: result[0] = open(path, password))
	return result[0]


## The blocks of a chapter, in reading order.
func get_chapter(index: int) -> Array[BookBlock]:
	var blocks: Array[BookBlock] = []
	if index < 0 or index >= chapter_count:
		return blocks
	_mutex.lock()
	if _chapters.has(index):
		blocks = _chapters[index]
	else:
		blocks = _format._load_chapter(index)
		for i in blocks.size():
			blocks[i].id = "%d.%d" % [index, i]
		_chapters[index] = blocks
	_mutex.unlock()
	return blocks


## The block with this id, or null.
func get_block(id: String) -> BookBlock:
	var at := _parse(id)
	var blocks := get_chapter(at.x)
	return blocks[at.y] if at.y >= 0 and at.y < blocks.size() else null


## Table of contents: dictionaries with "title", "level" (from 0) and "location". Can
## take a while the first time in a large book, unless [BookPages] has been built.
func get_toc() -> Array[Dictionary]:
	if not _toc_ready and _format:
		var toc: Array[Dictionary] = []
		for entry in _format.contents:
			toc.append({"title": entry.title, "level": entry.level, "location": resolve_link(entry)})
		_toc = toc
		_toc_ready = true
	return _toc


## The cover picture, or null.
func get_cover() -> Image:
	return _format._get_cover() if _format else null


## The picture of an [constant BookBlock.IMAGE] block, or of an "image" in a span.
func get_image(name: String) -> Image:
	return _format._load_image(name) if _format and name else null


## How large a picture is meant to be next to 16 pixel text.
func get_image_size(name: String) -> Vector2:
	_mutex.lock()
	var known: Variant = _image_sizes.get(name)
	_mutex.unlock()
	if known == null:
		known = _format._get_image_size(name) if _format else Vector2.ZERO
		_mutex.lock()
		_image_sizes[name] = known
		_mutex.unlock()
	return known


## The location a link leads to. Empty if it leaves the book; "href" is then a web address.
func resolve_link(link: Dictionary) -> String:
	if _format == null or not link.get("href", ""):
		return ""
	var at := _format._find_link(link.href, self)
	return make_location(at.x, maxi(at.y, 0), 0) if at.x >= 0 else ""


## Finds text anywhere in the book, on another thread. Use await. Returns dictionaries
## with "from" and "to" (locations) and "excerpt" (the text around it).
func search(query: String, match_case := false, limit := 500) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if not query.is_empty():
		await run_in_thread(_search.bind(query, match_case, limit, found))
	return found


func _search(query: String, match_case: bool, limit: int, found: Array[Dictionary]) -> void:
	for chapter in chapter_count:
		if _quitting:
			return
		for block in get_chapter(chapter):
			if block.type == BookBlock.IMAGE:
				continue
			var at := -1
			while true:
				at = block.text.find(query, at + 1) if match_case else block.text.findn(query, at + 1)
				if at < 0:
					break
				var start := maxi(at - 40, 0)
				var end := mini(at + query.length() + 40, block.text.length())
				found.append({"from": block.id + ":%d" % at, "to": block.id + ":%d" % (at + query.length()),
					"excerpt": ("…" if start > 0 else "") + block.text.substr(start, end - start).replace("\n", " ")
						+ ("…" if end < block.text.length() else "")})
				if found.size() >= limit:
					return


## The text between two locations, with a line break between blocks.
func get_text(from: String, to: String) -> String:
	if compare_locations(from, to) > 0:
		return get_text(to, from)
	var a := _parse(from)
	var b := _parse(to)
	var text := ""
	var started := false
	for chapter in range(maxi(a.x, 0), mini(b.x, chapter_count - 1) + 1):
		var blocks := get_chapter(chapter)
		for i in blocks.size():
			var start := a.z if chapter == a.x and i == a.y else 0
			var end := b.z if chapter == b.x and i == b.y else blocks[i].text.length()
			if (chapter == a.x and i < a.y) or (chapter == b.x and i > b.y) or blocks[i].type == BookBlock.IMAGE:
				continue
			var is_end := (chapter == a.x and i == a.y) or (chapter == b.x and i == b.y)
			if blocks[i].is_decoration and not is_end:
				continue
			text += ("\n" if started and not blocks[i].continues else "") + blocks[i].text.substr(start, end - start)
			started = true
	return text.replace(BookBlock.PICTURE, "")


#region Locations

static func make_location(chapter: int, block: int, offset: int) -> String:
	return "%d.%d:%d" % [chapter, block, offset]


## Below 0 if [param a] comes first, above 0 if [param b] does, 0 if they are the same.
static func compare_locations(a: String, b: String) -> int:
	var x := _parse(a)
	var y := _parse(b)
	return -1 if x < y else 1 if x > y else 0


# (chapter, block, offset). Anything unreadable becomes the start of the book.
static func _parse(location: String) -> Vector3i:
	var block := location.get_slice(":", 0)
	return Vector3i(maxi(block.get_slice(".", 0).to_int(), 0), maxi(block.get_slice(".", 1).to_int(), 0) if "." in block else 0,
		maxi(location.get_slice(":", 1).to_int(), 0) if ":" in location else 0)

#endregion


static func run_in_thread(work: Callable) -> void:
	await _end_task(_start_task(work))


# Every task goes through these two, because Godot freezes on quitting if several tasks
# were started and nobody waited for them.
static func _start_task(work: Callable) -> int:
	var root: Window = Engine.get_main_loop().root
	if not root.tree_exiting.is_connected(_quit):
		root.tree_exiting.connect(_quit)
	var task := WorkerThreadPool.add_task(work)
	_tasks.append(task)
	return task


static func _end_task(task: int) -> void:
	while not WorkerThreadPool.is_task_completed(task):
		await Engine.get_main_loop().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_tasks.erase(task)


static func _quit() -> void:
	_quitting = true
	for task in _tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	_tasks.clear()
