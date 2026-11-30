extends RefCounted

const DEFAULT_ENABLED := false
const TABLE_RESREF := "swearfilter"
const TABLE_TYPE := 2017
const TwoDA := preload("res://systems/native_data/two_da.gd")

var _rules: Array[Dictionary] = []

func configure_resource(bytes: PackedByteArray) -> int:
	return configure_table(TwoDA.new().parse(bytes.get_string_from_ascii())) if not bytes.is_empty() else configure_table({})

func configure_table(table: Dictionary) -> int:
	_rules.clear()
	var rows: Array = table.get("orderedCells", [])
	if table.get("columns", []).size() < 4:
		return 0
	# The stock loader collects column 3 across the whole table before
	# assigning its exceptions to the physical-order word rules.
	var exceptions: PackedStringArray = []
	for row: Array in rows:
		var exception := _lower_ascii(_cell(row, 3))
		if not exception.is_empty():
			exceptions.append(exception)
	for row: Array in rows:
		var needle := _lower_ascii(_cell(row, 0))
		if needle.is_empty():
			continue
		var rule_exceptions := {}
		for exception: String in exceptions:
			if exception.contains(needle):
				rule_exceptions[exception] = true
		_rules.append({
			"needle": needle,
			"replacement": _cell(row, 1),
			"standalone": _cell(row, 2).to_int() > 0,
			"exceptions": rule_exceptions,
		})
	return _rules.size()

func filter_bytes(raw: PackedByteArray) -> Dictionary:
	if raw.is_empty() or _rules.is_empty():
		return {"bytes": raw, "found": false}
	# Latin-1 is only a byte projection here. Each codepoint is one original
	# byte. The caller still owns the actual chat encoding and markup.
	var display := raw.get_string_from_ascii()
	var original_prefix_size := display.length()
	var matching := _lower_ascii(display)
	var found := false
	var replaced := false
	for rule: Dictionary in _rules:
		var needle: String = rule.needle
		var replacement: String = rule.replacement
		var cursor := 0
		while cursor < matching.length():
			var index := matching.find(needle, cursor)
			if index < 0:
				break
			found = true
			var start := index
			var end := index + needle.length()
			if rule.standalone:
				if (start > 0 and _word_byte(matching.unicode_at(start - 1))) or (end < matching.length() and _word_byte(matching.unicode_at(end))):
					cursor = end
					continue
			else:
				while start > 0 and _word_byte(matching.unicode_at(start)):
					start -= 1
				if start > 0:
					start += 1
				while end < matching.length() and _word_byte(matching.unicode_at(end)):
					end += 1
				if rule.exceptions.has(matching.substr(start, end - start)):
					cursor = index + end - start
					continue
			matching = matching.left(start) + replacement + matching.substr(end)
			display = display.left(start) + replacement + display.substr(end)
			replaced = true
			# Rescan from the original match offset as the stock loop does.
			# A custom table that puts its own needle back can fail to make
			# progress. Advance past that insertion to keep chat responsive.
			cursor = maxi(index, start + replacement.length()) if replacement.contains(needle) else index
	if not replaced:
		return {"bytes": raw, "found": found}
	var output := PackedByteArray()
	output.resize(display.length() + raw.size() - original_prefix_size)
	for index in display.length():
		output[index] = display.unicode_at(index)
	for index in range(original_prefix_size, raw.size()):
		output[display.length() + index - original_prefix_size] = raw[index]
	return {"bytes": output, "found": found}

static func _cell(row: Array, column: int) -> String:
	var value := str(row[column]) if column < row.size() else ""
	return "" if value == "****" else value

static func _lower_ascii(value: String) -> String:
	var output := value
	for index in output.length():
		var code := output.unicode_at(index)
		if code >= 65 and code <= 90:
			output[index] = String.chr(code + 32)
	return output

static func _word_byte(code: int) -> bool:
	return (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or (code >= 48 and code <= 57)
