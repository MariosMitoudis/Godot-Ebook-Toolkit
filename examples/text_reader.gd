extends PanelContainer
## A small custom reader made of ordinary controls, one section at a time. Copy it and
## make it your own: everything on screen comes from BookDocument.get_chapter().

signal closed

var _section := 0
var _sections: Array[int] = [] # The chapter each section starts with.

@onready var _book: Ebook = %Ebook
@onready var _content: VBoxContainer = %Content
@onready var _number: Label = %Number


func _ready() -> void:
	%Previous.pressed.connect(func() -> void: _show_section(_section - 1))
	%Next.pressed.connect(func() -> void: _show_section(_section + 1))
	%Close.pressed.connect(closed.emit)
	%Contents.item_selected.connect(func(i: int) -> void: _go_to(_book.document.get_toc()[i].location))
	_book.layout.reflow = false # This reader makes its own layout, so open PDFs the fast way.
	_book.opened.connect(_on_opened)
	_book.open_failed.connect(func(error: BookDocument.OpenError) -> void:
		_number.text = BookDocument.get_error_text(error))


func read(path: String) -> void:
	_clear()
	%Contents.clear()
	_number.text = "Opening…"
	_book.open(path)


func _on_opened() -> void:
	for entry in _book.document.get_toc():
		%Contents.add_item("    ".repeat(entry.level) + entry.title)
	# In a PDF every page is a chapter, so put those between two entries of the contents together.
	_sections = [0]
	if _book.document.is_fixed_layout:
		for entry in _book.document.get_toc():
			if entry.location.to_int() > _sections[-1]: # The chapter comes first in a location.
				_sections.append(entry.location.to_int())
	else:
		_sections.assign(range(_book.document.chapter_count))
	_show_section(0)


func _show_section(index: int) -> void:
	if _book.document == null or index < 0 or index >= _sections.size():
		return
	_section = index
	_clear()
	var end := _sections[index + 1] if index + 1 < _sections.size() else _book.document.chapter_count
	for chapter in range(_sections[index], end):
		for block in _book.document.get_chapter(chapter):
			_add_block(block)
	_number.text = "%d / %d" % [index + 1, _sections.size()]
	%Scroll.scroll_vertical = 0
	var toc := _book.document.get_toc()
	for i in toc.size():
		if toc[i].location.to_int() < end:
			%Contents.select(i)


func _add_block(block: BookBlock) -> void:
	if block.is_decoration:
		return
	var last: Node = _content.get_child(-1) if _content.get_child_count() > 0 else null
	if block.continues and last is RichTextLabel:
		last.append_text(block.get_bbcode())
		return
	var image := _book.document.get_image(block.image) # Null for text.
	var control := _make_picture(ImageTexture.create_from_image(image), 260) if image else _make_text(block)
	control.name = block.id.replace(".", "_")
	_content.add_child(control)


func _go_to(location: String) -> void:
	_show_section(_sections.bsearch(location.to_int(), false) - 1)
	var target := _content.get_node_or_null(location.get_slice(":", 0).replace(".", "_"))
	if target:
		await get_tree().process_frame # The controls need a moment to get their places.
		await get_tree().process_frame
		if is_instance_valid(target):
			%Scroll.scroll_vertical = target.position.y


func _make_text(block: BookBlock) -> Control:
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.mouse_filter = MOUSE_FILTER_PASS
	var font_size := 20
	var text := block.get_bbcode()
	match block.type:
		BookBlock.HEADING:
			font_size = [34, 28, 24, 22, 20, 20][clampi(block.level, 1, 6) - 1]
		BookBlock.QUOTE:
			text = "[indent][i]%s[/i][/indent]" % text
		BookBlock.LIST:
			text = "[indent]%s %s[/indent]" % [block.marker, text]
	for style in ["normal", "bold", "italics", "bold_italics", "mono"]:
		label.add_theme_font_size_override(style + "_font_size", font_size)
	label.add_theme_color_override("default_color", Color("2b2420"))
	label.text = text
	return label


func _make_picture(texture: Texture2D, height: int) -> Control:
	var picture := TextureRect.new()
	picture.texture = texture
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.custom_minimum_size.y = height
	picture.mouse_filter = MOUSE_FILTER_PASS
	return picture


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event.is_action_pressed("ui_right", true):
		_show_section(_section + 1)
	elif event.is_action_pressed("ui_left", true):
		_show_section(_section - 1)
	elif event.is_action_pressed("ui_cancel"):
		closed.emit()
	else:
		return
	get_viewport().set_input_as_handled()


func _clear() -> void:
	for child in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
