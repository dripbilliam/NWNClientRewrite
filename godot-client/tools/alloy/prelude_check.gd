extends "res://tools/alloy/live_check.gd"

# One private visit to the original campaign. The session host checks the
# actual requests against the linked exit in the installed entry area's GIT.
const Keys = preload("res://tools/alloy/chat_check.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Interact = preload("res://tools/alloy/interact_check.gd")
var _visit := {}
var _door := {}
var _owner: Array = []

func _ready() -> void:
	result.merge({"kind":"prelude", "endpoint":"127.0.0.1:5135", "door":_door}, true)
	super._ready()
	if is_processing() and (not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_PRELUDE_CHECK") != "1"):
		_fail("Prelude requires the isolated campaign trial")

func _admitted() -> bool:
	var world = session.world
	var ui = session.gameplay_ui
	return is_instance_valid(world) and world.ready_for_control() and is_instance_valid(ui) \
			and ui.presentation_admitted and ui.desktop.actor_id == world.controlled_id \
			and not session.loading_blocks_gameplay() and session._alloy_renderer.world_presented(world, session.epoch)

func _process(delta: float) -> void:
	if session.closing: return
	if step in ["main menu", "multiplayer", "direct connect", "character chooser", "disconnect"]:
		super._process(delta)
		return
	if Time.get_ticks_msec() >= deadline:
		_fail("Prelude timed out during " + step)
		return
	if step == "return to menu":
		if session.character_lobby.state.get("phase") != "menu" or is_instance_valid(session.world): return
		var final: Dictionary = session._alloy_renderer.retired_stats()
		result.final = final
		# Travel retires the entry area. Disconnect retires the destination.
		if final.is_empty() or final.generation != -1 or final.retired != 2 or final.get("interact") != null or final.interactSession \
				or final.textures or final.textureReferences or final.actors or final.faults:
			_fail("Prelude retained world state on disconnect")
			return
		result.success = true
		_advance("disconnected")
		set_process(false)
		session.shutdown()
		return
	if not _admitted(): return
	var world = session.world
	var ui = session.gameplay_ui
	var stats: Dictionary = session._alloy_renderer.stats()
	if stats.faults:
		_fail("Alloy fault on Prelude admission")
		return
	# The first visible world frame can precede the first active HUD.
	if step in ["enter world", "travel"]:
		if not result.has("hudFocus"):
			result.hudFocus = {"requested":not session.root.has_focus()}
			if result.hudFocus.requested:
				session.root.unfocusable = false
				session.root.grab_focus()
		if not session.root.has_focus() or not ui.chat.active() or not ui.chat._focused \
				or not ui.alloy_interact._current() or not stats.get("interact") is Dictionary: return
	elif not stats.get("interact") is Dictionary:
		_fail("Lost CX Interact during the door action")
		return
	if step == "enter world":
		_visit = {"epoch":session.epoch, "connection":session.session_connection, "area_id":world.area_id,
				"controlled":{"id":world.controlled_id}}
		if not PartyMemberCheck._scope(self, session, world, _visit) or stats.interact.keys[4] != "F10" \
				or stats.interact.keys[1] != "F7" or not stats.interact.enabled or not session.root.has_focus():
			_fail("Expected the private Prelude wizard and CX door bindings")
			return
		for id in ui.desktop.objects:
			var obj: Dictionary = ui.desktop.objects[id]
			var fields: Dictionary = obj.get("replicated", {})
			if obj.get("objectType") != 10 or not fields.get("hasTransition", false) or obj.get("areaId") != world.area_id: continue
			var p: Array = fields.get("position", [])
			if p.size() != 3 or Vector2(p[0], p[1]).distance_to(Vector2(28.1, 15.0)) >= 0.1: continue
			if not session.registry.entities.has(id) or not fields.has("doorOpenState"): return
			_door.merge({"id":id, "area":world.area_id, "generation":session.epoch, "view":stats.interact.view})
			_owner = Lifetime.token(obj)
			if fields.doorOpenState != 0:
				_fail("Expected a closed Prelude exit")
				return
			_advance("Prelude introduction", 55)
			await _intro(ui)
			return
		return
	if step == "travel":
		if session.epoch == _visit.epoch: return
		if stats.retired != 1 or session.session_connection != _visit.connection or world.area_id == _visit.area_id \
				or stats.interact.view == _door.view or stats.interact.generation != session.epoch:
			_fail("CX retained the old door owner across travel")
			return
		_door.merge({"arrived":true, "retiredOnArrival":stats.retired, "nextGeneration":session.epoch, "nextArea":world.area_id})
		_advance("disconnect")
		return
	if step == "Prelude introduction": return
	var obj: Dictionary = ui.desktop.objects.get(_door.id, {})
	if not _same_visit(world, _visit) or not Lifetime.matches(obj, _owner) or stats.interact.view != _door.view:
		_fail("Lost the disclosed Prelude door before travel")
		return
	var state: Dictionary = obj.get("replicated", {})
	if not state.has("doorOpenState") or not state.get("hasTransition", false):
		_fail("Lost the original door state")
		return
	var open: bool = state.doorOpenState != 0
	_door.state = state.doorOpenState
	_door.locked = state.get("field424")
	if step == "open linked door" and open:
		_door.opened = true
		_key_action(KEY_F10, "doorToggles", "close linked door", stats.interact)
	elif step == "close linked door" and not open:
		_door.closed = true
		_key_action(KEY_F10, "actions", "reopen linked door", stats.interact)
	elif step == "reopen linked door" and open:
		_door.reopened = true
		_key_action(KEY_F7, "walks", "travel", stats.interact)

# The original entry area starts locked. Complete the same tutorial dialogue
# as the local campaign probe and let the server handle the door state.
func _intro(ui) -> void:
	var dialog = ui.chat.dialog
	var page := {}
	var observe := func(serial: int, labels: Array):
		page.serial = serial
		page.labels = labels
	dialog.page_received.connect(observe)
	_door.dialogues = []
	for name in ["Pavel", "Bim"]:
		page.clear()
		var choices := -1
		for id in ui.desktop.objects:
			var actor: Dictionary = ui.desktop.objects[id]
			if actor.get("objectType") != 5 or not session.registry.entities.has(id) or ui.text.name(null, id) != name: continue
			if session.world_action({"id":id, "entity":session.registry.entities[id]}):
				choices = await session._probe_dialogue(ui, page)
				_door.dialogues.append({"speaker":id, "choices":choices})
			break
		if session.closing or not is_processing(): return
		if choices < 0 or not _same_visit(session.world, _visit) or ui.conversation.opened:
			if is_instance_valid(dialog) and dialog.page_received.is_connected(observe): dialog.page_received.disconnect(observe)
			_fail("Missing server-confirmed conversation with " + name)
			return
		await session.process_frame
		if session.closing or not is_processing(): return
	if dialog.page_received.is_connected(observe): dialog.page_received.disconnect(observe)
	# The campaign itself opens the exit on completion of Bim's dialogue.
	_advance("open linked door", 20)

func _key_action(key: int, counter: String, next: String, before: Dictionary) -> void:
	Keys._key(session.root, key)
	var after: Dictionary = session._alloy_renderer.stats().interact
	if after.lastCode != key or after.lastTarget != _door.id or after[counter] != before[counter] + 1 \
			or after.rejected != before.rejected or after.picks != before.picks + 1 or after.feedback != before.feedback \
			or not Interact._released(session.gameplay_ui.alloy_interact._source):
		_fail("CX missed " + next + " " + str([after.lastTarget, after.lastFeedback, after.lastCode, after.rejected]))
		return
	if key == KEY_F7: _door.point = after.lastWalkPoint
	_advance(next, 40)
