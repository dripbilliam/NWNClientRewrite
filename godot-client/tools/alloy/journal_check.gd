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
	result.merge({"kind":"journal", "endpoint":"127.0.0.1:5135", "fixtureRequests":0, "wheel":[], "states":[], "panels":[]}, true)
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
	if _panel.wanted or state.get("journal") != null or not _legacy_idle() or _skin.alloy_header.view != -1:
		_fail("The hidden journal started legacy asset preparation or a native scene")
		return
	if not _panel.settings_path.replace("\\","/").contains("/journal-trials/"):
		_fail("Missing isolated notes path")
		return
	ui.journal_sent.connect(_sent)
	_open()

func _sent(receipt: Dictionary) -> void:
	if receipt.connection != _visit.connection or receipt.generation != _visit.epoch or receipt.areaId != _visit.area_id \
			or receipt.actorId != result.actor or receipt.lifetime != _receipt.lifetime or not receipt.sent \
			or _receipt.sends >= 2 or receipt.open != (_receipt.sends == 0):
		_fail("Unexpected journal send receipt " + str(receipt))
		return
	_receipt.sends += 1

func _open() -> void:
	_skin.desktop.panel("journal")
	if not _panel.wanted:
		_fail("Journal open was rejected")
		return
	_receipt = {"owner":result.actor, "lifetime":_panel.journal_lifetime, "closed":false, "sends":0, "pages":[], "views":[], "hits":[], "pagesShown":[]}
	result.panels.append(_receipt)
	_advance("journal open")

func _legacy_idle() -> bool:
	if not is_instance_valid(_panel) or not is_instance_valid(_skin) or _skin.panel != _panel \
			or _panel.native_skin != _skin or _panel.window_column != null or _panel.content != null \
			or not is_instance_valid(_panel.alloy_inputs) or _panel.alloy_inputs.get_parent() != _panel \
			or not is_instance_valid(_skin.alloy_header) or _skin.alloy_header._buttons.size() != 9: return false
	for field in ["body", "scroll", "scroll_restore_pending", "scroll_restore_revision"]:
		if field in _panel: return false
	if _panel.has_method("clear_body") or _panel.has_method("defer_scroll_restore"): return false
	for field in ["frame", "assets", "requested", "jobs", "layouts", "models", "definition", "image_requests",
			"title", "stage", "page_image", "notes_image", "quest_scroll", "tree", "notes_scroll", "edit",
			"notes_ready", "note_notice", "quest_bar", "notes_bar", "quest_bar_host", "notes_bar_host",
			"row_controls", "sort_controls"]:
		if field in _skin: return false
	for button in _skin.alloy_header._buttons.values():
		if not is_instance_valid(button) or button.get_class() != "BaseButton" or button.get_child_count(true) != 0 \
				or button.get_parent() != _panel.alloy_inputs or not button.hit.is_valid(): return false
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
	for radio in current.body.buttons:
		var localized: String = _skin.text_owner.raw({"strRef":int(radio.labelRef)})
		if localized.is_empty() or radio.caption != localized:
			return "CX clipped a journal sort caption " + str([radio.caption, localized])
	if _receipt.pages.is_empty():
		if result.panels.size() == 1:
			var chat: Rect2 = _skin.desktop.owner_ui.chat.main_window_bounds()
			var journal: Rect2 = _panel.get_global_rect()
			if not _panel.stock_window_position or not chat.has_area() or chat.intersects(journal):
				return "CX chat overlaps the first automatic journal slot " + str([chat, journal])
			_receipt.placement = {"chat":[chat.position.x,chat.size.x],"journal":[journal.position.x,journal.size.x]}
		for field in ["view","scene","panel","title","titleRef","caption","presents","buttons"]: _receipt[field] = current[field]
	elif current.scene != _receipt.scene or current.panel != _receipt.panel or current.title != _receipt.title:
		return "A page change replaced the journal shell"
	if _receipt.views.is_empty() or _receipt.views.back() != current.view:
		_receipt.views.append(current.view)
		_receipt.pagesShown.append({"view":current.view, "page":page, "presents":current.presents,
				"body":current.body, "rows":current.rows, "rail":current.rail, "notes":current.notes})
	if _receipt.pages.is_empty() or _receipt.pages.back() != page: _receipt.pages.append(page)
	return ""

func _hit(slot: int) -> String:
	var driver = _skin.alloy_header
	var button: BaseButton = driver.rows._buttons[slot - 32] if slot >= 32 else driver._buttons[slot]
	if button.get_class() != "BaseButton" or button.get_child_count(true) != 0: return "Unexpected journal button artwork"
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
		if (slot == 0 and _panel.wanted) or (slot in [1,2,3] and _panel.page != slot - 1) \
				or (slot == 7 and _panel.page != 3) or (slot in [8,9,10] and _skin.model.modes[_panel.page] != slot - 8) \
				or (slot == 32 and not _skin.model.records[KEY].expanded):
			return "The picked control did not receive the journal action " + str(slot)
	return ""

func _send_stage(number: int) -> void:
	_skin.desktop.command({"kind":"chat", "channel":1, "text":"-native-journal-" + str(number)})
	result.fixtureRequests += 1
	_advance("quest " + str(number), 30)

func _ready_page(current: Dictionary) -> bool:
	var body: Dictionary = current.body
	if body.messages.recipe < 0 or body.messages.vertices <= 0: return false
	if current.page == 2:
		return current.notes != null and current.notes.recipe >= 0 and current.rail != null
	if body.recipe < 0 or current.rows == null or current.rail == null: return false
	for radio in body.buttons:
		if radio.recipe < 0 or radio.vertices <= 0: return false
	for item in current.rows.items:
		if item.recipe < 0 or item.titleVertices <= 0 or (item.expanded and item.textVertices <= 0): return false
	return true

func _scroll(current: Dictionary) -> String:
	var rows: Dictionary = current.rows
	var driver = _skin.alloy_header
	var thumb: Variant = driver._bounds(19)
	var first: Variant = driver._bounds(32)
	var box: Variant = driver._bounds(16)
	if not thumb is Rect2 or not first is Rect2 or not box is Rect2: return "Missing CX scroll bounds"
	var point: Vector2 = _panel.get_global_transform_with_canvas() * box.get_center()
	var window: Window = session.root
	Pointer._move(window, point)
	if driver.pick(point) != 16 or window.gui_get_hovered_control() != driver.rows.body \
			or not _skin.desktop.owner_ui.chat._stock_gui_hit(point, true): return "Missing CX journal wheel hit"
	var expected := mini(rows.total - rows.viewport, 3 * int(rows.step)) if step == "scroll down" else 0
	if not result.wheel.is_empty() and result.wheel.back().present >= current.presents: return ""
	if rows.top != expected: return "Unexpected journal scroll offset " + str([rows.top,expected])
	result.wheel.append({"view":current.view,"present":current.presents,"top":rows.top,
			"thumb":thumb.position.y, "first":first.position.y, "scene":rows.scene})
	if step == "scroll up":
		_send_stage(3)
	else:
		var down := step == "quest 2"
		preload("res://tools/alloy/sheet_check.gd")._wheel(window, point, MOUSE_BUTTON_WHEEL_DOWN if down else MOUSE_BUTTON_WHEEL_UP)
		_advance("scroll down" if down else "scroll up")
	return ""

func _note_text(current: Dictionary, value: String, selected := false) -> bool:
	var actual: Variant = ClassDB.class_call_static(&"NwnAlloy", &"journal_note_text", session.epoch, int(current.view), 2, int(selected))
	return actual is Array and actual.size() == 1 and actual[0] == value

func _note_key(code: Key, unicode := 0, shift := false, ctrl := false) -> void:
	for down in [true,false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.unicode = unicode if down else 0
		event.shift_pressed = shift
		event.ctrl_pressed = ctrl
		event.pressed = down
		session.root.push_input(event,true)

# Only runs inside the disposable journal-trials profile checked on entry.
func _restore_selection(world, before: Dictionary) -> String:
	var header = _skin.alloy_header
	var editor = header.notes
	var identity: String = _skin.notes.key
	var same := func(state: Dictionary) -> bool:
		var live: Variant = state.get("journal")
		return live is Dictionary and live.view == before.view and live.scene == before.scene and live.camera == before.camera \
				and live.notes is Dictionary and live.notes.text == before.notes.text and live.notes.editor == before.notes.editor \
				and is_instance_valid(editor) and header.notes == editor and editor.current() and _skin.notes.key == identity \
				and _panel.journal_lifetime == _receipt.lifetime and _receipt.sends == 1
	var hidden := func() -> bool: return not header._pixel.is_valid() and not editor._input_ready()
	var resumed := func(state: Dictionary) -> bool:
		return state.journal.presents > before.presents and state.journal.notes.focus and state.journal.notes.vertices > 0 \
				and editor.body.has_focus() and editor._input_ready()
	var intact := func() -> bool:
		return _note_text(before, "ij") and _note_text(before, "j", true) and _skin.notes.value == "ij"
	_receipt.restore = {"scene":before.scene, "edit":before.notes.text}
	return await preload("res://tools/alloy/map_note_check.gd").check_selection(
			self, world, _visit, _receipt.restore, same, hidden, resumed, intact)

func _edit_notes(current: Dictionary) -> String:
	var control: Control = _skin.alloy_header.notes.body
	var note: Dictionary = current.notes
	if not control.has_focus() or not note.focus or not control.get_meta(&"alloy_edit",false) \
			or control is TextEdit or control is LineEdit or _skin.notes.key.is_empty():
		return "Missing CX journal edit focus " + str(note)
	var sample := "i\n".repeat(30) + "j"
	var file: String = _skin.notes.directory.path_join(_skin.notes.key + ".txt")
	if step == "notes tab":
		if FileAccess.file_exists(file) or not _note_text(current, ""): return "Expected a new trial note"
		var point := control.get_global_transform_with_canvas() * (control.size * 0.5)
		Pointer._move(session.root,point)
		if _skin.alloy_header.pick(point) != 16 or session.root.gui_get_hovered_control() != control \
				or not _skin.desktop.owner_ui.chat._stock_gui_hit(point,true): return "Missing native notes hit"
		Hud._button(session.root,point,true)
		Hud._button(session.root,point,false)
		_receipt.hits.append(16)
		_note_key(KEY_I,105)
		_note_key(KEY_J,106)
		_note_key(KEY_LEFT,0,true)
		if not _note_text(current,"ij") or not _note_text(current,"j",true):
			return "Journal edit or Shift-Left selection missed its CX document"
		_advance("selected note")
	elif step == "selected note":
		if note.anchor == note.caret or note.vertices <= 0: return "No CX journal selection"
		_receipt.selected = note
		# Outside all single-byte game tables. The current selection and file must survive.
		_note_key(KEY_UNKNOWN,0x1f30d)
		_advance("invalid note character")
	elif step == "invalid note character":
		if note.notice == 0 or note.noticeVertices <= 0 or note.anchor != 2 or note.caret != 1 \
				or not _note_text(current,"ij") or not _note_text(current,"j",true) or _skin.notes.value != "ij":
			return "Unsupported character changed the journal selection or missed the CX notice " + str(note)
		_receipt.rejected = note
		_note_key(KEY_BACKSPACE)
		if not _note_text(current,"i"): return "CX journal selection was not deleted"
		for i in 30:
			_note_key(KEY_ENTER,10)
			_note_key(KEY_J if i == 29 else KEY_I,106 if i == 29 else 105)
		if not _note_text(current,sample) or _skin.notes.value != sample: return "Incomplete multiline CX journal edit"
		_note_key(KEY_HOME,0,false,true)
		_advance("note home")
	elif step == "note home":
		if note.caret != 0 or note.length != sample.length() or note.top != 0 or note.total <= note.viewport:
			return "Journal Ctrl-Home or overflow failed " + str(note)
		if note.notice != 0: return "A valid note retained the invalid-input notice"
		_receipt.home = note
		var point := control.get_global_transform_with_canvas() * (control.size * 0.5)
		Pointer._move(session.root,point)
		if _skin.alloy_header.pick(point) != 16 or session.root.gui_get_hovered_control() != control:
			return "Missing native multiline notes hit"
		Hud._button(session.root,point,true)
		Hud._button(session.root,point,false)
		_advance("note clicked")
	elif step == "note clicked":
		if note.caret <= 0 or note.caret >= sample.length() or note.anchor >= 0 or not _note_text(current,sample):
			return "CX did not move the journal caret to the clicked line " + str(note)
		_receipt.clicked = note
		_note_key(KEY_END,0,false,true)
		_advance("note end")
	elif step == "note end":
		if note.caret != sample.length() or note.top <= 0 or not _note_text(current,sample):
			return "Journal Ctrl-End failed " + str(note)
		_receipt.end = note
		var original: int = _panel.view_id
		_skin.desktop.refresh_journal(2)
		if original == _panel.view_id: return "A live journal refresh did not publish a new record"
		_advance("note refreshed")
	elif step == "note refreshed":
		if note.text != _receipt.end.text or note.caret != _receipt.end.caret or not _note_text(current,sample):
			return "A journal refresh discarded the live document"
		_receipt.retained = note.text
		var issue := _hit(7)
		if not issue.is_empty(): return issue
		if _skin.notes.writes < 1 or not _skin.notes.drafts.is_empty() or not FileAccess.file_exists(file) \
				or FileAccess.get_file_as_string(file) != sample: return "Journal text did not persist in the isolated profile"
		_receipt.saved = true
		_advance("messages page")
	elif step == "restored note":
		if not _note_text(current,sample) or note.text == result.panels[0].end.text or note.vertices <= 0:
			return "A fresh CX journal editor did not restore local text"
		_receipt.restored = note
		return _close_header()
	return ""

func _act(current: Dictionary) -> String:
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
			if result.panels.size() == 2:
				_advance("journal moved")
			else:
				issue = _hit(9)
				if issue.is_empty(): _advance("name sort")
		"name sort", "priority sort", "date sort":
			if current.body.sort != {"name sort":1, "priority sort":2, "date sort":0}[step]:
				return "CX did not check the requested sort button"
			if step == "date sort":
				_send_stage(1)
			else:
				issue = _hit(10 if step == "name sort" else 8)
				if issue.is_empty(): _advance("priority sort" if step == "name sort" else "date sort")
		"journal moved":
			issue = _hit(3)
			if issue.is_empty(): _advance("restored note")
		"quest 1", "expanded", "quest 2":
			var stage := 2 if step == "quest 2" else 1
			if record.get("state") != stage or entries.size() != 1: return ""
			var row: Dictionary = entries[0]
			if row.title != "NATIVE_JOURNAL_QUEST" or row.priority != 3 or not row.description.contains("NATIVE_JOURNAL_STAGE_" + str(stage)):
				return "Unexpected authored journal stage " + str(row)
			if current.rows.items.size() != 1 or current.rows.items[0].expanded != (step != "quest 1"):
				return "Expected one posted CX quest with its current expansion state"
			if step == "quest 1":
				issue = _hit(32)
				if issue.is_empty(): _advance("expanded")
			else:
				result.states.append(stage)
				if stage == 2 and current.rows.total > current.rows.viewport: return _scroll(current)
				_send_stage(stage + 1)
		"scroll down", "scroll up":
			return _scroll(current)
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
		"notes tab", "selected note", "invalid note character", "note home", "note clicked", "note end", "note refreshed", "restored note":
			return _edit_notes(current)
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
	# A disconnect may interrupt pending actions. Wait for both real sends
	# on this lifetime before reopening or retiring the connection.
	if _receipt.sends != 2: return
	if current != null or _panel.visible or _skin.alloy_header.view != -1: return
	if not _legacy_idle() or _skin.alloy_header.rows != null or _skin.alloy_header.notes != null:
		_fail("Closed journal retained its document, list or a legacy renderer")
		return
	for old in _receipt.views:
		var old_doc: Variant = ClassDB.class_call_static(&"NwnAlloy", &"journal_note_text", session.epoch, int(old), 2, 0)
		if not old_doc is String or old_doc.is_empty():
			_fail("A retired journal note still accepts reads")
			return
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"journal_rows",
				session.epoch, int(old), 0, 0, 0, -1, -1)
		if not stale is String or stale.is_empty():
			_fail("A retired view accepted a row update")
			return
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
	var state: Dictionary = session._alloy_renderer.retired_stats()
	if state.is_empty() or state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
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
	if step == "restoring note": return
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
	if not _ready_page(current):
		if current.presents >= 120: _fail("Missing CX journal page after presentation " + str(current))
		return
	if step == "selected note" and not _receipt.has("restore"):
		_advance("restoring note", 20)
		var error := await _restore_selection(world, current)
		if session.closing or not is_processing(): return
		if not error.is_empty(): _fail(error)
		else: _advance("selected note")
		return
	var issue := _header(current)
	if issue.is_empty(): issue = _act(current)
	if not issue.is_empty(): _fail(issue)
