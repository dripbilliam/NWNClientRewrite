extends RefCounted
## Solo extension of the isolated Players visit. The controls for acting on a
## second player are checked for their disabled state, never pressed.
const Party = preload("res://tools/alloy/party_member_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const BACKEND := &"NwnAlloy"
const ICONS := {0:"", 2:"ir_invite", 3:"ir_leave", 4:"ir_transleader", 5:"ir_chat"}
const REFS := {1:7993, 6:-1, 7:7994, 8:7995, 9:7996, 10:-1}

static func _scope(check, ui, world) -> bool:
	return is_instance_valid(check) and check.is_processing() and not check.session.closing \
			and is_instance_valid(ui) and check.session.gameplay_ui == ui and ui.presentation_admitted \
			and Party._scope(check, check.session, world, check._visit) \
			and ui.desktop.actor_id == world.controlled_id and ui.desktop.generation == check.session.epoch

static func _legacy_idle(skin) -> bool:
	if not is_instance_valid(skin) or skin.is_processing(): return false
	var panel = skin.panel
	var driver = skin.alloy_header
	var popup = skin.popup
	if not is_instance_valid(panel) or panel.native_skin != skin or "list" in panel or panel.has_method("clear_rows") \
			or panel.window_column != null or panel.content != null or not is_instance_valid(panel.alloy_inputs) \
			or panel.alloy_inputs.get_parent() != panel or not is_instance_valid(driver) or driver._buttons.size() != 6 \
			or not is_instance_valid(popup) or popup.owner_frame != skin or not is_instance_valid(popup.alloy) \
			or popup.is_processing_input() or popup.is_processing(): return false
	for field in ["frame", "assets", "stage", "scroll", "bar", "tree", "help_label", "pvp_label",
			"models", "layouts", "jobs", "requested", "definition", "buttons", "cards", "images"]:
		if field in skin: return false
	for field in ["panel", "body", "check_button", "checkbox_label", "buttons", "layout_ready"]:
		if field in popup: return false
	for slot in driver._buttons:
		var button = driver._buttons[slot]
		if not is_instance_valid(button) or button.get_class() != "BaseButton" or button.get_child_count(true) != 0 \
				or button.get_parent() != panel.alloy_inputs or button.slot != slot or not button.hit.is_valid(): return false
	for type in ["Button","Label","RichTextLabel","TextureRect","ScrollContainer"]:
		if not panel.find_children("*", type, true, false).is_empty(): return false
	return true

static func _wait(check, ui, world, opened: bool) -> Dictionary:
	var skin = ui.desktop.players_frame
	var panel = skin.panel
	for i in 120:
		await RenderingServer.frame_post_draw
		if not _scope(check, ui, world) or Time.get_ticks_msec() >= check.deadline:
			return {"failure":"Players visit expired"}
		if not skin.failure.is_empty(): return {"failure":skin.failure}
		if not _legacy_idle(skin): return {"failure":"Legacy Players resources or controls became active"}
		var driver = skin.alloy_header
		var current: Variant = check.session._alloy_renderer.stats().get("players")
		if not opened:
			if current == null and driver.view < 0 and driver.rows == null and not skin.layout_ready \
					and not panel.visible and not panel.wanted and panel.view_id < 0:
				if skin.admission_ready() or not driver._owner.is_empty() or driver._lifetime != -1 or driver._record != -1:
					return {"failure":"A closed Players view retained its admission or player record"}
				return {}
			continue
		if i == 0 or current == null or not panel.is_visible_in_tree() or not skin.layout_ready or not skin.admission_ready() \
				or not driver.current_record(panel.view_id) or driver.rows == null or current.view != driver.view \
				or current.presents < 2 or current.rows == null or current.recipe < 0: continue
		# A post-draw callback can still carry the view from before the title drag.
		var origin: Vector2 = panel.get_global_transform_with_canvas().origin
		var bottom := roundi(panel.get_viewport().get_visible_rect().size.y) - roundi(origin.y) - int(driver._height)
		if current.x != roundi(origin.x) or current.y != bottom: continue
		if current.owner != world.controlled_id: return {"failure":"Players was opened by another owner"}
		if current.buttons.any(func(button): return button.recipe < 0): continue
		return current
	return {"failure":"Players presentation or withdrawal did not settle"}

static func open_ready(check, ui, world) -> Dictionary:
	if not _scope(check,ui,world) or not ui.panel_ready("pvp") or ui.desktop.players.wanted \
			or not _legacy_idle(ui.desktop.players_frame) or check.session._alloy_renderer.stats().get("players") != null:
		return {"failure":"Expected a closed Players panel in the current isolated visit"}
	ui.desktop.panel("pvp")
	if not ui.desktop.players.wanted or ui.desktop.players.view_id < 0:
		return {"failure":"Players panel open was rejected"}
	return await _wait(check, ui, world, true)

static func _verify(ui, current: Dictionary, caption: String) -> String:
	var skin = ui.desktop.players_frame
	if not skin.rows().is_empty() or not skin.panel.rows.is_empty() or skin.selected != -1 \
			or not skin.pending.is_empty() or skin.invitation() >= 0 or not skin.help_text.is_empty() \
			or not skin.alloy_header.rows._buttons.is_empty():
		return "Players did not exclude self or retained a pending peer action"
	if current.scene == 0 or current.camera == 0 or current.panel == 0 or current.list == 0 \
			or current.buttons.size() != ICONS.size() or current.labels.size() != REFS.size():
		return "Missing native Players scene or controls"
	for index in ICONS.size():
		var slot: int = ICONS.keys()[index]
		var button: Dictionary = current.buttons[index]
		var input: BaseButton = skin.alloy_header._buttons[slot]
		if button.slot != slot or button.button == 0 or button.parent != current.panel or button.icon != ICONS[slot] \
				or button.model != ("ctl_btn_x" if slot == 0 else "ctl_ig_btn_icon") \
				or button.enabled != (slot == 0) or input.disabled != (slot != 0) \
				or button.clip != ("up" if slot == 0 else "disabled"):
			return "Unexpected solo Players button " + str(button)
	for index in REFS.size():
		var slot: int = REFS.keys()[index]
		var label: Dictionary = current.labels[index]
		var expected := caption if slot == 6 else ""
		if REFS[slot] >= 0: expected = ui.text.raw({"strRef":REFS[slot]})
		if label.slot != slot or label.parent != current.panel or label.text == 0 or label.labelRef != REFS[slot] \
				or label.caption != expected or (slot != 10 and (expected.is_empty() or label.vertices <= 0)) \
				or (slot == 1 and expected != skin.panel.title) or (slot == 6 and expected != skin.pvp_caption()):
			return "Incorrect Players text or attachment " + str(label)
	var rows: Dictionary = current.rows
	var rail: Variant = rows.rail
	if rows.scene == 0 or rows.camera == 0 or rows.viewport != 330 or rows.step != 31 \
			or rows.total != 0 or rows.top != 0 or not rows.items.is_empty() \
			or rail == null or rail.bar == 0 or rail.parent != current.list or rail.up == 0 or rail.down == 0 or rail.thumbPart < 0:
		return "Invalid empty Players viewport or scrollbar " + str(rows)
	return ""

static func _expired(generation: int, view: int) -> bool:
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"pvp_pick", generation, view, 0, 0)
	return hit is String and not hit.is_empty()

static func _window(check, ui, world, evidence: Dictionary) -> Dictionary:
	var current := await open_ready(check, ui, world)
	if current.has("failure"): return current
	var skin = ui.desktop.players_frame
	var panel = skin.panel
	var driver = skin.alloy_header
	var receipt := {"lifetime":panel.players_lifetime, "record":panel.view_id, "view":driver.view,
			"native":current, "hits":[], "moved":[0,0]}
	var issue := _verify(ui, current, evidence.caption)
	if not issue.is_empty(): return {"failure":issue}
	var first: bool = evidence.panels.is_empty()
	if not first:
		var old: Dictionary = evidence.panels[0]
		if old.lifetime >= receipt.lifetime or old.record >= receipt.record or old.view >= receipt.view \
				or not _expired(check.session.epoch, old.view):
			return {"failure":"Reopening Players reused a retired window or accepted its picks"}
	var window: Window = check.session.root
	for slot in [1,2,3,4,5,16,0]:
		var target: Control = driver.rows.body if slot == 16 else driver._buttons[slot]
		var point := target.get_global_transform_with_canvas() * (target.size * 0.5)
		Pointer._move(window, point)
		var hit: int = driver.pick(point)
		if hit != slot or not ui.desktop.blocks_pointer(point) or not ui.chat._stock_gui_hit(point, false) \
				or (slot == 16 and not ui.chat._stock_gui_hit(point, true)) \
				or (slot in [0,1] and window.gui_get_hovered_control() != target):
			return {"failure":"Players slot %d picked %d at %s, hover %s" % [slot,hit,point,window.gui_get_hovered_control()]}
		receipt.hits.append(hit)
		if slot == 1 and first:
			var origin: Vector2 = panel.global_position
			var motion := InputEventMouseMotion.new()
			motion.relative = Vector2(20,25)
			motion.position = point + motion.relative
			motion.global_position = motion.position
			motion.button_mask = MOUSE_BUTTON_MASK_LEFT
			Hud._button(window, point, true)
			window.push_input(motion, true)
			Hud._button(window, motion.position, false)
			if panel.dragging or not panel.global_position.is_equal_approx(origin + motion.relative):
				return {"failure":"Picked Players title did not move the window"}
			var moved := await _wait(check, ui, world, true)
			if moved.has("failure"): return moved
			if moved.view != current.view or moved.scene != current.scene or moved.panel != current.panel \
					or panel.view_id != receipt.record or moved.x != current.x + 20 or moved.y != current.y - 25:
				return {"failure":"Players title drag lost the native view or camera position"}
			var moved_hit: int = driver.pick(point + Vector2(20,25))
			if moved_hit != 1: return {"failure":"Moved Players title picked slot %d" % moved_hit}
			receipt.movedCamera = [moved.x,moved.y]
			receipt.moved = [int(panel.global_position.x - origin.x), int(panel.global_position.y - origin.y)]
		elif slot == 0:
			Hud._button(window, point, true)
			Hud._button(window, point, false)
			if panel.wanted: return {"failure":"The native close button left Players open"}
	var released := await _wait(check, ui, world, false)
	if released.has("failure"): return released
	if not _expired(check.session.epoch, receipt.view):
		return {"failure":"A retired Players view accepted a pick"}
	receipt.closed = true
	receipt.stale = true
	return receipt

static func run(check, ui, world) -> Dictionary:
	if not _scope(check, ui, world) or check.step != "players panel" or check.result.actor != world.controlled_id \
			or not ui.desktop.players.settings_path.replace("\\","/").contains("/players-trials/"):
		return {"failure":"Missing isolated Players visit or manual placement profile"}
	var state: Dictionary = check.session._alloy_renderer.stats()
	var desktop = ui.desktop
	var skin = desktop.players_frame
	var players: Array = desktop.state.get("players", [])
	if state.get("partyPanel") == null or state.chat == null or not state.chat.active or state.chat.roster != 1 \
			or state.chat.keyboard or state.chat.editing or players.size() != 1 \
			or not players[0] is Array or players[0].size() != 2 or not players[0][1] is Dictionary:
		return {"failure":"Expected a disclosed single-player roster"}
	var player: Dictionary = players[0][1]
	if int(players[0][0]) < 0 or player.get("isDM", player.get("dm", false)) or \
			(int(player.get("objectId",-1)) != world.controlled_id and int(player.get("character",{}).get("id",-1)) != world.controlled_id):
		return {"failure":"The only disclosed player is not the controlled Wizard"}
	var area: Dictionary = desktop.state.get("area", {})
	var pvp := int(area.get("pvp",-1))
	if pvp not in [0,1,2] or int(area.get("id",-1)) != world.area_id:
		return {"failure":"No current area PvP disclosure"}
	var prefix: String = ui.text.raw({"strRef":0x1f51})
	var mode: String = ui.text.raw({"strRef":[0x1f53,0x1f52,0x1f54][pvp]})
	if prefix.is_empty() or mode.is_empty(): return {"failure":"Missing PvP talk table text"}
	var evidence := {"owner":world.controlled_id, "playerId":int(players[0][0]), "roster":players.size(),
			"pvp":pvp, "caption":prefix + ": " + mode, "panels":[]}
	var serial: int = skin.serial
	var sent := []
	var capture := func(message: Dictionary):
		if message.get("kind","") in ["native-players","native-party","native-player-attitude","native-chat-party","chat"]:
			sent.append(message.kind)
	desktop.request.connect(capture)
	for i in 2:
		var receipt := await _window(check, ui, world, evidence)
		if receipt.has("failure"):
			evidence = receipt
			break
		evidence.panels.append(receipt)
	if is_instance_valid(desktop): desktop.request.disconnect(capture)
	if evidence.has("failure"): return evidence
	if not sent.is_empty() or skin.serial != serial or not skin.pending.is_empty():
		return {"failure":"Unexpected player action during solo checks"}
	evidence.commands = sent.size()
	evidence.legacyIdle = _legacy_idle(skin)
	return evidence
