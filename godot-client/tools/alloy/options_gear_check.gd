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
		and is_instance_valid(ctx.cx) and ctx.cx == ctx.ui.desktop.alloy_spells and ctx.cx.installed \
		and str(ctx.cx.view) == ctx.proof.view and ctx.cx._current()

static func _sample(ctx: Dictionary, stage: String, parent: bool, settings_open: bool, child := false) -> String:
	var active := parent or child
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
				or not spells.check.get("settings") is Dictionary:
			return "Missing CX gear or settings observations for this admission during " + stage
		if state.presents < before + 2 or not ctx.renderer.world_presented(ctx.world, ctx.visit.epoch): continue
		var menu = ctx.menu
		var gear: Dictionary = spells.check.optionsGear
		var settings: Dictionary = spells.check.settings
		last = {"stage":stage, "presents":state.presents, "gear":gear, "flags":spells.flags,
			"parent":menu.panel.is_visible_in_tree(), "child":menu.key_owner.is_visible_in_tree(),
			"capture":ctx.ui.modal_order.has_pointer_owner(ctx.renderer),
			"controls":menu.native_frame.button_admitted("controlsbutton"),
			"resume":menu.native_frame.button_admitted("resumegamebutton"),
			"art":menu.key_owner.art_ready(), "bindings":ctx.ui.key_bindings.bindings_ready,
			"placeholder":menu.fallback.visible, "frame":menu.native_frame.is_visible_in_tree(),
			"settings":{"open":settings.open, "keyboard":settings.keyboard,
				"suppress":settings.suppress, "vertices":settings.vertices}}
		if menu.playing_options_active != active or ctx.ui.playing_options_active != active \
				or ctx.ui.presentation_enabled == active or last.parent != parent or last.child != child \
				or menu.modal_lease.active != parent or menu.key_owner.modal_lease.active != child \
				or (parent and not menu.modal_lease.admits()) or (child and not menu.key_owner.modal_lease.admits()) \
				or ctx.ui.modal_order.has_live_top() != active:
			return "Options modal ownership mismatch " + str(last)
		if parent and (not menu.native_playing or menu.fallback.visible or not menu.native_frame.is_visible_in_tree() \
				or not last.resume or (stage == "options" and not last.controls)): continue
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
		ctx.proof.stages.append(last)
		return ""
	return "No presented Options state for " + stage + " " + str(last)

static func _exercise(ctx: Dictionary) -> String:
	var root: Window = ctx.check.session.root
	var issue := await _sample(ctx, "idle", false, false)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_O)
	issue = await _sample(ctx, "options", true, false)
	if not issue.is_empty(): return issue

	# Enter the real Controls child and discard the untouched transaction.
	# The playing menu is still active here but the gear must not be.
	var bindings: Dictionary = ctx.ui.key_bindings.active.duplicate(true)
	var control: Button = ctx.menu.native_frame.buttons.controlsbutton
	var at := control.get_global_transform_with_canvas() * (control.size * 0.5)
	Pointer.Tips._move(root, at)
	Pointer._button(root, at, true)
	Pointer._button(root, at, false)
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
	at = root.get_final_transform().affine_inverse() * pixel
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
		"menu":menu, "scope":menu.native_scope.duplicate(), "ui":ui, "cx":cx, "proof":proof}
	var issue := await _exercise(ctx)
	if not issue.is_empty(): return {"failure":issue}
	proof.success = true
	return proof
