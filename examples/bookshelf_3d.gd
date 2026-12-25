extends Node3D
## 3D books with real covers. Click one to read it in a small custom reader. The page on
## the wall comes from an Ebook node.

@onready var reader: Control = %TextReader


func _ready() -> void:
	var page: MeshInstance3D = $PageOnTheWall
	%Ebook.opened.connect(func() -> void: page.material_override.albedo_texture = %Ebook.get_page_texture(1))
	reader.hide()
	reader.closed.connect(reader.hide)
	for book: Book3D in %Books.get_children():
		book.clicked.connect(_on_book_clicked.bind(book))
		book.mouse_entered.connect(_lift.bind(book, 0.015))
		book.mouse_exited.connect(_lift.bind(book, 0.0))


func _on_book_clicked(book: Book3D) -> void:
	reader.show()
	reader.read(book.file_path)


func _lift(book: Book3D, by: float) -> void:
	create_tween().tween_property(book, "position:z", by, 0.12)
