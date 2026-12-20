extends "res://tools/alloy/live_check.gd"
## Functional GodotJournal2 visit only. All four quest transitions must
## originate in the original server. Never create journal records locally.
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const MODELS := ["ctl_btn_x", "ctl_jnl_btn_tab", "ctl_jnl_btn_tab2", "ctl_jnl_btn_tab3"]
const KEY := "native_journal"
var _visit := {}
var _receipt := {}
var _panel
var _skin

func _ready() -> void:
	result.merge({"kind":"journal", "endpoint":"127.0.0.1:5135", "fixtureRequests":0, "states":[], "panels":[]}, true)
	super._ready()
	if not is_processing(): return
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_JOURNAL_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		_fail("Expected the isolated functional journal visit")

func _enter(world, ui, state: Dictionary) -> void:
	if not is_instance_valid(world) or not world.ready_for_control() or not is_instance_valid(ui) or not ui.presentation_admitted: return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	if state.get("partyPanel") == null or state.chat == null or not state.chat.active or state.chat.roster != 1 \
			or ui.desktop.actor_id != world.controlled_id or not ui.panel_ready("journal"): return
	_visit = {"epoch":session.epoch,"connection":session.session_connection,"area_id":world.area_id,"controlled":{"id":world.controlled_id}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or session.session_connection != previous_connection:
		_fail("Expected the isolated wizard and connection")
		return
	result.actor = world.controlled_id
	result.generation = session.epoch
	_panel = ui.desktop.journal
	_skin = ui.desktop.journal_frame
	if _panel.wanted or _skin.assets != null or not _skin.jobs.is_empty() or not _skin.models.is_empty() \
			or state.get("journal") != null or _skin.alloy_header == null or _panel.alloy_inputs == null:
		_fail("The hidden journal started legacy asset preparation or a native scene")
		return
	if not _panel.settings_path.replace("\\","/").contains("/journal-trials/"):
		_fail("Missing isolated notes path")
		return
	_open()

func _open() -> void:
	_skin.desktop.panel("journal")
	if not _panel.wanted:
		_fail("Journal open was rejected")
		return
	_receipt = {"owner":result.actor, "lifetime":_panel.journal_lifetime, "closed":false, "pages":[], "views":[], "hits":[]}
	result.panels.append(_receipt)
	_advance("journal open")

func _legacy_idle() -> bool:
	if _panel.window_column != null or _panel.body != null or _panel.scroll != null or _skin.title != null \
			or _skin.layouts.has("jnl_panel") or _skin.models.has("pnl_jnl_panel") or _skin.definition.has("main"): return false
	for name in MODELS:
		if _skin.models.has(name): return false
	for button in [_panel.close_button, _skin.alloy_header.title] + _panel.tabs.slice(0,3):
		if button.text != "" or button.icon != null or _skin.frame.button_geometry.has(button.get_instance_id()): return false
	return true

func _header(current: Dictionary) -> String:
	var page: int = _panel.page
	if not _legacy_idle(): return "A duplicate Godot journal header is still active"
	if current.owner != result.actor or current.page != page or current.scene == 0 or current.camera == 0 \
			or current.panel == 0 or current.title == 0 or current.vertices <= 0 or current.titleRef != 10562 \
			or current.caption.is_empty() or current.caption != _panel.title or current.buttons.size() != MODELS.size() \
			or _panel.journal_lifetime != _receipt.lifetime:
		return "Invalid CX journal owner or title " + str(current)
	for i in MODELS.size():
		var button: Dictionary = current.buttons[i]
		var expected: String = "up" if i == 0 else ("checkedup" if i == page + 1 else "uncheckedup")
		if button.model != MODELS[i] or button.button == 0 or button.index != i or button.clip != expected \
				or button.parent != (current.panel if i < 2 else current.buttons[i-1].button):
			return "Invalid journal attachment " + str(button)
	if _receipt.pages.is_empty():
		for field in ["view","scene","panel","title","titleRef","caption","presents","buttons"]: _receipt[field] = current[field]
	elif current.scene != _receipt.scene or current.panel != _receipt.panel or current.title != _receipt.title:
		return "A page change replaced the journal shell"
	if _receipt.views.is_empty() or _receipt.views.back() != current.view: _receipt.views.append(current.view)
	if _receipt.pages.is_empty() or _receipt.pages.back() != page: _receipt.pages.append(page)
	return ""

func _hit(slot: int) -> String:
	var driver = _skin.alloy_header
	var button: Button = _panel.close_button if slot == 0 else (driver.title if slot == 4 else _panel.tabs[slot - 1])
	var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
	var window: Window = session.root
	Pointer._move(window, point)
	var picked: int = driver.pick(point)
	if picked != slot or window.gui_get_hovered_control() != button or not _skin.desktop.blocks_pointer(point) \
			or not _skin.desktop.owner_ui.chat._stock_gui_hit(point, false):
		return "Journal hit %d picked %d at %s, hover %s expected %s" % [slot,picked,point,window.gui_get_hovered_control(),button]
	_receipt.hits.append(slot)
	if slot == 4 and result.panels.size() == 2:
		var before: Vector2 = _panel.global_position
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(20, 25)
		motion.position = point + motion.relative
		motion.global_position = motion.position
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		Hud._button(window, point, true)
		window.push_input(motion, true)
		Hud._button(window, motion.position, false)
		if _panel.dragging or not _panel.global_position.is_equal_approx(before + motion.relative):
			return "Manual placement failed to move the journal from its picked title"
		_receipt.moved = true
	elif slot != 4:
		Hud._button(window, point, true)
		Hud._button(window, point, false)
		if (slot == 0 and _panel.wanted) or (slot != 0 and _panel.page != slot - 1):
			return "The picked control did not receive the journal action " + str(slot)
	return ""

func _send_stage(number: int) -> void:
	_skin.desktop.command({"kind":"chat", "channel":1, "text":"-native-journal-" + str(number)})
	result.fixtureRequests += 1
	_advance("quest " + str(number), 30)

func _act() -> String:
	var journal: Dictionary = _skin.desktop.state.get("journal", {})
	if not journal.get("loaded", false): return ""
	var record: Dictionary = _skin.model.records.get(KEY, {}).get("source", {})
	var entries: Array = _panel.state.entries.filter(func(row): return row.key == KEY)
	var issue := ""
	match step:
		"journal open":
			if not record.is_empty() or not entries.is_empty() or _panel.page != 0: return "Nonempty isolated journal"
			issue = _hit(4)
			if not issue.is_empty(): return issue
			if result.panels.size() == 1: _send_stage(1)
			else: _advance("journal moved")
		"journal moved":
			return _close_header()
		"quest 1", "quest 2":
			var stage := 1 if step == "quest 1" else 2
			if record.get("state") != stage or entries.size() != 1: return ""
			var row: Dictionary = entries[0]
			if row.title.text != "NATIVE_JOURNAL_QUEST" or row.priority != 3 or not row.description.text.contains("NATIVE_JOURNAL_STAGE_" + str(stage)):
				return "Unexpected authored journal stage " + str(row)
			result.states.append(stage)
			_send_stage(stage + 1)
		"quest 3":
			if not record.get("completed", false) or not entries.is_empty(): return ""
			issue = _hit(2)
			if issue.is_empty(): _advance("completed tab")
		"completed tab":
			if record.get("state") != 3 or entries.size() != 1 or not entries[0].completed: return ""
			result.states.append(3)
			_send_stage(0)
		"quest 0":
			if not record.is_empty() or not entries.is_empty(): return ""
			result.states.append(0)
			issue = _hit(3)
			if issue.is_empty(): _advance("notes tab")
		"notes tab":
			# The extra Messages action is outside the three installed tabs.
			_panel.tabs[3].pressed.emit()
			if _panel.page != 3: return "Messages action did not switch pages"
			_advance("messages page")
		"messages page":
			issue = _hit(1)
			if issue.is_empty(): _advance("quest tab")
		"quest tab":
			return _close_header()
	return issue

func _close_header() -> String:
	var issue := _hit(0)
	if issue.is_empty(): _advance("journal closed")
	return issue

func _closed(current: Variant) -> void:
	if current != null or _panel.visible or _skin.alloy_header.view != -1: return
	for old in _receipt.views:
		var picked: Variant = ClassDB.class_call_static(&"NwnAlloy", &"journal_pick", session.epoch, int(old), 0, 0)
		if not picked is String or picked.is_empty():
			_fail("A retired journal still accepts picks")
			return
	var retired: Variant = ClassDB.class_call_static(&"NwnAlloy", &"journal_open",
			session.epoch, int(_receipt.views.back()), result.actor, 0)
	if not retired is String or retired.is_empty():
		_fail("A delayed journal admission revived a retired view")
		return
	_receipt.closed = true
	if result.panels.size() == 1:
		# The isolated session exercises both stock slots and manual placement.
		_skin.desktop.owner_ui.set_native_window_placement(false)
		_open()
	else:
		result.legacyIdle = _legacy_idle()
		result.stale = true
		_advance("disconnect")

func _finish_journal() -> void:
	var lobby = session.character_lobby
	var menu = session.render_menu
	if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false) or is_instance_valid(session.world) \
			or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) \
			or not menu.pregame.main.is_visible_in_tree(): return
	var state: Dictionary = session._alloy_renderer.stats()
	if state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
			or state.journal != null or state.textures != 0 or state.textureReferences != 0 or state.actors != 0:
		_fail("Journal visit did not release its native session")
		return
	result.final = state
	result.success = true
	_advance("disconnected")
	set_process(false)
	session.shutdown()

func _process(delta: float) -> void:
	if session.closing: return
	if step in ["main menu", "multiplayer", "direct connect", "character chooser", "disconnect"]:
		super._process(delta)
		return
	if Time.get_ticks_msec() >= deadline:
		_fail("Journal timeout waiting for " + step)
		return
	if step == "return to menu":
		_finish_journal()
		return
	var world = session.world
	var ui = session.gameplay_ui
	var state: Dictionary = session._alloy_renderer.stats()
	if step == "enter world":
		_enter(world, ui, state)
		return
	if not PartyMemberCheck._scope(self, session, world, _visit) or not is_instance_valid(ui) \
			or state.generation != result.generation or state.faults != 0 or ui.desktop.journal != _panel:
		_fail("The journal lost the isolated wizard")
		return
	var current: Variant = state.get("journal")
	if step == "journal closed":
		_closed(current)
		return
	if not _skin.failure.is_empty():
		_fail(_skin.failure)
		return
	if not current is Dictionary or current.view != _skin.alloy_header.view or current.presents < 2 \
			or not _skin.alloy_header.current_record(_panel.view_id) or not _panel.is_visible_in_tree() \
			or not _skin.display_ready() or state.chat.keyboard or state.chat.editing: return
	var issue := _header(current)
	if issue.is_empty(): issue = _act()
	if not issue.is_empty(): _fail(issue)
