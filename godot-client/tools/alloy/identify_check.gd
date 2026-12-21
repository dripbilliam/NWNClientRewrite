extends "res://tools/alloy/live_check.gd"
## Functional GodotJournal2 visit only. The original store and server own
## the quote, the Identify charge and both Examine receipts.
const Hud = preload("res://tools/alloy/hud_tooltip_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const Examine = preload("res://tools/alloy/examine_check.gd")
const FEE := 100
var _visit := {}
var _prior := {}
var _store_generation := -1
var _item := -1
var _first_point := Vector2i.ZERO
var _last_point := Vector2i.ZERO
var _examine_count := 0
var _held_at := Vector2.ZERO
var _operations: Array[int] = []

func _ready() -> void:
	result.merge({"kind":"identify", "endpoint":"127.0.0.1:5135", "fixtureRequests":0, "identify":{}}, true)
	super._ready()
	if not is_processing(): return
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_IDENTIFY_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		_fail("Expected the isolated functional Identify visit")

func _enter(world, ui, state: Dictionary) -> void:
	if not is_instance_valid(world) or not world.ready_for_control() or not is_instance_valid(ui) or not ui.presentation_admitted: return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	if state.get("partyPanel") == null or state.chat == null or not state.chat.active or state.chat.roster != 1 \
			or ui.desktop.actor_id != world.controlled_id or not is_instance_valid(ui.inventory): return
	_visit = {"epoch":session.epoch,"connection":session.session_connection,"area_id":world.area_id,"controlled":{"id":world.controlled_id}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or session.session_connection != previous_connection:
		_fail("Expected the isolated wizard and connection")
		return
	result.actor = world.controlled_id
	result.generation = session.epoch
	if not Examine._native_only(ui, ui.examine, ui.examine_skin) or not ui.examine.state.is_empty() \
			or state.get("examine") != null or ui.inventory.store.get("open", false):
		_fail("Identify requires a new isolated merchant session and an idle CX Examine owner")
		return
	result.startGold = ui.inventory.gold_balance()
	if result.startGold < 0: return
	ui.inventory.request.connect(_observe_operation)
	_fixture(ui, "-native-store-setup", "setup grant")

func _observe_operation(message: Dictionary) -> void:
	if message.get("kind") == "native-store" and message.get("operation") == "identify":
		_operations.append(int(message.itemId))

func _fixture(ui, command: String, next: String) -> void:
	ui.desktop.command({"kind":"chat", "channel":1, "text":command})
	result.fixtureRequests += 1
	_advance(next, 30)

func _stale(view: int, pixel: Vector2i) -> bool:
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"examine_pick",
			result.generation, view, pixel.x, pixel.y)
	return stale is String and not stale.is_empty()

func _paid_view(ui, state: Dictionary, paid: bool) -> String:
	var panel = ui.examine
	var skin = ui.examine_skin
	var inv = ui.inventory
	var receipt: Dictionary = result.identify
	var native: Variant = state.get("examine")
	if not panel.admission_failure.is_empty(): return panel.admission_failure
	if not panel.allows_pointer_capture() or not native is Dictionary or native.view != skin.view \
			or native.presents < 2 or not state.surfaceAligned or not ui.examine_pending.is_empty(): return ""
	if paid and (native.view <= receipt.view or native.revision <= receipt.revision): return ""
	if native.owner != result.actor or native.target != _item or native.revision != panel.view_id \
			or panel.state.type != "item" or panel.state.targetId != _item or panel.state.revision != native.revision \
			or not native.item or native.title != panel.state.cx_title or native.title.is_empty() \
			or not Examine._native_only(ui, panel, skin): return "Examine lost the disclosed store item"
	if native.panel == 0 or native.recipe < 0 or native.scene == 0 or native.camera == 0 \
			or native.body == 0 or native.vertices <= 0 or native.lines <= 0 or native.textScene == 0 \
			or native.textCamera == 0 or native.list == 0 or native.viewport <= 0 or native.rail == null \
			or native.image == null or native.image.id == 0 or native.image.recipe < 0 or native.image.parent != native.panel \
			or native.issued != null and native.issued <= 0: return "Missing CX Identify artwork or text"
	if panel.state.identified != paid or native.identify != (1 if paid else 2) \
			or not skin.buttons.has(2) or not skin.buttons[2].is_visible_in_tree() or skin.buttons[2].disabled != paid:
		return "Identify did not reflect the current store quote or server response"
	var body: String = panel.state.cx_body
	if not paid: body += "\n" + ui.text.resolve({"strRef":0x10c3d}, result.actor, {"localCustomTokens":{0:str(FEE)}})
	var encoded: Dictionary = Examine.Encoding.encode(body, 0, true, true)
	if not encoded.ready: return "Unsupported Identify text"
	if native.payload != Marshalls.raw_to_base64(encoded.bytes): return ""
	var actions: Array = native.buttons.filter(func(row): return row.slot == 2)
	var labels: Array = native.labels.filter(func(row): return row.slot == 2)
	if actions.size() != 1 or actions[0].button == 0 or actions[0].parent != native.panel or actions[0].recipe < 0 \
			or actions[0].clip not in (["disabled"] if paid else ["up", "hilite", "down"]) \
			or labels.size() != 1 or labels[0].text == 0 or labels[0].vertices <= 0 or labels[0].caption.is_empty():
		return "Missing CX Identify action or caption"
	if native.buttons.size() != 3 or native.labels.size() != 3 \
			or not native.buttons.all(func(button): return button.parent == native.panel and button.button != 0 and button.recipe >= 0) \
			or not native.labels.all(func(label): return label.text != 0 and label.vertices > 0 and not label.caption.is_empty()):
		return "Missing an active merchant Examine control or caption"
	if not paid and actions[0].clip == "down": return ""
	var slot := 1 if paid else 2
	var rect: Variant = skin._bounds(slot)
	if not rect is Rect2 or not rect.has_area(): return "Missing CX Identify control bounds"
	var at: Vector2 = panel.get_global_transform_with_canvas() * rect.get_center()
	var pixel: Vector2i = session._alloy_renderer._hud_pixel(at)
	if pixel.x < 0 or skin.pick(at) != slot: return "CX missed the Identify or Close action"
	Pointer._move(session.root, at)
	if session.root.gui_get_hovered_control() != skin.buttons[slot] or skin.pick(at) != slot:
		return "Viewport did not route the CX Identify control"
	if paid:
		if not _stale(receipt.view, _first_point): return "Paid item retained the pre-charge Examine view"
		receipt.updated = native
		receipt.afterGold = inv.gold_balance()
		receipt.identified = true
		_last_point = pixel
		_advance("retire Examine", 15)
	else:
		if step == "unidentified":
			receipt.view = native.view
			receipt.revision = native.revision
			receipt.native = native
			receipt.slot = slot
			receipt.beforeGold = inv.gold_balance()
			_first_point = pixel
			_held_at = at
			Hud._button(session.root, at, true)
			_advance("cancel Identify", 15)
			return ""
		if native.view != receipt.view or native.revision != receipt.revision or pixel != _first_point:
			return "Lost the quoted item after cancelling Identify"
		receipt.cancelled = true
		_advance("paid Examine", 30)
	Hud._button(session.root, at, true)
	Hud._button(session.root, at, false)
	return ""

func _stages(ui, state: Dictionary) -> String:
	var inv = ui.inventory
	var store: Dictionary = inv.store
	var receipt: Dictionary = result.identify
	var gold: int = inv.gold_balance()
	match step:
		"setup grant":
			# GodotStores gives the player 50,000 gold before its setup acknowledgement.
			if gold == result.startGold + 50000: _fixture(ui, "-native-store", "merchant")
			return ""
		"merchant":
			if not store.get("open", false) or not inv.ui.wanted or not inv.icon_tables_ready(): return ""
			if store.identifyPrice != FEE or store.gold != 100000: return "Unexpected merchant facts"
			var prior: Array = inv.inventories.get("R", {}).get("entries", [])
			if prior.is_empty(): return ""
			for cell in prior:
				if not inv.objects.get(int(cell.id), {}).get("item") is Dictionary: return ""
			# This inventory already contains the setup potion. Only accept a new
			# owner after the separate high-Lore UTI grant, never a prior item.
			for id in inv.objects: _prior[int(id)] = true
			_store_generation = store.generation
			_fixture(ui, "-native-identify-setup", "sword")
			return ""
		"merchant closed":
			if store.get("open", false): return ""
			if _operations.size() != 1 or _operations[0] != _item or gold != receipt.afterGold: return "Unexpected additional merchant charge"
			result.legacyIdle = Examine._native_only(ui, ui.examine, ui.examine_skin)
			if not result.legacyIdle: return "Godot Examine controls survived the paid trial"
			inv.request.disconnect(_observe_operation)
			_advance("disconnect")
			return ""
	if not store.get("open", false) or store.generation != _store_generation or store.identifyPrice != FEE:
		return "The original store quote expired"
	if step == "sword":
		for cell in inv.inventories.get("R", {}).get("entries", []):
			var id := int(cell.id)
			if _prior.has(id): continue
			var item: Dictionary = inv.objects.get(id, {}).get("item", {})
			if item.is_empty() or not item.has("identified") or item.identified: continue
			var row: Dictionary = inv.valid_item({"viewId":inv.view_serial, "entryId":id})
			if row.get("channel") != "R" or row.pending or row.price < 0: continue
			if _item >= 0: return "The fixture disclosed several new unidentified items"
			_item = id
		if _item < 0: return ""
		if gold != result.startGold + 50000: return "Unexpected balance before Identify"
		# The fixture creates only x2_c3_wswmbs006 in this step. The network
		# discloses its new ID and base item, not the original UTI filename.
		receipt.merge({"item":_item, "resref":"x2_c3_wswmbs006", "price":store.identifyPrice,
				"baseItem":inv.objects[_item].item.baseItem, "generation":_store_generation})
		_examine_count = ui.stats.examines
		inv.item_action({"operation":"examine", "entryId":_item, "viewId":inv.view_serial})
		_advance("unidentified", 30)
		return ""
	if _operations.size() > 1 or _operations.size() == 1 and _operations[0] != _item: return "Unexpected Identify request"
	var panel = ui.examine
	var native: Variant = state.get("examine")
	if step in ["unidentified", "cancel Identify", "released"]:
		if not _operations.is_empty() or inv.pending.has(_item) or gold != result.startGold + 50000:
			return "A cancelled or unconfirmed Identify attempt reached the merchant"
		if ui.stats.examines <= _examine_count: return ""
		if step == "cancel Identify":
			if not panel.has_pointer_capture() or not native is Dictionary or native.view != receipt.view:
				return "Identify did not own the held press"
			if not native.buttons.any(func(button): return button.slot == 2 and button.clip == "down"): return ""
			receipt.down = true
			panel.reset_pointer_capture()
			Hud._button(session.root, _held_at, false)
			if panel.has_pointer_capture() or inv.pending.has(_item) or not _operations.is_empty():
				return "Identify committed or retained a cancelled press"
			_advance("released", 15)
			return ""
		return _paid_view(ui, state, false)
	if _operations.size() != 1 or _operations[0] != _item: return "The paid click did not issue exactly one Identify"
	if step == "paid Examine":
		if inv.pending.has(_item) or gold != receipt.beforeGold - FEE or ui.stats.examines < _examine_count + 2: return ""
		if not inv.objects.get(_item, {}).get("item", {}).get("identified", false): return ""
		var row: Dictionary = inv.valid_item({"viewId":inv.view_serial, "entryId":_item})
		if row.get("channel") != "R" or row.pending: return ""
		return _paid_view(ui, state, true)
	if step == "retire Examine":
		if native != null or ui.examine_skin.view >= 0: return ""
		if panel.visible or panel.modal_lease.active or not panel.state.is_empty() or panel.view_id >= 0 \
				or not ui.examine_skin.buttons.is_empty() or ui.examine_skin.document != null:
			return "Identify retained a retired modal or document"
		if not _stale(receipt.view, _first_point) or not _stale(receipt.updated.view, _last_point):
			return "Identify accepted a stale native pick"
		receipt.closed = true
		receipt.stale = true
		_advance("merchant closed", 20)
		inv.store_command({"viewId":inv.view_serial, "operation":"close"})
	return ""

func _finish_identify() -> void:
	var lobby = session.character_lobby
	var menu = session.render_menu
	if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false) or is_instance_valid(session.world) \
			or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) \
			or not menu.pregame.main.is_visible_in_tree(): return
	var state: Dictionary = session._alloy_renderer.retired_stats()
	if state.is_empty() or state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
			or state.examine != null or state.textures != 0 or state.textureReferences != 0 or state.actors != 0:
		_fail("Identify visit did not release its native session")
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
		_fail("Identify timeout waiting for " + step)
		return
	if step == "return to menu":
		_finish_identify()
		return
	var world = session.world
	var ui = session.gameplay_ui
	var state: Dictionary = session._alloy_renderer.stats()
	if step == "enter world":
		_enter(world, ui, state)
		return
	if not PartyMemberCheck._scope(self, session, world, _visit) or not is_instance_valid(ui) \
			or state.generation != result.generation or state.faults != 0 or ui.inventory.controlled_id != result.actor:
		_fail("Identify lost the isolated wizard")
		return
	var issue := _stages(ui, state)
	if not issue.is_empty(): _fail(issue)
