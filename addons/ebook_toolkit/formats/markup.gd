@tool
extends RefCounted
## Small, forgiving XML/XHTML parser. Godot's XMLParser drops the space in
## "<b>a</b> <i>b</i>" and does not know entities such as &nbsp;, so books need this.
## Elements are {name, attrs, children}; text is a plain String child.

const VOID := ["br", "hr", "img", "meta", "link", "input", "col", "wbr", "area", "base", "source"]
const ENTITIES := {
	"amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u00a0",
	"shy": "\u00ad", "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’", "sbquo": "‚",
	"ldquo": "“", "rdquo": "”", "bdquo": "„", "laquo": "«", "raquo": "»", "hellip": "…",
	"bull": "•", "middot": "·", "copy": "©", "reg": "®", "trade": "™", "deg": "°",
	"sect": "§", "para": "¶", "dagger": "†", "Dagger": "‡", "times": "×", "divide": "÷",
	"frac12": "½", "frac14": "¼", "frac34": "¾", "pound": "£", "euro": "€", "yen": "¥",
	"cent": "¢", "iexcl": "¡", "iquest": "¿", "ensp": "\u2002", "emsp": "\u2003",
	"thinsp": "\u2009", "zwnj": "\u200c", "zwj": "\u200d", "szlig": "ß", "AElig": "Æ",
	"aelig": "æ", "OElig": "Œ", "oelig": "œ", "Oslash": "Ø", "oslash": "ø", "Aring": "Å",
	"aring": "å", "Ccedil": "Ç", "ccedil": "ç", "Ntilde": "Ñ", "ntilde": "ñ",
	"Agrave": "À", "Aacute": "Á", "Acirc": "Â", "Atilde": "Ã", "Auml": "Ä",
	"agrave": "à", "aacute": "á", "acirc": "â", "atilde": "ã", "auml": "ä",
	"Egrave": "È", "Eacute": "É", "Ecirc": "Ê", "Euml": "Ë",
	"egrave": "è", "eacute": "é", "ecirc": "ê", "euml": "ë",
	"Igrave": "Ì", "Iacute": "Í", "Icirc": "Î", "Iuml": "Ï",
	"igrave": "ì", "iacute": "í", "icirc": "î", "iuml": "ï",
	"Ograve": "Ò", "Oacute": "Ó", "Ocirc": "Ô", "Otilde": "Õ", "Ouml": "Ö",
	"ograve": "ò", "oacute": "ó", "ocirc": "ô", "otilde": "õ", "ouml": "ö",
	"Ugrave": "Ù", "Uacute": "Ú", "Ucirc": "Û", "Uuml": "Ü",
	"ugrave": "ù", "uacute": "ú", "ucirc": "û", "uuml": "ü",
}

static var _token_re := RegEx.create_from_string(
	"(?s)<!--.*?-->|<!\\[CDATA\\[(.*?)\\]\\]>|<\\?.*?\\?>|<![^>\\[]*(?:\\[.*?\\]\\s*)?>"
	+ "|<(/?)([A-Za-z_][^\\s/>]*)((?:\"[^\"]*\"|'[^']*'|[^>\"'])*)>|([^<]+)|<")
static var _attr_re := RegEx.create_from_string("([^\\s=/]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')")
static var _entity_re := RegEx.create_from_string("&(#[xX]?[0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);")


static func decode(bytes: PackedByteArray) -> String:
	if bytes.size() >= 2 and ((bytes[0] == 0xff and bytes[1] == 0xfe) or (bytes[0] == 0xfe and bytes[1] == 0xff)):
		return bytes.get_string_from_utf16()
	return bytes.get_string_from_utf8()


static func parse(source: String) -> Dictionary:
	var root := {"name": "", "attrs": {}, "children": []}
	var stack: Array[Dictionary] = [root]
	for m in _token_re.search_all(source):
		if m.get_start(3) >= 0:
			var name := m.get_string(3).get_slice(":", m.get_string(3).get_slice_count(":") - 1).to_lower()
			if m.get_string(2) == "/":
				# Close the nearest matching element; ignore stray end tags.
				for i in range(stack.size() - 1, 0, -1):
					if stack[i].name == name:
						stack.resize(i)
						break
				continue
			var attrs := {}
			for a in _attr_re.search_all(m.get_string(4)):
				var key := a.get_string(1).to_lower()
				var value := unescape(a.get_string(2) + a.get_string(3))
				attrs[key] = value
				if key.contains(":"):
					attrs.get_or_add(key.get_slice(":", 1), value)
			var node := {"name": name, "attrs": attrs, "children": []}
			stack[-1].children.append(node)
			# <meta> and <link> can have content in OPF files, so trust "/>" first.
			if not m.get_string(4).ends_with("/") and not (name in VOID and not _has_end_tag(source, m, name)):
				stack.append(node)
		elif m.get_start(5) >= 0:
			stack[-1].children.append(unescape(m.get_string(5)))
		elif m.get_start(1) >= 0:
			stack[-1].children.append(m.get_string(1))
		elif m.get_string() == "<":
			stack[-1].children.append("<")
	return root


static func _has_end_tag(source: String, m: RegExMatch, name: String) -> bool:
	var next := source.find("<", source.find(">", m.get_end() - 1) + 1)
	if next < 0 or source.substr(next, 2) != "</":
		return false
	var tag := source.substr(next + 2, source.find(">", next) - next - 2).strip_edges().to_lower()
	return tag == name or tag.ends_with(":" + name)


static func unescape(text: String) -> String:
	if not text.contains("&"):
		return text
	var out := ""
	var at := 0
	for m in _entity_re.search_all(text):
		out += text.substr(at, m.get_start() - at)
		at = m.get_end()
		var e := m.get_string(1)
		if e.begins_with("#"):
			var code := e.substr(2).hex_to_int() if e[1] in "xX" else e.substr(1).to_int()
			var valid := code > 0 and code <= 0x10ffff and not (code >= 0xd800 and code <= 0xdfff)
			out += String.chr(code) if valid else "\ufffd"
		else:
			out += ENTITIES.get(e, m.get_string())
	return out + text.substr(at)


## Every descendant element called [param name], in document order.
static func find_all(node: Dictionary, name: String, out: Array[Dictionary] = []) -> Array[Dictionary]:
	for child in node.children:
		if child is Dictionary:
			if child.name == name:
				out.append(child)
			find_all(child, name, out)
	return out


## The first descendant called [param name], or an empty element.
static func find(node: Dictionary, name: String) -> Dictionary:
	var all := find_all(node, name)
	return all[0] if all else {"name": "", "attrs": {}, "children": []}


static func text_of(node: Dictionary) -> String:
	var out := ""
	for child in node.children:
		out += child if child is String else text_of(child)
	return out
