extends RefCounted

# Only the isolated Wizard rejoin may move a real item out of the backpack.
const Scope = preload("res://tools/alloy/party_member_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Objects = preload("res://systems/native_render/object_stream.gd")
const INVALID := 0x7f000000

static func _backpack(inventory, id: int) -> Dictionary:
	var cell: Dictionary = inventory.alloy_inventory._released_cell(id)
	if cell.get("channel") != "R" or cell.ownerId != inventory.controlled_id or cell.stack != 1 \
			or inventory.pending.has(id): return {}
	var row: Dictionary = inventory._disclosed_item(id)
	if row.is_empty() or row.channel != "R" or row.pending or row.stack != 1: return {}
	return cell

static func _pickup(session, owner, proof: Dictionary, before: Dictionary) -> String:
	var commands := int(session.report.get("pointer_commands", 0))
	if before.tabLock != 0 or before.mouseHeld or before.keys[3] != "F8" or not before.enabled:
		return "Expected F8 pickup with no locked target or action crosshair"
	Keys._key(session.root, KEY_F8)
	var after: Dictionary = session._alloy_renderer.stats().get("interact", {})
	if after.get("view") != before.view or after.player != before.player or after.generation != before.generation \
			or not after.bound or after.lastCode != KEY_F8 or after.presses != before.presses + 1 \
			or after.picks != before.picks + 1 or after.actions != before.actions + 1 or after.lastTarget != proof.id \
			or after.locked != INVALID or after.crosshair != INVALID or after.feedback != before.feedback \
			or after.rejected != before.rejected or after.cancellations != before.cancellations or after.walks != before.walks:
		return "CX Interact did not select the disclosed ground item on F8"
	var source = owner._source
	proof.commands = int(session.report.get("pointer_commands", 0)) - commands
	if proof.commands != 1 or not is_instance_valid(source) or not source._accepted_action.is_null() \
			or source._accepted_id != INVALID or not source._press_scope.is_empty() or not source._press_targets.is_empty():
		return "F8 did not dispatch and release exactly one pickup"
	proof.lastTarget = after.lastTarget
	proof.picks = after.picks - before.picks
	proof.actions = after.actions - before.actions
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_INTERACT_PICKUP_CHECK") != "1" or not Scope._scope(check, session, world, visit) \
			or check.result.visits.size() != 2 or not is_same(check.result.visits[1], visit) \
			or check.result.visits[0].connection == visit.connection or not visit.get("interactCheck", {}).get("success", false) \
			or visit.has("interactPickup"):
		return "Pickup requires the isolated DensePerf Wizard rejoin after Interact"
	var ui = session.gameplay_ui
	var inventory = ui.inventory
	var panel = inventory.alloy_inventory
	var owner = ui.alloy_interact
	var desktop = ui.desktop
	var renderer = session._alloy_renderer
	var actor := Lifetime.token(desktop.actor())
	var view: String = visit.interactCheck.baseline.view
	var rejected := int(inventory.stats.rejected_results)
	var was_open: bool = panel.opened
	var proof := {"success":false, "waiting":"backpack", "player":world.controlled_id, "view":view, "id":0}
	visit.interactPickup = proof
	if not was_open: ui.toggle_inventory()
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not Scope._scope(check, session, world, visit) or session._alloy_renderer != renderer \
				or not is_instance_valid(ui) or ui != session.gameplay_ui or ui.desktop != desktop \
				or ui.inventory != inventory or inventory.alloy_inventory != panel or ui.alloy_interact != owner \
				or not owner._current() or not Lifetime.matches(desktop.actor(), actor) \
				or desktop.state.get("players", []).size() != 1:
			return "Pickup lost its isolated player or inventory owner"
		if Time.get_ticks_msec() >= check.deadline - 500:
			return "CX pickup stalled at %s for item %s" % [proof.waiting, proof.id]
		if inventory.stats.rejected_results != rejected: return "Server rejected the item transfer"
		var stats: Dictionary = renderer.stats()
		var cx: Dictionary = stats.get("interact", {})
		if stats.faults or cx.get("view") != view or cx.player != proof.player or cx.generation != visit.epoch:
			return "CX pickup changed Interact owner"
		if proof.waiting == "close":
			if panel.opened or inventory.ui.wanted: continue
			proof.waiting = ""
			proof.success = true
			return ""
		if not panel.opened or not panel._current(): continue
		if proof.waiting == "backpack":
			if not desktop.actor().playerState.get("actionQueue", []).is_empty() or stats.get("actionQueue") != null: continue
			for entry: Dictionary in inventory.inventories.get("R", {}).get("entries", []):
				var candidate := int(entry.id)
				var cell := _backpack(inventory, candidate)
				if cell.is_empty() or world.instances.has(candidate): continue
				proof.id = candidate
				proof.source = cell
				proof.baseItem = inventory.objects[candidate].item.baseItem
				var serial := int(inventory.request_serial)
				inventory.input_request({"kind":"inventory-action", "operation":"drop", "entryId":candidate,
						"viewId":inventory.view_serial})
				var pending: Dictionary = inventory.pending.get(candidate, {})
				if pending.get("operation") != "drop" or pending.get("departing") != cell or pending.get("request_id") != serial + 1:
					return "The current backpack selection did not issue a drop"
				proof.dropRequest = pending.request_id
				proof.waiting = "ground"
				break
			continue
		var id := int(proof.id)
		var item: Dictionary = desktop.objects.get(id, {})
		if proof.waiting == "ground":
			# The server can reuse the inventory ID. Require the actual area
			# disclosure and its admitted CX model before offering the key.
			var identity := Lifetime.token(item)
			if inventory.pending.has(id) or not inventory._action_cell(id).is_empty() \
					or item.get("objectType") != 6 or item.get("inventoryAdmission") != null \
					or item.get("item", {}).get("baseItem") != proof.baseItem or item.item.get("ghost", false) \
					or not owner._source._interaction_visible(item, id, 6, identity) \
					or not renderer.owns_actor(id, world.instances.get(id)) \
					or not session.registry.target_reveal_admitted(id, world.instances.get(id)): continue
			var point := Objects.nwn_position(item)
			if point.size() != 3 or not identity[0][1] or not identity[1][1]: continue
			proof.ground = {"id":id, "native":identity[0][2], "known":identity[1][2], "position":point.duplicate()}
			var issue := _pickup(session, owner, proof, cx)
			if not issue.is_empty(): return issue
			proof.waiting = "return"
			continue
		# A fast reply can clear the pickup ghost before the next frame.
		# Require a new server admission and withdrawal of the world model.
		var restored := _backpack(inventory, id)
		if restored.is_empty() or restored.inventoryAdmission == proof.source.inventoryAdmission \
				or world.instances.has(id) or world.desired.has(id) or item.get("item", {}).get("ghost", false) \
				or item.get("inventoryAdmission") != restored.inventoryAdmission or item.item.baseItem != proof.baseItem \
				or not desktop.actor().playerState.get("actionQueue", []).is_empty() or stats.get("actionQueue") != null: continue
		proof.returned = restored
		proof.waiting = "close"
		if was_open:
			proof.waiting = ""
			proof.success = true
			return ""
		ui.toggle_inventory()
	return "CX pickup interrupted"
