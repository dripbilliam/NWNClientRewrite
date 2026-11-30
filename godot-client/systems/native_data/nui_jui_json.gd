extends RefCounted

# The original resource adapter parses a NUL-terminated UTF-8 string. Preserve
# numeric spellings for its scalar conversion while letting JSON own structure,
# object member replacement, quoted escapes and surrogate validation.
const MAX_BYTES := 4 * 1024 * 1024
const MAX_DEPTH := 128
const SIGNED_LIMIT := "9223372036854775808"
const UNSIGNED_LIMIT := "18446744073709551615"
const INVALID := &"invalid_jui_value"

static func parse(raw: PackedByteArray, decode_reals: Callable) -> Dictionary:
	var nul := raw.find(0)
	var size := raw.size() if nul < 0 else nul
	if size > MAX_BYTES:
		return {"error":"JUI exceeds parser capacity"}
	var bytes := raw if size == raw.size() else raw.slice(0,size)
	if bytes.size() >= 3 and bytes[0] == 0xef and bytes[1] == 0xbb and bytes[2] == 0xbf:
		bytes=bytes.slice(3)
	var text := bytes.get_string_from_utf8()
	if text.to_utf8_buffer() != bytes:
		return {"error":"Invalid JUI UTF-8"}
	var numerics: Array = []
	var reals := PackedStringArray()
	var wrapped := _mark_scalars(text,reals,numerics)
	if wrapped.is_empty():
		return {"error":"Invalid JUI JSON"}
	var parser := JSON.new()
	if parser.parse(wrapped) != OK:
		return {"error":"Invalid JUI JSON"}
	if not reals.is_empty():
		var failure := _resolve_reals(decode_reals,reals,numerics)
		if not failure.is_empty(): return {"error":failure}
	var value: Variant = _decode(parser.data,numerics)
	return {"error":"Invalid JUI number"} if value is StringName else {"value":value}

static func _mark_scalars(text: String,reals: PackedStringArray,numerics: Array) -> String:
	var number := RegEx.create_from_string("^-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?$")
	var pieces := PackedStringArray()
	var index := 0
	var start := 0
	var depth := 0
	var previous := 0
	while index < text.length():
		var ch := text.unicode_at(index)
		if ch == 34:
			# Prefix every authored string (including keys), so it cannot be
			# mistaken for an inserted number even after escape processing.
			pieces.append(text.substr(start,index+1-start))
			pieces.append("s")
			index += 1
			start = index
			index = _string_end(text,index)
			if index < 0:
				return ""
		elif _is_digit(ch) or ch == 45:
			var end := index+1
			while end < text.length() and _number_character(text.unicode_at(end)):
				end += 1
			var lexeme := text.substr(index,end-index)
			if number.search(lexeme) == null:
				return ""
			var after := end
			while after < text.length() and _whitespace(text.unicode_at(after)):
				after += 1
			if after < text.length() and text.unicode_at(after) == 58:
				return "" # An unquoted number cannot become an object key.
			var value: Variant = _integer_or_real_index(lexeme,reals)
			pieces.append(text.substr(start,index-start))
			pieces.append('"n'+str(numerics.size())+'"')
			numerics.append(value)
			index=end-1
			start=end
		elif ch == 91 or ch == 123:
			depth += 1
			if depth > MAX_DEPTH:
				return ""
		elif ch == 93 or ch == 125:
			depth -= 1
			if depth < 0 or previous == 44:
				return "" # Godot accepts trailing commas. JUI does not.
		elif ch <= 32:
			if not _whitespace(ch):
				return ""
			index += 1
			continue
		previous = ch
		index += 1
	if depth != 0:
		return ""
	pieces.append(text.substr(start))
	return "".join(pieces)

static func _string_end(text: String,index: int) -> int:
	while index < text.length():
		var ch := text.unicode_at(index)
		if ch == 34:
			return index
		if ch < 32:
			return -1
		if ch == 92:
			index += 1
			if index >= text.length() or text.unicode_at(index) < 32:
				return -1
		index += 1
	return -1

static func _is_digit(ch: int) -> bool:
	return ch >= 48 and ch <= 57

static func _number_character(ch: int) -> bool:
	return _is_digit(ch) or ch == 43 or ch == 45 or ch == 46 or ch == 69 or ch == 101

static func _whitespace(ch: int) -> bool:
	return ch == 9 or ch == 10 or ch == 13 or ch == 32

static func _decode(value: Variant,numerics: Array) -> Variant:
	if value is String:
		if value.begins_with("s"):
			return value.substr(1)
		return numerics[int(value.substr(1))] if value.begins_with("n") else INVALID
	if value is Array:
		for index in value.size():
			var item: Variant = _decode(value[index],numerics)
			if item is StringName:
				return INVALID
			value[index]=item
	elif value is Dictionary:
		var restored := {}
		for key: String in value:
			if not key.begins_with("s"):
				return INVALID
			var item: Variant = _decode(value[key],numerics)
			if item is StringName:
				return INVALID
			restored[key.substr(1)] = item
		return restored
	return value

static func _resolve_reals(decode_reals: Callable,reals: PackedStringArray,numerics: Array) -> String:
	if not decode_reals.is_valid():
		return "Stock JUI real converter unavailable"
	var decoded: Variant = decode_reals.call(reals)
	if not decoded is Dictionary:
		return "Invalid JUI number"
	var values: Variant = decoded.get("values")
	if not values is PackedFloat64Array or values.size() != reals.size():
		return "Invalid JUI number"
	for index in numerics.size():
		if numerics[index] is Vector2i:
			var value: float = values[numerics[index].x]
			# Displaced duplicates are converted with the rest of the tape.
			if not is_finite(value): return "Invalid JUI number"
			numerics[index]=value
	return ""

static func _integer_or_real_index(spelling: String,reals: PackedStringArray) -> Variant:
	if not spelling.contains(".") and not spelling.contains("e") and not spelling.contains("E"):
		if spelling.begins_with("-"):
			var magnitude := spelling.substr(1)
			if magnitude == SIGNED_LIMIT:
				return -9223372036854775807-1
			if _at_most(magnitude,SIGNED_LIMIT):
				return spelling.to_int()
		elif _at_most(spelling,"9223372036854775807"):
			return spelling.to_int()
		elif _at_most(spelling,UNSIGNED_LIMIT):
			return _unsigned_bits(spelling)
	var index := Vector2i(reals.size(),0)
	reals.append(spelling)
	return index

static func _at_most(left: String,right: String) -> bool:
	return left.length() < right.length() or left.length() == right.length() and left <= right

static func _unsigned_bits(digits: String) -> PackedInt64Array:
	# A singleton PackedInt64Array is an explicit unsigned scalar carrier.
	# JSON never produces this type for an authored array.
	var high := 0
	var low := 0
	for index in digits.length():
		var product := low*10+digits.unicode_at(index)-48
		low=product & 0xffffffff
		high=(high*10+(product >> 32)) & 0xffffffff
	return PackedInt64Array([(high << 32) | low])

static func is_wide_unsigned(value: Variant) -> bool:
	return value is PackedInt64Array and value.size()==1 and value[0]<0

static func as_native_f32(value: PackedInt64Array) -> float:
	var bits: int = value[0]
	if bits == -9223372036854775807-1:
		return 9223372036854775808.0
	# Stock converts these bits as signed int64 to binary32, then adds
	# binary32 2^64. Direct unsigned-to-float has different tie cases.
	var magnitude := -bits
	var significant := magnitude
	var dropped := 0
	while significant > 0xffffff:
		significant >>= 1
		dropped += 1
	if dropped > 0:
		var halfway := 1 << (dropped-1)
		var remainder := magnitude & ((halfway<<1)-1)
		if remainder > halfway or remainder == halfway and (significant & 1) != 0:
			significant += 1
	var signed_magnitude := float(significant) * float(1 << dropped)
	return PackedFloat32Array([18446744073709551616.0-signed_magnitude])[0]
