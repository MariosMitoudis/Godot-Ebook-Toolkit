@tool
extends RefCounted
## Reads a ZIP from memory. Godot's ZIPReader needs a file on disk.

var _bytes: PackedByteArray
var _entries := {} # name -> [offset, packed size, full size, method, crc]
var _names := {} # lower case -> real name, since some books get the case wrong


func open(bytes: PackedByteArray) -> bool:
	_bytes = bytes
	# The list of files is at the end, behind a comment of up to 64 KB.
	var end := bytes.size() - 22
	while end >= 0 and end > bytes.size() - 65558 and bytes.decode_u32(end) != 0x06054b50:
		end -= 1
	if end < 0 or bytes.decode_u32(end) != 0x06054b50:
		return false
	var at := bytes.decode_u32(end + 16)
	for i in bytes.decode_u16(end + 10):
		if at + 46 > bytes.size() or bytes.decode_u32(at) != 0x02014b50:
			return false
		var length := bytes.decode_u16(at + 28)
		var name := bytes.slice(at + 46, at + 46 + length).get_string_from_utf8()
		_entries[name] = [bytes.decode_u32(at + 42), bytes.decode_u32(at + 20), bytes.decode_u32(at + 24),
			bytes.decode_u16(at + 10), bytes.decode_u32(at + 16)]
		_names[name.to_lower()] = name
		at += 46 + length + bytes.decode_u16(at + 30) + bytes.decode_u16(at + 32)
	return true


func has(name: String) -> bool:
	return not name.is_empty() and _names.has(name.to_lower())


func read(name: String) -> PackedByteArray:
	if not has(name):
		return PackedByteArray()
	var entry: Array = _entries[_names[name.to_lower()]]
	var at: int = entry[0]
	if at + 30 > _bytes.size():
		return PackedByteArray()
	at += 30 + _bytes.decode_u16(at + 26) + _bytes.decode_u16(at + 28)
	var packed := _bytes.slice(at, at + entry[1])
	if entry[3] == 0:
		return packed
	# Packed data grows 1032 times at most, so a larger number is damage.
	if entry[3] != 8 or entry[2] == 0 or entry[2] > entry[1] * 1032:
		return PackedByteArray()
	# Godot can't unpack bare ZIP data, but the same data with a GZIP header works.
	var gzip := PackedByteArray([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
	gzip.append_array(packed)
	gzip.resize(gzip.size() + 8)
	gzip.encode_u32(gzip.size() - 8, entry[4])
	gzip.encode_u32(gzip.size() - 4, entry[2])
	return gzip.decompress(entry[2], FileAccess.COMPRESSION_GZIP)
