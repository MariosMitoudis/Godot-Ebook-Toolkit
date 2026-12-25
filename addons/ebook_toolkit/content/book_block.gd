@tool
class_name BookBlock
extends RefCounted
## One piece of a book, in reading order: a heading, paragraph, image, quote or list item.

const HEADING := &"heading"
const PARAGRAPH := &"paragraph"
const IMAGE := &"image"
const QUOTE := &"quote"
const LIST := &"list"

## Stands in [member text] for a small picture in the middle of a sentence.
const PICTURE := "\ufffc"

const _TAGS := {"bold": "b", "italic": "i", "underline": "u", "strike": "s", "code": "code"}

## Stays the same every time the same file is opened. Part of every location.
var id := ""
## One of the constants above, or your own name in a custom format.
var type := PARAGRAPH
## The text without styling. For an image, its description.
var text := ""
## Heading 1 to 6, or how deep a list item or quote is nested, from 1.
var level := 0
## What stands in front of a list item, such as "•" or "3.". Empty when the item goes on.
var marker := ""
## Styled parts of [member text]: dictionaries with "start", "end" and any of "bold",
## "italic", "underline", "strike", "code" (true), "size" (1.0 is normal), "script"
## (1 raised, -1 lowered) and "image" (for [method BookDocument.get_image]).
var spans: Array[Dictionary] = []
## Links: dictionaries with "start", "end" and "href". See [method BookDocument.resolve_link].
var links: Array[Dictionary] = []
## Which picture this is, for blocks of type [constant IMAGE].
var image := ""
## How the book wants it aligned (a [enum HorizontalAlignment]), or -1 for no preference.
var alignment := -1
## True if the book indents the first line.
var first_line_indent := false
## Empty space the book wants above and below, compared to the text size.
var space_before := 0.5
var space_after := 0.5
## True if the book wants this at the top of a page.
var starts_page := false
## True if this goes on in the middle of the last paragraph of the chapter before, as
## happens at the end of a PDF page.
var continues := false
## True for running headers, page numbers and backgrounds in a PDF: part of the page, but
## not of the text. Left out when pages are laid out anew.
var is_decoration := false


## The text with BBCode for a RichTextLabel.
func get_bbcode() -> String:
	var out := ""
	var at := 0
	for span in spans:
		out += _escape(text.substr(at, span.start - at))
		var part := _escape(text.substr(span.start, span.end - span.start))
		for style in _TAGS:
			if span.get(style, false):
				part = "[%s]%s[/%s]" % [_TAGS[style], part, _TAGS[style]]
		out += part
		at = span.end
	return out + _escape(text.substr(at))


static func _escape(part: String) -> String:
	return part.replace("[", "[lb]").replace(PICTURE, "")
