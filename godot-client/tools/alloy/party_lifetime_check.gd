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

func _run() -> void:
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
	panel.free()
	desk.free()
	ui.free()
	print("Alloy party lifetime ", "PASS" if errors.is_empty() else str(errors))
	quit(0 if errors.is_empty() else 1)
