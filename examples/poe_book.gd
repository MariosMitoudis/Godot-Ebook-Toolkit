extends Node3D
## Click the book on the table: it comes to you and opens in a reader. Close the reader
## (or press Escape) and it goes back.

@onready var book: Book3D = %Book
@onready var reader: Control = %TextReader
@onready var hint: Label = %Hint
@onready var _on_table := book.transform

var _reading := false


func _ready() -> void:
	book.clicked.connect(_pick_up)
	reader.closed.connect(_put_down)


func _process(_delta: float) -> void:
	# Candlelight.
	%Light.light_energy = 0.9 + 0.08 * sin(Time.get_ticks_msec() * 0.007) * sin(Time.get_ticks_msec() * 0.0031)


func _pick_up() -> void:
	if _reading:
		return
	_reading = true
	hint.hide()
	# In front of the camera, facing it.
	var held: Transform3D = %Camera.global_transform.translated_local(Vector3(0, 0, -0.42))
	await _move_book(held)
	reader.modulate.a = 0.0
	reader.show()
	reader.read(book.file_path)
	create_tween().tween_property(reader, "modulate:a", 1.0, 0.25)


func _put_down() -> void:
	var fade := create_tween()
	fade.tween_property(reader, "modulate:a", 0.0, 0.2)
	await fade.finished
	reader.hide()
	await _move_book(_on_table)
	hint.show()
	_reading = false


func _move_book(to: Transform3D) -> void:
	var move := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	move.tween_property(book, "transform", to, 0.7)
	await move.finished
