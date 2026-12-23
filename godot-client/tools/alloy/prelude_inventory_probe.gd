extends RefCounted
# Local Prelude test only. Read actual CX icon draws and use the same Ctrl-click
# as the player. Never choose a backpack cell or apply a local equipment change.
static func _wait_icon(session, epoch: int, actor: int, kind: String, id := -1, slot := -1, previous := "") -> Dictionary:
	var deadline := Time.get_ticks_msec() + 20000
	while not session.closing and session.epoch == epoch and Time.get_ticks_msec() < deadline:
		await session.process_frame
		if session.closing or session.epoch != epoch or session.world.controlled_id != actor: return {}
		var owner = session.gameplay_ui.inventory
		var cx = owner.alloy_inventory
		var state: Dictionary = session._alloy_renderer.stats()
		var inv: Variant = state.get("inventory")
		if not cx.opened or not inv is Dictionary or not inv.open or inv.awaiting >= 0: continue
		if state.generation != epoch or state.faults or inv.owner != actor or inv.view != cx.view \
				or inv.associate != null or inv.readOnly or not owner.ui.wanted: return {}
		var key := str(session.world.installed.get(actor,""))
		if key.is_empty() or not session.world.batches.is_empty(): continue
		if not previous.is_empty() and (key == previous) != (kind == "Slot"): continue
		for icon in inv.icons:
			if icon.kind != kind or not icon.texture or (id >= 0 and id != icon.item): continue
			var cell: Dictionary = owner._action_cell(icon.item)
			if cell.get("ownerId") != actor or cell.get("inventoryAdmission", 0) <= 0: continue
			var row: Dictionary = owner.valid_item({"entryId":icon.item,"viewId":owner.view_serial})
			if row.is_empty() or row.pending: continue
			if kind == "Slot":
				if row.channel != "I" or row.slotMask != row.slot or (slot >= 0 and slot != row.slot): continue
			elif row.channel != "R": continue
			return {"hit":icon, "key":key, "slot":row.slot, "view":inv.view, "draws":inv.icons.size()}
	return {}

static func _quick_move(session, hit: Dictionary) -> bool:
	var window: Window = session.root
	var at := window.get_final_transform().affine_inverse() * Vector2(hit.x, hit.y)
	if not session.gameplay_ui.inventory.alloy_inventory.blocks_pointer(at): return false
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.ctrl_pressed = true
		event.pressed = down
		window.push_input(event, true)
	return true

static func run(session, reopen: bool) -> void:
	if OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1" or not is_instance_valid(session._alloy_renderer):
		session.fail("Local inventory test requires CX HUD draw receipts")
		return
	var epoch: int = session.epoch
	var actor: int = session.world.controlled_id
	var owner = session.gameplay_ui.inventory
	if not owner.ui.wanted: session.gameplay_ui.desktop.panel("inventory")
	var first: Dictionary = session.report.get("inventory_probe", {})
	var worn := await _wait_icon(session, epoch, actor, "Slot", first.get("item", -1), first.get("slot", -1))
	if session.closing: return
	if worn.is_empty():
		session.fail("CX did not draw a disclosed, single-slot equipped item")
		return
	var id: int = worn.hit.item
	var slot: int = worn.slot
	if not reopen:
		if not _quick_move(session, worn.hit):
			session.fail("CX lost the equipped item hit")
			return
		var bag := await _wait_icon(session, epoch, actor, "Cell", id, slot, worn.key)
		if session.closing: return
		if bag.is_empty() or not _quick_move(session, bag.hit):
			session.fail("Server removal, changed actor appearance and CX backpack hit did not agree")
			return
		worn = await _wait_icon(session, epoch, actor, "Slot", id, slot, worn.key)
		if session.closing: return
		if worn.is_empty():
			session.fail("Server re-equip did not restore the actor and CX slot")
			return
	session.report["inventory_reopen_probe" if reopen else "inventory_probe"] = {
		"item":id, "slot":slot, "texture":worn.hit.texture, "draws":worn.draws, "view":worn.view,
		"rendered_equipment_roundtrip":not reopen, "reopen":reopen, "generation":epoch,
		"scope":"CX icon draw, hit and server equipment receipt. No pixel readback."}
	if not reopen: session.gameplay_ui.desktop.panel("inventory")
	session.send({"kind":"inventory-probe-done","itemId":id,"slot":slot,"reopen":reopen,"generation":epoch})
