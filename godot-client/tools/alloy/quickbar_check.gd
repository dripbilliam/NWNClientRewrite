extends RefCounted
## Live DensePerf. Observe the installed wizard's three banks without firing
## a shortcut, writing settings or moving the desktop pointer.

const TooltipCheck = preload("res://tools/alloy/party_tooltip_check.gd")

static func _modifier(bar, key: Key, pressed: bool, ctrl_held: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.ctrl_pressed = ctrl_held
	event.pressed = pressed
	bar._input(event)

# Each isolated exercise changes CX's actual settings, then lets the
# ordinary HUD sync choose its view. Never write the user's layout.
class LayoutTrial:
	var check
	var world
	var visit: Dictionary
	var bar
	var owner: int
	var flags: int
	var position: Vector2
	var positions: Dictionary
	var active := false

	func _init(source, area, sample: Dictionary) -> void:
		check = source
		world = area
		visit = sample
		owner = area.controlled_id
		bar = source.session.gameplay_ui.desktop.quickbar
		flags = bar._cx_flags
		if not bar.cx_window_service():
			position = bar.quickbar_position
			positions = bar.quickbar_positions.duplicate()

	func _current() -> bool:
		return check._same_visit(world, visit) and world.controlled_id == owner \
			and is_instance_valid(bar) and check.session.gameplay_ui.desktop.quickbar == bar

	func select(banks: int, side := false, scale := 1.0, locked := false, hidden := false, compass := false) -> String:
		if not _current() or flags < 0 or not OS.get_cmdline_user_args().has("--alloy-live-check"):
			return "Missing isolated quickbar owner"
		var issue: String = ClassDB.class_call_static(&"NwnAlloy", &"cx_bar_check_layout", int(visit.generation),
			owner, banks, int(side), scale, int(locked), int(hidden), int(compass))
		if issue.is_empty() and not active:
			active = true
			if not bar.cx_window_service():
				bar.quickbar_position = Vector2(-1, -1)
				bar.quickbar_positions = {}
		return issue

	func finish(issue: String) -> String:
		if not active: return issue
		# A retired player releases the trial with its own native party panel.
		if not _current(): return issue if not issue.is_empty() else "Lost trial quickbar owner"
		var result := select(-1)
		if not bar.cx_window_service():
			bar.quickbar_position = position
			bar.quickbar_positions = positions
		active = false
		if not result.is_empty(): return "Quickbar profile release failed " + result + " " + issue
		if not issue.is_empty(): return issue
		var renderer = check.session._alloy_renderer
		var before: int = renderer.stats().presents
		for frame in 150:
			await RenderingServer.frame_post_draw
			if not _current(): return "Changed area during quickbar restoration"
			var state: Dictionary = renderer.stats()
			if state.presents < before + 2 or state.generation != visit.generation: continue
			if bar._cx_flags != flags: return "CX selected a different profile after the quickbar trial"
			var custom: bool = bar.custom_quickbar()
			var restored: Variant = state.get("cxBar" if custom else "quickbar")
			if state.get("quickbar" if custom else "cxBar") != null: continue
			if not custom and bar.quickbar_hidden:
				if restored == null and not bar.visible: return ""
			elif restored is Dictionary and restored.view == bar.quickbar_id and restored.owner == owner \
					and restored.presents >= 2 and bar.shortcut_input_admitted:
				if OS.get_environment("NWNANALOG_ALLOY_BAR_PROFILE_CHECK") == "1":
					if not custom or not restored.active or not restored.visible or restored.strips != 2 \
							or restored.side or restored.slots != 24 or not bar.quickbar_lock_slots or state.get("compass") == null:
						return "CX did not restore the saved two-row bar, slot lock and compass"
					visit.quickbar.profile = {"rows":restored.strips, "slots":restored.slots,
						"side":restored.side, "locked":bar.quickbar_lock_slots, "compass":true}
				return ""
		return "No restored quickbar presentation"

static func _wait_panel(check, world, visit: Dictionary, page: int) -> Dictionary:
	var before: int = check.session._alloy_renderer.stats().presents
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return {}
		var state: Dictionary = check.session._alloy_renderer.stats()
		var bar: Variant = state.get("quickbar")
		if state.presents < before + 2 or state.generation != visit.generation or state.get("partyPanel") == null: continue
		if page < 0:
			if bar == null and state.partyPanel.issued != null: return state
		elif bar is Dictionary and bar.page == page and bar.presents >= 2 and bar.issued != null:
			return state
	return {}

static func input_only(bar, skin) -> bool:
	if bar.get_class() != "Control" or bar.cells.get_class() != "Control" or bar.cells.get_parent() != bar:
		return false
	for field in ["alloy_quickbar", "retained_item_icons", "admission_check", "textures", "secondary_textures",
			"pages", "caption", "clear", "level_button", "hover_bind_button", "compass", "hover_bind_active"]:
		if field in bar: return false
	for field in ["frame", "assets", "stock_background", "endcaps", "item_icon_host", "bank_surfaces",
			"models", "art_keys", "jobs", "resident_icons", "current_icons", "retained_item_icons"]:
		if field in skin: return false
	return true

static func _input_slot(slot, cells) -> bool:
	if not is_instance_valid(slot) or slot.get_class() != "BaseButton" or slot.get_parent() != cells \
			or slot.get_child_count(true) != 0: return false
	for field in ["image", "secondary_image", "caption", "counter", "text"]:
		if field in slot: return false
	return true

static func _custom(check, world, visit: Dictionary, banks: int, side: bool) -> String:
	var desktop = check.session.gameplay_ui.desktop
	var bar = desktop.quickbar
	var skin = desktop.quickbar_frame
	var before: int = check.session._alloy_renderer.stats().presents
	var state := {}
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return "Changed visit during a CX quickbar test"
		state = check.session._alloy_renderer.stats()
		var current: Variant = state.get("cxBar")
		if state.presents >= before + 2 and current is Dictionary and current.presents >= 2 and current.active \
				and current.pointer.Focused and current.visible and current.strips == banks and current.side == side and current.types.get("Icon", 0) > 0:
			break
		if frame == 149: return "No focused, recorded CX quickbar " + str(current)
	var native: Dictionary = state.cxBar
	if state.get("quickbar") != null or not native.nativeSkin or not native.atlas or native.cmds <= 0 \
			or native.vertices <= 0 or native.owner != world.controlled_id or native.view != bar.quickbar_id \
			or native.types.get("Skin", 0) <= 0 or native.types.get("Text", 0) <= 0 \
			or native.slots != banks * 12 or not bar.is_visible_in_tree() or not bar.shortcut_input_admitted \
			or bar.buttons.size() != 36 or skin.cx_bar == null or not input_only(bar, skin):
		return "Missing CX quickbar window or retained Godot owner " + str(native)
	var hits := []
	var blocked := []
	var spell_hits := []
	for index in bar.buttons:
		var button = bar.buttons[index]
		if not _input_slot(button, bar.cells):
			return "Duplicate custom quickbar slot renderer " + str(index)
		if button.is_visible_in_tree():
			var center: Vector2 = button.get_global_transform_with_canvas() * (button.size * 0.5)
			var nui = desktop.owner_ui.nui
			# The book stays open during a spell drag. Query the front CX window
			# at the button center, independently of the bar's slot test.
			var spell_hit: bool = is_instance_valid(desktop.alloy_spells) and desktop.alloy_spells.blocks_pointer(center)
			if spell_hit: spell_hits.append(index)
			var covered: bool = spell_hit or (is_instance_valid(nui) and nui.blocks_pointer(center)) or desktop.quickbar_covered(center) \
					or desktop.owner_ui.chat.blocks_pointer(center)
			var accepted: bool = button.call(&"_has_point", button.size * 0.5)
			if accepted == covered:
				return "CX slot %d at %s, accepted %s despite coverage %s, %s" % [index, center, accepted, covered, native]
			if covered: blocked.append(index)
			else: hits.append(index)
	if hits.is_empty() or hits.size() + blocked.size() != native.slots:
		return "Wrong number of live CX buttons " + str([hits, blocked])
	visit.get_or_add("cxQuickbar", []).append({"hud":native, "hits":hits, "blocked":blocked, "spellHits":spell_hits, "legacy":false})
	return ""

# The desk still owns gameplay input, but only CX selects a strip and its
# eligible slots. Exercise the window with modifier keys alone, never F-keys.
static func _held(check, world, visit: Dictionary, held: int, proof: Dictionary) -> String:
	var renderer = check.session._alloy_renderer
	var bar = check.session.gameplay_ui.desktop.quickbar
	var before: int = renderer.stats().presents
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or not is_instance_valid(bar) or bar.quickbar_id != proof.view:
			return "Lost the controlled quickbar while holding a modifier"
		var state: Dictionary = renderer.stats()
		if state.presents < before + 2: continue
		var native: Variant = state.get("cxBar")
		if not native is Dictionary or state.generation != visit.generation or state.get("quickbar") != null \
				or native.view != proof.view or native.owner != world.controlled_id or not native.active or not native.visible \
				or native.binding or native.dragging or native.moving or native.slots != 12 or native.held != held:
			return "Wrong CX quickbar page for held modifier %s: %s" % [held, native]
		var hits := []
		for index in 36:
			var button = bar.buttons[index]
			if button.is_visible_in_tree() != (index / 12 == held):
				return "Incorrect native slot eligibility on page %s for %s" % [held, index]
			if not button.is_visible_in_tree(): continue
			var hit: bool = button.call(&"_has_point", button.size * 0.5)
			if not hit or not button.tooltip_text.is_empty() \
					or button.get_meta(&"native_tooltip_managed", false) or not button.payload.is_empty():
				return "Missing native hit or duplicate slot tooltip/drag owner " + str({"slot":index, "held":held,
					"hit":hit, "label":not button.tooltip_text.is_empty(),
					"managed":button.get_meta(&"native_tooltip_managed", false), "payload":not button.payload.is_empty(),
					"rect":str(button.get_global_rect()), "pointer":native.pointer, "window":check.session.root.has_focus(),
					"chat":check.session.gameplay_ui.chat._focused, "presents":state.presents - before})
			hits.append(index)
		if hits.size() != 12: return "Missing CX quickbar input controls"
		if native.spellRows <= 0: return "Missing active CX spell rows"
		proof.spellRows = native.spellRows
		proof.itemRows = native.itemRows
		proof.pages.append({"held":held, "hits":hits})
		return ""
	return "No native quickbar presentation after modifier"

static func _hover_spell(check, world, visit: Dictionary, index: int, proof: Dictionary) -> String:
	var window: Window = check.session.root
	var renderer = check.session._alloy_renderer
	var desktop = check.session.gameplay_ui.desktop
	var bar = desktop.quickbar
	var button: BaseButton = bar.buttons[index]
	var tips = desktop.quickbar_frame.tooltips
	var held := int(index / 12)
	var center := button.get_global_transform_with_canvas() * (button.size * 0.5)
	var away := window.get_visible_rect().get_center()
	var baseline := -1
	var previous: int = renderer.stats().presents
	var result := {"slot":index, "held":held, "cleared":false}
	proof.tooltip = result
	# Wait through original Tooltip.Hover and Leave, including fade-out.
	# The enclosing live check owns the deadline and cancellation.
	for stage in ["before", "hover", "after"]:
		var over: bool = stage == "hover"
		var motion := InputEventMouseMotion.new()
		motion.position = center if over else away
		motion.global_position = motion.position
		motion.shift_pressed = held == 1
		motion.ctrl_pressed = held == 2
		window.push_input(motion, true)
		var settled := 0
		while settled < 2:
			await RenderingServer.frame_post_draw
			if not check._same_visit(world, visit) or not is_instance_valid(button) or not button.is_visible_in_tree() \
					or not is_instance_valid(tips) or tips.closed or not is_instance_valid(tips.router) \
					or desktop != check.session.gameplay_ui.desktop or bar.quickbar_id != proof.view:
				return "Lost the wizard shortcut during CX hover"
			var state: Dictionary = renderer.stats()
			if state.presents <= previous: continue
			previous = state.presents
			var native: Variant = state.get("cxBar")
			if not native is Dictionary or state.generation != visit.generation or state.get("quickbar") != null \
					or native.view != proof.view or native.owner != world.controlled_id or native.held != held \
					or not native.visible or not native.active or native.binding or native.dragging or native.moving:
				return "Unexpected CX hover owner " + str(native)
			if (window.gui_get_hovered_control() == button) != over or button.call(&"_has_point", button.size * 0.5) != true:
				return "Viewport motion missed the native wizard shortcut %s (%s)" % [index, stage]
			if not tips.router.displayed.is_empty() or not TooltipCheck._godot_clear(tips) or not button.tooltip_text.is_empty():
				return "Duplicate Godot quickbar tooltip during " + stage
			result.observed = {"stage":stage, "input":native.pointer, "event":str(motion.position),
					"viewport":str(window.get_mouse_position()), "requests":native.tipRequests,
					"requestedSlot":native.tipIndex,"commands":native.popupCommands,"vertices":native.popupVertices}
			if over:
				if native.tipRequests > baseline and native.tipIndex != index:
					return "CX requested a different shortcut tooltip " + str(native)
				if native.tipRequests <= baseline or native.popupCommands <= 0 or native.popupVertices <= 0:
					settled = 0
					continue
				result.requests = native.tipRequests - baseline
				result.tipIndex = native.tipIndex
				result.popupCommands = native.popupCommands
				result.popupVertices = native.popupVertices
			elif native.popupCommands != 0 or native.popupVertices != 0:
				settled = 0
				continue
			elif stage == "before":
				baseline = native.tipRequests
			elif native.tipRequests != baseline + result.requests:
				return "Quickbar tooltip text requested after leaving the bar"
			settled += 1
	result.cleared = true
	return ""

static func _custom_inputs(check, world, visit: Dictionary) -> String:
	var desktop = check.session.gameplay_ui.desktop
	var bar = desktop.quickbar
	var proof := {"view":bar.quickbar_id, "pages":[]}
	visit.cxQuickbarInput = proof
	var source: String = preload("res://tools/alloy/quickbar_spell_check.gd").run(
			desktop, visit.generation, world.controlled_id, bar.quickbar_id, proof)
	if not source.is_empty(): return source
	var issue := await _held(check, world, visit, 0, proof)
	for held in [0, 1, 2]:
		if not issue.is_empty(): return issue
		var key: Key = KEY_SHIFT if held == 1 else KEY_CTRL
		if held != 0:
			_modifier(bar, key, true)
			issue = await _held(check, world, visit, held, proof)
		if issue.is_empty() and not proof.has("tooltip"):
			for index in mini(36, desktop.quick_bindings.size()):
				if not bar.buttons[index].is_visible_in_tree() or int(desktop.quick_bindings[index].get("type", 0)) != 2 \
						or bar.rows[index].empty or str(bar.rows[index].label).strip_edges().is_empty(): continue
				issue = await _hover_spell(check, world, visit, index, proof)
				break
		if not check._same_visit(world, visit): return "Changed quickbar visit during input check"
		# Press Shift while Ctrl stays down and then release only Shift.
		# The live QuickbarService gives Shift priority.
		if held == 2 and issue.is_empty():
			_modifier(bar, KEY_SHIFT, true, true)
			issue = await _held(check, world, visit, 1, proof)
			if not check._same_visit(world, visit): return "Changed visit with both modifiers held"
			_modifier(bar, KEY_SHIFT, false, true)
			if issue.is_empty(): issue = await _held(check, world, visit, 2, proof)
			if not check._same_visit(world, visit): return "Changed visit while releasing Shift"
		if held != 0:
			_modifier(bar, key, false)
			if issue.is_empty(): issue = await _held(check, world, visit, 0, proof)
		if not issue.is_empty():
			TooltipCheck.dismiss(check)
			return issue
	if not proof.has("tooltip"): return "No visible wizard spell with a gameplay label on the CX quickbar"
	return ""

# The installed cleric has a paired assignment and two single spell
# items. Each ID must be the one disclosed by this connection.
static func cleric(check, world, visit: Dictionary) -> String:
	var trial := LayoutTrial.new(check, world, visit)
	var issue := trial.select(1)
	if issue.is_empty(): issue = await _custom(check, world, visit, 1, false)
	if issue.is_empty(): issue = await _item_buttons(check, world, visit)
	if issue.is_empty() and check.result.endpoint == "127.0.0.1:5135" and check.result.functional_only \
			and OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") == "1":
		issue = await _item_menus(check, world, visit)
	return await trial.finish(issue)

# The original Cleric has a sword and shield and two spell items. Use only
# right-click and Escape. Never activate, rearrange or clear a binding.
static func _item_menus(check, world, visit: Dictionary) -> String:
	var ui = check.session.gameplay_ui
	var desktop = ui.desktop
	var bar = desktop.quickbar
	var menu_owner = ui.inventory.item_context
	var window: Window = check.session.root
	var actions = preload("res://tools/alloy/hud_tooltip_check.gd")
	var keyboard = preload("res://tools/alloy/chat_check.gd")
	var receipts := []
	visit.cleric.menus = receipts
	var awaiting := [4, 5, 6]
	var changes := {}
	visit.cleric.newMembership = changes
	while not awaiting.is_empty():
		var index: int = awaiting[0]
		# The first inventory response can replace the button controls. Only
		# press a button that belongs to the current presented CX bar.
		var binding: Dictionary = desktop.quick_bindings[index].duplicate(true)
		var point := Vector2.ZERO
		var views := []
		for attempt in 90:
			await RenderingServer.frame_post_draw
			if not check._same_visit(world, visit) or desktop.quick_bindings[index] != binding:
				return "Lost live shortcut " + str(index)
			if not actions.item_menu_only(menu_owner) or not actions.world_menu_only(desktop) \
					or menu_owner.active() or desktop.radial_active():
				return "Competing menu at " + str(index)
			var button: BaseButton = bar.buttons.get(index)
			var cx: Variant = check.session._alloy_renderer.stats().get("cxBar")
			if not views.has(bar.quickbar_id): views.append(bar.quickbar_id)
			if is_instance_valid(button) and bar.shortcut_input_admitted and cx is Dictionary \
					and cx.active and cx.visible and cx.view == bar.quickbar_id and cx.owner == world.controlled_id \
					and button.call(&"_has_point", button.size * 0.5):
				point = button.get_global_transform_with_canvas() * (button.size * 0.5)
				break
			if attempt == 89: return "Missing CX hit for shortcut %d on views %s" % [index, views]
		var disclosure := []
		for field in ["itemId","secondaryItemId"]:
			var oid := int(binding.get(field, -1))
			var object: Dictionary = ui.inventory.objects.get(oid, {})
			if object.is_empty(): continue
			disclosure.append({"item":oid, "area":object.get("areaId"), "owner":object.get("equipmentOwnerId"),
				"location":object.get("inventoryLocation"), "status":object.get("inventoryLocationStatus"),
				"lifetime":object.get("clientKnownLifetime"), "admission":object.get("inventoryAdmission"),
				"same":object == desktop.objects.get(oid)})
		var pressed := []
		var receipt := func(slot: int, _at: Vector2): pressed.append(slot)
		bar.assignment_requested.connect(receipt)
		TooltipCheck._move(window, point)
		actions._button(window, point, true, MOUSE_BUTTON_RIGHT)
		actions._button(window, point, false, MOUSE_BUTTON_RIGHT)
		bar.assignment_requested.disconnect(receipt)
		if pressed != [index] or not menu_owner.active() or not menu_owner.is_current() or not menu_owner.quickbar_owned:
			return "Missing CX item menu at %d, pressed %s, current %s, active %s, inventory %s, source %s" % [
				index, pressed, menu_owner.is_current(), menu_owner.active(), ui.inventory.alloy_inventory._current(), disclosure]
		for frame in 80:
			await RenderingServer.frame_post_draw
			if not check._same_visit(world, visit): return "Cleric menu lost session"
			var menu: Variant = check.session._alloy_renderer.stats().inventory.menu
			if menu == null and not menu_owner.active():
				# The first repository reply replaces a shortcut-only admission.
				# Prove that the old click was retired. Exercise the new record
				# with its own press only on that single server transition.
				var arrived := []
				for old in disclosure:
					var now: Dictionary = ui.inventory.objects.get(old.item, {})
					if old.admission == null and now.get("inventoryAdmission") != null and now.get("inventoryLocationStatus") == "current" \
							and old.lifetime == now.get("clientKnownLifetime") and now.inventoryLocation.get("ownerId") == world.controlled_id:
						arrived.append({"prior":old,"location":now.inventoryLocation,"admission":now.inventoryAdmission})
				if arrived.is_empty() or changes.has(index) or desktop.quick_bindings[index] != binding or bar.suppress_chords.call():
					var now: Dictionary = ui.inventory.objects.get(binding.itemId, {})
					return "Lost CX shortcut %d without a fresh player admission, before %s, after %s" % [
						index, disclosure, [now.get("inventoryLocation"), now.get("inventoryAdmission"), now.get("inventoryLocationStatus"), now.get("clientKnownLifetime")]]
				changes[index] = arrived
				break
			if menu == null or menu.vertices <= 0:
				if frame == 79: return "No recorded CX menu for item shortcut " + str(index)
				continue
			if menu.kind != "Item" or menu.item != binding.itemId or menu.target != binding.itemId \
					or not menu.headerIcon or menu.actionIcons <= 0 or not bar.suppress_chords.call() \
					or menu.labels[0] != menu_owner.item_title():
				return "Wrong CX shortcut menu at %d: %s" % [index, menu]
			receipts.append({"slot":index,"views":views,"disclosure":disclosure,"menu":menu})
			break
		if not menu_owner.active(): continue
		awaiting.pop_front()
		keyboard._key(window, KEY_ESCAPE)
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or desktop.quick_bindings[index] != binding \
				or menu_owner.active() or desktop.radial_active() or bar.suppress_chords.call() \
				or check.session._alloy_renderer.stats().inventory.menu != null:
			return "Cleric item menu retained ownership or changed a binding"
	return ""

static func _item_buttons(check, world, visit: Dictionary) -> String:
	var desktop = check.session.gameplay_ui.desktop
	var expected := {4:"", 5:"is_resurrec", 6:"is_flmstrike"}
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return "Changed world during cleric check"
		var state: Dictionary = check.session._alloy_renderer.stats()
		var native: Variant = state.get("cxBar")
		if not native is Dictionary or native.owner != world.controlled_id or native.view != desktop.quickbar.quickbar_id \
				or state.get("quickbar") != null or native.held != 0 or native.spellRows <= 0 or native.itemRows < 4 \
				or native.view != visit.cxQuickbar[0].hud.view:
			return "Missing live cleric quickbar inputs " + str(native)
		var found := {}
		var ids := {}
		for row in native.itemButtons:
			var index := int(row.index)
			if not expected.has(index): continue
			var binding: Dictionary = desktop.quick_bindings[index]
			if row.item != binding.itemId or row.item <= 0 or row.icon != expected[index] \
					or not desktop.objects.has(int(row.item)) or row.param != binding.intParam:
				return "Unexpected CX cleric item " + str(row)
			ids[int(row.item)] = true
			if index == 4:
				if row.second <= 0 or row.second != binding.secondaryItemId \
						or not desktop.objects.get(int(row.second), {}).has("item"): return "Missing paired shield"
				ids[int(row.second)] = true
			elif row.second != 0 or row.param != 0xff0000 or not row.recorded:
				continue
			found[index] = row
		if found.size() == expected.size() and ids.size() == 4:
			visit.cleric = {"buttons":native.itemButtons, "icons":native.itemSpells, "spellRows":native.spellRows,
				"items":native.itemRows,"active":true,"hits":visit.cxQuickbar[0].hits}
			return ""
	return "CX did not record both cleric item spell textures"

# DbGui exposes a count only for the last stock view. The compass is
# submitted after both the party panel and the stock strip.
static func compass_submitted(state: Dictionary, owner: int, right: int) -> bool:
	var compass: Variant = state.get("compass")
	var stock: Variant = state.get("quickbar")
	return compass is Dictionary and compass.owner == owner and compass.attached and compass.runs == 1 \
			and compass.scene > 0 and compass.camera > 0 and compass.requests >= 2 \
			and compass.width == 80 and compass.height > 75 and compass.x + compass.width == right \
			and compass.length == 12 and compass.time >= 0 and compass.time <= 12 \
			and compass.issued != null and compass.issued >= 4 and compass.vertices > 0 \
			and str(compass.heading).ends_with("°") and state.partyPanel.issued == null \
			and (not stock is Dictionary or stock.issued == null)

# The preference belongs to the HUD, even with a hidden stock strip.
# The last GuiPass submission belongs only to the last admitted view.
static func _compass(check, world, visit: Dictionary, mode: String) -> String:
	var bar = check.session.gameplay_ui.desktop.quickbar
	var renderer = check.session._alloy_renderer
	var before: int = renderer.stats().presents
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return "Compass owner changed"
		if "compass" in bar or bar.is_processing(): return "Godot compass still active"
		var state: Dictionary = renderer.stats()
		if state.presents < before + 2: continue
		var compass: Variant = state.get("compass")
		if mode == "off":
			if compass != null: return "Compass stayed live after disabling the setting"
			visit.compassCheck.off = true
			return ""
		if not compass is Dictionary or compass.requests < 2 or compass.issued == null: continue
		var stock: Variant = state.get("quickbar")
		if (mode == "custom") != (state.get("cxBar") is Dictionary) or (mode == "stock") != (stock is Dictionary):
			continue
		if not compass_submitted(state, world.controlled_id, roundi(bar.get_viewport().get_visible_rect().size.x)):
			return "Unexpected live compass submission " + str(compass)
		var proof: Dictionary = visit.compassCheck
		if proof.has("custom") and proof.custom.scene != compass.scene:
			return "Changing the bar replaced the compass owner"
		proof[mode] = compass
		return ""
	return "No live compass draw for " + mode

static func run(check, world, visit: Dictionary) -> String:
	# The untimed loopback trial sends viewport input without an activating
	# desktop click. Ask once at HUD handoff and require the actual focus.
	var window: Window = check.session.root
	if check.result.functional_only and check.result.endpoint == "127.0.0.1:5123" and not window.has_focus():
		visit.quickbarFocusRequested = true
		window.unfocusable = false
		window.grab_focus()
		var deadline := Time.get_ticks_msec() + 3000
		while not window.has_focus() and Time.get_ticks_msec() < deadline:
			await window.get_tree().process_frame
			if not check._same_visit(world, visit): return "Changed area before quickbar input"
		if not window.has_focus(): return "Window did not accept focus for the CX quickbar"
	var trial := LayoutTrial.new(check, world, visit)
	var issue := await _layouts(check, world, visit, trial)
	issue = await trial.finish(issue)
	if issue.is_empty(): visit.quickbar.restoredFlags = trial.flags
	return issue

static func _layouts(check, world, visit: Dictionary, trial: LayoutTrial) -> String:
	var bar = trial.bar
	var issue := ""
	# The entry snapshot already contains the nullable live compass state.
	visit.compassCheck = {}
	for banks in [1, 3, 2]:
		issue = trial.select(banks, banks == 2, 0.85 if banks == 2 else 1.0, false, false, banks == 2)
		if not issue.is_empty(): return issue
		issue = await _custom(check, world, visit, banks, banks == 2)
		if banks == 2 and issue.is_empty(): issue = await _compass(check, world, visit, "custom")
		if banks == 1 and issue.is_empty(): issue = await _custom_inputs(check, world, visit)
		if not issue.is_empty(): return issue
	if bar.cx_window_service():
		# Query the live chord owner without firing a gameplay action.
		var key := InputEventKey.new()
		key.physical_keycode = KEY_F1
		key.keycode = KEY_F1
		key.pressed = true
		var slot: int = bar.cx_shortcut(key)
		if slot < 0: return "Missing F1 in the isolated CX profile"
		issue = trial.select(2, true, 0.85, false, true, true)
		if not issue.is_empty(): return issue
		for frame in 150:
			await RenderingServer.frame_post_draw
			if not check._same_visit(world, visit): return "Changed visit during hidden CX shortcut check"
			if bar.quickbar_hidden and bar.shortcut_input_admitted and not bar.is_visible_in_tree(): break
			if frame == 149: return "Hidden CX bar did not keep its input owner"
		if bar.cx_shortcut(key) != slot: return "Hidden CX quickbar lost its shortcut"
		visit.quickbar.hiddenShortcut = slot
	var id := int(bar.quickbar_id)
	issue = trial.select(0, false, 1.0, false, false, true)
	if not issue.is_empty(): return issue
	issue = await _compass(check, world, visit, "stock")
	if not issue.is_empty(): return issue
	issue = trial.select(0, false, 1.0, false, true, true)
	if not issue.is_empty(): return issue
	issue = await _compass(check, world, visit, "hidden")
	if not issue.is_empty(): return issue
	var expired: Variant = ClassDB.class_call_static(&"NwnAlloy", &"hud_compass", int(visit.generation) - 1,
		world.controlled_id, 0, 0, "")
	if not expired is String or not "Stale quickbar player" in expired: return "Accepted stale compass settings"
	visit.compassCheck.staleRejected = true
	issue = trial.select(0)
	if not issue.is_empty(): return issue
	issue = await _compass(check, world, visit, "off")
	if not issue.is_empty(): return issue
	if (await _wait_panel(check, world, visit, 0)).is_empty(): return "Missing stock view after CX settings change"
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_bar_bounds", int(visit.generation), world.controlled_id, id, -1)
	if not stale is String or not "Stale CX quickbar request" in stale: return "Unexpected retired custom bar result " + str(stale)
	return await _stock(check, world, visit, trial)

static func _stock(check, world, visit: Dictionary, trial: LayoutTrial) -> String:
	var desktop = check.session.gameplay_ui.desktop
	var bar = desktop.quickbar
	var skin = desktop.quickbar_frame
	if bar.quickbar_id < 0 or bar.quickbar_hidden or bar.rows.size() != 36 \
			or not bar.shortcut_input_admitted or not bar.is_visible_in_tree():
		return "No live native quickbar input for the installed wizard"
	if not input_only(bar, skin): return "Legacy quickbar preparation or controls still connected"
	var first := int(bar.shown_page)
	var pages := []
	var total_icons := 0
	var scene := 0
	if first != 0 or bar.page != 0: return "Unexpected held quickbar modifier before check"
	for page in [0, 1, 2]:
		if page != 0: _modifier(bar, KEY_SHIFT if page == 1 else KEY_CTRL, true)
		var state: Dictionary = await _wait_panel(check, world, visit, page)
		if state.is_empty(): return "Quickbar page %s did not reach the GUI pass" % page
		var panel: Dictionary = state.quickbar
		if state.partyPanel.issued != null or panel.issued < 12 or panel.owner != world.controlled_id \
				or panel.view != bar.quickbar_id or panel.camera == 0 or panel.scene == 0 \
				or (scene != 0 and scene != panel.scene) or panel.buttons.size() != 12 or bar.buttons.size() != 12:
			return "Invalid quickbar ownership or submission " + str(panel)
		scene = panel.scene
		var hits := []
		var keys := 0
		var counts := 0
		for row in panel.buttons:
			var index := int(row.index)
			var slot = bar.buttons.get(index)
			if index / 12 != page or not _input_slot(slot, bar.cells) or not slot.is_visible_in_tree() or slot.size.x <= 0 \
					or not slot.call(&"_has_point", slot.size * 0.5) \
					or slot.call(&"_has_point", slot.get_global_transform_with_canvas().affine_inverse() * Vector2.ZERO):
				return "Inactive CX slot or duplicate Godot owner %d, page %d, presents %d, control %s" % [index, page, panel.presents, slot]
			var binding: Dictionary = bar.rows[index]
			if row.enabled != (binding.enabled or binding.empty) or row.clip not in ["up", "hilite", "down"]:
				return "Incorrect quickbar state " + str(row)
			var expected: String = slot.shortcut_caption
			if row.caption != expected: return "Incorrect label for quickbar input " + str(index)
			if not row.caption.is_empty():
				if not row.keyVertices: return "Missing key glyphs " + str(row)
				keys += 1
			if not row.count.is_empty():
				if not row.countVertices: return "Missing use glyphs " + str(row)
				counts += 1
			hits.append(index)
		if panel.icons.layers < panel.icons.count: return "Missing quickbar icon layers"
		total_icons += int(panel.icons.count)
		pages.append({"page":page, "issued":panel.issued, "hits":hits, "keys":keys, "counts":counts, "icons":panel.icons})
		if page != 0: _modifier(bar, KEY_SHIFT if page == 1 else KEY_CTRL, false)
		if bar.shown_page != first: return "Shortcut did not follow modifier release"
	if total_icons <= 0: return "No installed shortcuts reached CX"
	var view := int(bar.quickbar_id)
	var issue := trial.select(0, false, 1.0, false, true)
	if not issue.is_empty(): return issue
	var hidden: Dictionary = await _wait_panel(check, world, visit, -1)
	if not check._same_visit(world, visit): return "Changed visit while retiring the bar"
	if hidden.is_empty() or bar.is_visible_in_tree(): return "Quickbar survived hiding"
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"quickbar_bounds", int(visit.generation), world.controlled_id, view, -1)
	if not stale is String or not "Stale quickbar owner or view" in stale: return "Unexpected retired stock bar result " + str(stale)
	bar.set_shown_page(first)
	issue = trial.select(0)
	if not issue.is_empty(): return issue
	var restored: Dictionary = await _wait_panel(check, world, visit, first)
	if restored.is_empty() or not bar.is_visible_in_tree() or not bar.shortcut_input_admitted \
			or restored.quickbar.scene == scene or restored.quickbar.view != bar.quickbar_id or restored.quickbar.issued < 12:
		return "Quickbar failed to reattach"
	visit.partyOnly = hidden.partyPanel
	visit.quickbar = {"view":view, "pages":pages, "icons":total_icons, "godotArt":false,
		"restored":restored.quickbar.scene, "retired":scene, "partyOnly":hidden.partyPanel.issued}
	return ""
