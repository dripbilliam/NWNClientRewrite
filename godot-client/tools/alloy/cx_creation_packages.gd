extends "res://tools/alloy/cx_creation_choice_list.gd"
## CG_PACKAGE keeps its ticket while the creator prepares the selected
## package. Only Cancel may end that pending operation from this panel.
signal finished(operation: String, package_id: int, ticket: Array)

const PACKAGES := 23
const TAGS := ["okbutton", "cancelbutton", "recommendbutton", "configurepckg", "title",
		"helptitle", "helpbody", "classlistbox", "cg_package"]
const State = preload("res://systems/native_data/creation_package_state.gd")

var busy := false
var operation_status: String:
	get: return help_prefix

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, PACKAGES, "packages")

func set_context(value: Dictionary, recommended: bool, active_text, ticket: Array) -> void:
	if _closed: return
	bind_list(recommended, active_text, ticket)
	state.reset(value)

func _phase_current() -> bool:
	return super._phase_current() or (busy and _creator.phase == "package-preparing" and _front.packages_applying)

func dismiss() -> void:
	super.dismiss()
	busy = false
	help_prefix = ""

func set_busy(value: bool) -> void:
	if not is_current(): return
	retire_input()
	busy = value

func set_operation_status(message: String) -> void:
	if not is_current() or operation_status == message: return
	help_prefix = message
	_shown_help.clear()

func _help_sources() -> Array:
	return [-1, -1] if not operation_status.is_empty() else super._help_sources()

func _help_changed() -> void:
	# Another progress message does not replace the pending Cancel action.
	if not busy: super._help_changed()

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_browser_place", view, x, y, pressed, hover, -1, mask, int(busy))

func bounds(tag: String) -> Rect2:
	return list_bounds(tag, "package:", TAGS)

func _is_button(slot: int) -> bool:
	if busy: return slot == 1
	if slot == 0: return state.can_accept()
	return slot == 3 or super._is_button(slot)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot == 1:
		complete("cancel")
		return
	if slot != 4: set_operation_status("")
	match slot:
		0: complete("automatic")
		3: complete("configure")
		_: select_entry(slot)

func complete(operation: String) -> void:
	if not available(): return
	var selected: int = state.configure_package() if operation == "configure" else state.selected_package()
	if operation == "cancel":
		var ticket := release_ticket()
		if ticket.is_empty(): return
		finished.emit(operation, selected, ticket)
		if not visible and scope == ticket: scope = []
		return
	if busy or operation not in ["configure", "automatic"]: return
	if operation == "automatic" and not state.can_accept(): return
	set_busy(true)
	finished.emit(operation, selected, scope.duplicate())
