extends RefCounted
# Input to CX's target pass. The caster belongs to the live CX camera.
const Palette=preload("res://systems/native_data/spell_targeting_palette.gd")
const Descriptor=preload("res://systems/native_data/spell_targeting_descriptor.gd")

static var current: Dictionary={"enabled":false}
static var preference_enabled:=true
static var preference_colors: Dictionary={}
static var active_preview: Dictionary={}
static var active_owner:=0
static var activated_color:=Vector4.ONE
static var hover_type:=0
static var hover_point:=Vector3.ZERO

static func configure(enabled: bool, colors: Dictionary) -> void:
	preference_colors = colors.duplicate()
	if preference_enabled == enabled: return
	preference_enabled = enabled
	_publish_hover()

static func begin(preview: Dictionary, owner: int = 0) -> void:
	active_owner = owner
	active_preview = {}
	if not preview.is_empty():
		active_preview = {
			"flags": int(preview.get("flags", 0)), "shape": int(preview.get("shape", 0)),
			"size": Vector2(Descriptor.finite_float(preview.get("sizeX")), Descriptor.finite_float(preview.get("sizeY"))),
			"range": Descriptor.finite_float(preview.get("range")),
			"spellId": int(preview.get("spellId", -1)), "featId": int(preview.get("featId", -1)),
		}
	hover_type = 0
	activated_color = Palette.resolve(preference_colors, int(preview.get("flags", 0)))
	_publish_hover()

static func has_activation(owner: int) -> bool:
	return active_owner == owner and not active_preview.is_empty()

static func set_hover(kind: int, native_point: Vector3, owner: int) -> void:
	if not has_activation(owner): return
	if kind <= 0 or not native_point.is_finite():
		clear_hover(owner)
		return
	if hover_type == kind and hover_point == native_point: return
	hover_type = kind
	hover_point = native_point
	_publish_hover()

static func clear_hover(owner: int = 0) -> void:
	if active_owner != owner or hover_type == 0: return
	hover_type = 0
	_publish_hover()

static func reset(owner: int = 0) -> void:
	if owner != 0 and active_owner != owner: return
	active_preview.clear()
	clear_hover(active_owner)
	active_owner = 0

static func _publish_hover() -> void:
	if hover_type == 0 or active_preview.is_empty():
		if not current.get("enabled", false) and not current.has("type"): return
		current = {"enabled": false}
		return
	var flags: int = active_preview.flags
	var shape: int = active_preview.shape
	var spell_range: float = active_preview.range
	# 140704b40 preserves valid targeting while zeroing draw shape/range.
	if not preference_enabled or (flags & 32 and hover_type != 2): shape = 0
	if not preference_enabled: spell_range = 0.0
	current = {
		"enabled": shape != 0 or spell_range != 0.0,
		"type": hover_type, "shape": shape, "range": spell_range, "flags": flags,
		"size": active_preview.size,
		"point": hover_point, "color": activated_color,
		"spellId": active_preview.spellId, "featId": active_preview.featId,
	}
