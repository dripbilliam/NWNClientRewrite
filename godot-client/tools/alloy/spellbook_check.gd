extends RefCounted

## The enclosing visit owns cancellation and deadlines. The additional cast
## and spent-slot round trip requires explicit opt-in on the isolated rejoin.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const BOOK := 8
const QUICKCAST := 16
const RADIAL := 32
const KEYS := 2

# In v0.18.6 the wheel and context menu suppress shortcuts while leaving
# gameplay keys available. Only an active editor claims the keyboard.
static func _popup_keys() -> int:
	return 0 if ClassDB.class_has_method(&"NwnAlloy", &"cx_spell_catalog") else KEYS

static func _exclusive(desktop) -> bool:
	for field in ["book", "book_frame", "quickcast", "preparation", "preparation_check_at", "book_class",
			"book_level", "book_meta", "family_path", "family_domain", "book_search_rows", "book_search_source",
			"book_search_presented", "spellbook_warmup_released_world", "spellbook_prime_generation", "spellbook_prime_actor"]:
		if field in desktop: return false
	for method in ["entry_spellbook_warmup_allowed", "prime_entry_spellbook_icons", "refresh_book",
			"refresh_spellbook_search", "refresh_spellbook_tools", "book_tools_request", "pump_spellbook_loadout",
			"bind_book_art", "prepare_spell"]:
		if desktop.has_method(method): return false
	return true

static func _current(run, world, visit: Dictionary, cx, view: int) -> bool:
	return not run.session.closing and run._same_visit(world, visit) and is_instance_valid(cx) \
		and is_instance_valid(run.session.gameplay_ui) and cx == run.session.gameplay_ui.desktop.alloy_spells and cx.installed \
		and cx.generation == visit.epoch and cx.view == view and cx._current()

static func _sample(run, world, visit: Dictionary, cx, label: String, flags: int, drawing := -1) -> String:
	var proof: Dictionary = visit.spellbook
	proof.waiting = label
	var renderer = run.session._alloy_renderer
	var before: int = renderer.stats().presents
	var previous: Array = proof.draws
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not _current(run, world, visit, cx, int(proof.view)) or renderer != run.session._alloy_renderer:
			return "Changed spellbook owner during " + label
		if not _exclusive(cx.desktop): return "Legacy spellbook or Quickcast active during " + label
		var state: Dictionary = renderer.stats()
		var panel: Variant = state.get("spells")
		if state.generation != visit.epoch or state.faults != 0 or not panel is Dictionary \
				or panel.view != proof.view or panel.generation != visit.epoch or panel.player != world.controlled_id:
			return "Lost native spellbook session during %s: %s" % [label, panel]
		proof.last = panel
		if state.presents < before + 2 or not renderer.world_presented(world, visit.epoch): continue
		var settings: Variant = panel.check.settings
		if not settings is Dictionary or not settings.radial or settings.quickcast != (label != "preferenceOff"):
			return "Unexpected CX spell preferences during " + label
		if int(panel.flags) != flags or cx.keyboard != bool(flags & KEYS) or cx.opened != bool(flags & BOOK) \
				or panel.events != 0 or not cx.desktop.target.is_empty():
			return "Unexpected spellbook state during %s flags=%d pending=%d draws=%s" % [label, panel.flags, panel.events, panel.draws]
		if (flags & KEYS) and not cx.ui.key_bindings.blocked():
			return "Gameplay keyboard still active during " + label
		if (flags & (MENU | RADIAL)) and _popup_keys() == 0:
			if not state.get("interact") is Dictionary or not state.interact.get("mouse") is Dictionary:
				return "Missing CX keyboard and shortcut state during " + label
			if state.interact.mouse.keyboard or not state.interact.mouse.suppressed or cx.ui.key_bindings.blocked():
				return "CX spell popup lost shortcut suppression or blocked gameplay keys during " + label
		if not panel.draws is Array or panel.draws.size() != 4: return "Missing CX spell draw evidence"
		if drawing >= 0:
			var classes: Array = cx.desktop.actor().replicated.stats.classes
			if panel.classes <= 0 or panel.classes > classes.size() or panel.icons <= 0 or panel.ready <= 0 \
					or panel.spells != cx.ui.text.tables.spells.orderedRows.size():
				return "Incomplete installed spell snapshot during %s: %s" % [label, panel]
		# CascadeMenu starts its fade at zero on the first recorded frame.
		# Do not click a row until CX has submitted visible glyphs and owns its hit.
		if flags & MENU:
			var menu: Variant = panel.check.menu
			if not menu is Dictionary or menu.vertices <= 0 or menu.rows.any(func(r): return r.vertices <= 0 or not r.hit):
				continue
		if not previous.is_empty():
			for i in 4:
				if i == 3 and (flags & MENU):
					if panel.draws[i] <= previous[i]: return "CX context did not draw during " + label
					continue
				if i != drawing and panel.draws[i] != previous[i]:
					return "Unexpected spell draw during %s: %s -> %s" % [label, previous, panel.draws]
			if drawing >= 0 and panel.draws[drawing] <= previous[drawing]: continue
		proof.draws = panel.draws.duplicate()
		proof.samples[label] = panel
		return ""
	return "No submitted CX spell draw or aligned presentation during " + label

static func _command(run, world, visit: Dictionary, cx, text: String) -> String:
	var root: Window = run.session.root
	var state: Dictionary = run.session._alloy_renderer.stats()
	var chat: Dictionary = state.chat
	if text not in state.spells.check.localCommands:
		return "CX cannot handle %s locally. Enable general.commands=1 in the private trial profile." % text
	if chat.editing or chat.length != 0: return "Occupied CX chat before spell command"
	Keyboard._key(root, KEY_ENTER)
	for i in text.length():
		Keyboard._key(root, text.to_upper().unicode_at(i) as Key, text.unicode_at(i))
	var typed := await Keyboard._sample(run, world, visit, true, text.length(), chat.view)
	if typed.is_empty() or not _current(run, world, visit, cx, int(visit.spellbook.view)):
		return "CX chat did not receive spell command " + text
	var current: Dictionary = run.session._alloy_renderer.stats().spells
	if text not in current.check.localCommands:
		Keyboard._key(root, KEY_ESCAPE)
		return "CX command availability changed during typing"
	visit.spellbook.draws = current.draws.duplicate()
	Keyboard._key(root, KEY_ENTER)
	var closed := await Keyboard._sample(run, world, visit, false, 0, chat.view)
	if closed.is_empty() or closed.sent != chat.sent: return "Spell command did not stay local " + text
	visit.spellbook.get_or_add("commands", []).append(text)
	return ""

# Live loopback Wizard only. Match a drawn CX icon, inspect the resulting menu,
# and confirm the server's playerState update before treating a cast as spent.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const LIGHT := 100
const MENU := 64

static func _light_points(panel: Dictionary) -> Array:
	return panel.check.points.filter(func(p): return p.spell == LIGHT and p.icon.to_lower() == "is_light")

static func _click(cx, point: Dictionary, button: MouseButton) -> bool:
	var root: Window = cx.get_window()
	var at := root.get_final_transform().affine_inverse() * Vector2(point.x + 0.5, point.y + 0.5)
	if not root.has_focus() or not cx.blocks_pointer(at): return false
	if button in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		Pointer.Tips._move(root, at)
	Pointer._button(root, at, true, button)
	Pointer._button(root, at, false, button)
	return true

static func _row(menu: Dictionary, tag: String) -> Dictionary:
	var rows: Array = menu.rows.filter(func(r): return r.tag == tag)
	if rows.size() != 1 or rows[0].disabled or rows[0].child or not rows[0].hit or rows[0].vertices <= 0: return {}
	return rows[0]

static func _menu(run, world, visit: Dictionary, cx, point: Dictionary, label: String, owner: int) -> String:
	if not _click(cx, point, MOUSE_BUTTON_RIGHT): return "CX missed the spell icon at " + label
	var issue := await _sample(run, world, visit, cx, label, owner | MENU | _popup_keys(), 0 if owner == BOOK else 1)
	if not issue.is_empty(): return issue
	var menu: Variant = visit.spellbook.last.check.menu
	if not menu is Dictionary or menu.depth != 1 or menu.vertices <= 0 or _row(menu, "self").is_empty():
		return "Missing CX spell context rows at %s: %s" % [label, menu]
	return ""

static func _memory(cx) -> Array:
	return cx.desktop.actor().get("playerState", {}).get("spellbooks", {}).get("0", {}).get("memorized", {}).get("0", [])

static func _matches(panel: Dictionary, memory: Array, uses: int) -> bool:
	var entries: Array = panel.check.entries.filter(func(r): return r.classIndex == 0 and r.level == 0 and r.spell == LIGHT)
	if entries.size() != 1 or entries[0].uses != uses or entries[0].hostile or entries[0].child \
			or entries[0].domain != 0 or entries[0].meta != 0 or not (int(entries[0].mask) & 1): return false
	var slots: Array = panel.check.slots.filter(func(r): return r.classIndex == 0 and r.level == 0)
	if slots.size() != memory.size(): return false
	for index in slots.size():
		var slot: Dictionary = slots[index]
		if slot.slot != index: return false
		if memory[index] == null:
			if slot.spell != -1: return false
		elif slot.spell != memory[index].spell or slot.ready != bool(memory[index].ready) \
				or slot.domain != bool(memory[index].domain) or slot.meta != memory[index].metamagic: return false
	return true

static func _ledger(run, world, visit: Dictionary, cx, label: String, flags: int, expected: Array) -> String:
	var proof: Dictionary = visit.spellbook
	proof.waiting = label
	for frame in 400:
		await RenderingServer.frame_post_draw
		if not _current(run, world, visit, cx, int(proof.view)) or not _exclusive(cx.desktop):
			return "Lost spell owner during " + label
		var panel: Variant = run.session._alloy_renderer.stats().spells
		if not panel is Dictionary or panel.view != proof.view or panel.flags != flags or not cx.desktop.target.is_empty():
			return "Lost native window during " + label
		var slots := _memory(cx)
		proof.last = panel
		if label == "spent" and not proof.actions.has("slot"):
			if slots.size() != expected.size(): continue
			for index in slots.size():
				if slots[index] == null or slots[index].spell != LIGHT or slots[index].ready: continue
				var spent: Array = expected.duplicate(true)
				# Preserve the received flag's type. JSON represents this byte as a
				# float and nested Dictionary equality is type-sensitive.
				if not expected[index].ready: continue
				spent[index].ready = slots[index].ready
				if spent == slots:
					proof.actions.slot = index
					expected = spent
					break
			if not proof.actions.has("slot"): continue
		if expected != slots or not _matches(panel, slots, 1): continue
		proof.actions[label] = slots.duplicate(true)
		return await _sample(run, world, visit, cx, label, flags, 0 if flags == BOOK else 1)
	return "Server and CX did not agree after %s: %s" % [label, _memory(cx)]

static func _examine_and_target(run, world, visit: Dictionary, cx) -> String:
	var proof: Dictionary = visit.spellbook
	var ui = cx.ui
	var desktop = cx.desktop
	var root: Window = run.session.root
	var observed := _light_points(proof.last)
	if observed.size() != 1: return "No unique Light entry for CX examination"
	var issue := await _menu(run, world, visit, cx, observed[0], "examineMenu", QUICKCAST)
	if not issue.is_empty(): return issue
	var row := _row(proof.last.check.menu, "examine")
	var before: int = ui.revision
	if row.is_empty() or not _click(cx, row, MOUSE_BUTTON_LEFT): return "Missing CX spell examine action"
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not _current(run, world, visit, cx, int(proof.view)): return "Lost CX owner during spell examine"
		if not ui.examine.admission_failure.is_empty(): return ui.examine.admission_failure
		if not ui.examine.allows_pointer_capture(): continue
		var state: Dictionary = ui.examine.state
		var source: String = ui.text.resolve(desktop.rules._description_source("spells", LIGHT), -1)
		if state.get("type") != "spell" or state.get("targetId") != LIGHT or state.revision <= before \
				or state.cx_title != desktop.rules.title("spells", LIGHT) or source.is_empty() or state.cx_body != source \
				or state.cx_icon.is_empty() or state.cx_icon != desktop.rules.icon("spells", LIGHT):
			return "CX examination did not reach the installed Light description"
		proof.examined = {"spell":state.targetId, "title":state.cx_title, "revision":state.revision}
		proof.examineView = {}
		issue = await preload("res://tools/alloy/examine_check.gd").close(
				run, world, visit, "spell", LIGHT, proof.examineView, Pointer._button)
		if not issue.is_empty(): return issue
		if not _current(run, world, visit, cx, int(proof.view)): return "Lost CX owner closing spell Examine"
		break
	if not proof.has("examined"): return "Spell examine did not become interactive"
	issue = await _sample(run, world, visit, cx, "examined", QUICKCAST, 1)
	if not issue.is_empty(): return issue
	# No world click. Demand the actual no-target snapshot used by CX for
	# this installed non-self spell before asking it to enter targeting.
	var points: Array = proof.last.check.points.filter(func(p): return p.spell == 181 and p.icon.to_lower() == "is_summon7")
	var entries: Array = proof.last.check.entries.filter(func(e): return e.spell == 181)
	if points.size() != 1 or entries.size() != 1 or entries[0].mask != 44 or entries[0].hostile or entries[0].child \
			or entries[0].uses != 1 or entries[0].classIndex != 0 or entries[0].meta != 0 or entries[0].domain != 0:
		return "No unambiguous installed Summon Creature VII cursor action"
	var memory: Array = desktop.actor().playerState.spellbooks["0"].memorized["7"].duplicate(true)
	issue = await _menu(run, world, visit, cx, points[0], "cursorMenu", QUICKCAST)
	if not issue.is_empty(): return issue
	row = _row(proof.last.check.menu, "cast")
	if row.is_empty() or not proof.last.check.noTarget or proof.last.target != cx.Inputs.INVALID \
			or cx._data.hovered_id() != cx.Inputs.INVALID or run.session._alloy_renderer.stats().interact.tabLock != 0:
		return "Unsafe target or no single CX cursor action"
	var casts := []
	var changes := []
	var observe := func(message: Dictionary):
		if message.get("kind") in ["native-cast","native-spell-like"]: casts.append(message)
	var target_change := func(active: bool): changes.append(active)
	desktop.request.connect(observe)
	desktop.target_changed.connect(target_change)
	var clicked := _click(cx, row, MOUSE_BUTTON_LEFT)
	var target: Dictionary = desktop.target
	var aimed: bool = clicked and is_same(cx._cursor, target) and target.get("type") == 2 and target.get("intParam") == 181 \
			and target.classIndex == 0 and target.metamagic == 0 and target.domainLevel == 0 and not desktop.target_notice.is_empty()
	if aimed:
		issue = await Pointer.target_notice(run, world, visit, desktop, proof, desktop.target_notice)
		if issue.is_empty() and _current(run, world, visit, cx, int(proof.view)) and is_same(desktop.target, target):
			Keyboard._key(root, KEY_ESCAPE)
	if is_instance_valid(desktop):
		desktop.target_changed.disconnect(target_change)
		desktop.request.disconnect(observe)
	if not issue.is_empty(): return issue
	if not aimed or not desktop.target.is_empty() or not desktop.target_notice.is_empty() or changes != [true, false] or not casts.is_empty():
		return "CX aim and Escape failed, changes %s requests %d" % [changes, casts.size()]
	issue = await Pointer.target_notice(run, world, visit, desktop, proof, "")
	if not issue.is_empty(): return issue
	issue = await _sample(run, world, visit, cx, "cursorCancelled", QUICKCAST, 1)
	if not issue.is_empty(): return issue
	if desktop.actor().playerState.spellbooks["0"].memorized["7"] != memory: return "Cursor cancellation changed the prepared spell"
	proof.cursor = {"spell":181, "changes":changes, "casts":casts.size()}
	return ""

const BarCheck = preload("res://tools/alloy/quickbar_check.gd")

static func _binding_sample(run, world, visit: Dictionary, cx, index: int, kind: int) -> Dictionary:
	var desktop = cx.desktop
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not _current(run, world, visit, cx, int(visit.spellbook.view)) or not _exclusive(desktop): return {}
		var custom: bool = desktop.quickbar.custom_quickbar()
		var native: Variant = run.session._alloy_renderer.stats().get("cxBar" if custom else "quickbar")
		if not native is Dictionary or native.owner != world.controlled_id or native.view != desktop.quickbar.quickbar_id \
				or native.presents < 2 or desktop.quick_bindings[index].type != kind: continue
		if custom:
			if not native.active or not native.visible or native.slots != 36: continue
		elif native.page != 1: continue
		if not desktop.quickbar.buttons.has(index): continue
		var button: BaseButton = desktop.quickbar.buttons[index]
		if not button.is_visible_in_tree() or not desktop.quickbar_frame.alloy_pick.is_valid(): continue
		var center := button.get_global_transform_with_canvas() * (button.size * 0.5)
		if cx.blocks_pointer(center) or desktop.quickbar_frame.alloy_pick.call(center) != index: continue
		if custom:
			var rows: Array = native.spellButtons.filter(func(r): return r.index == index)
			if kind == 2:
				if rows.size() != 1 or rows[0].spell != LIGHT or not rows[0].recorded or rows[0].count != "1": continue
			elif not rows.is_empty(): continue
			return {"view":native.view, "point":center, "icons":native.icons, "rows":rows}
		var slot: Dictionary = native.buttons[index - 12]
		if slot.index != index or (kind == 2 and (slot.count != "1" or slot.countVertices <= 0)): continue
		return {"view":native.view, "point":center, "icons":native.icons.count, "count":slot.count, "vertices":slot.countVertices}
	return {}

static func _binding(run, world, visit: Dictionary, cx, known: Dictionary) -> String:
	var trial := BarCheck.LayoutTrial.new(run, world, visit)
	var issue := trial.select(0)
	if issue.is_empty() and (await BarCheck._wait_panel(run, world, visit, 0)).is_empty():
		issue = "Stock bar not presented for spellbook drag"
	if issue.is_empty():
		issue = await _drop_binding(run, world, visit, cx, known, false)
	if issue.is_empty():
		issue = trial.select(3)
		if issue.is_empty(): issue = await BarCheck._custom(run, world, visit, 3, false)
		if issue.is_empty(): issue = await _drop_binding(run, world, visit, cx, known, true)
	issue = await trial.finish(issue)
	if not issue.is_empty(): return issue
	return await _sample(run, world, visit, cx, "bindingRestored", BOOK, 0)

static func _drop_binding(run, world, visit: Dictionary, cx, known: Dictionary, custom: bool) -> String:
	var desktop = cx.desktop
	var proof: Dictionary = visit.spellbook
	var before: Array = desktop.quick_bindings.duplicate(true)
	var index := -1
	if before.size() != 36 or (desktop.quickbar_frame.cx_bar != null) != custom:
		return "Unexpected Wizard quickbar owner or slot count"
	for i in range(12, 24):
		var slot: Dictionary = before[i]
		if slot.type == 0 and slot.intParam == 0 and slot.classIndex == 0 and slot.metamagic == 0 and slot.domainLevel == 0:
			index = i
			break
	if index == -1: return "No empty Wizard Shift slot available"
	var root: Window = run.session.root
	var bar = desktop.quickbar
	var receipt := {"index":index}
	proof.get_or_add("binding", {})["custom" if custom else "stock"] = receipt
	if not custom: BarCheck._modifier(bar, KEY_SHIFT, true)
	var old_drag := {"kind":"spell", "viewId":cx.view, "entryId":LIGHT, "spellbookOwner":cx.get_instance_id()}
	var empty := await _binding_sample(run, world, visit, cx, index, 0)
	var issue := ""
	var destination = bar.buttons.get(index) if not empty.is_empty() else null
	if empty.is_empty() or before != desktop.quick_bindings or not bar.rows[index].empty or _memory(cx) != proof.actions.spent \
			or not is_instance_valid(destination) or not destination.is_visible_in_tree():
		issue = "Shift bank did not present the empty spell destination"
	elif destination._can_drop_data(destination.size * 0.5, old_drag) or not desktop.quickbar_drag_binding(old_drag).is_empty():
		issue = "The retired spellbook payload still reaches the quickbar"
	else:
		var panel: Dictionary = run.session._alloy_renderer.stats().spells
		var start := root.get_final_transform().affine_inverse() * Vector2(known.x + 0.5, known.y + 0.5)
		if not _light_points(panel).has(known) or not cx.blocks_pointer(start):
			issue = "Lost the confirmed known Light source before drag"
		else:
			var commands := []
			var observe := func(message: Dictionary):
				if message.get("kind") == "native-quickbar-assign": commands.append(message.duplicate(true))
			receipt.legacyDropRejected = true
			desktop.request.connect(observe)
			Pointer._button(root, start, true)
			var motion := InputEventMouseMotion.new()
			motion.position = empty.point
			motion.global_position = motion.position
			motion.relative = motion.position - start
			motion.button_mask = MOUSE_BUTTON_MASK_LEFT
			root.push_input(motion, true)
			Pointer._button(root, empty.point, false)
			desktop.request.disconnect(observe)
			receipt.commands = commands
			receipt.before = empty
			var bound := await _binding_sample(run, world, visit, cx, index, 2)
			receipt.bound = bound
			if not _current(run, world, visit, cx, int(proof.view)): return "Lost the spell binding owner"
			var actual: Dictionary = desktop.quick_bindings[index]
			if actual.type != 2 or actual.intParam != LIGHT or actual.classIndex != 0 or actual.domainLevel != 0 or actual.metamagic != 0:
				issue = "CX drag did not bind Light to the empty slot"
			else:
				if commands.size() != 1 or commands[0].index != index or commands[0].actorId != desktop.actor_id \
						or commands[0].button.intParam != LIGHT or bound.is_empty() or bound.view == empty.view \
						or bound.icons != empty.icons + 1 or bar.rows[index].icon.to_lower() != "is_light":
					issue = "Missing submitted CX Light shortcut"
				# The client owns the layout. Undo just this test's new binding
				# via the same session transport and check all 36 slots.
				desktop.request.connect(observe)
				desktop.assign(index, {"type":0})
				desktop.request.disconnect(observe)
				if commands.size() != 2 or commands[1].index != index or commands[1].actorId != desktop.actor_id \
						or commands[1].button.type != 0:
					issue = "Missing CX spell shortcut clear request"
				var restored := await _binding_sample(run, world, visit, cx, index, 0)
				receipt.restored = restored
				if restored.is_empty() or restored.icons != empty.icons or before != desktop.quick_bindings \
						or _memory(cx) != proof.actions.spent: issue = "Wizard bar or spell memory did not restore"
	if is_instance_valid(bar) and not custom: BarCheck._modifier(bar, KEY_SHIFT, false)
	return issue

static func _actions(run, world, visit: Dictionary, cx) -> String:
	var proof: Dictionary = visit.spellbook
	var memory := _memory(cx).duplicate(true)
	var points := _light_points(proof.last)
	if points.size() != 1 or not _matches(proof.last, memory, 2) or memory.has(null) \
			or memory.filter(func(s): return s.spell == LIGHT and s.ready and not s.domain and s.metamagic == 0).size() != 2:
		return "Missing two ready Light slots and a unique Quickcast icon"
	proof.actions = {"before":memory}
	var issue := await _menu(run, world, visit, cx, points[0], "lightMenu", QUICKCAST)
	if not issue.is_empty(): return issue
	var action := _row(proof.last.check.menu, "self")
	if not _click(cx, action, MOUSE_BUTTON_LEFT): return "Missing Cast on Self"
	issue = await _ledger(run, world, visit, cx, "spent", QUICKCAST, memory)
	if not issue.is_empty(): return issue
	issue = await _command(run, world, visit, cx, "/qc")
	if not issue.is_empty(): return issue
	issue = await _sample(run, world, visit, cx, "afterLight", 0)
	if not issue.is_empty(): return issue
	cx.desktop.panel("spells")
	issue = await _sample(run, world, visit, cx, "memory", BOOK, 0)
	if not issue.is_empty(): return issue
	points = _light_points(proof.last)
	if points.size() != 3: return "Expected one known and two memorized copies of Light"
	var known := {}
	var cleared := false
	for i in points.size():
		if not _light_points(proof.last).has(points[i]): return "Light placement changed"
		issue = await _menu(run, world, visit, cx, points[i], "inspect%d" % i, BOOK)
		if not issue.is_empty(): return issue
		var menu: Dictionary = proof.last.check.menu
		var forget := _row(menu, "forget")
		if not menu.rows.any(func(r): return r.tag == "forget"):
			known = points[i]
		elif forget.get("label") == "Forget Spell":
			if known.is_empty() or proof.actions.spent != _memory(cx): return "No confirmed known Light entry before clearing"
			if not _click(cx, forget, MOUSE_BUTTON_LEFT): return "CX missed the spent Light menu action"
			var empty: Array = proof.actions.spent.duplicate(true)
			empty[proof.actions.slot] = null
			issue = await _ledger(run, world, visit, cx, "cleared", BOOK, empty)
			if not issue.is_empty(): return issue
			cleared = true
			break
		Keyboard._key(run.session.root, KEY_ESCAPE)
		issue = await _sample(run, world, visit, cx, "closed%d" % i, BOOK, 0)
		if not issue.is_empty(): return issue
	if not cleared or not _light_points(proof.last).has(known): return "Missing spent or known Light entry"
	if not _click(cx, known, MOUSE_BUTTON_LEFT): return "Known Light lost its book hit"
	issue = await _ledger(run, world, visit, cx, "restoredSlot", BOOK, proof.actions.spent)
	if not issue.is_empty(): return issue
	issue = await _binding(run, world, visit, cx, known)
	if not issue.is_empty(): return issue
	Keyboard._key(run.session.root, KEY_ESCAPE)
	issue = await _sample(run, world, visit, cx, "memoryClosed", 0)
	if not issue.is_empty(): return issue
	issue = await _command(run, world, visit, cx, "/qc")
	if not issue.is_empty(): return issue
	return await _sample(run, world, visit, cx, "quickcastAfterCast", QUICKCAST, 1)

static func _edit_keys(run, world, visit: Dictionary, cx) -> String:
	var root: Window = run.session.root
	var proof: Dictionary = visit.spellbook
	var panel: Dictionary = proof.last
	var window: Dictionary = panel.check.book
	var before := _light_points(panel)
	if before.size() != 3 or panel.check.level != 0: return "Missing installed Light entries before search"
	# Exercise the search field through the real viewport at the trial HUD scale.
	var field := Vector2(window.x + window.w * 0.5, window.y + window.h * 0.132)
	if not cx.blocks_pointer(root.get_final_transform().affine_inverse() * field): return "Search field lost its book hit"
	Keyboard._click(root, field)
	var typing := BOOK | KEYS | 4
	var issue := await _sample(run, world, visit, cx, "search", typing, 0)
	if not issue.is_empty(): return issue
	for i in 4: Keyboard._key(root, KEY_Z, 122)
	issue = await _sample(run, world, visit, cx, "noMatches", typing, 0)
	if not issue.is_empty(): return issue
	if _light_points(proof.last).size() >= before.size(): return "Search input did not filter the known spell column"
	Keyboard._key(root, KEY_A, 0, true)
	Keyboard._key(root, KEY_BACKSPACE)
	issue = await _sample(run, world, visit, cx, "clearedSearch", typing, 0)
	if not issue.is_empty(): return issue
	if _light_points(proof.last) != before: return "Ctrl+A and Backspace did not restore the original spell icons"
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(run, world, visit, cx, "searchClosed", BOOK, 0)
	if not issue.is_empty(): return issue
	issue = await _menu(run, world, visit, cx, before[0], "arrowMenu", BOOK)
	if not issue.is_empty(): return issue
	var hover: int = proof.last.check.menu.hover
	Keyboard._key(root, KEY_DOWN)
	issue = await _sample(run, world, visit, cx, "arrowDown", BOOK | MENU | _popup_keys(), 0)
	if not issue.is_empty(): return issue
	if _popup_keys() == 0:
		if proof.last.check.menu.hover != hover: return "CX spell menu took the gameplay arrow key"
	elif proof.last.check.menu.hover < 0 or proof.last.check.menu.hover == hover:
		return "Arrow key did not move the CX spell menu"
	Keyboard._key(root, KEY_ESCAPE)
	return await _sample(run, world, visit, cx, "arrowClosed", BOOK, 0)

static func _hotkeys(run, world, visit: Dictionary, cx) -> String:
	var root: Window = run.session.root
	if not visit.spellbook.last.check.testProfile: return "Spell binding checks require a private trial profile"
	for cmd in ["/spellbook qckey Ctrl+J", "/spellbook radkey Ctrl+K"]:
		var setup_error := await _command(run, world, visit, cx, cmd)
		if not setup_error.is_empty(): return setup_error
	var check: Dictionary = run.session._alloy_renderer.stats().spells.check
	visit.spellbook.chords = [check.qcKey, check.radKey]
	if check.qcKey.to_lower() != "ctrl+j" or check.radKey.to_lower() != "ctrl+k": return "CX did not accept the trial spell chords"
	Keyboard._key(root, KEY_J, 0, true)
	var issue := await _sample(run, world, visit, cx, "chordQuickcast", QUICKCAST, 1)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_J, 0, true)
	issue = await _sample(run, world, visit, cx, "chordQuickcastClosed", 0)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_K, 0, true)
	issue = await _sample(run, world, visit, cx, "chordWheel", RADIAL | _popup_keys(), 2)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_K, 0, true)
	return await _sample(run, world, visit, cx, "chordWheelClosed", 0)

static func _settings_sample(run, world, visit: Dictionary, cx, label: String, quickcast: bool, typing := false) -> String:
	var flags := KEYS | (QUICKCAST if quickcast else 0) | (4 if typing else 0)
	# In v0.18.6 QuickcastEnabled gates DrawQuickcast and ToggleQuickcast.
	# Turning it off retains the open bit but must submit no vertices.
	if label == "preferenceOff" and ClassDB.class_has_method(&"NwnAlloy", &"cx_spell_catalog"):
		flags |= QUICKCAST
	var issue := await _sample(run, world, visit, cx, label, flags, 1 if quickcast else -1)
	if not issue.is_empty(): return issue
	var panel: Dictionary = visit.spellbook.last.check
	var settings: Dictionary = panel.settings
	if not panel.testProfile or panel.menu != null or not settings.open or not settings.keyboard \
			or not settings.suppress or settings.editing != typing or settings.vertices <= 0:
		return "CX settings lost its private profile, draw or input owner during " + label
	return ""

static func _capture_key(run, world, visit: Dictionary, cx, box: String, label: String) -> String:
	# CX may have reflowed the list after a warning or restored its prior
	# offset on reopen. Wheel over the live list and re-query the key box.
	for turn in 32:
		var settings: Dictionary = visit.spellbook.last.check.settings
		var row: Variant = settings[box]
		if not settings.keyboard or settings.waiting or not row is Dictionary:
			return "Unavailable CX key control for " + label
		if row.hit:
			if not _click(cx, row, MOUSE_BUTTON_LEFT): return "Missed CX key control for " + label
			var issue := await _settings_sample(run, world, visit, cx, label, false)
			if not issue.is_empty(): return issue
			var captured: Dictionary = visit.spellbook.last.check.settings
			var active: Variant = captured[box]
			if not captured.waiting or captured.warning != null or not active is Dictionary \
					or not active.waiting or not active.hit or active.keyText != "Press a key":
				return "CX did not capture a key for " + label
			return ""
		var column: Dictionary = settings.column
		var down: bool = row.y > column.y
		if not _click(cx, column, MOUSE_BUTTON_WHEEL_DOWN if down else MOUSE_BUTTON_WHEEL_UP):
			return "Missed the CX settings column for " + label
		var step := await _settings_sample(run, world, visit, cx, label + "Wheel" + str(turn), false)
		if not step.is_empty(): return step
		var after: float = visit.spellbook.last.check.settings.column.offset
		if (down and after <= column.offset) or (not down and after >= column.offset):
			return "CX list stopped before reaching " + label
	return "Could not reach the CX key control for " + label

static func _bind_and_decline(run, world, visit: Dictionary, cx) -> String:
	var root: Window = run.session.root
	var proof: Dictionary = visit.spellbook
	if not proof.last.check.testProfile or proof.last.check.qcKey != "" or proof.last.check.radKey != "":
		return "Key capture needs two unbound controls in the private CX profile"
	var issue := await _capture_key(run, world, visit, cx, "qcBox", "quickcastKeyCapture")
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_F8, 0, true)
	issue = await _settings_sample(run, world, visit, cx, "quickcastKeyBound", false)
	if not issue.is_empty(): return issue
	var bound: Dictionary = proof.last.check
	if bound.qcKey != "Ctrl+F8" or bound.radKey != "" or bound.settings.waiting \
			or bound.settings.warning != null or bound.settings.qcBox.keyText != bound.qcKey:
		return "Quickcast did not bind Ctrl+F8 in CX"
	issue = await _capture_key(run, world, visit, cx, "radBox", "radialKeyCapture")
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_F8, 0, true)
	issue = await _settings_sample(run, world, visit, cx, "radialKeyConflict", false)
	if not issue.is_empty(): return issue
	var conflict: Dictionary = proof.last.check
	var warning: Variant = conflict.settings.warning
	if not conflict.settings.waiting or not conflict.settings.radBox.waiting \
			or conflict.settings.radBox.keyText != bound.qcKey or not warning is String \
			or not warning.contains(bound.qcKey) or not warning.contains("Toggle Quickcast") \
			or conflict.qcKey != bound.qcKey or conflict.radKey != "":
		return "CX did not retain the conflicting chord behind its warning"
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _settings_sample(run, world, visit, cx, "radialKeyDeclined", false)
	if not issue.is_empty(): return issue
	var declined: Dictionary = proof.last.check
	if declined.settings.waiting or declined.settings.warning != null or declined.qcKey != bound.qcKey \
			or declined.radKey != "" or declined.settings.radBox.keyText != "Unbound":
		return "Escape did not preserve the original CX binding"
	if OS.get_environment("NWNANALOG_ALLOY_INTERACT_CHECK") == "1":
		issue = await _capture_key(run, world, visit, cx, "radBox", "gameKeyCapture")
		if not issue.is_empty(): return issue
		Keyboard._key(root, KEY_W)
		issue = await _settings_sample(run, world, visit, cx, "gameKeyConflict", false)
		if not issue.is_empty(): return issue
		var ui = run.session.gameplay_ui
		var expected := ""
		for row in ui.key_bindings.active.normal.rows:
			if row.action == 90: expected = ui.text.raw({"strRef":int(row.strRef)})
		var conflict_text: Variant = proof.last.check.settings.warning
		if expected.is_empty() or not conflict_text is String or not conflict_text.contains(expected) \
				or not proof.last.check.settings.waiting or proof.last.check.radKey != "":
			return "Missing CX game key conflict for W " + str([conflict_text, expected])
		proof.gameKeyConflict = conflict_text
		Keyboard._key(root, KEY_ESCAPE)
		issue = await _settings_sample(run, world, visit, cx, "gameKeyDeclined", false)
		if not issue.is_empty(): return issue
		if proof.last.check.settings.waiting or proof.last.check.radKey != "": return "Game key warning changed binding"
	return ""

static func _settings(run, world, visit: Dictionary, cx) -> String:
	var root: Window = run.session.root
	var proof: Dictionary = visit.spellbook
	if not proof.last.check.testProfile: return "Spell settings require the isolated CX trial profile"
	var icons := _light_points(proof.last)
	if icons.size() != 1: return "Expected one visible Wizard Light in Quickcast"
	var issue := await _menu(run, world, visit, cx, icons[0], "settingsMenu", QUICKCAST)
	if not issue.is_empty(): return issue
	var action := _row(proof.last.check.menu, "settings")
	if action.is_empty() or not _click(cx, action, MOUSE_BUTTON_LEFT): return "CX missed Spellbook Settings"
	issue = await _settings_sample(run, world, visit, cx, "settingsOpen", true)
	if not issue.is_empty(): return issue
	var initial: Dictionary = proof.last.check.settings
	# The value cell starts a numeric draft. Escape must discard it without
	# closing the owning settings window or changing the spellbook size.
	if not initial.value is Dictionary or not initial.value.hit or not _click(cx, initial.value, MOUSE_BUTTON_LEFT):
		return "CX missed the spellbook size field"
	issue = await _settings_sample(run, world, visit, cx, "settingsEdit", true, true)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_2, 50)
	issue = await _settings_sample(run, world, visit, cx, "settingsTyped", true, true)
	if not issue.is_empty(): return issue
	if proof.last.check.settings.draft != "2": return "Missing spellbook size draft"
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _settings_sample(run, world, visit, cx, "settingsCancelEdit", true)
	if not issue.is_empty(): return issue
	if proof.last.check.settings.draft != "" or proof.last.check.settings.size != initial.size:
		return "Escape committed the spellbook size edit"
	# A wheel step may leave the toggle below the clipped list. Use the
	# live CX column and require progress and a fresh hit before clicking.
	for turn in 16:
		var settings: Dictionary = proof.last.check.settings
		if not settings.toggle is Dictionary: return "Missing CX Quickcast setting"
		if settings.toggle.hit: break
		var column: Dictionary = settings.column
		if not _click(cx, column, MOUSE_BUTTON_WHEEL_DOWN): return "Missed the CX settings list"
		var label := "settingsScroll" if turn == 0 else "settingsScroll" + str(turn)
		issue = await _settings_sample(run, world, visit, cx, label, true)
		if not issue.is_empty(): return issue
		if proof.last.check.settings.column.offset <= column.offset:
			return "CX settings list stopped before Quickcast"
	# Disable the open Quickcast through its real toggle, then restore it
	# through a fresh hit in the same panel. No direct preference writes.
	var last_toggle: Dictionary
	var retained := ClassDB.class_has_method(&"NwnAlloy", &"cx_spell_catalog")
	for label in ["preferenceOff", "preferenceOn"]:
		var toggle: Variant = proof.last.check.settings.toggle
		if not toggle is Dictionary or not toggle.hit or not _click(cx, toggle, MOUSE_BUTTON_LEFT):
			return "CX missed the Quickcast setting during " + label
		last_toggle = toggle
		issue = await _settings_sample(run, world, visit, cx, label, retained and label == "preferenceOn")
		if not issue.is_empty(): return issue
		if retained and label == "preferenceOff" and not proof.last.check.points.is_empty():
			return "Disabled Quickcast retained a drawn spell"
	if retained:
		if _light_points(proof.last).size() != 1: return "Quickcast did not resume drawing Light"
		# Close through CX before the key and closed-window checks below.
		cx.window(cx.QUICKCAST)
		issue = await _settings_sample(run, world, visit, cx, "quickcastToggledClosed", false)
		if not issue.is_empty(): return issue
	var keys := OS.get_environment("NWNANALOG_ALLOY_SPELL_KEYS_CHECK") == "1"
	if keys:
		issue = await _bind_and_decline(run, world, visit, cx)
		if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(run, world, visit, cx, "settingsClosed", 0)
	if not issue.is_empty(): return issue
	var closed: Dictionary = proof.last.check.settings
	if closed.open or closed.keyboard or closed.suppress or closed.editing or closed.vertices != 0 \
			or closed.size != initial.size or closed.quickcast != initial.quickcast:
		return "CX retained the settings window or a changed preference"
	for point: Dictionary in [last_toggle, icons[0]]:
		var at := root.get_final_transform().affine_inverse() * Vector2(point.x + 0.5, point.y + 0.5)
		if cx.blocks_pointer(at): return "Closed settings or Quickcast retained its pointer"
	if keys:
		Keyboard._key(root, KEY_F8, 0, true)
		issue = await _sample(run, world, visit, cx, "capturedKeyOpen", QUICKCAST, 1)
		if not issue.is_empty(): return issue
		if _light_points(proof.last).size() != 1: return "Ctrl+F8 did not open the Wizard's Quickcast"
		Keyboard._key(root, KEY_F8, 0, true)
		issue = await _sample(run, world, visit, cx, "capturedKeyClosed", 0)
		if not issue.is_empty(): return issue
	issue = await _command(run, world, visit, cx, "/settings")
	if not issue.is_empty(): return issue
	issue = await _settings_sample(run, world, visit, cx, "settingsCommand", false)
	if not issue.is_empty(): return issue
	if keys:
		issue = await _capture_key(run, world, visit, cx, "qcBox", "quickcastKeyRecapture")
		if not issue.is_empty(): return issue
		Keyboard._key(root, KEY_BACKSPACE)
		issue = await _settings_sample(run, world, visit, cx, "quickcastKeyUnbound", false)
		if not issue.is_empty(): return issue
		var cleared: Dictionary = proof.last.check
		if cleared.qcKey != "" or cleared.radKey != "" or cleared.settings.waiting \
				or cleared.settings.warning != null or cleared.settings.qcBox.keyText != "Unbound":
			return "Backspace did not clear the captured CX chord"
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(run, world, visit, cx, "settingsCommandClosed", 0)
	if not issue.is_empty(): return issue
	issue = await _command(run, world, visit, cx, "/qc")
	if not issue.is_empty(): return issue
	issue = await _sample(run, world, visit, cx, "settingsRestored", QUICKCAST, 1)
	if not issue.is_empty(): return issue
	if _light_points(proof.last).size() != 1: return "Restored Quickcast lost its Light control"
	return ""

static func _saved_master(run, world, visit: Dictionary, cx) -> String:
	var proof: Dictionary = visit.spellbook
	if not proof.last.check.testProfile or proof.last.check.settings.enabled:
		return "Expected the isolated profile's saved Off choice at first admission"
	for command in [cx.QUICKCAST, cx.RADIAL]:
		if cx.window(command) != 0: return "Disabled spell widget retained input"
	cx.desktop.panel("spells")
	var issue := await _settings_sample(run, world, visit, cx, "masterOff", false)
	if not issue.is_empty(): return issue
	var control: Variant = proof.last.check.settings.master
	if not control is Dictionary or not control.hit or not _click(cx, control, MOUSE_BUTTON_LEFT):
		return "Could not reach the native master control while disabled"
	issue = await _settings_sample(run, world, visit, cx, "masterOn", false)
	if not issue.is_empty(): return issue
	if not proof.last.check.settings.enabled: return "CX did not accept the master switch"
	Keyboard._key(run.session.root, KEY_ESCAPE)
	return await _sample(run, world, visit, cx, "masterClosed", 0)

static func _exercise(run, world, visit: Dictionary, cx) -> String:
	var root: Window = run.session.root
	cx.desktop.panel("spells")
	var issue := await _sample(run, world, visit, cx, "book", BOOK, 0)
	if not issue.is_empty(): return issue
	if run._character == run.CHARACTER and run.result.visits.size() == 1 and visit.epoch == run.result.visits[0].epoch:
		issue = await _edit_keys(run, world, visit, cx)
		if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(run, world, visit, cx, "bookClosed", 0)
	if not issue.is_empty(): return issue
	# Exercise the same owner used when server panel effects are drained.
	var access = cx.ui.gui_panel_access
	if access.bound(7) != cx: return "Panel 7 is not bound to the CX spellbook"
	access.force_open(7)
	access.force_open(7)
	issue = await _sample(run, world, visit, cx, "popup", BOOK, 0)
	if not issue.is_empty(): return issue
	access.disable_close(7, access.Policy.INVALID)
	issue = await _sample(run, world, visit, cx, "disabled", 0)
	if not issue.is_empty(): return issue
	issue = await _command(run, world, visit, cx, "/qc")
	if not issue.is_empty(): return issue
	issue = await _sample(run, world, visit, cx, "quickcast", QUICKCAST, 1)
	if not issue.is_empty(): return issue
	if OS.get_environment("NWNANALOG_ALLOY_SELF_CHECK") == "1" and run._character == run.CHARACTER \
			and run.result.visits.size() == 1 and visit.epoch == run.result.visits[0].epoch:
		issue = await _settings(run, world, visit, cx)
		if not issue.is_empty(): return issue
	if OS.get_environment("NWNANALOG_ALLOY_SPELL_ACTION_CHECK") == "1" and run._character == run.CHARACTER \
			and run.result.visits.size() == 2 and is_same(visit, run.result.visits[1]):
		issue = await _examine_and_target(run, world, visit, cx)
		if not issue.is_empty(): return issue
		issue = await _actions(run, world, visit, cx)
		if not issue.is_empty(): return issue
	issue = await _command(run, world, visit, cx, "/qc")
	if not issue.is_empty(): return issue
	issue = await _sample(run, world, visit, cx, "quickcastClosed", 0)
	if not issue.is_empty(): return issue
	var center := (root.get_visible_rect().size * 0.5).floor()
	issue = await _command(run, world, visit, cx, "/srad")
	if not issue.is_empty(): return issue
	issue = await _sample(run, world, visit, cx, "wheel", RADIAL | _popup_keys(), 2)
	if not issue.is_empty(): return issue
	if not cx.blocks_pointer(center): return "Open spell wheel missed the native pointer"
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(run, world, visit, cx, "wheelClosed", 0)
	if not issue.is_empty(): return issue
	if OS.get_environment("NWNANALOG_ALLOY_SPELL_KEYS_CHECK") == "1" and run._character == run.CHARACTER \
			and run.result.visits.size() == 1 and visit.epoch == run.result.visits[0].epoch:
		issue = await _hotkeys(run, world, visit, cx)
		if not issue.is_empty(): return issue
	# The wheel still takes precedence over an open Quickcast. Release
	# their independent grabs without changing either preference.
	cx.window(cx.QUICKCAST)
	cx.window(cx.RADIAL, Vector2i(root.get_final_transform() * center))
	if cx.window(0) != (QUICKCAST | RADIAL | _popup_keys()): return "Could not open wheel over Quickcast"
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(run, world, visit, cx, "wheelOverQuickcastClosed", QUICKCAST, 1)
	if not issue.is_empty(): return issue
	cx.window(cx.QUICKCAST)
	issue = await _sample(run, world, visit, cx, "bothClosed", 0)
	if not issue.is_empty(): return issue
	if cx.blocks_pointer(center): return "Closed CX wheel retained pointer capture"
	return ""

static func check(run, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_SPELLBOOK_CHECK") != "1": return ""
	if not run.result.functional_only or run.result.endpoint != "127.0.0.1:5135" \
			or not run._character in [run.CHARACTER, run.CLERIC]:
		return "Spellbook check requires the isolated functional Wizard or Cleric visit"
	var ui = run.session.gameplay_ui
	var desktop = ui.desktop
	var cx = desktop.alloy_spells
	var proof := {"character":run._character, "samples":{}, "draws":[], "waiting":"admission"}
	visit.spellbook = proof
	for frame in 150:
		if run.session.closing or not run._same_visit(world, visit) or not is_instance_valid(cx) \
				or cx != run.session.gameplay_ui.desktop.alloy_spells or not _exclusive(desktop):
			return "Stale or duplicate spellbook before admission"
		if cx.installed and ui.panel_ready("spells") and ui.presentation_enabled: break
		await RenderingServer.frame_post_draw
	if not is_instance_valid(cx) or not _current(run, world, visit, cx, cx.view) or cx.view == 0 \
			or cx.window(0) != 0 or not desktop.target.is_empty() or desktop.radial_active():
		return "Missing or already occupied live spellbook"
	proof.view = str(cx.view)
	var issue := await _sample(run, world, visit, cx, "enabled", 0)
	if issue.is_empty() and OS.get_environment("NWNANALOG_ALLOY_SPELL_OFF_CHECK") == "1" \
			and run._character == run.CHARACTER and run.result.visits.size() == 1 and visit.epoch == run.result.visits[0].epoch:
		issue = await _saved_master(run, world, visit, cx)
	if issue.is_empty() and not proof.last.check.settings.enabled: return "CX spellbook unexpectedly disabled at admission"
	if issue.is_empty(): proof.quickcastEnabled = proof.last.check.settings.quickcast
	if issue.is_empty(): issue = await _exercise(run, world, visit, cx)
	if not issue.is_empty() and _current(run, world, visit, cx, int(proof.view)):
		var flags: int = cx.window(0)
		if flags & RADIAL: cx.window(cx.RADIAL)
		if flags & QUICKCAST: cx.window(cx.QUICKCAST)
		if flags & BOOK: cx.toggle_book()
	if not issue.is_empty(): return issue
	issue = await _sample(run, world, visit, cx, "restored", 0)
	if not issue.is_empty(): return issue
	if proof.last.check.settings.quickcast != proof.quickcastEnabled: return "Quickcast preference was not restored"
	proof.erase("waiting")
	proof.erase("last")
	proof.success = true
	print("ALLOY live • CX spellbook • ", proof.character, " • ", proof.draws)
	return ""
