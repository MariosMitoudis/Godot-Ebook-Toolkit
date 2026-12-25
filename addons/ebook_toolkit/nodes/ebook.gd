@tool
@icon("../icons/book.svg")
class_name Ebook
extends Node
## An open book with pages. Draws nothing itself: put [method get_page_texture] on
## anything, in 2D or 3D, and connect whatever input you like to the methods.

## Emitted when a book is open and its pages are ready to use.
signal opened
## Emitted when a book could not be opened. [param error] is a
## [enum BookDocument.OpenError]; [method BookDocument.get_error_text] explains it.
signal open_failed(error: BookDocument.OpenError)
## Emitted while pages are being made, from 0.0 to 1.0, for a loading bar. This also
## happens after a change to [member layout].
signal loading(ratio: float)
## Emitted when [member current_page] changes.
signal page_changed(page: int)
## Emitted when a texture from [method get_page_texture] has been drawn.
signal page_ready(page: int, texture: Texture2D)
## Emitted when the pages were made again after a change to [member layout]. The place in
## the book is kept, but page numbers are new, and so are the textures: get them again.
signal layout_changed
signal closed

## The book: a res://, user:// or absolute path. Opens when the node is ready, or as soon
## as it is set after that.
@export_file("*.epub", "*.pdf") var file_path := "":
	set(value):
		file_path = value
		if is_node_ready() and not Engine.is_editor_hint() and not _setting_path:
			open()
## How pages look. Change it, or anything in it, at any time.
@export var layout: BookLayout:
	set(value):
		if layout:
			layout.changed.disconnect(_on_layout_edited)
		layout = value if value else BookLayout.new()
		layout.changed.connect(_on_layout_edited)
		_on_layout_edited()
## The page being read, from 0.
var current_page := 0:
	set(value):
		go_to_page(value)
	get:
		return _page
## Pixels for each unit of the layout's page size, unless [method get_page_texture] is
## told otherwise.
@export_range(0.1, 8.0, 0.1) var texture_scale := 1.0
## How many page textures to keep. Turning back to one of them is instant.
@export_range(1, 200) var cached_pages := 12

var page_count: int:
	get:
		return pages.page_count if pages else 0
## The content: metadata, table of contents, blocks, search. Null while no book is open.
var document: BookDocument
## The pages: points, rectangles and rendering. Null while no book is open.
var pages: BookPages

var _page := 0
var _place := "" # Where the reader went last. Changing the layout twice must not drift.
var _request := 0
var _building: BookPages
var _textures := {} # [page, scale] -> ImageTexture, oldest first
var _layout_pending := false
var _setting_path := false


func _init() -> void:
	layout = BookLayout.new()


func _ready() -> void:
	if file_path and _request == 0 and not Engine.is_editor_hint(): # Not if open() was called already.
		open()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _building:
		_building.cancel()


## Opens [param path], or [member file_path] if it is empty. Emits [signal opened] or
## [signal open_failed]. With await, returns the error, which is OK if it worked.
func open(path := "", password := "") -> BookDocument.OpenError:
	if path:
		_setting_path = true
		file_path = path
		_setting_path = false
	close()
	var request := _request
	return await _finish_opening(await BookDocument.open_async(file_path, password), request)


## Same as [method open], for a book that is already in memory.
## See [method BookDocument.open_buffer].
func open_buffer(bytes: PackedByteArray, password := "", path := "") -> BookDocument.OpenError:
	close()
	var request := _request
	var result: Array[BookDocument] = [null]
	await BookDocument.run_in_thread(func() -> void: result[0] = BookDocument.open_buffer(bytes, password, path))
	return await _finish_opening(result[0], request)


func close() -> void:
	_request += 1
	if _building:
		_building.cancel()
		_building = null
	var was_open := document != null
	document = null
	pages = null
	_textures.clear()
	_page = 0
	_place = ""
	if was_open:
		closed.emit()


func next_page() -> void:
	go_to_page(_page + 1)


func previous_page() -> void:
	go_to_page(_page - 1)


func go_to_page(page: int) -> void:
	if pages == null:
		return
	page = clampi(page, 0, maxi(page_count - 1, 0))
	if page != _page:
		_page = page
		_place = pages.page_to_location(page)
		page_changed.emit(page)


## The place in the book, as text you can save. See [BookDocument] about locations.
func get_location() -> String:
	return _place


func go_to_location(location: String) -> void:
	if pages:
		go_to_page(pages.location_to_page(location))
		_place = location


## The texture of a page, for a material, a TextureRect or anything else. It is empty at
## first and fills itself in when the page has been drawn; [signal page_ready] tells when.
## Asking again gives the same texture. [param scale] of 0 means [member texture_scale].
func get_page_texture(page: int, scale := 0.0) -> Texture2D:
	if pages == null or page < 0 or page >= page_count:
		return null
	var key := [page, scale if scale > 0.0 else texture_scale]
	var texture: ImageTexture = _textures.get(key)
	_textures.erase(key) # Back in at the end, as the newest.
	if texture == null:
		texture = ImageTexture.new()
		_render(page, key[1], texture, pages)
	_textures[key] = texture
	while _textures.size() > cached_pages:
		_textures.erase(_textures.keys()[0])
	return texture


func _render(page: int, scale: float, texture: ImageTexture, from: BookPages) -> void:
	var image := await from.render_image(page, scale)
	if image:
		texture.set_image(image)
		if from == pages:
			page_ready.emit(page, texture)


func _finish_opening(opening: BookDocument, request: int) -> BookDocument.OpenError:
	if request != _request:
		return opening.error # Another book was opened or this one closed meanwhile.
	if opening.error:
		push_warning("Can't open the book \"%s\". %s" % [file_path, opening.error_message])
		open_failed.emit(opening.error)
		return opening.error
	var made := await _build(opening, request)
	if made:
		document = opening
		pages = made
		_place = pages.page_to_location(0)
		opened.emit()
	return opening.error


func _build(from: BookDocument, request: int) -> BookPages:
	# Changes to the layout while the pages are being made start it over.
	while request == _request:
		_layout_pending = false
		var made := BookPages.new(from, layout)
		_building = made
		made.progress.connect(loading.emit)
		var done := await made.build()
		if request != _request:
			return null
		_building = null
		if done and not _layout_pending:
			return made
	return null


func _on_layout_edited() -> void:
	if _building:
		_layout_pending = true
		_building.cancel()
	elif document and not _layout_pending:
		_layout_pending = true
		_relayout.call_deferred() # Once, however many settings change together.


func _relayout() -> void:
	if document == null:
		return
	var request := _request
	var made := await _build(document, request)
	if made == null:
		return
	pages = made
	_textures.clear()
	var before := _page
	_page = pages.location_to_page(_place)
	layout_changed.emit()
	if request == _request and _page != before:
		page_changed.emit(_page)
