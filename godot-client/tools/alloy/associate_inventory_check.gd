extends "res://tools/alloy/live_check.gd"
## The GodotQuick3 fixture adds a named henchman through its actual chat script.
## Only a server 13/1 may disclose that creature's independent inventory.
const HudCheck := preload("res://tools/alloy/hud_tooltip_check.gd")
const EMPTY_CELL := 0x7f000000
var _visit := {}
var _speaker := -1
var _prior_receipt := 0
var _sent := 0
var _chat_view := 0
var _record_check := preload("res://tools/alloy/associate_sheet_check.gd").new()

func _ready() -> void:
	result.kind = "associate-inventory"
	result.endpoint = "127.0.0.1:5135"
	super._ready()
	if not is_processing(): return
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_ASSOCIATE_CHECK") != "1":
		_fail("Expected the isolated functional associate trial")

func _send_party_line(add: bool, chat: Dictionary) -> void:
	if chat.editing or chat.keyboard or chat.length != 0 or chat.view != _chat_view or chat.roster != 1 \
			or not PartyMemberCheck._scope(self, session, session.world, _visit):
		_fail("Expected an idle, isolated fixture session")
		return
	# The server script creates and removes the real relationship. Keep the
	# secondary trial non-activating while exercising CX inventory keys.
	var text := "-native-party-add" if add else "-native-party-remove"
	session.gameplay_ui.desktop.command({"kind":"chat", "channel":1, "text":text})
	_sent += 1
	_advance("associate added" if add else "associate removed")

func _observe(facts: Dictionary) -> void:
	if result.get("observed") != facts:
		result.observed = facts
		_record()

func _observe_entry(world, ui, state: Dictionary) -> void:
	var loading = session.loading_screen
	var data := {"presented":session._alloy_renderer.world_presented(world, session.epoch),
		"ui":is_instance_valid(ui) and ui.presentation_admitted,
		"loading":not is_instance_valid(loading) or loading.blocks_input(), "foreground":session.root.has_focus()}
	if is_instance_valid(ui) and is_instance_valid(ui.desktop):
		var desktop = ui.desktop
		data.actor = desktop.actor_id
		data.players = desktop.state.get("players", []).size()
		data.objects = desktop.objects.size()
	var chat: Variant = state.get("chat")
	if chat is Dictionary: data.chat = [chat.active, chat.roster, chat.view]
	var inv: Variant = state.get("inventory")
	if inv is Dictionary: data.inventory = [inv.owner, inv.view]
	_observe(data)

func _enter(world, ui, state: Dictionary) -> void:
	_observe_entry(world, ui, state)
	if not is_instance_valid(world) or world.closed or world.retiring or world.generation != session.epoch \
			or not world.ready_for_control() or not is_instance_valid(ui) or not ui.presentation_admitted: return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	var actor: int = world.controlled_id
	var primary = ui.inventory.alloy_inventory
	var other = ui.inventory_windows.alternate
	if not is_instance_valid(primary) or not is_instance_valid(other.alloy_inventory):
		_fail("Both inventory windows must use CX")
		return
	var inv: Variant = state.get("inventory")
	var chat: Variant = state.get("chat")
	if not inv is Dictionary or inv.owner != actor or inv.view != primary.view or primary.player != actor \
			or not chat is Dictionary or not chat.active or chat.view <= 0 or chat.roster != 1: return
	if inv.open or inv.associate != null or primary.opened or other.ui.wanted or other.alloy_inventory.opened \
			or not HudCheck._legacy_inventory_idle(ui):
		_fail("Expected two idle windows with no Godot inventory resources")
		return
	var desktop = ui.desktop
	if desktop.actor_id != actor or desktop.state.get("players", []).size() != 1: return
	for id in desktop.objects:
		var row: Dictionary = desktop.objects[id]
		if int(row.get("objectType", 0)) != 5 or row.get("replicationRemoved", false): continue
		if ui.text.name(null, int(id)) != "Native Speaker": continue
		if _speaker != -1 or row.get("replicated", {}).get("master") == actor:
			_fail("Expected exactly one unowned Native Speaker")
			return
		_speaker = int(id)
	if _speaker == -1: return
	_visit = {"epoch":session.epoch, "connection":session.session_connection, "area_id":world.area_id, "controlled":{"id":actor}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or previous_connection != session.session_connection:
		_fail("Expected the wizard on the isolated 5135 connection")
		return
	result.actor = actor
	result.generation = session.epoch
	result.playerView = inv.view
	result.owner = _speaker
	_prior_receipt = other.window_receipt
	_chat_view = chat.view
	_send_party_line(true, chat)

# Only the isolated wizard's 1x1 dagger moves, within the same backpack row.
# All points and repository coordinates come from CX's actual cell hits.
# The trial window stays in the background. Exercise the same native inventory-only
# entry as cx_chat.gd when the HUD is suspended, without sending desktop input.
func _inventory_pointer(cx, point: Vector2, button: int, down: bool) -> bool:
	if not cx.revealed(): return false
	var event: InputEventMouse
	if button == 0:
		event = InputEventMouseMotion.new()
	else:
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = down
		event = press
	event.position = point
	event.global_position = point
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	var error: String = cx.pointer_input(event)
	if not error.is_empty(): return false
	var at: Vector2i = cx._pixel(point)
	var taken: Variant = ClassDB.class_call_static(cx.BACKEND, &"cx_inv_pointer", cx.generation,
			cx.player, cx.view, button, int(button != 0 and down), at.x, at.y, 0)
	return taken is int and (taken & 1) != 0 and cx.receive().is_empty()

func _drag_player(owner, source: Dictionary, destination: Dictionary) -> void:
	var cx = owner.alloy_inventory
	var window: Window = session.root
	var inverse := window.get_final_transform().affine_inverse()
	var start := inverse * Vector2(source.x, source.y)
	var finish := inverse * Vector2(destination.x, destination.y)
	if not cx.blocks_pointer(start) or not cx.blocks_pointer(finish) or cx.keyboard or cx.dragging \
			or window.gui_is_dragging() or Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_SHIFT) \
			or Input.is_key_pressed(KEY_ALT) or not owner.store.is_empty() and owner.store.get("open", false):
		_fail("Expected two unobstructed CX backpack hits without modifiers")
		return
	var serial: int = owner.request_serial
	var pressed := _inventory_pointer(cx, start, 1, true)
	var held: bool = pressed and _inventory_pointer(cx, finish, 0, true) and cx.dragging
	var released := pressed and _inventory_pointer(cx, finish, 1, false)
	if not held or not released or cx.dragging or not cx.opened or owner.request_serial != serial + 1:
		_fail("CX inventory drag failed. press=%s held=%s release=%s requests=%s" % [
				pressed, held, released, owner.request_serial - serial])

func _player_move(ui, inv: Dictionary) -> void:
	var owner = ui.inventory
	if not inv.open or inv.associate != null or inv.page != result.primaryPage or inv.owner != result.actor \
			or owner.active_container_id() != EMPTY_CELL or ui.desktop.state.get("players", []).size() != 1:
		_fail("Lost the isolated player backpack")
		return
	if inv.awaiting >= 0 or inv.selected != inv.page: return
	var first := step == "player inventory"
	var restored := step == "player restore"
	var move: Dictionary = result.get("playerMove", {})
	var source := {}
	for hit in inv.moveCells:
		var id := int(hit.item)
		if id == EMPTY_CELL or (not first and id != move.item): continue
		var item: Dictionary = owner.objects.get(id, {})
		var where: Variant = item.get("inventoryLocation")
		if not where is Dictionary or where.get("channel") != "R" or where.get("ownerId") != result.actor \
				or where.x != hit.repoX or where.y != hit.repoY or item.get("replicationRemoved", false) \
				or item.get("inventoryLocationStatus") != "current" or item.get("inventoryAdmission", 0) == null \
				or int(item.get("inventoryAdmission", 0)) <= 0 or item.get("item", {}).get("baseItem") != 22: continue
		if not first and [int(where.x), int(where.y)] != move["from" if restored else "to"]: continue
		if not owner.inventories.R.entries.any(func(row): return row.id == id and row.x == where.x and row.y == where.y): continue
		if not inv.icons.any(func(icon): return icon.item == id and icon.kind == "Cell" and icon.texture != 0): continue
		source = hit
		break
	if source.is_empty(): return
	var empty := {}
	for hit in inv.moveCells:
		if hit.item != EMPTY_CELL or hit.repoY != source.repoY: continue
		if first:
			if absi(int(hit.repoX) - int(source.repoX)) != 1: continue
		elif [int(hit.repoX), int(hit.repoY)] != move["to" if restored else "from"]: continue
		if owner.inventories.R.entries.any(func(row): return row.x == hit.repoX and row.y == hit.repoY): continue
		empty = hit
		break
	if empty.is_empty(): return
	if restored:
		move.restored = true
		result.primaryRows = inv.rows
		result.primarySlots = inv.slots
		_advance("restore full HUD")
		ui.set_gui_suspended(false)
		return
	if first:
		result.playerItem = int(source.item)
		result.playerMove = {"item":int(source.item), "from":[int(source.repoX), int(source.repoY)],
				"to":[int(empty.repoX), int(empty.repoY)], "restored":false}
	_advance("player move" if first else "player restore")
	_drag_player(owner, source, empty)

# Independent observation of CX's icon triangles, native hits and the server
# record behind each hit. The alternate repository uses lowercase i and r.
func _authored_items(other, native: Dictionary) -> Dictionary:
	var hits := {}
	for icon in native.icons:
		var id := int(icon.item)
		var row: Dictionary = other.objects.get(id, {})
		if row.get("replicationRemoved", false) or row.get("inventoryLocationStatus") == "last-disclosed": continue
		var loc: Variant = row.get("inventoryLocation")
		if not loc is Dictionary or loc.get("ownerId") != _speaker or icon.texture == 0: continue
		var base := int(row.get("item", {}).get("baseItem", -1))
		if icon.kind == "Slot" and loc.channel == "i" and loc.slot == 16 and base == 0:
			hits.sword = id
		if icon.kind == "Cell" and loc.channel == "r":
			if loc.y == 0 and base == 61: hits.sling = id
			if loc.y == 6 and base == 27: hits.bullets = id
	return hits

func _page(ui, inv: Dictionary, second: bool) -> void:
	var windows = ui.inventory_windows
	var other = windows.alternate
	var cx = other.alloy_inventory
	var record: Dictionary = windows.metadata.get("alternate", {})
	var native: Variant = inv.associate
	if not native is Dictionary or not native.open or not cx.opened or not other.ui.wanted:
		if second: _fail("Associate closed before its second page")
		return
	var window: Dictionary = windows.owner_snapshot("alternate")
	result.disclosure = {"record":record, "controlled":native.player, "owner":native.owner,
			"serial":native.serial, "receipt":native.receipt, "cxView":cx.view, "nativeView":native.view,
			"current":cx._current(), "readOnly":native.readOnly, "slots":native.slots, "rows":native.rows,
			"windowActive":window.active, "windowBound":window.ready, "displayed":other.displayed_owner(),
			"windowReceipt":other.window_receipt, "windowSerial":other.window_serial, "startingReceipt":_prior_receipt}
	if record.get("source") != "server13/1" or not record.receivedOpen or not record.open \
			or record.actorId != result.actor or record.areaId != _visit.area_id or record.rawOwnerId != _speaker \
			or record.ownerId != _speaker or record.receiptSerial <= _prior_receipt \
			or record.receiptSerial != other.window_receipt or record.serial != other.window_serial \
			or not window.active or not window.ready or other.displayed_owner() != _speaker \
			or not cx._current() or native.owner != _speaker or native.player != result.actor \
			or native.serial != record.serial or native.receipt != record.receiptSerial \
			or native.view != cx.view or native.view == result.playerView:
		_fail("CX alternate inventory disagrees with the current server disclosure")
		return
	if result.get("sample") != native:
		result.sample = native
		_record()
	if second and (native.view != result.view or native.receipt != result.receipt or native.serial != result.serial):
		_fail("The alternate page changed window identity or receipt")
		return
	# CX applies server policy in Layout during its first draw, after the 13/1 opens the window.
	if not native.readOnly:
		if second or native.slots > 0 or native.rows > 0 or not native.icons.is_empty():
			_fail("The disclosed associate inventory was interactive after layout")
		return
	if not native.skin or native.rows < 1 or native.slots < 1 or native.page != int(second) or native.awaiting >= 0: return
	var hits := _authored_items(other, native)
	if not hits.has("sword"): return
	if not second:
		if not hits.has("sling"): return
		result.sword = hits.sword
		result.sling = hits.sling
		result.view = native.view
		result.receipt = native.receipt
		result.serial = native.serial
		result.readOnly = native.readOnly
		result.first = native
		_advance("alternate page")
		if not ui.inventory.alloy_inventory.key_input(KEY_PAGEDOWN, false, false, false, ""):
			_fail("CX did not consume PageDown on the disclosed inventory")
		return
	if hits.sword != result.sword or not hits.has("bullets"): return
	result.bullets = hits.bullets
	result.secondPage = native.page
	result.second = native
	_advance("alternate close")
	if not ui.inventory.alloy_inventory.key_input(KEY_ESCAPE, false, false, false, ""):
		_fail("CX did not consume Escape on the disclosed inventory")

func _finish_visit() -> void:
	var lobby = session.character_lobby
	var menu = session.render_menu
	if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false) or is_instance_valid(session.world) \
			or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) \
			or not menu.pregame.main.is_visible_in_tree(): return
	var state: Dictionary = session._alloy_renderer.retired_stats()
	if state.is_empty() or state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
			or state.get("inventory") != null or state.textures != 0 or state.textureReferences != 0 \
			or state.actors != 0 or state.pieces != 0 or state.tiles != 0:
		_fail("Associate visit left native resources after disconnect")
		return
	result.final = state
	result.success = true
	_advance("disconnected")
	set_process(false)
	session.shutdown()

func _process(delta: float) -> void:
	if session.closing: return
	if step in ["main menu", "multiplayer", "direct connect", "character chooser", "disconnect"]:
		super._process(delta)
		return
	if Time.get_ticks_msec() >= deadline:
		_fail("Timed out waiting for " + step)
		return
	if step == "return to menu":
		_finish_visit()
		return
	var world = session.world
	var ui = session.gameplay_ui
	if not is_instance_valid(session._alloy_renderer) or not session.root.disable_3d or "_custom_renderer" in session:
		_fail("The live Alloy renderer lost ownership")
		return
	if step == "enter world" and (not is_instance_valid(world) or not world.ready_for_control()): return
	var state: Dictionary = session._alloy_renderer.stats()
	if step == "enter world":
		_enter(world, ui, state)
		return
	if not PartyMemberCheck._scope(self, session, world, _visit) or not is_instance_valid(ui) \
			or state.generation != result.generation or state.faults != 0 or not HudCheck._legacy_inventory_idle(ui):
		_fail("Lost the local visit or started a duplicate Godot inventory")
		return
	var inv: Variant = state.get("inventory")
	var chat: Variant = state.get("chat")
	if not inv is Dictionary or inv.owner != result.actor or inv.view != result.playerView or inv.readOnly \
			or not chat is Dictionary or chat.view != _chat_view or ui.inventory.alloy_inventory.opened != inv.open:
		_fail("The disclosed window displaced its player or chat owner")
		return
	if ui.inventory.stats.rejected_results != 0:
		_fail("The client or server refused an inventory command")
		return
	if chat.keyboard or chat.editing: return
	if step in ["alternate open", "alternate page", "alternate close"]:
		if not inv.open or inv.page != result.primaryPage or inv.slots != result.primarySlots \
				or inv.rows != result.primaryRows:
			_fail("The associate affected the controlled player's inventory")
			return
	var speaker: Dictionary = ui.desktop.objects.get(_speaker, {})
	var data: Dictionary = speaker.get("replicated", {})
	_observe({"master":data.get("master"), "type":data.get("field908"), "sent":chat.sent,
			"receipt":ui.inventory_windows.alternate.window_receipt, "open":ui.inventory_windows.alternate.ui.wanted,
			"present":inv.get("associate") != null})
	match step:
		"associate added":
			if data.get("master") != result.actor or data.get("field908") != 1: return
			if inv.associate != null or ui.inventory_windows.alternate.window_receipt != _prior_receipt:
				_fail("Unexpected alternate owner before command -19")
				return
			_advance("suspend HUD")
			ui.set_gui_suspended(true)
		"suspend HUD":
			if state.partyPanel != null or ui.presentation_enabled: return
			_advance("player inventory")
			ui.toggle_inventory()
			if not ui.inventory_revealed(): _fail("Player inventory alone did not open")
		"player inventory":
			if not inv.open or inv.slots <= 0 or inv.rows <= 0 or inv.awaiting >= 0 or not inv.skin: return
			if inv.associate != null or inv.icons.is_empty(): return
			result.primaryPage = inv.page
			_player_move(ui, inv)
		"player move", "player restore":
			_player_move(ui, inv)
		"restore full HUD":
			if state.partyPanel == null or not ui.presentation_enabled or ui.inventory_revealed(): return
			if not inv.open or not inv.icons.any(func(icon): return icon.item == result.playerItem): return
			_advance("alternate open")
			ui.desktop.command({"kind":"native-associate", "targetId":_speaker, "command":-19})
		"alternate open", "alternate page":
			_page(ui, inv, step == "alternate page")
		"alternate close":
			var other = ui.inventory_windows.alternate
			if inv.associate != null or other.ui.wanted or other.alloy_inventory.opened \
					or other.alloy_inventory.generation >= 0: return
			var window: Dictionary = ui.inventory_windows.owner_snapshot("alternate")
			if window.active or window.ready:
				_fail("Retired associate retained an inventory binding")
				return
			if other.displayed_owner() != _speaker or other.window_receipt != result.receipt:
				_fail("Alternate close lost its actual receipt or owner")
				return
			if not inv.icons.any(func(icon): return icon.item == result.playerItem): return
			result.playerPreserved = true
			result.closed = true
			_advance("player close")
			if not ui.inventory.alloy_inventory.key_input(KEY_ESCAPE, false, false, false, ""):
				_fail("CX did not consume Escape on the remaining player inventory")
		"player close":
			if inv.open or inv.associate != null or ui.inventory.ui.wanted: return
			_advance("associate menu", 18)
		"associate menu":
			var progress := _record_check.open(self, world, _visit, result.actor, _speaker)
			result.currentMenu = _record_check._menu
			if progress.is_empty(): return
			if progress != "opened":
				_fail(progress)
				return
			result.erase("currentMenu")
			result.associateSheet = _record_check.proof
			_advance("associate record", 18)
		"associate record":
			var proof: Dictionary = result.associateSheet
			var current: Variant = state.get("characterSheet")
			var issue := ""
			if proof.pages.size() == 3 and not proof.closed:
				issue = _record_check.retired(ui.desktop, current, session.epoch, false)
				if issue.is_empty() and proof.closed: _advance("associate menu", 18)
			else:
				issue = _record_check.page(session.root, ui.desktop, current, session.epoch, HudCheck._button)
			if not issue.is_empty():
				_fail(issue)
				return
			if proof.pages.size() == 4: _send_party_line(false, chat)
		"associate removed":
			if speaker.is_empty() or data.get("master") == result.actor or inv.associate != null: return
			var issue := _record_check.retired(ui.desktop, state.get("characterSheet"), session.epoch, true)
			if not issue.is_empty():
				_fail(issue)
				return
			if not result.associateSheet.retired: return
			result.fixtureRequests = _sent
			result.removed = true
			result.legacyIdle = true
			_advance("disconnect")
