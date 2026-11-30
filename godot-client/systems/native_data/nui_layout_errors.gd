extends RefCounted

const BindObservers = preload("res://systems/native_data/nui_bind_observers.gd")
const JuiJson = preload("res://systems/native_data/nui_jui_json.gd")
const MISSING_KEY := "invalid map<K, T> key"

static func window_error(source: Variant) -> String:
	if not source is Dictionary: return _at_error(source)
	if not source.has("version"): return MISSING_KEY
	var version: Variant = source.version
	if not _is_number(version): return _type_error("number",version)
	var version_word: int = version[0] if JuiJson.is_wide_unsigned(version) else int(version)
	if (version_word & 0xffffffff) != 1:
		return "[json.exception.verify_error.0] unsupported data version, expected: 1"
	if not source.has("root"): return MISSING_KEY
	return body_error(source.root)

static func body_error(source: Variant) -> String:
	# Native parses all ordinary child descriptors before running the factory.
	# A parser error therefore takes priority over a later unknown widget type.
	var error := _descriptor_error(source,0)
	return error if not error.is_empty() else _factory_error(source,0)

static func _descriptor_error(source: Variant, depth: int) -> String:
	if depth > BindObservers.MAX_DEPTH: return ""
	if not source is Dictionary: return _at_error(source)
	if not source.has("type"): return MISSING_KEY
	if not source.type is String: return _type_error("string",source.type)
	if source.has("id") and not source.id is String: return _type_error("string",source.id)
	var children: Variant = source.get("children",[])
	if not children is Array: return _type_error("array",children)
	for child in children:
		var error := _descriptor_error(child,depth+1)
		if not error.is_empty(): return error
	for key in ["width","height"]:
		var dimension: Variant = source.get(key)
		if dimension is Dictionary:
			if dimension.has("value") and not _is_measure(dimension.value):
				return _type_error("number",dimension.value)
			if dimension.has("weight") and not _is_number(dimension.weight):
				return _type_error("number",dimension.weight)
		elif dimension != null and not _is_measure(dimension):
			return _type_error("number",dimension)
	for key in ["aspect","margin","padding","border","scrollbars"]:
		if not source.has(key): continue
		var member: Variant = source[key]
		if key == "border":
			if not member is bool: return _type_error("boolean",member)
		elif not _is_number(member):
			return _type_error("number",member)
	return ""

static func _factory_error(source: Variant, depth: int) -> String:
	if depth > BindObservers.MAX_DEPTH: return ""
	for child in source.get("children",[]):
		var error := _factory_error(child,depth+1)
		if not error.is_empty(): return error
	if not BindObservers.WIDGET_FIELDS.has(source.type):
		return "[json.exception.verify_error.0] unknown widget type: " + source.type
	return ""

static func _is_number(value: Variant) -> bool:
	return value is bool or _is_measure(value)

static func _is_measure(value: Variant) -> bool:
	return value is int or value is float or JuiJson.is_wide_unsigned(value)

static func _json_type(value: Variant) -> String:
	if value == null: return "null"
	if value is Dictionary: return "object"
	if value is Array: return "array"
	if value is String: return "string"
	if value is bool: return "boolean"
	return "number"

static func _at_error(value: Variant) -> String:
	return "[json.exception.type_error.304] cannot use at() with " + _json_type(value)

static func _type_error(expected: String, value: Variant) -> String:
	return "[json.exception.type_error.302] type must be %s, but is %s" % [expected,_json_type(value)]
