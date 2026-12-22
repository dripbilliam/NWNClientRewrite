extends "res://tools/alloy/cx_browser_dialog.gd"
## SERVER_CONNECT belongs to the join attempt, independent of the browser
## once the lobby publishes its connection. The pregame catalog outlives both.
const CONNECT := 12
const CANCEL := 1
const MESSAGE := 3
const TAGS := {"cancelbutton":CANCEL, "messagebox":MESSAGE, "server_connect":PANEL}

var _session
var _lobby
var _pregame
var _update_message := false
var _cancel_join := false
var catalog:
	get: return _pregame.catalog if is_instance_valid(_pregame) else null

func setup(session, pregame, renderer) -> void:
	_session = session
	_lobby = session.character_lobby
	_pregame = pregame
	configure(session.server_browser, renderer, CONNECT)
	button_sound_requested.connect(pregame.button_sound_requested.emit)

func art_ready() -> bool:
	return not _closed and is_inside_tree() and is_instance_valid(_renderer) and failure.is_empty() \
			and catalog != null and not _pregame.closed and _pregame.failure.is_empty()

func _attempt() -> Array:
	if _closed or not is_inside_tree() or _session != get_tree() or _session.closing \
			or not is_instance_valid(_lobby) or _session.character_lobby != _lobby or _lobby.connect_status != self \
			or not is_instance_valid(_session.render_menu) or _session.render_menu.pregame != _pregame \
			or not is_instance_valid(_pregame) or _pregame.closed or is_instance_valid(_session.world) \
			or _lobby.connection != _session.session_connection: return []
	var phase := str(_lobby.state.get("phase", "menu"))
	if phase in ["connecting", "resources", "resources-unavailable"] or (_lobby.selecting_character() and _lobby.native_catalog == null):
		if _session.session_connection == _session.cancelled_connection: return []
		return [_lobby.connection, phase, -1]
	# The browser sends Join before the first new connection snapshot.
	# The old lobby has no authority to cancel the requested connection.
	if phase in ["menu", "closed"] and is_instance_valid(_browser) and _session.server_browser == _browser \
			and _browser.wanted and _browser.join_handoff_pending and _browser.view_id >= 0 \
			and _browser.connection == _lobby.connection:
		# The service republishes a busy browser view for this same Join.
		if visible and scope[0] == _lobby.connection and scope[1] == phase and scope[2] >= 0:
			return scope if _browser.view_id >= scope[2] else []
		return [_lobby.connection, phase, _browser.view_id]
	return []

func _can_cancel() -> bool:
	return scope[2] < 0 and (_lobby.state.get("canCancelJoin", false) or \
			(_lobby.state.get("connected", false) and not _lobby.state.get("busy", false)))

func show_status() -> void:
	var attempt := _attempt()
	if attempt.is_empty():
		dismiss()
		return
	# Socket admission and server file checks share one connection and one
	# SERVER_CONNECT. A press from the preceding phase cannot carry over.
	if visible and scope[0] == attempt[0] and scope[1] == "connecting" and attempt[1] == "resources":
		cancel_input()
		presented = false
		scope = attempt
	if not visible or scope != attempt:
		dismiss()
		_begin(attempt)
		_focus = -1
	var waiting := not _can_cancel()
	var cancel_join := bool(_lobby.state.get("canCancelJoin", false))
	if pending != waiting or _cancel_join != cancel_join:
		presented = false
		set_pending(waiting)
		_cancel_join = cancel_join
	var line := "Connecting to server…"
	if scope[1] == "resources": line = _lobby.resource_status_text()
	if scope[1] in ["character-selection", "character-rejected"]: line = "Preparing character selection…"
	if scope[1] == "resources-unavailable":
		line = str(_lobby.state.get("error", ""))
		if line.is_empty(): line = "Required server content could not be loaded."
	if line != _message:
		_message = line
		_update_message = true

func _scope_current() -> bool:
	return visible and not scope.is_empty() and scope == _attempt() and pending == (not _can_cancel()) \
			and _cancel_join == _lobby.state.get("canCancelJoin", false)

func is_current() -> bool:
	return _scope_current() and art_ready()

func _initialize() -> String:
	if view <= 0 or not is_current() or admitted_revision == revision: return "Stale CX connection status admission"
	cancel_input()
	var extent: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, PANEL)
	if not extent is Rect2 or not extent.is_finite() or not extent.has_area(): return "Invalid CX connection status extent"
	_size = extent.size
	var ref: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_ref", view, CANCEL)
	if not ref is int or ref < 0: return "Missing CX connection Cancel reference"
	var caption: String = _pregame.text.raw({"strRef":ref})
	if caption.is_empty() or not _label(CANCEL, caption).is_empty(): return "Missing CX connection Cancel caption"
	if not _label(MESSAGE, _message).is_empty(): return "Cannot set CX connection status"
	_update_message = false
	admitted_revision = revision
	return ""

func sync() -> String:
	if _update_message:
		if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CX connection update"
		if not _label(MESSAGE, _message).is_empty(): return "Cannot update CX connection status"
		_update_message = false
	if scope[1] == "resources":
		var progress: Variant = _lobby.state.get("resourceProgress")
		var counted: bool = progress is Dictionary and progress.get("phase") == "server-content"
		var error: String = ClassDB.class_call_static(BACKEND, &"pre_resource_progress", view,
				int(progress.completed) if counted else 0, int(progress.total) if counted else 0)
		if not error.is_empty(): return error
	return super.sync()

func bounds(tag: String) -> Rect2:
	var slot: int = TAGS.get(tag.to_lower(), -1)
	if slot < 0 or not is_visible_in_tree(): return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"pre_browser_bounds", view, slot)
	if not box is Rect2:
		_fail("connection status bounds")
		return Rect2()
	return Rect2(_origin + box.position, box.size)

func _is_button(slot: int) -> bool:
	return slot == CANCEL

func _activate(slot: int) -> void:
	if slot == CANCEL and is_visible_in_tree(): escape()

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()

func escape() -> bool:
	# The session can receive Escape before the catalog or first draw.
	if not visible: return false
	if _scope_current() and not _blocked() and not _covered():
		dismiss()
		_session.request_disconnect(false)
	return true
