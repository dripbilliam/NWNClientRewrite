extends RefCounted

# The stock string validator requires seven bytes and three successful %02x
# conversions through the Windows CRT. Keep the original accepted spelling.
static func channels(code: String) -> PackedInt64Array:
	var bytes := code.to_utf8_buffer()
	if bytes.size() != 7 or bytes[0] != 35: return PackedInt64Array()
	var result := PackedInt64Array()
	var cursor := 1
	for _part in 3:
		while cursor < bytes.size() and bytes[cursor] in [9, 10, 11, 12, 13, 32]:
			cursor += 1
		if cursor >= bytes.size(): return PackedInt64Array()
		var end := mini(cursor + 2, bytes.size())
		var negative := bytes[cursor] == 45
		if negative or bytes[cursor] == 43: cursor += 1
		if cursor + 1 < end and bytes[cursor] == 48 and bytes[cursor + 1] in [88, 120]:
			return PackedInt64Array()
		var first_digit := cursor
		var value := 0
		while cursor < end:
			var digit := "0123456789abcdef".find(String.chr(bytes[cursor]).to_lower())
			if digit < 0: break
			value = value * 16 + digit
			cursor += 1
		if cursor == first_digit: return PackedInt64Array()
		result.append((-value if negative else value) & 0xffffffff)
	return result

static func validate(code: String) -> String:
	return code if channels(code).size() == 3 else ""
