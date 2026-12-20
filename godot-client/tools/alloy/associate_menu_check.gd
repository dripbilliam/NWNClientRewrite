extends RefCounted

## One step per frame of the isolated associate trial. The caller owns the
## deadline. Only viewport events reach the portrait and the CX cascade.
const PartyCheck := preload("res://tools/alloy/party_member_check.gd")
const HudCheck := preload("res://tools/alloy/hud_tooltip_check.gd")
const Tips := preload("res://tools/alloy/party_tooltip_check.gd")
const Record := preload("res://systems/native_data/character_record_target.gd")

static func _portrait(window: Window, desktop, panel: Variant, target: int, proof: Dictionary) -> String:
	var party = desktop.party
	if not panel is Dictionary or panel.owner != desktop.actor_id or panel.memberScene == 0: return ""
	for member in panel.members:
		if member.id != target: continue
		var index := int(member.entry)
		if index <= 0 or index >= party.rows.size() or member.model == 0: return ""
		var row: Dictionary = party.rows[index]
		if row.id != target or row.entryId != index or row.self or not row.available: return ""
		var card: Control = party._alloy_card(index)
		if not is_instance_valid(card): return ""
		var button: Button = card.get_node("Box/Portrait")
		if not button.call(&"_has_point", button.size * 0.5): return ""
		var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
		Tips._move(window, point)
		HudCheck._button(window, point, true, MOUSE_BUTTON_RIGHT)
		HudCheck._button(window, point, false, MOUSE_BUTTON_RIGHT)
		if not desktop.radial_active() or not desktop.is_current() or desktop.radial_target != target \
				or not desktop.world_context.get("ownedAssociate", false) \
				or desktop.world_radial_coverage.get("origin") != "portrait" or desktop.radial_request_id() <= 0:
			return "CX did not open the owned companion portrait menu " + str(desktop.world_radial_coverage)
		proof.merge({"origin":"portrait", "member":index, "model":member.model, "scene":panel.memberScene,
				"request":desktop.radial_request_id()})
		return ""
	return ""

## Empty while pending, "opened" only after the selected leaf has published a
## scoped gameplay request and the original CX menu is gone.
static func step(check, world, visit: Dictionary, target: int, proof: Dictionary) -> String:
	var session = check.session
	if not PartyCheck._scope(check, session, world, visit) \
			or OS.get_environment("NWNANALOG_ALLOY_ASSOCIATE_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		return "The companion menu requires the isolated associate visit"
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var actor: int = world.controlled_id
	var window: Window = session.root
	if desktop.actor_id != actor or desktop.radial != null or not is_instance_valid(desktop.alloy_menu) \
			or not desktop.party.alloy_party or desktop.party.actor_id != actor or not ui.presentation_enabled \
			or ui.inventory.item_context.active() or ui.inventory.alloy_inventory.opened or not desktop.target.is_empty():
		return "Unexpected owner during the CX companion menu check"
	var scope := Record.capture(desktop.get_instance_id(), session.epoch, world.area_id, actor, target, desktop.objects)
	var admission := Record.admission(actor, target, desktop.objects, desktop.state)
	if scope.is_empty() or not admission.available:
		return "Lost disclosed companion " + str(admission.missing)
	if proof.is_empty():
		proof.merge({"target":target, "owner":actor, "actorLifetime":scope.actorLifetime,
				"targetLifetime":scope.targetLifetime, "opened":false})
	if proof.target != target or proof.owner != actor or scope.actorLifetime != proof.actorLifetime \
			or scope.targetLifetime != proof.targetLifetime:
		return "Replaced companion or player during menu selection"
	if not window.has_focus():
		if proof.has("request"): return "The companion menu lost window focus"
		if not proof.has("focusRequested"):
			proof.focusRequested = true
			window.unfocusable = false
			window.grab_focus()
		return ""
	proof.focused = true
	var state: Dictionary = session._alloy_renderer.stats()
	var menu: Variant = state.inventory.menu
	if not proof.has("request"):
		if desktop.sheet.wanted or desktop.radial_active() or menu != null:
			return "A sheet or menu already owned the companion check"
		return _portrait(window, desktop, state.partyPanel, target, proof)
	if proof.has("child"):
		if desktop.radial_active() or menu != null: return ""
		if desktop.radial_request_id() != 0 or desktop.current_sheet_target() != target \
				or desktop.sheet.page != 0 or desktop.sheet.view_id < 0 \
				or desktop.sheet_request_scope() != Record.request_scope(scope):
			return "The companion record action did not open the disclosed subject"
		proof.viewId = desktop.sheet.view_id
		proof.opened = true
		return "opened"
	if desktop.sheet.wanted or not desktop.is_current() or desktop.radial_request_id() != proof.request \
			or desktop.radial_target != target or not desktop.pending_shortcuts.is_empty():
		return "The live companion menu was replaced before selection"
	if menu == null or menu.vertices <= 0 or menu.actionIcons <= 0: return ""
	if menu.kind != "Creature" or menu.target != target or menu.item != 0 or menu.headerIcon \
			or menu.context != null or menu.rows <= 0:
		return "The active CX menu does not belong to the companion"
	var child := proof.has("root")
	if child and menu.depth == 1: return ""
	if menu.depth != (2 if child else 1): return "Unexpected CX companion menu depth"
	var issue := HudCheck._menu_click(window, ui, menu, 0 if child else 7, 549 if child else 66848, not child)
	if not issue.is_empty(): return issue
	proof["child" if child else "root"] = menu
	return ""
