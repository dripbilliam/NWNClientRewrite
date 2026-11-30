extends RefCounted

const BindObservers = preload("res://systems/native_data/nui_bind_observers.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const JuiJson = preload("res://systems/native_data/nui_jui_json.gd")

static func render(value: Variant, source: Variant, text_lookup: Callable) -> String:
	if value is Dictionary and value.has("strref"):
		var ref: Variant = value.strref
		if text_lookup.is_valid() and (ref is int or ref is float or ref is bool):
			return str(text_lookup.call(int(ref) & 0xffffffff))
		return ""
	var bound: bool = source is Dictionary and source.get("bind") is String
	if bound and source.bind.is_empty(): return ""
	var wide := JuiJson.is_wide_unsigned(value)
	var number_flags := 0
	var precision := 0 if bound else (1 if value is int or wide else 6)
	var text_flags := 0
	if bound:
		number_flags = _option(source,"number_flags")
		precision = _signed_word(_option(source,"number_precision"))
		text_flags = _option(source,"text_flags")
	var output: String
	if value is String:
		output = _localized_string(value)
	elif value is int or wide:
		output = _integer_text(value[0] if wide else value,precision,(number_flags & 1) != 0)
	elif value is float:
		output = _float_text(value,precision)
	else:
		return ""
	return _apply_case(output,text_flags)

static func _option(source: Dictionary,key: String) -> int:
	var normalized: Variant = BindObservers._format_word(source.get(key,0))
	return 0 if normalized == null else normalized

static func _signed_word(value: int) -> int:
	var bits := value & 0xffffffff
	return bits - 0x100000000 if bits >= 0x80000000 else bits

static func _integer_text(value: int,precision: int,hex: bool) -> String:
	if precision < 0: return ""
	var signed := _signed_word(value)
	var negative := not hex and signed < 0
	var digits := "%x" % (value & 0xffffffff) if hex else str(absi(signed))
	if precision == 0 and signed == 0: return ""
	return ("-" if negative else "") + digits.lpad(precision,"0")

static func _float_text(value: float,precision: int) -> String:
	if precision < 0: return ""
	var encoded := PackedFloat32Array([value]).to_byte_array()
	var bits := encoded.decode_u32(0)
	var biased := (bits >> 23) & 0xff
	var fraction := bits & 0x7fffff
	var sign := "-" if bits & 0x80000000 else ""
	if biased == 255: return sign + ("inf" if fraction == 0 else "nan")
	var significand := fraction | (0x800000 if biased != 0 else 0)
	var exponent := maxi(1,biased)-150 if significand != 0 else 0
	while exponent < 0 and (significand & 1) == 0:
		significand >>= 1
		exponent += 1
	var digits := _decimal_digits(significand,exponent)
	var fractional := maxi(-exponent,0)
	digits = digits.lpad(fractional+1,"0")
	var point := digits.length()-fractional
	var cutoff := point+precision
	if cutoff < digits.length():
		var kept := digits.left(cutoff)
		# The shipped legacy UCRT path rounds exact halfway values away
		# from zero, independently of the Godot runtime's printf options.
		digits = _increment(kept) if digits.unicode_at(cutoff) >= 53 else kept
		point += digits.length()-cutoff
	if precision == 0: return sign+digits.left(point)
	digits = digits.rpad(point+precision,"0")
	return sign+digits.left(point)+"."+digits.substr(point)

static func _decimal_digits(significand: int,exponent: int) -> String:
	if significand == 0: return "0"
	# Exact binary32 expansion, including subnormals and wide precision.
	# Significand * 2^-n is significand * 5^n with n decimal places.
	var digits := str(significand).to_ascii_buffer()
	digits.reverse()
	var factor := 2 if exponent >= 0 else 5
	for _power in absi(exponent):
		var carry := 0
		for index in digits.size():
			var expanded := (int(digits[index])-48)*factor+carry
			digits[index] = (expanded%10)+48
			@warning_ignore("integer_division")
			carry = expanded / 10
		if carry > 0: digits.append(carry+48)
	digits.reverse()
	return digits.get_string_from_ascii()

static func _increment(value: String) -> String:
	var digits := value.to_ascii_buffer()
	for index in range(digits.size()-1,-1,-1):
		if digits[index] < 57:
			digits[index] += 1
			return digits.get_string_from_ascii()
		digits[index] = 48
	return "1"+digits.get_string_from_ascii()

static func _localized_string(value: String) -> String:
	var output := ""
	for index in value.length():
		var point := value.unicode_at(index)
		if point == 0: break
		var character := String.chr(point)
		if Encoding.legacy_codepage == 0:
			output += character if point <= 255 else "?"
		else:
			var encoded := Encoding.encode(character,0,true)
			output += character if encoded.get("ready",false) else "?"
	return output

static func _apply_case(value: String,flags: int) -> String:
	var upper := (flags & 2) != 0
	if not upper and (flags & 1) == 0: return value
	var output := ""
	for index in value.length():
		var point := value.unicode_at(index)
		if upper and point >= 97 and point <= 122: point -= 32
		elif not upper and point >= 65 and point <= 90: point += 32
		output += String.chr(point)
	return output
