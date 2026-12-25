extends Control
## A sample reading app made of one Ebook and two BookViews. Open a file or drop one on the
## window. Drag over text to select it, and press Ctrl+C to copy.

## A book to open straight away.
@export_global_file("*.epub", "*.pdf") var file_path := ""

var _found: Array[Dictionary] = []
var _found_index := -1

@onready var book: Ebook = %Ebook
@onready var status: Label = %Status
@onready var contents: OptionButton = %Contents


func _ready() -> void:
	%Open.pressed.connect(%Dialog.popup_centered_ratio.bind(0.7))
	%Previous.pressed.connect(func() -> void: _turn(-1))
	%Next.pressed.connect(func() -> void: _turn(1))
	%Smaller.pressed.connect(func() -> void: book.layout.font_size -= 3)
	%Larger.pressed.connect(func() -> void: book.layout.font_size += 3)
	%TwoPages.toggled.connect(func(_on: bool) -> void: _show_spread())
	%Original.toggled.connect(func(on: bool) -> void: book.layout.reflow = not on)
	contents.item_selected.connect(func(i: int) -> void: book.go_to_location(book.document.get_toc()[i].location))
	%Search.text_submitted.connect(_search)
	%Search.text_changed.connect(func(_text: String) -> void: _found.clear())
	%Dialog.file_selected.connect(open_book)
	get_window().files_dropped.connect(func(files: PackedStringArray) -> void: open_book(files[0]))
	%Password.confirmed.connect(func() -> void: open_book(file_path, %PasswordText.text))
	%Password.register_text_enter(%PasswordText)
	for view: BookView in [%Left, %Right]:
		view.link_clicked.connect(_follow)
	book.opened.connect(_on_opened)
	book.open_failed.connect(_on_open_failed)
	book.page_changed.connect(func(_page: int) -> void: _show_spread())
	book.layout_changed.connect(_show_spread)
	book.loading.connect(func(ratio: float) -> void: status.text = "Loading… %d%%" % (ratio * 100.0))
	if file_path:
		open_book(file_path)


func open_book(path: String, password := "") -> void:
	file_path = path
	contents.clear()
	contents.disabled = true
	_found.clear()
	status.text = "Opening…"
	book.open(path, password)


func _on_opened() -> void:
	for entry in book.document.get_toc():
		contents.add_item("    ".repeat(entry.level) + entry.title)
	contents.disabled = contents.item_count == 0
	%Original.visible = book.document.is_fixed_layout
	_show_spread()


func _on_open_failed(error: BookDocument.OpenError) -> void:
	status.text = BookDocument.get_error_text(error)
	if error == BookDocument.OpenError.PASSWORD_NEEDED:
		%PasswordText.clear()
		%Password.popup_centered()
		%PasswordText.grab_focus()


# The first page stands alone, like a cover. After that pages go in pairs, starting with
# an odd one.
func _show_spread() -> void:
	if book.document == null:
		return
	var first := book.current_page
	var two: bool = %TwoPages.button_pressed and first > 0
	%Left.page_offset = -1 if two and first % 2 == 0 else 0
	%Left.page_alignment = 1.0 if two else 0.5
	%Right.page_offset = %Left.page_offset + 1
	%Right.visible = two
	%Smaller.disabled = book.document.is_fixed_layout and not book.layout.reflow
	%Larger.disabled = %Smaller.disabled
	status.text = "%d / %d   %s" % [%Left.get_page() + 1, book.page_count, book.document.title]
	var toc := book.document.get_toc()
	for i in toc.size():
		if BookDocument.compare_locations(toc[i].location, book.get_location()) <= 0:
			contents.select(i)


func _turn(direction: int) -> void:
	if %Right.visible:
		book.go_to_page(%Left.get_page() + (2 if direction > 0 else -1))
	else:
		book.go_to_page(book.current_page + direction)


func _follow(link: Dictionary) -> void:
	var location := book.document.resolve_link(link)
	if location:
		book.go_to_location(location)
	elif link.href.begins_with("https://") or link.href.begins_with("http://"):
		OS.shell_open(link.href)


# Enter again goes to the next result.
func _search(text: String) -> void:
	if book.document == null:
		return
	if _found.is_empty():
		_found_index = -1
		_found = await book.document.search(text)
		if _found.is_empty():
			status.text = "Not found"
			return
	_found_index = (_found_index + 1) % _found.size()
	var result := _found[_found_index]
	book.go_to_location(result.from)
	for view: BookView in [%Left, %Right]:
		view.select(result.from, result.to)
	status.text = "%d / %d found" % [_found_index + 1, _found.size()]


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_right", true) or event.is_action_pressed("ui_page_down", true):
		_turn(1)
	elif event.is_action_pressed("ui_left", true) or event.is_action_pressed("ui_page_up", true):
		_turn(-1)
	elif event.is_action_pressed("ui_home"):
		book.go_to_page(0)
	elif event.is_action_pressed("ui_end"):
		book.go_to_page(book.page_count - 1)
	elif event.is_action_pressed("ui_copy"):
		for view: BookView in [%Left, %Right]:
			if view.get_selected_text():
				DisplayServer.clipboard_set(view.get_selected_text())
				break
	else:
		return
	get_viewport().set_input_as_handled()
