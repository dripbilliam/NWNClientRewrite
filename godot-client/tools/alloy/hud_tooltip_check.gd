extends RefCounted

## Use the ordinary viewport, router delay and live inventory receipts.
## The enclosing live visit owns the deadline and cancellation.
const GuiPoint := preload("res://systems/native_data/gui_projection.gd")
const Tips := preload("res://tools/alloy/party_tooltip_check.gd")
const MapLayout := preload("res://systems/native_data/area_map_layout.gd")
const Caption := preload("res://systems/native_data/popup_caption_state.gd")

static func target_notice(check, world, visit: Dictionary, desktop, proof: Dictionary, expected: String) -> String:
	var renderer = check.session._alloy_renderer
	var before: int = renderer.frame_count
	while check.is_processing() and not check.session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or not is_instance_valid(desktop) or desktop.closed \
				or desktop != check.session.gameplay_ui.desktop or desktop.actor_id != world.controlled_id \
				or desktop.generation != visit.epoch or renderer != check.session._alloy_renderer:
			return "Lost the desktop during targeting"
		if "target_prompt" in desktop or "startup_notice" in desktop or desktop.target_notice != expected:
			return "Target notice changed or retained a Godot label"
		if renderer.frame_count <= before: continue
		var state: Dictionary = renderer.stats()
		if not state.has("desktopNotices") or state.generation != visit.epoch or state.faults != 0:
			return "Missing desktop notice evidence"
		var panel: Variant = state.desktopNotices
		if expected.is_empty():
			if not proof.has("notice") or (panel != null and (panel.target != null or desktop.preparing_notice.is_empty())):
				return "CX retained the cancelled target or its empty scene"
			proof.notice.retired = true
			return ""
		if not panel is Dictionary or panel.owner != world.controlled_id or panel.scene <= 0 or panel.camera <= 0 \
				or panel.presents <= 0 or not panel.target is Dictionary or panel.target.text <= 0 \
				or panel.target.bytes <= 0 or panel.target.value != expected or panel.target.vertices <= 0 or panel.target.atlas == 0:
			return "CX did not present the current target text " + str(panel)
		proof.notice = panel.target.duplicate()
		proof.notice.scene = panel.scene
		proof.notice.camera = panel.camera
		return ""
	return "Cancelled while checking CX targeting"

static func run(check, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1": return ""
	var ui = check.session.gameplay_ui
	if "target_prompt" in ui.desktop or "startup_notice" in ui.desktop:
		return "Godot desktop labels are still installed"
	var skin = ui.desktop.map_frame
	var button: BaseButton = skin.buttons.get("upbutton")
	if not check._same_visit(world, visit) or not is_instance_valid(button) \
			or button.get_class() != "BaseButton" or button.get_child_count(true) != 0 \
			or not is_instance_valid(skin.tooltips) or skin.tooltips != ui.inventory.item_tooltips \
			or not skin.tooltips.controls.has(skin.panel.board.get_instance_id()) \
			or skin.alloy_view != visit.map.view or not skin.display_ready():
		return "Missing current map zoom control for tooltip check"
	var text: String = ui.text.raw({"strRef":MapLayout.TOOLTIPS.upbutton})
	var caption := Caption.encoded(text)
	if not caption.ready or text.is_empty() or button.tooltip_text != text:
		return "Map zoom tooltip disagrees with the installed string table"
	return await _hover(check, world, visit, button, "label", caption.bytes)

static func _cx_menu(owner) -> bool:
	return is_instance_valid(owner) and is_instance_valid(owner.alloy_menu) \
		and owner.alloy_menu.get_script() == preload("res://tools/alloy/cx_item_menu.gd") \
		and owner.alloy_menu._commands == owner

static func item_menu_only(context) -> bool:
	return _cx_menu(context) and "wheel" not in context and "entries" not in context and "history" not in context \
		and not context.has_method("preview") and not context.has_method("can_shortcut")

static func world_menu_only(desktop) -> bool:
	return _cx_menu(desktop) and "radial" not in desktop and "radial_stack" not in desktop \
		and "radial_entries" not in desktop and "radial_history" not in desktop \
		and not desktop.has_method("show_radial") and not desktop.has_method("radial_preview") \
		and not desktop.has_method("radial_select")

static func _legacy_inventory_idle(ui) -> bool:
	for owner in [ui.inventory, ui.inventory_windows.alternate]:
		if not (owner.ui is RefCounted) or not is_instance_valid(owner.alloy_inventory) \
				or "frame_skin" in owner or "equipment_skin" in owner or "gold" in owner \
				or "icons" in owner or "views" in owner or owner.ui.has_method("setup") \
				or owner.has_method("_refresh_rows") or owner.has_method("prewarm_icons"):
			return false
		if owner == ui.inventory:
			if not item_menu_only(owner.item_context): return false
			if owner.stack_dialog.get_script() != preload("res://tools/alloy/cx_stack_popup.gd") \
					or owner.store_skin.get_script() != preload("res://tools/alloy/cx_store.gd"): return false
		elif owner.item_tooltips != null or owner.store_skin != null \
				or owner.stack_dialog != null or owner.item_context != null: return false
	return true

static func _button(window: Window, at: Vector2, down: bool, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = at
	event.global_position = at
	event.pressed = down
	if down: event.button_mask = MOUSE_BUTTON_MASK_RIGHT if button == MOUSE_BUTTON_RIGHT else MOUSE_BUTTON_MASK_LEFT
	window.push_input(event, true)


# Run on isolated DensePerf before the first inventory window is shown. Exercise
# all non-inventory roots with real owners. The opt-in self trial also opens
# and closes the controlled player's character record before Examine.
static func action_menus(check, world, visit: Dictionary, target: int) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var party = desktop.party
	var window: Window = session.root
	var actor: int = world.controlled_id
	var center := (window.get_visible_rect().size * 0.5).floor()
	var evidence := {}
	visit.actionMenus = evidence
	var slot := -1
	for index in desktop.quickbar.buttons:
		if index < desktop.quick_bindings.size() and desktop.quickbar.buttons[index].is_visible_in_tree() \
				and int(desktop.quick_bindings[index].get("type", 0)) != 1:
			slot = index
			break
	if slot < 0: return "No non-item Wizard shortcut"
	var trial := OS.get_environment("NWNANALOG_ALLOY_SELF_CHECK") == "1"
	if OS.get_environment("NWNANALOG_ALLOY_SHEET_CHECK") == "1" and not trial:
		return "The character sheet check requires the isolated SelfActions trial"
	var sources := ["portrait", "keyboard", "quickbar"]
	if OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") == "1":
		# The installed level button covers the portrait. The ordinary
		# character still exercises the portrait menu on its own trial.
		var row: Dictionary = party.rows[0]
		var level: BaseButton = party.cards[row.entryId].get_node("Box/Level")
		if row.id != actor or not row.canLevelUp or not level.call(&"_has_point", level.size * 0.5) \
				or not visit.get("levelClass", {}).get("success", false):
			return "Missing verified Level Up overlay before menu input"
		evidence.levelOverlay = true
		sources.erase("portrait")
	if trial:
		if not check.result.functional_only or check.result.endpoint != "127.0.0.1:5135" \
				or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1" or actor == target:
			return "Self pin check requires isolated DensePerf and a separate placeable"
		sources.append_array(["pinSheet", "useSheet", "unpinPlaceable", "unpinCreature", "restoredCreature"])
	sources.append("placeable")
	for source in sources:
		if not check._same_visit(world, visit) or not _legacy_inventory_idle(ui) \
				or not world_menu_only(desktop) or desktop.radial_active() or ui.inventory.item_context.active() \
				or ui.inventory.alloy_inventory.opened:
			return "Unexpected menu owner before " + source
		var expected := actor
		var kind := "Creature"
		match source:
			"portrait", "pinSheet", "unpinCreature", "restoredCreature":
				var row: Dictionary = party.rows[0]
				var button: BaseButton = party.cards[row.entryId].get_node("Box/Portrait")
				var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
				if row.id != actor or not button.call(&"_has_point", button.size * 0.5):
					return "Not the controlled player's CX portrait"
				Tips._move(window, point)
				_button(window, point, true, MOUSE_BUTTON_RIGHT)
				_button(window, point, false, MOUSE_BUTTON_RIGHT)
			"keyboard":
				# Do not warp the physical mouse during an unattended test.
				if ui.mouse_cursor.hardware_enabled:
					desktop.open_radial({"id":actor, "origin":"keyboard"}, center)
					evidence.keyboardEntry = "Action62 handoff"
				else:
					desktop.open_keyboard_self_radial()
					evidence.keyboardEntry = "open_keyboard_self_radial"
			"quickbar":
				kind = "Quickbar"
				expected = 0
				evidence.shortcut = slot
				var button: BaseButton = desktop.quickbar.buttons[slot]
				var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
				if not button.call(&"_has_point", button.size * 0.5): return "No CX quickbar hit"
				Tips._move(window, point)
				_button(window, point, true, MOUSE_BUTTON_RIGHT)
				_button(window, point, false, MOUSE_BUTTON_RIGHT)
			"placeable", "useSheet", "unpinPlaceable":
				kind = "Placeable"
				expected = target
				# The sheet or a moving crowd member can still cover this point.
				# Retain the original owner and require the same live pick before dispatch.
				var point: Vector2
				var hit: Dictionary
				var owner = world.instances.get(target)
				for attempt in 180:
					if not check._same_visit(world, visit) or session.closing or not is_instance_valid(owner) \
							or world.instances.get(target) != owner or not session.registry.bounds.has(target) \
							or not session._alloy_renderer.owns_prop(target, owner):
						return "Lost the selected placeable while waiting for " + source
					# A walking actor may cover the centre for the entire wait.
					# Aim at other heights on that same object. Only a real, visible
					# hit on the original instance can dispatch its menu.
					var box: AABB = session.registry.bounds[target]
					var fraction: float = [0.0, 0.25, -0.25, 0.4, -0.4][attempt % 5]
					var aim := box.get_center() + Vector3.UP * box.size.y * fraction
					point = GuiPoint.world_point(session.camera, aim, true)
					var covered: bool = not point.is_finite() or not window.get_visible_rect().has_point(point) or session.world_input._pointer_surface_blocked(point)
					hit = {} if covered else session.registry.pick(session.camera, point)
					if hit.get("id", -1) == target and session.registry.target_reveal_admitted(target, owner): break
					if attempt == 179:
						return "Placeable %d blocked during %s • hit %s, HUD %s" % [target, source, hit.get("id", -1), covered]
					await RenderingServer.frame_post_draw
				session.world_input.context_action.call(hit, point)
		if not desktop.radial_active() or not desktop.is_current():
			return "CX did not admit the " + source + " menu " + str({
				"foreground":window.has_focus(), "chatFocus":ui.chat._focused, "current":desktop.is_current(),
				"actor":not desktop.actor().is_empty(), "target":not desktop.target.is_empty(),
				"modal":ui.modal_order.has_live_top(), "request":desktop.radial_request_id(),
				"inventory":ui.inventory.alloy_inventory._current(), "failure":desktop.alloy_menu._failure})
		var request: int = desktop.radial_request_id()
		# The last popup's drawing survives until CX records a new frame.
		var admitted: int = session._alloy_renderer.frame_count
		while check.is_processing() and not session.closing:
			await RenderingServer.frame_post_draw
			if not check._same_visit(world, visit) or session.closing: return "Lost " + source + " menu session"
			if request <= 0 or request != desktop.radial_request_id() or not desktop.is_current() or not desktop.quickbar.suppress_chords.call():
				return "Stale " + source + " menu"
			if session._alloy_renderer.frame_count <= admitted: continue
			var menu: Variant = session._alloy_renderer.stats().inventory.menu
			if menu == null or menu.vertices <= 0: continue
			menu.admittedFrame = admitted
			menu.presentedFrame = session._alloy_renderer.frame_count
			evidence[source] = menu
			if menu.kind != kind or menu.target != expected or menu.item != 0 or menu.headerIcon \
					or menu.depth != 1 or menu.rows <= 0 or menu.actionIcons <= 0:
				return "Incorrect native " + source + " menu: " + str(menu)
			if source in ["pinSheet", "useSheet", "unpinPlaceable", "unpinCreature"]:
				var issue := await _self_sheet(check, world, visit, source, request, menu)
				if not issue.is_empty(): return issue
				if source == "useSheet": break
			if trial and source in ["restoredCreature", "placeable"]:
				if menu.points.any(func(p): return p.get("self") == "self:sheet") \
						or menu.context != null or not menu.testProfile:
					return "CX retained a self pin after Unpin on " + kind
				if source == "restoredCreature" and menu.labels != evidence.portrait.labels:
					return "CX did not restore the original portrait actions"
			if source == "placeable":
				menu.actorLifetime = desktop.world_context.actionActor.lifetime
				menu.lifetime = desktop.world_context.actionTarget.lifetime
				return _menu_click(window, ui, menu, 0, 549, false)
			var focus := window.gui_get_focus_owner()
			var focus_class := focus.get_class() if is_instance_valid(focus) else ""
			preload("res://tools/alloy/chat_check.gd")._key(window, KEY_ESCAPE)
			await RenderingServer.frame_post_draw
			if not check._same_visit(world, visit) or session.closing: return "Lost session closing " + source
			if desktop.radial_active() or desktop.radial_request_id() != 0 or desktop.quickbar.suppress_chords.call() \
					or session._alloy_renderer.stats().inventory.menu != null:
				var state: Dictionary = session._alloy_renderer.stats()
				evidence.escape = {"source":source, "visible":desktop.radial_active(), "request":desktop.radial_request_id(),
					"chordsBlocked":desktop.quickbar.suppress_chords.call(), "cxMenu":state.inventory.menu != null,
					"before":menu.presentedFrame, "after":session._alloy_renderer.frame_count, "window":window.has_focus(),
					"chat":ui.chat._focused, "editing":ui.chat.keyboard, "modal":ui.modal_order.has_live_top(),
					"context":menu.context, "focusControl":focus_class, "inventory":ui.inventory.alloy_inventory._current(),
					"keyboard":state.interact.mouse.keyboard if state.get("interact") is Dictionary else null}
				return "Escape retained the " + source + " menu " + str(evidence.escape)
			if source == "quickbar":
				var info_error: String = await preload("res://tools/alloy/shortcut_info_check.gd").run(
						check, world, visit, _button, _menu_click)
				if not info_error.is_empty(): return info_error
				if trial:
					var macro_error: String = await preload("res://tools/alloy/macro_check.gd").run(
							check, world, visit, _button, _menu_click)
					if not macro_error.is_empty(): return macro_error
			break
	return "No action menu selection"

static func _pin_click(window: Window, desktop, hit: Dictionary, button: MouseButton) -> String:
	var point := window.get_final_transform().affine_inverse() * Vector2(hit.x, hit.y)
	if hit.disabled or not desktop.alloy_menu.blocks_pointer(point): return "Unavailable CX self pin row"
	Tips._move(window, point)
	_button(window, point, true, button)
	_button(window, point, false, button)
	return ""

# CX keeps a distinct editing popup above the root. Read the currently drawn
# level afresh after each click, including the relayout following a change.
static func _self_sheet(check, world, visit: Dictionary, source: String, request: int, root: Dictionary) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var window: Window = session.root
	var label: String = ui.text.raw({"strRef":1059})
	var adding := source == "pinSheet"
	var using_pin := source == "useSheet"
	if not root.testProfile or root.context != null or desktop.sheet.wanted or label.is_empty():
		return "Self pin trial needs a private profile, clean menu and closed sheet"
	var previous_view: int = desktop.sheet.view_id
	var row: Dictionary = {}
	for index in root.points.size():
		var hit: Dictionary = root.points[index]
		if adding:
			if hit.get("self") == "self:sheet": return "CX already had a self pin before the trial"
			if hit.slot != 0: continue
		elif hit.get("self") != "self:sheet": continue
		if not row.is_empty() or hit.child or root.labels[index] != label:
			return "Unexpected CX Character Sheet entry on " + root.kind
		row = hit
	if row.is_empty(): return "Missing CX Character Sheet row for " + source
	var proof := {"target":root.target, "row":row, "contexts":[]}
	visit.actionMenus[source + "Proof"] = proof
	if using_pin and OS.get_environment("NWNANALOG_ALLOY_SHEET_CHECK") == "1":
		preload("res://tools/alloy/sheet_check.gd").observe(desktop, visit)
	var issue := _pin_click(window, desktop, row, MOUSE_BUTTON_LEFT if using_pin else MOUSE_BUTTON_RIGHT)
	if not issue.is_empty(): return issue
	var actions := ["Also show on", "Everywhere (as self)"] if adding else ["Unpin"]
	var step := 0
	var clicked: int = session._alloy_renderer.frame_count
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing or ui != session.gameplay_ui \
				or not _legacy_inventory_idle(ui) or not world_menu_only(desktop):
			return "Lost CX self pin ownership during " + source
		if session._alloy_renderer.frame_count <= clicked: continue
		var menu: Variant = session._alloy_renderer.stats().inventory.menu
		if using_pin:
			if not desktop.sheet.wanted or desktop.sheet.view_id <= 0 or desktop.sheet.view_id == previous_view: continue
			if menu != null or desktop.radial_active() or desktop.radial_request_id() != 0 \
					or desktop.current_sheet_target() != world.controlled_id or not desktop.sheet_context.is_empty():
				return "Placeable self pin did not open the controlled player's record"
			proof.actor = desktop.current_sheet_target()
			proof.view = desktop.sheet.view_id
			if OS.get_environment("NWNANALOG_ALLOY_SHEET_CHECK") == "1":
				issue = await preload("res://tools/alloy/sheet_check.gd").run(check, world, visit, _button)
				if not issue.is_empty(): return issue
			else:
				desktop.sheet.close_sheet()
			await RenderingServer.frame_post_draw
			if not check._same_visit(world, visit) or session.closing or desktop.sheet.wanted \
					or desktop.current_sheet_target() != null:
				return "Controlled character record did not close"
			proof.closed = true
			return ""
		if menu == null or not menu.testProfile or menu.kind != root.kind or menu.target != root.target \
				or not desktop.is_current() or request != desktop.radial_request_id() or desktop.sheet.wanted:
			return "Lost private CX pin menu during " + source
		if step == actions.size():
			if menu.context != null or menu.vertices <= 0: continue
			var pins: Array = menu.points.filter(func(p): return p.get("self") == "self:sheet")
			if pins.size() != int(adding) or (adding and pins[0].disabled):
				return "Unexpected CX self pin count or availability after " + source
			proof.pins = pins.size()
			return ""
		var popup: Variant = menu.context
		if popup == null or popup.depth != step + 1 or popup.vertices <= 0: continue
		var index: int = popup.labels.find(actions[step])
		if index < 0 or popup.points[index].child != (step + 1 < actions.size()):
			return "Missing CX self pin command " + actions[step]
		proof.contexts.append(popup)
		issue = _pin_click(window, desktop, popup.points[index], MOUSE_BUTTON_LEFT)
		if not issue.is_empty(): return issue
		clicked = session._alloy_renderer.frame_count
		step += 1
	return "Interrupted self pin trial"

# Use CX's row and hit, and verify
# the localized action before pressing anything. Never choose a mutation.
static func _menu_click(window: Window, ui, menu: Dictionary, slot: int, ref: int, child: bool) -> String:
	var label: String = ui.text.raw({"strRef":ref})
	for index in menu.points.size():
		var hit: Dictionary = menu.points[index]
		if hit.slot != slot: continue
		if hit.disabled or hit.child != child or label.is_empty() or menu.labels[index] != label:
			return "Unexpected CX action in slot %d: %s" % [slot, menu.labels]
		var point := window.get_final_transform().affine_inverse() * Vector2(hit.x, hit.y)
		var owner = ui.inventory.item_context if menu.item != 0 else ui.desktop.alloy_menu
		if not owner.blocks_pointer(point): return "CX did not own the menu row"
		Tips._move(window, point)
		_button(window, point, true)
		_button(window, point, false)
		return ""
	return "Missing CX slot %d in %s" % [slot, menu.labels]

static func _cell(inv: Dictionary, id: int) -> Dictionary:
	for icon in inv.icons:
		if icon.kind == "Cell" and icon.item == id: return icon
	return {}

# Drag one known backpack item and cancel inside CX. Never drop it on the
# world, transfer it to another player or modify the character's loadout.
static func _cancel_drag(window: Window, cx, hit: Dictionary) -> String:
	var point := window.get_final_transform().affine_inverse() * Vector2(hit.x, hit.y)
	if not cx.blocks_pointer(point): return "CX lost the selected backpack hit"
	Tips._move(window, point)
	_button(window, point, true)
	var motion := InputEventMouseMotion.new()
	motion.position = point + Vector2(9, 0)
	motion.global_position = motion.position
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	window.push_input(motion, true)
	var held: bool = cx.dragging
	if held: preload("res://tools/alloy/chat_check.gd")._key(window, KEY_ESCAPE)
	_button(window, point, false)
	if not held or cx.dragging or not cx.opened: return "CX drag did not start and cancel on the disclosed item"
	return ""

# Only the isolated display run may interrupt an open search. Keep the real
# selected item and editor alive across a second minimize at the original size.
static func _inventory_restore(check, world, visit: Dictionary, cx, before: Dictionary, result: Dictionary) -> String:
	var window: Window = check.session.root
	var renderer = check.session._alloy_renderer
	if window.mode != Window.MODE_WINDOWED or not window.has_focus(): return "Inventory display check needs its own focused window"
	var proof := {"view":before.view, "page":before.page, "search":before.search, "hidden":false,
			"lostFocus":false, "hiddenSamples":0, "refreshRequested":false, "restored":false}
	result.restore = proof
	var requested := false
	var issue := ""
	# Windows can deliver focus loss between samples or only after restore.
	var lost := func(): proof.lostFocus = true
	window.focus_exited.connect(lost)
	window.mode = Window.MODE_MINIMIZED
	for i in 240:
		await check.get_tree().process_frame
		if not check.is_processing() or check.session.closing: break
		if not check._same_visit(world, visit) or renderer != check.session._alloy_renderer or not is_instance_valid(cx):
			issue = "Lost the inventory session during minimize"
			break
		var state: Dictionary = renderer.stats()
		var inv: Variant = state.get("inventory")
		if not inv is Dictionary or inv.owner != before.owner or inv.view != before.view or not inv.open \
				or inv.page != before.page or inv.search != before.search or cx.view != before.view or state.faults:
			issue = "Inventory ownership, page or search changed during minimize"
			break
		if not window.has_focus(): proof.lostFocus = true
		if not proof.hidden:
			if window.mode != Window.MODE_MINIMIZED or state.surfaceVisible or window.transparent_bg:
				proof.hiddenSamples = 0
				continue
			proof.hiddenSamples += 1
			if cx._current() or cx.blocks_pointer(Vector2.ZERO) or cx.ui.chat._focused or cx.ui.chat.keyboard:
				issue = "Minimized inventory accepted input"
				break
			# Revisit the real repository while hidden. Do not force a server
			# request, a change of owner or a new item to simulate an update.
			if not proof.refreshRequested:
				cx.observe_inventory()
				proof.refreshRequested = true
				continue
			if proof.hiddenSamples < 6 or cx._dirty: continue
			proof.hidden = true
			proof.hiddenPresents = state.presents
			window.mode = Window.MODE_WINDOWED
			continue
		if window.mode != Window.MODE_WINDOWED or not state.surfaceAligned or not state.surfaceVisible \
				or state.presents <= proof.hiddenPresents: continue
		if not window.has_focus() and not requested:
			requested = true
			window.grab_focus()
		if not window.has_focus() or not cx.ui.chat._focused or not inv.keyboard or not cx.keyboard: continue
		if _cell(inv, int(result.hits.Cell.item)).is_empty(): continue
		proof.restored = true
		break
	if is_instance_valid(window) and window.focus_exited.is_connected(lost): window.focus_exited.disconnect(lost)
	if proof.restored or not check.is_processing() or check.session.closing: return ""
	if window.mode == Window.MODE_MINIMIZED: window.mode = Window.MODE_WINDOWED
	return issue if not issue.is_empty() else "No restored item and keyboard for CX search " + str(proof)

static func run_inventory(check, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1": return ""
	var ui = check.session.gameplay_ui
	var cx = ui.inventory.alloy_inventory
	var window: Window = check.session.root
	var result := {"waiting":"closed", "idle":0, "opened":0, "cleared":0}
	visit.get_or_add("hudTooltips", {}).item = result
	if not check._same_visit(world, visit) or cx == null or cx.player != world.controlled_id \
			or cx.opened or ui.inventory.ui.wanted or ui.desktop.area_map.wanted:
		return "CX inventory requires an idle current player"
	var previous := -1
	while check.is_processing() and not check.session.closing:
		await RenderingServer.frame_post_draw
		if not check.is_processing() or check.session.closing: return ""
		if not check._same_visit(world, visit) or ui != check.session.gameplay_ui or cx.generation != visit.epoch:
			return "Lost player while testing CX inventory"
		if not _legacy_inventory_idle(ui): return "Legacy inventory jobs, layout or input active during " + result.waiting
		var state: Dictionary = check.session._alloy_renderer.stats()
		if previous == state.presents: continue
		previous = state.presents
		var inv: Variant = state.get("inventory")
		if not inv is Dictionary or inv.owner != world.controlled_id or inv.view != cx.view or state.faults != 0:
			return "Missing CX inventory owner or stale window"
		if inv.get("associate") != null or inv.readOnly or inv.player != inv.owner:
			return "Unexpected owner or access state on the controlled CX inventory"
		result.pageState = [inv.page, inv.firstPage, inv.lastPage, inv.selected, inv.awaiting]
		match result.waiting:
			"closed":
				if inv.open: return "Inventory opened before player command"
				result.idle += 1
				if result.idle < 2: continue
				result.waiting = "server receipts"
				ui.desktop.panel("inventory")
				if not cx.opened or not ui.inventory.ui.wanted: return "CX did not receive player open"
			"server receipts":
				if not inv.open: return "CX lost the inventory after open"
				result.rows = inv.rows
				result.slots = inv.slots
				result.disclosed = inv.disclosed
				result.skin = inv.skin
				result.missing = inv.skinMissing
				var hits := {}
				for icon in inv.icons:
					var obj: Dictionary = ui.inventory.objects.get(int(icon.item), {})
					var where: Variant = obj.get("inventoryLocation")
					if not where is Dictionary or where.ownerId != inv.owner: continue
					if (icon.kind == "Cell" and where.channel == "R") or (icon.kind == "Slot" and where.channel == "I"):
						var admission := int(obj.get("inventoryAdmission", 0))
						if admission <= 0 or ui.inventory._action_cell(int(icon.item)).get("inventoryAdmission") != admission:
							return "Missing server admission on CX inventory selection"
						hits[icon.kind] = icon.merged({"admission":admission})
				result.hits = hits
				if not hits.has("Cell") or not hits.has("Slot"): continue
				result.opened += 1
				if result.opened < 2: continue
				result.waiting = "CX item tooltip"
				result.firstPage = inv.page
				var at := Vector2(hits.Cell.x, hits.Cell.y)
				Tips._move(window, window.get_final_transform().affine_inverse() * at)
				# Read the delivered event before the next window poll publishes the desktop pointer.
				var delivered: Dictionary = check.session._alloy_renderer.stats().inventory
				result.motion = delivered.get("itemHover")
			"CX item tooltip":
				if not inv.open or not Tips._godot_clear(ui.inventory.item_tooltips): return "Inventory tooltip conflict"
				var hovered: Variant = result.motion if result.motion is Dictionary else inv.get("itemHover")
				if hovered is Dictionary and hovered.item == result.hits.Cell.item:
					result.hovered = hovered
					if not hovered.disclosed: return "CX hovered a withdrawn inventory item"
					var received: Dictionary = ui.inventory.objects[int(hovered.item)].item
					result.overrideMode = int(received.get("field2b8", 0))
					if result.overrideMode == 0 and hovered.nameLength > 0 and hovered.tipLength == 0:
						return "CX received an empty tooltip for a named inventory item " + str(hovered)
				if inv.tips <= 0: continue
				if ClassDB.class_has_integer_constant(&"NwnAlloy", &"CX_INVENTORY_WORN") and (
						not result.has("hovered") or result.hovered.gameReader or not result.hovered.tipLength > 0):
					return "Tooltip draw without the selected CX item input " + str(result)
				result.vertices = inv.tips
				result.waiting = "CX focus"
				# CX checks TabTarget before the inventory. Its default F binding can
				# consume Ctrl+F even when no editor or menu has focus.
				result.searchInput = {
					"window":window.has_focus(), "modal":ui.modal_order.has_live_top(),
					"editor":is_instance_valid(window.gui_get_focus_owner()), "menu":inv.menu != null,
					"blocked":cx.suppress_chords(), "tabActive":state.interact.tabActive
				}
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_F, 0, true)
				var after_focus: Dictionary = check.session._alloy_renderer.stats().inventory
				result.ctrlF = {"native": after_focus.keyboard, "received": cx.keyboard}
				if not cx.keyboard or not after_focus.keyboard: return "CX did not accept Ctrl+F %s %s" % [result.ctrlF, result.searchInput]
			"CX focus":
				if not inv.keyboard or not ui.key_bindings.blocked(): return "CX search does not own the keyboard"
				result.initialSearch = inv.search
				result.waiting = "CX search"
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_A, 97)
				result.afterKey = check.session._alloy_renderer.stats().inventory.search
			"CX search":
				if not inv.keyboard or inv.search != 1: return "CX search did not receive the typed character %s" % [inv]
				if visit.has("windowChanges") and check.result.endpoint == "127.0.0.1:5135" and check.result.functional_only:
					var issue := await _inventory_restore(check, world, visit, cx, inv, result)
					if not issue.is_empty() or check.session.closing or not check.is_processing(): return issue
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_BACKSPACE)
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_ESCAPE)
				if not cx.opened or cx.keyboard: return "Escape failed to leave CX inventory search"
				# A cached page stays visible during a request. Save the actual
				# item receipt so that a return cannot pass on retained rows.
				var current: Dictionary = ui.inventory.objects.get(int(result.hits.Cell.item), {})
				result.departure = int(current.get("inventoryLocation", {}).get("addSerial", 0))
				if result.departure <= 0 or current.get("inventoryAdmission") != result.hits.Cell.admission:
					return "Lost backpack admission before changing pages"
				result.waiting = "page change"
				cx.cycle_backpack_tab(1 if result.firstPage == 0 else -1)
			"page change":
				if not inv.open or inv.search != 0: return "CX search did not release the window"
				if inv.page == result.firstPage or inv.firstPage != inv.lastPage or inv.selected != inv.page or inv.awaiting >= 0: continue
				result.secondPage = inv.page
				result.waiting = "page return"
				cx.cycle_backpack_tab(-1 if result.firstPage == 0 else 1)
			"page return":
				if inv.page != result.firstPage or inv.firstPage != inv.lastPage or inv.selected != inv.page or inv.awaiting >= 0: continue
				var id := int(result.hits.Cell.item)
				var current: Dictionary = ui.inventory.objects.get(id, {})
				var source: Dictionary = ui.inventory._action_cell(id)
				if current.get("replicationRemoved", false) or source.get("channel") != "R" or source.get("ownerId") != inv.owner \
						or source.get("inventoryAdmission") != result.hits.Cell.admission:
					return "Backpack admission changed during page return"
				var serial := int(current.get("inventoryLocation", {}).get("addSerial", 0))
				if serial <= result.departure or current.get("inventoryLocationStatus") != "current": continue
				var cell := _cell(inv, id)
				if cell.is_empty(): continue
				result.returned = serial
				if check.result.endpoint == "127.0.0.1:5135" and check.result.functional_only:
					var issue := _cancel_drag(window, cx, cell)
					if not issue.is_empty(): return issue
					result.dragCancelled = true
					result.waiting = "CX menu request"
				else:
					result.waiting = "close inventory"
			"CX menu request":
				if not inv.open or cx.dragging or not inv.has("menu") or inv.menu != null or ui.inventory.item_context.active():
					return "CX inventory was not idle before the item menu request"
				var id := int(result.hits.Cell.item)
				var hit := _cell(inv, id)
				var source: Dictionary = ui.inventory._action_cell(id)
				var current: Dictionary = ui.inventory.objects.get(id, {})
				var serial := int(current.get("inventoryLocation", {}).get("addSerial", 0))
				var observed := {"presented":not hit.is_empty(), "rows":inv.rows, "icons":inv.icons.size(),
					"channel":source.get("channel",""), "owned":source.get("ownerId") == inv.owner,
					"admission":source.get("inventoryAdmission",0), "addSerial":serial}
				result.get_or_add("menuCells", []).append(observed)
				if hit.is_empty() or source.get("channel") != "R" or source.get("ownerId") != inv.owner \
						or source.get("inventoryAdmission") != result.hits.Cell.admission or serial < result.returned \
						or current.get("inventoryLocationStatus") != "current":
					return "CX item menu lost its current player backpack cell"
				var point := window.get_final_transform().affine_inverse() * Vector2(hit.x, hit.y)
				if not cx.blocks_pointer(point): return "CX did not own the backpack menu hit"
				result.menuHit = hit
				Tips._move(window, point)
				_button(window, point, true, MOUSE_BUTTON_RIGHT)
				_button(window, point, false, MOUSE_BUTTON_RIGHT)
				result.waiting = "CX menu draw"
			"CX menu draw":
				if not inv.open or not cx.opened or not ui.inventory.ui.wanted: return "Right-click closed the CX inventory"
				if inv.menu == null: continue
				var menu: Dictionary = inv.menu
				if menu.item != result.menuHit.item or not ui.inventory.item_context.active() or not ui.inventory.item_context.is_current():
					return "CX item menu has the wrong live item owner"
				if menu.depth <= 0 or menu.rows <= 0: return "CX item menu opened without an action list"
				if menu.vertices <= 0 or menu.labels.is_empty() or not menu.headerIcon or menu.actionIcons <= 0: continue
				if result.get("menuCleared", 0) == 2:
					result.examineBefore = int(ui.stats.examines)
					var issue := _menu_click(window, ui, menu, 0, 549, false)
					if not issue.is_empty(): return issue
					result.waiting = "CX menu examine"
					continue
				result.menu = menu
				var issue := _menu_click(window, ui, menu, 1, 557, true)
				if not issue.is_empty(): return issue
				result.waiting = "CX menu child"
			"CX menu child":
				if inv.menu == null or inv.menu.item != result.menuHit.item: return "CX item menu lost its root"
				if inv.menu.depth < 2 or inv.menu.vertices <= 0: continue
				if not inv.menu.points.any(func(hit): return hit.slot >= 0):
					return "CX did not receive any real spell menu actions"
				result.child = inv.menu
				result.waiting = "CX menu back"
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_ESCAPE)
			"CX menu back":
				if inv.menu == null or inv.menu.item != result.menuHit.item: return "Escape closed the entire CX tree"
				if inv.menu.depth != 1 or inv.menu.labels != result.menu.labels: continue
				result.menuCleared = 0
				result.waiting = "CX menu escape"
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_ESCAPE)
			"CX menu escape":
				if not inv.open or not cx.opened or not ui.inventory.ui.wanted or cx.dragging or cx.keyboard:
					return "Item menu Escape did not leave the CX player inventory open"
				if inv.menu != null or ui.inventory.item_context.active():
					if result.menuCleared != 0: return "CX item menu returned after Escape"
					continue
				result.menuCleared += 1
				if result.menuCleared < 2: continue
				result.waiting = "CX menu request"
			"CX menu examine":
				if not inv.open or not cx.opened or not ui.inventory.ui.wanted: return "Examine closed the player inventory"
				if inv.menu != null or ui.inventory.item_context.active(): return "CX retained the activated menu"
				if int(ui.stats.examines) <= result.examineBefore or not ui.examine.is_visible_in_tree(): continue
				if int(ui.examine.state.get("targetId", -1)) != int(result.menuHit.item):
					return "Examine arrived for a different inventory item"
				var record: Dictionary = ui.examine.state
				if record.get("inventoryAdmission") != result.hits.Cell.admission or not ui.examine_skin.current_inventory_item(record):
					return "Examine arrived for a different inventory admission or player"
				result.examineAdmission = record.inventoryAdmission
				result.examineActorLifetime = record.actorLifetime
				result.examined = int(ui.examine.state.targetId)
				result.examineView = {}
				var examine_issue: String = await preload("res://tools/alloy/examine_check.gd").close(
						check, world, visit, "item", result.examined, result.examineView, _button)
				if not examine_issue.is_empty(): return examine_issue
				if not cx.opened or not ui.inventory.ui.wanted or not _legacy_inventory_idle(ui):
					return "Closing Examine lost the native inventory"
				result.waiting = "close inventory"
			"close inventory":
				result.waiting = "retire"
				Tips.dismiss(check)
				ui.desktop.panel("inventory")
				if cx.opened or ui.inventory.ui.wanted: return "CX did not receive player close"
			"retire":
				if inv.open or inv.keyboard or inv.tips != 0 or not inv.icons.is_empty(): return "Closed CX inventory still active"
				if inv.get("menu") != null or ui.inventory.item_context.active(): return "CX item menu survived inventory close"
				result.cleared += 1
				if result.cleared < 2: continue
				if visit.generation == 1 and check.result.endpoint == "127.0.0.1:5135" and check.result.functional_only:
					result.waiting = "suspended"
					ui.set_gui_suspended(true)
					continue
				result.waiting = "finished"
			"suspended":
				if state.partyPanel != null: continue
				if ui.presentation_enabled or inv.open: return "Unexpected inventory or HUD while suspended"
				result.waiting = "inventory alone"
				ui.toggle_inventory()
				if not cx.opened or not ui.inventory_revealed(): return "Inventory could not be opened alone"
			"inventory alone":
				if state.partyPanel != null or ui.presentation_enabled: return "Inventory reveal also forced the party panel on"
				if inv.awaiting >= 0 or inv.icons.is_empty(): continue
				var hit: Dictionary = inv.icons[0]
				Tips._move(window, window.get_final_transform().affine_inverse() * Vector2(hit.x, hit.y))
				result.waiting = "inventory pointer"
			"inventory pointer":
				if inv.tips <= 0: continue
				result.isolatedTip = inv.tips
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_ESCAPE)
				if cx.opened or ui.inventory_revealed(): return "Inventory-only Escape did not close the inventory"
				ui.set_gui_suspended(false)
				result.waiting = "finished"
			"finished":
				if not ui.presentation_enabled or state.partyPanel == null: continue
				if inv.open or cx.keyboard: return "Inventory leaked after hide"
				result.erase("waiting")
				result.success = true
				print("ALLOY live • CX inventory • ", result)
				return ""
	return ""

static func _hover(check, world, visit: Dictionary, button: BaseButton, model: String, raw: PackedByteArray) -> String:
	var session = check.session
	var window: Window = session.root
	var renderer = session._alloy_renderer
	var ui = session.gameplay_ui
	var party = ui.desktop.party
	var tips = ui.inventory.item_tooltips
	var router = tips.router
	var result := {"waiting":"hover","submitted":0,"cleared":0}
	visit.get_or_add("hudTooltips", {})[model] = result
	var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
	if not router.alloy_bound() or not tips.controls.has(button.get_instance_id()) \
			or not button.get_meta("native_tooltip_managed",false) or not button.get_tooltip(button.size * 0.5).is_empty():
		return "Missing exclusive router admission for " + model
	var initial: Dictionary = renderer.stats()
	var previous: int = initial.presents
	var scene: int = initial.partyPanel.scene
	Tips._move(window, point)
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if session.closing or not check.is_processing(): return ""
		if not check._same_visit(world, visit) or renderer != session._alloy_renderer or ui != session.gameplay_ui \
				or not is_instance_valid(button) or not button.is_visible_in_tree() or not is_instance_valid(tips) \
				or tips.closed or tips.router != router or not router.alloy_bound():
			return "HUD tooltip owner changed for " + model
		if not Tips._godot_clear(tips):
			return "Godot tooltip preparation or drawing active for " + model
		var state: Dictionary = renderer.stats()
		var panel: Variant = state.get("partyPanel")
		if state.generation != visit.epoch or state.faults != 0 or not panel is Dictionary or panel.scene != scene \
				or panel.owner != world.controlled_id or not panel.capture or not panel.has("tooltip"):
			return "Lost native HUD during tooltip check for " + model
		if state.presents <= previous: continue
		previous = state.presents
		var input: Dictionary = party.active_alloy_tooltip_input()
		var native: Variant = panel.tooltip
		if result.submitted == 2:
			if router.displayed.get("control") == button or not input.is_empty() or native != null:
				if result.cleared > 0: return "Dismissed tooltip was restored for " + model
				continue
			result.cleared += 1
			if result.cleared < 2: continue
			result.erase("waiting")
			result.success = true
			print("ALLOY live • HUD tooltip • ", model, " • ", result)
			return ""
		if window.gui_get_hovered_control() != button: return "Viewport missed live tooltip target " + model
		if input.is_empty(): continue
		if input.has("error"): return input.error
		var shown: Dictionary = router.displayed
		if shown.get("control") != button or shown.get("controller") != tips or input.source_id != shown.owner \
				or input.point != Vector2(Vector2i(point)) or input.model != model:
			return "Unexpected HUD tooltip source or pointer " + model
		if model == "comparison":
			if not shown.has("comparison") or input.secondary.is_empty() or not input.primary.hex_encode().contains(raw.hex_encode()):
				return "Missing real inventory comparison columns"
			for entry in shown.comparison.equipped:
				var name: PackedByteArray = entry.name.get("nativeRawBytes", PackedByteArray())
				if not name.is_empty() and not input.secondary.hex_encode().contains(name.hex_encode()):
					return "Comparison omitted a disclosed equipped caption"
		elif input.primary != raw or not input.secondary.is_empty():
			return "Incorrect original caption bytes for " + model
		result.waiting = "native text submission"
		if native == null: continue
		if native.model != model or native.bytes != input.primary.size() or native.scene in [0, scene] or native.tooltipScene != native.scene \
				or (native.comparison != null) != (model == "comparison"):
			return "Incorrect CX tooltip owner or byte count for " + model
		if not native.atlas or native.vertices <= 0 or native.issued < 2: continue
		if model == "comparison":
			var second: Dictionary = native.comparison
			if second.scene != native.scene or second.bytes != input.secondary.size() or second.offsetX <= 0 \
					or second.text in [0, native.text] or second.art in [0, native.art]:
				return "Invalid CX comparison text owner"
			if second.vertices <= 0: continue
			result.secondary = second
		if result.submitted > 0 and result.scene != native.scene: return "Still-hovered tooltip was replaced"
		result.merge({"scene":native.scene,"bytes":native.bytes,"vertices":native.vertices,"godot":false}, true)
		result.submitted += 1
		if result.submitted == 2:
			result.waiting = "dismissal"
			Tips._move(window, Vector2(8,8))
	return ""
