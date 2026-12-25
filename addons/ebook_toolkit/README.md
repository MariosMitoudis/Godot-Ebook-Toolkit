# Ebook Toolkit

Reads EPUB and PDF files in Godot 4.5+ (tested in 4.8) and gives you the parts to build
your own reader, in 2D or 3D. It binds no keys, gestures or visual style.

**Install:** copy `addons/ebook_toolkit` into your project, restart the editor, and turn on
"Ebook Toolkit" in Project Settings > Plugins. That puts the EPUB and PDF files in your
project into your exported game. Without it they work in the editor but are missing from
the export.

EPUB works on every system Godot runs on. PDF works only on 64-bit Windows so far.

**Examples** are in the [project on GitHub](https://github.com/MariosMitoudis/Godot-Ebook-Toolkit),
in its `examples` folder: a reading app, 3D books and more. The addon doesn't need them.

## Quick start

Add an `Ebook` node, set **File Path**, add a `BookView` and point its **Book** to it. That
shows the book. Turn pages from your own buttons or keys:

```gdscript
func _unhandled_key_input(event):
    if event.is_action_pressed("ui_right"):
        $Ebook.next_page()
```

Or put a page on anything, such as a 3D model:

```gdscript
await $Ebook.open("user://books/story.epub")
$Page.material_override.albedo_texture = $Ebook.get_page_texture(0)
```

To find what was clicked on a 3D page, multiply the UV of the hit by the page size:

```gdscript
var point := uv * $Ebook.pages.get_page_size(0)
var link := $Ebook.pages.get_link_at(0, point)
```

## How it fits together

Three layers. Use only the ones you need.

### 1. Content: `BookDocument`

```gdscript
var document := await BookDocument.open_async("res://story.epub") # or open_buffer(bytes)
if document.error:
    print(document.error_message)
    return
print(document.title, document.metadata)
for block in document.get_chapter(0):
    print(block.id, block.type, block.text)
```

| Call | Gives |
| --- | --- |
| `open(path, password)`, `open_async`, `open_buffer(bytes, password)` | A document. Always check `error`. |
| `metadata`, `title`, `author`, `get_cover()` | About the book |
| `get_toc()` | Contents: `title`, `level`, `location` |
| `chapter_count`, `get_chapter(i)` | The blocks of a chapter. In a PDF each page is a chapter; see `continues` and `is_decoration` in `BookBlock`. |
| `get_image(name)` | The picture of an image block |
| `await search(text)` | Results with `from`, `to` and `excerpt` |
| `get_text(from, to)` | The text between two locations |
| `resolve_link(link)` | The location a link leads to |

A `BookBlock` is a `heading`, `paragraph`, `image`, `quote` or `list` item, with `text`,
`spans` (bold, italic and so on), `links` and an `id`. `get_bbcode()` is ready for a
RichTextLabel.

Errors are `NOT_FOUND`, `UNSUPPORTED`, `DAMAGED`, `PROTECTED` (DRM) and `PASSWORD_NEEDED`.

**Locations** are strings such as `"4.12:80"`: chapter 4, block 12, character 80. They
don't depend on the layout, so save them for bookmarks and the reading place.

### 2. Pages: `BookLayout` and `BookPages`

`BookLayout` is a resource with the page size, fonts, text size, spacing, margins and
colours. `BookPages` splits a document into pages with it. `Ebook` has one in `pages`.

| Call | Gives |
| --- | --- |
| `await render(page, scale)` | The page as a texture, at any resolution |
| `location_to_page(location)`, `page_to_location(page)` | One from the other |
| `point_to_location(page, point)` | The character at a point |
| `range_to_rects(page, from, to)` | The areas of a piece of text, for highlights |
| `get_link_at(page, point)` | The link at a point |

Points and rectangles are in the units of `page_size`.

**PDF files** are laid out like EPUBs, with your fonts, sizes, margins and colours. Page
numbers and running headers are left out, and a sentence that goes on over two pages is
joined. Turn `reflow` off in the layout for the pages exactly as in the file, which is
better for tables, forms and drawings. The reading place stays the same when you switch,
and everything in the table works both ways.

Laying out a PDF anew means reading all of it first: a few seconds for a book of several
hundred pages. With `reflow` off it opens at once.

### 3. Nodes: `Ebook` and `BookView`

`Ebook` draws nothing.

- Properties: `file_path`, `layout`, `current_page`, `page_count`, and `document` and
  `pages` for the layers above
- Methods: `open()`, `close()`, `next_page()`, `previous_page()`, `go_to_page()`,
  `get_location()`, `go_to_location()`, `get_page_texture(page)`
- Signals: `opened`, `open_failed(error)`, `loading(ratio)`, `page_changed(page)`,
  `page_ready(page, texture)`, `layout_changed`, `closed`

Pages count from 0. `get_page_texture` returns at once with a texture that is empty until
the page has been drawn, usually within a few frames. `page_ready` says when.

Change anything in `layout` while reading, and the book keeps its place. After
`layout_changed`, get your textures again.

`BookView` is a basic 2D reader with text selection. `selection_changed` and `link_clicked`
tell you what people do. Two of them, with `page_offset` 0 and 1, make an open book.

## Customise

**How a block looks.** Extend `BookBlockRenderer`, and add it to the layout's `renderers`
under the block type. `_measure` sets the size and `_draw` draws it with any CanvasItem
method. See `examples/quote_renderer.gd`. In a PDF this needs `reflow`.

**File formats.** Extend `BookFormat`, then call `BookDocument.add_format(your_script)`
once. See `examples/txt_format.gd`.

## Limits

- Books with copy protection (DRM) can't be opened.
- PDFs store loose lines of text, so paragraphs, headings, lists and reading order are
  worked out and can be wrong. With `reflow`, tables become loose lines, formulas can break,
  and charts drawn as lines and shapes are left out unless they have a page to themselves.
  Quotes come out as paragraphs. With `reflow` off, pages are exact.
- Scanned PDFs are pictures without text, so there is nothing to select or search.
- EPUB uses a small part of CSS. Tables are simple rows, fonts inside the book are
  not used, and MathML formulas are left out.
- The PDF part is only built for 64-bit Windows so far. On other systems, opening a PDF
  fails with `UNSUPPORTED`.

## Checking your changes

    godot --headless --script res://tests/check.gd

## Building the PDF part

Needs CMake, Ninja, Python and a C++ compiler, plus
[godot-cpp](https://github.com/godotengine/godot-cpp) (tag `godot-4.5-stable`) and a
[pdfium-binaries](https://github.com/bblanchon/pdfium-binaries) release (built with
`chromium/8230`) for the target system:

    cmake -G Ninja -S native -B build -DCMAKE_BUILD_TYPE=Release -DGODOT_CPP_DIR=... -DPDFium_DIR=...
    cmake --build build

Copy the result and the PDFium library into `bin/<system>/`, then add both to
`ebook_pdf.gdextension`.

## Licences

Ebook Toolkit is under the [MIT licence](LICENSE). `bin/licenses` holds the licences of
PDFium, the libraries inside it, and godot-cpp. Include all of them with any app you
release.
