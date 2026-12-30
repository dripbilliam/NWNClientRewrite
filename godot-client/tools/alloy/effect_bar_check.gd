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

static func _native_bar(desktop, bar) -> bool:
	if "buff_frame" in desktop or not is_instance_valid(bar) or desktop.buffs != bar \
			or bar.get_script() != preload("res://tools/alloy/cx_effect_bar.gd") or bar.desktop != desktop \
			or "native_skin" in bar or "images" in bar or "grid" in bar or "staged" in bar \
			or bar.has_signal("effect_selected") or bar.get_child_count(true) != bar.buttons.size():
		return false
	for button in bar.buttons.values():
		if not is_instance_valid(button) or button.get_class() != "BaseButton" \
				or button.get_parent() != bar or button.get_child_count(true) != 0: return false
	return true

# Follow the server's cast record. A new effect elsewhere in the scene
# or the action queue icon alone cannot establish world placement.
static func _observe_models(world, stats: Dictionary, proof: Dictionary) -> String:
	var effects = world.effects
	var actor: int = world.controlled_id
	var cast: Dictionary = effects.casts.records.get(actor, {})
	if cast.get("spellId") != proof.spell: return ""
	if cast.lifetime != world.desired[actor].object.nativeLifetime:
		return "Stale caster lifetime"
	if stats.effectListeners != stats.effectModels or stats.effectVisible > stats.effectModels:
		return "Inconsistent CX effect models or listeners"
	for handle in cast.visuals.conjure + cast.visuals.cast:
		if handle == null or not is_instance_valid(handle.model): continue
		var model = handle.model
		if model.serial <= proof.beforeModel: continue
		if handle.actor != actor or handle.lifetime != cast.lifetime or handle.resource != model.resource_name \
				or effects.model_for(model.serial) != model or model.generation != world.generation:
			return "Stale spell effect model in this area"
		var placement: Array = model._last_attachment
		if not handle.attached or placement.is_empty() or not placement[1] or stats.effectVisible == 0: continue
		if placement[0][0] != actor: return "Spell effect attached to a different actor"
		var key := str(model.serial)
		if not proof.models.has(key):
			var pose: Variant = ClassDB.class_call_static(&"NwnAlloy", &"effect_part", model.generation, model.serial, "root", 1)
			if not pose is Array or pose.size() != 7: return "Missing CX spell model root pose"
			proof.models[key] = {"name":handle.resource, "part":placement[0][3], "first":stats.presents,
				"actor":actor, "lifetime":cast.lifetime, "pose":pose, "listeners":stats.effectListeners}
		proof.models[key].last = stats.presents
	return ""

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
			or sent[0].get("spellId") != spell.spellId or sent[0].get("classIndex") != 0:
		return "Expected one self cast of " + str(spell.spellId)
	return ""

static func _click(session, bar, button: BaseButton, proof: Dictionary) -> String:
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
	if not _native_bar(desktop, bar) \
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
	proof.merge({"beforeModel":world.effects.next_model, "models":{}})
	visit.effectBarCheck = proof
	var issue := _cast(desktop, world, spell)
	if not issue.is_empty(): return issue
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not Wizard._scope(check, session, world, visit) or renderer != session._alloy_renderer \
				or not is_instance_valid(desktop) or desktop != session.gameplay_ui.desktop or desktop.actor_id != actor \
				or not _native_bar(desktop, bar) \
				or not Lifetime.matches(desktop.actor(), lifetime):
			return "Changed effect owner while checking Haste"
		var state: Dictionary = renderer.stats()
		if state.generation != visit.epoch or state.faults != 0 or not state.has("effectBar"):
			return "Missing effect panel statistics or changed native world"
		issue = _observe_models(world, state, proof)
		if not issue.is_empty(): return issue
		var player: Dictionary = desktop.actor().get("playerState", {})
		var icons: Dictionary = player.get("effectIcons", {})
		var serials: Dictionary = player.get("effectIconSerials", {})
		proof.usesAfter = desktop.rules.spell_uses(desktop.actor(), HASTE, 0)
		proof.received = icons.duplicate()
		if not icons.has(KEY) or proof.usesAfter != proof.usesBefore - 1: continue
		if proof.models.is_empty(): return "No Haste model observed on the caster"
		var serial := int(serials.get(KEY, -1))
		if serial < first_serial: return "Stale Haste icon serial"
		proof.waiting = "CX Haste presentation"
		var panel: Variant = state.effectBar
		var button: BaseButton = bar.buttons.get(ICON)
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
			"serial":serial, "button":drawn.button, "icon":drawn.icon, "issued":panel.issued, "state":flash, "clip":drawn.clip, "slot":index, "label":label})
		proof.waiting = "native Haste tooltip"
		check._record()
		# Preserve the map's own label receipt while using the shared HUD hover proof.
		var scope := visit.duplicate()
		scope.hudTooltips = {}
		issue = await Hud._hover(check, world, scope, button, "label", caption.bytes)
		proof.tooltip = scope.hudTooltips.label
		if not issue.is_empty(): return issue
		if not Wizard._scope(check, session, world, visit) or not is_instance_valid(button) \
				or session.gameplay_ui.desktop != desktop or not _native_bar(desktop, bar) or not Lifetime.matches(desktop.actor(), lifetime) \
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
		if OS.get_environment("NWNANALOG_ALLOY_EFFECT_LIFETIME_CHECK") == "1":
			return await _expiry(check, world, visit, lifetime, proof)
		return ""
	return "Wizard effect check interrupted"

# The isolated Wizard has one short Haste and a longer Mage Armor. Only
# server additions and withdrawals advance this test. No local expiry timer.
const ARMOR_SPELL := 102
const ARMOR := 35
const ARMOR_KEY := "35"

static func _verify_slots(session, panel: Dictionary, bar, ids: Array, serials: Dictionary) -> String:
	if not _native_bar(session.gameplay_ui.desktop, bar) \
			or panel.owner != bar.native_owner or panel.view != bar.native_view or panel.presents < 1 \
			or panel.buttons.size() != ids.size() or bar.buttons.size() != ids.size() or bar.rows.size() != ids.size():
		return "Unexpected effect bar owner, publication or count"
	var root: Window = session.root
	for i in ids.size():
		var id: int = ids[i]
		var button: BaseButton = bar.buttons.get(id)
		var slot: Dictionary = panel.buttons[i]
		var serial := int(serials.get(str(id), -1))
		if serial < 0 or not is_instance_valid(button) or not button.is_visible_in_tree() or button.slot != i \
				or slot.id != id or slot.serial != serial or slot.button == 0 or slot.parent == 0 \
				or (i > 0 and slot.parent != panel.buttons[i-1].button) \
				or str(slot.icon).is_empty() or str(slot.icon).to_lower() != str(bar.desktop.rules.icon("effecticons", id)).to_lower() \
				or bar.rows[i].id != id or bar.rows[i].serial != serial or button.get_child_count() != 0:
			return "Wrong native attachment or replicated effect " + str(slot)
		var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
		var pixel := Presenter._pointer_pixel(point, root.get_final_transform(), root.size)
		var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"effect_pick", bar.native_generation,
				bar.native_owner, bar.native_view, pixel.x, pixel.y)
		if hit != i or not button.call(&"_has_point", button.size * 0.5):
			return "Wrong native effect hit for %s at %s: %s" % [id, pixel, hit]
	return ""

static func _expiry(check, world, visit: Dictionary, lifetime: Array, haste: Dictionary) -> String:
	var session = check.session
	var renderer = session._alloy_renderer
	var desktop = session.gameplay_ui.desktop
	var bar = desktop.buffs
	var spell: Dictionary = desktop.rules.spell_row(desktop.actor(), ARMOR_SPELL, 0, 1, 0)
	if not spell.canCast or spell.family or bar.buttons.size() != 1 or bar.buttons[ICON].slot != 0:
		return "Need the isolated Wizard with only Haste active and Mage Armor ready"
	var original: WeakRef = weakref(bar.buttons[ICON])
	var armor: WeakRef
	var proof := {"success":false, "spell":ARMOR_SPELL, "before":spell.uses, "waiting":"Mage Armor"}
	proof.merge({"beforeModel":world.effects.next_model, "models":{}})
	haste.expiry = proof
	var issue := _cast(desktop, world, spell)
	if not issue.is_empty(): return issue
	check._advance("server effect expiry", 150)
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not Wizard._scope(check, session, world, visit) or renderer != session._alloy_renderer \
				or not is_instance_valid(desktop) or desktop != session.gameplay_ui.desktop or desktop.actor_id != haste.owner \
				or not _native_bar(desktop, bar) \
				or not Lifetime.matches(desktop.actor(), lifetime):
			return "Changed effect owner while waiting for Haste expiry"
		var player: Dictionary = desktop.actor().playerState
		var icons: Dictionary = player.get("effectIcons", {})
		var serials: Dictionary = player.get("effectIconSerials", {})
		var active := icons.has(KEY)
		var flashing := Rules.flag(icons.get(KEY, 0))
		if armor == null:
			issue = _observe_models(world, renderer.stats(), proof)
			if not issue.is_empty(): return issue
			proof.after = desktop.rules.spell_uses(desktop.actor(), ARMOR_SPELL, 0)
			proof.received = icons.duplicate()
			if not icons.has(ARMOR_KEY) or proof.after != proof.before - 1: continue
			if proof.models.is_empty(): return "No Mage Armor model observed on the caster"
		elif not icons.has(ARMOR_KEY) or serials.get(ARMOR_KEY) != proof.armorSerial or armor.get_ref() == null:
			return "Mage Armor changed or vanished during Haste"
		elif active:
			if flashing or serials.get(KEY) != proof.insert.serials[KEY]:
				return "Unexpected extra Haste update in DensePerf " + str([icons, serials])
			continue
		var stats: Dictionary = renderer.stats()
		if stats.generation != visit.epoch or stats.faults != 0: return "Changed world or native failure during Haste"
		var panel: Variant = stats.effectBar
		if not panel is Dictionary or panel.presents < 1 or panel.view != bar.native_view or panel.buttons.size() != icons.size(): continue
		if panel.scene != haste.scene or panel.camera != haste.camera: return "Effect scene replaced during a live update"
		if armor == null:
			proof.insert = {"serials":serials.duplicate(), "view":panel.view, "slots":panel.buttons.duplicate(true),
				"retained":bar.buttons.get(ICON) == original.get_ref()}
			if not active or flashing or panel.view <= haste.view or serials.get(KEY, -1) < haste.serial \
					or serials.get(ARMOR_KEY, -1) <= haste.serial:
				return "Invalid server effect sequence on Mage Armor " + str(proof.insert)
			var same: bool = serials[KEY] == haste.serial
			var order := [ARMOR, ICON] if serials[ARMOR_KEY] > serials[KEY] else [ICON, ARMOR]
			issue = _verify_slots(session, panel, bar, order, serials)
			if not issue.is_empty(): return issue
			if proof.insert.retained != same or (panel.buttons[order.find(ICON)].button == haste.button) != same:
				return "Haste identity did not follow its addition serial " + str(proof.insert)
			original = weakref(bar.buttons[ICON])
			armor = weakref(bar.buttons[ARMOR])
			proof.merge({"both":panel.view, "armorSerial":serials[ARMOR_KEY], "armorButton":panel.buttons[order.find(ARMOR)].button})
			proof.waiting = "Haste removal"
			check._record()
			continue
		if original.get_ref() != null: continue
		issue = _verify_slots(session, panel, bar, [ARMOR], serials)
		if not issue.is_empty(): return issue
		if serials.has(KEY) or bar.buttons.has(ICON) or panel.view <= proof.both \
				or panel.buttons[0].button != proof.armorButton or armor.get_ref() != bar.buttons[ARMOR]:
			return "Wrong native survivor after Haste withdrawal"
		for prior in [haste.view, proof.both]:
			var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"effect_pick", visit.epoch,
					haste.owner, int(prior), int(haste.pixel[0]), int(haste.pixel[1]))
			if not stale is String or not stale.contains("Stale player effect view"):
				return "Expired player effect view accepted a pick"
		for serial in haste.models.keys() + proof.models.keys():
			if world.effects.model_for(int(serial)) != null: return "Cast model retained after Haste expiry"
		proof.remaining = panel.buttons[0].duplicate()
		proof.last = panel.view
		proof.staleRejected = true
		proof.success = true
		proof.erase("waiting")
		check._record()
		print("ALLOY live • Haste expiry, Mage Armor retention and stale view rejection verified")
		return ""
	return "Wizard effect lifetime check interrupted"
