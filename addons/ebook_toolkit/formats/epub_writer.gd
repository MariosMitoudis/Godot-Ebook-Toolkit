@tool
extends RefCounted
## Turns the markup of an EPUB chapter into blocks.

const Markup := preload("markup.gd")
const Css := preload("css.gd")

const _HEADINGS := {"h1": 1.7, "h2": 1.45, "h3": 1.25, "h4": 1.1, "h5": 1.0, "h6": 1.0}
const _BLOCKS := ["p", "div", "section", "article", "body", "blockquote", "ul", "ol", "li", "dl",
	"dt", "dd", "pre", "table", "tr", "figure", "figcaption", "header", "footer", "aside", "main",
	"nav", "center", "address", "hr", "h1", "h2", "h3", "h4", "h5", "h6"]
const _SKIP := ["head", "script", "style", "title", "audio", "video", "object", "iframe", "math", "rp", "rt"]
const _FLAGS := ["bold", "italic", "underline", "strike", "code"]

static var space_re := RegEx.create_from_string("[ \\t\\r\\n\\f]+")

var css: Css
var file := ""
var blocks: Array[BookBlock] = []
var anchors := {}
var waiting_anchors: PackedStringArray = []

var _runs := [] # [text, style, image path] for the block being collected
var _gap := 0.0
var _marker := ""
var _starts_page := false


func walk(node: Dictionary, inherited: Dictionary) -> void:
	var tag: String = node.name
	if tag in _SKIP or node.attrs.has("hidden"):
		return
	var rules := css.style_for(node)
	if rules.get("display", "") == "none":
		return
	var style := inherited.duplicate()
	var is_block: bool = tag in _BLOCKS or rules.get("display", "") == "block"
	if is_block:
		flush()
	for key in ["id", "name"]:
		if node.attrs.has(key):
			waiting_anchors.append(node.attrs[key])

	var space := 0.0
	match tag:
		"b", "strong", "th", "dt":
			style.bold = true
		"i", "em", "cite", "var", "dfn":
			style.italic = true
		"u", "ins":
			style.underline = true
		"s", "del", "strike":
			style.strike = true
		"code", "kbd", "samp", "tt":
			style.code = true
		"sup":
			style.script = 1
		"sub":
			style.script = -1
		"small":
			style.size *= 0.85
		"center":
			style.align = HORIZONTAL_ALIGNMENT_CENTER
		"a":
			if node.attrs.has("href"):
				style.href = full_href(file.get_base_dir(), file, node.attrs.href)
		"blockquote", "dd":
			style.quote += 1
			space = 0.5
		"ul", "ol":
			style.list += 1
			space = 0.3
		"p", "figure", "table", "dl":
			space = 0.5
		"pre":
			style.pre = true
			style.code = true
			style.size *= 0.85
			space = 0.5
	if _HEADINGS.has(tag):
		style.bold = true
		style.heading = tag.right(1).to_int()
		style.size = _HEADINGS[tag]
		style.base = style.size
		space = 1.0
	_apply(style, rules, inherited.size)
	if is_block:
		style.base = style.size
		# Books that indent the first line don't put space between paragraphs.
		if tag == "p" and (style.first_line or _is_zero_margin(rules)):
			space = 0.0
		_gap = maxf(_gap, space)
		if "always" in [rules.get("page-break-before", ""), rules.get("break-before", "")] or rules.get("break-before", "") == "page":
			_starts_page = true

	match tag:
		"br":
			_runs.append(["\n", style, ""])
		"hr":
			_gap = 0.8
			style.align = HORIZONTAL_ALIGNMENT_CENTER
			style.first_line = false
			_runs.append(["* * *", style, ""])
		"img", "image":
			var href: String = node.attrs.get("src", node.attrs.get("href", ""))
			if href:
				_runs.append([node.attrs.get("alt", ""), style, resolve(file.get_base_dir(), href)])
		"svg":
			for child in Markup.find_all(node, "image"):
				walk(child, style)
		_:
			var number: int = str(node.attrs.get("start", "1")).to_int()
			for child in node.children:
				if child is String:
					_runs.append([child, style, ""])
					continue
				if child.name == "li":
					flush()
					_marker = "%d." % number if tag == "ol" else "•"
					number += 1
				walk(child, style)
				if child.name in ["td", "th"]:
					_runs.append(["\u2003", style, ""])
	if is_block:
		flush()
		_gap = maxf(_gap, 0.5 if _HEADINGS.has(tag) else space)
		if "always" in [rules.get("page-break-after", ""), rules.get("break-after", "")] or rules.get("break-after", "") == "page":
			_starts_page = true


func _apply(style: Dictionary, rules: Dictionary, parent_size: float) -> void:
	if rules.has("font-weight"):
		style.bold = rules["font-weight"] in ["bold", "bolder", "600", "700", "800", "900"]
	if rules.has("font-style"):
		style.italic = rules["font-style"] in ["italic", "oblique"]
	if rules.has("text-align"):
		style.align = {"center": HORIZONTAL_ALIGNMENT_CENTER, "right": HORIZONTAL_ALIGNMENT_RIGHT,
			"end": HORIZONTAL_ALIGNMENT_RIGHT, "justify": HORIZONTAL_ALIGNMENT_FILL,
			"left": HORIZONTAL_ALIGNMENT_LEFT}.get(rules["text-align"], -1)
	if rules.has("text-indent"):
		style.first_line = rules["text-indent"].to_float() > 0.0
	if rules.has("text-decoration"):
		style.underline = "underline" in rules["text-decoration"]
		style.strike = "line-through" in rules["text-decoration"]
	if rules.has("vertical-align"):
		style.script = {"super": 1, "sub": -1}.get(rules["vertical-align"], 0)
	if rules.has("font-size"):
		style.size = clampf(_size_of(rules["font-size"], parent_size), 0.6, 2.5)


static func _size_of(value: String, parent: float) -> float:
	var number := value.trim_suffix("em").to_float() # Godot takes the "e" for an exponent.
	if number > 0.0:
		if value.ends_with("rem"):
			return number
		if value.ends_with("em"):
			return number * parent
		if value.ends_with("%"):
			return number / 100.0 * parent
		if value.ends_with("px"):
			return number / 16.0
		if value.ends_with("pt"):
			return number / 12.0
	return {"xx-small": 0.6, "x-small": 0.75, "small": 0.89, "medium": 1.0, "large": 1.2,
		"x-large": 1.5, "xx-large": 2.0, "smaller": parent * 0.83, "larger": parent * 1.2}.get(value, parent)


static func _is_zero_margin(rules: Dictionary) -> bool:
	var parts: PackedStringArray = str(rules.get("margin", "")).split(" ", false)
	var top: String = rules.get("margin-top", parts[0] if parts else "1em")
	var bottom: String = rules.get("margin-bottom", (parts[2] if parts.size() > 2 else parts[0]) if parts else "1em")
	return top.to_float() == 0.0 and bottom.to_float() == 0.0


## Makes a block of the collected text.
func flush() -> void:
	var runs := []
	var after_space := true
	for run in _runs:
		if run[2]:
			after_space = false
			runs.append(run)
			continue
		var text: String = run[0]
		if not run[1].pre and text != "\n":
			text = space_re.sub(text, " ", true)
			if after_space:
				text = text.trim_prefix(" ")
		if text:
			after_space = text.ends_with(" ") or text.ends_with("\n")
			runs.append([text, run[1], ""])
	_runs = []
	while runs and not runs[-1][2]:
		runs[-1][0] = runs[-1][0].rstrip(" \n\t\u2003")
		if runs[-1][0]:
			break
		runs.pop_back()
	var words := runs.filter(func(r: Array) -> bool: return r[2] or not r[0].strip_edges().is_empty())
	if words.is_empty():
		if runs.any(func(r: Array) -> bool: return "\u00a0" in r[0]):
			_gap = maxf(_gap, 1.0) # Used by some books as a blank line.
		return
	var first: Dictionary = runs[0][1]
	var block := BookBlock.new()
	if words.all(func(r: Array) -> bool: return r[2] != ""):
		# Only pictures: a block for each.
		for run in words:
			var picture := BookBlock.new()
			picture.type = BookBlock.IMAGE
			picture.image = run[2]
			picture.text = run[0]
			if run[1].href:
				picture.links.append({"start": 0, "end": run[0].length(), "href": run[1].href})
			_add(picture, first)
		return
	if first.heading:
		block.type = BookBlock.HEADING
		block.level = first.heading
	elif first.list:
		block.type = BookBlock.LIST
		block.level = first.list
		block.marker = _marker
		_marker = ""
	elif first.quote:
		block.type = BookBlock.QUOTE
		block.level = first.quote
	for run in runs:
		var style: Dictionary = run[1]
		var start := block.text.length()
		block.text += BookBlock.PICTURE if run[2] else run[0]
		var end := block.text.length()
		var span := {}
		for flag in _FLAGS:
			if style[flag]:
				span[flag] = true
		if style.script:
			span.script = style.script
		if not is_equal_approx(style.size, 1.0):
			span.size = style.size
		if run[2]:
			span.image = run[2]
		if span:
			var last: Dictionary = block.spans[-1] if block.spans else {}
			if last and last.end == start and not run[2] and _same_style(last, span):
				last.end = end
			else:
				span.start = start
				span.end = end
				block.spans.append(span)
		if style.href:
			if block.links and block.links[-1].end == start and block.links[-1].href == style.href:
				block.links[-1].end = end
			else:
				block.links.append({"start": start, "end": end, "href": style.href})
	block.first_line_indent = first.first_line and not block.marker and first.align != HORIZONTAL_ALIGNMENT_CENTER
	_add(block, first)


static func _same_style(a: Dictionary, b: Dictionary) -> bool:
	return a.size() == b.size() + 2 and b.keys().all(func(k: String) -> bool: return a.get(k) == b[k])


func _add(block: BookBlock, style: Dictionary) -> void:
	block.alignment = style.align
	block.space_before = _gap
	block.space_after = 0.0 # The next block's space counts both.
	block.starts_page = _starts_page
	_gap = 0.0
	_starts_page = false
	for id in waiting_anchors:
		anchors[id] = blocks.size()
	waiting_anchors = []
	blocks.append(block)


static func resolve(dir: String, href: String) -> String:
	return dir.path_join(href.get_slice("#", 0).uri_decode()).simplify_path().trim_prefix("/")


static func full_href(dir: String, this_file: String, href: String) -> String:
	if href.is_empty() or "://" in href or href.begins_with("mailto:"):
		return href
	var path := this_file if href.begins_with("#") else resolve(dir, href)
	return path + ("#" + href.get_slice("#", 1).uri_decode() if "#" in href else "")
