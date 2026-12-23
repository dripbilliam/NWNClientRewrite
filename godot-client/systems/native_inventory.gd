extends Node
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Native presentation of raw server inventory state. Sending an item request
# never moves an item locally; snapshots/result packets remain authoritative.
signal request(message: Dictionary)
signal ability_requested(item_id: int)
signal item_comparison_table_requested(name: String)
const Inventory=preload("res://systems/server_inventory.gd")
const Icons=preload("res://systems/native_item_icons.gd")
const SceneIcons=preload("res://systems/native_item_icon_scene_service.gd")
const IconPlan=preload("res://systems/native_data/item_icon.gd")
const Cache=preload("res://systems/native_data/prepared_cache.gd")
const Tooltip=preload("res://systems/native_data/item_tooltip.gd")
const Comparison = preload("res://systems/native_data/item_comparison.gd")
const ComparisonProperties = preload("res://systems/native_data/item_property_text.gd")
const ItemSlot = preload("res://systems/inventory_slot.gd")
const RichText=preload("res://systems/native_data/rich_text.gd")
const INVALID:=2130706432
const PRESENTATION_HISTORY_LIMIT := 32
const COMPARISON_EXAMINE_LIMIT := 128
const EQUIPMENT=[
	[16,0,0,80,240,"Right hand"],[2,80,0,100,160,"Chest"],[32,180,0,80,160,"Left hand"],[1,260,0,80,80,"Head"],[512,260,80,80,80,"Neck"],[64,340,0,80,160,"Cloak"],
	[8,180,160,80,80,"Arms"],[128,260,160,40,40,"Right ring"],[256,260,200,40,40,"Left ring"],[1024,300,160,40,80,"Belt"],[4,340,160,80,80,"Boots"],
	[2048,80,160,100.0/3,80,"Arrows"],[4096,80+100.0/3,160,100.0/3,80,"Bullets"],[8192,80+200.0/3,160,100.0/3,80,"Bolts"]]
var ui
var alloy_inventory
var alloy_session := false
var icons
var retained_item_icons:=not (OS.get_cmdline_user_args().has("--item-icon-backend=bitmap") or OS.get_environment("NWN_ITEM_ICON_BACKEND")=="bitmap")
var scene_layout_ready_seen:=false
var equipment_skin
var frame_skin
var store_skin
var examine_owner
var gold
var stack_dialog
var item_context
var item_tooltips
var text_owner
var objects: Dictionary={}
var inventories: Dictionary={}
var containers: Dictionary={}
var store: Dictionary={}
var generation:=-1
var area_id:=-1
var controlled_id:=-1
var display_owner_id:=-1
var window_role:="primary"
var window_serial:=0
var window_receipt:=0
var page:=0
var asked_for_all_backpack_pages:=false
const BackpackRefresh = preload("res://systems/native_backpack_refresh.gd")
var combined_pages: BackpackRefresh
var feedback_page_due := -1
var backpack_search_enabled := false
var item_comparison_enabled := false
var item_comparison_key: Array = []
var item_comparison_value: Dictionary = {}
var item_comparison_tables: Dictionary = {}
var item_comparison_source_ids: Dictionary = {}
var comparison_examines: Dictionary = {}
var continuous_backpack_enabled := false
var take_all_enabled := false
var take_all_scope: Array = []
var take_all_count := 0
var take_all_status := ""
var take_all_pages: Dictionary = {}
var take_all_item := -1
var take_all_succeeded := false
var take_all_waiting_page := false
var take_all_request := -1
var take_all_deadline := 0
var take_all_unconfirmed := -1
var take_all_unconfirmed_scope: Array = []
var take_all_unconfirmed_succeeded := false
const TAKE_ALL_TIMEOUT_MS := 6000
var backpack_search_dirty := true
var backpack_search_scope := 0
var backpack_search_request := -1
var backpack_search_request_page := -1
var backpack_search_request_scope := -1
var backpack_search_pages: Dictionary = {}
var backpack_search_rows: Array[Dictionary] = []
var backpack_search_restore_pending := false
var backpack_search_text_revision := -1
var container_page:=0
var container_serial:=0
var view_serial:=0
var request_serial:=0
var retained_reopen_request := -1
var combined_open_request := -1
var views: Dictionary={}
var pending: Dictionary={}
var signature:=""
var icon_bindings: Dictionary={}
var combined_icon_context: Array=[]
var combined_icon_retries: Array[int]=[]
var loot_icon_priority: Dictionary={}
var icon_failures: Dictionary={}
var prewarm_dirty:=true
var prewarm_items: Array=[]
var prewarm_cursor:=0
# Current page membership. True means queued, false means consumed, even
# when the server has not yet provided the item's appearance.
var prewarm_members: Dictionary={}
var prewarm_gender:=0
var closed:=false
var notice_text:=""
var detailed_timings:=false
var timing_rows: Array=[]
var waiting_icon_signature:=""
var waiting_icon_keys: Dictionary={}
var presentation_history: Array[Dictionary] = []
var data_received_us:=0
var data_received_wall_ms:=0.0
var stats:={"views":0,"commands":0,"icons_bound":0,"rejected_results":0,"stale_input":0,"errors":[],"native_only":true}
func configure(parent: Control,catalog,cache_path: String,text,layout_storage: String="user://native-menu-layout.cfg",role: String="primary") -> void:
	window_role=role; text_owner=text
	ui=Inventory.new()
	ui.deferred_window=alloy_session
	ui.cx_inventory=alloy_session
	parent.add_child(ui)
	ui.item_commands_enabled=role=="primary"
	ui.layout_storage=layout_storage
	if not alloy_session: ui.setup(layout_storage,"inventory" if role=="primary" else "associate-inventory")
	else:
		alloy_inventory=preload("res://tools/alloy/cx_inventory.gd").new()
		add_child(alloy_inventory)
		alloy_inventory.setup(self, get_parent() if role=="primary" else get_parent().owner_ui)
		set_process(false)
		ui.presentation_status.connect(_alloy_visibility)
		if role=="alternate": return
	ui.request.connect(input_request)
	ui.native_icon_gate=true
	if not alloy_session: ui.set_backpack_search_enabled(backpack_search_enabled)
	ui.continuous_backpack = window_role == "primary" and continuous_backpack_enabled
	ui.backpack_search_changed.connect(_backpack_search_edited)
	ui.retain_backpack_on_close = not alloy_session and role == "primary" and retained_item_icons
	if alloy_session:
		# The remaining independent panels still share fonts and tooltips.
		frame_skin=preload("res://systems/native_gameplay_painter.gd").new()
		add_child(frame_skin)
		frame_skin.configure_source(catalog,cache_path)
	else:
		equipment_skin=preload("res://systems/native_inventory_equipment.gd").new(); add_child(equipment_skin); ui.native_equipment=equipment_skin; equipment_skin.configure(ui,catalog,cache_path)
		frame_skin=preload("res://systems/native_inventory_frame.gd").new(); add_child(frame_skin); ui.native_frame=frame_skin; frame_skin.configure(ui,catalog,cache_path,text,equipment_skin)
	if not alloy_session:
		ui.item_count_fonts=frame_skin.fonts
		ui.item_count_font_options=preload("res://systems/native_chat_options.gd").acquire(parent.get_viewport(),layout_storage)
	item_tooltips=frame_skin.tooltips
	if not item_tooltips.router.alloy_bound(): item_tooltips.prepare()
	ui.item_tooltips=item_tooltips
	if item_comparison_enabled and window_role == "primary": item_tooltips.set_comparison_provider(_item_comparison_for)
	if alloy_session:
		store_skin=preload("res://tools/alloy/cx_store.gd").new()
		parent.add_child(store_skin)
		store_skin.setup(self,get_parent())
	else:
		store_skin=preload("res://systems/native_store_frame.gd").new(); add_child(store_skin); store_skin.configure(self,catalog,cache_path)
	if alloy_session:
		stack_dialog=preload("res://tools/alloy/cx_stack_popup.gd").new()
		stack_dialog.setup(self,get_parent())
	else:
		gold=preload("res://systems/native_gold_transfer.gd").new()
		gold.configure(self,parent,catalog,cache_path)
		if role=="primary": ui.gold_owner=gold
		stack_dialog=preload("res://systems/native_item_stack.gd").new()
		stack_dialog.configure(self,parent,catalog,cache_path)
	item_context=preload("res://systems/native_item_context.gd").new(); add_child(item_context); item_context.configure(self)
	ui.menu_requested.connect(func(id,point): item_menu(id,point))
	icons=SceneIcons.new() if retained_item_icons else Icons.new()
	add_child(icons); icons.configure(catalog,cache_path)
	if retained_item_icons:
		icons.prepared.connect(scene_icon_ready)
		if not alloy_session: ui.configure_scene_icons(icons)
	else:
		icons.keep_item_textures_on_gpu=true
		icons.completed.connect(icon_ready)
	if alloy_session: return
	ui.presentation_status.connect(func(phase):
		if phase == &"server-close":
			_stop_take_all()
			combined_pages = null
			take_all_status = ""
			retained_reopen_request = -1
			_reset_backpack_search()
		record_presentation(phase))
	ui.visibility_changed.connect(func(): record_presentation(&"shown" if ui.is_visible_in_tree() else &"hidden"))

func _alloy_visibility(phase: StringName) -> void:
	alloy_inventory.observe_inventory()
	if window_role=="alternate": return
	if phase in [&"open",&"server-open"]:
		view_serial+=1
		ui.view_id=view_serial
		_update_merchant()
	elif phase in [&"close",&"server-close"]:
		ui.view_id=-1
		if store.get("open",false):
			ui.blocked_store_generation=int(store.generation)
			if phase==&"close": send_command({"kind":"native-store","operation":"close","storeGeneration":int(store.generation)})
		item_context.cancel()
		stack_dialog.cancel()
		_update_merchant()

func record_presentation(phase: StringName) -> void:
	if alloy_session and ui.deferred_window: return
	if closed or not is_instance_valid(ui): return
	if not presentation_history.is_empty() and presentation_history.back().phase == phase: return
	if presentation_history.size() == PRESENTATION_HISTORY_LIMIT: presentation_history.pop_front()
	var host = ui.scene_host
	var has_host := is_instance_valid(host)
	presentation_history.append({
		"phase": phase,
		"ticks_ms": Time.get_ticks_msec(),
		"wanted": ui.wanted,
		"visible": ui.is_visible_in_tree(),
		"view": view_serial,
		"sealed": ui.scene_icon_sealed,
		"icon_jobs": icons.pending.size(),
		"icon_slots": host.slots.size() if has_host else 0,
		"draw_requested": host.revision if has_host else 0,
		"draw_presented": host.presented_revision if has_host else 0,
	})

func record_open_wait(phase: StringName) -> void:
	if ui is Control and not ui.visible: record_presentation(phase)

func set_take_all_enabled(enabled: bool) -> void:
	if alloy_session: return
	take_all_enabled = enabled
	if not enabled:
		_stop_take_all()
		take_all_status = ""
	if is_instance_valid(ui): _show_take_all()

func _container_scope() -> Array:
	return [generation, area_id, controlled_id, int(containers.get("C", INVALID)), container_serial]

func _take_all_present() -> bool:
	return take_all_enabled and window_role == "primary" and ui.wanted and displayed_owner() == controlled_id \
		and not store.get("open", false) and int(containers.get("C", INVALID)) != INVALID \
		and int(ui.state.get("container", {}).get("serial", -1)) == container_serial \
		and int(ui.state.get("container", {}).get("ownerId", INVALID)) == active_container_id()

func _container_owns_item(id: int) -> bool:
	var item: Dictionary = objects.get(id, {})
	var location: Dictionary = item.get("inventoryLocation") if item.get("inventoryLocation") is Dictionary else {}
	return item.get("item") is Dictionary and not item.get("replicationRemoved", false) \
		and not item.get("destroyed", false) and location.get("channel") == "C" \
		and int(location.get("ownerId", INVALID)) == int(containers.get("C", INVALID))

func _take_all_entries() -> Array:
	return inventories.get("C", {}).get("entries", [])

func _take_all_can_start() -> bool:
	return pending.is_empty() and ui.active_item_drag().is_empty() and not _take_all_entries().is_empty() \
		and (take_all_unconfirmed < 0 or take_all_unconfirmed_scope != _container_scope())

func _show_take_all() -> void:
	var shown := _take_all_present()
	var active := not take_all_scope.is_empty()
	var ready := shown and (active or _take_all_can_start())
	ui.update_take_all_controls(shown, ready, active, take_all_status)

func _stop_take_all(reason: String = "", preserve_transfer: bool = true) -> void:
	if not take_all_scope.is_empty():
		if preserve_transfer: _remember_unconfirmed_take_all_item()
		take_all_status = "Took %d. %s" % [take_all_count, reason] if not reason.is_empty() else ""
	take_all_scope.clear()
	take_all_pages.clear()
	take_all_item = -1
	take_all_succeeded = false
	take_all_waiting_page = false
	# The already sent transfer can still complete after Cancel.
	# Keep its existing pending entry and result handling intact.

func _toggle_take_all() -> void:
	if not _take_all_present(): return
	if not take_all_scope.is_empty():
		_stop_take_all("Cancelled.")
	elif _take_all_can_start():
		take_all_scope = _container_scope()
		take_all_count = 0
		take_all_status = "Starting…"
		_update_take_all()
	_show_take_all()

func _advance_container_page(operation: String) -> void:
	var count := maxi(1, int(inventories.get("C", {}).get("pageCount", 1)))
	container_page = posmod(container_page + (1 if operation == "next" else -1), count)
	signature = ""

func _remember_unconfirmed_take_all_item() -> void:
	if take_all_item < 0 or take_all_scope != _container_scope(): return
	if take_all_succeeded and _take_all_item_departed(take_all_item): return
	# A successful reply can arrive before the visible stack or its replicated
	# location changes. Preserve both halves of the confirmation after a stop.
	take_all_unconfirmed = take_all_item
	take_all_unconfirmed_scope = take_all_scope.duplicate()
	take_all_unconfirmed_succeeded = take_all_succeeded

func _clear_unconfirmed_take_all_item() -> void:
	take_all_unconfirmed = -1
	take_all_unconfirmed_scope.clear()
	take_all_unconfirmed_succeeded = false

func _take_all_item_departed(id: int) -> bool:
	return not _container_owns_item(id) and not _source_still_lists(id)

func _settle_unconfirmed_take_all_item() -> void:
	if take_all_unconfirmed >= 0 and take_all_unconfirmed_succeeded and take_all_unconfirmed_scope == _container_scope() \
			and _take_all_item_departed(take_all_unconfirmed):
		_clear_unconfirmed_take_all_item()

func _source_still_lists(id: int) -> bool:
	for row: Dictionary in _take_all_entries():
		if int(row.id) == id: return true
	return false

func _update_take_all() -> void:
	if take_all_scope.is_empty():
		_settle_unconfirmed_take_all_item()
		return
	if not _take_all_present() or _container_scope() != take_all_scope:
		_stop_take_all("Container changed.")
		return
	if not ui.active_item_drag().is_empty():
		_stop_take_all("Item drag started.")
		return
	if take_all_item >= 0:
		if take_all_succeeded and _take_all_item_departed(take_all_item):
			take_all_count += 1
			take_all_item = -1
			take_all_status = "Taking items… %d moved" % take_all_count
		elif Time.get_ticks_msec() >= take_all_deadline:
			_stop_take_all("Transfer unconfirmed.")
			return
		else:
			return
	var entries := _take_all_entries()
	var selected_rows := false
	for row: Dictionary in entries:
		var y := int(row.get("y", -1))
		if y < 0 or y / 5 != container_page: continue
		selected_rows = true
		var id := int(row.id)
		if not _container_owns_item(id): continue
		take_all_waiting_page = false
		take_all_item = id
		take_all_succeeded = false
		take_all_request = request_serial + 1
		take_all_deadline = Time.get_ticks_msec() + TAKE_ALL_TIMEOUT_MS
		_queue_item_action(id, {"kind":"item-action", "itemId":id, "operation":"move", "destinationId":controlled_id,
			"containerReceipt":int(inventories.get("C", {}).get("receipt", -1))})
		return
	if take_all_waiting_page:
		# A page request clears the local rows before any server reply. A
		# silent page has no authoritative empty-page receipt in this route.
		if Time.get_ticks_msec() >= take_all_deadline:
			_stop_take_all("Page %d unconfirmed." % (container_page + 1))
		return
	if selected_rows:
		_stop_take_all("Remaining items unavailable.")
		return
	take_all_pages[container_page] = true
	var page_count := maxi(1, int(inventories.get("C", {}).get("pageCount", 1)))
	if take_all_pages.size() >= page_count:
		_stop_take_all("Finished." if take_all_count > 0 else "No items available.")
		return
	_advance_container_page("next")
	take_all_waiting_page = true
	take_all_request = request_serial + 1
	take_all_deadline = Time.get_ticks_msec() + TAKE_ALL_TIMEOUT_MS
	take_all_status = "Checking page %d…" % (container_page + 1)
	send_command({"kind":"inventory-container", "operation":"next", "targetId":int(containers["C"]),
		"containerReceipt":int(inventories.get("C", {}).get("receipt", -1))})

func _receive_take_all_result(message: Dictionary) -> bool:
	if message.kind == "inventory-command-result" and take_all_request >= 0 and take_all_request == int(message.get("requestId", -1)):
		take_all_request = -1
		if not bool(message.get("accepted", false)):
			if not take_all_scope.is_empty():
				pending.erase(take_all_item)
				_stop_take_all(str(message.get("reason", "Request failed.")), false)
			elif take_all_unconfirmed >= 0 and not take_all_unconfirmed_succeeded:
				pending.erase(take_all_unconfirmed)
				_clear_unconfirmed_take_all_item()
			signature = ""
			_show_take_all()
		return true
	if not take_all_scope.is_empty() and message.kind == "inventory-result" and not bool(message.get("alternate", false)) \
			and message.get("operation", "") == "move" and int(message.get("itemId", -1)) == take_all_item:
		if bool(message.get("success", false)):
			take_all_succeeded = true
		else:
			_stop_take_all("Server refused the move. Check backpack space.", false)
			_show_take_all()
	return false

func set_continuous_backpack_enabled(enabled: bool) -> void:
	if alloy_session: return
	enabled = enabled and window_role == "primary"
	if continuous_backpack_enabled == enabled: return
	continuous_backpack_enabled = enabled
	if is_instance_valid(ui):
		ui.continuous_backpack = enabled
		signature = ""
		prewarm_dirty = true

func set_item_comparison_enabled(enabled: bool) -> void:
	if alloy_session: return
	enabled = enabled and window_role == "primary"
	if item_comparison_enabled == enabled: return
	item_comparison_enabled = enabled
	item_comparison_key.clear()
	item_comparison_source_ids.clear()
	item_comparison_value = {}
	if is_instance_valid(item_tooltips):
		item_tooltips.set_comparison_provider(_item_comparison_for if enabled else Callable())

func _request_comparison_tables(item: Dictionary) -> void:
	if not bool(Comparison.identification(item)) or not item.get("properties") is Array: return
	for resource in ComparisonProperties.dependencies(item.properties, text_owner.tables):
		_request_comparison_table(resource)

func _request_comparison_table(name: String) -> void:
	if name.is_empty() or text_owner.tables.has(name) or item_comparison_tables.has(name): return
	item_comparison_tables[name] = true
	item_comparison_table_requested.emit(name)

func _remember_comparison_examine(message: Dictionary) -> void:
	if not item_comparison_enabled or window_role != "primary" or message.get("close", false) \
			or int(message.get("actorId", -1)) != controlled_id:
		return
	var id := int(message.get("targetId", -1))
	var object: Dictionary = objects.get(id, {})
	var item: Variant = object.get("item")
	var lifetime: Variant = object.get("clientKnownLifetime")
	if not (lifetime is int or lifetime is float) or lifetime <= 0 \
			or object.get("replicationRemoved", false) or not item is Dictionary:
		return
	var identified := bool(message.get("identified", false))
	var properties: Variant = message.get("properties")
	if identified and not properties is Array:
		return
	comparison_examines.erase(id)
	comparison_examines[id] = {"lifetime":lifetime, "base":item.get("baseItem"),
		"active":item.get("properties"), "identified":identified,
		"properties":properties.duplicate(true) if identified else []}
	if comparison_examines.size() > COMPARISON_EXAMINE_LIMIT:
		var first_id: int = comparison_examines.keys().front()
		comparison_examines.erase(first_id)
		if item_comparison_source_ids.has(first_id): item_comparison_key.clear()
	if item_comparison_source_ids.has(id): item_comparison_key.clear()

func _comparison_item(object: Dictionary) -> Dictionary:
	var item: Dictionary = object.get("item", {})
	var examined: Dictionary = comparison_examines.get(int(object.get("id", -1)), {})
	if examined.is_empty() or object.get("clientKnownLifetime") != examined.lifetime \
			or item.get("baseItem") != examined.base or item.get("properties") != examined.active:
		return item
	var known := item.duplicate()
	known.identified = examined.identified
	known.properties = examined.properties
	known.comparison_examined = true
	return known

func _item_comparison_for(control: Control) -> Dictionary:
	if not item_comparison_enabled or not control is ItemSlot or control.inventory != ui or not control.current(): return {}
	var id := int(control.row.get("entryId", -1))
	if id < 0 or not views.has(id) or not objects.has(id) or not ui.active_item_drag().is_empty(): return {}
	if control.channel not in ["I", "R", "C", "M"]: return {}
	var shown: Dictionary = views[id].object
	var current: Dictionary = objects[id]
	if current.get("replicationRemoved", false) or shown.get("item") != current.get("item") or shown.get("inventoryLocation") != current.get("inventoryLocation"): return {}
	var owner := displayed_owner()
	if owner != controlled_id: return {}
	var mask := int(control.row.get("slotMask", 0))
	if mask == 0: return {}
	var actor: Dictionary = objects.get(owner, {})
	var entries: Array = inventories.get("I", {}).get("entries", [])
	var comparison_key := [generation, area_id, owner, view_serial, id, int(text_owner.revision), int(actor.get("appearance", {}).get("appearance", -1)), entries]
	if item_comparison_key == comparison_key: return item_comparison_value
	item_comparison_key = comparison_key
	item_comparison_value = {}
	item_comparison_source_ids = {id:true}
	if entries.is_empty(): return item_comparison_value
	if mask & Comparison.HANDS != 0: _request_comparison_table("appearance")
	var equipped: Array = []
	for location in entries:
		var item_id := int(location.id)
		item_comparison_source_ids[item_id] = true
		var gear: Dictionary = objects.get(item_id, {})
		var slot := int(location.get("slot", 0))
		var gear_location: Variant = gear.get("inventoryLocation")
		var gear_item: Dictionary = {}
		if not gear.get("replicationRemoved", false) and gear_location is Dictionary and gear_location.get("channel") == "I" and int(gear_location.get("ownerId", -1)) == owner and int(gear_location.get("slot", 0)) == slot:
			var disclosed: Variant = gear.get("item")
			if disclosed is Dictionary: gear_item = _comparison_item(gear)
		equipped.append({"slot":slot, "id":item_id, "item":gear_item})
	var hovered := _comparison_item(current)
	_request_comparison_tables(hovered)
	var compared := Comparison.build(hovered, control.row, equipped, layout(), actor, text_owner, owner)
	for entry in compared.get("equipped", []):
		_request_comparison_tables(equipped[entry.source_index].item)
	item_comparison_value = compared
	return item_comparison_value

func set_backpack_search_enabled(enabled: bool) -> void:
	if alloy_session: return
	enabled = enabled and window_role == "primary"
	if backpack_search_enabled == enabled: return
	backpack_search_enabled = enabled
	_reset_backpack_search()
	if is_instance_valid(ui): ui.set_backpack_search_enabled(enabled)

func _reset_backpack_search() -> void:
	backpack_search_scope += 1
	backpack_search_pages.clear()
	backpack_search_rows.clear()
	backpack_search_dirty = true
	backpack_search_text_revision = -1

func _backpack_search_edited(query: String) -> void:
	if query.is_empty(): ui.update_backpack_search([], {}, false)
	elif rules_ready(): _publish_backpack_search()

func _backpack_search_active() -> bool:
	return backpack_search_enabled and ui.wanted and ui.visible and not ui.backpack_search_query.is_empty() and not store.get("open", false)

func _backpack_search_probe_allowed() -> bool:
	if window_role != "primary" or store.get("open", false) or int(containers.get("C", INVALID)) != INVALID: return false
	if is_instance_valid(ui.barter_owner) and ui.barter_owner.state.get("open", false): return false
	return pending.is_empty() and ui.active_item_drag().is_empty()

func _update_backpack_search() -> void:
	if ui.backpack_reopen_pending: return
	if backpack_search_restore_pending and ui.visible and _backpack_search_probe_allowed():
		backpack_search_restore_pending = false
		send_command({"kind":"inventory-page","page":page,"retainBackpackRows":true})
		return
	if not _backpack_search_active(): return
	if backpack_search_text_revision != int(text_owner.revision): backpack_search_dirty = true
	if backpack_search_dirty: _publish_backpack_search()
	if backpack_search_request >= 0 or use_combined_backpack() or not _backpack_search_probe_allowed(): return
	# A newer explicit tab can interrupt this probe before restoration.
	for offset in 6:
		var target := (page + offset) % 6
		if backpack_search_pages.has(target): continue
		backpack_search_request = request_serial + 1
		backpack_search_request_page = target
		backpack_search_request_scope = backpack_search_scope
		send_command({"kind":"inventory-page","page":target,"retainBackpackRows":true,"backpackSearchRestorePage":page})
		return

func _publish_backpack_search() -> void:
	if backpack_search_dirty or backpack_search_text_revision != int(text_owner.revision):
		_refresh_backpack_search_rows()
	ui.update_backpack_search(backpack_search_rows, backpack_search_pages, not use_combined_backpack() and backpack_search_pages.size() < 6)

func _refresh_backpack_search_rows() -> void:
	backpack_search_dirty = false
	backpack_search_text_revision = int(text_owner.revision)
	backpack_search_rows.clear()
	for location: Dictionary in inventories.get("R", {}).get("entries", []):
		var y := int(location.get("y", -1))
		if y < 0 or y >= 36: continue
		var id := int(location.get("id", -1))
		var object: Dictionary = objects.get(id, {})
		if object.get("replicationRemoved", false) or not object.get("item") is Dictionary: continue
		if object.get("equipmentOwnerId") != null: continue
		# Only names and locations are needed. Item views and icon jobs remain
		# gated by the pages actually displayed.
		var name := str(RichText.parse(text_owner.resolve(object.item.get("name", {}), controlled_id)).text).to_lower()
		var item_page := y / 6
		backpack_search_rows.append({"id":id,"page":item_page,"y":y,"x":int(location.x),"name":name})
		backpack_search_pages[item_page] = true
	backpack_search_rows.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		if left.y != right.y: return left.y < right.y
		if left.x != right.x: return left.x < right.x
		return left.id < right.id)

func displayed_owner() -> int:return controlled_id if display_owner_id<0 else display_owner_id
func set_displayed_owner(id: int,serial: int,receipt: int) -> void:
	window_serial=serial;window_receipt=receipt
	if display_owner_id==id:return
	if alloy_session and ui.deferred_window:
		display_owner_id=id
		alloy_inventory.observe_inventory()
		return
	_stop_take_all()
	take_all_status = ""
	var was_wanted: bool=ui.wanted
	display_owner_id=id;signature="";views.clear();pending.clear();icon_bindings.clear();page=0;container_page=0;prewarm_dirty=true
	_reset_backpack_search()
	retained_reopen_request = -1
	item_context.cancel();stack_dialog.cancel();gold.cancel();ui.reset()
	if was_wanted:ui.present_received(true)
func set_world(epoch: int,area: int,controlled: int,source: Array,raw: Dictionary) -> void:
	item_comparison_key.clear()
	item_comparison_source_ids.clear()
	if generation!=epoch: item_comparison_tables.clear()
	if generation!=epoch or area_id!=area or controlled_id!=controlled:
		comparison_examines.clear()
		_stop_take_all("", false)
		_clear_unconfirmed_take_all_item()
		take_all_status = ""
		_reset_backpack_search()
		backpack_search_restore_pending = false
		if generation != epoch or area_id != area: backpack_search_request = -1
		retained_reopen_request = -1
		combined_open_request = -1
		combined_pages = null
		if is_instance_valid(gold): gold.cancel()
		ui.reset(); item_context.cancel(); stack_dialog.cancel(); signature=""; views.clear(); pending.clear(); icon_bindings.clear(); page=0; container_page=0; notice_text=""
	generation=epoch; area_id=area; controlled_id=controlled; objects={}; prewarm_dirty=true
	for object in source: objects[int(object.id)]=object
	update_inventory(raw)
func update_world(epoch: int,area: int,controlled: int,source: Array,removed: Array,raw: Dictionary) -> void:
	if generation!=epoch or area_id!=area: return
	if controlled_id!=controlled:
		comparison_examines.clear()
		_stop_take_all("", false)
		_clear_unconfirmed_take_all_item()
		take_all_status = ""
		_reset_backpack_search()
		backpack_search_restore_pending = false
		retained_reopen_request = -1
		combined_open_request = -1
		combined_pages = null
		ui.reset(); item_context.cancel(); stack_dialog.cancel(); signature=""; views.clear(); pending.clear(); icon_bindings.clear(); page=0; container_page=0; notice_text=""
	if controlled_id!=controlled: prewarm_dirty=true
	controlled_id=controlled
	if backpack_search_enabled and not ui.backpack_search_query.is_empty() and not removed.is_empty():
		backpack_search_dirty = true
	var comparison_cached := not item_comparison_key.is_empty()
	for id in removed:
		objects.erase(int(id))
		comparison_examines.erase(int(id))
		if comparison_cached and item_comparison_source_ids.has(int(id)): item_comparison_key.clear()
	for object in source:
		var id := int(object.id)
		var remembered := comparison_examines.has(id)
		var compared := comparison_cached and item_comparison_source_ids.has(id)
		if remembered or compared:
			var previous: Dictionary = objects.get(id, {})
			var old_item: Dictionary = previous.get("item", {})
			var item: Dictionary = object.get("item", {})
			var lifetime_changed: bool = previous.get("clientKnownLifetime") != object.get("clientKnownLifetime")
			var disclosure_changed: bool = previous.get("replicationRemoved") != object.get("replicationRemoved")
			if remembered and (lifetime_changed or disclosure_changed or old_item.get("properties") != item.get("properties") \
					or (bool(old_item.get("identified", false)) and not bool(item.get("identified", false)))):
				comparison_examines.erase(id)
			if compared and (lifetime_changed or disclosure_changed or old_item != item \
					or previous.get("inventoryLocation") != object.get("inventoryLocation")):
				item_comparison_key.clear()
		if backpack_search_enabled and not ui.backpack_search_query.is_empty() and object.get("item") is Dictionary:
			var previous: Dictionary = objects.get(int(object.id), {})
			var previous_item: Variant = previous.get("item")
			if not previous_item is Dictionary or previous_item.get("name") != object.item.get("name") or previous.get("equipmentOwnerId") != object.get("equipmentOwnerId") or previous.get("replicationRemoved", false) != object.get("replicationRemoved", false):
				backpack_search_dirty = true
		if not prewarm_dirty and prewarm_members.get(id)==false and object.get("item") is Dictionary and not object.get("replicationRemoved",false):
			var previous: Dictionary=objects.get(id,{})
			if previous.get("replicationRemoved",false) or previous.get("item")!=object.item:
				# Retry just this item, keeping in-flight work and bounding queue
				# storage even if items change faster than requests can drain.
				if prewarm_cursor>=prewarm_members.size():
					prewarm_items=prewarm_items.slice(prewarm_cursor)
					prewarm_cursor=0
				prewarm_members[id]=true
				prewarm_items.append(id)
		objects[id]=object
	update_inventory(raw)
func update_inventory(raw: Dictionary) -> void:
	# Keep a cached grid read-only until its own opening reaches the world
	# snapshot. A late snapshot from the previous opening cannot release it.
	if combined_open_request >= 0 and (not raw.has("combinedInventoryRequest") or int(raw.combinedInventoryRequest) == combined_open_request):
		combined_open_request = -1
	if detailed_timings:data_received_us=Time.get_ticks_usec();data_received_wall_ms=Time.get_unix_time_from_system()*1000.0
	var was_in_store := bool(store.get("open", false))
	var old_container:=int(containers.get("C",INVALID)); var old_inventories:=inventories; inventories={}; containers={}; store=raw.get("store",{}) if raw.get("store") is Dictionary else {}
	if backpack_search_enabled and was_in_store != bool(store.get("open", false)): _reset_backpack_search()
	for row in raw.get("inventories",[]):
		var channel:=str(row[0])
		if window_role=="primary" and channel in ["I","R","C","M","A","B"]:inventories[channel]=row[1]
		elif window_role=="alternate" and channel in ["i","r","c"]:inventories[channel if alloy_session else channel.to_upper()]=row[1]
	for row in raw.get("containers",[]):
		if str(row[0])==("C" if window_role=="primary" else "c"):containers["C"]=int(row[1])
	if window_role=="alternate":store={}
	if is_instance_valid(alloy_inventory):
		if window_role=="alternate":
			alloy_inventory.observe_inventory()
			return
		var changed_container: bool=int(containers.get("C",INVALID))!=old_container or inventories.get("C",{}).get("receipt")!=old_inventories.get("C",{}).get("receipt")
		if changed_container: container_serial+=1
		if int(containers.get("C",INVALID))!=old_container: container_page=0
		if not ui.wanted and ((store.get("open",false) and int(store.generation)>ui.blocked_store_generation) or (changed_container and int(containers.get("C",INVALID))!=INVALID)):
			ui.open()
		_update_merchant()
		alloy_inventory.observe_inventory()
		return
	if combined_pages != null and ui.wanted and use_combined_backpack():
		combined_pages.observe(objects.get(controlled_id, {}), inventories, int(containers.get("C", INVALID)), objects)
	# A new shop or container replaces the waiting backpack view immediately.
	if retained_reopen_request >= 0 and (store.get("open", false) or int(containers.get("C", INVALID)) != INVALID):
		retained_reopen_request = -1
	if old_inventories!=inventories: prewarm_dirty=true
	if backpack_search_enabled and old_inventories.get("R") != inventories.get("R"): backpack_search_dirty = true
	if store.get("open",false) and int(store.get("generation",-1))>ui.blocked_store_generation and not ui.wanted: ui.open()
	if int(containers.get("C",INVALID))!=old_container or inventories.get("C", {}).get("receipt") != old_inventories.get("C", {}).get("receipt"):
		_stop_take_all("", false)
		_clear_unconfirmed_take_all_item()
		take_all_status = ""
		_reset_backpack_search()
		container_serial+=1; container_page=0
		if window_role=="primary" and int(containers.get("C",INVALID))!=INVALID and not ui.wanted: ui.open()
func rules_ready() -> bool:
	return text_owner!=null and text_owner.tables.has("baseitems") and text_owner.tables.has("encumbrance")
func icon_tables_ready() -> bool:
	if not rules_ready(): return false
	for name in ["capart","parts_robe","cloakmodel","iprp_spells"]:
		if not text_owner.tables.has(name): return false
	return true
func prewarm_icons() -> void:
	if alloy_session: return
	# Gender is the only owner field used by icon selection. Ordinary motion
	# updates must not restart this queue or discard partially warmed pages.
	var actor: Dictionary=objects.get(displayed_owner(),{})
	var gender:=int(actor.get("appearance",{}).get("gender",0))
	if prewarm_dirty or prewarm_gender!=gender:
		prewarm_gender=gender
		prewarm_items.clear(); prewarm_cursor=0
		prewarm_members.clear()
		for channel in ["I","R","C","M"]:
			for location in inventories.get(channel,{}).get("entries",[]):
				if channel == "R":
					var item_page := int(location.get("y", 0)) / 6
					if use_continuous_backpack() and not (int(ui.continuous_visible_pages()) & (1 << item_page)): continue
					if not use_combined_backpack() and item_page != page: continue
				var id:=int(location.get("id",-1))
				if id<0 or prewarm_members.has(id): continue
				prewarm_members[id]=true
				prewarm_items.append(id)
		prewarm_dirty=false
	var issued:=0
	while prewarm_cursor<prewarm_items.size() and issued<16:
		if icons.assets.pending.size()+icons.assets.running.size()>=32 or icons.pending.size()>=48: break
		var id: int=prewarm_items[prewarm_cursor]; prewarm_cursor+=1
		prewarm_members[id]=false
		var object: Dictionary=objects.get(id,{})
		if object.get("replicationRemoved",false) or not object.get("item") is Dictionary: continue
		icons.request(object.item,text_owner.tables,gender); issued+=1
func store_price(item: Dictionary,buy: bool) -> int:
	if not store.get("open",false) or not item.has("cost"): return -1
	var cost:=int(item.cost)&4294967295
	var rate:=int(store.get("sellRate",0)) if buy else int(store.get("blackMarketRate",0) if item.get("field458",false) else store.get("buyRate",0))
	var value:=maxi(1,int(float(cost)*rate/100.0)) if cost!=0 else 0
	if not buy and int(store.get("maxBuyPrice",-1))!=-1: value=mini(value,int(store.maxBuyPrice))
	return value
func store_view() -> Dictionary:
	if not store.get("open",false): return {}
	var result:=store.duplicate(true); result.pageCount=int(inventories.get("M",{}).get("pageCount",1)); result.page=int(store.get("page",0)); result.labels=[]
	for index in 5: result.labels.append(text_owner.raw({"strRef":0xf85c+index}))
	return result
func store_command(message: Dictionary) -> void:
	if int(message.get("viewId",-1))!=view_serial or not store.get("open",false): return
	var operation:=str(message.operation); var value:={"kind":"native-store","operation":operation,"storeGeneration":int(store.generation)}
	if operation in ["buy","sell","identify"]:
		var row:=valid_item(message)
		if row.is_empty() or row.pending or pending.has(int(row.itemId)) or int(row.get("price",-1))<0: return
		if not (row.channel=="M" if operation=="buy" else row.channel in ["R","I"]): return
		if message.has("destination") or message.has("x") or message.has("y"):
			var x: Variant=message.get("x")
			var y: Variant=message.get("y")
			if operation!="buy" or window_role!="primary" or displayed_owner()!=controlled_id or message.get("destination")!="backpack": return
			if alloy_session or not x is int or not y is int or not ui.store_panel.purchase_fits(row,Vector2i(x,y),page): return
			# Store Buy resolves the default recipient to the current player on the server.
			value.x=x
			value.y=y
		value.itemId=int(row.itemId)
	elif operation=="page": value.page=int(message.page)
	elif operation=="panel": value.panel=int(message.panel)
	elif operation!="close": return
	send_command(value)
func gold_balance() -> int:
	var value: Variant=summary(objects.get(controlled_id,{})).gold
	return int(value) if value!=null else -1
func summary(actor: Dictionary) -> Dictionary:
	var combat: Dictionary=actor.get("playerState",{}).get("combat",{}); var state: Dictionary=actor.get("inventoryStats",{})
	var weight: Variant=state.get("field28c",combat.get("field978")); var abilities: Array=actor.get("playerState",{}).get("abilities",{}).get("current",[])
	var strength: Variant=state.get("field70",state.get("fields70",[null])[0] if not state.get("fields70",[]).is_empty() else (abilities[0] if not abilities.is_empty() else null))
	var capacity: Variant=IconPlan.row(text_owner.tables,"encumbrance",int(strength) if strength!=null else -1).get("Normal")
	return {"gold":combat.get("field898"),"weight":floorf(Vector3(float(weight)/10,0,0).x+0.5) if weight!=null else null,"capacity":int(Vector3(float(capacity)/10,0,0).x+0.5) if capacity!=null and str(capacity).is_valid_float() else null}
func layout() -> Array:
	var result: Array=[]
	for row in EQUIPMENT: result.append({"slot":row[0],"x":row[1],"y":row[2],"w":row[3],"h":row[4],"label":row[5]})
	for index in 4: result.append({"slot":1<<(14+index),"x":index*105,"y":240,"w":105,"h":80,"label":"Creature equipment"})
	return result
func _update_merchant() -> void:
	store_skin.observe_inventory()
	set_process(not pending.is_empty())

func merchant_hover(id: int) -> void:
	if alloy_session and window_role=="primary" and store.get("open",false):
		store_skin.hover_item(id if id!=INVALID else -1)

func _process(_delta: float) -> void:
	if is_instance_valid(alloy_inventory):
		if closed: return
		if not pending.is_empty(): _settle_pending_items()
		set_process(not pending.is_empty())
		return
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_inventory",began)
func _profile_process(_delta: float) -> void:
	if closed or is_instance_valid(alloy_inventory) or alloy_session and not ui.wanted: return
	if take_all_enabled:
		_update_take_all()
		_show_take_all()
	if not rules_ready() or not objects.has(controlled_id):
		if ui.wanted: record_open_wait(&"waiting-for-inventory-data")
		return
	if retained_item_icons and frame_skin.layout_ready and not scene_layout_ready_seen:
		scene_layout_ready_seen=true
		if ui.wanted: ui.sync_scene_icon_host()
	if not ui.wanted:
		feedback_page_due = -1
		retained_reopen_request = -1
		asked_for_all_backpack_pages=false
		combined_pages = null
		# Item updates can prepare their original GUI_ICON model/texture bundle
		# before the inventory panel is opened. The retained backend keeps that
		# bundle; it still creates no panel model or finished icon bitmap here.
		if icon_tables_ready(): prewarm_icons()
		return
	_settle_pending_items()
	refresh()
	var now := Time.get_ticks_msec()
	if not _update_feedback_page(now): _update_backpack_search()
	_update_combined_pages(now)
	if not retained_item_icons and not use_combined_backpack() and icon_tables_ready(): prewarm_icons()

func _settle_pending_items() -> void:
	for id in pending.keys():
		if pending[id].get("accepted", false) and _source_departed(id, pending[id].departing):
			pending.erase(id)
			signature = ""
			continue
		if pending[id].operation in ["split", "merge"]:
			var object: Dictionary = objects.get(id, {})
			var item: Dictionary = object.get("item", {})
			var stack_changed := int(item.get("stackSize", item.get("field454", 0))) != int(pending[id].previous_stack)
			if object.get("replicationRemoved", false) or stack_changed or (pending[id].operation == "merge" and object.get("inventoryLocation") == null):
				pending.erase(id)
				signature = ""
				continue
		if pending[id].operation=="equip-pickup":
			# A C delete and an R add need not arrive together.
			var location: Variant = objects.get(id, {}).get("inventoryLocation")
			if location is Dictionary and location.get("channel") == "R" and int(location.get("ownerId", -1)) == controlled_id:
				pending[id].operation="equip"; pending[id].at=Time.get_ticks_msec(); send_command({"kind":"item-action","itemId":id,"operation":"equip","slot":int(pending[id].slot)})
		if Time.get_ticks_msec()-int(pending[id].at)>6000:
			if combined_pages != null: combined_pages.touch(int(pending[id].get("source_page", -1)), Time.get_ticks_msec(), true)
			pending.erase(id); signature=""; notice_text="The server has not confirmed that item action."

func _source_departed(id: int, source: Dictionary) -> bool:
	var item: Dictionary = objects.get(id, {})
	var where: Variant = item.get("inventoryLocation")
	if item.get("replicationRemoved", false) or not where is Dictionary: return true
	if where.get("channel") != source.channel or where.get("ownerId") != source.ownerId: return true
	if source.channel == "I": return where.get("slot") != source.slot
	if source.channel == "C" and inventories.get("C", {}).get("receipt") != source.receipt: return true
	return where.get("x") != source.x or where.get("y") != source.y

func _text_context_key() -> Array:
	# Item and container names use the controlled creature's named-token
	# context. Movement and unrelated replication fields do not affect it.
	var context: Dictionary = text_owner.objects.get(controlled_id, {})
	var appearance: Dictionary = context.get("appearance", {})
	var replicated: Dictionary = context.get("replicated", {})
	var stats_row: Dictionary = replicated.get("stats", {})
	var classes: Array = stats_row.get("classes", [])
	var first_class: Dictionary = classes[0] if not classes.is_empty() else {}
	return [context.get("objectType", 0), appearance.get("gender", 0), replicated.get("name", appearance.get("name", {})),
		stats_row.has("racialType"), stats_row.get("racialType"), not classes.is_empty(), first_class.get("id"), first_class.get("level")]

func use_continuous_backpack() -> bool:
	return window_role=="primary" and continuous_backpack_enabled and not store.get("open",false)

func use_combined_backpack() -> bool:
	return use_continuous_backpack() or (not alloy_session and window_role=="primary" and ui.combined_backpack and not store.get("open",false))

func cycle_backpack_tab(direction: int) -> void:
	if is_instance_valid(alloy_inventory):
		if ui.wanted: alloy_inventory.cycle_backpack_tab(direction)
		return
	if window_role!="primary" or not ui.wanted or ui.backpack_reopen_pending or not ui.is_visible_in_tree() or ui.view_id!=view_serial: return
	if use_continuous_backpack():
		ui.cycle_continuous_page(direction)
	elif not use_combined_backpack():
		input_request({"kind":"inventory-page","viewId":ui.view_id,"page":posmod(page+direction,6)})

func active_container_id() -> int:
	return int(containers.get("C",INVALID)) if ui.wanted else INVALID

func activate_open_container(id: int) -> void:
	# Stock Inventory toggle while container mode is active uses the container
	# again through 0x1407c07c0, leaving the window change to the server.
	if closed or controlled_id<0 or id==INVALID or id!=active_container_id(): return
	_stop_take_all()
	send_command({"kind":"inventory-container","operation":"use","viewId":view_serial,"targetId":id})

func refresh_open_window() -> void:
	if is_instance_valid(alloy_inventory):
		if ui.wanted: ui.alloy_notify=true
		return
	if window_role!="primary" or closed or controlled_id<0 or not ui.wanted or retained_reopen_request >= 0: return
	# Restore the panel without clearing the live backpack page.
	send_command({"kind":"inventory-open","windowOnly":true})

func request_backpack(kind: String, combined: bool, warm_reopen: bool = false) -> void:
	if is_instance_valid(alloy_inventory): return
	feedback_page_due = -1
	asked_for_all_backpack_pages=combined
	if kind == "inventory-open":
		combined_open_request = request_serial + 1 if combined else -1
	elif not combined:
		combined_open_request = -1
	var message:={"kind":kind,"page":page}
	combined_pages = null
	if combined:
		combined_pages = BackpackRefresh.new()
		var mask := int(ui.continuous_visible_pages()) if use_continuous_backpack() else BackpackRefresh.ALL
		message.page = combined_pages.start(mask, request_serial + 1, Time.get_ticks_msec())
		message.allBackpackPages = true
		message.combinedPageOnly = true
		message.ownerId = controlled_id
	if backpack_search_enabled and not store.get("open", false) and not warm_reopen: message.retainBackpackRows = true
	if warm_reopen: message.retainBackpackPage = true
	send_command(message)

# Scripted item changes can happen long after an item's special power
# opened a dialogue. The feedback has no item ID. Group the burst and
# ask for fresh rows without guessing from names, weight or chat text.
func observe_item_feedback(now: int) -> void:
	if alloy_session: return
	if closed or window_role != "primary" or controlled_id < 0 or not ui.wanted or store.get("open", false): return
	if combined_pages != null:
		combined_pages.touch(-1, now, true)
	else:
		feedback_page_due = now + BackpackRefresh.DWELL_MS

func _update_feedback_page(now: int) -> bool:
	if feedback_page_due < 0: return false
	if not ui.wanted or use_combined_backpack() or store.get("open", false):
		feedback_page_due = -1
		return false
	if now < feedback_page_due or ui.backpack_reopen_pending or backpack_search_request >= 0: return true
	if not take_all_scope.is_empty() or not ui.active_item_drag().is_empty(): return true
	if is_instance_valid(ui.barter_owner) and ui.barter_owner.state.get("open", false): return true
	feedback_page_due = -1
	backpack_search_restore_pending = false
	send_command({"kind":"inventory-page","page":page,"retainBackpackRows":true})
	return true

func _update_combined_pages(now: int) -> void:
	if combined_pages == null or not ui.wanted or not use_combined_backpack(): return
	if not take_all_scope.is_empty() or not ui.active_item_drag().is_empty(): return
	if is_instance_valid(ui.barter_owner) and ui.barter_owner.state.get("open", false): return
	var mask := int(ui.continuous_visible_pages()) if use_continuous_backpack() else BackpackRefresh.ALL
	var target := combined_pages.want(mask, now, _backpack_search_active())
	if target < 0: return
	combined_pages.claim(target, request_serial + 1)
	send_command({"kind":"inventory-page","page":target,"allBackpackPages":true,
		"ownerId":controlled_id,"combinedPageOnly":true})

func _touch_combined_action(value: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	var id := int(value.get("itemId", -1))
	var location: Variant = objects.get(id, {}).get("inventoryLocation")
	var source := -1
	if location is Dictionary and location.get("channel") == "R": source = int(location.y) / 6
	if pending.has(id): pending[id].source_page = source
	var operation := str(value.get("operation", "use"))
	var destination := int(value.get("y", 255))
	var explicit_cell := int(value.get("destinationId", controlled_id)) == controlled_id and destination >= 0 and destination < 36
	var placed := operation in ["move", "unequip", "pickup"] and explicit_cell
	combined_pages.touch(source, now, not placed and operation != "drop")
	if placed: combined_pages.touch(destination / 6, now, false)
	if operation == "merge":
		var target: Variant = objects.get(int(value.get("targetItemId", -1)), {}).get("inventoryLocation")
		if target is Dictionary and target.get("channel") == "R": combined_pages.touch(int(target.y) / 6, now, false)

func refresh() -> void:
	if is_instance_valid(alloy_inventory): return
	_refresh_rows()

func _refresh_rows() -> void:
	var owner_id := displayed_owner()
	if closed or not ui.wanted: return
	if retained_reopen_request >= 0: return
	if not rules_ready() or not objects.has(owner_id):
		record_open_wait(&"waiting-for-inventory-data")
		return
	if ui.native_icon_gate and not icon_tables_ready():
		record_open_wait(&"waiting-for-icon-tables")
		return
	var combined:=use_combined_backpack()
	var continuous := use_continuous_backpack()
	var icon_page_mask := int(ui.continuous_visible_pages()) if continuous else 63
	if combined!=asked_for_all_backpack_pages:
		ui.cancel_item_drag()
		request_backpack("inventory-page",combined)
	var refresh_started:=Time.get_ticks_usec() if detailed_timings else 0
	var actor: Dictionary = objects[owner_id]
	var drag: Dictionary=ui.active_item_drag()
	var dragged_id:=int(drag.get("entryId",-1))
	var previous_drag: Dictionary={}
	var store_open: bool=store.get("open",false)
	if dragged_id>=0 and int(drag.get("viewId",-1))==view_serial and not pending.has(dragged_id):
		var old_store: Dictionary=ui.state.get("store",{})
		if store_open==bool(old_store.get("open",false)) and (not store_open or store.get("generation")==old_store.get("generation")):
			previous_drag=views.get(dragged_id,{})
	var drag_entry:=-1
	var drag_disclosed:=false
	var carried_drag_row: Dictionary={}
	var sources: Array = []
	var bases: Array[Dictionary] = []
	var channels: Array=(["C","I","R","M"] if combined else ["I","R","C","M"])
	for channel in channels:
		for location in inventories.get(channel,{}).get("entries",[]):
			# As in the stock repository, page selection gates presentation.
			# The replicated item remains in objects for command validation.
			var off_page: bool=channel=="R" and not combined and floori(float(location.get("y",0))/6.0)!=page or channel=="C" and floori(float(location.get("y",0))/5.0)!=container_page
			var id:=int(location.id)
			if id==dragged_id: drag_disclosed=true
			if off_page and (id!=dragged_id or previous_drag.is_empty() or store_open): continue
			var object: Dictionary=objects.get(id,{})
			if object.get("replicationRemoved",false) or not object.get("item") is Dictionary: continue
			# A received equip can precede the R delete. Retain the native
			# repository information without drawing a second, usable copy.
			if channel == "R" and object.get("equipmentOwnerId") != null: continue
			var item: Dictionary=object.item; var base:=IconPlan.row(text_owner.tables,"baseitems",int(item.get("baseItem",-1)))
			if base.is_empty(): continue
			if id==dragged_id and not previous_drag.is_empty():
				var old_row: Dictionary=previous_drag.row
				var old_object: Dictionary=previous_drag.object
				var same_channel: bool=str(old_row.channel)==channel
				if channel=="C": same_channel=same_channel and int(ui.state.get("container",{}).get("serial",-1))==container_serial
				var same_cell: bool=int(old_row.get("x",0))==int(location.get("x",0)) and int(old_row.get("y",0))==int(location.get("y",0)) and int(old_row.get("slot",0))==int(location.get("slot",0))
				var same_item: bool=item==old_object.get("item") and object.get("inventoryLocation")==old_object.get("inventoryLocation")
				if same_channel and same_cell and same_item:
					drag_entry=id
					if off_page: carried_drag_row=old_row
			if off_page: continue
			sources.append([channel,location,item,object.get("inventoryLocation")])
			bases.append(base)
	# The transport clears the repository rows before asking for a page.
	# Only an already-held backpack item can use its unchanged canonical
	# location while that row is undisclosed.
	if not drag_disclosed and not previous_drag.is_empty() and drag.get("acrossRepositoryPages",false) and not store_open:
		var old_row: Dictionary=previous_drag.row
		var location: Variant=previous_drag.object.get("inventoryLocation")
		if old_row.channel=="R" and location is Dictionary and location.get("channel")=="R" and int(location.get("ownerId",-1))==owner_id and not valid_item(drag).is_empty():
			drag_entry=dragged_id
			carried_drag_row=old_row
	if not drag.is_empty() and drag_entry<0: ui.cancel_item_drag()
	var sources_ready_us: int=Time.get_ticks_usec() if detailed_timings else 0
	var appearance: Dictionary = actor.get("appearance", {})
	var gender := int(appearance.get("gender", 0))
	var title_source: Variant = actor.get("replicated", {}).get("name", appearance.get("name"))
	if title_source == null:
		var fallback: Dictionary = text_owner.objects.get(owner_id, {})
		title_source = fallback.get("replicated", {}).get("name",
			fallback.get("appearance", {}).get("name", fallback.get("item", {}).get("name", fallback.get("staticState", {}).get("name", {}))))
	var container_id := int(containers.get("C", INVALID))
	var container: Dictionary = objects.get(container_id, {})
	var container_title: Variant = container.get("item", {}).get("name", container.get("replicated", {}).get("name", {}))
	var container_page_count: Variant = inventories.get("C", {}).get("pageCount", 1)
	var store_page_count := int(inventories.get("M", {}).get("pageCount", 1)) if store.get("open", false) else 0
	var scene_source: Variant=[icons.binding_scope(),icons.catalog.source_store.get_instance_id()] if retained_item_icons else null
	var inventory_ui := ui as Inventory
	var equipment_access: Array = []
	if retained_item_icons and inventory_ui != null:
		equipment_access = [inventory_ui.creature_slots, inventory_ui.native_equipment != null and inventory_ui.native_equipment.layout_ready]
	var icon_context := [scene_source,text_owner.revision,gender]
	var reuse_icons: bool=combined and ui.has_combined_view() and combined_icon_context==icon_context
	var next := Cache.digest(var_to_bytes([generation, controlled_id, owner_id, page, combined, continuous, icon_page_mask, container_page, container_serial, sources,
		actor.get("inventoryStats", {}), actor.get("playerState", {}).get("combat", {}), actor.get("playerState", {}).get("abilities", {}),
		pending.keys(), store, store_page_count, scene_source, text_owner.revision, text_owner.named_ready, _text_context_key(),
		gender, title_source, container_id, container_title, container_page_count, carried_drag_row.get("entryId",-1), equipment_access]))
	var signature_ready_us: int=Time.get_ticks_usec() if detailed_timings else 0
	if next==signature and (not retained_item_icons or ui.scene_icon_sealed):
		if ui is Inventory and ui.backpack_reopen_pending:
			ui.retained_backpack = false
			ui.try_admit_scene_icons()
		if combined and not combined_icon_retries.is_empty(): retry_combined_icons(gender)
		return
	# Keep the current complete view while its replacement is waiting on known
	# jobs. Unsubmitted work must retry as queue capacity becomes available.
	if next==waiting_icon_signature:
		for key in waiting_icon_keys:
			if icons.pending.has(key):
				record_open_wait(&"waiting-for-icon-assets")
				if detailed_timings: stats.icon_wait_skips=int(stats.get("icon_wait_skips",0))+1
				return
	waiting_icon_signature=""
	waiting_icon_keys.clear()
	var rows: Array = []
	for index in sources.size():
		var source: Array = sources[index]
		var channel: String = source[0]
		var location: Dictionary = source[1]
		var item: Dictionary = source[2]
		var base := bases[index]
		var id := int(location.id)
		rows.append({"entryId":id,"itemId":id,"channel":channel,"slot":int(location.get("slot",0)),"x":int(location.get("x",0)),"y":int(location.get("y",0)),"width":IconPlan.number(base.get("InvSlotWidth"))&255,"height":IconPlan.number(base.get("InvSlotHeight"))&255,"slotMask":IconPlan.number(base.get("EquipableSlots"))&4294967295,"baseItem":int(item.get("baseItem",-1)),"maxStack":IconPlan.number(base.get("Stacking"))&65535,"stack":item.get("stackSize",item.get("field454",1)),"name":text_owner.resolve(item.get("name",{}),controlled_id),"tooltip":Tooltip.project(item,text_owner,controlled_id),"pending":pending.has(id),"price":store_price(item,channel=="M"),"canIdentify":not item.get("identified",true)})
	var rows_built_us: int = Time.get_ticks_usec() if detailed_timings else 0
	var rows_us := sources_ready_us - refresh_started + rows_built_us - signature_ready_us
	var ready_icons: Dictionary={}
	var offscreen_icon_keys: Dictionary={}
	var layout_rows := layout()
	var displayed_slots: Dictionary = {}
	# Ordinary containers replace the equipment panel. Keep authority rows,
	# but a delayed equipped model must not block the loot and backpack draw.
	var hide_equipped_icons := not equipment_access.is_empty() and not combined and container_id != INVALID
	if not equipment_access.is_empty() and not hide_equipped_icons:
		for entry: Dictionary in inventory_ui.equipment_layout(layout_rows):
			displayed_slots[int(entry.slot)] = true
	var waiting:=false
	var retry_entries: Array[int]=[]
	var attempted_icons:=0
	for row in rows:
		var id:=int(row.itemId)
		if continuous and row.channel == "R" and not (icon_page_mask & (1 << (int(row.y) / 6))):
			var previous: Dictionary = views.get(id, {})
			if reuse_icons and previous.get("object", {}).get("item") == objects[id].item:
				offscreen_icon_keys[id] = previous.get("icon_key", "")
			continue
		# Retain authority rows even when their layout has no item control.
		# One equipment control displays only the first occupant of its slot.
		if not equipment_access.is_empty():
			match str(row.channel):
				"I":
					if not displayed_slots.erase(int(row.slot)): continue
				"C":
					if container_id == INVALID: continue
				"M":
					if not store_open: continue
		var item: Dictionary=objects[id].item
		var key: String=""
		if reuse_icons:
			var previous: Dictionary=views.get(id,{})
			if previous.get("object",{}).get("item")==item:
				key=previous.get("icon_key","")
				if not icon_tracked(key): key=""
		if key.is_empty():
			attempted_icons+=1
			key=icons.request(item,text_owner.tables,gender)
		if key.is_empty():
			if ui.native_icon_gate:
				if icons.last_request_error=="Native asset queue is full":
					waiting=true
					retry_entries.append(id)
				elif not icons.last_request_error.is_empty(): notice_text="Item icon unavailable: "+icons.last_request_error; _show_notice(notice_text)
			continue
		if not (icons.bundles.has(key) if retained_item_icons else icons.textures.has(key)) and not icons.failed.has(key) and not icon_failures.has(key):
			waiting=true
			if icons.pending.has(key): waiting_icon_keys[key]=true
			else:
				retry_entries.append(id)
				continue
		ready_icons[id]=key
	var requests_done_us: int=Time.get_ticks_usec() if detailed_timings else 0
	if waiting and not combined:
		record_open_wait(&"waiting-for-icon-assets")
		if retry_entries.is_empty() and not waiting_icon_keys.is_empty(): waiting_icon_signature=next
		if detailed_timings and timing_rows.size()<512:
			timing_rows.append({"phase":"native-icon-wait","mono_us":requests_done_us,"page":page,"view":view_serial,"rows":rows.size(),"attempted_icons":attempted_icons,"ready_icons":ready_icons.size(),"asset_pending":icons.assets.pending.size(),"asset_running":icons.assets.running.size(),"icon_pending":icons.pending.size(),"rows_us":rows_us,"signature_us":signature_ready_us-sources_ready_us,"requests_us":requests_done_us-rows_built_us,"refresh_us":requests_done_us-refresh_started})
		return
	signature=next
	view_serial+=1
	views.clear()
	combined_icon_context=icon_context if combined else []
	for row in rows:
		var id:=int(row.entryId)
		views[id]={"object":objects[int(row.itemId)].duplicate(true),"row":row.duplicate(true),"icon_key":ready_icons.get(id,offscreen_icon_keys.get(id,""))}
	if not carried_drag_row.is_empty(): views[drag_entry]=previous_drag
	if retained_item_icons and is_instance_valid(ui.scene_host): ui.scene_host.begin_batch()
	ui.receive({"kind":"inventory-view","viewId":view_serial,"title":text_owner.name(title_source,owner_id),"page":page,"combinedBackpack":combined,"continuousBackpack":continuous,"items":rows,"dragEntry":drag_entry,"carriedDragRow":carried_drag_row,"store":store_view(),"layout":layout_rows,"summary":summary(actor),"armorClass":actor.get("playerState",{}).get("combat",{}).get("armorClass",actor.get("inventoryStats",{}).get("field8c")),"container":{"ownerId":container_id,"serial":container_serial,"title":text_owner.resolve(container_title,controlled_id),"page":container_page,"pageCount":container_page_count}})
	var scene_hosts: Array=ui.scene_icon_hosts() if retained_item_icons else []
	for host in scene_hosts:
		if host!=ui.scene_host: host.begin_batch()
	if detailed_timings and timing_rows.size()<512:
		var committed:=Time.get_ticks_usec()
		timing_rows.append({"phase":"native-row-controls-committed","mono_us":committed,"wall_ms":Time.get_unix_time_from_system()*1000.0,"data_received_us":data_received_us,"data_received_wall_ms":data_received_wall_ms,"data_to_controls_us":committed-data_received_us if data_received_us>0 else null,"refresh_us":committed-refresh_started,"rows_us":rows_us,"signature_us":signature_ready_us-sources_ready_us,"requests_us":requests_done_us-rows_built_us,"ui_receive_us":committed-requests_done_us,"attempted_icons":attempted_icons,"role":window_role,"owner":owner_id,"page":page,"view":view_serial,"wanted":ui.wanted,"visible":ui.is_visible_in_tree(),"frame_ready":frame_skin.layout_ready,"rows":rows.map(func(row):return {"id":row.itemId,"channel":row.channel,"slot":row.slot,"y":row.y}),"pixels_measured":false})
	stats.views+=1
	icon_bindings.clear()
	if not notice_text.is_empty(): _show_notice(notice_text)
	combined_icon_retries.clear()
	if combined:
		for entry in retry_entries:
			if ui.buttons.has(entry): combined_icon_retries.append(entry)
	if combined or not loot_icon_priority.is_empty(): update_loot_icon_priority(combined)
	var expected_scene_icons:=0
	for row in rows:
		if hide_equipped_icons and row.channel == "I": continue
		if (combined or retained_item_icons and inventory_ui != null) and not ui.buttons.has(int(row.entryId)): continue
		var key: String=str(ready_icons.get(int(row.entryId),""))
		# Ordinary views have already waited for pending assets above. An
		# unavailable model can use its slot's text, without turning a failed
		# asset into a missing binding that hides every healthy icon.
		if retained_item_icons and inventory_ui != null and not combined and (key.is_empty() or icons.failed.has(key) or icon_failures.has(key)):
			ui.buttons[int(row.entryId)].caption.show()
			continue
		if retained_item_icons and (not combined or icons.bundles.has(key)): expected_scene_icons+=1
		bind_item_icon(int(row.entryId),key)
	if retained_item_icons:
		ui.seal_scene_icon_view(expected_scene_icons)
		for host in scene_hosts: host.end_batch()
		if ui is Control and not ui.visible and is_instance_valid(ui.scene_host) and not ui.scene_host.presentation_ready():
			record_presentation(&"icon-draw-queued")
	if detailed_timings and timing_rows.size()<512:
		timing_rows.append({"phase":"native-icon-bindings-committed","mono_us":Time.get_ticks_usec(),"page":page,"view":view_serial,"bound_icons":expected_scene_icons if retained_item_icons else ready_icons.size(),"host_revision":ui.scene_host.revision if retained_item_icons and is_instance_valid(ui.scene_host) else null})

func icon_tracked(key: String) -> bool:
	return (icons.bundles.has(key) if retained_item_icons else icons.textures.has(key)) or icons.pending.has(key) or icons.failed.has(key) or icon_failures.has(key)

func bind_item_icon(entry: int,key: String) -> void:
	if key.is_empty(): return
	if not icon_bindings.has(key): icon_bindings[key]=[]
	icon_bindings[key].append({"view":view_serial,"entry":entry})
	if retained_item_icons:
		if icons.bundles.has(key) and ui.install_scene_icon(view_serial,entry,key,icons.bundles[key]): stats.icons_bound+=1
	elif icons.textures.has(key):
		ui.install_native_icon(view_serial,entry,icons.textures[key]); stats.icons_bound+=1

func retry_combined_icons(gender: int) -> void:
	var assets=icons.assets
	var admitted_loot:=false
	while not combined_icon_retries.is_empty() and assets.pending.size()+assets.running.size()<assets.maximum_pending:
		var entry: int=combined_icon_retries.front()
		var item: Dictionary=views[entry].object.item
		var key: String=icons.request(item,text_owner.tables,gender)
		if key.is_empty() and icons.last_request_error=="Native asset queue is full" or not key.is_empty() and not icon_tracked(key): break
		combined_icon_retries.pop_front()
		if key.is_empty():
			if not icons.last_request_error.is_empty():
				notice_text="Item icon unavailable: "+icons.last_request_error
				_show_notice(notice_text)
			continue
		views[entry].icon_key=key
		bind_item_icon(entry,key)
		admitted_loot=admitted_loot or views[entry].row.channel=="C"
	if admitted_loot: update_loot_icon_priority(true)

func update_loot_icon_priority(combined: bool) -> void:
	var keys: Dictionary={}
	if combined:
		for entry in inventories.get("C",{}).get("entries",[]):
			var key: String=views.get(int(entry.id),{}).get("icon_key","")
			if icons.pending.has(key): keys[key]=true
	if loot_icon_priority!=keys:
		loot_icon_priority=keys
		icons.prioritize_item_icons(keys)
func icon_ready(key: String,texture: Texture2D,error: String) -> void:
	if closed: return
	if not error.is_empty(): icon_failures[key]=error; notice_text="Item icon unavailable: "+error; _show_notice(notice_text); return
	for row in icon_bindings.get(key,[]):
		if ui.install_native_icon(int(row.view),int(row.entry),texture): stats.icons_bound+=1
func scene_icon_ready(key: String,bundle: Dictionary,error: String) -> void:
	if closed: return
	if not error.is_empty():
		icon_failures[key]=error; notice_text="Item icon unavailable: "+error; _show_notice(notice_text); return
	for row in icon_bindings.get(key,[]):
		if ui.install_scene_icon(int(row.view),int(row.entry),key,bundle): stats.icons_bound+=1
func _action_cell(id: int) -> Dictionary:
	var object: Dictionary = objects.get(id, {})
	var raw: Variant = object.get("inventoryLocation")
	if not raw is Dictionary: return {}
	if raw.get("channel")=="M" and alloy_session:
		var stock: Dictionary=object.get("item",{})
		if not stock.has("cost") or not object.has("inventoryAdmission"): return {}
		return {"channel":"M","x":raw.x,"y":raw.y,"inventoryAdmission":object.inventoryAdmission,
			"stack":int(stock.get("stackSize",stock.get("field454",1))),"cost":int(stock.cost)}
	if raw.get("channel") not in ["R","C","I"]: return {}
	var cell := {"channel":raw.channel, "ownerId":raw.get("ownerId", INVALID)}
	if raw.channel == "I": cell.slot = raw.get("slot", -1)
	else:
		cell.x = raw.get("x", -1)
		cell.y = raw.get("y", -1)
	var item: Dictionary = object.get("item", {})
	cell.stack = int(item.get("stackSize", item.get("field454", 1)))
	if alloy_session and object.has("inventoryAdmission"): cell.inventoryAdmission = object.inventoryAdmission
	if raw.channel == "C": cell.receipt = inventories.get("C", {}).get("receipt", -1)
	return cell

func send_command(value: Dictionary) -> void:
	# Confirmation, radial commands and CX drops share the same pending item.
	# A positioned CX purchase already has its server coordinates from StoreCell.
	var transaction: bool = value.get("kind") == "native-store" and value.get("operation") in ["buy", "sell", "identify"]
	if transaction:
		if pending.has(int(value.itemId)): return
		if alloy_session:
			if not store.get("open", false) or value.storeGeneration != store.generation: return
			value.sourceCell = _action_cell(int(value.itemId))
			if value.sourceCell.get("inventoryAdmission") == null: return
			if value.operation == "buy":
				if value.sourceCell.channel != "M": return
			elif value.sourceCell.channel not in ["R", "I"]: return
			if value.operation == "identify": value.identifyPrice = int(store.get("identifyPrice", -1))
	if window_role == "primary" and value.get("kind") in ["item-action", "item-use"]:
		var source := _action_cell(int(value.get("itemId", -1)))
		if not source.is_empty(): value.sourceCell = source
		if value.has("targetItemId"): value.targetCell = _action_cell(int(value.targetItemId))
		if value.has("destinationId") and int(value.destinationId) == int(containers.get("C", INVALID)) and int(value.destinationId) != INVALID:
			value.destinationReceipt = inventories.get("C", {}).get("receipt", -1)
	if combined_pages != null and value.get("kind") in ["item-use", "item-action"]:
		_touch_combined_action(value)
	if window_role=="alternate":
		if value.get("kind","") not in ["inventory-open","inventory-close","inventory-page"]:stats["unported_alternate_commands"]=int(stats.get("unported_alternate_commands",0))+1;return
		value.merge({"inventoryRole":"alternate","ownerId":displayed_owner(),"windowSerial":window_serial,"inventoryReceipt":window_receipt},true)
	request_serial += 1
	value.requestId = request_serial
	if transaction:
		pending[int(value.itemId)] = {"at":Time.get_ticks_msec(), "operation":"store-" + str(value.operation), "request_id":request_serial}
		signature = ""
	if value.kind == "item-action" and pending.has(int(value.itemId)):
		var action: Dictionary = pending[int(value.itemId)]
		action.request_id = request_serial
		var cell: Dictionary = value.get("sourceCell", {})
		# The server can accept a transfer before it publishes the changed
		# repository row. Keep the old source disabled until both arrive.
		if not cell.is_empty() and (action.operation == "drop" or
				action.operation == "move" and (value.get("destinationId", controlled_id) != cell.ownerId or
				value.get("y", 255) != 255 and (value.y != cell.y or value.get("x", 255) != cell.x))):
			action.departing = cell
	if is_instance_valid(alloy_inventory) and not pending.is_empty(): set_process(true)
	stats.commands += 1
	request.emit(value)
func _disclosed_item(id: int) -> Dictionary:
	var source: Dictionary=objects.get(id,{})
	var location: Variant=source.get("inventoryLocation")
	if source.get("replicationRemoved",false) or int(source.get("objectType",-1))!=6 or not source.get("item") is Dictionary or not location is Dictionary: return {}
	if source.get("inventoryLocationStatus")=="last-disclosed": return {}
	var channel:=str(location.get("channel",""))
	if channel=="M":
		if not store.get("open",false) or not source.has("inventoryAdmission"): return {}
	else:
		if channel not in ["R","I","C"] or channel=="R" and source.get("equipmentOwnerId")!=null: return {}
		var possessor:=active_container_id() if channel=="C" else controlled_id
		if possessor==INVALID or location.get("ownerId")!=possessor: return {}
	for cell in inventories.get(channel,{}).get("entries",[]):
		if int(cell.id)!=id: continue
		if channel=="I":
			if cell.get("slot")!=location.get("slot"): continue
		elif cell.get("x")!=location.get("x") or cell.get("y")!=location.get("y"): continue
		var item: Dictionary=source.item
		var base:=IconPlan.row(text_owner.tables,"baseitems",int(item.get("baseItem",-1)))
		if base.is_empty(): return {}
		return {"entryId":id,"itemId":id,"channel":channel,"slot":int(cell.get("slot",0)),
			"x":int(cell.get("x",0)),"y":int(cell.get("y",0)),
			"width":IconPlan.number(base.get("InvSlotWidth"))&255,"height":IconPlan.number(base.get("InvSlotHeight"))&255,
			"slotMask":IconPlan.number(base.get("EquipableSlots"))&4294967295,
			"stack":item.get("stackSize",item.get("field454",1)),
			"name":text_owner.resolve(item.get("name",{}),controlled_id),"pending":pending.has(id),
			"price":store_price(item,channel=="M")}
	return {}

func valid_item(message: Dictionary) -> Dictionary:
	var id:=int(message.get("entryId",-1))
	if is_instance_valid(alloy_inventory):
		if closed or not ui.wanted or int(message.get("viewId",-1))!=view_serial or displayed_owner()!=controlled_id: return {}
		return _disclosed_item(id)
	if not ui.wanted or ui is Inventory and ui.backpack_reopen_pending or int(message.get("viewId",-1))!=view_serial or not views.has(id) or not objects.has(id): stats.stale_input+=1; return {}
	var previous: Dictionary=views[id].object; var current: Dictionary=objects[id]
	if current.get("replicationRemoved",false) or previous.get("item")!=current.get("item") or previous.get("inventoryLocation")!=current.get("inventoryLocation"): stats.stale_input+=1; return {}
	if views[id].row.get("channel", "") == "R" and current.get("equipmentOwnerId") != null: return {}
	if views[id].row.get("channel", "") == "C" and ui is Inventory:
		if int(ui.state.get("container", {}).get("serial", -1)) != container_serial: return {}
	# The last canonical object can survive a repository clear. A retained
	# icon is actionable only if its exact cell still belongs to this item.
	if asked_for_all_backpack_pages and views[id].row.get("channel", "") == "R":
		if combined_open_request >= 0: return {}
		var location: Variant = current.get("inventoryLocation")
		if not location is Dictionary or location.get("channel") != "R" or int(location.get("ownerId", -1)) != controlled_id: return {}
		for cell in inventories.get("R", {}).get("entries", []):
			if int(cell.id) == id and int(cell.x) == int(location.x) and int(cell.y) == int(location.y):
				return views[id].row
		return {}
	return views[id].row
func input_request(message: Dictionary) -> void:
	if closed or controlled_id<0: return
	if is_instance_valid(alloy_inventory) and message.kind not in ["inventory-action","inventory-store"]: return
	if ui is Inventory and ui.backpack_reopen_pending and str(message.kind) not in ["inventory-open", "inventory-close"]: return
	if window_role=="alternate" and str(message.kind) not in ["inventory-open","inventory-close","inventory-page"]:
		stats["unported_alternate_commands"]=int(stats.get("unported_alternate_commands",0))+1;return
	match str(message.kind):
		"inventory-open":
			var combined:=use_combined_backpack()
			backpack_search_restore_pending = false
			retained_reopen_request = -1
			if combined and ui.has_combined_view():
				ui.show(); ui.move_to_front()
				if is_instance_valid(ui.loot_window) and ui.loot_window.floating: signature=""
			else:
				if not combined and window_role == "primary" and not store.get("open", false) \
					and int(containers.get("C", INVALID)) == INVALID and int(ui.state.get("page", -1)) == page \
					and ui.show_retained_backpack():
					retained_reopen_request = request_serial + 1
				else:
					signature = ""
					ui.discard_retained_backpack()
			request_backpack("inventory-open", combined, retained_reopen_request >= 0)
		"inventory-close":
			feedback_page_due = -1
			combined_open_request = -1
			combined_pages = null
			_stop_take_all()
			take_all_status = ""
			retained_reopen_request = -1
			_reset_backpack_search()
			asked_for_all_backpack_pages=false
			gold.cancel()
			if store.get("open",false): send_command({"kind":"native-store","operation":"close","storeGeneration":int(store.generation)})
			item_context.cancel(); stack_dialog.cancel()
			if not ui.has_combined_view():
				pending.clear()
				if not ui.retained_backpack:
					views.clear(); icon_bindings.clear()
			send_command({"kind":"inventory-close"})
		"inventory-page":
			if int(message.viewId)!=view_serial or int(message.page)<0 or int(message.page)>5: stats.stale_input+=1; return
			var drag: Dictionary=ui.active_item_drag()
			if not drag.is_empty() and int(message.page)!=page:
				drag.acrossRepositoryPages=true
			page=int(message.page); signature=""
			prewarm_dirty=true
			var command := {"kind":"inventory-page","page":page}
			if backpack_search_enabled and not store.get("open", false): command.retainBackpackRows = true
			send_command(command)
		"inventory-take-all":
			if int(message.get("containerSerial", -1)) == container_serial and int(message.get("targetId", INVALID)) == active_container_id():
				_toggle_take_all()
		"inventory-container":
			if int(message.viewId)!=view_serial or str(message.operation) not in ["close","previous","next"]: stats.stale_input+=1; return
			var container_id:=int(containers.get("C",INVALID))
			if container_id==INVALID or container_id!=int(ui.state.get("container",{}).get("ownerId",INVALID)): return
			_stop_take_all("Container selection changed.")
			if message.operation!="close": _advance_container_page(str(message.operation))
			send_command({"kind":"inventory-container","operation":message.operation,"targetId":container_id})
		"inventory-action","inventory-activate":
			if take_all_scope.is_empty() or str(message.get("operation", "")) == "examine": item_action(message)
		"inventory-store": store_command(message)
func _show_notice(value: String) -> void:
	if is_instance_valid(ui.notice): ui.notice.text=value

func item_action(message: Dictionary) -> void:
	var row:=valid_item(message)
	if row.is_empty(): _show_notice("That inventory selection is stale."); return
	var id:=int(row.itemId); var operation:=str(message.get("operation","activate"))
	notice_text=""
	if operation=="power": ability_requested.emit(id); return
	if operation=="examine":
		var request_item := {"kind":"examine","targetId":id}
		if alloy_session and row.channel == "M":
			request_item.merchantAdmission = objects[id].inventoryAdmission
		elif alloy_session:
			# Keep the cell selected by CX through the local command queue.
			request_item.sourceCell = _action_cell(id)
			request_item.actorId = controlled_id
			request_item.actorLifetime = objects.get(controlled_id, {}).get("clientKnownLifetime")
		send_command(request_item)
		return
	if pending.has(id): return
	if operation=="open": _send_item_use(id,row); return
	if operation == "merge":
		if not use_continuous_backpack(): return
		var target := valid_item({"entryId": message.get("targetEntryId", -1), "viewId": message.viewId})
		if target.is_empty() or pending.has(int(target.itemId)) or not Inventory.stack_merge_available(row, target): return
		pending[id] = {"at": Time.get_ticks_msec(), "operation": operation, "previous_stack": int(row.stack)}
		signature = ""
		send_command({"kind": "item-action", "itemId": id, "operation": operation, "targetItemId": int(target.itemId), "allBackpackPages": true})
		return
	if operation in ["split","learn"]:
		var parent_owned: bool=int(objects.get(int(containers.get("C",INVALID)),{}).get("inventoryLocation",{}).get("ownerId",-1))==controlled_id
		if row.channel not in ["R","I"] and not (operation=="split" and row.channel=="C" and parent_owned) or operation=="split" and (int(message.get("amount",0))<=0 or int(message.amount)>mini(65535,int(row.stack))): return
		pending[id]={"at":Time.get_ticks_msec(),"operation":operation,"previous_stack":int(row.stack)}; signature=""
		var request:={"kind":"item-action","itemId":id,"operation":operation}
		if use_combined_backpack() and row.channel == "R": request.allBackpackPages = true
		if operation=="split": request.amount=int(message.amount)
		send_command(request); return
	if operation=="pickup" and row.channel=="C": operation="move"; message.destination="backpack"
	if operation=="activate":
		var base:=IconPlan.row(text_owner.tables,"baseitems",int(objects[id].item.baseItem))
		if row.channel=="C": operation="move"; message.destination="backpack"
		elif IconPlan.number(base.get("Container"))!=0: _send_item_use(id,row); return
		elif int(row.slotMask)!=0: operation="toggle"
		else: ability_requested.emit(id); return
	if operation not in ["equip","unequip","toggle","move","drop"]: return
	var value:={"kind":"item-action","itemId":id,"operation":operation}
	if use_combined_backpack(): value.allBackpackPages=true
	if operation=="equip":
		var slot:=int(message.get("slot",0))
		if slot<=0 or slot&(slot-1) or (int(row.slotMask)&slot)==0: _show_notice("That slot does not accept this item."); return
		value.slot=slot
		if row.channel=="C":
			pending[id]={"at":Time.get_ticks_msec(),"operation":"equip-pickup","slot":slot}; signature=""; send_command({"kind":"item-action","itemId":id,"operation":"pickup"}); return
	if message.has("destination"):
		if str(message.destination) not in ["container","backpack"]: return
		value.destinationId=int(containers.get("C",INVALID)) if message.destination=="container" else controlled_id
		if value.destinationId==INVALID: return
	for field in ["x","y"]:
		if message.has(field): value[field]=int(message[field])
	if operation == "move" and row.channel == "C" and int(value.get("destinationId", controlled_id)) == controlled_id:
		var receipt := int(inventories.get("C", {}).get("receipt", -1))
		if receipt > 0: value.containerReceipt = receipt
	_queue_item_action(id, value)
func _send_item_use(id: int, row: Dictionary) -> void:
	var command := {"kind":"item-use","itemId":id}
	if use_combined_backpack() and row.channel == "R":
		# Display rows can have a page-relative Y. Bind the queued action to
		# the authoritative absolute repository cell checked by valid_item.
		var location: Variant = objects.get(id,{}).get("inventoryLocation")
		if not location is Dictionary or location.get("channel") != "R" or location.get("ownerId") != controlled_id: return
		command.allBackpackPages = true
		command.backpackCell = {"ownerId":controlled_id,"x":location.x,"y":location.y}
	send_command(command)

func _queue_item_action(id: int, value: Dictionary) -> void:
	pending[id] = {"at":Time.get_ticks_msec(), "operation":value.operation}
	signature = ""
	send_command(value)
func item_menu(id: int,point: Vector2,radial_flags: int=-1) -> void:
	item_context.open_inventory(id,point,false,radial_flags)
func blocks_pointer(point: Vector2) -> bool:
	if is_instance_valid(alloy_inventory):
		var hit: bool=alloy_inventory.blocks_pointer(point)
		if hit or window_role=="alternate": return hit
		if store_skin.blocks_pointer(point): return true
	elif gold.blocks_pointer(point): return true
	return stack_dialog.blocks_pointer(point) or item_context.blocks_pointer(point) or ui.blocks_pointer(point)
func receive(message: Dictionary) -> void:
	# Powers are dispatched by the targeting system, outside item_action.
	# Refresh on dispatch without interpreting it as a successful use.
	if message.kind == "native-action-result" and message.get("action") == "native-item-ability":
		if combined_pages != null and ui.wanted and message.get("accepted", false) and message.has("itemId"):
			_touch_combined_action({"itemId":message.itemId})
		return
	if message.kind == "inventory-command-result" and combined_pages != null and combined_pages.release(int(message.get("requestId", -1))):
		if not bool(message.get("accepted", false)):
			notice_text = str(message.get("reason", "Inventory page request was rejected."))
			_show_notice(notice_text)
			stats.rejected_results += 1
		return
	if take_all_unconfirmed >= 0 and message.kind == "inventory-result" and not bool(message.get("alternate", false)) \
			and message.get("operation", "") == "move" and int(message.get("itemId", -1)) == take_all_unconfirmed:
		if bool(message.get("success", false)):
			take_all_unconfirmed_succeeded = true
			_settle_unconfirmed_take_all_item()
		else:
			_clear_unconfirmed_take_all_item()
	if take_all_enabled or take_all_request >= 0:
		if _receive_take_all_result(message): return
	if message.kind == "inventory-command-result" and backpack_search_request >= 0 and int(message.get("requestId", -1)) == backpack_search_request:
		backpack_search_request = -1
		if message.get("backpackSearchRestoreDeferred", false):
			backpack_search_restore_pending = true
		if backpack_search_request_scope == backpack_search_scope and message.has("backpackSearchObserved"):
			var requested_page := backpack_search_request_page
			var observed := bool(message.backpackSearchObserved)
			backpack_search_pages[requested_page] = observed or bool(backpack_search_pages.get(requested_page, false))
			if _backpack_search_active(): _publish_backpack_search()
		elif backpack_search_request_scope == backpack_search_scope:
			# A refusal or a probe skipped by the transport during an inventory
			# transition discloses no names. Do not repeat it in this scope.
			backpack_search_pages[backpack_search_request_page] = false
			if _backpack_search_active(): _publish_backpack_search()
		return
	if message.kind == "inventory-command-result" and retained_reopen_request >= 0 \
		and int(message.get("requestId", -1)) == retained_reopen_request:
		retained_reopen_request = -1
		if bool(message.get("accepted", false)):
			refresh()
			return
		ui.present_received(false)
	if message.kind=="inventory-ack" and message.get("operation","")=="learn":
		if not bool(message.get("alternate",false)):
			if pending.get(int(message.itemId),{}).get("operation","")=="learn": pending.erase(int(message.itemId)); signature=""
			stats.learn_acks=int(stats.get("learn_acks",0))+1
		return
	if message.kind=="examine" and message.get("type","")=="item":
		_remember_comparison_examine(message)
		var id:=int(message.get("targetId",-1))
		if pending.get(id,{}).get("operation","")=="store-identify": pending.erase(id); signature=""
	if message.kind=="store-transaction":
		# The server only supplies an item ID and the new store balance.
		var id := int(message.itemId)
		if not alloy_session or str(pending.get(id, {}).get("operation", "")).begins_with("store-"):
			pending.erase(id)
			signature = ""
		return
	if message.kind=="store-close" or message.kind=="native-action-result" and message.get("action","")=="native-store" and not message.get("accepted",false):
		for id in pending.keys():
			var action: Dictionary = pending[id]
			if not str(action.operation).begins_with("store-"): continue
			if alloy_session and message.kind == "native-action-result":
				if message.get("requestId") != action.get("request_id") or message.get("itemId", id) != id: continue
			pending.erase(id)
		signature=""; return
	if message.kind=="inventory-result" and not bool(message.get("alternate",false)):
		var id := int(message.itemId)
		var action: Dictionary = pending.get(id, {})
		var operation := str(message.get("operation", ""))
		var expected := str(action.get("operation", ""))
		if expected == "equip-pickup": expected = "pickup"
		if not expected.is_empty() and not operation.is_empty() and expected != operation \
				and not (expected == "toggle" and operation in ["equip", "unequip"]): return
		if bool(message.success):
			if action.get("operation") == "equip-pickup": return
			if action.has("departing") and not _source_departed(id, action.departing):
				action.accepted = true
				return
		pending.erase(id)
		signature = ""
		if not bool(message.success): stats.rejected_results+=1; notice_text="The server rejected that item action."; _show_notice(notice_text)
	elif message.kind=="inventory-command-result" and not bool(message.accepted):
		record_presentation(&"request-rejected")
		# A rejected selection or panel request cannot acknowledge other
		# in-flight transfers. Request IDs also separate retries of one item.
		var rejected := int(message.get("requestId", -1))
		for id in pending.keys():
			if rejected >= 0 and int(pending[id].get("request_id", -1)) == rejected:
				pending.erase(id)
				signature = ""
				break
		notice_text = str(message.get("reason", "Inventory request was rejected."))
		_show_notice(notice_text)
		stats.rejected_results += 1
func snapshot() -> Dictionary:
	if is_instance_valid(alloy_inventory):
		var current:=stats.duplicate(true)
		current.merge({"owner":displayed_owner(), "role":window_role, "wanted":ui.wanted,
			"serial":window_serial, "receipt":window_receipt, "view":alloy_inventory.view,
			"open":alloy_inventory.opened, "pending":pending.size(), "scope":"CX inventory"})
		return current
	stats.item_context=item_context.snapshot(); stats.stack_dialog=stack_dialog.snapshot()
	if detailed_timings:stats.timings=timing_rows.duplicate(true)
	var icon_state: Dictionary={"backend":"retained","prepared":icons.bundles.size(),"pending":icons.pending.size(),"failed":icons.failed.size(),"host_slots":ui.scene_host.slots.size() if is_instance_valid(ui.scene_host) else 0,"host_ready":ui.scene_host.presentation_ready() if is_instance_valid(ui.scene_host) else false,"host_failure":str(ui.scene_icon_failure)} if retained_item_icons else icons.snapshot()
	var state:=stats.duplicate(true)
	state.merge({"wanted":ui.wanted,"view":view_serial,"items":views.size(),"pending":pending.size(),"icons":icon_state,"equipment_skin":equipment_skin.snapshot(),"frame_skin":frame_skin.snapshot(),"store_skin":store_skin.snapshot(),"gold":gold.snapshot(),"scope":"Native inventory/equipment/container presentation and server-owned item requests. Store presentation and item powers route through the native gameplay desktop; full UI migration remains incomplete."})
	state.presentation = {
		"visible": ui.visible,
		"visible_in_tree": ui.is_visible_in_tree(),
		"viewport_rect": str(ui.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, ui.size)),
		"stock_positioned": ui.stock_window_position,
		"combined": ui.has_combined_view(),
		"icon_view_sealed": ui.scene_icon_sealed,
		"retained_backpack": ui.retained_backpack,
		"reopening": ui.backpack_reopen_pending,
		"history": presentation_history.duplicate(true),
	}
	return state
func close() -> void:
	if closed: return
	if is_instance_valid(alloy_inventory): alloy_inventory.close()
	closed=true
	for service in [item_tooltips,item_context,stack_dialog,store_skin,gold,icons,frame_skin,equipment_skin]:
		if is_instance_valid(service): service.close()
	ui.reset()
	if window_role=="alternate": objects={}
	else: objects.clear()
	inventories.clear(); containers.clear(); views.clear(); pending.clear(); icon_bindings.clear(); comparison_examines.clear()
func _exit_tree() -> void: close()
