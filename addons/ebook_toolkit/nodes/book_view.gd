@tool
@icon("../icons/book_view.svg")
class_name BookView
extends Control
## A basic 2D reader: shows the current page of an [Ebook], as large as fits, and lets
## people select text with the pointer. It binds no keys or gestures and has no buttons,
## so connect your own to the [Ebook]. Also an example to copy for your own reader.

## Emitted when the selection changes. [param text] is empty when nothing is selected.
signal selection_changed(text: String)
## Emitted when a link is clicked. Follow it with [method BookDocument.resolve_link] and
## [method Ebook.go_to_location]; if that is empty, "href" is a web address.
signal link_clicked(link: Dictionary)

## The book to show.
@export var book: Ebook:
	set(value):
		if is_instance_valid(book):
			book.opened.disconnect(_on_book_changed)
			book.closed.disconnect(_on_book_changed)
			book.layout_changed.disconnect(_refresh)
			book.page_changed.disconnect(_on_page_changed)
			book.page_ready.disconnect(_on_page_ready)
		book = value
		if book:
			book.opened.connect(_on_book_changed)
			book.closed.connect(_on_book_changed)
			book.layout_changed.connect(_refresh)
			book.page_changed.connect(_on_page_changed)
			book.page_ready.connect(_on_page_ready)
		_on_book_changed()
## Which page to show, counted from the book's current page. Two views with 0 and 1 make
## an open book.
@export var page_offset := 0:
	set(value):
		page_offset = value
		_refresh()
## Where the page goes when there is room to spare: 0 left, 0.5 middle, 1 right.
@export_range(0.0, 1.0) var page_alignment := 0.5:
	set(value):
		page_alignment = value
		queue_redraw()
@export var selectable := true
@export var selection_color := Color(0.35, 0.55, 0.9, 0.35):
	set(value):
		selection_color = value
		queue_redraw()

## The selected text, as locations. Both are empty when nothing is selected.
var selection_from := ""
var selection_to := ""

var _texture: Texture2D
var _shown: Texture2D # Stays until the next page is ready, so turning doesn't flicker.
var _pressed := ""
var _scale := 1.0


func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	resized.connect(_refresh)


## The page this shows.
func get_page() -> int:
	return book.current_page + page_offset if book else 0


## Where the page is inside this control.
func get_page_rect() -> Rect2:
	if book == null or book.pages == null or get_page() >= book.page_count:
		return Rect2()
	var page_size := book.pages.get_page_size(get_page())
	var fitted := page_size * minf(size.x / page_size.x, size.y / page_size.y)
	return Rect2((size - fitted) * Vector2(page_alignment, 0.5), fitted)


## Turns a point in this control into one on the page, for the methods of [BookPages].
func to_page(point: Vector2) -> Vector2:
	var area := get_page_rect()
	return (point - area.position) * book.pages.get_page_size(get_page()) / area.size if area.has_area() else Vector2.ZERO


func select(from: String, to: String) -> void:
	var turned := BookDocument.compare_locations(from, to) > 0
	selection_from = to if turned else from
	selection_to = from if turned else to
	if selection_from == selection_to:
		selection_from = ""
		selection_to = ""
	queue_redraw()
	selection_changed.emit(get_selected_text())


func clear_selection() -> void:
	if selection_from:
		select("", "")


func get_selected_text() -> String:
	return book.document.get_text(selection_from, selection_to) if selection_from and book and book.document else ""


func _on_book_changed() -> void:
	_shown = null
	clear_selection()
	_refresh()


func _on_page_changed(_page: int) -> void:
	_refresh()


func _on_page_ready(_page: int, texture: Texture2D) -> void:
	if texture == _texture:
		_shown = texture
		queue_redraw()
		_preload_neighbours()


func _refresh() -> void:
	_texture = null
	var area := get_page_rect()
	if area.has_area():
		# As sharp as the screen can show, in steps so that resizing doesn't redraw all the time.
		var scale_needed := area.size.x / book.pages.get_page_size(get_page()).x * _get_screen_scale()
		_scale = clampf(ceilf(scale_needed * 4.0) / 4.0, 0.25, 4.0)
		_texture = book.get_page_texture(get_page(), _scale)
		if _texture.get_width() > 0:
			_shown = _texture # Was still in memory.
			_preload_neighbours()
	else:
		_shown = null
	queue_redraw()


# So that turning the page is instant.
func _preload_neighbours() -> void:
	book.get_page_texture(get_page() + 1, _scale)
	book.get_page_texture(get_page() - 1, _scale)


func _get_screen_scale() -> float:
	return get_viewport().get_screen_transform().get_scale().x * get_global_transform_with_canvas().get_scale().x if is_inside_tree() else 1.0


func _draw() -> void:
	var area := get_page_rect()
	if _shown == null or not area.has_area():
		return
	draw_texture_rect(_shown, area, false)
	if selection_from and _shown == _texture:
		var zoom := area.size / book.pages.get_page_size(get_page())
		for rect in book.pages.range_to_rects(get_page(), selection_from, selection_to):
			draw_rect(Rect2(area.position + rect.position * zoom, rect.size * zoom), selection_color)


func _gui_input(event: InputEvent) -> void:
	if not get_page_rect().has_area() or not event is InputEventMouse:
		return
	var point := to_page(event.position)
	if event is InputEventMouseMotion:
		if _pressed and selectable:
			select(_pressed, book.pages.point_to_location(get_page(), point))
		mouse_default_cursor_shape = CURSOR_ARROW
		if book.pages.get_link_at(get_page(), point):
			mouse_default_cursor_shape = CURSOR_POINTING_HAND
		elif selectable and book.pages.point_to_location(get_page(), point, true):
			mouse_default_cursor_shape = CURSOR_IBEAM
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			clear_selection()
			_pressed = book.pages.point_to_location(get_page(), point)
		else:
			_pressed = ""
			var link := book.pages.get_link_at(get_page(), point)
			if link and selection_from.is_empty():
				link_clicked.emit(link)
