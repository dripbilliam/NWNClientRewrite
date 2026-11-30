extends SceneTree

const Inventory = preload("res://systems/native_inventory.gd")
const Text = preload("res://systems/native_data/talk_text.gd")

class CountingText extends Text:
	var resolutions := 0
	func resolve(value: Variant, id: int, options: Dictionary = {}) -> String:
		resolutions += 1
		return super.resolve(value, id, options)

class View extends RefCounted:
	var wanted := true
	var native_icon_gate := true
	var scene_icon_sealed := false
	var scene_host
	var view: Dictionary = {}
	var installed: Array = []
	var notice := Label.new()
	func receive(value: Dictionary) -> void:
		view = value.duplicate(true)
		scene_icon_sealed = false
	func seal_scene_icon_view(_count: int) -> void:
		scene_icon_sealed = true
	func install_scene_icon(id: int, entry: int, key: String, _bundle: Dictionary) -> bool:
		installed.append([id, entry, key])
		return true
	func install_native_icon(id: int, entry: int, texture: Texture2D) -> bool:
		installed.append([id, entry, texture.resource_name])
		return true

class IconService extends RefCounted:
	var catalog := {"source_store": RefCounted.new()}
	var assets := {"pending": [], "running": []}
	var pending: Dictionary = {}
	var textures: Dictionary = {}
	var bundles: Dictionary = {}
	var failed: Dictionary = {}
	var last_request_error := ""
	var requests: Array = []
	var revision := 0
	var blocked := -1
	var queue_full := false
	func binding_scope() -> Array:
		return [revision]
	func request(item: Dictionary, _tables: Dictionary, gender: int) -> String:
		var id := int(item.marker)
		requests.append([id, gender])
		last_request_error = ""
		if id == blocked and queue_full:
			last_request_error = "Native asset queue is full"
			return ""
		var key := str(id)
		if id != blocked and not textures.has(key):
			var texture := ImageTexture.new()
			texture.resource_name = key
			textures[key] = texture
			bundles[key] = {"id": id}
		return key

var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func expect(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures.append(label)

func run() -> void:
	for retained in [false, true]:
		run_backend(retained)
	print(JSON.stringify({"passed": failures.is_empty(), "checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)

func run_backend(retained: bool) -> void:
	var owner := Inventory.new()
	var text := CountingText.new()
	var ui := View.new()
	var icons := IconService.new()
	owner.text_owner = text
	owner.ui = ui
	owner.icons = icons
	owner.frame_skin = {"layout_ready": false}
	owner.retained_item_icons = retained
	owner.generation = 1
	owner.controlled_id = 1
	var actor := {"id": 1, "objectType": 5, "appearance": {"gender": 0},
		"replicated": {"name": {"text": "Owner"}, "stats": {"classes": [{"id": 1, "level": 7}]}}}
	owner.objects[1] = actor
	text.objects[1] = actor
	text.publish_table("baseitems", {"orderedRows": [{"InvSlotWidth": 1, "InvSlotHeight": 1, "EquipableSlots": 1}]})
	for table in ["encumbrance", "capart", "parts_robe", "cloakmodel", "iprp_spells"]:
		text.publish_table(table, {})
	text.publish_table("stringtokens", {"columns": ["Name", "Action", "Default", "M", "F", "X", "Y"],
		"orderedRows": [{"Name": "LEVEL", "Action": 10}]})
	text.import_tokens()
	text.custom_tokens[7] = "Copper"
	var entries: Array = []
	for index in 150:
		var id := 100 + index
		var x := index % 10
		var y := floori(float(index) / 30.0) * 6 + floori(float(index % 30) / 10.0)
		var location := {"id": id, "x": x, "y": y}
		entries.append(location)
		owner.objects[id] = {"item": {"baseItem": 0, "marker": id, "name": {"text": "<CUSTOM7> <LEVEL>"}, "stackSize": 3},
			"inventoryLocation": {"ownerId": 1, "channel": "R", "x": x, "y": y}}
	owner.inventories["R"] = {"entries": entries, "pageCount": 5}
	var sent := []
	owner.request.connect(func(command): sent.append(command))
	icons.blocked = 100
	icons.queue_full = true
	owner.refresh()
	expect(owner.view_serial == 0, "Queue pressure defers the first view")
	icons.queue_full = false
	owner.refresh()
	expect(owner.view_serial == 0, "A pending icon still defers the first view")
	icons.blocked = -1
	owner.refresh()
	expect(owner.view_serial == 1 and ui.view.items.size() == 150 and ui.installed.size() == 30,
		"First view binds visible icons and preserves all 150 authority rows")
	expect(ui.view.items[0].name == "Copper 7", "Initial row uses custom and named tokens")
	var before := text.resolutions
	var icon_count := icons.requests.size()
	for index in 16:
		owner.refresh()
	expect(owner.view_serial == 1 and text.resolutions == before and icons.requests.size() == icon_count,
		"Steady rows need no projection, icon request or view publication")

	text.custom_tokens[7] = "Silver"
	text.mark_changed()
	owner.refresh()
	expect(owner.view_serial == 2 and ui.view.items[0].name == "Silver 7", "Text revision alone refreshes the name")
	actor.replicated.stats.classes[0].level = 8
	owner.refresh()
	expect(owner.view_serial == 3 and ui.view.items[0].name == "Silver 8", "A new named-token context invalidates rows")
	text.publish_table("baseitems", {"orderedRows": [{"InvSlotWidth": 2, "InvSlotHeight": 1, "EquipableSlots": 1}]})
	owner.refresh()
	expect(owner.view_serial == 4 and ui.view.items[0].width == 2, "Rules publication alone invalidates row dimensions")
	actor.appearance.gender = 1
	actor.replicated.name.text = "Renamed"
	owner.refresh()
	expect(owner.view_serial == 5 and ui.view.title == "Renamed" and icons.requests.back()[1] == 1,
		"Owner title and avatar gender update the view and icon inputs")
	if retained:
		icons.revision += 1
		owner.refresh()
		expect(owner.view_serial == 6 and ui.scene_icon_sealed, "A retained icon source binding change republishes and seals")
		ui.scene_icon_sealed = false
		owner.refresh()
		expect(owner.view_serial == 7 and ui.scene_icon_sealed, "An unsealed retained view still follows the refresh path")

	owner.input_request({"kind": "inventory-page", "viewId": owner.view_serial, "page": 4})
	owner.refresh()
	expect(sent.back().kind == "inventory-page" and ui.view.page == 4 and icons.requests.back()[0] == 249,
		"Page change keeps the original command and icon admission")
	var view_id := owner.view_serial
	owner.objects[100].item.stackSize = 4
	expect(owner.valid_item({"viewId": view_id, "entryId": 100}).is_empty(), "An off-page changed item rejects stale commands")
	owner.refresh()
	expect(owner.view_serial == view_id + 1 and owner.views[100].row.stack == 4, "Off-page authority is republished")
	owner.input_request({"kind": "inventory-action", "viewId": owner.view_serial, "entryId": 229, "operation": "split", "amount": 1})
	owner.refresh()
	expect(sent.back().itemId == 229 and owner.views[229].row.pending, "An item command is sent once and remains pending")
	owner.objects[229].item.stackSize = 2
	owner._profile_process(0.0)
	expect(not owner.pending.has(229) and not owner.views[229].row.pending, "Stack confirmation clears the pending row")
	owner.input_request({"kind": "inventory-action", "viewId": owner.view_serial, "entryId": 229, "operation": "split", "amount": 1})
	owner.pending[229].at -= 7000
	owner._profile_process(0.0)
	expect(not owner.pending.has(229) and ui.notice.text.contains("not confirmed"), "Unconfirmed item actions still age out")

	owner.objects[500] = {"item": {"name": {"text": "Satchel"}}}
	owner.containers["C"] = 500
	owner.inventories["C"] = {"entries": [], "pageCount": 2}
	owner.refresh()
	expect(ui.view.container.title == "Satchel" and ui.view.container.pageCount == 2, "Container metadata has its own view inputs")
	owner.inventories["C"].pageCount = 3
	owner.objects[500].item.name.text = "New Satchel"
	owner.refresh()
	expect(ui.view.container.title == "New Satchel" and ui.view.container.pageCount == 3, "Container changes republish with unchanged rows")
	owner.input_request({"kind": "inventory-container", "viewId": owner.view_serial, "operation": "next"})
	owner.refresh()
	expect(ui.view.container.page == 1 and sent.back().targetId == 500, "Container paging keeps its server target")
	owner.input_request({"kind": "inventory-action", "viewId": owner.view_serial, "entryId": 229, "operation": "move",
		"destination": "container", "x": 3, "y": 4})
	expect(sent.back().operation == "move" and sent.back().destinationId == 500 and sent.back().x == 3 and sent.back().y == 4,
		"Drag-to-container retains destination and coordinates")
	owner.receive({"kind": "inventory-result", "itemId": 229, "success": true})
	owner.store = {"open": true, "generation": 3, "page": 0}
	owner.inventories["M"] = {"entries": [], "pageCount": 1}
	owner.refresh()
	var store_view_id := owner.view_serial
	owner.inventories["M"].pageCount = 4
	owner.refresh()
	expect(owner.view_serial == store_view_id + 1 and ui.view.store.pageCount == 4,
		"Merchant repository page count alone invalidates the store view")
	owner.input_request({"kind": "inventory-store", "viewId": owner.view_serial, "operation": "page", "page": 2})
	expect(sent.back().kind == "native-store" and sent.back().storeGeneration == 3 and sent.back().page == 2,
		"Store paging keeps its command and generation")

	before = text.resolutions
	view_id = owner.view_serial
	ui.wanted = false
	owner.prewarm_dirty = true
	icons.requests.clear()
	owner._profile_process(0.0)
	expect(text.resolutions == before and owner.view_serial == view_id and icons.requests.size() == 16,
		"Closed inventory prewarms a bounded batch independently")
	owner.free()
	ui.notice.free()
	text.close()
