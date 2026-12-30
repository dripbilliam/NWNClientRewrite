extends "res://tools/alloy/live_check.gd"
## Solo GodotQuick3. Move the installed Wizard's dagger and put it back
## before and after visiting the real chest. Only server rows count as moves.
const Hud := preload("res://tools/alloy/hud_tooltip_check.gd")
const Keys := preload("res://tools/alloy/chat_check.gd")
const EMPTY := 0x7f000000
var _visit := {}
var _chest_lifetime := []
var _commands: Array[Dictionary] = []

func _ready() -> void:
	result.kind = "inventory-transfer"
	result.endpoint = "127.0.0.1:5135"
	super._ready()
	if not is_processing(): return
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_TRANSFER_CHECK") != "1" \
			or result.screen < 0 or result.screen == DisplayServer.get_primary_screen():
		_fail("Expected the isolated secondary-display inventory transfer trial")

func _observe_command(command: Dictionary) -> void:
	if command.get("kind") == "item-action": _commands.append(command.duplicate(true))

func _enter(world, ui, state: Dictionary) -> void:
	if not is_instance_valid(ui) or not ui.presentation_enabled or not is_instance_valid(ui.inventory): return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	var inv: Variant = state.get("inventory")
	var chat: Variant = state.get("chat")
	if not inv is Dictionary or not chat is Dictionary or not chat.active or chat.roster != 1 \
			or ui.desktop.actor_id != world.controlled_id or ui.desktop.state.get("players", []).size() != 1: return
	_visit = {"epoch":session.epoch, "connection":session.session_connection, "area_id":world.area_id,
			"controlled":{"id":world.controlled_id}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or previous_connection != session.session_connection \
			or inv.owner != world.controlled_id or inv.view != ui.inventory.alloy_inventory.view or inv.open \
			or inv.associate != null or not Hud._legacy_inventory_idle(ui):
		_fail("Expected an isolated Wizard with idle CX inventory")
		return
	var chest := -1
	for id in ui.desktop.objects:
		var row: Dictionary = ui.desktop.objects[id]
		if row.get("objectType") != 9 or row.get("replicationRemoved", false) \
				or ui.text.name(null, int(id)) != "Native container chest": continue
		if chest != -1:
			_fail("Ambiguous fixture chest")
			return
		chest = int(id)
		_chest_lifetime = [row.get("nativeLifetime"), row.get("clientKnownLifetime")]
	if chest == -1 or _chest_lifetime[1] == null: return
	result.chestId = chest
	result.actor = world.controlled_id
	result.generation = session.epoch
	result.playerView = inv.view
	result.fixtureRequests = 1
	result.moves = []
	ui.inventory.request.connect(_observe_command)
	ui.desktop.command({"kind":"chat", "channel":1, "text":"-native-chest"})
	_advance("player inventory")
	ui.toggle_inventory()

static func _coords(hit: Dictionary) -> Array:
	return [int(hit.repoX), int(hit.repoY)]

# The native observations include only loaded, uncovered cells and non-ghost
# one-cell items. Compare the displayed hit with the current wire location.
func _hit(owner, inv: Dictionary, channel: String, item: int, coords: Array) -> Dictionary:
	var grid: Variant = inv.moveCells if channel == "R" else inv.lootCells
	if not grid is Array: return {}
	var rows: Array = owner.inventories.get(channel, {}).get("entries", [])
	for hit in grid:
		if hit.item != item or (not coords.is_empty() and _coords(hit) != coords): continue
		var at := func(row): return row.x == hit.repoX and row.y == hit.repoY
		if item == EMPTY:
			if not rows.any(at): return hit
			continue
		var cell: Dictionary = owner.alloy_inventory._released_cell(item)
		var possessor: int = result.actor if channel == "R" else result.chestId
		if cell.get("channel") != channel or cell.get("ownerId") != possessor or not at.call(cell) \
				or cell.get("inventoryAdmission", 0) <= 0 or not rows.any(func(r): return r.id == item and at.call(r)): continue
		if channel == "C" and cell.get("receipt") != result.chestMove.receipt: continue
		if channel == "R" and not inv.icons.any(func(i): return i.item == item and i.kind == "Cell" and i.texture != 0): continue
		return hit
	return {}

# Feed only viewport events. The full HUD must route the press, captured
# motion and release to CX and produce exactly one positioned request.
func _drag(owner, source: Dictionary, target: Dictionary, destination: int, next: String) -> void:
	var cx = owner.alloy_inventory
	var window: Window = session.root
	var inverse := window.get_final_transform().affine_inverse()
	var start := inverse * Vector2(source.x, source.y)
	var finish := inverse * Vector2(target.x, target.y)
	var cell: Dictionary = cx._released_cell(int(source.item))
	if cell.is_empty() or not cx.blocks_pointer(start) or not cx.blocks_pointer(finish) \
			or cx.keyboard or cx.dragging or window.gui_is_dragging() or cx.revealed() \
			or Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_ALT):
		_fail("Expected two live CX inventory cells without a previous gesture")
		return
	var count := _commands.size()
	PartyTipCheck._move(window, start)
	Hud._button(window, start, true)
	var motion := InputEventMouseMotion.new()
	motion.position = finish
	motion.global_position = finish
	motion.relative = finish - start
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	window.push_input(motion, true)
	var held: bool = cx.dragging and not window.gui_is_dragging()
	Hud._button(window, finish, false)
	if not held or cx.dragging or not cx.opened or _commands.size() != count + 1:
		_fail("CX drag held=%s released=%s commands=%s" % [held, not cx.dragging, _commands.size() - count])
		return
	var sent: Dictionary = _commands.back()
	if sent.get("operation") != "move" or sent.get("itemId") != source.item or sent.get("sourceCell") != cell \
			or sent.get("destinationId") != destination or [sent.get("x"), sent.get("y")] != _coords(target) \
			or destination == result.chestId and sent.get("destinationReceipt") != result.chestMove.receipt \
			or cell.channel == "C" and sent.get("containerReceipt") != result.chestMove.receipt:
		_fail("CX move lost its source, destination, cell or container receipt")
		return
	result.moves.append({"item":sent.itemId, "channel":cell.channel, "admission":cell.inventoryAdmission,
			"owner":cell.ownerId, "from":_coords(source), "destination":destination, "to":_coords(target)})
	_advance(next)

func _player_move(ui, inv: Dictionary) -> void:
	var owner = ui.inventory
	if inv.lootOpen or owner.active_container_id() != EMPTY:
		_fail("Unexpected open container before backpack moves")
		return
	if not inv.open or not inv.skin or inv.awaiting >= 0 or inv.selected != inv.page or not inv.moveCells is Array: return
	if step == "player inventory":
		for hit in inv.moveCells:
			var item := int(hit.item)
			if item == EMPTY or owner.objects.get(item, {}).get("item", {}).get("baseItem") != 22: continue
			if _hit(owner, inv, "R", item, _coords(hit)).is_empty(): continue
			for target in inv.moveCells:
				if target.item != EMPTY or hit.repoY != target.repoY or absi(int(target.repoX) - int(hit.repoX)) != 1: continue
				if _hit(owner, inv, "R", EMPTY, _coords(target)).is_empty(): continue
				result.playerMove = {"item":item, "from":_coords(hit), "to":_coords(target), "restored":false}
				_drag(owner, hit, target, result.actor, "player move")
				return
		return
	var move: Dictionary = result.playerMove
	var restored := step == "player restore"
	var source := _hit(owner, inv, "R", move.item, move["from" if restored else "to"])
	var vacant := _hit(owner, inv, "R", EMPTY, move["to" if restored else "from"])
	if source.is_empty() or vacant.is_empty(): return
	if not restored:
		_drag(owner, source, vacant, result.actor, "player restore")
		return
	move.restored = true
	_advance("open chest")
	ui.desktop.command({"kind":"interact", "action":"object.use", "targetId":result.chestId})

func _chest_move(owner, inv: Dictionary) -> void:
	var chest: Dictionary = owner.inventories.get("C", {})
	var move: Dictionary = result.playerMove
	if step == "open chest":
		if not inv.lootOpen or inv.loot <= 0 or chest.get("pageSerial", 0) < 1 or chest.get("entries", []).is_empty(): return
		result.chestMove = {"item":move.item, "from":move["from"], "receipt":chest.get("receipt", -1), "restored":false}
	var proof: Dictionary = result.chestMove
	if not inv.open or not inv.lootOpen or inv.lootIsItem or inv.lootOwner != result.chestId \
			or owner.active_container_id() != result.chestId or chest.get("ownerId") != result.chestId \
			or proof.receipt <= 0 or chest.get("receipt") != proof.receipt:
		_fail("Chest transfer lost its original opening or player window")
		return
	if inv.awaiting >= 0: return
	var taking := step == "put in chest"
	var bag := _hit(owner, inv, "R", EMPTY if taking else move.item, proof["from"])
	var loot := _hit(owner, inv, "C", move.item if taking else EMPTY, proof.get("to", []))
	var disclosure := {
		"cell":owner._action_cell(move.item), "published":owner.alloy_inventory._released_cell(move.item),
		"page":chest.get("panel"), "pages":chest.get("pageCount"), "serial":chest.get("pageSerial"),
		"bagHit":not bag.is_empty(), "lootHit":not loot.is_empty(),
		"chestHits":inv.lootCells.filter(func(c): return c.item == move.item or _coords(c) == proof.get("to", [])),
		"chestRows":chest.get("entries", []).filter(func(r): return r.id == move.item).map(func(r): return [r.id,r.x,r.y]),
	}
	if disclosure != result.get("disclosure"):
		result.disclosure = disclosure
		_record()
	if bag.is_empty() or loot.is_empty(): return
	if step == "open chest":
		proof.to = _coords(loot)
		_drag(owner, bag, loot, result.chestId, "put in chest")
	elif taking:
		_drag(owner, loot, bag, result.actor, "take from chest")
	else:
		proof.restored = true
		_advance("close chest")
		Keys._key(session.root, KEY_ESCAPE)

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
		_fail("Inventory transfer retained native resources on disconnect")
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
	if step == "enter world" and (not is_instance_valid(world) or not world.ready_for_control()): return
	var state: Dictionary = session._alloy_renderer.stats()
	if step == "enter world":
		_enter(world, ui, state)
		return
	if not PartyMemberCheck._scope(self, session, world, _visit) or not is_instance_valid(ui) \
			or state.generation != result.generation or state.faults != 0 or not Hud._legacy_inventory_idle(ui) \
			or not ui.presentation_enabled or ui.desktop.state.get("players", []).size() != 1:
		_fail("Lost the isolated live HUD or player")
		return
	var owner = ui.inventory
	var inv: Variant = state.get("inventory")
	var chest: Dictionary = ui.desktop.objects.get(result.chestId, {})
	if not inv is Dictionary or inv.owner != result.actor or inv.view != result.playerView or inv.readOnly \
			or inv.associate != null or owner.alloy_inventory.opened != inv.open or owner.stats.rejected_results != 0 \
			or chest.get("replicationRemoved", false) or chest.get("objectType") != 9 \
			or [chest.get("nativeLifetime"), chest.get("clientKnownLifetime")] != _chest_lifetime:
		_fail("Player inventory or chest changed owner, or the server rejected a request")
		return
	result.observed = {"focused":session.root.has_focus(), "open":inv.open, "page":inv.page, "awaiting":inv.awaiting,
			"rows":inv.rows, "lootOpen":inv.lootOpen, "loot":inv.loot, "receipt":owner.inventories.get("C", {}).get("receipt")}
	if not session.root.has_focus() or not ui.chat.active() or not ui.chat._focused or not state.surfaceAligned: return
	match step:
		"player inventory", "player move", "player restore":
			_player_move(ui, inv)
		"open chest", "put in chest", "take from chest":
			_chest_move(owner, inv)
		"close chest":
			if inv.lootOpen or owner.active_container_id() != EMPTY: return
			if not inv.open or not owner.ui.wanted or owner.inventories.get("C", {}).get("receipt", -1) <= result.chestMove.receipt:
				_fail("Container close lost the inventory or its server receipt")
				return
			_advance("close inventory")
			Keys._key(session.root, KEY_ESCAPE)
		"close inventory":
			if inv.open or inv.lootOpen or owner.ui.wanted: return
			if _commands.size() != 4 or not result.playerMove.restored or not result.chestMove.restored:
				_fail("Incomplete round trips")
				return
			owner.request.disconnect(_observe_command)
			result.closed = true
			result.legacyIdle = true
			_advance("disconnect")
