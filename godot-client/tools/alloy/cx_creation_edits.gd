@abstract
extends "res://tools/alloy/cx_creation_choice.gd"
## An allocation changes the draft serial synchronously. Renew the press
## only for the matching arrow's own result on the same admitted view.
signal action_requested(operation: String, id: int, ticket: Array)
signal finished(accepted: bool, ticket: Array)

var model: Dictionary = {}
var can_recommend := true
var cost := ""
var repeat_clock := Repeat.new()
var repeat_slot := -1
var _editing := false
var _values_dirty := true

func bind_edits(value: Dictionary, recommended: bool, active_text, ticket: Array) -> void:
	dismiss()
	scope = ticket.duplicate()
	model = value
	can_recommend = recommended
	data_text = active_text
	help_prefix = ""
	cost = ""
	_values_dirty = true

func update_model(value: Dictionary) -> void:
	if not is_current(): return
	model = value
	_values_dirty = true
	if _editing and repeat_slot >= 0 and _held == repeat_slot and available():
		_press_scope = _lease()
	else:
		cancel_input()

func _help_changed() -> void:
	if repeat_slot < 0: super._help_changed()

@abstract func _arrow(slot: int) -> void

func _pointer_hit(event: InputEventMouse, hit: int) -> void:
	var was_idle := _held < 0
	super._pointer_hit(event, hit)
	if was_idle and hit >= 0 and _held == hit: _arrow(hit)

func edit_arrow(slot: int, up: bool, id: int) -> bool:
	if not available() or slot != _held or _press_scope != _lease():
		cancel_input()
		return false
	if repeat_slot < 0:
		repeat_slot = slot
		repeat_clock.begin()
	var identity := scope.duplicate()
	var admission := revision
	_editing = true
	action_requested.emit("up" if up else "down", id, identity)
	_editing = false
	if not available() or revision != admission or scope != identity or repeat_slot != slot: return false
	if _press_scope == _lease(): return true
	cancel_input()
	return false

func cancel_input() -> void:
	repeat_slot = -1
	repeat_clock.stop()
	super.cancel_input()

func _process(delta: float) -> void:
	super._process(delta)
	if repeat_slot < 0: return
	if not available() or _held != repeat_slot or not _is_button(repeat_slot) or _press_scope != _lease():
		cancel_input()
		return
	if repeat_clock.tick(roundi(delta * 1000000.0), pick(_point) == repeat_slot): _arrow(repeat_slot)

func complete(accepted: bool) -> void:
	if not available() or (accepted and not _is_button(0)): return
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	if not is_current() or _covered(): return false
	if available(): complete(false)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()

func close() -> void:
	super.close()
	model = {}
	help_prefix = ""
