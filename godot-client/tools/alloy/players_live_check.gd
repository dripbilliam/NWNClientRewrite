extends "res://tools/alloy/live_check.gd"
## Functional-only visits to the isolated GodotPlayers8 game.
const Players = preload("res://tools/alloy/players_check.gd")
const Barter = preload("res://tools/alloy/barter_live_check.gd")
const Invitations = preload("res://tools/alloy/invitation_check.gd")
const PlayersPeer = preload("res://tools/alloy/players_peer_check.gd")
var _visit := {}

func _ready() -> void:
	result.merge({"kind":"players", "endpoint":"127.0.0.1:5135"}, true)
	super._ready()
	if not is_processing(): return
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_PLAYERS_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		_fail("Expected the isolated functional Players visit")

func _enter(world, ui, state: Dictionary) -> void:
	if not is_instance_valid(world) or not world.ready_for_control() or not is_instance_valid(ui) or not ui.presentation_admitted: return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	if state.get("partyPanel") == null or state.chat == null or not state.chat.active or state.chat.roster != 1 \
			or ui.desktop.actor_id != world.controlled_id or not ui.panel_ready("pvp"): return
	_visit = {"generation":session.epoch,"epoch":session.epoch,"connection":session.session_connection,"area_id":world.area_id,"controlled":{"id":world.controlled_id}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or session.session_connection != previous_connection:
		_fail("Expected the isolated Wizard and connection")
		return
	result.actor = world.controlled_id
	result.generation = session.epoch
	ui.set_native_window_placement(false)
	_advance("players panel", 180)
	ui.desktop.command({"kind":"test-players-solo"})
	result.solo = await Players.run(self, ui, world)
	if not is_processing(): return
	if result.solo.has("failure"):
		_fail(result.solo.failure)
		return
	if OS.get_environment("NWNANALOG_ALLOY_PLAYERS_BARTER") == "1":
		result.barter = await Barter.run(self, ui, world)
		if not is_processing(): return
		if result.barter.has("failure"):
			_fail(result.barter.failure)
			return
	elif OS.get_environment("NWNANALOG_ALLOY_PLAYERS_INVITES") == "1":
		result.invitations = await Invitations.run(self, ui, world)
		if not is_processing(): return
		if result.invitations.has("failure"):
			_fail(result.invitations.failure)
			return
	elif OS.get_environment("NWNANALOG_ALLOY_PLAYERS_PEER") == "1":
		result.peer = await PlayersPeer.run(self, ui, world)
		if not is_processing(): return
		if result.peer.has("failure"):
			_fail(result.peer.failure)
			return
	_advance("disconnect")

func _process(delta: float) -> void:
	if session.closing: return
	if step in ["main menu", "multiplayer", "direct connect", "character chooser", "disconnect"]:
		super._process(delta)
		return
	if Time.get_ticks_msec() >= deadline:
		_fail("Players timeout waiting for " + step)
		return
	if step == "enter world":
		_enter(session.world, session.gameplay_ui, session._alloy_renderer.stats())
		return
	if step != "return to menu": return
	var lobby = session.character_lobby
	var menu = session.render_menu
	if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false) or is_instance_valid(session.world) \
			or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) \
			or not menu.pregame.main.is_visible_in_tree(): return
	var state: Dictionary = session._alloy_renderer.retired_stats()
	if state.is_empty() or state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
			or state.players != null or state.invitation != null or state.get("barter") != null or state.textures != 0 or state.textureReferences != 0 or state.actors != 0:
		_fail("Players visit did not release its native session")
		return
	result.final = state
	result.success = true
	_advance("disconnected")
	set_process(false)
	session.shutdown()
