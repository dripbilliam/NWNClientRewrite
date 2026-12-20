extends RefCounted
## Opt-in only. The server's effect icon update, not the spent spell or the
## spell's action-queue image, authorizes the HUD button and its GUI event.
const HASTE := 78
const ICON := 25
const KEY := "25"
const Wizard = preload("res://tools/alloy/party_member_check.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const Presenter = preload("res://tools/alloy/live_world.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Caption = preload("res://systems/native_data/popup_caption_state.gd")

static func _cast(desktop, world, spell: Dictionary) -> String:
	var actor: int = world.controlled_id
	var sent: Array[Dictionary] = []
	var observe := func(message: Dictionary): sent.append(message.duplicate())
	desktop.request.connect(observe)
	desktop.begin_target(spell.binding)
	if not desktop.target.is_empty() and desktop.target_cursor(actor, false).get("valid", false):
		desktop.world_click({"id":actor, "position":world.instances[actor].global_position})
	desktop.request.disconnect(observe)
	if not desktop.target.is_empty() or sent.size() != 1 or sent[0].get("kind") != "native-cast" \
			or sent[0].get("actorId") != actor or sent[0].get("targetId") != actor \
			or sent[0].get("spellId") != HASTE or sent[0].get("classIndex") != 0:
		return "The Wizard did not dispatch exactly one Haste on self"
	return ""

static func _click(session, bar, button: Button, proof: Dictionary) -> String:
	var window: Window = session.root
	var desktop = session.gameplay_ui.desktop
	var slot: int = button.slot
	var bounds: Variant = ClassDB.class_call_static(&"NwnAlloy", &"effect_bounds",
			proof.generation, proof.owner, bar.native_view, slot)
	if not bounds is Rect2 or not bounds.is_finite() or not bounds.has_area():
		return "Missing native Haste bounds " + str(bounds)
	var point: Vector2 = bounds.get_center()
	var pixel := Presenter._pointer_pixel(point, window.get_final_transform(), window.size)
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"effect_pick",
			proof.generation, proof.owner, bar.native_view, pixel.x, pixel.y)
	if pixel.x < 0 or hit != slot or not bar.blocks_pointer(point) or not desktop.blocks_pointer(point):
		return "The native Haste control did not own its hit " + str(hit)
	Pointer._move(window, point)
	if window.gui_get_hovered_control() != button or button.disabled:
		return "Haste did not receive the viewport pointer"
	proof.picked = hit
	proof.pixel = [pixel.x, pixel.y]
	var sent: Array[Dictionary] = []
	var observe := func(message: Dictionary): sent.append(message.duplicate())
	var before := int(session.report.get("pointer_commands", 0))
	desktop.request.connect(observe)
	Hud._button(window, point, true)
	Hud._button(window, point, false)
	desktop.request.disconnect(observe)
	Pointer._move(window, window.get_visible_rect().get_center())
	if sent.size() != 1 or sent[0].get("kind") != "native-panel" or sent[0].get("panel") != "effect" \
			or sent[0].get("open") != true or sent[0].get("effectId") != ICON or sent[0].get("effectSerial") != proof.serial \
			or sent[0].get("actorId") != proof.owner or sent[0].get("clientKnownLifetime") != proof.lifetime \
			or sent[0].get("generation") != proof.generation or sent[0].get("areaId") != desktop.area_id \
			or int(session.report.get("pointer_commands", 0)) != before:
		return "Expected one GUI effect request for the exact live Haste receipt"
	proof.clicked = true
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_EFFECT_CHECK") != "1" or not Wizard._scope(check, session, world, visit) \
			or check.result.visits.size() != 2 or not is_same(check.result.visits[1], visit) \
			or check.result.visits[0].connection == visit.connection or visit.has("effectBarCheck"):
		return "The effect check requires the isolated functional Wizard rejoin on 5135"
	var renderer = session._alloy_renderer
	var desktop = session.gameplay_ui.desktop
	var bar = desktop.buffs
	var actor: int = world.controlled_id
	var source: Dictionary = desktop.actor()
	var lifetime := Lifetime.token(source)
	if desktop.actor_id != actor or source.get("id") != actor or not world.instances.has(actor) \
			or not lifetime[0][1] or not lifetime[1][1] or not source.has("playerState") \
			or desktop.state.get("players", []).size() != 1 or desktop.area_map.wanted or desktop.radial_active() \
			or not desktop.target.is_empty() or not source.playerState.get("actionQueue", []).is_empty():
		return "Need the current solo Wizard with no pending target or action"
	if desktop.buff_frame != null or not is_instance_valid(bar) or bar.get("native_skin") != null \
			or not bar.find_children("*", "TextureRect", true, false).is_empty() \
			or source.playerState.get("effectIcons", {}).has(KEY) or bar.buttons.has(ICON):
		return "Legacy effect bar preparation or Haste already present"
	var first_serial := int(source.playerState.get("effectIconNextSerial", 0))
	var spell: Dictionary = desktop.rules.spell_row(source, HASTE, 0, 3, 0)
	if not spell.canCast or spell.family: return "The installed Wizard has no prepared Haste"
	var label: String = desktop.rules.text.raw({"strRef":Rules.number(Rules.cell(desktop.rules.row("effecticons", ICON), "StrRef"))})
	var caption := Caption.encoded(label)
	if label.is_empty() or not caption.ready or desktop.rules.icon("effecticons", ICON).to_lower() != "ief_haste":
		return "Missing installed Haste icon or label"
	var proof := {"success":false, "owner":actor, "generation":visit.epoch, "lifetime":source.clientKnownLifetime,
		"spell":HASTE, "id":ICON, "usesBefore":spell.uses, "waiting":"server Haste and icon"}
	visit.effectBarCheck = proof
	var issue := _cast(desktop, world, spell)
	if not issue.is_empty(): return issue
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not Wizard._scope(check, session, world, visit) or renderer != session._alloy_renderer \
				or not is_instance_valid(desktop) or desktop != session.gameplay_ui.desktop or desktop.actor_id != actor \
				or not is_instance_valid(bar) or desktop.buffs != bar or desktop.buff_frame != null \
				or not Lifetime.matches(desktop.actor(), lifetime):
			return "Changed effect owner while checking Haste"
		var state: Dictionary = renderer.stats()
		if state.generation != visit.epoch or state.faults != 0 or not state.has("effectBar"):
			return "Missing effect panel statistics or changed native world"
		var player: Dictionary = desktop.actor().get("playerState", {})
		var icons: Dictionary = player.get("effectIcons", {})
		var serials: Dictionary = player.get("effectIconSerials", {})
		proof.usesAfter = desktop.rules.spell_uses(desktop.actor(), HASTE, 0)
		proof.received = icons.duplicate()
		if not icons.has(KEY) or proof.usesAfter != proof.usesBefore - 1: continue
		var serial := int(serials.get(KEY, -1))
		if serial < first_serial: return "Stale Haste icon serial"
		proof.waiting = "CX Haste presentation"
		var panel: Variant = state.effectBar
		var button: Button = bar.buttons.get(ICON)
		if not panel is Dictionary or panel.presents < 1 or not is_instance_valid(button) or not button.is_visible_in_tree(): continue
		var index: int = button.slot
		if panel.view != bar.native_view or bar.native_generation != visit.epoch or panel.owner != actor or bar.native_owner != actor \
				or panel.scene == 0 or panel.camera == 0 or index < 0 or index >= panel.buttons.size() \
				or panel.buttons.size() != bar.rows.size() or button.get_child_count() != 0 or button.tooltip_text != label:
			return "Wrong native Haste owner, button, label or old artwork"
		var drawn: Dictionary = panel.buttons[index]
		var flash := Rules.flag(icons[KEY])
		if bar.rows[index].id != ICON or bar.rows[index].serial != serial or drawn.id != ICON or drawn.serial != serial or drawn.button == 0 or drawn.parent == 0 \
				or str(drawn.icon).to_lower() != "ief_haste" or not is_finite(drawn.alpha) \
				or (flash and (drawn.clip != "flashing" or drawn.runs != 1 or drawn.length <= 0)) \
				or (not flash and (drawn.clip != null or drawn.runs != 0 or drawn.alpha != 1.0)):
			return "Wrong submitted Haste icon or animation " + str(drawn)
		proof.merge({"view":panel.view, "scene":panel.scene, "camera":panel.camera, "presents":panel.presents,
			"serial":serial, "icon":drawn.icon, "issued":panel.issued, "state":flash, "clip":drawn.clip, "slot":index, "label":label})
		proof.waiting = "native Haste tooltip"
		check._record()
		# Preserve the map's own label receipt while using the shared HUD hover proof.
		var scope := visit.duplicate()
		scope.hudTooltips = {}
		issue = await Hud._hover(check, world, scope, button, "label", caption.bytes)
		proof.tooltip = scope.hudTooltips.label
		if not issue.is_empty(): return issue
		if not Wizard._scope(check, session, world, visit) or not is_instance_valid(button) or not is_instance_valid(bar) \
				or session.gameplay_ui.desktop != desktop or desktop.buffs != bar or not Lifetime.matches(desktop.actor(), lifetime) \
				or bar.native_view != proof.view or bar.buttons.get(ICON) != button or not proof.tooltip.get("success", false) \
				or desktop.actor().playerState.get("effectIconSerials", {}).get(KEY) != serial:
			return "Haste owner changed before the viewport click"
		proof.waiting = "viewport Haste selection"
		issue = _click(session, bar, button, proof)
		if not issue.is_empty(): return issue
		proof.success = true
		proof.erase("waiting")
		check._record()
		print("ALLOY live • Haste effect receipt, CX tooltip, hit and GUI5 request verified")
		return ""
	return "Wizard effect check interrupted"
