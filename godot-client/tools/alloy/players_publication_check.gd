extends SceneTree
# Run without a renderer. Use the real view, selection, command and reply paths.
const Talk = preload("res://systems/native_data/talk_text.gd")
const RosterPanel = preload("res://systems/server_players.gd")

class Sink:
	extends RefCounted
	func present(_rows): pass
	func cancel_input(): pass
	func receive(_message): pass

class Desktop:
	extends "res://systems/native_game_desktop.gd"
	var sent: Array = []
	func ensure_ability_tables() -> bool: return true
	func sync_party() -> void: pass
	func refresh_quickbar(_reuse: bool = false) -> void: pass
	func sync_script_target() -> void: pass
	func command(message: Dictionary) -> void: sent.append(message)

class Frame:
	extends "res://systems/native_players_frame.gd"
	var reads := 0
	func rows() -> Array:
		reads += 1
		return super.rows()
	func admission_ready() -> bool: return panel.wanted and panel.view_id >= 0

var issues: Array[String] = []

func check(ok: bool, reason: String) -> void:
	if not ok: issues.append(reason)

func _initialize() -> void:
	var d := Desktop.new()
	var frame := Frame.new()
	var talk := Talk.new()
	var panel := RosterPanel.new()
	d.owner_ui = {"text":talk, "hud_ready":true, "tables_ready":true}
	d.rules.text = talk
	d.actor_id = 1
	d.generation = 5
	d.area_id = 100
	d.objects = {1:{"nativeLifetime":8, "clientKnownLifetime":9, "replicated":{"party":{}}}}
	d.state = {"players":[]}
	for i in 36:
		d.state.players.append([i+1001, {"objectId":10+i, "name":"Fixture"+str(i),
			"character":{"id":10+i, "firstName":{"text":"Test"+str(i)}}}])
	d.action_queue = Sink.new()
	d.buffs = Sink.new()
	d.sheet = {"wanted":false}
	d.journal = {"wanted":false}
	d.area_map = {"wanted":false}
	d.players = panel
	d.players_frame = frame
	frame.desktop = d
	frame.panel = panel
	frame.alloy_header = Sink.new()
	frame.popup = Sink.new()
	panel.native_skin = frame
	panel.opened.connect(d.refresh_players)
	d._process(0)
	check(frame.reads == 0, "closed list rebuilt")
	panel.open()
	var first := panel.view_id
	var held := frame.action_context()
	frame.captured.invitebutton = held
	check(panel.rows.size() == 36 and first >= 0 and frame.reads == 1, "open")
	var changes := 0
	for i in 100:
		talk.publish_token(255, "New"+str(i))
		d._process(0)
		if panel.view_id != first: changes += 1
	var reads := frame.reads
	check(changes == 0 and reads == 101 and talk.revision == 100, "token-only change")
	talk.publish_token(255, "New99")
	d._process(0)
	check(frame.reads == reads, "identical resend")
	talk.publish_token(255, "A")
	talk.publish_token(255, "B")
	d._process(0)
	check(frame.action_context() == held, "lost held action")
	frame.invoke("invitebutton")
	check(d.sent.size() == 1 and not frame.pending.is_empty(), "lost command")
	var reply := {"requestId":1, "generation":5, "areaId":100, "actorId":1, "accepted":false, "text":"declined"}
	talk.publish_token(255, "C")
	d._process(0)
	frame.receive(reply)
	check(frame.pending.is_empty() and frame.help_text == "declined", "lost current rejection")
	frame.captured.invitebutton = frame.action_context()
	frame.invoke("invitebutton")
	frame.captured.invitebutton = frame.action_context()
	var before := panel.view_id
	var selected: int = frame.selected_row().playerId
	for key in ["party", "roster", "rename", "nativeLifetime", "clientKnownLifetime", "family", "override", "remove"]:
		match key:
			"party": d.objects[1].replicated.party = {"leader":true}
			"roster": d.state.players.reverse()
			"rename": d.state.players[1][1].character.firstName.text = "Changed"
			"family": talk.mark_changed()
			"override": talk.publish_overrides([{"strRef":7999, "text":"Changed"}])
			"remove": talk.publish_overrides([{"strRef":7999, "text":""}])
			_: d.objects[1][key] += 1
		reads = frame.reads
		d.dirty = true
		d._process(0)
		check(panel.view_id > before and frame.reads == reads+1, key)
		check(frame.selected_row().playerId == selected, "lost selection " + key)
		before = panel.view_id
		if key == "override":
			talk.publish_overrides([{"strRef":7999, "text":"Changed"}])
			d._process(0)
			check(panel.view_id == before, "identical override")
	reply.requestId = 2
	reply.text = "stale"
	frame.receive(reply)
	frame.invoke("invitebutton")
	check(frame.pending.is_empty() and frame.help_text == "declined" and d.sent.size() == 2, "stale action")
	frame.captured.invitebutton = frame.action_context()
	var peer = d.state.players.pop_front()
	frame.invoke("invitebutton")
	check(d.sent.size() == 2, "withdrawn player before next refresh")
	d.state.players.clear()
	d.dirty = true
	d._process(0)
	check(panel.rows.is_empty() and frame.selected == -1, "empty list")
	d.state.players.append(peer)
	d.dirty = true
	d._process(0)
	check(frame.selected_row().playerId == selected, "rejoin")
	before = panel.view_id
	var life := panel.players_lifetime
	panel.close_players()
	panel.open()
	check(panel.view_id > before and panel.players_lifetime > life, "reopen")
	before = panel.view_id
	talk.publish_token(255, "again")
	d._process(0)
	check(panel.view_id == before, "signature on reopen")
	panel.free()
	frame.free()
	d.free()
	for issue in issues: push_error(issue)
	if issues.is_empty(): print("Players publication verified, token-only view changes=", changes)
	quit(0 if issues.is_empty() else 1)
