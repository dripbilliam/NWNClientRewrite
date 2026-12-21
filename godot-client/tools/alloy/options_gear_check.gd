extends RefCounted
## Only the isolated functional visit invokes this check. All inputs go to
## the live client viewport, including the two halves of the gear click.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")

static func _current(ctx: Dictionary) -> bool:
	var session = ctx.check.session
	return not session.closing and ctx.check._same_visit(ctx.world, ctx.visit) \
		and session._alloy_renderer == ctx.renderer and session.root.has_focus() \
		and is_instance_valid(ctx.ui) and session.gameplay_ui == ctx.ui and ctx.ui.presentation_admitted \
		and is_instance_valid(ctx.menu) and session.render_menu == ctx.menu and ctx.menu.native_scope == ctx.scope \
		and is_instance_valid(ctx.frame) and ctx.menu.native_frame == ctx.frame \
		and is_instance_valid(ctx.cx) and ctx.cx == ctx.ui.desktop.alloy_spells and ctx.cx.installed \
		and str(ctx.cx.view) == ctx.proof.view and ctx.cx._current()

static func _legacy_idle(ctx: Dictionary) -> bool:
	var node = ctx.frame
	if node is CanvasItem or ctx.menu.panel.visible or ctx.menu.fallback.visible: return false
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

static func _sample(ctx: Dictionary, stage: String, parent: bool, settings_open: bool, child := false) -> String:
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
				or not spells.check.get("settings") is Dictionary or not state.has("optionsPanel"):
			return "Missing CX gear or settings observations for this admission during " + stage
		if state.presents < before + 2 or not ctx.renderer.world_presented(ctx.world, ctx.visit.epoch): continue
		var menu = ctx.menu
		var gear: Dictionary = spells.check.optionsGear
		var settings: Dictionary = spells.check.settings
		var owner = ctx.frame
		var native: Variant = state.optionsPanel
		last = {"stage":stage, "presents":state.presents, "gear":gear, "flags":spells.flags,
			"parent":owner.visible and not owner.confirming, "child":menu.key_owner.is_visible_in_tree(),
			"confirmation":owner.visible and owner.confirming, "panel":native, "legacyIdle":_legacy_idle(ctx),
			"disabledHost":not owner.button_admitted("loadbutton") and not owner.button_admitted("savebutton"),
			"capture":ctx.ui.modal_order.has_pointer_owner(ctx.renderer),
			"controls":menu.native_frame.button_admitted("controlsbutton"),
			"resume":menu.native_frame.button_admitted("resumegamebutton"),
			"art":menu.key_owner.art_ready(), "bindings":ctx.ui.key_bindings.bindings_ready,
			"placeholder":menu.fallback.visible, "frame":owner.visible,
			"settings":{"open":settings.open, "keyboard":settings.keyboard,
				"suppress":settings.suppress, "vertices":settings.vertices}}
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
		if settings_open and settings.vertices <= 0: continue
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
		ctx.proof.stages.append(last)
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
	var sample: Dictionary = ctx.proof.stages.back()
	Pointer.Tips._move(root, at)
	if owner.pick(at) != slot or owner.view != sample.panel.view or not owner.button_admitted(tag):
		return "Options hit changed before " + tag
	sample.pick = slot
	Pointer._button(root, at, true)
	Pointer._button(root, at, false)
	return ""

static func _exercise(ctx: Dictionary) -> String:
	var root: Window = ctx.check.session.root
	var issue := await _sample(ctx, "idle", false, false)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_O)
	issue = await _sample(ctx, "options", true, false)
	if not issue.is_empty(): return issue

	issue = await _load_hover(ctx)
	if not issue.is_empty(): return issue
	var disabled := ctx.frame.bounds("loadbutton").get_center() as Vector2
	Pointer._button(root, disabled, true)
	Pointer._button(root, disabled, false)
	if ctx.frame.pressed >= 0 or ctx.frame.has_pointer_capture() or ctx.frame.confirming or not ctx.frame.visible:
		return "Disabled host action accepted a press"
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

	# Enter the real Controls child and discard the untouched transaction.
	# The playing menu is still active here but the gear must not be.
	var bindings: Dictionary = ctx.ui.key_bindings.active.duplicate(true)
	issue = _click(ctx, "controlsbutton", 3)
	if not issue.is_empty(): return issue
	issue = await _sample(ctx, "controls", false, false, true)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(ctx, "returned", true, false)
	if not issue.is_empty(): return issue
	if not ctx.ui.key_bindings.pending.is_empty() or bindings != ctx.ui.key_bindings.active:
		return "Leaving Controls retained a transaction or changed the key profile"
	ctx.proof.childVerified = true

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
	ctx.proof.released = true
	return ""

static func run(check, world, visit: Dictionary) -> Dictionary:
	if not check.result.functional_only or check.result.endpoint != "127.0.0.1:5135" \
			or not check._same_visit(world, visit):
		return {"failure":"Options gear needs the isolated live functional visit"}
	var session = check.session
	var ui = session.gameplay_ui
	var menu = session.render_menu
	var cx = ui.desktop.alloy_spells
	if not is_instance_valid(menu) or not is_instance_valid(menu.native_frame) or not is_instance_valid(menu.key_owner) \
			or not ui.presentation_enabled or ui.modal_order.has_live_top() or ui.chat.keyboard \
			or not is_instance_valid(cx) or not cx.installed or cx.view == 0 or not ui.desktop.target.is_empty() \
			or ui.desktop.radial_active() or not session.playing_options_key_allowed():
		return {"failure":"Missing or occupied live Options owner"}
	var proof := {"owner":world.controlled_id, "generation":visit.epoch, "view":str(cx.view), "stages":[],
		"childVerified":false, "released":false}
	var ctx := {"check":check, "visit":visit, "world":world, "renderer":session._alloy_renderer,
		"menu":menu, "frame":menu.native_frame, "views":[], "scope":menu.native_scope.duplicate(), "ui":ui, "cx":cx, "proof":proof}
	var issue := await _exercise(ctx)
	if not issue.is_empty(): return {"failure":issue}
	proof.success = true
	return proof
