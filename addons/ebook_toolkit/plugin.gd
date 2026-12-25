@tool
extends EditorPlugin
## Puts the project's EPUB and PDF files into exported apps. Godot leaves out files it
## doesn't know. Everything else in the addon works without turning this on.

var _exporter := Exporter.new()


func _enter_tree() -> void:
	add_export_plugin(_exporter)


func _exit_tree() -> void:
	remove_export_plugin(_exporter)


class Exporter extends EditorExportPlugin:
	func _get_name() -> String:
		return "Ebook Toolkit"

	func _export_begin(_features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
		_add_books("res://")

	func _add_books(dir: String) -> void:
		if FileAccess.file_exists(dir.path_join(".gdignore")):
			return
		for file in DirAccess.get_files_at(dir):
			if file.get_extension().to_lower() in ["epub", "pdf"]:
				add_file(dir.path_join(file), FileAccess.get_file_as_bytes(dir.path_join(file)), false)
		for sub in DirAccess.get_directories_at(dir):
			if not sub.begins_with("."):
				_add_books(dir.path_join(sub))
