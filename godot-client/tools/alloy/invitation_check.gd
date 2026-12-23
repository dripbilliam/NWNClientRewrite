extends RefCounted
## Functional check for a real second participant in the isolated Players fixture.
## Only window input answers an invitation. The fixture peer operates its own PC.
const Players = preload("res://tools/alloy/players_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const BACKEND := &"NwnAlloy"
const ANSWERS := {"replies":["reject","accept","ignore"],"withdraw":[],"preference":["reject"],"escape":["ignore"],"hidden":[]}
var answers: Array
const LABELS := {0:0x104d6,1:0x1051a,2:66775,4:0x104d8,5:66777}

var check
var ui
var world
var skin
var popup
var driver
var window: Window
var error := ""
var evidence := {"operations":[], "commands":[], "windows":[], "party":[]}
var _held := Vector2.ZERO

func _current() -> bool:
	return Players._scope(check,ui,world) and check.step == "players panel" and check.result.actor == world.controlled_id \
			and ui.desktop.players_frame == skin and not skin.closed and not skin.panel.wanted \
			and skin.popup == popup and popup.alloy == driver and driver != null and driver._popup == popup \
			and skin.panel.settings_path.replace("\\","/").contains("/players-trials/") and Players._legacy_idle(skin)

func _capture(message: Dictionary) -> void:
	var kind: String = message.get("kind","")
	if kind == "test-players-peer":
		evidence.operations.append(message.operation)
		return
	if kind in ["chat","native-chat-party","native-players","native-player-attitude"]:
		error = "Unexpected chat or Players request during invitation check"
		return
	if kind != "native-party": return
	var i: int = evidence.commands.size()
	if i >= answers.size() or evidence.windows.size() != i + 1 or message.operation != answers[i] \
			or message.actorId != evidence.owner or message.generation != check.session.epoch or message.areaId != world.area_id \
			or message.targetId != evidence.characterId or message.targetId != skin.invitation() \
			or message.get("noticeSerial",-1) != evidence.windows[i].native.notice or message.get("inviterPlayerId",-1) != evidence.playerId \
			or message.has("playerId") or not skin.pending.get(message.requestId,{}).get("popup",false):
		error = "Stale or unscoped party action from the invitation popup"
		return
	evidence.commands.append({"operation":message.operation,"requestId":message.requestId,
			"targetId":message.targetId,"notice":message.noticeSerial})

func _command(operation: String) -> void:
	if _current() and error.is_empty():
		ui.desktop.command({"kind":"test-players-peer","operation":operation})

func _peer() -> bool:
	var rows: Array = skin.rows()
	if rows.size() != 1: return false
	var row: Dictionary = rows[0]
	if row.self or row.dm or row.account != "NativeBarterPartner" or row.playerId == check.result.solo.playerId:
		error = "Unexpected party invitation sender"
		return false
	for id in [row.objectId,row.characterId]:
		if id < 0 or id > 0xffffffff or id in [world.controlled_id,0x7f000000]: return false
	for key in ["playerId","objectId","characterId"]:
		if evidence.get(key,row[key]) != row[key]:
			error = "Invitation sender changed during the trial"
			return false
		evidence[key] = row[key]
	return true

func _presented(native: Dictionary, notice: Dictionary, held: bool) -> bool:
	if not popup.wanted or popup.pending_id >= 0 or popup.seen != notice.serial \
			or popup.state.get("inviter",-1) != evidence.characterId or popup.state.get("notice",-1) != notice.serial \
			or popup.state.get("scope",[]) != skin.scope() or not is_instance_valid(driver.panel) \
			or not driver.panel.is_visible_in_tree() or driver.view != native.view or driver._buttons.size() != 4 \
			or native.owner != evidence.owner or native.inviter != evidence.characterId or native.notice != notice.serial \
			or native.pending or native.checkedState or native.presents < 2 or native.recipe < 0 \
			or native.buttons.size() != 4 or native.labels.size() != LABELS.size(): return false
	for type in ["Button","Label","RichTextLabel","TextureRect"]:
		if not driver.panel.find_children("*",type,true,false).is_empty():
			error = "Godot still owns invitation art"
			return false
	for b in native.buttons:
		var slot := int(b.slot)
		if b.slot != slot or not driver._buttons.has(slot): return false
		var control: BaseButton = driver._buttons[slot]
		if not b.enabled or b.recipe < 0 or control.disabled or not control.is_visible_in_tree() \
				or control.get_class() != "BaseButton" or control.get_child_count(true) != 0 \
				or control.slot != slot or not control.hit.is_valid() or not driver.panel.is_ancestor_of(control): return false
		if held and b.slot == 0 and (b.clip != "down" or not control.is_pressed()): return false
	for label in native.labels:
		if label.labelRef != LABELS.get(int(label.slot),-1) or label.vertices <= 0: return false
		var expected: String = ui.text.raw({"strRef":int(label.labelRef)})
		if label.slot == 4:
			expected = ui.text.resolve({"strRef":int(label.labelRef)},evidence.owner,{"localCustomTokens":{0:notice.name}})
			if not expected.contains(notice.name): return false
		if expected.is_empty() or label.caption != expected: return false
	return true

func _expired(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(BACKEND, &"invite_pick", check.session.epoch, view, 0, 0)
	return result is String and not result.is_empty()

func _settle(phase: String, opening := false) -> bool:
	print("ALLOY party invitation • ", phase)
	var expires := Time.get_ticks_msec() + (60000 if phase == "ready" else 15000)
	var departed := phase == "departed"
	while _current() and error.is_empty() and Time.get_ticks_msec() < expires:
		await RenderingServer.frame_post_draw
		if not _current() or not error.is_empty(): break
		var state: Dictionary = check.session._alloy_renderer.stats()
		if state.chat == null or state.chat.sent != 0 or state.players != null or not skin.failure.is_empty() or not skin.help_text.is_empty():
			error = "Unexpected send or failed invitation at " + phase + " " + skin.help_text
			return false
		if not skin.pending.is_empty() or popup.pending_id >= 0 or state.chat.roster != (1 if departed else 2) \
				or ui.desktop.state.players.size() != state.chat.roster: continue
		if departed:
			if not skin.rows().is_empty(): continue
		elif not _peer(): continue
		var native: Variant = state.get("invitation")
		var notice: Variant = ui.desktop.state.get("partyInviteNotice")
		var party: Array = ui.desktop.state.get("party",[])
		var member := party.any(func(entry): return entry.id == evidence.characterId)
		var revision := int(ui.desktop.state.get("partyListRevision",-1))
		if member != (phase == "accept" and not opening) or revision < 0: continue
		if opening:
			if native == null or not notice is Dictionary or str(notice.name).is_empty() \
					or skin.invitation() != evidence.characterId or not _presented(native,notice,phase == "held"): continue
			if phase == "held":
				if native.view != evidence.windows.back().native.view: return false
				evidence.held = native
				return true
			if not evidence.windows.is_empty():
				var previous: Dictionary = evidence.windows.back().native
				if native.notice <= previous.notice or native.view <= previous.view or not _expired(previous.view):
					error = "A new invitation reused a retired notice or view"
					return false
			evidence.windows.append({"phase":phase,"name":notice.name,"native":native,"hits":[]})
			return true
		if native != null or popup.wanted or driver.view >= 0 or is_instance_valid(driver.panel) or not driver._buttons.is_empty(): continue
		if driver._generation != -1 or driver._notice != -1 or driver._captured != -1 or driver._pixel.is_valid():
			error = "Retired invitation retained its notice or input capture"
			return false
		if phase == "disabled":
			if popup.enabled or not notice is Dictionary or notice.serial <= evidence.windows.back().native.notice \
					or popup.seen != notice.serial or skin.invitation() != evidence.characterId: continue
			evidence.disabledNotice = notice.serial
		elif not departed and skin.invitation() >= 0: continue
		if phase in ["accept","split"] and revision <= evidence.party.back().revision: continue
		if phase in answers or departed:
			var receipt: Dictionary = evidence.windows.back()
			if not _expired(receipt.native.view):
				error = "Retired invitation accepted a stale pick"
				return false
			receipt.stale = true
		evidence.party.append({"phase":phase,"revision":revision,"member":member,"inviter":skin.invitation()})
		return true
	if error.is_empty(): error = "Invitation state not reached at " + phase
	return false

func _hidden() -> bool:
	# Let both the notice and the replicated invitation arrive without an
	# observing popup. The server can keep the flag after deleting the sender.
	if ui.gui_suspended or not ui.presentation_enabled: return false
	evidence.hidden = []
	ui.set_gui_suspended(true)
	for phase in ["suspended","received","removed","restored","restored","restored","restored"]:
		var restored: bool = phase == "restored"
		var departed: bool = restored or phase == "removed"
		var expires := Time.get_ticks_msec() + 15000
		while true:
			await RenderingServer.frame_post_draw
			if not _current() or not error.is_empty(): return false
			if Time.get_ticks_msec() >= expires:
				error = "Hidden invitation state not reached at " + phase
				return false
			var state: Dictionary = check.session._alloy_renderer.stats()
			var data: Dictionary = ui.desktop.state
			var party: Array = data.get("party",[])
			var member := party.any(func(entry): return entry.id == evidence.characterId)
			if ui.gui_suspended == restored or ui.presentation_enabled != restored or member \
					or state.players != null or state.invitation != null or (state.chat != null and state.chat.sent != 0) \
					or not skin.pending.is_empty() or not skin.failure.is_empty() or not skin.help_text.is_empty() \
					or popup.pending_id >= 0 or popup.wanted or popup.seen >= 0 or driver._publication != 0 \
					or driver.view >= 0 or is_instance_valid(driver.panel) or not driver._buttons.is_empty():
				error = "Unexpected popup, party change or action at " + phase
				return false
			var notice: Variant = data.get("partyInviteNotice")
			var inviter: int = skin.invitation()
			if departed:
				if not restored and data.players.size() == 2 and _peer(): continue
				if data.players.size() != 1 or data.players[0][0] != check.result.solo.playerId \
						or not skin.rows().is_empty() or notice != null or inviter not in [-1,evidence.characterId]:
					error = "Departed sender retained an eligible invitation at " + phase
					return false
			elif data.players.size() != 2 or not _peer(): return false
			if phase == "suspended":
				if state.partyPanel != null: continue
				if notice != null or inviter >= 0: return false
			elif phase == "received":
				if not notice is Dictionary or inviter != evidence.characterId: continue
				if notice.get("serial",0) <= 0 or str(notice.get("name","")).is_empty() \
						or notice.get("inviter",-1) != inviter or notice.get("inviterPlayerId",-1) != evidence.playerId: return false
			if restored:
				if state.partyPanel == null or state.chat == null or state.chat.roster != 1: continue
				if state.partyPanel.owner != evidence.owner: return false
				if state.partyPanel.presents <= evidence.hidden.back().panelPresents: continue
			elif state.partyPanel != null: return false
			evidence.hidden.append({"phase":phase,"suspended":ui.gui_suspended,"roster":data.players.size(),
					"inviter":inviter,"notice":notice,"view":driver.view,"publications":driver._publication,
					"pending":popup.pending_id,"panelPresents":state.partyPanel.presents if restored else 0})
			if phase == "suspended": _command("invite")
			elif phase == "received": _command("close")
			elif phase == "removed":
				evidence.party.append({"phase":"departed","revision":data.get("partyListRevision",-1),
						"member":member,"inviter":inviter})
				ui.set_gui_suspended(false)
			break
	return true

func _move_invitation() -> bool:
	var panel = driver.panel
	var origin: Vector2 = panel.get_global_transform_with_canvas().origin
	var point := origin + Vector2(panel.size.x * 0.5, 9)
	var previous: Dictionary = evidence.windows.back().native
	Pointer._move(window,point)
	if driver.pick(point) != 6 or window.gui_get_hovered_control() != panel:
		error = "Missing CX invitation backing hit for dragging"
		return false
	var offset := Vector2(17,11)
	var motion := InputEventMouseMotion.new()
	motion.relative = offset
	motion.position = point + offset
	motion.global_position = motion.position
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	Hud._button(window,point,true)
	window.push_input(motion,true)
	Hud._button(window,point+offset,false)
	if panel.dragging or not panel.get_global_transform_with_canvas().origin.is_equal_approx(origin + offset):
		error = "CX invitation backing did not move the input window"
		return false
	for i in 120:
		await RenderingServer.frame_post_draw
		if not _current() or not popup.current_notice(): return false
		var current: Variant = check.session._alloy_renderer.stats().invitation
		if current == null or current.view != previous.view or current.panel != previous.panel: return false
		if current.x != previous.x + 17 or current.y != previous.y - 11 or current.presents < 2: continue
		var hit: int = driver.pick(point+offset)
		if hit != 6: return false
		evidence.moved = [current.view,current.x,current.y,hit]
		return true
	error = "CX did not present the moved invitation"
	return false

func _preference() -> bool:
	# Only the trial's own private settings file may receive a preference write.
	var path: String = popup.preferences.preference_path.replace("\\","/")
	var folder: String = skin.panel.settings_path.replace("\\","/").get_base_dir()
	if not folder.contains("/players-trials/") or path != folder.path_join("native-options.cfg"): return false
	var config := ConfigFile.new()
	if config.load(path) != OK or config.get_value("graphics.movies.intro","enabled",true) != false: return false
	var checkbox: BaseButton = driver._buttons[3]
	var point := checkbox.get_global_transform_with_canvas() * (checkbox.size * 0.5)
	Pointer._move(window,point)
	if window.gui_get_hovered_control() != checkbox or driver.pick(point) != 3: return false
	Hud._button(window,point,true)
	Hud._button(window,point,false)
	if popup.enabled or popup.preferences.party_invite_popup or not popup.current_notice(): return false
	config.clear()
	if config.load(path) != OK or config.get_value("ui.party.invite-popup","enabled",true) != false \
			or config.get_value("graphics.movies.intro","enabled",true) != false: return false
	evidence.preferenceSaved = true
	for i in 60:
		await RenderingServer.frame_post_draw
		if not _current() or not error.is_empty() or not popup.current_notice(): return false
		var current: Variant = check.session._alloy_renderer.stats().invitation
		if current == null or current.view != evidence.windows.back().native.view: return false
		if current.checkedState and current.buttons[3].clip in ["checkedup","checkedhilite"]:
			evidence.checked = current
			return true
	return false

func _press(slot: int, hold: bool) -> bool:
	if not _current() or not error.is_empty() or driver.view != evidence.windows.back().native.view: return false
	var hit: Array = evidence.windows.back().hits
	for index in [0,1,2,3,4,5]:
		var rect: Variant = driver._bounds(index)
		if not rect is Rect2 or not rect.has_area(): return false
		var point: Vector2 = driver.panel.get_global_transform_with_canvas() * rect.get_center()
		var picked: int = driver.pick(point)
		if picked != (3 if index == 5 else index):
			error = "Invitation slot %d picked %d" % [index,picked]
			return false
		hit.append(picked)
	if evidence.variant == "escape":
		evidence.windows.back().pressed = "escape"
		preload("res://tools/alloy/chat_check.gd")._key(window, KEY_ESCAPE)
		return error.is_empty()
	var control: BaseButton = driver._buttons[slot]
	var at := control.get_global_transform_with_canvas() * (control.size * 0.5)
	Pointer._move(window,at)
	if control.disabled or driver.pick(at) != slot or window.gui_get_hovered_control() != control \
			or not ui.desktop.blocks_pointer(at) or not ui.chat._stock_gui_hit(at,false):
		error = "No active CX invitation button " + str(slot)
		return false
	evidence.windows.back().pressed = slot
	Hud._button(window,at,true)
	if hold:
		_held = at
	else:
		Hud._button(window,at,false)
	return error.is_empty()

func _trial() -> bool:
	if not _current() or check.result.kind != "players" or check.result.solo.get("commands",-1) != 0 \
			or OS.get_environment("NWNANALOG_ALLOY_PLAYERS_INVITES") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_PLAYERS_PEER") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_PLAYERS_CHECK") != "1":
		error = "Required isolated Players solo check or invitation mode missing"
		return false
	evidence.variant = OS.get_environment("NWNANALOG_ALLOY_PLAYERS_INVITE_CASE")
	if not ANSWERS.has(evidence.variant) or not popup.enabled: return false
	answers = ANSWERS[evidence.variant]
	evidence.owner = world.controlled_id
	_command("start")
	if not await _settle("ready"): return false
	for phase in answers:
		_command("invite")
		if not await _settle(phase,true): return false
		if evidence.variant == "replies" and phase == "reject" and not await _move_invitation(): return false
		if evidence.variant == "preference" and not await _preference():
			error = "Invitation checkbox did not persist inside the isolated trial"
			return false
		if not _press({"reject":2,"accept":0,"ignore":1}[phase],false): return false
		if evidence.commands.size() != evidence.windows.size() or not await _settle(phase): return false
		if phase == "accept":
			_command("leave")
			if not await _settle("split"): return false
	if evidence.variant == "withdraw":
		_command("invite")
		if not await _settle("withdraw",true) or not _press(0,true) or not await _settle("held",true): return false
	elif evidence.variant == "preference":
		_command("invite")
		if not await _settle("disabled"): return false
	if evidence.variant == "hidden":
		var ok := await _hidden()
		if is_instance_valid(ui) and ui.gui_suspended: ui.set_gui_suspended(false)
		if not ok: return false
	else:
		_command("close")
		if not await _settle("departed"): return false
	var serial: int = skin.serial
	if evidence.variant == "withdraw": Hud._button(window,_held,false)
	await RenderingServer.frame_post_draw
	if not _current() or not error.is_empty() or skin.serial != serial or not skin.pending.is_empty() \
			or evidence.commands.size() != answers.size(): return false
	var last: Dictionary = check.session._alloy_renderer.stats()
	evidence.legacyIdle = Players._legacy_idle(skin)
	evidence.closed = last.get("invitation") == null and driver.view < 0 and not popup.wanted
	evidence.sent = last.chat.sent
	if evidence.variant == "withdraw": evidence.releaseBlocked = true
	return evidence.closed and evidence.legacyIdle and evidence.sent == 0

static func run(owner_check, gameplay_ui, visit_world) -> Dictionary:
	var trial := new()
	trial.check = owner_check
	trial.ui = gameplay_ui
	trial.world = visit_world
	trial.skin = gameplay_ui.desktop.players_frame
	trial.popup = trial.skin.popup
	trial.driver = trial.popup.alloy
	trial.window = owner_check.session.root
	var desktop = gameplay_ui.desktop
	desktop.request.connect(trial._capture)
	var ok := await trial._trial()
	if is_instance_valid(desktop): desktop.request.disconnect(trial._capture)
	if not ok:
		trial.evidence.failure = trial.error if not trial.error.is_empty() else "Invitation scope, input or teardown failed"
		if trial._current():
			trial.evidence.latest = trial.check.session._alloy_renderer.stats().get("invitation")
			trial.evidence.pending = trial.skin.pending.size()
			trial.evidence.inviter = trial.skin.invitation()
	return trial.evidence
