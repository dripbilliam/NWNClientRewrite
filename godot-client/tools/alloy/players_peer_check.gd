extends RefCounted
## The isolated GodotPlayers8 session supplies its peer through the host.
## Never send a Tell or complete a party action.
const Players = preload("res://tools/alloy/players_check.gd")
const Chat = preload("res://tools/alloy/chat_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const ACTIONS := ["select","tell","select","attitude","select","attitude"]
const OPERATIONS := ["start","like","dislike","like","close"]

var check
var ui
var world
var skin
var driver
var window: Window
var _held: Vector2
var evidence := {"hits":[], "commands":[], "operations":[], "windows":[]}
var error := ""

func _current() -> bool:
	return Players._scope(check,ui,world) and check.step == "players panel" and check.result.actor == world.controlled_id \
			and ui.desktop.players_frame == skin and skin.alloy_header == driver and not skin.closed \
			and skin.panel.settings_path.replace("\\","/").contains("/players-trials/") and Players._legacy_idle(skin)

func _capture(message: Dictionary) -> void:
	var kind: String = message.get("kind","")
	if kind == "test-players-peer":
		evidence.operations.append(message.operation)
		return
	if kind in ["chat","native-chat-party","native-party"]:
		error = "Unexpected party or chat request during peer verification"
		return
	if kind not in ["native-players","native-player-attitude"]: return
	var action: String = "attitude" if kind == "native-player-attitude" else message.operation
	var index: int = evidence.commands.size()
	if index >= ACTIONS.size() or ACTIONS[index] != action or message.actorId != evidence.owner \
			or message.generation != check.session.epoch or message.areaId != world.area_id \
			or message.playerId != evidence.get("playerId",-1) \
			or message.targetId != evidence.get("objectId" if action == "tell" else "characterId",-1) \
			or (action == "attitude" and message.likes != (index == 5)):
		error = "Players request used an unexpected operation, scope or peer"
	evidence.commands.append(action)

func _command(operation: String) -> void:
	if not _current() or not error.is_empty(): return
	ui.desktop.command({"kind":"test-players-peer","operation":operation})

func _peer(current: Dictionary, own: bool, incoming: bool, held: bool) -> bool:
	if skin.panel.rows.size() != 1 or skin.selected != 0 or current.rows.items.size() != 1 \
			or driver.rows._buttons.size() != 2 or current.rows.total <= 0 or not skin.rows().has(skin.panel.rows[0]):
		return false
	var row: Dictionary = skin.panel.rows[0]
	if row.account != "NativeBarterPartner" or row.self or row.dm or row.member \
			or row.playerId == check.result.solo.playerId or skin.invitation() >= 0:
		error = "Expected only the isolated unaffiliated Players fixture peer"
		return false
	# The roster can precede the actor. Wait for the participant in this
	# area before pressing controls on a row the next actor update replaces.
	if row.reaction == 255: return false
	if not _valid_id(row.objectId) or not _valid_id(row.characterId) or row.label.is_empty(): return false
	if evidence.has("playerId") and (evidence.playerId != row.playerId or evidence.objectId != row.objectId \
			or evidence.characterId != row.characterId):
		error = "Players fixture peer identity changed"
		return false
	var item: Dictionary = current.rows.items[0]
	if item.index != 0 or item.playerId != row.playerId or item.parent != current.list or item.model != "ctl_ig_btn_pvp" \
			or item.button == 0 or item.attitude == 0 or item.clip != "checkedup" or item.member \
			or item.recipe < 0 or item.attitudeRecipe < 0 or item.nameText == 0 or item.nameVertices <= 0 \
			or item.attitudeText == 0 or item.attitudeVertices <= 0 or item.reactionText == 0 or item.reactionVertices <= 0 \
			or item.name != row.label or item.reaction != row.reaction \
			or item.attitudeLabel != ui.text.raw({"strRef":skin.attitude_ref(false)}) \
			or item.reactionLabel != ui.text.raw({"strRef":skin.reaction_ref(row.reaction)}): return false
	if row.ownLikes != int(own) or row.incomingLikes != int(incoming) or item.ownLikes != own or item.incomingLikes != incoming \
			or item.icon != ("gui_ig_happyface" if incoming else "gui_ig_madface") \
			or item.attitudeClip not in (["uncheckedup","hilite"] if own else ["checkedup","checkedhilite"]):
		return false
	for button in current.buttons:
		var slot := int(button.slot)
		var enabled := slot in [0,2,5]
		if button.enabled != enabled or driver._buttons[slot].disabled == enabled or button.parent != current.panel \
				or button.icon != Players.ICONS[slot] or button.recipe < 0: return false
		if held and slot == 2:
			if button.clip != "uncheckeddown" or skin.captured.get("invitebutton",{}) != skin.action_context(): return false
		elif slot in [2,5]:
			if button.clip not in ["uncheckedup","hilite"]: return false
		elif button.clip != ("up" if enabled else "disabled"): return false
	for index in driver.rows._buttons.size():
		var button: BaseButton = driver.rows._buttons[index]
		if button.disabled or not button.is_visible_in_tree() or button.get_class() != "BaseButton" or button.get_child_count(true) != 0 \
				or button.get_parent() != driver.rows.body or button.slot != 32 + index or not button.hit.is_valid(): return false
	evidence.playerId = row.playerId
	evidence.objectId = row.objectId
	evidence.characterId = row.characterId
	return true

func _valid_id(id: int) -> bool:
	return id >= 0 and id <= 0xffffffff and id not in [world.controlled_id,0x7f000000]

func _record(phase: String, current: Dictionary) -> bool:
	if not evidence.windows.is_empty():
		var previous: Dictionary = evidence.windows.back()
		var replaced: bool = previous.native.view != current.view
		if previous.lifetime != skin.panel.players_lifetime or (replaced and (previous.native.view >= current.view \
				or previous.record >= skin.panel.view_id or not Players._expired(check.session.epoch, previous.native.view))) \
				or (not replaced and phase not in ["selected","held"]):
			error = "Players view lifetime did not match the roster update at " + phase
			return false
	evidence.windows.append({"phase":phase, "record":skin.panel.view_id, "lifetime":skin.panel.players_lifetime, "native":current})
	return true

func _settle(phase: String, own := true, incoming := true) -> bool:
	print("ALLOY Players • waiting for ", phase)
	var expires := Time.get_ticks_msec() + (60000 if phase == "joined" else 12000)
	var departed := phase == "departed"
	while Time.get_ticks_msec() < expires and _current() and error.is_empty():
		await RenderingServer.frame_post_draw
		if not _current() or not error.is_empty(): break
		var state: Dictionary = check.session._alloy_renderer.stats()
		var current: Variant = state.get("players")
		if state.chat == null or state.chat.sent != evidence.sent or not skin.failure.is_empty() or not skin.help_text.is_empty():
			error = "Unexpected send or failed Players action at " + phase
			return false
		if state.chat.roster != (1 if departed else 2) or state.chat.keyboard or state.chat.editing \
				or ui.desktop.state.players.size() != state.chat.roster or not skin.pending.is_empty(): continue
		if current == null or not skin.layout_ready or not skin.admission_ready() \
				or not skin.panel.is_visible_in_tree() or not driver.current_record(skin.panel.view_id) \
				or current.owner != evidence.owner or current.view != driver.view or current.presents < 2 or current.recipe < 0 \
				or current.rows == null or current.rows.rail == null or current.buttons.size() != 5 or driver.rows == null: continue
		if departed:
			if not Players._verify(ui, current, check.result.solo.caption).is_empty() or not skin.captured.is_empty(): continue
		elif not _peer(current, own, incoming, phase == "held"): continue
		return _record(phase, current)
	if error.is_empty(): error = "Players peer state not reached at " + phase
	return false

func _press(slot: int, hold := false) -> bool:
	if not _current() or not error.is_empty() or not driver.current_record(skin.panel.view_id) \
			or driver.view != evidence.windows.back().native.view or not skin.pending.is_empty(): return false
	var target: BaseButton = driver.rows._buttons[slot-32] if slot >= 32 else driver._buttons[slot]
	var point := target.get_global_transform_with_canvas() * (target.size * Vector2(0.25 if slot == 32 else 0.5, 0.5))
	Pointer._move(window, point)
	if target.disabled or not target.is_visible_in_tree() or window.gui_get_hovered_control() != target or driver.pick(point) != slot \
			or not ui.desktop.blocks_pointer(point) or not ui.chat._stock_gui_hit(point, false):
		error = "Players slot %d at %s picked %s, hover %s, disabled %s, rect %s" % [
				slot,point,driver.pick(point),window.gui_get_hovered_control(),target.disabled,target.get_global_rect()]
		return false
	evidence.hits.append(slot)
	Hud._button(window, point, true)
	if hold:
		_held = point
	else:
		Hud._button(window, point, false)
	return error.is_empty()

func _tell() -> bool:
	var expires := Time.get_ticks_msec() + 12000
	while _current() and error.is_empty() and Time.get_ticks_msec() < expires:
		var chat: Dictionary = check.session._alloy_renderer.stats().chat
		evidence.draft = {"length":chat.length, "keyboard":chat.keyboard,"editing":chat.editing,"sent":chat.sent}
		if chat.sent != evidence.sent:
			error = "Tell was sent instead of drafted"
			return false
		if not evidence.has("tellLength"):
			var focused := window.has_focus() and bool(ui.chat._focused)
			if chat.editing == focused and chat.keyboard == focused and ui.chat.keyboard == focused \
					and skin.pending.is_empty() and chat.length > 0 and not driver.rows._buttons[1].disabled:
				var account := preload("res://systems/native_data/native_text_encoding.gd").display_transport_text(skin.panel.rows[0].account)
				var draft := '/tp "%s" ' % account
				if chat.length != draft.length():
					error = "Unexpected CX Tell draft length " + str(chat.length)
					return false
				evidence.tellLength = chat.length
				# In the background CX inserts the prefix but refuses keyboard
				# focus. Report that case independently of the focused Escape check.
				evidence.focused = focused
				if not evidence.focused:
					evidence.tell = true
					return true
				Chat._key(window,KEY_ESCAPE)
		elif not chat.editing and not chat.keyboard and not ui.chat.keyboard and skin.pending.is_empty():
			evidence.tell = true
			return true
		await RenderingServer.frame_post_draw
	if error.is_empty(): error = "CX did not open or dismiss the unsent Tell draft"
	return false

func _trial() -> bool:
	if not _current() or check.result.kind != "players" or check.result.solo.get("commands",-1) != 0 \
			or OS.get_environment("NWNANALOG_ALLOY_PLAYERS_CHECK") != "1" or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		error = "Missing verified solo GodotPlayers8 visit"
		return false
	var empty := await Players.open_ready(check,ui,world)
	if empty.has("failure"):
		error = empty.failure
		return false
	error = Players._verify(ui,empty,check.result.solo.caption)
	if not error.is_empty(): return false
	var chat: Dictionary = check.session._alloy_renderer.stats().chat
	if chat.editing or chat.keyboard or chat.roster != 1 or ui.desktop.state.players.size() != 1:
		error = "Players peer trial must start alone with chat idle"
		return false
	evidence.owner = world.controlled_id
	evidence.sent = chat.sent
	if not _record("empty",empty): return false
	_command("start")
	if not await _settle("joined") or not _press(32): return false
	if not await _settle("selected") or not _press(5): return false
	if not await _tell(): return false
	# Party PvP makes the initial dislike mutual. Have the other player
	# restore its own Like to exercise each non-reciprocal state.
	if not _press(33) or not await _settle("initial",false,false): return false
	_command("like")
	if not await _settle("disliked",false,true): return false
	_command("dislike")
	if not await _settle("mutual",false,false): return false
	if not _press(33) or not await _settle("restoring",true,false): return false
	_command("like")
	if not await _settle("restored"): return false
	if not _press(2,true) or not await _settle("held"): return false
	_command("close")
	if not await _settle("departed"): return false
	if not driver._buttons[2].disabled or driver.pick(_held) != 2 or not skin.captured.is_empty():
		error = "Invite press outlived its target or lost its disabled slot"
		return false
	Hud._button(window,_held,false)
	if not error.is_empty() or not _press(0): return false
	var closed := await Players._wait(check, ui, world, false)
	if closed.has("failure"):
		error = closed.failure
		return false
	for snapshot in evidence.windows:
		if not Players._expired(check.session.epoch, snapshot.native.view):
			error = "Closed peer window accepted stale picks"
			return false
	if evidence.commands != ACTIONS or evidence.operations != OPERATIONS or not skin.pending.is_empty() \
			or not skin.captured.is_empty() or check.session._alloy_renderer.stats().chat.sent != evidence.sent:
		error = "Unexpected player, party, or chat requests in the isolated peer visit"
		return false
	evidence.legacyIdle = Players._legacy_idle(skin)
	evidence.closed = true
	evidence.stale = true
	return error.is_empty() and evidence.legacyIdle

static func run(owner_check, gameplay_ui, visit_world) -> Dictionary:
	var trial := new()
	trial.check = owner_check
	trial.ui = gameplay_ui
	trial.world = visit_world
	trial.skin = gameplay_ui.desktop.players_frame
	trial.driver = trial.skin.alloy_header
	trial.window = owner_check.session.root
	var desktop = gameplay_ui.desktop
	desktop.request.connect(trial._capture)
	var ok := await trial._trial()
	if is_instance_valid(desktop): desktop.request.disconnect(trial._capture)
	if not ok:
		if trial._current():
			trial.evidence.latest = trial.check.session._alloy_renderer.stats().get("players")
			trial.evidence.pendingCount = trial.skin.pending.size()
		trial.evidence.failure = trial.error if not trial.error.is_empty() else "Isolated peer check failed after hits " + str(trial.evidence.hits)
	return trial.evidence
