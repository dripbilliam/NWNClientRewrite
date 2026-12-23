extends SceneTree
# Offline regression for input ownership only. CX drawing and pointer hits
# require the separate DensePerf party checks.
const Desktop = preload("res://systems/native_game_desktop.gd")
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Party = preload("res://systems/server_party.gd")
const ACTOR := 0xffffffff
const MEMBER := 0x80000017
var errors: Array[String] = []
var events: Array = []

func _initialize() -> void:
	_run.call_deferred()

func _creature(id: int, area: int) -> Dictionary:
	return {"id": id, "objectType": 5, "areaId": area, "clientKnownLifetime": 1, "nativeLifetime": id,
		"replicated": {"portraitRef": "po_el_m_06_", "hitPoints": {"current": 9, "maximum": 10}}}

func _check(condition: bool, issue: String) -> void:
	if not condition: errors.append(issue)

# Route real viewport events to the rejoined player's actual Map control.
# This is an input lifetime check. Supply only the result of the pick here.
# The live map trial exercises the actual CX camera and hit test.
func _mouse(point: Vector2, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = point
	event.global_position = point
	event.pressed = down
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	root.push_input(event, true)

func _release_checks(panel) -> void:
	var map := panel.action_buttons[0] as Party.AlloyButton
	var layout := preload("res://systems/native_data/party_bar_layout.gd")
	var action: String = layout.ACTIONS["map"][0]
	var query := {"model":action, "point":Vector2.INF}
	map.pick = func(owner, point):
		query.point = point
		return query.model if owner == ACTOR else ""
	# The headless desktop has no artwork. Give just this control a visible
	# parent for the duration of the test and keep its actual action callback.
	var parent := map.get_parent()
	map.reparent(root, false)
	map.position = Vector2(30, 20)
	map.size = Vector2(40, 30)
	map.model_name = action
	map.bounds_ready = true
	var center := map.get_global_rect().get_center()
	for edge in ["outside", "other model", "no bounds", "window", "application", "both"]:
		events.clear()
		_mouse(center, true)
		_check(map.button_pressed, "missing press for " + edge)
		var point := center
		if edge == "outside":
			point += Vector2(120, 0)
			query.model = ""
		if edge == "other model": query.model = layout.ACTIONS["rest"][0]
		if edge == "no bounds": map.bounds_ready = false
		if edge in ["window", "both"]: root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		if edge in ["application", "both"]: root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
		if edge in ["window", "application", "both"]:
			_check(not map.button_pressed, "retained down clip on " + edge)
		if edge in ["window", "both"]: root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
		if edge in ["application", "both"]: root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		_mouse(point, false)
		_check(events.is_empty() and not map.button_pressed, "accepted stale release after " + edge)
		if edge == "outside": _check(query.point == point, "ignored release position")
		query.model = action
		map.bounds_ready = true
		events.clear()
		_mouse(center, true)
		_mouse(center, false)
		_check(events == ["map"] and not map.disabled, "fresh click failed after " + edge)
	events.clear()
	var trial := preload("res://tools/custom-renderer/live_map_check.gd")
	map.button_down.connect(func(): query.model = "pb_portrait", CONNECT_ONE_SHOT)
	_check(trial._activate(panel, map, center + Vector2(10, -25)) and events.is_empty(),
			"private viewport check missed the cancelled Map press")
	query.model = action
	_check(trial._activate(panel, map) and events == ["map"], "private viewport check missed the fresh Map click")
	events.clear()
	_mouse(center, true)
	map.disabled = true
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_mouse(center, false)
	_check(map.disabled and events.is_empty(), "focus change re-enabled a disabled action")
	map.reparent(parent, false)
	events.clear()

# A scale change can alter the logical viewport without resizing the surface.
func _scale_checks() -> void:
	var presenter := preload("res://tools/alloy/live_world.gd").new()
	presenter._root = root
	presenter._presented_size = root.size
	presenter._presented_transform = root.get_final_transform()
	var at := Vector2(12, 16)
	var initial := presenter._hud_pixel(at)
	var original := root.content_scale_factor
	root.content_scale_factor = original * 1.25
	_check(initial.x >= 0 and root.size == presenter._presented_size and presenter._hud_pixel(at).x < 0,
			"unpresented HUD scale accepted")
	presenter._presented_transform = root.get_final_transform()
	var scaled := presenter._hud_pixel(at)
	_check(scaled.x >= 0 and scaled != initial, "new HUD scale missed")
	presenter._presented_size.x += 1
	_check(presenter._hud_pixel(at).x < 0, "unpresented resize accepted")
	root.content_scale_factor = original
	presenter.free()

# The headless Windows DisplayServer reports a visible minimized surface.
# Use that real mode to distinguish owner validation from pointer admission.
func _minimized_checks(ui, desk, panel) -> void:
	var presenter := preload("res://tools/alloy/live_world.gd").new()
	var world := preload("res://systems/native_render/live_world.gd").new()
	presenter._root = root
	presenter._generation = desk.generation
	ui.desktop = desk
	desk.party_frame = preload("res://systems/native_party_frame.gd").new()
	world.controlled_id = desk.actor_id
	world.generation = desk.generation
	world.area_id = desk.area_id
	world.desired[ACTOR] = desk.objects[ACTOR]
	panel.art_pending = false
	desk.party_frame.layout_ready = true
	panel.show()
	_check(root.visible and root.mode == Window.MODE_MINIMIZED and panel.is_visible_in_tree(), "missing minimized window")
	_check(presenter._current_party(ui, world, true) == panel, "minimize withdrew current party")
	_check(presenter._current_party(ui, world) == null, "minimized pointer admitted")
	_check(presenter._retained_party_owner(panel) == -1, "new owner admitted while minimized")
	presenter._party_card_id = panel.cards[0].get_instance_id()
	_check(presenter._retained_party_owner(panel) == ACTOR, "lost current minimized card")
	_check(presenter._sync_party_panel(ui, world) and presenter._party_card_id == panel.cards[0].get_instance_id(),
			"minimized sync tried to draw or retire the player")
	panel.art_pending = true
	_check(presenter._current_party(ui, world, true) == null, "unready party retained")
	panel.art_pending = false
	desk.party_frame.layout_ready = false
	_check(presenter._current_party(ui, world, true) == null, "retired layout retained")
	desk.party_frame.layout_ready = true
	var layout = desk.party_frame
	desk.party_frame = null
	_check(presenter._current_party(ui, world, true) == null, "detached layout retained")
	desk.party_frame = layout
	world.desired.clear()
	_check(presenter._current_party(ui, world, true) == null, "retained undisclosed party")
	world.desired[ACTOR] = desk.objects[ACTOR]
	world.area_id += 1
	_check(presenter._current_party(ui, world, true) == null, "retained prior area")
	world.area_id = desk.area_id
	presenter._generation += 1
	_check(presenter._current_party(ui, world, true) == null, "retained prior generation")
	presenter._generation = desk.generation
	ui.presentation_enabled = false
	_check(presenter._current_party(ui, world, true) == null, "minimize retained suspended HUD")
	ui.presentation_enabled = true
	_check(presenter._current_party(ui, world, true) == panel, "current owner did not recover")
	desk.party_frame.layout_ready = false
	desk.objects[ACTOR].clientKnownLifetime += 1
	desk.sync_party()
	panel.art_pending = false
	panel.show()
	_check(presenter._retained_party_owner(panel) == -1, "minimize carried an old panel across ID reuse")
	panel.hide()
	desk.party_frame.free()
	desk.party_frame = null
	ui.desktop = null
	world.free()
	presenter.free()

func _run() -> void:
	_scale_checks()
	var ui := Gameplay.new()
	ui.alloy_party = true
	ui.hud_ready = true
	var desk := Desktop.new()
	desk.owner_ui = ui
	desk.rules.text = ui.text
	var panel := Party.new()
	desk.party = panel
	panel.alloy_party = true
	root.add_child(panel)
	panel.setup()
	panel.portrait_selected.connect(func(index, _point): events.append(index))
	panel.panel_requested.connect(func(id): events.append(id))
	var roster := {"party": [{"id": MEMBER}]}
	var objects := {ACTOR: _creature(ACTOR, 2), MEMBER: _creature(MEMBER, 2)}
	desk.set_world(1, 2, ACTOR, objects, roster)
	desk.sync_party()
	var member: Button = panel.cards[1].get_node("Box/Portrait")
	var map: Button = panel.action_buttons[0]
	member.pressed.emit()
	map.pressed.emit()
	_check(events == [1, "map"], "current controls rejected")
	events.clear()
	objects[MEMBER].replicated.hitPoints.current = 8
	desk.sync_party()
	_check(panel.rows[1].health.current == 8 and member == panel.cards[1].get_node("Box/Portrait"), "health retired the member")
	objects[MEMBER].clientKnownLifetime += 1
	desk.set_world(1, 2, ACTOR, objects, roster)
	member.pressed.emit()
	_check(events.is_empty(), "old disclosure accepted while the desktop was dirty")
	events.clear()
	desk.sync_party()
	member.pressed.emit()
	_check(events.is_empty(), "old portrait activated the new disclosure")
	_check(map == panel.action_buttons[0], "member replacement retired player actions")
	events.clear()
	var replacement: Button = panel.cards[1].get_node("Box/Portrait")
	objects[ACTOR].nativeLifetime += 1
	desk.set_world(1, 2, ACTOR, objects, roster)
	map.pressed.emit()
	_check(events.is_empty(), "map was active for the previous player before sync")
	events.clear()
	desk.sync_party()
	map.pressed.emit()
	replacement.pressed.emit()
	_check(events.is_empty(), "previous owner controls fired for the replacement " + str(events))
	events.clear()
	var current: Button = panel.cards[1].get_node("Box/Portrait")
	objects[MEMBER].destroyed = true
	desk.sync_party()
	_check(not panel.rows[1].available, "destroyed member still available")
	objects[MEMBER].erase("destroyed")
	desk.sync_party()
	current.pressed.emit()
	_check(events.is_empty(), "old control survived withdrawal")
	events.clear()
	var withdrawn: Button = panel.cards[1].get_node("Box/Portrait")
	desk.set_world(1, 2, ACTOR, objects, {"party": []})
	withdrawn.pressed.emit()
	_check(events.is_empty(), "departed member still actionable before sync")
	events.clear()
	desk.set_world(1, 2, ACTOR, objects, roster)
	desk.sync_party()
	var absent: Button = panel.action_buttons[0]
	objects.erase(ACTOR)
	desk.set_world(1, 2, ACTOR, objects, roster)
	absent.pressed.emit()
	_check(events.is_empty(), "actions still live without a player")
	events.clear()
	objects[ACTOR] = _creature(ACTOR, 2)
	desk.set_world(1, 2, ACTOR, objects, roster)
	desk.sync_party()
	absent.pressed.emit()
	_check(events.is_empty(), "actions survived a disclosure gap")
	events.clear()
	for field in ["nativeLifetime", "clientKnownLifetime"]:
		var prior: Button = panel.action_buttons[0]
		var token: int = objects[ACTOR][field]
		objects[ACTOR].erase(field)
		desk.set_world(1, 2, ACTOR, objects, roster)
		_check(not panel.rows[0].available and panel.action_buttons[0].disabled, "player admitted without " + field)
		objects[ACTOR][field] = token
		desk.set_world(1, 2, ACTOR, objects, roster)
		prior.pressed.emit()
		_check(events.is_empty(), "old player control regained access after restoring " + field)
		panel.action_buttons[0].pressed.emit()
		_check(events == ["map"], "new control rejected after restoring " + field)
		events.clear()
	var before_travel: Button = panel.action_buttons[0]
	desk.set_world(1, 3, ACTOR, {ACTOR: _creature(ACTOR, 3), MEMBER: _creature(MEMBER, 3)}, roster)
	desk.sync_party()
	before_travel.pressed.emit()
	_check(events.is_empty(), "action survived travel")
	panel.action_buttons[0].pressed.emit()
	_check(events == ["map"], "new action rejected after travel")
	events.clear()
	var before_rejoin: Button = panel.cards[1].get_node("Box/Portrait")
	desk.set_world(2, 3, ACTOR, desk.objects.duplicate(true), roster)
	desk.sync_party()
	before_rejoin.pressed.emit()
	_check(events.is_empty(), "old portrait survived a generation change")
	panel.cards[1].get_node("Box/Portrait").pressed.emit()
	_check(events == [1], "new portrait rejected after a generation change")
	await process_frame
	_check(not is_instance_valid(before_travel) and not is_instance_valid(member) and panel.retired_alive() == 0, "old controls still live after travel")
	_release_checks(panel)
	_minimized_checks(ui, desk, panel)
	panel.free()
	desk.free()
	ui.free()
	print("Alloy party lifetime ", "PASS" if errors.is_empty() else str(errors))
	quit(0 if errors.is_empty() else 1)
