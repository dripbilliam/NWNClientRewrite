extends RefCounted

## Use the ordinary viewport, router delay and live inventory receipts. No item
## button is pressed. The enclosing live visit owns the deadline and cancellation.
const Tips := preload("res://tools/alloy/party_tooltip_check.gd")
const MapLayout := preload("res://systems/native_data/area_map_layout.gd")
const Caption := preload("res://systems/native_data/popup_caption_state.gd")

static func run(check, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1": return ""
	var ui = check.session.gameplay_ui
	var skin = ui.desktop.map_frame
	var button: Button = skin.buttons.get("upbutton")
	if not check._same_visit(world, visit) or not is_instance_valid(button) \
			or skin.alloy_view != visit.map.view or not skin.display_ready():
		return "Missing current map zoom control for tooltip check"
	var text: String = ui.text.raw({"strRef":MapLayout.TOOLTIPS.upbutton})
	var caption := Caption.encoded(text)
	if not caption.ready or text.is_empty() or button.tooltip_text != text:
		return "Map zoom tooltip disagrees with the installed string table"
	return await _hover(check, world, visit, button, "label", caption.bytes)

static func _legacy_inventory_idle(ui) -> bool:
	for owner in [ui.inventory, ui.inventory_windows.alternate]:
		var panel = owner.ui
		if not panel.deferred_window or panel.visible or panel.is_processing_input() \
				or panel.equipment != null or panel.repository != null or panel.scene_host != null \
				or panel.loot_window != null or not panel.buttons.is_empty() or not panel.pages.is_empty() \
				or panel.native_frame != null or panel.native_equipment != null or owner.equipment_skin != null \
				or owner.is_processing() or owner.stats.views != 0 or not owner.views.is_empty() \
				or not owner.prewarm_items.is_empty():
			return false
		if owner == ui.inventory:
			if owner.stack_dialog.assets != null or owner.gold.assets != null \
					or owner.frame_skin.get_script() != preload("res://systems/native_gameplay_painter.gd"): return false
		elif owner.frame_skin != null or owner.icons != null or owner.item_tooltips != null \
				or owner.store_skin != null or owner.stack_dialog != null or owner.gold != null \
				or owner.item_context != null or panel.item_count_fonts != null: return false
	return true

static func _button(window: Window, at: Vector2, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = at
	event.global_position = at
	event.pressed = down
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	window.push_input(event, true)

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
			"CX item tooltip":
				if not inv.open or not Tips._godot_clear(ui.inventory.item_tooltips): return "Inventory tooltip conflict"
				if inv.tips <= 0: continue
				result.vertices = inv.tips
				result.waiting = "CX focus"
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_F, 0, true)
				if not cx.keyboard: return "CX did not accept Ctrl+F"
			"CX focus":
				if not inv.keyboard or not ui.key_bindings.blocked(): return "CX search does not own the keyboard"
				result.initialSearch = inv.search
				result.waiting = "CX search"
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_A, 97)
				result.afterKey = check.session._alloy_renderer.stats().inventory.search
			"CX search":
				if not inv.keyboard or inv.search != 1: return "CX search did not receive the typed character %s" % [inv]
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_BACKSPACE)
				preload("res://tools/alloy/chat_check.gd")._key(window, KEY_ESCAPE)
				if not cx.opened or cx.keyboard: return "Escape failed to leave CX inventory search"
				result.waiting = "page change"
				cx.cycle_backpack_tab(1 if result.firstPage == 0 else -1)
			"page change":
				if not inv.open or inv.search != 0: return "CX search did not release the window"
				if inv.page == result.firstPage or inv.firstPage != inv.lastPage or inv.selected != inv.page or inv.awaiting >= 0: continue
				result.secondPage = inv.page
				result.waiting = "page return"
				cx.cycle_backpack_tab(-1 if result.firstPage == 0 else 1)
			"page return":
				if inv.page != result.firstPage or inv.firstPage != inv.lastPage or inv.awaiting >= 0: continue
				if not inv.icons.any(func(icon): return icon.kind == "Cell" and icon.item == result.hits.Cell.item): continue
				if check.result.endpoint == "127.0.0.1:5135" and check.result.functional_only:
					var issue := _cancel_drag(window, cx, result.hits.Cell)
					if not issue.is_empty(): return issue
					result.dragCancelled = true
				result.waiting = "retire"
				Tips.dismiss(check)
				ui.desktop.panel("inventory")
				if cx.opened or ui.inventory.ui.wanted: return "CX did not receive player close"
			"retire":
				if inv.open or inv.keyboard or inv.tips != 0 or not inv.icons.is_empty(): return "Closed CX inventory still active"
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

static func _hover(check, world, visit: Dictionary, button: Button, model: String, raw: PackedByteArray) -> String:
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
		if not Tips._godot_clear(tips) or is_instance_valid(tips.plate) or is_instance_valid(tips.source) \
				or is_instance_valid(tips.comparison_panel) or is_instance_valid(tips.layer):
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
		if native.model != model or native.bytes != input.primary.size() or native.scene in [0, scene] \
				or (native.comparison != null) != (model == "comparison"):
			return "Incorrect CX tooltip owner or byte count for " + model
		if not native.atlas or native.vertices <= 0 or native.issued < 2: continue
		if model == "comparison":
			var second: Dictionary = native.comparison
			if second.scene in [0, scene, native.scene] or second.bytes != input.secondary.size():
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
