extends RefCounted

# Live gameplay facts for one synchronous CX interaction. Keep only lifetime
# witnesses for callbacks. CX owns selection, cycling and queue decisions.
const InteractKeys = preload("res://systems/native_key_bindings.gd")
const InteractRoster = preload("res://systems/native_data/chat_reply.gd")
const InteractPolicy = preload("res://systems/native_interaction_policy.gd")
const InteractLifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const InteractObjects = preload("res://systems/native_render/object_stream.gd")
const INTERACT_INVALID := 0x7f000000

var session
var ui
var _press_scope: Array = []
var _press_targets: Dictionary = {}
var _accepted_action := Callable()
var _accepted_id := INTERACT_INVALID
var _tab_panel_id := 0
var _tab_panel_view := -1
var _tab_button_count := 0

func _game_keys_ready() -> bool:
	return is_instance_valid(ui) and not ui.closed and is_instance_valid(ui.key_bindings) \
			and not ui.key_bindings.closed and ui.key_bindings.bindings_ready

func game_key_inputs() -> PackedInt32Array:
	var fields := PackedInt32Array()
	if not _game_keys_ready(): return fields
	for slot in 106:
		fields.append(InteractKeys.native_key(slot))
	for row: Dictionary in ui.key_bindings.active.normal.rows:
		fields.append(int(row.binding))
		fields.append(int(row.action))
	return fields

func game_key_cell(row: String, column: String) -> PackedInt32Array:
	if not _game_keys_ready(): return PackedInt32Array()
	var cell := InteractKeys.Rules.integer_by_label(ui.key_bindings.table, row, column)
	return PackedInt32Array([int(cell.found), int(cell.value)])

func game_key_text(ref: int) -> String:
	return ui.text.raw({"strRef":ref}) if _game_keys_ready() else ""

func _interaction_scope() -> Array:
	if not is_instance_valid(session) or session.closing or not is_instance_valid(ui) or ui.closed \
			or session.gameplay_ui != ui or not is_instance_valid(ui.desktop) or ui.desktop.closed \
			or not is_instance_valid(session.world): return []
	var world = session.world
	if world.closed or world.retiring or session.epoch != world.generation or ui.desktop.generation != world.generation \
			or ui.desktop.area_id != world.area_id or ui.desktop.actor_id != world.controlled_id: return []
	var actor: Dictionary = ui.desktop.actor()
	if not InteractPolicy.eligible(actor, world.area_id): return []
	var identity := InteractLifetime.token(actor)
	if not InteractLifetime.matches(world.desired.get(world.controlled_id, {}).get("object", {}), identity): return []
	return [session.session_connection, world.generation, world.area_id, world.controlled_id, identity]

func _interaction_visible(source: Dictionary, id: int, kind: int, identity: Array) -> bool:
	if not _interaction_disclosed(source, id, kind, identity): return false
	if kind == 6 and source.get("equipmentOwnerId") != null: return false
	return kind not in [6, 7] or InteractPolicy.eligible(source, session.world.area_id)

func _interaction_disclosed(source: Dictionary, id: int, kind: int, identity: Array) -> bool:
	var world = session.world
	if source.get("id") != id or source.get("areaId") != world.area_id or source.get("replicationRemoved", false) \
			or source.get("destroyed", false) or not InteractLifetime.matches(source, identity): return false
	if kind == 7:
		var targets = session.transition_targets
		if not is_instance_valid(targets) or targets.get_parent() != world: return false
		var trigger = targets.instances.get(id)
		return is_instance_valid(trigger) and trigger.bound_generation(id) == world.generation \
				and InteractLifetime.matches(targets.objects.get(id, {}), identity)
	if kind == 6 and (not source.has("inventoryLocation") or source.inventoryLocation != null \
			or not source.has("equipmentOwnerId")): return false
	var placed: Dictionary = world.desired.get(id, {}).get("object", {})
	return placed.get("objectType") == kind and InteractLifetime.matches(placed, identity) \
			and world.alloy_placement_current(id, world.instances.get(id))

# TabTarget reads the area in disclosure order, including the player.
# Supply the raw fields. CX owns pickability, range, projection and order.
func target_area_ids() -> PackedInt64Array:
	var ids := PackedInt64Array()
	if _interaction_scope().is_empty(): return ids
	for source: Dictionary in ui.desktop.objects.values():
		if source.get("areaId") == session.world.area_id and not source.get("replicationRemoved", false) \
				and not source.get("destroyed", false):
			ids.append(int(source.id))
	return ids

# Preserve disclosure order and the raw ID even if the object was
# withdrawn before CX read it. Projection and ranking happen in CX.
func mouse_area() -> Array:
	var rows: Array = []
	for id in target_area_ids():
		var facts := target_object(id, false)
		if facts.is_empty(): rows.append([id])
		else: rows.append([id, facts.type, facts.visible, facts.highlightable, facts.position])
	return rows

# This is the replicated list, which remains authoritative while the HUD
# is hidden or the party bar is between two presentations.
static func target_party_ids(state: Dictionary) -> Array[int]:
	var ids: Array[int] = []
	for member: Dictionary in state.get("party", []):
		ids.append(int(member.id))
	return ids

# Supply the five window slots and the raw object field separately. CX
# decides which colour applies to the current lock.
static func target_colours(palette: Dictionary) -> Array[Vector3]:
	var colors: Array[Vector3] = []
	for role in ["enemy", "friend", "neutral", "placeable", "door"]:
		if not palette.get(role) is Color: return []
		var color: Color = palette[role]
		colors.append(Vector3(color.r, color.g, color.b))
	return colors

static func target_colour(state: Dictionary) -> Vector3:
	var colour: Variant = state.get("light", {}).get("position")
	if colour is Array and colour.size() == 3: return Vector3(colour[0], colour[1], colour[2])
	return Vector3(-1, -1, -1)

# Cycle reads disclosure order. A lock or camera query needs only the
# requested object and the controlled creature from that same live owner.
func tab_area(requested: int, with_party := false) -> Array:
	if not is_instance_valid(session) or not is_instance_valid(session.registry): return []
	var colors := target_colours(session.registry.hilite_palette)
	if colors.is_empty(): return []
	var rows: Array = []
	if _interaction_scope().is_empty(): return [colors, rows, []] if with_party else [colors, rows]
	var ids := PackedInt64Array()
	if requested == 0:
		ids = target_area_ids()
	else:
		ids.append(requested)
		if requested != session.world.controlled_id: ids.append(session.world.controlled_id)
	for id in ids:
		var facts := target_object(id)
		if facts.is_empty() or not facts.lifetime[0][1] or not facts.lifetime[1][1]: continue
		rows.append([id, facts.type, facts.visible, facts.highlightable, facts.position,
				facts.get("aiFlags", 0), facts.get("attitude", 0), int(facts.get("combatState", false)),
				facts.hiliteColour, facts.lifetime[0][2], facts.lifetime[1][2]])
	return [colors, rows, target_party_ids(ui.desktop.state)] if with_party else [colors, rows]

func mouse_actor() -> Array:
	if _interaction_scope().is_empty(): return []
	var state: Dictionary = ui.desktop.actor().get("replicated", {})
	if not state.has("field8D6"): return []
	return [int(state.field8D6), int(state.get("field8D8", 0))]

func target_object(id: int, combat := true) -> Dictionary:
	if _interaction_scope().is_empty(): return {}
	var source: Dictionary = ui.desktop.objects.get(id, {})
	var kind := int(source.get("objectType", 0))
	if source.get("id") != id or source.get("areaId") != session.world.area_id or source.get("replicationRemoved", false) \
			or source.get("destroyed", false) or kind not in [5, 9, 10]: return {}
	var state: Dictionary = source.get("replicated", {})
	var identity := InteractLifetime.token(source)
	var model: Node3D = session.world.instances.get(id)
	var facts := {"type":kind, "lifetime":identity,
			"visible":_interaction_visible(source, id, kind, identity) and session.registry.target_reveal_admitted(id, model),
			"highlightable":session._native_tab_admission(source)}
	if kind == 5:
		var position: Variant = session.world.motion.objects.get(id, {}).get("render")
		if not position is Vector3 or not position.is_finite(): return {}
		facts.position = position
		if combat:
			if not state.has_all(["field8D4", "field700", "reaction"]): return {}
			facts.aiFlags = int(state.field8D4)
			facts.combatState = state.field700
			facts.attitude = int(state.reaction)
	else:
		var point := InteractObjects.nwn_position(source)
		if point.size() != 3: return {}
		facts.position = Vector3(point[0], point[1], point[2])
		if not facts.position.is_finite(): return {}
	facts.hiliteColour = target_colour(state)
	return facts

func _interaction_thing(source: Dictionary, id: int, kind: int, visible: bool) -> Array:
	var state: Dictionary = source.get("replicated", {})
	var position: Vector3
	var outline := PackedVector3Array()
	if kind == 5:
		var current: Variant = session.world.motion.objects.get(id, {}).get("render")
		if not current is Vector3 or not state.has("reaction") or not state.has("field8D4"): return []
		position = current
	else:
		var point := InteractObjects.nwn_position(source)
		if kind == 7:
			outline = preload("res://systems/native_data/transition_surface.gd").interaction_outline(state)
			if outline.is_empty(): return []
			# Transition creation can carry only the polygon. CX measures and
			# walks on the outline itself, never a reconstructed center.
			if point.is_empty(): position = outline[0]
		elif point.is_empty(): return []
		if not point.is_empty(): position = Vector3(point[0], point[1], point[2])
	if not position.is_finite(): return []
	var door_state := 0
	var attitude := 0
	var bag := false
	var locked := false
	var ai_flags := 0
	var lootable := 0
	var usable := false
	var master := INTERACT_INVALID
	var equipped_by := INTERACT_INVALID
	var pending := false
	match kind:
		5:
			attitude = int(state.reaction)
			ai_flags = int(state.field8D4)
			lootable = int(state.get("stats", {}).get("field4E8", 0))
			master = int(state.get("master", INTERACT_INVALID))
		6:
			var item: Dictionary = source.get("item", state.get("item", {}))
			if source.get("equipmentOwnerId") != null: equipped_by = int(source.equipmentOwnerId)
			pending = bool(item.get("ghost", false))
		9:
			bag = bool(state.get("field514", false))
			locked = bool(state.get("field378", false))
			usable = bool(state.get("nativeHighlightAdmission", false))
		10:
			if not state.has("doorOpenState"): return []
			door_state = int(state.doorOpenState)
			locked = bool(state.get("field424", false))
	var trap: Variant = state.get("trapPresentation")
	var shown := trap is Dictionary and bool(trap.get("revealed", false))
	return [id, kind, position, outline, door_state, attitude, int(bag), int(locked), int(shown), ai_flags,
			lootable, int(usable), int(bool(state.get("hasTransition", false))), master, equipped_by, int(pending),
			int(bool(state.get("isTrap", false))), int(visible)]

# A movement stop may call CX again. Accept only a fully checked command
# during Interact and send it synchronously once CX returns to this press.
func _accept_action(send: Callable, id: int) -> bool:
	if not _accepted_action.is_null() or not send.is_valid(): return false
	_accepted_action = send
	_accepted_id = id
	return true

func finish_press() -> void:
	if not _accepted_action.is_valid() or _interaction_type(_accepted_id) == 0: return
	var send := _accepted_action
	_accepted_action = Callable()
	send.call()

func release_press() -> void:
	_accepted_action = Callable()
	_accepted_id = INTERACT_INVALID
	_press_scope.clear()
	_press_targets.clear()

func interaction_area() -> Array:
	release_press()
	var scope := _interaction_scope()
	if scope.is_empty(): return []
	var position: Variant = session.world.motion.objects.get(session.world.controlled_id, {}).get("render")
	if not position is Vector3 or not position.is_finite(): return []
	var players: Array[int] = []
	for entry in ui.desktop.state.get("players", []):
		if not entry is Array or entry.size() != 2 or not entry[1] is Dictionary: return []
		players.append(InteractRoster.creature(entry[1]))
	var things: Array = []
	for source: Dictionary in ui.desktop.objects.values():
		var id := int(source.get("id", INTERACT_INVALID))
		var kind := int(source.get("objectType", 0))
		if id == session.world.controlled_id or id == INTERACT_INVALID or kind not in [5, 6, 7, 9, 10]: continue
		var identity := InteractLifetime.token(source)
		if not _interaction_disclosed(source, id, kind, identity): continue
		var visible: bool = session.registry.target_reveal_admitted(id, session.world.instances.get(id))
		var thing := _interaction_thing(source, id, kind, visible)
		if thing.is_empty(): continue
		things.append(thing)
		_press_targets[id] = identity
	var queue: Array = []
	for action: Dictionary in ui.desktop.actor().get("playerState", {}).get("actionQueue", []):
		queue.append([int(action.type), int(action.group), int(action.target)])
	var hover := INTERACT_INVALID
	if is_instance_valid(session.world_input) and session.world_input.registry == ui.world_registry:
		# The last real CX pick, after HUD suppression. Assist candidates
		# and the cursor's screen position are not object identities.
		var picked := int(session.world_input.presented_hover)
		if picked > 0 and _press_targets.has(picked) and session.world_input.last_hit.get("id") == picked:
			hover = picked
	_press_scope = scope
	return [position, hover, things, queue, players]

func _interaction_current() -> bool:
	return not _press_scope.is_empty() and _interaction_scope() == _press_scope and session.world.ready_for_control() \
			and ui.desktop.target.is_empty() and session.peer.get_status() == StreamPeerTCP.STATUS_CONNECTED

func _interaction_type(id: int) -> int:
	if not _interaction_current() or not _press_targets.has(id): return 0
	var source: Dictionary = ui.desktop.objects.get(id, {})
	var kind := int(source.get("objectType", 0))
	if not _interaction_disclosed(source, id, kind, _press_targets[id]): return 0
	if kind != 7 and not session.registry.target_reveal_admitted(id, session.world.instances.get(id)): return 0
	if kind == 6 and source.equipmentOwnerId != null: return 0
	return kind

func cancel_action(action_type: int, group: int) -> bool:
	if not _interaction_current(): return false
	var actor: Dictionary = ui.desktop.actor()
	for action: Dictionary in actor.get("playerState", {}).get("actionQueue", []):
		if int(action.type) != action_type or int(action.group) != group: continue
		ui.desktop.command({"kind":"native-cancel-action", "actionId":action_type, "groupId":group,
				"widgetSerial":int(action.widgetSerial), "clientKnownLifetime":int(actor.clientKnownLifetime)})
		return true
	return false

func default_action(id: int) -> bool:
	var kind := _interaction_type(id)
	return kind != 0 and session.world_action({"id":id, "entity":{"type":kind}}, false, _accept_action.bind(id))

func toggle_door(id: int) -> bool:
	# CX calls this only to close an open transition door. Its default
	# click would walk through the exit. Use the direct door command.
	if _interaction_type(id) != 10 or session.loading_blocks_gameplay() \
			or not session._native_tab_admission(ui.desktop.objects[id]): return false
	ui.desktop.command({"kind":"interact", "targetId":id, "action":"door.close"})
	return true

func _target_gameplay() -> bool:
	return not _interaction_scope().is_empty() and is_instance_valid(ui.alloy_interact) \
			and ui.alloy_interact._source == self and ui.alloy_interact._current() \
			and session.world.ready_for_control() and not session.loading_blocks_gameplay() \
			and session.peer.get_status() == StreamPeerTCP.STATUS_CONNECTED

# TabTarget has already chosen its action and target. Only dispatch while
# the original input owner and the exact area disclosure are still live.
func target_attack(id: int, native: int, known: int) -> bool:
	if not _target_gameplay(): return false
	var source: Dictionary = ui.desktop.objects.get(id, {})
	var identity := InteractLifetime.token(source)
	if identity[0][2] != native or identity[1][2] != known \
			or not _interaction_disclosed(source, id, int(source.get("objectType", 0)), identity): return false
	ui.desktop.command({"kind":"interact", "targetId":id, "action":"combat.attack"})
	return true

func _target_panel():
	if not _target_gameplay(): return null
	var panel = ui.desktop.action_queue
	if not is_instance_valid(panel) or panel.desktop != ui.desktop or not panel._current() \
			or not panel._failure.is_empty() or panel._scope[3] == null or panel._scope[4] == null \
			or panel._dirty or panel.native_view < 0 or panel.native_owner != ui.desktop.actor_id \
			or panel.native_generation != ui.desktop.generation: return null
	return panel

func _target_button(panel, index: int, action: Dictionary) -> Array:
	if index < 0 or index >= panel.rows.size(): return []
	var row: Dictionary = panel.rows[index]
	var serial := int(row.widgetSerial)
	var button = panel.buttons.get(serial)
	var identity: Array = panel._identity(row)
	if not is_instance_valid(button) or button.is_queued_for_deletion() or button.slot != index \
			or button.get_meta("action_identity") != identity \
			or int(action.widgetSerial) != serial or panel._identity(action) != identity \
			or int(action.target) != int(row.target): return []
	return [int(row.target), int(row.type), int(row.group), serial]

# Slot zero is the published current action. Match the following controls
# in order, including when an actor record has no corresponding HUD button.
func target_queue(capacity: int) -> Array:
	_tab_button_count = 0
	var panel = _target_panel()
	if panel == null or capacity <= 0 or panel.rows.is_empty(): return []
	var actions: Array = ui.desktop.actor().get("playerState", {}).get("actionQueue", [])
	var cursor := 0
	var rows: Array = []
	for index in mini(capacity, panel.rows.size()):
		var serial := int(panel.rows[index].widgetSerial)
		while cursor < actions.size() and int(actions[cursor].widgetSerial) != serial: cursor += 1
		if cursor == actions.size(): return []
		var button := _target_button(panel, index, actions[cursor])
		if button.is_empty(): return []
		rows.append(button)
		cursor += 1
	var labels: Array[String] = []
	for record: Dictionary in ui.desktop.rules.text.tables.get("actions", {}).get("orderedRows", []):
		labels.append(str(ui.desktop.rules.cell(record, "LABEL", "")))
	_tab_panel_id = panel.get_instance_id()
	_tab_panel_view = panel.native_view
	_tab_button_count = rows.size()
	return [rows, labels]

func target_cancel(action_type: int, group: int, target: int, serial: int) -> bool:
	var panel = _target_panel()
	if panel == null or panel.get_instance_id() != _tab_panel_id or panel.native_view != _tab_panel_view: return false
	var button = panel.buttons.get(serial)
	if not is_instance_valid(button) or button.slot < 0 or button.slot >= _tab_button_count: return false
	var actor: Dictionary = ui.desktop.actor()
	for action: Dictionary in actor.get("playerState", {}).get("actionQueue", []):
		if int(action.widgetSerial) != serial: continue
		if _target_button(panel, button.slot, action) != [target, action_type, group, serial]: return false
		ui.desktop.command({"kind":"native-cancel-action", "actionId":action_type, "groupId":group,
				"widgetSerial":serial, "clientKnownLifetime":int(panel._scope[4])})
		return true
	return false

func walk_to(id: int, point: Vector3) -> bool:
	var kind := _interaction_type(id)
	if kind not in [7, 10] or not point.is_finite(): return false
	return session.dispatch_ground_waypoint({"kind":"interact", "generation":session.epoch,
			"areaId":session.world.area_id, "actorId":session.world.controlled_id, "targetId":id,
			"action":"trigger.transition" if kind == 7 else "door.transition",
			"position":[point.x, point.y, point.z], "run":session.click_runs({})}, true, _accept_action.bind(id))

func play_sound(resref: String) -> bool:
	if resref.is_empty() or not _interaction_current() or not is_instance_valid(session.world.effects) \
			or not is_instance_valid(session.world.effects.world_audio): return false
	ui.gui_sound_requested.emit(resref)
	return true
