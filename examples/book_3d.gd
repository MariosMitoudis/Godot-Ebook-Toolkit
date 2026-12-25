@tool
@icon("book_3d.svg")
class_name Book3D
extends Area3D
## A closed 3D book with the cover of a book file, that can be clicked. An example of
## using [BookDocument] and [BookPages] in 3D.
##
## It makes a simple book by itself. To use your own model, set [member model] and
## [member model_surface]: the cover goes on that surface instead. Connect
## [signal clicked] to whatever should happen, such as opening your own reader.

## Emitted when the book is clicked or tapped.
signal clicked
## Emitted when the cover is on the book.
signal cover_ready
## Emitted when the book could not be opened.
signal failed(error: BookDocument.OpenError)

## The book: a res://, user:// or absolute path.
@export_file("*.epub", "*.pdf") var file_path := "":
	set(value):
		file_path = value
		_update_cover()

@export_group("Cover")
## Page to use as the cover. 0 is the first page, or the cover picture of an EPUB.
@export var cover_page := 0:
	set(value):
		cover_page = maxi(value, 0)
		_update_cover()
## Picture to use as the cover instead of a page.
@export var cover_image: Texture2D:
	set(value):
		cover_image = value
		_update_cover()

@export_group("Built-in book")
## Height in meters. The width follows the shape of the cover.
@export_range(0.01, 10.0, 0.001, "or_greater") var height := 0.24:
	set(value):
		height = value
		_rebuild()
@export_range(0.001, 1.0, 0.001, "or_greater") var thickness := 0.03:
	set(value):
		thickness = value
		_rebuild()
## Colour of the spine and back.
@export var binding_color := Color("5a3527"):
	set(value):
		binding_color = value
		_rebuild()

@export_group("Your own model")
## Mesh to put the cover on, instead of the built-in book.
@export var model: MeshInstance3D:
	set(value):
		if is_instance_valid(model):
			model.set_surface_override_material(model_surface, null)
		model = value
		_rebuild()
## Which of the model's surfaces (materials) is the front cover.
@export_range(0, 31) var model_surface := 0:
	set(value):
		if is_instance_valid(model) and model_surface < model.get_surface_override_material_count():
			model.set_surface_override_material(model_surface, null)
		model_surface = value
		_rebuild()

## The cover, in case you want it somewhere else too.
var cover_texture: Texture2D:
	get:
		return cover_image if cover_image else _cover

var _cover: Texture2D = ImageTexture.new() # Empty until the file has been read.
var _request := 0
var _parts: Node3D # The built-in book.
var _shape := CollisionShape3D.new()


func _init() -> void:
	monitoring = false
	monitorable = false
	_shape.shape = BoxShape3D.new()
	add_child(_shape, false, INTERNAL_MODE_BACK)


func _ready() -> void:
	_update_cover()


func _input_event(_camera: Camera3D, event: InputEvent, _at: Vector3, _normal: Vector3, _index: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		clicked.emit()


func _update_cover() -> void:
	if not is_node_ready():
		return
	_request += 1
	var request := _request
	_rebuild()
	if cover_image or file_path.is_empty():
		return # Don't read a file for nothing.
	var document := await BookDocument.open_async(file_path)
	if request != _request:
		return # Something was changed in the meantime.
	if document.error:
		failed.emit(document.error)
		return
	var result: Array[Image] = [null]
	if cover_page == 0:
		await BookDocument.run_in_thread(func() -> void:
			result[0] = document.get_cover()
			if result[0]:
				result[0].generate_mipmaps())
	if result[0] == null:
		var layout := BookLayout.new()
		layout.reflow = false # A cover should look as it is in the file.
		var pages := BookPages.new(document, layout)
		await pages.build()
		result[0] = await pages.render_image(cover_page)
	if request != _request or result[0] == null:
		return
	_cover = ImageTexture.create_from_image(result[0])
	_rebuild()
	cover_ready.emit()


func _rebuild() -> void:
	if not is_node_ready():
		return
	if _parts:
		_parts.free()
		_parts = null
	var box: AABB
	if model:
		if model.mesh == null or model_surface >= model.get_surface_override_material_count():
			return
		# Keep the model's own roughness and so on; only the picture changes.
		model.set_surface_override_material(model_surface, null)
		var current := model.get_active_material(model_surface)
		var material: BaseMaterial3D = current.duplicate() if current is BaseMaterial3D else StandardMaterial3D.new()
		material.albedo_texture = cover_texture
		material.albedo_color = Color.WHITE
		model.set_surface_override_material(model_surface, material)
		box = (global_transform.affine_inverse() * model.global_transform) * model.get_aabb()
	else:
		box = _build_book()
	(_shape.shape as BoxShape3D).size = box.size.max(Vector3.ONE * 0.001)
	_shape.position = box.get_center()


# Stands upright around the node's origin, with the front cover facing +Z.
func _build_book() -> AABB:
	var aspect := 0.7
	var picture := cover_texture
	if picture.get_width() > 1:
		aspect = clampf(float(picture.get_width()) / picture.get_height(), 0.3, 2.0)
	var size := Vector3(height * aspect, height, thickness)
	var board := thickness * 0.1
	var inset := height * 0.015
	_parts = Node3D.new()
	var binding := StandardMaterial3D.new()
	binding.albedo_color = binding_color
	var paper := StandardMaterial3D.new()
	paper.albedo_color = Color("efe6d0")
	_add_box(Vector3(size.x, size.y, board), Vector3(0, 0, (size.z - board) / 2.0), binding)
	_add_box(Vector3(size.x, size.y, board), Vector3(0, 0, (board - size.z) / 2.0), binding)
	_add_box(Vector3(board, size.y, size.z), Vector3((board - size.x) / 2.0, 0, 0), binding)
	_add_box(Vector3(size.x - inset, size.y - inset * 2.0, size.z - board * 2.0), Vector3(-inset / 2.0, 0, 0), paper)
	if picture.get_width() > 1:
		var front := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(size.x, size.y)
		quad.material = StandardMaterial3D.new()
		quad.material.albedo_texture = picture
		quad.material.roughness = 0.6
		quad.material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		front.mesh = quad
		front.position.z = size.z / 2.0 + height * 0.002
		_parts.add_child(front)
	add_child(_parts, false, INTERNAL_MODE_BACK)
	return AABB(-size / 2.0, size)


func _add_box(size: Vector3, at: Vector3, material: Material) -> void:
	var part := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = material
	part.mesh = mesh
	part.position = at
	_parts.add_child(part)
