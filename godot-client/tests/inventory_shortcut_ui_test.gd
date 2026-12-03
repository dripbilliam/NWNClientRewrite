extends SceneTree
const Inventory = preload("res://systems/server_inventory.gd")
const NativeInventory = preload("res://systems/native_inventory.gd")
const Quickbar = preload("res://systems/server_quickbar.gd")
const WindowLayers = preload("res://systems/native_window_layers.gd")
const Settings = preload("res://systems/native_render_settings.gd")
const LootPlacement=preload("res://systems/native_data/client_options_layout.gd").LootPlacement
const ItemIcons=preload("res://systems/native_item_icons.gd")
class DragTestText extends RefCounted:
	var tables: Dictionary={"baseitems":{"orderedRows":[{"InvSlotWidth":1,"InvSlotHeight":3,"EquipableSlots":16}]},"encumbrance":{},"capart":{},"parts_robe":{},"cloakmodel":{},"iprp_spells":{}}
	var objects: Dictionary={}
	var revision:=0
	var named_ready:=true
	func raw(value: Variant,_actor: int=0) -> String: return str(value.get("text","")) if value is Dictionary else str(value)
	func resolve(value: Variant,actor: int) -> String: return raw(value,actor)
	func name(value: Variant,actor: int) -> String: return raw(value,actor)
class DragTestIcons extends RefCounted:
	var requests:=0
	var key:=""
	var pending: Dictionary={}
	var textures: Dictionary={}
	var failed: Dictionary={}
	var last_request_error:=""
	var assets: Dictionary={"pending":[],"running":[],"maximum_pending":1}
	var priority_keys: Dictionary={}
	func prioritize_item_icons(keys: Dictionary) -> void: priority_keys=keys
	func request(item: Dictionary,_tables: Dictionary,_gender: int) -> String:
		requests+=1
		if item.has("fixture_icon"):
			last_request_error=""
			var own_key:=str(item.fixture_icon)
			if textures.has(own_key) or pending.has(own_key): return own_key
			if assets.pending.size()>=int(assets.maximum_pending):
				last_request_error="Native asset queue is full"
				return ""
			pending[own_key]=true
			return own_key
		return key
class LootTestIconSource extends Node:
	var pool:=RefCounted.new()
var checks := 0
var failures: Array = []
var surface: SubViewport
func _initialize() -> void: call_deferred("run")
func check(ok: bool, name: String) -> void:
	checks += 1
	if not ok: failures.append(name)
func motion(point: Vector2, relative: Vector2, held: bool) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point; event.global_position = point; event.relative = relative
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	surface.push_input(event, true)
	await process_frame
func mouse(point: Vector2, pressed: bool, button: MouseButton=MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.position = point; event.global_position = point; event.button_index = button
	event.pressed = pressed; event.button_mask = (MOUSE_BUTTON_MASK_LEFT if button==MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if pressed else 0
	surface.push_input(event, true)
	await process_frame

func check_click_pickup(panel, native, commands: Array, output: String, entry: int) -> void:
	var settings:=Settings.new()
	surface.add_child(settings)
	settings.setup(output+".cfg","")
	var toggles:=settings.find_children("*","CheckBox",true,false).filter(func(node):return node.text=="Click to pick up and place inventory items")
	check(toggles.size()==1 and not settings.inventory_click_pickup,"The native Interface option exists and defaults to regular drag and drop")
	if toggles.is_empty(): return
	settings.inventory_click_pickup_changed.connect(func(enabled):panel.click_pickup=enabled)
	toggles[0].button_pressed=true
	var reopened:=Settings.new()
	surface.add_child(reopened)
	reopened.setup(output+".cfg","")
	check(panel.click_pickup and reopened.inventory_click_pickup,"Enabling the option applies immediately and survives reopening settings")
	var source: Vector2=panel.buttons[entry].get_global_rect().get_center()
	var before:=commands.size()
	await motion(source,Vector2.ZERO,false)
	await mouse(source,true)
	var drag_offset:=Vector2(14,-14)
	await motion(source+drag_offset,drag_offset,true)
	var ordinary_drag: Dictionary=panel.active_item_drag()
	check(not ordinary_drag.is_empty() and not ordinary_drag.get("clickPickup",false),"Moving the mouse with the button held still starts a regular drag in the new mode")
	await mouse(source+drag_offset,true,MOUSE_BUTTON_RIGHT)
	await mouse(source+drag_offset,false,MOUSE_BUTTON_RIGHT)
	await mouse(source+drag_offset,false)
	check(not surface.gui_is_dragging() and commands.size()==before,"Right-click cancels a regular drag without sending an action")
	await motion(source,-drag_offset,false)
	await mouse(source,true)
	check(not surface.gui_is_dragging(),"A click picks up the item only after release, so manual dragging still has priority")
	await mouse(source,false)
	var drag: Dictionary=panel.active_item_drag()
	check(drag.get("clickPickup",false) and drag.get("entryId",-1)==entry and drag.get("grabCell")==Vector2i(0,1) and commands.size()==before,"One click holds the item at its grabbed cell without sending a server action")
	var tab: Vector2=panel.pages[1].get_global_rect().get_center()
	await motion(tab,tab-source,false)
	await create_timer(0.4).timeout
	check(commands.size()==before and int(panel.state.page)==0,"Hovering alone leaves the tab unchanged for an item held by clicking")
	await mouse(tab,true)
	native.refresh()
	await mouse(tab,false)
	check(surface.gui_is_dragging() and commands.size()==before+1 and commands.back().kind=="inventory-page" and int(panel.state.page)==1 and not panel.buttons.has(entry),"Clicking another tab clears the old rows and preserves the picked-up item")
	await mouse(tab,true)
	await mouse(tab,false)
	check(surface.gui_is_dragging() and commands.size()==before+1,"Clicking the active tab does not release the item or request another page")
	var target: Vector2=panel.repository.get_global_transform()*Vector2(220,180)
	await motion(target,target-tab,false)
	await mouse(target,true)
	check(surface.gui_is_dragging() and commands.size()==before+1,"Placing an item consumes mouse-down without sending an action yet")
	await mouse(target,false)
	check(not surface.gui_is_dragging() and commands.size()==before+2 and commands.back().kind=="item-action" and commands.back().itemId==entry and commands.back().x==5 and commands.back().y==9,"The next click places the original item on the selected tab using its exact footprint")
	native.pending.clear()
	native.page=0
	native.update_inventory({"inventories":[["R",{"entries":[{"id":entry,"x":0,"y":1}]}]]})
	native.refresh()
	await process_frame
	source=panel.buttons[entry].get_global_rect().get_center()
	await motion(source,source-target,false)
	await mouse(source,true)
	await mouse(source,false)
	var escape:=InputEventKey.new()
	escape.keycode=KEY_ESCAPE
	escape.pressed=true
	surface.push_input(escape,true)
	await process_frame
	check(not surface.gui_is_dragging() and commands.size()==before+2,"Escape cancels a clicked pickup without sending a transfer")
	await mouse(source,true)
	await mouse(source,false)
	await mouse(source,true,MOUSE_BUTTON_RIGHT)
	await mouse(source,false,MOUSE_BUTTON_RIGHT)
	check(not surface.gui_is_dragging() and commands.size()==before+2,"Right-click cancels a clicked pickup without opening the item menu or sending a transfer")
	await mouse(source,true)
	await mouse(source,false)
	toggles[0].button_pressed=false
	check(not surface.gui_is_dragging() and not panel.click_pickup,"Disabling the option cancels the held item and restores regular interaction")
	settings.free()
	reopened.free()

func check_backpack_overview(panel, native, commands: Array, output: String, entry: int) -> void:
	var arguments:=OS.get_cmdline_user_args()
	if not arguments.has("--combined-backpack=on") and not arguments.has("--combined-backpack"):
		check_hidden_backpack_options(panel,native,commands,output)
		return
	var settings:=Settings.new()
	surface.add_child(settings)
	settings.setup(output+".backpack.cfg","")
	var enhancements := settings.sections.get_node_or_null("Enhancements")
	check(enhancements!=null and enhancements.get_parent()==settings.sections,"Enhancements is a Client Options section")
	if enhancements==null: return
	var toggle: CheckBox=enhancements.get_child(1)
	check(not toggle.button_pressed and not settings.combined_backpack,"The combined backpack starts disabled")
	var loot_choice: OptionButton=enhancements.get_child(2).get_child(1)
	check(loot_choice.disabled and loot_choice.item_count==3 and loot_choice.selected==LootPlacement.DOCKED,"The loot suboption lists three layouts and defaults to Docked")
	settings.combined_backpack_changed.connect(func(enabled):panel.combined_backpack=enabled)
	settings.loot_placement_changed.connect(func(placement):panel.loot_placement=placement)
	toggle.button_pressed=true
	check(not loot_choice.disabled,"Enabling the combined backpack enables loot placement")
	var restored:=Settings.new()
	surface.add_child(restored)
	restored.setup(output+".backpack.cfg","")
	check(restored.combined_backpack,"The enhancement preference survives opening a new settings panel")
	var entries: Array=[{"id":entry,"x":0,"y":1}]
	for page in range(1,6):
		var id:=entry+page
		var y:=page*6+1
		native.objects[id]={"id":id,"objectType":6,"item":{"baseItem":0,"name":{"text":"Page %d"%page}},"inventoryLocation":{"ownerId":1,"channel":"R","x":0,"y":y}}
		entries.append({"id":id,"x":0,"y":y})
	var spill:=entry+6
	native.objects[spill]={"id":spill,"objectType":6,"item":{"baseItem":0,"name":{"text":"Invalid footprint"}},"inventoryLocation":{"ownerId":1,"channel":"R","x":5,"y":5}}
	entries.append({"id":spill,"x":5,"y":5})
	var before:=commands.size()
	panel.close_inventory()
	panel.open()
	var snapshot:={"inventories":[["R",{"entries":entries}]]}
	native.update_inventory(snapshot)
	native.refresh()
	await process_frame
	await process_frame
	check(commands.size()==before+2 and commands.back().kind=="inventory-open" and commands.back().get("allBackpackPages",false),"Opening the enhanced inventory requests all six pages once")
	var overview=panel.overview
	check(is_instance_valid(overview) and overview.is_visible_in_tree() and overview.repositories.size()==6,"The enhanced inventory presents all six page grids together")
	if not is_instance_valid(overview): return
	var correctly_placed:=true
	for page in 6:
		var repo: Control=overview.repositories[page]
		var button: Control=panel.buttons.get(entry+page)
		correctly_placed=correctly_placed and repo.is_visible_in_tree() and is_instance_valid(button) and button.get_parent()==repo and Rect2(Vector2.ZERO,repo.size).encloses(Rect2(button.position,button.size))
	check(correctly_placed and not panel.buttons.has(spill),"Each item appears in its own page and no item footprint leaks into a neighboring grid")
	overview.equipment_toggle.button_pressed=false
	await process_frame
	check(not panel.equipment.is_visible_in_tree() and overview.repositories[5].is_visible_in_tree(),"Collapsing equipment keeps every backpack page visible")
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		surface.get_texture().get_image().save_png(output.trim_suffix(".json")+"-backpack.png")
	var source: Vector2=panel.buttons[entry].get_global_rect().get_center()
	var repo=overview.repositories[5]
	var edge: Vector2=repo.global_position+Vector2(5.5,0.5)*repo.cell_size
	var legal: Vector2=repo.global_position+Vector2(5.5,2.5)*repo.cell_size
	var threshold:=Vector2(14,-14)
	await motion(source,Vector2.ZERO,false)
	await mouse(source,true)
	await motion(source+threshold,threshold,true)
	await motion(edge,edge-source-threshold,true)
	check(surface.gui_is_dragging() and repo.drop_outline.has_area() and not repo.drop_outline_valid,"A tall item cannot cross the boundary of the destination page")
	await motion(legal,legal-edge,true)
	await mouse(legal,false)
	check(commands.size()==before+3 and commands.back().kind=="item-action" and commands.back().itemId==entry and commands.back().x==5 and commands.back().y==32,"A legal cross-page drop sends the destination grid's absolute coordinates")
	var icon_requests_before_drop: int=native.icons.requests
	native.refresh()
	check(native.icons.requests==icon_requests_before_drop and panel.buttons[entry].disabled,"A pending drop disables its own slot without requesting any unchanged icons")
	native.pending.clear()
	native.refresh()
	var cached_last_button: Control=panel.buttons[entry+5]
	var cached_texture: Texture2D=cached_last_button.image.texture
	var cached_view: int=panel.view_id
	panel.close_inventory()
	panel.open()
	check(panel.is_visible_in_tree() and panel.buttons[entry+5]==cached_last_button and cached_last_button.image.texture==cached_texture,"Reopening shows the cached grids and icons before the server replies")
	native.refresh()
	check(panel.view_id==cached_view and commands.back().get("allBackpackPages",false),"Reopen requests fresh pages without rebuilding the cached view")
	var first_reply: Dictionary=snapshot.duplicate(true)
	first_reply.inventories[0][1].entries[0].x=5
	first_reply.inventories[0][1].entries[0].y=32
	native.objects[entry].inventoryLocation.x=5
	native.objects[entry].inventoryLocation.y=32
	native.update_inventory(first_reply)
	native.refresh()
	check(panel.buttons[entry].get_parent()==repo and int(panel.buttons[entry].row.y)==32 and panel.buttons[entry+5]==cached_last_button and cached_last_button.current() and cached_last_button.image.texture==cached_texture,"The reply moves the item to the destination grid while other slots retain their controls and icons")
	check(native.icons.requests==icon_requests_before_drop,"Moving the item preserves the icon keys across all grids")
	first_reply.inventories[0][1].entries.remove_at(4)
	native.update_inventory(first_reply)
	native.refresh()
	check(not panel.buttons.has(entry+4) and panel.buttons[entry+5]==cached_last_button,"A later reply removes its item without clearing another grid")
	await check_combined_loot(panel,native,commands,loot_choice,first_reply,entry)
	var saved_loot_settings:=Settings.new()
	surface.add_child(saved_loot_settings)
	saved_loot_settings.setup(output+".backpack.cfg", "")
	check(saved_loot_settings.loot_placement==LootPlacement.INLINE,"Loot placement is saved independently of the combined backpack toggle")
	saved_loot_settings.free()
	toggle.button_pressed=false
	native.refresh()
	native.objects[entry].inventoryLocation.x=0
	native.objects[entry].inventoryLocation.y=1
	native.update_inventory({"inventories":[["R",{"entries":[entries[0]]}]]})
	native.refresh()
	await process_frame
	check(not overview.visible and panel.equipment.get_parent()==panel.content and panel.buttons.has(entry) and not panel.buttons.has(entry+1),"Turning off the enhancement restores standard one-page inventory and equipment")
	settings.free()
	restored.free()

func check_hidden_backpack_options(panel, native, commands: Array, output: String) -> void:
	var path:=output+".backpack.cfg"
	var saved:=ConfigFile.new()
	saved.set_value("enhancements","combined_backpack",true)
	saved.set_value("enhancements","loot_placement",LootPlacement.FLOATING)
	saved.set_value("enhancements","drawer_context_menu",true)
	saved.save(path)
	var settings:=Settings.new()
	surface.add_child(settings)
	settings.setup(path,"")
	var enhancements := settings.sections.get_node("Enhancements")
	var toggles:=enhancements.find_children("*","CheckBox",true,false)
	check(not settings.combined_backpack and not toggles.any(func(toggle): return toggle.text=="Show all backpack pages in one window"),"An ordinary launch hides the combined backpack setting and forces it off even when saved on")
	check(toggles.any(func(toggle): return toggle.text=="Use drawer-style context menus" and toggle.button_pressed),"An ordinary launch retains the saved drawer-style setting")
	check(not enhancements.find_children("*","Label",true,false).any(func(label): return label.text=="Container and corpse loot"),"An ordinary launch hides the loot-placement setting")
	panel.combined_backpack=settings.combined_backpack
	panel.close_inventory()
	panel.open()
	native.refresh()
	check(not panel.has_combined_view() and not commands.back().get("allBackpackPages",false),"An ordinary launch opens the standard inventory and requests a single page")
	settings.free()

func check_combined_loot(panel, native, commands: Array, loot_choice: OptionButton, snapshot: Dictionary, entry: int) -> void:
	var owner_id:=900
	var loot_id:=901
	var overview=panel.overview
	overview.equipment_toggle.button_pressed=true
	var packed: Control=panel.buttons[entry+5]
	var open_snapshot:=snapshot.duplicate(true)
	open_snapshot.containers=[["C",owner_id]]
	open_snapshot.inventories.append(["C",{"entries":[{"id":loot_id,"x":0,"y":0}],"pageCount":2}])
	native.objects[owner_id]={"id":owner_id,"replicated":{"name":{"text":"Test corpse"}}}
	var loot_key:="fixture-loot-icon"
	native.objects[loot_id]={"id":loot_id,"objectType":6,"item":{"baseItem":0,"name":{"text":"Looted gear"},"fixture_icon":loot_key},"inventoryLocation":{"ownerId":owner_id,"channel":"C","x":0,"y":0}}
	var before:=commands.size()
	native.icons.assets.pending.append(1)
	native.update_inventory(open_snapshot)
	native.refresh()
	check(panel.buttons.has(loot_id) and panel.buttons[loot_id].image.texture==null,"Loot item controls publish immediately despite a full icon queue")
	var full_queue_requests: int=native.icons.requests
	for frame in 4: native.refresh()
	check(native.icons.requests==full_queue_requests,"A full queue does not re-submit the loot icon every refresh")
	var visible_view: int=panel.view_id
	native.icons.assets.pending.clear()
	native.refresh()
	check(panel.view_id==visible_view and native.icons.pending.has(loot_key),"The loot icon retries when capacity returns without rebuilding the visible view")
	check(native.icons.priority_keys.has(loot_key),"Visible loot takes priority when its icon enters the work queue")
	var draw_queue:=ItemIcons.new()
	draw_queue.queue=[{"key":"backpack-icon"},{"key":loot_key},{"key":"other-icon"}]
	draw_queue.prioritize_item_icons(native.icons.priority_keys)
	check(draw_queue.next_icon_draw_index()==1,"The bitmap renderer draws the visible loot before older backpack work")
	draw_queue.free()
	var pixels:=Image.create(4,12,false,Image.FORMAT_RGBA8)
	pixels.fill(Color.GOLD)
	var texture:=ImageTexture.create_from_image(pixels)
	native.icons.pending.erase(loot_key)
	native.icons.textures[loot_key]=texture
	native.icon_ready(loot_key,texture,"")
	check(panel.buttons.has(loot_id) and panel.buttons[loot_id].image.texture==texture,"The cold loot icon appears in its own slot as soon as it is ready")
	await process_frame
	await process_frame
	var loot=panel.loot_window
	check(is_instance_valid(loot) and loot.visible and loot.get_parent()==overview.body and not overview.body.vertical,"Opening loot on a wide viewport docks beside the combined backpack")
	if not is_instance_valid(loot): return
	check(loot.heading.text=="Test corpse" and loot.pager.text=="1 / 2" and panel.buttons[loot_id].get_parent()==loot.repository,"The loot box shows the connected container's name, page and contents")
	check(commands.size()==before and panel.buttons[entry+5]==packed and panel.equipment.is_visible_in_tree() and overview.repositories.all(func(repo):return repo.is_visible_in_tree()),"Opening loot keeps equipment and all six cached grids visible without another page scan")
	surface.size=Vector2i(810,1000)
	await process_frame
	await process_frame
	check(overview.body.vertical and not overview.column.get_global_rect().intersects(loot.get_global_rect()),"Docked loot moves below the backpack on a narrow viewport")
	surface.size=Vector2i(1440,1000)
	await process_frame
	loot_choice.select(LootPlacement.FLOATING)
	loot_choice.item_selected.emit(LootPlacement.FLOATING)
	await process_frame
	check(loot.floating and loot.get_parent()==panel.get_parent() and loot.heading.mouse_filter==Control.MOUSE_FILTER_STOP,"Floating loot is an independent draggable window")
	loot.position=Vector2(1060,90)
	check(panel.blocks_pointer(loot.get_global_rect().get_center()),"The floating window blocks clicks to the world")
	var transfer:={"kind":"native-inventory-item","dragOwner":panel.get_instance_id(),"entryId":loot_id,"viewId":panel.view_id,"grabCell":Vector2i.ZERO}
	var target=overview.repositories[4]
	target.drop_global(transfer,target.get_global_transform()*(Vector2(2.5,1.5)*target.cell_size))
	check(commands.back().kind=="item-action" and commands.back().itemId==loot_id and commands.back().destinationId==1 and commands.back().y==26,"Loot can be dragged directly to any backpack page")
	native.pending.clear()
	loot_choice.select(LootPlacement.INLINE)
	loot_choice.item_selected.emit(LootPlacement.INLINE)
	await process_frame
	await process_frame
	check(loot.get_parent()==overview.inline_loot_host and panel.equipment.global_position.x<loot.global_position.x and panel.buttons[loot_id].get_parent()==loot.repository,"Inline loot sits to the right of equipment above the six grids and preserves the active container")
	var backpack_drag:={"kind":"native-inventory-item","dragOwner":panel.get_instance_id(),"entryId":entry,"viewId":panel.view_id,"grabCell":Vector2i.ZERO}
	loot.repository.drop_global(backpack_drag,loot.repository.get_global_transform()*(Vector2(1.5,1.5)*loot.repository.cell_size))
	check(commands.back().kind=="item-action" and commands.back().itemId==entry and commands.back().destinationId==owner_id and commands.back().y==1,"The connected loot box accepts a drop from the backpack at its server coordinates")
	native.pending.clear()
	check_loot_icon_ownership(panel.get_parent(),panel.state,entry,loot_id)
	loot.close_button.pressed.emit()
	check(commands.back().kind=="inventory-container" and commands.back().operation=="close" and commands.back().targetId==owner_id and panel.wanted,"Inline close disconnects only the current container")
	native.update_inventory(snapshot)
	native.refresh()
	check(loot.visible and loot.heading.text=="No container open" and loot.close_button.disabled and not panel.buttons.has(loot_id) and panel.wanted,"The disconnect leaves an empty inline box and the backpack open")
	check(not loot.repository._can_drop_data(Vector2(10,10),transfer),"A disconnected inline box cannot receive items")

func check_loot_icon_ownership(parent: Node, view: Dictionary, backpack_id: int, loot_id: int) -> void:
	var stock=Inventory.new()
	parent.add_child(stock)
	stock.setup("")
	stock.open()
	var original_view:=view.duplicate(true)
	original_view.combinedBackpack=false
	stock.receive(original_view)
	check(stock.buttons[loot_id].get_parent()==stock.container_repository and not stock.equipment.visible and not is_instance_valid(stock.loot_window),"The ordinary layout still uses the original container grid")
	stock.free()
	var retained=Inventory.new()
	parent.add_child(retained)
	retained.setup("")
	var source:=LootTestIconSource.new()
	retained.add_child(source)
	var configured: bool=retained.configure_scene_icons(source)
	retained.combined_backpack=true
	retained.loot_placement=LootPlacement.FLOATING
	retained.open()
	retained.receive(view)
	check(configured and retained.scene_icon_hosts().size()==2 and retained.scene_icon_host_for(loot_id)==retained.loot_window.icon_host and retained.scene_icon_host_for(backpack_id)==retained.scene_host,"Floating loot has its own retained icon viewport while backpack icons keep their original host")
	retained.loot_placement=LootPlacement.INLINE
	check(retained.scene_icon_host_for(loot_id)==retained.loot_window.icon_host and not retained.loot_window.floating,"The loot icon viewport follows the loot box when it docks inline")
	retained.free()

func run() -> void:
	var output := ""; var fixture := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output = arg.trim_prefix("--report=")
		elif arg.begins_with("--fixture="): fixture = arg.trim_prefix("--fixture=")
	if output.is_empty() or fixture.is_empty() or FileAccess.file_exists(output): quit(2); return
	# A standalone SubViewport uses the injected mouse position for drop
	# queries. The root window uses the desktop cursor position instead.
	surface=SubViewport.new()
	surface.size=Vector2i(1440,1000)
	root.add_child(surface)
	surface.notify_mouse_entered()
	if DisplayServer.get_name()!="headless":
		root.set_flag(Window.FLAG_NO_FOCUS,true)
		for screen in DisplayServer.get_screen_count():
			if screen==DisplayServer.get_primary_screen(): continue
			root.current_screen=screen
			root.position=DisplayServer.screen_get_position(screen)+Vector2i(50,50)
			break
		root.size=surface.size
		surface.render_target_update_mode=SubViewport.UPDATE_ALWAYS
		var display:=TextureRect.new()
		display.texture=surface.get_texture()
		display.mouse_filter=Control.MOUSE_FILTER_IGNORE
		root.add_child(display)
	var desktop:=Control.new()
	desktop.size=surface.size
	desktop.mouse_filter=Control.MOUSE_FILTER_IGNORE
	surface.add_child(desktop)
	var panel := Inventory.new(); panel.setup(""); desktop.add_child(panel)
	var layers:=WindowLayers.new()
	surface.add_child(layers)
	layers.configure(desktop)
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(fixture)); panel.open(); panel.receive(data)
	var bar := Quickbar.new(); surface.add_child(bar); bar.setup(); bar.inventory_valid = panel.can_shortcut
	var sent: Array = []; bar.request.connect(func(value): sent.append(value))
	var rows: Array = []
	for index in 36: rows.append({"index":index,"label":"Empty shortcut","empty":true,"enabled":false,"uses":null})
	bar.receive({"kind":"quickbar-view","quickbarId":7,"rows":rows}); bar.render(2)
	await process_frame; await process_frame
	var payload := {"kind":"native-inventory-item","viewId":panel.view_id,"entryId":0}
	var slot: Button = bar.buttons[35]
	check(panel.can_shortcut(payload) and slot._can_drop_data(Vector2.ZERO, payload), "Owned backpack items can be dropped on the third native shortcut page")
	slot._drop_data(Vector2.ZERO, payload)
	check(sent.size() == 1 and sent[0] == {"kind":"inventory-shortcut","quickbarId":7,"viewId":1,"entryId":0,"index":35}, "Drop sends only both private owners and the destination, without item IDs or forged bindings")
	var origin: Vector2 = panel.buttons[0].get_global_rect().get_center()
	var destination: Vector2 = slot.get_global_rect().get_center()
	check(surface.get_visible_rect().has_point(origin) and surface.get_visible_rect().has_point(destination), "Source item and destination shortcut are inside the native viewport")
	await motion(origin, Vector2.ZERO, false)
	await mouse(origin, true)
	await motion(origin + Vector2(20,0), Vector2(20,0), true)
	await motion(destination, destination - origin - Vector2(20,0), true)
	check(surface.gui_is_dragging(), "Synthetic native pointer press and motion start Godot's actual inventory drag")
	await mouse(destination, false)
	check(sent.size() == 2 and sent.back() == sent[0] and not surface.gui_is_dragging(), "Godot's GUI drop dispatch assigns the same owned item and ends its drag")
	var moves: Array=[]
	panel.request.connect(func(value): moves.append(value))
	var repository: Control=panel.repository
	var target:=repository.get_global_transform()*Vector2(220,180)
	var threshold_motion:=Vector2(12,-34)
	await motion(origin,Vector2.ZERO,false)
	await mouse(origin,true)
	await motion(origin+threshold_motion,threshold_motion,true)
	check(surface.gui_is_dragging() and surface.gui_get_drag_data().get("grabCell")==Vector2i(0,1), "The cell under the initial press survives pointer motion into another cell before drag begins")
	await motion(target,target-origin-threshold_motion,true)
	var hovered:=surface.gui_get_hovered_control()
	var footprint_info:=[str(panel.repository.drop_outline),str(target),str(repository.get_global_rect()),str(hovered.get_path()) if is_instance_valid(hovered) else ""]
	check(panel.repository.drop_outline==Rect2i(5,3,1,3) and panel.repository.drop_outline_valid, "A real drag highlights the full item footprint around the grabbed cell "+str(footprint_info))
	await mouse(target,false)
	check(moves.size()==1 and moves[0].operation=="move" and moves[0].x==5 and moves[0].y==3 and int(panel.items[0].y)==0, "The released footprint maps to server coordinates without predicting an item move "+str(moves))
	check(not panel.repository.drop_outline.has_area(), "Releasing a real drag clears the footprint")
	moves.clear()
	var fixture_item_id:=int(data.items[0].itemId)
	var drag_id:=200
	data.items[0].entryId=drag_id
	data.items[0].itemId=drag_id
	data.viewId=2
	panel.receive(data)
	panel.native_icon_gate=true
	var icon_image:=Image.create(12,18,false,Image.FORMAT_RGBA8)
	icon_image.fill(Color.DEEP_PINK)
	var carried_icon:=ImageTexture.create_from_image(icon_image)
	panel.install_native_icon(panel.view_id,drag_id,carried_icon)
	await process_frame
	origin=panel.buttons[drag_id].get_global_rect().get_center()
	var native:=NativeInventory.new()
	native.ui=panel
	native.retained_item_icons=false
	native.text_owner=DragTestText.new()
	native.icons=DragTestIcons.new()
	native.controlled_id=1
	native.view_serial=panel.view_id
	var original_location:={"ownerId":1,"channel":"R","x":0,"y":0}
	var world_item:={"id":drag_id,"objectType":6,"item":{"baseItem":0,"name":{"text":"Sword"}},"inventoryLocation":original_location}
	native.objects={1:{"id":1,"appearance":{"name":{"text":"Authored"}}},drag_id:world_item}
	var source_inventory:={"inventories":[["R",{"entries":[{"id":drag_id,"x":0,"y":0}]}]]}
	native.update_inventory(source_inventory)
	native.views={drag_id:{"object":world_item.duplicate(true),"row":panel.items[drag_id].duplicate(true)}}
	var commands: Array=[]
	native.request.connect(func(value):
		commands.append(value)
		if value.kind=="inventory-page":
			# NetworkWorld clears the displayed repository during a page request.
			native.update_inventory({"inventories":[["R",{"entries":[]}]]}))
	panel.request.connect(native.input_request)
	await motion(origin,Vector2.ZERO,false)
	await mouse(origin,true)
	await motion(origin+threshold_motion,threshold_motion,true)
	var tab: Vector2=panel.pages[1].get_global_rect().get_center()
	await motion(tab,tab-origin-threshold_motion,true)
	await create_timer(0.40).timeout
	check(moves.size()==1 and moves[0].kind=="inventory-page" and moves[0].page==1, "Hovering a backpack tab requests the page once while the original drag is active "+str([moves,panel.active_item_drag(),panel.drag_tab]))
	native.refresh()
	await process_frame
	check(surface.gui_is_dragging() and panel.active_item_drag().get("viewId")==3 and native.inventories.R.entries.is_empty() and not panel.buttons.has(drag_id) and native.icons.requests==0, "Clearing the displayed repository preserves the held item without rendering or preparing an off-page icon "+str([panel.active_item_drag(),native.page,native.view_serial,native.icons.requests]))
	var previews:=desktop.get_children().filter(func(child):return child is Control and child.top_level)
	check(previews.size()==1,"The engine keeps exactly one cursor preview after the tab changes")
	if previews.size()==1:
		var preview: Control=previews[0]
		var preview_icon: TextureRect=preview.get_child(0)
		check(panel.get_index()>preview.get_index() and preview_icon.is_visible_in_tree() and preview_icon.texture==carried_icon and not layers.roots.has(preview.get_instance_id()) and not preview_icon.use_parent_material,"The carried texture stays outside window clipping when the refreshed inventory moves to the front")
	target=repository.get_global_transform()*Vector2(220,180)
	await motion(target,target-tab,true)
	await mouse(target,false)
	check(desktop.get_children().all(func(child):return not child is Control or not child.top_level),"Releasing the drag retires its cursor preview")
	check(moves.size()==2 and moves[1].get("viewId")==3 and commands.size()==2 and commands[1].get("itemId")==drag_id and commands[1].get("x")==5 and commands[1].get("y")==9 and int(world_item.inventoryLocation.y)==0, "The validated carry sends the destination page coordinates without modifying the received item state")
	native.pending.clear()
	native.page=0
	native.update_inventory(source_inventory)
	native.refresh()
	await process_frame
	origin=panel.buttons[drag_id].get_global_rect().get_center()
	await motion(origin,Vector2.ZERO,false)
	await mouse(origin,true)
	await motion(origin+threshold_motion,threshold_motion,true)
	check(surface.gui_is_dragging(), "The received original item can start a second drag after the pending move clears")
	native.input_request({"kind":"inventory-page","viewId":native.view_serial,"page":1})
	native.refresh()
	native.input_request({"kind":"inventory-page","viewId":native.view_serial,"page":0})
	native.refresh()
	check(surface.gui_is_dragging() and not panel.buttons.has(drag_id), "Returning to the source tab keeps the drag without redisplaying an undisclosed item")
	native.update_inventory(source_inventory)
	native.refresh()
	check(surface.gui_is_dragging() and panel.buttons.has(drag_id), "The source tab displays the item once the server discloses it again")
	native.input_request({"kind":"inventory-page","viewId":native.view_serial,"page":1})
	native.refresh()
	var commands_before_move:=commands.size()
	world_item.inventoryLocation.y=1
	native.refresh()
	check(not surface.gui_is_dragging() and not native.views.has(drag_id) and commands.size()==commands_before_move, "A server-side move of an undisclosed item invalidates the carried preview and sends no duplicate action")
	await mouse(origin,false)
	source_inventory.inventories[0][1].entries[0].y=1
	native.update_inventory(source_inventory)
	var icon_requests: int=native.icons.requests
	var before_icon_view:=native.view_serial
	native.page=0
	native.icons.key="fixture-tall-icon"
	native.icons.pending[native.icons.key]=true
	for index in 3: native.refresh()
	check(native.icons.requests==icon_requests+1 and native.view_serial==before_icon_view, "While a visible icon job is pending, unchanged frames avoid rebuilding and requesting the view")
	var icon:=Image.create(4,12,false,Image.FORMAT_RGBA8)
	icon.fill(Color.GOLD)
	native.icons.pending.clear()
	native.icons.textures[native.icons.key]=ImageTexture.create_from_image(icon)
	native.refresh()
	check(native.icons.requests==icon_requests+2 and native.view_serial==before_icon_view+1 and panel.buttons[drag_id].image.texture!=null, "Icon completion publishes the correct ready view on the next refresh")
	await check_click_pickup(panel,native,commands,output,drag_id)
	await check_backpack_overview(panel,native,commands,output,drag_id)
	native.signature=""
	panel.native_icon_gate=true
	var retry_requests: int=native.icons.requests
	var retry_view:=native.view_serial
	native.icons.key=""
	native.icons.last_request_error="Native asset queue is full"
	native.refresh()
	native.refresh()
	check(native.icons.requests==retry_requests+2 and native.view_serial==retry_view, "Requests rejected by a full asset queue are retried while the prior complete view stays visible")
	panel.native_icon_gate=false
	panel.request.disconnect(native.input_request)
	native.free()
	data.items[0].entryId=0
	data.items[0].itemId=fixture_item_id
	data.viewId=6
	panel.receive(data)
	await process_frame
	origin=panel.buttons[0].get_global_rect().get_center()
	await motion(origin,Vector2.ZERO,false)
	await mouse(origin,true)
	await motion(origin+threshold_motion,threshold_motion,true)
	var active: Dictionary=panel.active_item_drag()
	var valid_slot: Button=panel.equipment_controls[16]
	var invalid_slot: Button=panel.equipment_controls[2]
	check(valid_slot._can_drop_data(Vector2.ZERO,active) and valid_slot.equipment_drop_feedback==1, "Equipment highlighting marks a valid destination")
	check(not invalid_slot._can_drop_data(Vector2.ZERO,active) and invalid_slot.equipment_drop_feedback==-1, "Equipment highlighting distinguishes an incompatible destination")
	panel.close_inventory()
	check(not surface.gui_is_dragging() and moves.back().kind=="inventory-close" and not valid_slot.equipment_drop_feedback and not invalid_slot.equipment_drop_feedback, "Closing the source inventory cancels the drag and clears slot feedback")
	await mouse(origin,false)
	panel.open()
	panel.receive(data)
	await process_frame
	payload.viewId=panel.view_id
	payload.entryId = 1; check(panel.can_shortcut(payload), "Equipped owned items are also valid shortcut sources")
	var row: Dictionary = panel.items[1]
	for channel in ["C", "M"]:
		row.channel = channel; check(not panel.can_shortcut(payload) and not slot._can_drop_data(Vector2.ZERO,payload), "Foreign %s contents cannot become owned item shortcuts" % channel)
	row.channel = "I"; row.pending = true
	check(not panel.can_shortcut(payload), "An item awaiting a transfer cannot start another shortcut assignment")
	row.pending = false; payload.entryId = 0; payload.viewId = 0
	check(not slot._can_drop_data(Vector2.ZERO,payload), "A drag from a retired inventory view is rejected")
	payload.viewId = panel.view_id
	bar.receive({"kind":"quickbar-view","quickbarId":8,"rows":rows})
	var before: int = sent.size(); slot._drop_data(Vector2.ZERO,payload)
	check(sent.size() == before, "A retained old shortcut button cannot submit into its replacement owner")
	panel.reset(); bar.render(2)
	check(not bar.buttons[35]._can_drop_data(Vector2.ZERO,payload), "Closing inventory retires its outstanding native drag")
	bar.reset(); panel.free(); bar.free(); await process_frame; await process_frame
	var file := FileAccess.open(output,FileAccess.WRITE); file.store_string(JSON.stringify({"checks":checks,"passed":failures.is_empty(),"failures":failures,"scope":"Authored native inventory/shortcut ownership and synthetic viewport mouse drag/drop; actual server activation checked separately; no physical-device acceptance"},"\t"));file.close();quit(0 if failures.is_empty() else 1)
