extends Node
## Only the active CX pregame scene supplies geometry, caption references and hits.
## The pregame owner decides when the installed menu may accept an action.
signal action_requested(tag: String)
signal button_sound_requested
signal presentation_changed

const BACKEND := &"NwnAlloy"
const TOOLS_TAG := "reponewsbutton"
const TAGS := ["newbutton", "loadbutton", "multibutton", "moviesbutton",
	"optionsbutton", "exitbutton", TOOLS_TAG]
const OPTIONS := ["gamebutton", "videooptsbutton", "controlbutton", "nwsyncbutton",
	"closebutton", "xbutton"]
const MULTIPLAYER := ["newbutton", "loadbutton", "intjoinbutton", "lanjoinbutton",
	"dirconnectbutton", "cancelbutton"]
const BUILD_NUMBER := 7

var _options := false
var is_multiplayer := false
var _connection := -1
var tags: Array:
	get:
		if is_multiplayer: return MULTIPLAYER
		return OPTIONS if _options else TAGS
var kind: String:
	get:
		if is_multiplayer: return "pre_multiplayer"
		return "options_pregame" if _options else "pre_main"

var view := -1
var revision := -1
var admitted_revision := -1
var visible := false
var presented := false:
	set(value):
		if presented == value: return
		presented = value
		if not value: cancel_input()
		if not _closed: presentation_changed.emit()
var layout_ready: bool:
	get: return view > 0 and admitted_revision == revision and revision >= 0
var pressed := -1
var hover := -1
var _captured := -1
var _enabled := 0
var _origin := Vector2.ZERO
var _size := Vector2.ZERO
var _closed := false
var _owner
var _renderer

func configure(parent, renderer, options_page := false) -> void:
	_options = options_page
	_owner = parent
	_renderer = renderer
	get_viewport().size_changed.connect(_resized)

func configure_multiplayer(browser, renderer) -> void:
	is_multiplayer = true
	configure(browser, renderer)

func set_context(value: int, available: Dictionary, requested: bool) -> void:
	if _closed: return
	var mask := 0
	for slot in tags.size():
		if available.get(tags[slot], false): mask |= 1 << slot
	var changed := revision != value or not requested
	if is_multiplayer:
		if _connection != _owner.connection: changed = true
		_connection = _owner.connection
	revision = value
	_enabled = mask
	visible = requested and not _closed
	if changed:
		cancel_input()
		admitted_revision = -1
		presented = false
	elif _captured >= 0 and not _available(_captured): cancel_input()

func _current() -> bool:
	if not visible or _closed or not is_inside_tree() or not is_instance_valid(_owner): return false
	if is_multiplayer:
		return _owner.entry_menu == self and _owner.entry_current(_connection, revision)
	return not _owner.closed and _owner.wanted \
			and ((_owner.page == "options" and _owner.options == self) if _options else (_owner.page == "main" and _owner.main == self)) \
			and _owner.revision == revision and _owner.is_visible_in_tree()

func is_visible_in_tree() -> bool:
	return presented and layout_ready and _current()

func art_ready() -> bool:
	return is_visible_in_tree()

func _available(slot: int) -> bool:
	return slot >= 0 and slot < tags.size() and (_enabled & (1 << slot)) != 0

# A covered multiplayer page is still presented under the active dialog.
func input_allowed() -> bool:
	return _current() and (not is_multiplayer or _owner.entry_input_allowed())

func hint_text(hit: int) -> String:
	if hit < 0 or hit >= tags.size() or _available(hit) or not input_allowed(): return ""
	return _owner.entry_hint(tags[hit]) if is_multiplayer else _owner.UNAVAILABLE

func button_admitted(tag: String) -> bool:
	return presented and layout_ready and input_allowed() and _available(tags.find(tag))

func admit() -> String:
	if view <= 0 or not _current(): return "Stale CX " + kind + " admission"
	cancel_input()
	var panel: Variant = ClassDB.class_call_static(BACKEND, &"pre_main_bounds", view, tags.size())
	if not panel is Rect2: return str(panel)
	if not panel.is_finite() or not panel.has_area(): return "Missing CX " + kind + " panel bounds"
	_size = panel.size
	# Options adds its title and the client's runtime build label after its buttons.
	var captions := tags.size() + (2 if _options else 0)
	for slot in captions:
		var reference: Variant = ClassDB.class_call_static(BACKEND, &"pre_main_ref", view, slot)
		if not reference is int: return str(reference)
		var label: String
		if _options and slot == BUILD_NUMBER:
			label = "NWN · Native Alloy"
		elif not _options and not is_multiplayer and tags[slot] == TOOLS_TAG:
			label = "Client Tools"
		elif reference == -1:
			continue
		elif reference < 0:
			return "Invalid CX %s caption %d" % [kind, slot]
		else:
			label = _owner.text.raw({"strRef":reference})
		var error: String = ClassDB.class_call_static(BACKEND, &"pre_main_label", view, slot, label)
		if not error.is_empty(): return error
	admitted_revision = revision
	return ""

func sync() -> String:
	if not layout_ready or not _current(): return "Stale CX " + kind + " placement"
	var viewport := get_viewport().get_visible_rect().size
	_origin = ((viewport - _size).max(Vector2.ZERO) * 0.5).round()
	# The main and multiplayer panels have the logo above the buttons.
	# When they overflow, keep the bottom row on screen.
	if not _options and _size.y > viewport.y:
		_origin.y = viewport.y - _size.y
	return ClassDB.class_call_static(BACKEND, &"pre_main_place", view, roundi(_origin.x),
			roundi(viewport.y - _origin.y - _size.y), pressed, hover, _enabled)

func bounds(tag: String) -> Rect2:
	var slot := tags.size() if tag == kind else tags.find(tag)
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_main_bounds", view, slot)
	if not box is Rect2:
		_renderer._accept(str(box))
		return Rect2()
	return Rect2(_origin + box.position, box.size)

func pick(point: Vector2) -> int:
	if not presented or not layout_ready or not input_allowed(): return -1
	var root := get_window()
	var pixel: Vector2i = _renderer._pointer_pixel(point, root.get_final_transform(), root.size)
	if pixel.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"pre_main_pick", view, pixel.x, pixel.y)
	if hit is int: return hit
	_renderer._accept(str(hit))
	return -1

func has_pointer_capture() -> bool:
	return _captured >= 0

func cancel_input() -> void:
	_captured = -1
	pressed = -1
	hover = -1

func pointer(event: InputEventMouse, hit: int) -> bool:
	if not presented or not layout_ready or not input_allowed(): return false
	hover = hit if _available(hit) else -1
	if event is InputEventMouseMotion:
		pressed = _captured if hit == _captured else -1
		return has_pointer_capture() or hit >= 0
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: return hit >= 0
	if event.pressed:
		if has_pointer_capture(): return true
		if hover < 0: return hit >= 0
		_captured = hit
		pressed = hit
		button_sound_requested.emit()
		return true
	if not has_pointer_capture(): return false
	var target := _captured
	cancel_input()
	if hit == target and button_admitted(tags[target]): action_requested.emit(tags[target])
	return true

func _resized() -> void:
	cancel_input()
	presented = false

func dismiss() -> void:
	cancel_input()
	visible = false
	admitted_revision = -1
	presented = false

func snapshot() -> Dictionary:
	return {"kind":kind, "ready":layout_ready, "art_ready":art_ready(), "view":view,
		"revision":revision, "admitted_revision":admitted_revision, "presented":presented,
		"enabled":_enabled, "cx":true}

func close() -> void:
	_closed = true
	dismiss()
	_owner = null
	_renderer = null
