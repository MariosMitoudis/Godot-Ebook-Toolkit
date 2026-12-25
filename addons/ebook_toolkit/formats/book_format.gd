@tool
class_name BookFormat
extends RefCounted
## Base class for a file format. Extend it to teach the addon a new one, then call
## [method BookDocument.add_format] once with your script.
##
## Methods run on other threads, so don't touch nodes in them.

## Title, author and so on. Use the keys "title", "author", "language", "publisher",
## "description", "date" and "identifier" where they fit.
var metadata := {}
## Table of contents: dictionaries with "title", "level" (from 0) and "href".
var contents: Array[Dictionary] = []


## Whether this format can read the file. [param start] is its first 1024 bytes.
func _recognize(_start: PackedByteArray, _path: String) -> bool:
	return false


## Reads the file and fills [member metadata] and [member contents].
func _open(_bytes: PackedByteArray, _password: String) -> BookDocument.OpenError:
	return BookDocument.OpenError.UNSUPPORTED


func _get_chapter_count() -> int:
	return 0


## The blocks of a chapter. Their ids are filled in afterwards.
func _load_chapter(_index: int) -> Array[BookBlock]:
	return []


## The picture that a block or span calls [param name].
func _load_image(_name: String) -> Image:
	return null


## How large the picture is meant to be next to 16 pixel text.
func _get_image_size(name: String) -> Vector2:
	var image := _load_image(name)
	return Vector2(image.get_size()) if image else Vector2.ZERO


func _get_cover() -> Image:
	return null


## Where a link inside the book leads: Vector2i(chapter, block), or (-1, -1) if it
## leaves the book. Loading other chapters goes through [param document].
func _find_link(_href: String, _document: BookDocument) -> Vector2i:
	return Vector2i(-1, -1)


#region Only for formats whose pages have a fixed look, such as PDF

## Return true if every chapter is one page of the file, with a look of its own.
func _is_fixed_layout() -> bool:
	return false


## Width and height of a page, in any unit.
func _get_page_size(_page: int) -> Vector2:
	return Vector2.ONE


func _render_page(_page: int, _size: Vector2i) -> Image:
	return null


## Where each character of a block is: one (x, y, width, height) each, from 0.0 to 1.0.
func _get_character_rects(_page: int, _block: int) -> PackedVector4Array:
	return PackedVector4Array()

#endregion
