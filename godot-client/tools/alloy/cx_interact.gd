extends RefCounted

# One source per controlled-creature lifetime. InteractInput owns the key
# bindings and cycling state for the session, including an area load.
const BACKEND := &"NwnAlloy"
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Anchor = preload("res://systems/native_data/overhead_speech_anchor.gd")
const MODIFIERS := [KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META]

class Source extends "res://tools/alloy/cx_interact_data.gd":
	func window_key(name: String) -> int:
		var key := OS.find_keycode_from_string(name)
		return 0 if key == KEY_UNKNOWN else int(key)

	func window_key_name(code: int) -> String:
		return OS.get_keycode_string(code) if code > 0 and code != KEY_UNKNOWN else ""

var session
var ui
var generation := -1
var view := 0
var _source: Source
var _player := -1
var _lifetime: Array = []
var _failure := ""
var _last_view := 0
var _active := false
var _mouse_active := false
var _target_serial := 0
var _admission := 0
var _disclosures_changed := false
var _target_desktop
var mouse = preload("res://tools/alloy/cx_mouse_look.gd").new()

func mouse_input(event: InputEvent) -> bool:
	if not _mouse_active or not _current() or not _failure.is_empty(): return false
	if session._alloy_renderer.free_active(): return false
	return mouse.event_input(self, event)

# A gameplay prompt can outlive focus or precede this input owner. Give
# subsequent clicks their own identity without opening the prompt in CX
# again. A pending preview or deferred activation belongs to the old press.
func _resume_prompt() -> void:
	_admission = 0
	var live: bool = _current() and _target_desktop == ui.desktop and not _target_desktop.target.is_empty()
	if live or mouse.target_serial != 0: _target_serial += 1
	mouse.target_serial = _target_serial if live else 0

func release_mouse() -> void:
	# The window input node can survive a controlled-actor change. Discard
	# presses, double-click history and hover belonging to this mouse only.
	if _mouse_active and is_instance_valid(session.world_input) and session.world_input.alloy_mouse == mouse:
		session.world_input._clear_pointer_state()
	_resume_prompt()
	if _mouse_active and not session._alloy_renderer.free_active():
		_tab_clear(view, _target_serial, false)
		mouse.release(self)

func hide_pick(id: int) -> bool:
	if not _mouse_active or not _current() or not _failure.is_empty(): return true
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_hide", generation, view, id)
	if result is int: return result != 0
	_failure = str(result)
	return true

func inventory_target_current(id: int, source: Dictionary) -> bool:
	return _current() and not _source._interaction_scope().is_empty() \
			and _source._interaction_visible(source, id, int(source.get("objectType", 0)), Lifetime.token(source))

func suppress_dialog_camera(state: int) -> bool:
	if not _current(): return false
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_dialog_camera", generation, view, state)
	if result is int: return result != 0
	_failure = str(result)
	return true

func pointer_walk_allowed() -> bool:
	if not _mouse_active or not _current() or not _failure.is_empty(): return false
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_walk", generation, view)
	if result is int: return result != 0
	_failure = str(result)
	return false

func _current() -> bool:
	return _source != null and is_instance_valid(ui) and not ui.closed and is_instance_valid(ui.desktop) \
		and not ui.desktop.closed and _player == ui.controlled_id and _player == ui.desktop.actor_id \
		and generation == ui.desktop.generation and Lifetime.matches(ui.desktop.actor(), _lifetime)

func _target_changed(active: bool) -> void:
	if not active and mouse.target_serial == 0: return
	_target_serial += 1
	mouse.target_serial = _target_serial if active else 0
	_admission = 0
	if not active:
		_tab_clear.call_deferred(view, _target_serial, ui.get_window().has_focus())
	if active and _active and _current() and _target_desktop == ui.desktop:
		# Prompt creation can run in another CX callback. Do not enter the
		# native dispatcher until it has returned. Never reuse a new prompt.
		_admission = _target_serial
		_activate_target.call_deferred(view, _target_serial, ui.desktop.target)

func _owns_target(owner: int, serial: int, binding: Dictionary) -> bool:
	if owner != view or serial != _target_serial or not _active or not _failure.is_empty() or not _current() \
			or _target_desktop != ui.desktop or not is_same(binding, ui.desktop.target) \
			or not ui.desktop._target_input_current() or not ui.presentation_enabled or ui.gui_suspended \
			or _source._interaction_scope().is_empty() or not session.world.ready_for_control() \
			or session.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return false
	var order = ui.desktop.action_pointer_order()
	var lease = ui.desktop.script_pointer if int(binding.get("type", 0)) == 45 else ui.desktop
	return is_instance_valid(order) and order.has_pointer_owner(lease)

func _target_hover() -> Array[int]:
	var pointer = session.world_input
	if not is_instance_valid(pointer) or pointer.registry != ui.world_registry: return []
	var hovered := int(pointer.presented_hover)
	var object: Dictionary = ui.desktop.objects.get(hovered, {})
	if hovered <= 0 or hovered == Source.INTERACT_INVALID or pointer.last_hit.get("id") != hovered or not object.has("objectType") \
			or not _source._interaction_visible(object, hovered, int(object.objectType), Lifetime.token(object)):
		return [Source.INTERACT_INVALID, 0]
	return [hovered, int(object.objectType)]

func _activate_target(owner: int, serial: int, binding: Dictionary) -> void:
	if serial == 0 or _admission != serial: return
	_admission = 0
	if not _owns_target(owner, serial, binding): return
	var hover := _target_hover()
	if hover.is_empty(): return
	var result: Variant
	match session._alloy_renderer.area_clock_version:
		18:
			result = ClassDB.class_call_static(BACKEND, &"cx_mouse_activate",
					generation, owner, serial, hover[0], hover[1], ui.desktop.target_spell_id(), ui.desktop.target_allowed_pairs())
		16:
			result = ClassDB.class_call_static(BACKEND, &"cx_mouse_activate",
					generation, owner, serial, hover[0], ui.desktop.target_allowed_types())
		_:
			_failure = "Unrecognized CX targeting interface"
			return
	if not result is int:
		_failure = str(result)
		return
	if result != -1: _fire_target(owner, serial, binding, result)

# The action owner and CX service retire together. Re-read only through
# that exact owner; no retained target candidate or second lock here.
func tab_state() -> Array:
	if not _mouse_active or not _current() or not _failure.is_empty(): return []
	var state: Variant = ClassDB.class_call_static(BACKEND, &"cx_tab_state", generation, view)
	if state is Array: return state
	_failure = str(state)
	return []

func _click_input(epoch: int, owner: int, identity: Array, portrait: bool, ctrl: bool) -> Variant:
	match session._alloy_renderer.area_clock_version:
		18:
			return ClassDB.class_call_static(BACKEND, &"cx_tab_click", epoch, owner,
					identity[0], identity[1], identity[2], int(portrait), int(ctrl))
		16:
			return ClassDB.class_call_static(BACKEND, &"cx_tab_click", epoch, owner, identity[0])
	return "Unrecognized CX targeting interface"

func _offer_click(identity: Array, portrait: bool, ctrl: bool) -> bool:
	var used: Variant = _click_input(generation, view, identity, portrait, ctrl)
	if used is int: return used != 0
	_failure = str(used)
	return true

func tab_click(id: int, kind: int, source: Dictionary, ctrl: bool) -> bool:
	if not _mouse_active or not _current() or not _failure.is_empty(): return true
	if session._alloy_renderer.area_clock_version == 16: return _offer_click([id], false, ctrl)
	if not sync_target_owner().is_empty() or _source._interaction_scope().is_empty(): return true
	var identity := Anchor.witness(source)
	if identity.is_empty() or identity[0] != id or not _source._interaction_disclosed(
			ui.desktop.objects.get(id, {}), id, kind, Lifetime.token(source)): return true
	return _offer_click(identity, false, ctrl)

# A current member card can outlive a same-area model. Lend the card's
# actual disclosure and let CX decide whether the stock click should run.
func tab_portrait(panel, index: int, card: Control, identity: Array, ctrl: bool) -> bool:
	if not _mouse_active or not _current() or not sync_target_owner().is_empty() \
			or _source._interaction_scope().is_empty() or panel != ui.desktop.party \
			or panel.actor_id != _player or panel._alloy_card(index) != card or identity.size() != 3: return true
	var id: int = identity[0]
	if not ui.desktop.party_details.members.has(id) or ui.desktop._party_identity(id) != identity: return true
	return _offer_click(identity, true, ctrl)

func _source_retired(_scope: Dictionary, _witness: Array) -> void:
	# The disclosure signal precedes the desktop's record replacement.
	_disclosures_changed = true

func sync_target_owner() -> String:
	# When a reader precedes PostPresent, publish the current ownership
	# after replacement. CX validates the disclosure and any armed prompt.
	if _disclosures_changed and _mouse_active and _current():
		_disclosures_changed = false
		_tab_clear(view, _target_serial, ui.get_window().has_focus(), mouse.target_serial)
	return _failure

func _tab_input(owner: int, fields: PackedInt32Array) -> Variant:
	match session._alloy_renderer.area_clock_version:
		16:
			return ClassDB.class_call_static(BACKEND, &"cx_tab_key", generation, owner, fields)
		18:
			var hovered := Source.INTERACT_INVALID
			var kind := 0
			var spell := -1
			var pairs := PackedInt32Array()
			# Only an actual key release can borrow the current prompt again.
			if fields[0] != 0 and fields[1] == 0 and fields[8] > 0:
				var hover := _target_hover()
				if hover.is_empty():
					fields[8] = 0
				else:
					hovered = hover[0]
					kind = hover[1]
					spell = ui.desktop.target_spell_id()
					pairs = ui.desktop.target_allowed_pairs()
			return ClassDB.class_call_static(BACKEND, &"cx_tab_key", generation, owner, fields,
					int(ui.alloy_keyboard_mode(ui.get_viewport())), hovered, kind, spell, pairs)
		_:
			return "Unrecognized CX targeting interface"

func _tab_clear(owner: int, serial: int, focused: bool, prompt := 0) -> void:
	if not _mouse_active or not _current() or owner != view or not _failure.is_empty(): return
	if serial != _target_serial: return
	var result: Variant = _tab_input(owner, PackedInt32Array([0, 0, 0, 0, 0, int(focused), 1, KEY_TAB, prompt]))
	if not result is Array: _failure = str(result)

func tab_key(event: InputEventKey, enabled: bool) -> bool:
	if not _mouse_active or not _current() or not _failure.is_empty(): return false
	var code := int(event.physical_keycode) if event.physical_keycode else int(event.keycode)
	if code == 0: return false
	# A release in this event drain can precede deferred activation.
	# Leave presses (including Escape) free to withdraw the prompt.
	if not event.pressed and _admission != 0: _activate_target(view, _admission, ui.desktop.target)
	var focused: bool = ui.get_window().has_focus()
	var blocked: bool = not enabled or not _active or ui.chat.keyboard or ui.playing_options_active \
			or ui.modal_order.has_live_top() or session.camera_cutscene or session.snapshot_transition_waiting() \
			or not is_instance_valid(session.world_input) or not session.world_input.can_process() \
			or session._alloy_renderer.free_active()
	var owner := view
	var binding: Dictionary = ui.desktop.target
	var serial := int(mouse.target_serial)
	if serial != 0 and not _owns_target(owner, serial, binding): serial = 0
	var result: Variant = _tab_input(owner, PackedInt32Array([code, int(event.pressed), int(event.echo),
			int(code in MODIFIERS), int(event.shift_pressed), int(focused), int(blocked), KEY_TAB, serial]))
	if not result is Array:
		_failure = str(result)
		return true
	if result[1] != -1:
		_fire_target(owner, serial, binding, result[1])
	return bool(result[0])

func _fire_target(owner: int, serial: int, binding: Dictionary, forced: int) -> void:
	if not _owns_target(owner, serial, binding) or not ui.get_window().has_focus(): return
	if forced != 0:
		# CX validated this exact object in the synchronous callback. Use
		# the world hit coordinates accepted by the pending gameplay action.
		var facts: Dictionary = _source.target_object(forced)
		if facts.is_empty(): return
		var point: Vector3 = facts.position
		ui.desktop.world_click({"id":forced, "position":Vector3(point.x, point.z, -point.y)})
		return
	var pointer = session.world_input
	if not is_instance_valid(pointer) or pointer.registry != ui.world_registry: return
	var pick: Dictionary = pointer.alloy_target_click()
	if pick.has("hit") and _owns_target(owner, serial, binding):
		ui.desktop.world_click(pick.hit)

func retire() -> String:
	if _source != null and is_instance_valid(session) and is_instance_valid(session._alloy_renderer):
		session._alloy_renderer.release_photo_view(generation, view, _player)
	release_mouse()
	_active = false
	_mouse_active = false
	if is_instance_valid(_target_desktop) and _target_desktop.target_changed.is_connected(_target_changed):
		_target_desktop.target_changed.disconnect(_target_changed)
	if is_instance_valid(ui) and ui.speech_source_retired.is_connected(_source_retired):
		ui.speech_source_retired.disconnect(_source_retired)
	_target_desktop = null
	mouse.target_serial = 0
	_admission = 0
	_disclosures_changed = false
	if _source != null:
		var error: String = ClassDB.class_call_static(BACKEND, &"cx_interact_end", generation, view)
		if not error.is_empty(): return error
		_source = null
		view = 0
		generation = -1
		_player = -1
		_lifetime = []
	return _failure

func close() -> String:
	var error := retire()
	if _last_view != 0 and _source == null:
		var issue: String = ClassDB.class_call_static(BACKEND, &"cx_interact_close", _last_view)
		if not issue.is_empty(): return issue
		_last_view = 0
	return error

func suspend(epoch: int, world) -> String:
	# Hiding the HUD leaves the world live. Keep the same mouse admission
	# and let CX gate action capture and free camera independently of Interact.
	if is_instance_valid(world) and is_instance_valid(ui) and ui.gui_suspended and ui.presentation_admitted \
			and not ui.playing_options_active and is_instance_valid(ui.desktop) and ui.controlled_id == world.controlled_id \
			and world.ready_for_control() and world.desired.has(world.controlled_id):
		return sync(epoch, false)
	release_mouse()
	_active = false
	_mouse_active = false
	if not _current() or epoch != generation or not is_instance_valid(world) \
			or _player != world.controlled_id or not world.desired.has(_player):
		return retire()
	return _failure

func sync(epoch: int, visible := true) -> String:
	if not _failure.is_empty(): return _failure
	if _source != null and (generation != epoch or not _current() or _target_desktop != ui.desktop):
		var error := retire()
		if not error.is_empty(): return error
	if _source == null:
		var actor: Dictionary = ui.desktop.actor()
		if actor.is_empty() or ui.desktop.actor_id != ui.controlled_id or ui.desktop.generation != epoch: return ""
		var source := Source.new()
		source.ui = ui
		source.session = session
		var id := source.get_instance_id()
		var error: String = ClassDB.class_call_static(BACKEND, &"cx_interact_begin", epoch, id, source,
				ui.controlled_id, PackedInt32Array(MODIFIERS))
		if not error.is_empty(): return error
		view = id
		generation = epoch
		_source = source
		_player = ui.controlled_id
		_lifetime = Lifetime.token(actor)
		_last_view = id
		_target_desktop = ui.desktop
		_target_desktop.target_changed.connect(_target_changed)
		_resume_prompt()
		ui.speech_source_retired.connect(_source_retired)
	_active = visible
	_mouse_active = true
	if not session._alloy_renderer.free_active(): mouse.sync(self)
	return _failure

func player_input(connection: int, message: Dictionary) -> void:
	if not _current() or not _failure.is_empty() or session.session_connection != connection \
			or message.get("generation") != generation or message.get("actorId") != _player \
			or message.get("areaId") != ui.desktop.area_id or _source._interaction_scope().is_empty() \
			or message.get("lifetime") != ui.desktop.actor().get("clientKnownLifetime"): return
	var bytes := Marshalls.base64_to_raw(message.data)
	_failure = ClassDB.class_call_static(BACKEND, &"cx_mouse_request", generation, view, bytes)

func release(code: int) -> void:
	if _last_view == 0 or code == 0 or not _failure.is_empty(): return
	_failure = ClassDB.class_call_static(BACKEND, &"cx_interact_up", code)

func press(code: int, repeated: bool) -> bool:
	if not _mouse_active or not _current() or code == 0 or not _failure.is_empty(): return false
	var input = session.world_input
	if not sync_target_owner().is_empty(): return true
	var gameplay: bool = (ui.presentation_enabled or ui.gui_suspended) and is_instance_valid(input) and input.can_process() \
			and not ui.key_bindings.bindings_suspended() and not session.options_capture_active() \
			and session.enhancement_actor_input_allowed()
	var modal: bool = ui.modal_order.has_live_top() or not ui.presentation_admitted
	var source := _source
	var taken: Variant = ClassDB.class_call_static(BACKEND, &"cx_interact_key", generation, view,
			code, 1, int(repeated), int(gameplay), int(ui.get_window().has_focus()),
			int(ui.alloy_keyboard_mode(ui.get_viewport())), int(modal))
	if taken is int and source == _source and _current(): source.finish_press()
	source.release_press()
	if taken is int: return taken != 0
	_failure = str(taken)
	return true
