@tool
extends RefCounted
## The small part of CSS that matters for reading: rules for "tag", ".class" and
## "tag.class". Other selectors are ignored.

var _rules := {} # selector -> {property: value}
static var _comment_re := RegEx.create_from_string("(?s)/\\*.*?\\*/")
static var _simple_re := RegEx.create_from_string("^[a-z0-9]*(\\.[^\\s.#:>+~\\[*]+)?$")


func add(source: String) -> void:
	source = _comment_re.sub(source, "", true)
	var at := 0
	while true:
		var open := source.find("{", at)
		if open < 0:
			return
		var selectors := source.substr(at, open - at).get_slice(";", source.substr(at, open - at).get_slice_count(";") - 1)
		# Skip over @media/@font-face blocks, including nested braces.
		var depth := 1
		var end := open + 1
		while end < source.length() and depth > 0:
			if source[end] == "{":
				depth += 1
			elif source[end] == "}":
				depth -= 1
			end += 1
		at = end
		if selectors.strip_edges().begins_with("@"):
			continue
		var props := declarations(source.substr(open + 1, end - open - 2))
		for selector in selectors.split(","):
			var s := selector.strip_edges()
			var dot := s.find(".")
			s = s.to_lower() if dot < 0 else s.substr(0, dot).to_lower() + s.substr(dot)
			if not s.is_empty() and _simple_re.search(s):
				_rules.get_or_add(s, {}).merge(props, true)


static func declarations(block: String) -> Dictionary:
	var out := {}
	for part in block.split(";", false):
		var colon := part.find(":")
		if colon > 0:
			out[part.substr(0, colon).strip_edges().to_lower()] = \
				part.substr(colon + 1).replace("!important", "").strip_edges().to_lower()
	return out


func style_for(node: Dictionary) -> Dictionary:
	var out := {}
	out.merge(_rules.get(node.name, {}), true)
	var classes: PackedStringArray = str(node.attrs.get("class", "")).split(" ", false)
	for c in classes:
		out.merge(_rules.get("." + c, {}), true)
	for c in classes:
		out.merge(_rules.get(node.name + "." + c, {}), true)
	if node.attrs.has("style"):
		out.merge(declarations(node.attrs.style), true)
	return out
