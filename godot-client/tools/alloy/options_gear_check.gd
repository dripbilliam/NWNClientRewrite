extends RefCounted
## Only the isolated functional visit invokes this check. All inputs go to
## the live client viewport, including the two halves of the gear click.
const VideoOptionsCheck = preload("res://tools/alloy/video_options_check.gd")
const KeyBindings = preload("res://systems/native_key_bindings.gd")
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Config = preload("res://tools/alloy/config_check.gd")

static func _current(ctx: Dictionary) -> bool:
	var session = ctx.check.session
	return not session.closing and ctx.check._same_visit(ctx.world, ctx.visit) \
		and session._alloy_renderer == ctx.renderer and session.root.has_focus() \
		and is_instance_valid(ctx.ui) and session.gameplay_ui == ctx.ui and ctx.ui.presentation_admitted \
		and is_instance_valid(ctx.menu) and session.render_menu == ctx.menu and ctx.menu.native_scope == ctx.scope \
		and is_instance_valid(ctx.video) and ctx.menu.video_owner == ctx.video \
		and is_instance_valid(ctx.editor) and ctx.menu.key_owner == ctx.editor \
		and is_instance_valid(ctx.frame) and ctx.menu.native_frame == ctx.frame \
		and is_instance_valid(ctx.cx) and ctx.cx == ctx.ui.desktop.alloy_spells and ctx.cx.installed \
		and str(ctx.cx.view) == ctx.proof.view and ctx.cx._current()

static func _legacy_idle(ctx: Dictionary) -> bool:
	if not VideoOptionsCheck.detached(ctx.video): return false
	var keys = ctx.editor
	if not keys is Node or keys is CanvasItem \
			or not keys.find_children("*", "CanvasItem", true, false).is_empty(): return false
	for property in keys.get_property_list():
		if property.name in ["assets", "row_buttons", "row_labels", "row_art_keys", "models", "scroller"]: return false
	var node = ctx.frame
	if node is CanvasItem or "panel" in ctx.menu or "fallback" in ctx.menu: return false
	if not node.find_children("*", "CanvasItem", true, false).is_empty(): return false
	for property in node.get_property_list():
		if property.name in ["stage", "buttons", "confirmation", "assets"]: return false
	return true

static func _native_error(ctx: Dictionary, panel: Dictionary, confirming: bool) -> String:
	if panel.owner != ctx.proof.owner or panel.view != ctx.frame.view or panel.kind != int(confirming) \
			or panel.kind != ctx.frame.kind or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or panel.model.is_empty() or panel.recipe < 0 or panel.buttons.size() != (2 if confirming else 9):
		return "Missing CX Options panel or invalid owner"
	var slots := {}
	for button: Dictionary in panel.buttons:
		var slot := int(button.slot)
		if slot < 0 or slot >= panel.buttons.size() or slots.has(slot) or button.button <= 0 \
				or button.parent <= 0 or button.model.is_empty() or button.recipe < 0 \
				or button.enabled != bool(int(panel.enabledMask) & (1 << slot)):
			return "Invalid CX Options control " + str(button)
		slots[slot] = button.enabled
	if confirming:
		if ctx.frame.save_local or not slots[1] or not ctx.frame.button_admitted("cancelbutton"):
			return "Expected only the first Exit confirmation with Cancel available"
	elif slots[5] or slots[6] or not slots[0] or not slots[4] or not slots[7]:
		return "Unexpected Save, Load, Resume, Exit or Export eligibility"
	var refs := {0:0x2052, 1:0x2053, 2:0x2844} if confirming else {2:0x1baf, 3:0x28ad, 7:0x19a0}
	for label: Dictionary in panel.labels:
		var slot := int(label.slot)
		if not refs.has(slot): continue
		if label.text <= 0 or label.vertices <= 0 or label.caption.is_empty() \
				or label.caption != ctx.ui.text.raw({"strRef":refs[slot]}):
			return "Incorrect resolved Options label at " + str(slot)
		refs.erase(slot)
	if not refs.is_empty(): return "Missing CX Options labels " + str(refs.keys())
	return ""

static func _sample(ctx: Dictionary, stage: String, parent: bool, settings_open: bool, child := false, record := true) -> String:
	var confirming := stage == "confirmation"
	var active := parent or child or confirming
	var before: int = ctx.renderer.stats().presents
	var last := {}
	for frame in 180:
		await RenderingServer.frame_post_draw
		if not _current(ctx): return "Options lost the live window or player while checking " + stage
		var state: Dictionary = ctx.renderer.stats()
		var spells: Variant = state.get("spells")
		if state.faults != 0 or state.generation != ctx.proof.generation or not spells is Dictionary \
				or spells.view != ctx.proof.view or spells.player != ctx.proof.owner or spells.generation != state.generation \
				or not spells.check is Dictionary or not spells.check.get("optionsGear") is Dictionary \
				or not spells.check.get("settings") is Dictionary or not state.has("optionsPanel") or not state.has("keysPanel") or not state.has("videoPanel"):
			return "Missing CX gear or settings observations for this admission during " + stage
		if state.presents < before + 2 or not ctx.renderer.world_presented(ctx.world, ctx.visit.epoch): continue
		var menu = ctx.menu
		var gear: Dictionary = spells.check.optionsGear
		var settings: Dictionary = spells.check.settings
		var owner = ctx.frame
		var native: Variant = state.optionsPanel
		last = {"stage":stage, "presents":state.presents, "gear":gear, "flags":spells.flags,
			"parent":owner.visible and not owner.confirming, "child":menu.key_owner.visible,
			"confirmation":owner.visible and owner.confirming, "panel":native, "legacyIdle":_legacy_idle(ctx),
			"disabledHost":not owner.button_admitted("loadbutton") and not owner.button_admitted("savebutton"),
			"capture":ctx.ui.modal_order.has_pointer_owner(ctx.renderer),
			"controls":menu.native_frame.button_admitted("controlsbutton"),
			"resume":menu.native_frame.button_admitted("resumegamebutton"),
			"art":menu.key_owner.art_ready(), "bindings":ctx.ui.key_bindings.bindings_ready,
			"placeholder":"fallback" in menu, "frame":owner.visible,
			"settings":{"open":settings.open, "keyboard":settings.keyboard,
				"suppress":settings.suppress, "vertices":settings.vertices, "backdrop":settings.backdrop}}
		if menu.playing_options_active != active or ctx.ui.playing_options_active != active \
				or ctx.ui.presentation_enabled == active or last.parent != parent or last.child != child \
				or last.confirmation != confirming or menu.modal_lease.active != (parent or confirming) \
				or menu.key_owner.modal_lease.active != child or owner.confirmation_lease.active != confirming \
				or (confirming and (menu.modal_lease.admits() or not owner.confirmation_lease.admits())) \
				or (parent and not menu.modal_lease.admits()) or (child and not menu.key_owner.modal_lease.admits()) \
				or ctx.ui.modal_order.has_live_top() != active:
			return "Options modal ownership mismatch " + str(last)
		if not last.legacyIdle or not last.disabledHost:
			return "Legacy Options owner or enabled host-only control " + stage
		if state.videoPanel != null or ctx.video.visible or ctx.video.presented or ctx.video.view >= 0 or ctx.video.modal_lease.active:
			return "Inactive Resolution retained its native owner during " + stage
		if not child and (state.keysPanel != null or ctx.editor.presented or ctx.editor.view >= 0):
			return "Inactive Controls retained its native owner during " + stage
		if parent or confirming:
			if not menu.native_playing or not owner.presented or not native is Dictionary or native.presents < 2:
				continue
			if parent and (not last.resume or (stage in ["options", "cancelled", "returned"] and not last.controls)): continue
			var reason := _native_error(ctx, native, confirming)
			if not reason.is_empty(): return reason + " during " + stage + " " + str(native)
		elif native != null:
			return "Inactive Options retained its scene during " + stage
		if stage == "confirmation" and state.get("optionsTooltip") != null:
			return "Exit confirmation retained Load tooltip"
		if last.capture != (stage in ["pressed", "held"]): return "Stale or missing Options press " + str(last)
		if gear.active != active or gear.shown != parent: return "Incorrect Options gate " + str(last)
		if parent:
			if not gear.visible or gear.vertices <= 0 or gear.w <= 0 or gear.h <= 0: continue
			if stage == "hover" and not gear.hover: return "CX did not receive gear motion " + str(last)
		elif gear.visible or gear.hover or gear.vertices != 0:
			return "Inactive gear still owns input or draws " + str(last)
		if settings.open != settings_open or settings.keyboard != settings_open or settings.suppress != settings_open \
				or settings.editing or settings.waiting or spells.flags != (2 if settings_open else 0) \
				or spells.events != 0 or spells.check.menu != null or ctx.cx.keyboard != settings_open:
			return "Settings ownership mismatch " + str(last)
		if settings_open and (settings.vertices <= 0 or not settings.backdrop): continue
		if settings_open:
			# Observe the current world's catalog alongside CX's real frame submission.
			var art: Dictionary = ctx.world.catalog.location("nui_windowh", 3)
			if art.is_empty(): return "Missing settings background in the world catalog"
			var source: String = art.layer.kind
			if ctx.proof.get("backgroundSource", source) != source:
				return "Settings artwork changed within one admission"
			if source == "loose" and OS.get_environment("NWNANALOG_ALLOY_STOCK_WINDOW_BACKGROUND") == "1":
				return "Loose artwork replaced the stock settings background"
			ctx.proof.backgroundSource = source
		if not settings_open and settings.vertices != 0: return "Closed settings still draw " + str(last)
		if not active and ctx.ui.key_bindings.blocked() != settings_open:
			return "Gameplay shortcuts did not follow the CX settings window " + stage
		if settings_open and not active:
			var list: Dictionary = settings.column
			var point := Vector2(list.x + 0.5, list.y + 0.5)
			ctx.settings_point = ctx.check.session.root.get_final_transform().affine_inverse() * point
			if not ctx.cx.blocks_pointer(ctx.settings_point): return "Open settings lost its CX hit"
		if stage == "closed" and ctx.cx.blocks_pointer(ctx.settings_point):
			return "Closed settings retained its CX hit"
		if stage in ["options", "confirmation", "cancelled", "reopened", "newParent"]:
			if ctx.views.has(owner.view): return "Options reused a retired view during " + stage
			ctx.views.append(owner.view)
		ctx.latest = last
		if record: ctx.proof.stages.append(last)
		return ""
	return "No presented Options state for " + stage + " " + str(last)

static func _load_hover(ctx: Dictionary) -> String:
	var root: Window = ctx.check.session.root
	var rect: Rect2 = ctx.frame.bounds("loadbutton")
	var at := rect.get_center()
	var view: int = ctx.frame.view
	if not rect.has_area() or not root.get_visible_rect().has_point(at) or ctx.frame.pick(at) != 5:
		return "The disabled Load button has no CX hit"
	Pointer.Tips._move(root, at)
	var previous: int = ctx.renderer.stats().presents
	var samples := 0
	while ctx.check.is_processing() and not ctx.check.session.closing:
		await RenderingServer.frame_post_draw
		if not _current(ctx) or ctx.frame.view != view or ctx.frame.button_admitted("loadbutton") \
				or not ctx.menu.modal_lease.admits() or ctx.frame.confirming:
			return "Load tooltip lost the active Options owner"
		var state: Dictionary = ctx.renderer.stats()
		if state.faults != 0 or state.generation != ctx.proof.generation or not state.optionsPanel is Dictionary \
				or state.optionsPanel.view != view or state.optionsPanel.owner != ctx.proof.owner or not state.has("optionsTooltip"):
			return "Missing Options or tooltip observation at Load"
		if state.presents <= previous: continue
		previous = state.presents
		var tip: Variant = state.optionsTooltip
		if tip == null:
			if samples > 0: return "Active Load tooltip was withdrawn"
			continue
		if not tip is Dictionary or tip.model != "options" or tip.scene <= 0 or tip.scene != tip.tooltipScene \
				or tip.scene == state.optionsPanel.scene or ctx.frame.pick(at) != 5:
			return "Unexpected native Load tooltip " + str(tip)
		if tip.vertices <= 0 or not tip.atlas: continue
		if samples > 0 and ctx.proof.loadHover.scene != tip.scene:
			return "Options tooltip scene changed while hovering Load"
		samples += 1
		ctx.proof.loadHover = tip.duplicate()
		ctx.proof.loadHover.merge({"view":view, "slot":5, "samples":samples})
		if samples == 2: return ""
	return "Interrupted Options Load tooltip check"

# The menu owns placement and the CX pick. Never synthesize a tag or a
# direct action. Only the first Exit question can be safely cancelled.
static func _click(ctx: Dictionary, tag: String, slot: int) -> String:
	var root: Window = ctx.check.session.root
	var owner = ctx.frame
	var prompt := tag == "cancelbutton"
	if not _current(ctx) or not owner.presented or owner.confirming != prompt or not owner.button_admitted(tag) \
			or (prompt and owner.save_local):
		return "Stale or unavailable Options control " + tag
	var rect: Rect2 = owner.bounds(tag)
	var at := rect.get_center()
	if not rect.has_area() or not root.get_visible_rect().has_point(at) or owner.pick(at) != slot:
		return "Missing native Options hit on " + tag
	var sample: Dictionary = ctx.latest
	Pointer.Tips._move(root, at)
	if owner.pick(at) != slot or owner.view != sample.panel.view or not owner.button_admitted(tag):
		return "Options hit changed before " + tag
	sample.pick = slot
	Pointer._button(root, at, true)
	Pointer._button(root, at, false)
	return ""

static func _controls_owned(ctx: Dictionary, page: int, ticket: int) -> bool:
	var keys = ctx.editor
	return _current(ctx) and keys.visible and keys.page == page \
		and keys.ticket == ticket and ctx.ui.key_bindings.valid_transaction(ticket) \
		and keys.modal_lease.active and keys.modal_lease.admits() and keys.modal_lease.ticket.scope == ctx.scope \
		and ctx.menu.playing_options_active and not ctx.menu.modal_lease.active and not ctx.frame.visible

static func _controls_sample(ctx: Dictionary, page: int, ticket: int, record := true) -> Variant:
	var before: int = ctx.renderer.stats().presents
	var keys = ctx.editor
	for attempt in 120:
		await RenderingServer.frame_post_draw
		if not _controls_owned(ctx, page, ticket): return "Controls lost the active key transaction"
		var state: Dictionary = ctx.renderer.stats()
		if state.faults != 0 or state.generation != ctx.proof.generation or not _legacy_idle(ctx):
			return "Controls generation or legacy owner changed"
		if state.presents <= before: continue
		var native: Variant = state.get("keysPanel")
		if not keys.presented or not native is Dictionary or native.presents < 2: continue
		if state.optionsPanel != null or state.spells.check.optionsGear.visible \
				or keys.generation != state.generation or native.view != keys.view or native.owner != ctx.proof.owner \
				or native.page != page or native.count != keys.rows.size() or native.rows.size() != keys.rows.size() \
				or native.top != keys.top or native.scene <= 0 or native.camera <= 0 or native.panel <= 0 \
				or native.body <= 0 or native.list <= 0 or native.rowScene <= 0 or native.rowCamera <= 0 \
				or native.model != "pnl_opt_key" or native.bodyModel != "pnl_opt_key_page":
			return "Wrong native Controls scene, row list or owner on page " + str(page)
		if native.issued == null or native.issued <= 0: continue
		var tabs := {}
		for label: Dictionary in native.labels:
			var slot := int(label.slot)
			if slot < 0 or slot > 3: continue
			if label.text <= 0 or label.vertices <= 0 or label.caption.is_empty() \
					or int(label.labelRef) != 10408 + slot or label.caption != ctx.ui.text.raw({"strRef":10408 + slot}):
				return "Missing Controls tab caption or glyphs at " + str(slot)
			tabs[slot] = int(label.vertices)
		if tabs.size() != 4: return "Missing installed Controls tabs"
		var normal := 0
		var bindings = ctx.ui.key_bindings
		for source: Dictionary in bindings.pending.normal.rows:
			if source.page != page: continue
			if normal >= keys.rows.size(): return "Missing keymap action on page " + str(page)
			var row: Dictionary = keys.rows[normal]
			var item: Dictionary = native.rows[normal]
			if row.kind != "normal" or row.index != source.action or row.text != ctx.ui.text.raw({"strRef":source.strRef}) \
					or item.slot != 32 + normal or item.model != "ctl_opt_btn_key" or item.name != row.text \
					or item.button <= 0 or item.nameText <= 0:
				return "Controls row differs from the installed keymap at " + str(normal)
			normal += 1
		if normal <= 0 or keys.rows.size() != normal + (37 if page == 1 else 0):
			return "Unexpected Controls page population"
		if page == 1:
			if not (int(native.rows[normal].flags) & 1): return "Missing hotbar heading"
			for i in 36:
				var index := normal + 1 + i
				var row: Dictionary = keys.rows[index]
				var item: Dictionary = native.rows[index]
				if row.kind != "hotbar" or row.index != i or row.text != KeyBindings.hotbar_slot_caption(i) \
						or item.slot != 32 + index or item.model != "ctl_opt_btn_key" or item.name != row.text \
						or item.button <= 0 or (int(item.flags) & 3):
					return "Missing or disabled Controls hotbar row " + str(i)
		if not record: return native
		ctx.proof.controls.samples.append({"owner":native.owner, "scene":native.scene, "camera":native.camera,
			"view":native.view, "page":page, "count":native.count, "presents":native.presents, "issued":native.issued,
			"top":native.top, "tabVertices":[tabs[0], tabs[1], tabs[2], tabs[3]]})
		return native
	return "No submitted Controls page " + str(page)

static func _controls_click(ctx: Dictionary, slot: int) -> String:
	var keys = ctx.editor
	var window: Window = ctx.check.session.root
	var rect: Rect2 = keys.bounds(slot)
	if slot >= 32: rect = rect.intersection(keys.bounds(11))
	var at := rect.get_center()
	if not _controls_owned(ctx, keys.page, keys.ticket) or not keys.presented or not rect.has_area() \
			or not window.get_visible_rect().has_point(at) or keys.pick(at) != slot:
		return "Controls button has no live CX pick at " + str(slot)
	Pointer.Tips._move(window, at)
	if keys.pick(at) != slot: return "Controls hit changed before press"
	Pointer._button(window, at, true)
	Pointer._button(window, at, false)
	ctx.proof.controls.hits.append(slot)
	return ""

static func _controls_scroll(ctx: Dictionary, ticket: int, slot: int) -> String:
	var window: Window = ctx.check.session.root
	var keys = ctx.editor
	var picks := {}
	for attempt in keys.rows.size():
		if not _controls_owned(ctx, 1, ticket) or not keys.presented: return "Controls lost the wheel owner"
		var list: Rect2 = keys.bounds(11)
		var target: Rect2 = keys.bounds(slot)
		for index in keys.rows.size():
			if keys.rows[index].kind == "heading" or picks.has(index): continue
			var box: Rect2 = keys.bounds(32 + index)
			if list.has_point(box.get_center()) and keys.pick(box.get_center()) == 32 + index:
				picks[index] = true
		if list.has_point(target.get_center()) and keys.pick(target.get_center()) == slot:
			if ctx.proof.controls.wheel == 0: return "Last hotbar row started in view"
			ctx.proof.controls.picks = picks.size()
			if picks.size() != keys.rows.size() - 1:
				var missing := []
				var origins := []
				for index in keys.rows.size():
					if keys.rows[index].kind != "heading" and not picks.has(index): missing.append(index)
					origins.append(roundi(keys.bounds(32 + index).position.y - list.position.y + keys.top))
				return "Missed native Controls rows " + str([missing, origins, keys.top])
			return ""
		var at := list.get_center()
		var hit: int = keys.pick(at)
		# A native row gap or the hotbar heading can cross the midpoint.
		if hit < 32:
			for i in keys.rows.size():
				var row: Rect2 = keys.bounds(32 + i)
				if list.has_point(row.get_center()) and keys.pick(row.get_center()) == 32 + i:
					at = row.get_center()
					hit = 32 + i
					break
		if hit < 32 or not window.get_visible_rect().has_point(at):
			var sample := []
			for i in keys.rows.size():
				var row: Rect2 = keys.bounds(32 + i)
				if i == 0 or i == keys.rows.size() - 1 or list.intersects(row):
					sample.append([i, row, keys.pick(row.get_center())])
			return "No CX row under Controls wheel " + str([keys.top, list, at, hit, sample])
		var top: int = keys.top
		Pointer.Tips._move(window, at)
		for down in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_WHEEL_DOWN
			event.factor = 1.0
			event.position = at
			event.global_position = at
			event.pressed = down
			window.push_input(event, true)
		ctx.proof.controls.wheel += 1
		for frame in 12:
			await RenderingServer.frame_post_draw
			if not _controls_owned(ctx, 1, ticket): return "Controls wheel retired the page"
			if keys.presented and keys.top > top: break
		if keys.top <= top: return "Controls did not scroll on a real native hit"
	return "Unable to reach the last hotbar binding"

static func _discarded(ctx: Dictionary, before: Dictionary, view: int, ticket: int) -> String:
	var bindings = ctx.ui.key_bindings
	if ctx.editor.visible or ctx.editor.presented or ctx.editor.modal_lease.active or ctx.editor.view >= 0 \
			or ctx.renderer.stats().get("keysPanel") != null or bindings.valid_transaction(ticket) \
			or bindings.capturing or not bindings.pending.is_empty() or bindings.active != before.active \
			or bindings.profile() != before.profile or bindings.path != before.path \
			or FileAccess.file_exists(bindings.path) != before.exists \
			or (before.exists and FileAccess.get_sha256(bindings.path) != before.digest):
		return "Closing Controls retained ownership, a pending edit or a changed profile"
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"keys_pick", ctx.world.generation, view, 0, 0)
	if not stale is String or not "stale" in stale.to_lower(): return "Retired Controls pick was admitted"
	return ""

# Use Cancel and Escape only. X and Close commit the transaction, and
# dragging the title persists the panel position.
static func _resize_controls(ctx: Dictionary, ticket: int) -> String:
	var keys = ctx.editor
	var window: Window = ctx.check.session.root
	var size := window.size
	var at: Vector2 = keys.bounds(3).get_center()
	if keys.pick(at) != 3: return "Controls tab did not accept a resize test press"
	Pointer.Tips._move(window, at)
	Pointer._button(window, at, true)
	if not keys.has_pointer_capture(): return "No Controls press before resize"
	window.size = size - Vector2i(24, 16)
	var sample: Variant = await _controls_sample(ctx, 0, ticket, false)
	var resized := window.size != size
	var released: bool = not keys.has_pointer_capture()
	if _controls_owned(ctx, 0, ticket):
		Pointer._button(window, keys.bounds(3).get_center(), false)
	window.size = size
	if sample is String: return sample
	if not resized or not released or not _controls_owned(ctx, 0, ticket):
		return "Controls retained a tab press across a window resize"
	sample = await _controls_sample(ctx, 0, ticket, false)
	if sample is String: return sample
	if window.size != size: return "Controls resize did not restore the window"
	ctx.proof.controls.resized = true
	return ""

static func _binding_hover(ctx: Dictionary, ticket: int, slot: int) -> String:
	var keys = ctx.editor
	var box: Rect2 = keys.bounds(slot).intersection(keys.bounds(11))
	var at := box.get_center()
	if not box.has_area() or keys.pick(at) != slot: return "Missing Controls tooltip hit"
	Pointer.Tips._move(ctx.check.session.root, at)
	for frame in 90:
		await RenderingServer.frame_post_draw
		if not _controls_owned(ctx, 1, ticket): return "Controls lost tooltip ownership"
		var state: Dictionary = ctx.renderer.stats()
		var tip: Variant = state.optionsTooltip
		if tip == null: continue
		if tip.model != "bindings" or tip.scene <= 0 or tip.scene != tip.tooltipScene or tip.scene == state.keysPanel.scene:
			return "Wrong Controls tooltip owner"
		if tip.vertices > 0 and tip.atlas:
			ctx.proof.controls.hint = tip.vertices
			return ""
	return "No CX Controls tooltip"

static func _controls(ctx: Dictionary) -> String:
	var keys = ctx.editor
	var window: Window = ctx.check.session.root
	var bindings = ctx.ui.key_bindings
	var exists := FileAccess.file_exists(bindings.path)
	var before := {"active":bindings.active.duplicate(true), "profile":bindings.profile(),
		"path":bindings.path, "exists":exists, "digest":FileAccess.get_sha256(bindings.path) if exists else ""}
	var proof := {"samples":[], "hits":[], "wheel":0, "legacyIdle":_legacy_idle(ctx)}
	ctx.proof.controls = proof
	var issue := _click(ctx, "controlsbutton", 3)
	if not issue.is_empty(): return issue
	issue = await _sample(ctx, "controls", false, false, true)
	if not issue.is_empty(): return issue
	var ticket: int = keys.ticket
	var sample: Variant = await _controls_sample(ctx, 0, ticket)
	if sample is String: return sample
	if sample.top != 0 or bindings.pending != before.active: return "Unexpected starting Controls transaction"
	issue = await _resize_controls(ctx, ticket)
	if not issue.is_empty(): return issue
	proof.pages = [sample.count]
	for extra in [2, 3]:
		issue = _controls_click(ctx, extra)
		if not issue.is_empty(): return issue
		sample = await _controls_sample(ctx, extra, ticket, false)
		if sample is String: return sample
		proof.pages.append(sample.count)
	issue = _controls_click(ctx, 1)
	if not issue.is_empty(): return issue
	sample = await _controls_sample(ctx, 1, ticket)
	if sample is String: return sample
	var index: int = keys.rows.size() - 1
	proof.row = index
	proof.hotbars = bindings.pending.hotbar.size()
	issue = await _controls_scroll(ctx, ticket, 32 + index)
	if not issue.is_empty(): return issue
	sample = await _controls_sample(ctx, 1, ticket)
	if sample is String: return sample
	var item: Dictionary = sample.rows[index]
	if sample.top <= 0 or item.nameVertices <= 0 or item.recipe < 0 or item.bindingVertices <= 0:
		return "Last hotbar shortcut was not published"
	issue = await _binding_hover(ctx, ticket, 32 + index)
	if not issue.is_empty(): return issue
	issue = _controls_click(ctx, 32 + index)
	if not issue.is_empty(): return issue
	if not bindings.capturing or bindings.capture_kind != "hotbar" or bindings.capture_index != 35 \
			or not bindings.blocked() or not _controls_owned(ctx, 1, ticket):
		return "Hotbar slot 35 did not acquire keyboard capture"
	sample = await _controls_sample(ctx, 1, ticket, false)
	if sample is String: return sample
	item = sample.rows[index]
	if not (int(item.flags) & 4) or not item.binding.is_empty() or not bindings.capturing:
		return "Native Controls did not retain capture on the selected row"
	proof.capture = true
	var chord := {"key":KEY_K, "modifiers":2}
	if bindings.active.hotbar[35] == chord: return "No distinct Ctrl+K edit available"
	Keyboard._key(window, KEY_K, 0, true)
	if bindings.capturing or bindings.pending.hotbar[35] != chord or bindings.active != before.active:
		return "Ctrl+K was not limited to the pending hotbar transaction"
	sample = await _controls_sample(ctx, 1, ticket)
	if sample is String: return sample
	item = sample.rows[index]
	var caption: String = bindings.caption(chord, func(ref): return ctx.ui.text.raw({"strRef":ref}))
	if item.binding != caption or item.bindingVertices <= 0 or (int(item.flags) & 4):
		return "Controls did not draw the pending key caption"
	proof.pending = bindings.pending.hotbar[35].duplicate()
	proof.caption = item.binding
	proof.vertices = item.bindingVertices
	var view: int = keys.view
	issue = _controls_click(ctx, 5)
	if not issue.is_empty(): return issue
	issue = await _sample(ctx, "returned", true, false, false, false)
	if not issue.is_empty(): return issue
	issue = _discarded(ctx, before, view, ticket)
	if not issue.is_empty(): return issue
	proof.cancelled = true
	issue = _click(ctx, "controlsbutton", 3)
	if not issue.is_empty(): return issue
	issue = await _sample(ctx, "controls", false, false, true, false)
	if not issue.is_empty(): return issue
	if ticket == keys.ticket or view == keys.view or bindings.pending != before.active:
		return "Controls reused a cancelled transaction or view"
	ticket = keys.ticket
	sample = await _controls_sample(ctx, 0, ticket)
	if sample is String: return sample
	view = keys.view
	Keyboard._key(window, KEY_ESCAPE)
	issue = await _sample(ctx, "returned", true, false)
	if not issue.is_empty(): return issue
	issue = _discarded(ctx, before, view, ticket)
	if not issue.is_empty(): return issue
	proof.escaped = true
	proof.stale = true
	proof.unchanged = true
	ctx.proof.childVerified = true
	return ""

# Verify the installed Game button and its return to the CX parent. The
# local ConfigWindow body shares the Nuklear dependency with server NUI.
static func _game_options(ctx: Dictionary) -> String:
	var session = ctx.check.session
	var preferences = session.render_settings
	var child = session.stock_options
	if child.visible or not preferences.stock_edit_originals.is_empty() or not ctx.menu.child_return_scope.is_empty():
		return "Game Options already has a transaction"
	var saved := VideoOptionsCheck._file(preferences.preference_path)
	var retired: int = ctx.frame.view
	var before: int = ctx.renderer.stats().presents
	var original: bool = preferences.block_gameplay_input_in_options
	var checked := []
	var issue := _click(ctx, "gamebutton", 1)
	if not issue.is_empty(): return issue
	issue = await Config.wait_for(session, child, "@search")
	if not issue.is_empty(): return issue
	var settings_view: int = child.view
	var policy := "client/block_gameplay_input_in_options"
	for frame in 180:
		await RenderingServer.frame_post_draw
		if not session.root.has_focus(): return "Game Options lost client focus during the input-policy check"
		if not _current(ctx) or session.stock_options != child or session.render_settings != preferences or child.view != settings_view:
			return "Lost the current Game Options session"
		var state: Dictionary = ctx.renderer.stats()
		if state.presents < before + 2 or not ctx.renderer.world_presented(ctx.world, ctx.visit.epoch): continue
		if state.faults or state.generation != ctx.proof.generation or state.spells.view != ctx.proof.view \
				or state.spells.player != ctx.proof.owner or not child.is_visible_in_tree() \
				or preferences.stock_edit_originals.is_empty() or not ctx.menu.playing_options_active \
				or ctx.menu.child_return_scope != ctx.scope:
			return "Game button did not open its settings transaction in this world"
		var blocked: bool = preferences.block_gameplay_input_in_options
		if session.playing_options_blocks_gameplay() != blocked or ctx.ui.playing_options_active != blocked:
			return "Game Options did not respect the active gameplay input policy"
		var gear: Dictionary = state.spells.check.optionsGear
		if gear.active != blocked or gear.shown or gear.visible or gear.hover or gear.vertices != 0 \
				or ctx.frame.visible or ctx.frame.presented or ctx.frame.view >= 0 or ctx.frame.has_pointer_capture() \
				or ctx.menu.modal_lease.active or ctx.frame.confirmation_lease.active or ctx.editor.modal_lease.active \
				or ctx.video.modal_lease.active or state.optionsPanel != null or state.optionsTooltip != null \
				or state.keysPanel != null or state.videoPanel != null or not _legacy_idle(ctx):
			return "Options retained a scene, press, gear or modal lease behind Game Options"
		var late: Variant = ClassDB.class_call_static(&"NwnAlloy", &"options_pick", ctx.world.generation, retired, 0, 0)
		if not late is String or not "Stale in-game Options owner" in late:
			return "Game Options accepted a retired parent hit"
		# Both bar modes are native. Check the active owner, and reject a
		# stale or duplicate bar even if the right one is also present.
		var bar = ctx.ui.desktop.quickbar
		var selected: Variant = state.get("cxBar" if ctx.custom else "quickbar")
		if ctx.ui.presentation_enabled == blocked or state.get("quickbar" if ctx.custom else "cxBar") != null \
				or (blocked and selected != null) or (not blocked and (not selected is Dictionary \
				or selected.owner != ctx.proof.owner or selected.view != bar.quickbar_id or selected.presents < 1 \
				or bar.custom_quickbar() != ctx.custom)):
			return "Wrong CX quickbar owner during Game Options (custom=%s, blocked=%s)" % [ctx.custom, blocked]
		checked.append(blocked)
		if checked.size() == 1:
			if blocked != original: return "Opening Game Options changed the input policy"
			issue = await Config.find(session, child, policy)
			if not issue.is_empty(): return issue
			if not _current(ctx) or child.view != settings_view or preferences.block_gameplay_input_in_options != original:
				return "Game Options changed owner or input policy while searching"
			issue = await Config.click(session, child, policy)
			if not issue.is_empty(): return issue
			before = ctx.renderer.stats().presents
			continue
		if blocked == original: return "Game Options did not preview the alternate input policy"
		Keyboard._key(session.root, KEY_ESCAPE)
		issue = await _sample(ctx, "returned", true, false, false, false)
		if not issue.is_empty(): return issue
		if child.visible or child.view != 0 or not preferences.stock_edit_originals.is_empty() or not ctx.menu.child_return_scope.is_empty() \
				or preferences.block_gameplay_input_in_options != original or ctx.views.has(ctx.frame.view) \
				or saved != VideoOptionsCheck._file(preferences.preference_path):
			return "Escape did not restore a fresh Options parent with unchanged preferences"
		ctx.views.append(ctx.frame.view)
		ctx.proof.gameMenuAdmission = {"retired":retired, "restored":ctx.frame.view, "staleRejected":true,
			"bar":"custom" if ctx.custom else "stock",
			"inputPolicy":checked, "parentReleased":true, "escaped":true, "unchanged":true,
			"configView":settings_view, "policyField":policy}
		return ""
	return "No live presentation while Game Options owned the transaction"

static func _exercise(ctx: Dictionary) -> String:
	var root: Window = ctx.check.session.root
	var issue := await _sample(ctx, "idle", false, false)
	if not issue.is_empty(): return issue
	ctx.custom = ctx.ui.desktop.quickbar.custom_quickbar()
	Keyboard._key(root, KEY_O)
	issue = await _sample(ctx, "options", true, false)
	if not issue.is_empty(): return issue

	issue = await _load_hover(ctx)
	if not issue.is_empty(): return issue
	ctx.proof.disabledHits = []
	for slot in [5, 6]:
		var tag := "loadbutton" if slot == 5 else "savebutton"
		var disabled: Vector2 = ctx.frame.bounds(tag).get_center()
		if not _current(ctx) or ctx.frame.button_admitted(tag) or not root.get_visible_rect().has_point(disabled) \
				or ctx.frame.pick(disabled) != slot:
			return "Missing disabled CX control " + tag
		Pointer.Tips._move(root, disabled)
		Pointer._button(root, disabled, true)
		var captured: bool = ctx.frame.pressed >= 0 or ctx.frame.has_pointer_capture()
		Pointer._button(root, disabled, false)
		if captured or ctx.frame.pressed >= 0 or ctx.frame.has_pointer_capture() or ctx.frame.confirming or not ctx.frame.visible:
			return "Disabled host action accepted a press on " + tag
		ctx.proof.disabledHits.append(slot)
	var retired: int = ctx.frame.view
	issue = _click(ctx, "exitbutton", 4)
	if not issue.is_empty(): return issue
	if not ctx.frame.confirming or ctx.frame.presented or ctx.frame.save_local:
		return "Expected an unpresented first Exit prompt"
	Keyboard._key(root, KEY_ESCAPE)
	if not ctx.frame.confirming or ctx.frame.presented or ctx.frame.save_local:
		return "Escape answered a question before presentation"
	ctx.proof.earlyEscapeRejected = true
	issue = await _sample(ctx, "confirmation", false, false)
	if not issue.is_empty(): return issue
	var late: Variant = ClassDB.class_call_static(&"NwnAlloy", &"options_pick", ctx.world.generation, retired, 0, 0)
	if not late is String or not "Stale in-game Options owner" in late: return "Retired Options pick was admitted"
	ctx.proof.retiredRejected = true
	issue = _click(ctx, "cancelbutton", 1)
	if not issue.is_empty(): return issue
	issue = await _sample(ctx, "cancelled", true, false)
	if not issue.is_empty(): return issue

	issue = await _game_options(ctx)
	if not issue.is_empty(): return issue

	# The display draft lives only inside the child transaction.
	var video := VideoOptionsCheck.new()
	issue = video.prepare(ctx, _current.bind(ctx))
	if not issue.is_empty(): return issue
	for reopen in [false, true]:
		issue = _click(ctx, "videooptionsbutton", 2)
		if not issue.is_empty(): return issue
		issue = await video.exercise(reopen)
		if not issue.is_empty(): return issue
		issue = await _sample(ctx, "returned", true, false, false, false)
		if not issue.is_empty(): return issue
		issue = video.retired(reopen)
		if not issue.is_empty(): return issue

	issue = await _controls(ctx)
	if not issue.is_empty(): return issue

	var gear: Dictionary = ctx.proof.stages.back().gear
	var pixel := Vector2(gear.x + gear.w * 0.5, gear.y + gear.h * 0.5)
	var at := root.get_final_transform().affine_inverse() * pixel
	if not root.get_visible_rect().has_point(at): return "CX gear is outside the current viewport"
	Pointer.Tips._move(root, at)
	issue = await _sample(ctx, "hover", true, false)
	if not issue.is_empty(): return issue
	var ticket: Dictionary = ctx.menu.modal_lease.ticket.duplicate(true)
	Pointer._button(root, at, true)
	issue = await _sample(ctx, "pressed", true, true)
	if not _current(ctx): return "Stale live owner during CX gear press"
	Pointer._button(root, at, false)
	if not issue.is_empty(): return issue
	issue = await _sample(ctx, "released", false, true)
	if not issue.is_empty(): return issue
	if not ctx.menu.modal_lease.ticket.is_empty(): return "Gear release did not retire Options"
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(ctx, "closed", false, false)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_O)
	issue = await _sample(ctx, "reopened", true, false)
	if not issue.is_empty(): return issue
	if ctx.menu.modal_lease.ticket == ticket: return "Reopened Options reused its retired lease"
	# Hold the physical press across retirement of its parent. The next
	# Options instance must never resume from the old instance's release.
	var prior: Dictionary = ctx.menu.modal_lease.ticket.duplicate(true)
	Pointer._button(root, at, true)
	issue = await _sample(ctx, "held", true, true)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(ctx, "interrupted", false, true)
	if not issue.is_empty(): return issue
	ctx.check.session.open_game_options()
	issue = await _sample(ctx, "newParent", true, true)
	if not issue.is_empty(): return issue
	if ctx.menu.modal_lease.ticket == prior: return "No new parent after interrupted press"
	Pointer._button(root, at, false)
	issue = await _sample(ctx, "staleRelease", true, true)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(ctx, "resumed", false, true)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(ctx, "dismissed", false, false)
	if not issue.is_empty(): return issue
	ctx.proof.closeHits = []
	for slot in [0, 8]:
		Keyboard._key(root, KEY_O)
		issue = await _sample(ctx, "reopened", true, false, false, false)
		if not issue.is_empty(): return issue
		issue = _click(ctx, "resumegamebutton" if slot == 0 else "xbutton", slot)
		if not issue.is_empty(): return issue
		issue = await _sample(ctx, "dismissed", false, false, false, false)
		if not issue.is_empty(): return issue
		if not ctx.menu.modal_lease.ticket.is_empty() or not ctx.menu.child_return_scope.is_empty():
			return "Direct Options dismissal retained a menu or child lease"
		ctx.proof.closeHits.append(slot)
	ctx.proof.released = true
	return ""

static func run(check, world, visit: Dictionary) -> Dictionary:
	if not check.result.functional_only or check.result.endpoint != "127.0.0.1:5135" \
			or not check._same_visit(world, visit):
		return {"failure":"Options gear needs the isolated live functional visit"}
	var session = check.session
	if not session.root.has_focus(): return {"failure":"Options gear checks require the focused client window"}
	var ui = session.gameplay_ui
	var menu = session.render_menu
	var cx = ui.desktop.alloy_spells
	if not is_instance_valid(menu) or not is_instance_valid(menu.native_frame) or not is_instance_valid(menu.key_owner) \
			or not is_instance_valid(menu.video_owner) \
			or not ui.presentation_enabled or ui.modal_order.has_live_top() or ui.chat.keyboard \
			or not is_instance_valid(cx) or not cx.installed or cx.view == 0 or not ui.desktop.target.is_empty() \
			or ui.desktop.radial_active() or not session.playing_options_key_allowed():
		return {"failure":"Missing or occupied live Options owner"}
	var proof := {"owner":world.controlled_id, "generation":visit.epoch, "view":str(cx.view), "stages":[],
		"childVerified":false, "released":false}
	var ctx := {"check":check, "visit":visit, "world":world, "renderer":session._alloy_renderer,
		"menu":menu, "video":menu.video_owner, "editor":menu.key_owner, "frame":menu.native_frame, "views":[], "scope":menu.native_scope.duplicate(), "ui":ui, "cx":cx, "proof":proof}
	var issue := await _exercise(ctx)
	if not issue.is_empty():
		proof.failure = issue
		return proof
	proof.success = true
	return proof
