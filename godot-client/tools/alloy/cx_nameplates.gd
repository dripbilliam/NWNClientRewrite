extends RefCounted

# Live game inputs for NameplateService. CX owns plate membership, text,
# expiry, projection and interaction. Keep only the current feedback events
# and their disclosure witnesses between the input and frame boundaries.
const BACKEND := &"NwnAlloy"
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Objects = preload("res://tools/alloy/cx_plate_objects.gd")
const Speech = preload("res://tools/alloy/cx_plate_speech.gd")
const Anchor = preload("res://systems/native_data/overhead_speech_anchor.gd")
const Caption = preload("res://systems/native_data/nameplate_state.gd")
const Scope = preload("res://systems/native_data/overhead_speech_scope.gd")

var mouseover_feedback_enabled := true
var _ui
var _world
var _speech := Speech.new()
# Events received since the last publication of the camera and object facts.
# The CX table is the only owner after submission.
var _combat: Array[Dictionary] = []
signal combat_received(scope: Array, witness: Array, line: PackedByteArray, font: String, colour: Vector3)
var _scope: Array = []
var _revision := -1
var _languages := {}
var _native_sources := false
var _live := false
var _withdrawals: Array[Array] = []
var _held := false
var _pointer: Array = []
var _lock_mouse: Array = []
var _lock_view := 0
var _tab: Dictionary = {}
# A feedback writer notifies CX once. Polling its Plated flag on a later
# frame must not bank a second candidate or acquire another portrait.
var _pending_sweep: Array[int] = []
var _pending_pointer := false
var _pending_lock_mouse := false
var _speakers: Dictionary = {}
var _failure := ""

func setup(ui) -> void:
	_ui = ui
	_native_sources = ClassDB.class_exists(BACKEND) and ClassDB.class_has_method(BACKEND, &"cx_plate_bands")
	ui.speech_received.connect(_receive)
	ui.quick_chat_received.connect(_quick_chat)
	ui.speech_source_retired.connect(_withdraw)
	if is_instance_valid(ui.key_bindings) and ClassDB.class_exists(BACKEND) and ClassDB.class_has_method(BACKEND, &"cx_plate_hilite"):
		ui.key_bindings.area_highlight_applied.connect(_highlight)

func close() -> void:
	if is_instance_valid(_ui):
		_ui.speech_received.disconnect(_receive)
		_ui.quick_chat_received.disconnect(_quick_chat)
		_ui.speech_source_retired.disconnect(_withdraw)
		if is_instance_valid(_ui.key_bindings) and _ui.key_bindings.area_highlight_applied.is_connected(_highlight):
			_ui.key_bindings.area_highlight_applied.disconnect(_highlight)
	_ui = null
	_world = null
	_speech.clear()
	_enter([])

func _enter(scope: Array) -> void:
	if _scope == scope: return
	_scope = scope
	_live = false
	_revision = -1
	_languages.clear()
	_withdrawals.clear()
	_speakers.clear()
	_combat.clear()
	_tab.clear()
	_pointer = []
	_lock_mouse = []
	_lock_view = 0
	_pending_sweep.clear()
	_pending_pointer = false
	_pending_lock_mouse = false
	_held = false

static func _identity(current: Dictionary) -> Array:
	var info := Scope.context(current.get("connection"), current.get("generation"), current.get("areaId"))
	return [info.connection, info.generation, info.areaId] if info.ready else []

func _receive(current: Dictionary, receipt: Dictionary) -> void:
	if _failure.is_empty(): _failure = _speech.receive(current, receipt)

func _quick_chat(current: Dictionary, metadata: Dictionary, body: String, raw: PackedByteArray) -> void:
	if _failure.is_empty(): _failure = _speech.quick_chat(current, metadata, body, raw)

func _highlight(enabled: bool) -> void:
	if _failure.is_empty(): _failure = _speech.highlight(_ui.overhead_context(), enabled)

func _submit_highlight(enabled: bool) -> String:
	return ClassDB.class_call_static(BACKEND, &"cx_plate_hilite", _scope[1], int(enabled))

func _withdraw(current: Dictionary, witness: Array) -> void:
	_speech.withdraw(current, witness)
	if _scope.is_empty() or _identity(current) != _scope or witness.size() != 3: return
	var id: int = witness[0]
	for index in range(_combat.size() - 1, -1, -1):
		if _combat[index].witness == witness: _combat.remove_at(index)
	if _tab.get(id) == witness:
		_tab.erase(id)
		_pending_sweep.erase(id)
	if _pointer == witness:
		_pointer = []
		_pending_pointer = false
	if _lock_mouse == witness:
		_lock_mouse = []
		_pending_lock_mouse = false
	if _speakers.get(id) == witness: _speakers.erase(id)
	if _live: _withdrawals.append(witness)

# The physical pointer uses MouseOver(0). CX's target lock uses the same
# MouseOver(1) permission as the area sweep, independently of selection.
func _mouse_witness(id: int, tab: bool) -> Array:
	if feedback_word() == 0: return []
	var row: Dictionary = _ui.text.objects.get(id, {})
	var witness := Anchor.witness(row)
	# JSON object types can arrive as floats. Array membership compares
	# Variant types strictly, unlike the numeric equality used by Tab.
	var kind: Variant = row.get("objectType")
	if (kind != 5 and kind != 6 and kind != 9) or not Caption.permits_caption(row, tab): return []
	return witness

# CX sends MouseOver on every retained frame. Only a new disclosure raises a
# feedback event. MouseOff leaves any physical hover and Tab sweep intact.
func _sync_lock_mouse() -> String:
	var input = _ui.alloy_interact
	var view := 0
	var next: Array = []
	if input != null and input.generation == _scope[1]:
		var state: Array = input.tab_state()
		if not input._failure.is_empty(): return input._failure
		if not state.is_empty():
			if state.size() != 12 or not state[9] is int or not state[10] is int or not state[11] is int \
					or not Scope.integer(state[9], 0, Scope.MAX_ID) \
					or not Scope.integer(state[10], 0, Scope.MAX_SAFE) or not Scope.integer(state[11], 0, Scope.MAX_SAFE) \
					or (state[9] == 0) != (state[10] == 0) or (state[9] == 0) != (state[11] == 0):
				return "Invalid CX TabTarget mouse disclosure"
			view = input.view
			if state[9] != 0:
				var witness := _mouse_witness(state[9], true)
				if not witness.is_empty() and witness[0] == state[9] and witness[1] == state[10] \
						and witness[2] == state[11] and not _withdrawals.has(witness): next = witness
	if view != _lock_view or next != _lock_mouse:
		_lock_view = view
		_lock_mouse = next
		_pending_lock_mouse = not next.is_empty()
	return ""

# The bulk Tab writer runs on an area sweep. The independent pointer writer
# can change between sweeps and is also called after a sweep with Tab held.
func feedback_targets(ids: Array, hovered: int, held: bool, sweep: bool) -> void:
	if not is_instance_valid(_ui) or _ui.closed: return
	_enter(_identity(_ui.overhead_context()))
	if _scope.is_empty(): return
	if not held or sweep:
		_tab.clear()
		_pending_sweep.clear()
	# HandleTooltip sweeps the area before updating the held bit (6ef824).
	# MouseOver(1) reads the entire previous word, including on refresh.
	if held and sweep and feedback_word() != 0:
		for id in Caption.visible_ids(ids, _ui.world_registry.entities):
			var source: Dictionary = _ui.text.objects.get(id, {})
			if source.get("objectType") != 5 or not Caption.permits_caption(source, true): continue
			var who := Anchor.witness(source)
			if not who.is_empty():
				_tab[id] = who
				_pending_sweep.append(id)
	var released := _held and not held
	_held = held
	var pointer := _mouse_witness(hovered, false)
	if pointer.is_empty():
		_pointer = []
		_pending_pointer = false
	else:
		# MouseOver on a new target, the separate pointer pass at the end
		# of a real Tab sweep, and the ordinary pointer after Tab release.
		if pointer != _pointer or held and sweep or released:
			_pending_pointer = true
		_pointer = pointer

# Note and NoteBubble capture the portrait once. Keep a table-backed
# receipt pending until the actual portrait publication has arrived.
static func portrait_ready(facts: Dictionary, portrait: String, tables: Dictionary) -> bool:
	return not portrait.is_empty() or not facts.has("portrait") or facts.portrait < 0 or tables.has("portraits")

func _publish(id: int, eye: Vector3, submitted: Dictionary) -> String:
	if submitted.has(id): return ""
	var facts := Objects.object_facts(_ui, _world, id)
	if facts.is_empty():
		submitted[id] = {}
		return ""
	var witness := [id, facts.nativeLifetime, facts.knownLifetime]
	var plated: bool = _pointer == witness or _lock_mouse == witness or _tab.get(id) == witness
	var anchor: Variant = Objects.world_anchor(facts, _world, eye)
	if anchor is String: return anchor
	var portrait: String = _ui.desktop.rules.portrait(_ui.text.objects[id], 3)
	# The target frame caches its first complete metadata for this identity.
	# Nameplate positions and combat feedback remain live during a table load.
	var named: bool = facts.type != 5 or facts.has("first")
	var ready := portrait_ready(facts, portrait, _ui.text.tables)
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_plate_object", _scope[1], id,
			facts.nativeLifetime, facts.knownLifetime, facts.type, facts.position, int(facts.visible),
			int(anchor != null), anchor if anchor != null else Vector3.ZERO, int(plated),
			int(facts.get("attitude", 0)), int(facts.get("damage", -1)), int(facts.get("overrideMode", 0)),
			facts.get("name", ""), facts.get("first", ""), facts.get("last", ""), facts.get("overrideName", ""),
			facts.get("overrideText", ""), portrait, int(named and ready))
	if error.is_empty():
		submitted[id] = {"witness":witness, "named":named, "portrait_ready":not _native_sources or ready}
	return error

func _note_ready(submitted: Dictionary, witness: Array) -> bool:
	var current: Dictionary = submitted.get(witness[0], {})
	return current.get("witness") == witness and current.named and current.portrait_ready

func _note(witness: Array) -> String:
	return ClassDB.class_call_static(BACKEND, &"cx_plate_note", _scope[1], witness[0], witness[1], witness[2])

func _deliver_feedback(submitted: Dictionary) -> String:
	# Real area order, then the pointer writer. The table's active ids
	# are a lookup set and do not determine event order.
	var waiting: Array[int] = []
	for id in _pending_sweep:
		var witness: Array = _tab[id]
		if not _note_ready(submitted, witness):
			waiting.append(id)
			continue
		var error := _note(witness)
		if not error.is_empty(): return error
	_pending_sweep = waiting
	if _pending_pointer and _note_ready(submitted, _pointer):
		var error := _note(_pointer)
		if not error.is_empty(): return error
		_pending_pointer = false
	if _pending_lock_mouse and _note_ready(submitted, _lock_mouse):
		# Both earlier writers already notify CX for their own disclosures.
		if _lock_mouse != _pointer and _tab.get(_lock_mouse[0]) != _lock_mouse:
			var error := _note(_lock_mouse)
			if not error.is_empty(): return error
		_pending_lock_mouse = false
	return ""

func combat_feedback(message: Dictionary, id: int, content: String, font: String, colour: Vector3) -> void:
	if not is_instance_valid(_ui) or _ui.closed or not _failure.is_empty(): return
	var scope: Array
	var witness: Array
	if message.kind == "whirlwind-feedback":
		# The cue is emitted by the currently disclosed gameplay actor.
		var known: Variant = message.get("sourceKnownLifetime")
		if id != message.sourceId or not Scope.integer(known, 1, Scope.MAX_SAFE): return
		scope = _identity(_ui.overhead_context())
		witness = [id, int(message.sourceLifetime), int(known)]
	else:
		var targets: Variant = message.get("nativeFloatyTargets")
		if not targets is Dictionary or not targets.get("sources") is Array:
			_failure = "Missing combat text target provenance for " + str(message.kind)
			return
		scope = _identity(targets)
		for source in targets.sources:
			if source is Dictionary and source.id == id:
				witness = [id, int(source.nativeLifetime), int(source.knownLifetime)]
				break
		if witness.is_empty(): return # No disclosure when the server event arrived.
	var encoded := Encoding.encode(content, 0, true, true)
	if not encoded.ready:
		_failure = encoded.reason
		return
	combat_text(scope, witness, encoded.bytes, font, colour)

func combat_text(scope: Array, witness: Array, line: PackedByteArray, font: String, colour: Vector3) -> void:
	if not is_instance_valid(_ui) or _ui.closed or scope.is_empty() or line.is_empty(): return
	if scope != _identity(_ui.overhead_context()) or witness.size() != 3: return
	_enter(scope)
	_combat.append({"witness":witness, "line":line, "font":font, "colour":colour})
	combat_received.emit(scope, witness, line, font, colour)

func pending_combat_inputs() -> int:
	return _combat.size()

func _deliver_combat(eye: Vector3, submitted: Dictionary) -> String:
	for event in _combat:
		var who: Array = event.witness
		var error := _publish(who[0], eye, submitted)
		if not error.is_empty(): return error
		if submitted[who[0]].get("witness") != who: continue
		error = ClassDB.class_call_static(BACKEND, &"cx_combat_text", _scope[1], who[0], who[1], who[2],
				event.line, event.font, event.colour)
		if not error.is_empty(): return error
	_combat.clear()
	return ""

func _speaker_ready(event: Dictionary, eye: Vector3, submitted: Dictionary) -> bool:
	if not _failure.is_empty() or event.scope != _scope: return false
	var id: int = event.source.id
	_failure = _publish(id, eye, submitted)
	var current: Dictionary = submitted.get(id, {})
	return _failure.is_empty() and current.get("witness") == event.witness and current.portrait_ready

# The original talk handler passes a different per-character factor on 11.
static func per_char(channel: int) -> float:
	return 0.75 if channel == 11 else 1.0

func _line(event: Dictionary, channel: int, raw: PackedByteArray, forced: float, age: int) -> String:
	# CX applies its own duration, channel and caption rules to this call.
	return ClassDB.class_call_static(BACKEND, &"cx_plate_line", _scope[1], event.source.id,
			event.source.nativeLifetime, event.source.knownLifetime, channel, raw,
			per_char(channel), forced, age)

# The source revision identifies a new open of the same language owner.
# Only the active catalog supplies bytes. CX reads the actual TLK entries.
func _publish_language(table, custom: bool) -> String:
	var slot := int(custom)
	if _languages.has(slot) and _languages[slot][0] == table.get_instance_id() \
			and _languages[slot][1] == table.source_revision: return ""
	var data := PackedByteArray()
	if table.length != 0:
		if not _ui.text.native_file_ready(table): return "Invalid damage caption language input"
		data = table.read(0, table.length)
		if data.size() != table.length: return "Incomplete damage caption language input"
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_plate_language", _scope[1], slot, data)
	if error.is_empty(): _languages[slot] = [table.get_instance_id(), table.source_revision]
	return error

func _publish_bands() -> String:
	var text = _ui.text
	var table: Dictionary = text.tables.get("damagelevels", {})
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_plate_bands", _scope[1],
			table.get("columns", []), table.get("orderedCells", []))
	if not error.is_empty(): return error
	for ref in text.overrides:
		var entry: Dictionary = text.native_override_bytes.get(ref, {})
		if not entry.has("bytes") or entry.text != text.overrides[ref]: return "Missing original talk override bytes"
		error = ClassDB.class_call_static(BACKEND, &"cx_plate_override", _scope[1], ref, entry.bytes)
		if not error.is_empty(): return error
	return ""

# A server withdrawal can arrive between the draw and a pointer press.
# Deliver the queued identities once, before the next press or draw.
func flush_withdrawals(generation: int) -> String:
	if _withdrawals.is_empty(): return ""
	if not _live or not is_instance_valid(_ui) or _ui.closed or _ui.generation != generation \
			or _identity(_ui.overhead_context()) != _scope:
		return "Nameplate withdrawals outlived their area"
	return _deliver_withdrawals(_submit_withdrawal)

func _submit_withdrawal(witness: Array) -> String:
	return ClassDB.class_call_static(BACKEND, &"cx_plate_withdraw", _scope[1], witness[0], witness[1], witness[2])

func _deliver_withdrawals(submit: Callable) -> String:
	if not _failure.is_empty(): return _failure
	for i in _withdrawals.size():
		var error: String = submit.call(_withdrawals[i])
		if not error.is_empty():
			# A failed native callback may already have released its target.
			_withdrawals = _withdrawals.slice(i + 1)
			_failure = error
			return error
	_withdrawals.clear()
	return ""

func feedback_word() -> int:
	return int(mouseover_feedback_enabled) | (int(_held) << 1)

func sync_frame(world, generation: int, cutscene: bool, options_open: bool, has_lock_mouse: bool) -> String:
	if not _failure.is_empty(): return _failure
	if not is_instance_valid(_ui) or _ui.closed or _ui.generation != generation \
			or not is_instance_valid(world) or world.closed or world.retiring or world.generation != generation \
			or _ui.area_id != world.area_id:
		return "Nameplate inputs outlived their area"
	var current: Dictionary = _ui.overhead_context()
	_enter(_identity(current))
	if _scope.is_empty(): return "No live nameplate session"
	_world = world
	var error := ""
	if has_lock_mouse:
		error = _sync_lock_mouse()
		if not error.is_empty(): return error
	error = flush_withdrawals(generation)
	if not error.is_empty(): return error

	var active := []
	var eye := [Vector3.ZERO]
	var word := feedback_word()
	var revision: int = _ui.text.revision
	error = ClassDB.class_call_static(BACKEND, &"cx_plates_frame", generation, world.area_id, revision,
			word, int(cutscene), int(options_open), active, eye)
	if not error.is_empty(): return error
	if not eye[0] is Vector3 or not eye[0].is_finite(): return "Invalid CX nameplate camera position"
	if _native_sources:
		error = _publish_language(_ui.text.base, false)
		if not error.is_empty(): return error
		error = _publish_language(_ui.text.custom, true)
		if not error.is_empty(): return error
	if not _live or _revision != revision:
		if _native_sources:
			error = _publish_bands()
			if not error.is_empty(): return error
		else:
			var rows: Array = _ui.text.tables.get("damagelevels", {}).get("orderedRows", [])
			for index in mini(rows.size(), 256):
				var caption: Variant = Objects.damage_word(_ui.text, index)
				if caption == null: continue
				error = ClassDB.class_call_static(BACKEND, &"cx_plate_word", generation, index, caption)
				if not error.is_empty(): return error
		_revision = revision
		_live = true

	var submitted := {}
	if not _pointer.is_empty(): active.append(_pointer[0])
	if not _lock_mouse.is_empty(): active.append(_lock_mouse[0])
	active.append_array(_tab.keys())
	for id in active:
		error = _publish(id, eye[0], submitted)
		if not error.is_empty(): return error
	error = _deliver_feedback(submitted)
	if not error.is_empty(): return error
	error = _deliver_combat(eye[0], submitted)
	if not error.is_empty(): return error
	error = _speech.deliver(current, _ui.text, _line, _speaker_ready.bind(eye[0], submitted), _submit_highlight)
	if not error.is_empty(): return error
	if not _failure.is_empty(): return _failure

	var speakers := []
	error = ClassDB.class_call_static(BACKEND, &"cx_plate_speakers", generation, speakers)
	if not error.is_empty(): return error
	_speakers.clear()
	for id in speakers:
		if submitted.has(id) and not submitted[id].is_empty(): _speakers[id] = submitted[id].witness
	return ""

# A disclosure may retire between the CX frame and the next look-at update.
func active_speakers() -> Array:
	var ids := []
	if _speakers.is_empty() or not is_instance_valid(_ui) or _ui.closed or not is_instance_valid(_world) \
			or _world.closed or _world.retiring or _identity(_ui.overhead_context()) != _scope \
			or _world.generation != _scope[1] or _world.area_id != _scope[2]: return ids
	for id in _speakers:
		var row: Dictionary = _world.desired.get(id, {}).get("object", {})
		if Anchor.matches_witness(row, _speakers[id]) and row.get("areaId") == _scope[2] \
				and not row.get("destroyed", false) and not row.get("replicationRemoved", false) \
				and Anchor.matches_witness(_ui.text.objects.get(id, {}), _speakers[id]):
			ids.append(id)
	return ids
