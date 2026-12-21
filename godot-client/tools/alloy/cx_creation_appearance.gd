extends "res://tools/alloy/cx_creation_choice.gd"
## CG_APPEARANCE edits a private copy until its draft owner accepts the result.
## Only the active, validated outfit can admit a character to the CX viewer.
signal finished(accepted: bool, value: Dictionary, ticket: Array)
signal preview_changed(value: Dictionary, ticket: Array)

const APPEARANCE := 33
const FRAME := 11
const VIEWER := 12
const STATUS := 13
const FIRST_CONTROL := 16
const SWATCH := 24
const BOARD := 28
const TAGS := ["okbutton", "cancelbutton", "title", "modelviewer", "bodybutton", "headbutton",
	"tattoobutton", "clothingbutton", "skinbutton", "hairbutton", "tattoocolbutton", "cg_appearance",
	"viewer", "status", "", "", "body_left", "body_right", "head_left", "head_right",
	"tattoo_left", "tattoo_right", "clothes_left", "clothes_right", "skin", "hair", "tattoo1", "tattoo2", "board"]
const State = preload("res://systems/native_data/creation_appearance_state.gd")
const Appearance = preload("res://systems/native_data/creature_appearance.gd")
const Animations = preload("res://systems/native_data/animation_lookup.gd")

var preview_revision := 0
var yaw := 180.0
var pitch := -70.0
var zoom := 1.0
var auto_rotate := true
var palette_kind: String:
	get: return TAGS[_board] if _board >= 0 else ""

var _board := -1
var _board_presented := false
var _active_preview := false
var _request_preview := false
var _awaiting_outfit := false
var _animation := ""
var _status := ""
var _status_dirty := true
var _generation := -1

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, APPEARANCE, "appearance", false)
	catalog = creator.ui.catalog

func _catalog_current() -> bool:
	return is_instance_valid(catalog) and _front.main.catalog == catalog

func _owns_child() -> bool:
	var tail = _creator.tail
	return is_instance_valid(tail) and tail.appearance == self and tail.front == _front \
			and _front.child in ["customizebutton", "appearance"] and tail.current() \
			and tail.stage in ["preparing", "appearance"] and tail.ticket == scope and tail.generation == _generation

func set_context(value: Dictionary, ticket: Array) -> void:
	if _closed: return
	dismiss()
	scope = ticket.duplicate()
	_generation = _creator.tail.generation
	state.reset(value)
	yaw = 180.0
	pitch = -70.0
	zoom = 1.0
	auto_rotate = true
	set_status("")

func set_status(message: String) -> void:
	if message == _status: return
	_status = message
	_status_dirty = true

func dismiss() -> void:
	super.dismiss()
	_active_preview = false
	_request_preview = false
	_awaiting_outfit = false
	_animation = ""

func cancel_input() -> void:
	_board = -1
	_board_presented = false
	super.cancel_input()

func bounds(tag: String) -> Rect2:
	return slot_bounds(TAGS.find(tag.to_lower())) if not tag.is_empty() else Rect2()

func _caption_slots() -> Array:
	return [0, 1, 2, 4, 5, 6, 7, 8, 9, 10]

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CG_APPEARANCE admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, FRAME)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Missing CG_APPEARANCE extent"
	_size = extent.size
	var issue := _labels(true)
	if not issue.is_empty(): return issue
	_status_dirty = true
	_active_preview = false
	_request_preview = _creator.tail.stage == "appearance"
	admitted_revision = revision
	return ""

func _is_button(slot: int) -> bool:
	if slot == 1: return true
	if not _active_preview: return false
	if slot == 0 or slot == VIEWER: return true
	return slot >= FIRST_CONTROL and slot < BOARD and state.can_choose(TAGS[slot])

func _enabled() -> int:
	var mask := 1 << 1
	if _active_preview:
		mask |= 1 | (1 << VIEWER)
		for slot in range(FIRST_CONTROL, BOARD):
			if _is_button(slot): mask |= 1 << slot
	return mask

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CG_APPEARANCE placement"
	if _request_preview:
		_request_preview = false
		_active_preview = false
		_awaiting_outfit = true
		preview_changed.emit(state.snapshot(), scope.duplicate())
		_awaiting_outfit = false
		if not _active_preview: return _status if not _status.is_empty() else "Missing validated CG_APPEARANCE outfit"
	if _status_dirty:
		var issue := _label(STATUS, _status)
		if not issue.is_empty(): return issue
		_status_dirty = false
	var placement := place_choice(_enabled())
	if not placement.is_empty() or not _active_preview: return placement
	return ClassDB.class_call_static(BACKEND, &"pre_appearance_pose", view, preview_revision, yaw, pitch, zoom, _animation)

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	var data: Dictionary = state.value
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_appearance_place", view, x, y, pressed, hover,
			mask, _board, int(data.get("skin", -1)), int(data.get("hair", -1)),
			int(data.get("tattoo1", -1)), int(data.get("tattoo2", -1)))
	_board_presented = issue.is_empty() and _board >= 0
	return issue

# The callback from the tail is synchronous. It revalidates the selected UTI
# before the original model names and palette rows enter this view.
func present_preview(race_id: int, appearance_id: int, value: Dictionary, document: Dictionary,
		value_ticket: Array) -> String:
	if not _awaiting_outfit or not is_current() or scope != value_ticket or _creator.tail.stage != "appearance" \
			or view <= 0 or admitted_revision != revision: return "Retired CG_APPEARANCE outfit"
	_awaiting_outfit = false
	var draft: Dictionary = _creator.rules.draft
	var selected: Dictionary = state.snapshot()
	selected.gender = int(draft.gender)
	if value != selected or race_id != int(draft.raceId) or appearance_id != int(_creator.tail.prepared.provenance.appearanceId):
		return "Changed CG_APPEARANCE outfit"
	var tables: Dictionary = _creator.rules.tables
	var source := State.preview_facts(race_id, appearance_id, value, document)
	var planner := Appearance.new()
	var body := planner.plan(source, tables, false, true)
	if body.is_empty(): return planner.failure
	var lookup := Animations.new()
	var context := lookup.context(source, tables)
	if context.is_empty(): return lookup.failure
	_animation = lookup.name_for(source.replicated.animation, context)
	if not lookup.failure.is_empty(): return lookup.failure
	var pieces := Appearance.body_pieces(body, true)
	preview_revision += 1
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_appearance_begin", view, preview_revision)
	if not issue.is_empty(): return issue
	for index in pieces.size():
		var piece: Dictionary = pieces[index]
		var model := Appearance.available_model(piece, catalog, true)
		if model.is_empty(): return "Missing character creation model " + str(piece.model)
		Appearance.select_bitmap(piece, catalog)
		issue = ClassDB.class_call_static(BACKEND, &"pre_appearance_piece", view, preview_revision, model,
				piece.anchor, 1.0, int(piece.follow), piece.bitmap, int(piece.is_plt), str(piece.get("reflectionMap", "")),
				-1 if index == 0 else 0, int(piece.get("graft", false)), PackedInt32Array(piece.plt_rows))
		if not issue.is_empty(): return issue
	_active_preview = true
	return ""

func _process(delta: float) -> void:
	if not available():
		cancel_input()
		return
	if auto_rotate and _active_preview: yaw = wrapf(yaw + rad_to_deg(delta * 0.35), 0.0, 360.0)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot == 0 or slot == 1:
		_finish(slot == 0)
	elif slot >= SWATCH:
		_board = slot
		_press_scope = _lease()
	elif slot >= FIRST_CONTROL:
		var tag: String = TAGS[slot]
		if state.step(tag.get_slice("_", 0), -1 if tag.ends_with("_left") else 1):
			_request_preview = true
		elif not state.failure.is_empty():
			set_status(state.failure)

func _finish(accepted: bool) -> void:
	var value: Dictionary = state.snapshot()
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, value, ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	if not is_current(): return false
	if not _blocked() and not _covered(): _finish(false)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	if not _press_scope.is_empty() and _press_scope != _lease():
		cancel_input()
		return
	if _board >= 0:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			_release_color(event.position, hit)
		return
	if _held == VIEWER:
		if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			yaw = wrapf(yaw + rad_to_deg(event.relative.x * 0.012), 0.0, 360.0)
			auto_rotate = false
		elif event is InputEventMouseMotion or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed):
			cancel_input()
		return
	if hit == VIEWER and _held < 0 and _active_preview and event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_held = VIEWER
			_press_scope = _lease()
			return
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			zoom = clampf(zoom * (0.9 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.1), 0.4, 2.5)
			return
	super._pointer_hit(event, hit)

func _release_color(point: Vector2, hit: int) -> void:
	var kind := palette_kind
	var choose := _board_presented and hit == BOARD and _press_scope == _lease()
	cancel_input()
	if not choose: return
	var pixel := _pixel(point)
	var offset: Variant = ClassDB.class_call_static(BACKEND, &"pre_appearance_color", view, pixel.x, pixel.y)
	if not offset is Vector2 or not offset.is_finite():
		_fail("CG_APPEARANCE palette selection")
		return
	var index: Variant = State.palette_index(offset)
	if index != null and state.color(kind, int(index)): _request_preview = true
