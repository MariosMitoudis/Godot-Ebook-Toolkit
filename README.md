# Ebook Toolkit

A Godot 4.5+ addon that opens EPUB and PDF files and gives you the parts to build your own
reader, in 2D or 3D.

![The example reading app showing two pages of a book](media/reader.png)

- Read a book's text, pictures, contents and details, and search it.
- Turn any page into a texture for a `Control`, a `Sprite2D` or a 3D model.
- Lay out EPUBs and PDFs with your own fonts, sizes, margins and colours, or show PDF pages
  exactly as they are.
- Draw any kind of block your own way, and add your own file formats.
- No fixed keys, gestures or visual style.

EPUB works on every system Godot runs on. PDF works only on 64-bit Windows so far.

## Use it in your project

1. Copy `addons/ebook_toolkit` into your project and restart the editor.
2. Turn on "Ebook Toolkit" in Project Settings > Plugins.
3. Add an `Ebook` node and set its **File Path**.
4. Add a `BookView` and point its **Book** to the `Ebook` node.

The [addon's guide](addons/ebook_toolkit/README.md) covers the rest, including its limits.

## Try the examples

Open this repository as a Godot project and press F5 for the reading app. The other scenes
are listed in [examples/README.md](examples/README.md).

## Licence

Ebook Toolkit is under the [MIT licence](LICENSE).

The PDF part uses [PDFium](https://pdfium.googlesource.com/pdfium/) and
[godot-cpp](https://github.com/godotengine/godot-cpp), which have their own licences in
[addons/ebook_toolkit/bin/licenses](addons/ebook_toolkit/bin/licenses). The Edgar Allan Poe
book is covered in [examples/README.md](examples/README.md).
