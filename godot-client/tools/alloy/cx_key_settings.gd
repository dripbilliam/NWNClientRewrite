extends "res://tools/alloy/cx_options_child.gd"
## Stock game key mapping. The Keymap service owns edits. The installed GUI,
## model hooks, clipped rows, text slots and all hits belong to CX.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const CLOSE := 4
const CANCEL := 5
const DEFAULTS := 6
const EXIT := 7
const NOTICE := 9
var bindings
var page := 0
var _edited := false
var _selected := {}
var _parent_view := -1

func configure(parent, text, service, path: String, pregame := false) -> void:
	_pregame = pregame
	_configure_page(parent, text, path, "key-settings", &"keys_bounds", &"keys_pick", &"keys_close", &"keys_rail")
	bindings = service
	bindings.edited.connect(_change)
	bindings.cancel_requested.connect(finish_page)

func art_ready() -> bool:
	# Artwork is acquired by CX on admission, with errors reported by sync.
	return not _closed and is_instance_valid(bindings) and bindings.bindings_ready and not bindings.closed

func _pregame_scope(value: Array) -> bool:
	return is_instance_valid(menu) and not menu.closed and menu.wanted and menu.is_visible_in_tree() \
		and menu.page == "keys" and menu.keys == self and value == menu.scope() \
		and is_instance_valid(menu.options) and menu.options.view > 0

func _current() -> bool:
	if _pregame and (not _pregame_scope(scope) or menu.options.view != _parent_view): return false
	return bindings.valid_transaction(ticket)

func is_visible_in_tree() -> bool:
	return is_inside_tree() and _admitted()

func _focus(admitted: bool) -> void:
	if admitted or not visible: return
	super(admitted)
	stop_capture()

func stop_capture() -> void:
	if visible and bindings.valid_transaction(ticket) and bindings.capturing:
		bindings.stop_capture()
		_change()

func _change() -> void:
	_edited = true

func show_page(value: Array) -> void:
	if not art_ready() or bindings.blocked() or (not _pregame_scope(value) if _pregame else value != menu.native_scope):
		finished.emit()
		return
	if _pregame: _parent_view = menu.options.view
	scope = value.duplicate()
	ticket = bindings.begin()
	visible = true
	_selected.clear()
	_select_page(0)
	modal_lease.activate(scope)

func _select_page(index: int) -> void:
	cancel_input()
	bindings.stop_capture()
	page = index
	rows = bindings.settings_rows(page, _text)
	_requested = 0
	presented = false
	_new_page = true
	_change()

func sync_pregame(parent_view: int) -> String:
	if not _pregame: return "Controls does not belong to the pregame menu"
	if not visible: return release()
	if _parent_view != parent_view or not _current(): return "Stale pregame Controls transaction"
	var issue: String
	if view >= 0 and _model_ticket != ticket:
		issue = release()
		if not issue.is_empty(): return issue
	if view < 0:
		issue = _open_pregame(parent_view, &"pre_keys_open")
		if issue.is_empty(): issue = _captions(parent_view)
		if not issue.is_empty():
			var cleanup := release()
			return issue if cleanup.is_empty() else issue + " " + cleanup
	if generation != parent_view: return "Stale pregame Controls view"
	return _display()

func _create(epoch: int, player: int) -> String:
	var issue := _open(epoch, player, &"keys_open")
	return _captions(epoch) if issue.is_empty() else issue

func _captions(epoch: int) -> String:
	var issue: String
	for slot in [0, 1, 2, 3, CLOSE, CANCEL, DEFAULTS, TITLE]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"keys_ref", epoch, view, slot)
		if not ref is int or ref < 0: return "Missing Controls caption " + str(ref)
		issue = ClassDB.class_call_static(BACKEND, &"keys_label", epoch, view, slot, _text.raw({"strRef":ref}))
		if not issue.is_empty(): return issue
	place()
	return ""

func _publish_rows() -> String:
	var issue: String
	if _new_page:
		issue = ClassDB.class_call_static(BACKEND, &"keys_page", generation, view, page, rows.size())
		if not issue.is_empty(): return issue
	var advisories: Dictionary = bindings.enhancement_advisory_rows(bindings.pending)
	for i in rows.size():
		var row: Dictionary = rows[i]
		var flags := 1
		var caption := ""
		if row.kind != "heading":
			var state: Dictionary = bindings.settings_entry(row.kind, row.index, _text, advisories)
			flags = (2 if state.disabled else 0) | (4 if state.capturing else 0) | (8 if state.conflict else 0)
			caption = state.binding
			row.tooltip = state.tooltip
			row.disabled = state.disabled
		issue = ClassDB.class_call_static(BACKEND, &"keys_row", generation, view, i, flags, row.text, caption)
		if not issue.is_empty(): return issue
	issue = ClassDB.class_call_static(BACKEND, &"keys_label", generation, view, NOTICE, bindings.failure)
	if not issue.is_empty(): return issue
	_new_page = false
	_edited = false
	return ""

func _display() -> String:
	var issue: String
	if _edited:
		issue = _publish_rows()
		if not issue.is_empty(): return issue
	var bottom := roundi(get_viewport().get_visible_rect().size.y - _origin.y - _size.y)
	var metrics: Variant = ClassDB.class_call_static(BACKEND, &"keys_window", generation, view,
			roundi(_origin.x), bottom, _requested, _selected.get(page, -1), _pressed, _hover, _size_time)
	return _place_rail(metrics)

func _enabled(hit: int) -> bool:
	if hit >= FIRST and hit - FIRST < rows.size():
		return not rows[hit - FIRST].get("disabled", true)
	if hit == UP: return top > 0
	if hit == DOWN: return top < _limit
	return (hit >= 0 and hit <= TITLE) or hit in [THUMB, TRACK]

func _secondary(slot: int) -> void:
	var row: Dictionary = rows[slot - FIRST]
	if row.kind == "hotbar": bindings.unbind(row.kind, row.index, ticket)

func _activate(slot: int) -> void:
	match slot:
		0, 1, 2, 3: _select_page(slot)
		DEFAULTS:
			_selected.clear()
			bindings.defaults(ticket)
			_select_page(page)
		CANCEL: finish_page(false)
		CLOSE, EXIT: finish_page(true)
		_:
			if slot >= FIRST:
				var row: Dictionary = rows[slot - FIRST]
				if bindings.start_capture(row.kind, row.index, ticket):
					_selected[page] = slot

func hint_text(hit: int) -> String:
	if not _admitted() or _held >= 0 or hit < FIRST or hit - FIRST >= rows.size(): return ""
	return rows[hit - FIRST].get("tooltip", "")

func tooltip() -> Dictionary:
	var hint := hint_text(_hover)
	if hint.is_empty(): return {}
	var text := Encoding.encode(hint, 0, true, true)
	if not text.ready:
		menu.alloy_renderer._accept(text.reason)
		return {}
	return {"point":_point, "below":true, "model":"bindings", "primary":text.bytes,
		"secondary":PackedByteArray()}

func finish_page(commit := false) -> void:
	if _closed or not visible: return
	if commit:
		if not _admitted(): return
		if not bindings.commit(ticket):
			_change()
			return
	elif is_instance_valid(bindings) and bindings.valid_transaction(ticket):
		bindings.retire()
	if _held == TITLE: _save_position()
	cancel_input()
	presented = false
	visible = false
	modal_lease.retire()
	ticket = -1
	_parent_view = -1
	rows.clear()
	scope.clear()
	finished.emit()

func retire_scope() -> void:
	finish_page(false)
	modal_lease.retire()

func snapshot() -> Dictionary:
	var state: Dictionary = bindings.snapshot() if is_instance_valid(bindings) else {}
	state.merge({"cx":true, "page":page, "visible":visible, "presented":presented, "view":view,
		"parent_view":_parent_view, "rows":rows.size(), "art_ready":is_visible_in_tree()})
	return state

func close() -> void:
	if _closed: return
	_close_page()
	if is_instance_valid(bindings):
		if bindings.edited.is_connected(_change): bindings.edited.disconnect(_change)
		if bindings.cancel_requested.is_connected(finish_page): bindings.cancel_requested.disconnect(finish_page)
