extends "res://tools/alloy/cx_edit_popup.gd"
## DM Creator uses the installed UTIL_EDITPOPUP. The desktop retains the
## server grant and only arms placement after the modal has retired.
signal accepted(request_id: int, object_type: int, value: String)

const PROMPTS := {12:6630, 15:6631}
var _surface: Control

func setup(root: Control, gameplay) -> void:
	_surface = root
	_ui = gameplay
	hide()
	modal_lease.configure(self, _ui.modal_order, _ui.modal_surfaces, root.get_parent())
	modal_lease.bind_input(self)
	modal_lease.admission_changed.connect(_admission_changed)
	finished.connect(_confirmed)

func _owns_request(ticket: Array) -> bool:
	if ticket.size() != 5 or _closed or not is_instance_valid(_ui) or _ui.closed: return false
	var creator = _ui.desktop.dm_creator
	return is_instance_valid(creator) and creator.serial == ticket[3] and creator.same_owner() \
			and creator.scope == ticket.slice(0, 3) and PROMPTS.has(ticket[4])

func _current() -> bool:
	return wanted and _owns_request(_ticket)

func _scope_generation() -> int:
	return _ticket[0]

func _publish(generation: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"dm_popup_open", generation, _publication,
			_ticket[2], _ticket[4], serial)

func _activate() -> void:
	modal_lease.activate(_ticket, "other", func(_old): dismiss())
	if not modal_lease.active or not modal_lease.admits():
		dismiss()
		return
	_surface.mouse_filter = Control.MOUSE_FILTER_STOP

func _admission_changed(admitted: bool) -> void:
	super._admission_changed(admitted)
	if is_instance_valid(_surface):
		_surface.mouse_filter = Control.MOUSE_FILTER_STOP if admitted and active() else Control.MOUSE_FILTER_IGNORE

func open(scope: Array, request_id: int, object_type: int) -> void:
	var ticket := scope + [request_id, object_type]
	if wanted or not _owns_request(ticket) or not _ui.desktop.dm_creator_input_allowed(): return
	open_stage("", PROMPTS[object_type], ticket)
	if wanted: _ui.desktop.dm_creator.hide()

func active() -> bool:
	return _admitted()

func pause_input() -> void:
	if is_instance_valid(_surface): _surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	super.pause_input()

func dismiss() -> void:
	var creator = _ui.desktop.dm_creator if wanted and _current() else null
	super.dismiss()
	if is_instance_valid(creator) and creator.same_owner(): creator.show()

func _confirmed(ok: bool, value: String, ticket: Array) -> void:
	if not ok or not _owns_request(ticket) or (ticket[4] == 15 and value.is_empty()): return
	accepted.emit(ticket[3], ticket[4], value)

func release(generation: int) -> String:
	dismiss()
	return _retire(generation)
