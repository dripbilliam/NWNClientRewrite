extends RefCounted
# Stock JsonWindow 26c6e573 registries at 0x140746f00, 0x140741070,
# and 0x140748b80. Only typed property readers contribute observers.

enum Admission { ABSENT, EMPTY, ACTIVE }

const WINDOW_FIELDS := ["geometry", "resizable", "collapsed", "closable", "transparent", "border",
	"accepts_input", "title", "foreground_color", "size_constraint", "edge_constraint", "font"]
const COMMON_FIELDS := ["enabled", "visible", "tooltip", "disabled_tooltip", "encouraged", "foreground_color", "font", "draw_list_scissor"]
const WIDGET_FIELDS := {
	"group": [], "row": [], "col": [], "spacer": [], "movieplayer": [], "chart": [],
	"label": ["text_valign", "text_halign", "value"], "text": ["value"], "textedit": ["label", "value"],
	"slider": ["step", "max", "value", "min"], "sliderf": ["step", "max", "value", "min"], "progress": ["value"],
	"button_select": ["value", "label"], "button": ["label"], "button_image": ["image_region", "label"],
	"check": ["value", "label"], "options": ["value"], "tabbar": ["value"], "combo": ["elements", "value"],
	"image": ["image_region", "image_valign", "image_halign", "image_aspect", "value"],
	"list": ["row_height", "row_count"], "color_picker": ["value"]
}
const DRAW_COMMON_FIELDS := ["enabled", "color", "fill", "line_thickness"]
const DRAW_PRIMITIVE_FIELDS := [["points"], ["a", "b", "ctrl0", "ctrl1"], ["rect"], ["c", "radius", "amin", "amax"],
	["text", "font", "rect"], ["image", "rect", "image_aspect", "image_halign", "image_valign", "image_region"], ["a", "b"], ["rect"]]
const CHART_FIELDS := ["legend", "color", "data"]
const MAX_LIST_CELLS := 16
const MAX_DEPTH := 64
const MAX_NODES := 20000

# Stock uses seed-zero XXH64 of three little-endian 32-bit formatter words.
const XXH_PRIME_1 := -7046029288634856825
const XXH_PRIME_2 := -4417276706812531889
const XXH_PRIME_3 := 1609587929392839161
const XXH_PRIME_4 := -8796714831421723037
const XXH_PRIME_5 := 2870177450012600261

var _formats: Dictionary = {}
var _visited := 0

func admission(key: String) -> Admission:
	if not _formats.has(key): return Admission.ABSENT
	return Admission.EMPTY if _formats[key].is_empty() else Admission.ACTIVE

func value(property: Dictionary, missing: Variant) -> Variant:
	var formats: Dictionary = _formats.get(property.bind, {})
	return formats.get(format_identity(property), missing)

func receive_value(key: String, content: Variant) -> void:
	var formats: Dictionary = _formats[key]
	for format in formats.keys():
		formats[format] = content.duplicate(true) if content is Array or content is Dictionary else content

func edit_value(property: Dictionary, content: Variant) -> bool:
	var formats: Dictionary = _formats.get(property.bind, {})
	var identity: Variant = format_identity(property)
	if not formats.has(identity): return false
	formats[identity] = content
	return true

# The registry itself owns each format value. Retiring its last widget only
# releases that widget's reference. New formats have an independent null value.
func refresh(window_fields: Dictionary, root: Variant, reset := false) -> bool:
	var next: Dictionary = {}
	_visited = 0
	if not _collect(window_fields, WINDOW_FIELDS, next): return false
	if not _collect_widget(root, next, 0): return false
	if reset:
		_formats = next
	else:
		for key in next:
			if not _formats.has(key): _formats[key] = next[key]
			else: _formats[key].merge(next[key], false)
	return true

static func format_identity(property: Dictionary) -> Variant:
	var number_flags: Variant = _format_word(property.get("number_flags", 0))
	var number_precision: Variant = _format_word(property.get("number_precision", 0))
	var text_flags: Variant = _format_word(property.get("text_flags", 0))
	if number_flags == null or number_precision == null or text_flags == null: return null
	var words: int = (number_precision << 32) | number_flags
	var lane := _rotate_left(words * XXH_PRIME_2, 31) * XXH_PRIME_1
	var digest := _rotate_left((XXH_PRIME_5 + 12) ^ lane, 27) * XXH_PRIME_1 + XXH_PRIME_4
	digest = _rotate_left(digest ^ (text_flags * XXH_PRIME_1), 23) * XXH_PRIME_2 + XXH_PRIME_3
	digest = (digest ^ _unsigned_right(digest, 33)) * XXH_PRIME_2
	digest = (digest ^ _unsigned_right(digest, 29)) * XXH_PRIME_3
	return digest ^ _unsigned_right(digest, 32)

static func _format_word(value: Variant) -> Variant:
	if value is bool: return int(value)
	if value is int: return value & 0xffffffff
	if preload("res://systems/native_data/nui_jui_json.gd").is_wide_unsigned(value): return value[0] & 0xffffffff
	if value is float:
		# CVTTSD2SI stores the indefinite signed value on invalid conversion.
		if not is_finite(value) or value < -2147483648.0 or value >= 2147483648.0: return 0x80000000
		return int(value) & 0xffffffff
	return null

static func _unsigned_right(value: int, bits: int) -> int:
	return (value >> bits) & (0x7fffffffffffffff >> (bits - 1))

static func _rotate_left(value: int, bits: int) -> int:
	return (value << bits) | _unsigned_right(value, 64 - bits)

func _collect(source: Dictionary, fields: Array, target: Dictionary) -> bool:
	for field in fields:
		var property: Variant = source.get(field)
		if property is Dictionary and property.get("bind") is String:
			var identity: Variant = format_identity(property)
			if identity == null: return false
			var key: String = property.bind
			if not target.has(key): target[key] = {}
			target[key][identity] = null
	return true

func _collect_widget(source: Variant, target: Dictionary, depth: int) -> bool:
	if not source is Dictionary or not source.get("type") is String or not WIDGET_FIELDS.has(source.type): return false
	_visited += 1
	if depth > MAX_DEPTH or _visited > MAX_NODES: return false
	if not _collect(source, COMMON_FIELDS, target): return false
	if not _collect(source, WIDGET_FIELDS[source.type], target): return false
	if not _collect_draws(source.get("draw_list", []), target): return false
	if source.type == "chart":
		var slots: Variant = source.get("value", [])
		if not slots is Array: return false
		for slot in slots:
			if not slot is Dictionary: return false
			if not _collect(slot, CHART_FIELDS, target): return false
	if source.type == "list":
		var template: Variant = source.get("row_template", [])
		if not template is Array: return false
		# The list compiles its template before consulting the row count.
		for index in mini(template.size(), MAX_LIST_CELLS):
			var cell: Variant = template[index]
			if cell is Array:
				if cell.is_empty(): return false
				cell = cell[0]
			if not _collect_widget(cell, target, depth + 1): return false
	var children: Variant = source.get("children", [])
	if not children is Array: return false
	for child in children:
		if not _collect_widget(child, target, depth + 1): return false
	return true

func _collect_draws(items: Variant, target: Dictionary) -> bool:
	if not items is Array: return false
	for item in items:
		if not item is Dictionary: return false
		var kind: Variant = item.get("type")
		if not (kind is int or kind is float) or not is_finite(kind) or kind < 0 or kind >= DRAW_PRIMITIVE_FIELDS.size() or kind != int(kind): return false
		if not _collect(item, DRAW_COMMON_FIELDS, target): return false
		if not _collect(item, DRAW_PRIMITIVE_FIELDS[int(kind)], target): return false
	return true
