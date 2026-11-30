extends "res://tests/native_modal_owner_input_test.gd"
const Table=preload("res://systems/native_data/two_da.gd")
const StockOptions=preload("res://systems/native_stock_options.gd")
class TestSettings extends Node:
	signal changed
	var applied_scale:=1.0
	var maximum_scale:=2.0
	var error:=""
	var query_ready:=true
	var applies:=0
	var commits:=0
	func current() -> Dictionary:return {"minimum":0.5,"maximum":2.0,"windowed":true,"width":1100,"height":800,"scale":applied_scale}
	func modes() -> Array:return [{"label":"Authored read-only mode"}]
	func apply_choice(value: float) -> bool:
		applied_scale=value;applies+=1;changed.emit();return true
	func commit() -> void:commits+=1
class InputWitness extends Node:
	var movement:=0
	func _unhandled_key_input(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed and event.keycode==KEY_W:movement+=1
func test_quick_chat_shortcut(surface: SubViewport,ui,menu) -> void:
	var desktop=ui.desktop
	var service=ui.key_bindings
	var chat=desktop.quick_chat
	var deadline:=Time.get_ticks_msec()+3000
	while chat.categories.is_empty() and Time.get_ticks_msec()<deadline: await process_frame
	if not check(chat.categories.size()==5 and service.active.normal.values[64]==100,"Installed Quick Chat has five roots and defaults to physical V"):return
	var events: Array=[]
	desktop.request.connect(func(message):
		if message.get("panel")=="quick-chat-menu":events.append(message))
	var suspensions: Array=[]
	service.gameplay_suspension_changed.connect(func(value):suspensions.append(value))
	var witness:=InputWitness.new();surface.add_child(witness)
	await key(surface,KEY_V)
	check(chat.visible and chat.list.get_child_count()==5 and service.blocked() and events.back().operation=="open","Physical V opens the installed menu and clears gameplay shortcuts")
	check(ui.blocks_pointer(chat.get_global_rect().get_center()) and not chat.blocks_pointer(Vector2(-1,-1)),"Only the actual Quick Chat panel occludes world pointer input")
	var input:=InputEventKey.new();input.keycode=KEY_W;input.physical_keycode=KEY_W;input.unicode=119;input.pressed=true;surface.push_input(input,true);await frames()
	check(chat.visible and chat.list.get_child_count()==9 and events.back().selection==87 and not events.back().has("quickChat") and witness.movement==0,"Lowercase W selects the stock branch without issuing voice or walking")
	await click(surface,chat.list.get_child(0))
	check(not chat.visible and events.back().operation=="select" and events.back().selection==69 and events.back().quickChat==0 and suspensions==[true,false],"Clicking the first stock phrase closes Quick Chat and preserves the zero sound ID")
	await key(surface,KEY_V);await key(surface,KEY_W);await key(surface,KEY_R)
	check(not chat.visible and events.back().quickChat in [1,2,3],"Stock W then R selects one of its three shipped sounds")
	await key(surface,KEY_V);await key(surface,KEY_T)
	check(not chat.visible and events.back().operation=="dismiss" and events.back().selection==0 and not service.blocked(),"Unmatched input dismisses Quick Chat and releases gameplay keys")
	await key(surface,KEY_V);await key(surface,KEY_ESCAPE)
	check(not chat.visible and not menu.panel.visible and events.back().operation=="dismiss","Escape dismisses Quick Chat before the Options menu")
	var edit:=LineEdit.new();surface.add_child(edit);edit.grab_focus()
	var count:=events.size();await key(surface,KEY_V)
	check(not chat.visible and events.size()==count,"Focused chat text retains the Quick Chat chord")
	edit.release_focus();edit.free();witness.free()
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab1)
	var row: Button=editor.row_buttons.get("normal:64")
	if not check(is_instance_valid(row) and not row.disabled and editor.row_labels["normal:64"].text.text=="Quick Chat","Game keymap exposes the exact editable Quick Chat label"):return
	editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
	await key(surface,KEY_G)
	check(service.active.normal.values[64]==100 and editor.row_labels["normal:64"].binding.text=="G","Actual row input stages the new Quick Chat chord")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	var saved:=ConfigFile.new()
	check(saved.load(service.path)==OK and int(saved.get_value("Keymapping","Action64",0))==service.active.normal.values[64],"Quick Chat remap persists in the existing binding file")
	await key(surface,KEY_V)
	check(not chat.visible,"The default key stops working after a Quick Chat remap")
	await key(surface,KEY_G)
	check(chat.visible and events.back().operation=="open","Remapped physical key opens the same production Quick Chat owner")
	count=events.size();ui.set_gameplay_visible(false)
	check(not chat.visible and not service.blocked() and events.size()==count,"Gameplay scope retirement silently clears local Quick Chat and releases input")
	var reloaded:=preload("res://systems/native_key_bindings.gd").new()
	surface.add_child(reloaded);reloaded.configure(service.path);reloaded.install(service.table,service.language)
	check(reloaded.active.normal.values[64]==service.active.normal.values[64],"A new binding owner reloads the saved Quick Chat chord")
	reloaded.close();reloaded.free()
	desktop.generation+=1
	ui.set_gameplay_visible(true)
	await key(surface,KEY_G)
	check(chat.visible and events.back().generation==desktop.generation,"The saved Quick Chat chord uses the new gameplay scope after readmission")
	await key(surface,KEY_ESCAPE)
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.tab1)
	row=editor.row_buttons["normal:64"]
	editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
	await key(surface,KEY_B);await click(surface,editor.buttons.cancelbutton);await key(surface,KEY_O)
	check(service.active.normal.values[64]!=100 and service.active.normal.values[64]==int(saved.get_value("Keymapping","Action64",0)),"Cancel discards a second Quick Chat remap")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	await click(surface,editor.buttons.defaultbutton)
	check(service.pending.normal.values[64]==100 and service.active.normal.values[64]!=100,"Defaults stages the installed V binding")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O);await key(surface,KEY_V)
	check(chat.visible and events.back().operation=="open","Closing the editor applies the restored stock chord")
	await key(surface,KEY_ESCAPE)
func test_inventory_tab_shortcuts(surface: SubViewport,ui,menu) -> void:
	var native=ui.inventory
	var inventory=native.ui
	var service=ui.key_bindings
	check(service.active.normal.values[105]==70 and service.active.normal.values[106]==71,"Installed backpack shortcuts default to the bracket keys")
	native.controlled_id=42;native.objects[42]=ui.desktop.objects[42]
	var commands: Array=[]
	native.request.connect(func(message):
		if message.get("kind")=="inventory-page":commands.append(message))
	await key(surface,KEY_BRACKETRIGHT)
	check(commands.is_empty(),"Closed primary inventory leaves both tab shortcuts inactive")
	inventory.native_icon_gate=false
	inventory.open();native.refresh();await frames()
	if not check(inventory.visible and inventory.view_id==native.view_serial,"Primary backpack has a real published page and view"):return
	var equipment: Control=inventory.equipment
	var tabs: Array=inventory.pages.duplicate()
	await key(surface,KEY_BRACKETLEFT);await key(surface,KEY_BRACKETRIGHT);await key(surface,KEY_BRACKETRIGHT)
	check(commands.map(func(value):return value.page)==[5,0,1] and native.page==1,"Both keys wrap and request one backpack page per press")
	await click(surface,inventory.pages[3]);await key(surface,KEY_BRACKETLEFT)
	check(commands.back().page==2 and native.page==2 and inventory.state.page==2 and equipment==inventory.equipment and tabs==inventory.pages,"Mouse and keyboard share one page owner without replacing equipment or tab controls")
	var count:=commands.size()
	ui.set_gui_suspended(true);await key(surface,KEY_BRACKETRIGHT);ui.set_gui_suspended(false)
	var text_edit:=LineEdit.new();surface.add_child(text_edit);text_edit.grab_focus()
	await key(surface,KEY_BRACKETRIGHT);text_edit.release_focus();text_edit.free()
	check(commands.size()==count,"A hidden inventory or focused text entry does not change pages")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab1)
	for value in [[105,"Previous Inventory Tab",KEY_F],[106,"Next Inventory Tab",KEY_G]]:
		var id:="normal:%d"%value[0]
		var row: Button=editor.row_buttons.get(id)
		if not check(is_instance_valid(row) and not row.disabled and editor.row_labels[id].text.text==value[1],"Game page exposes the editable "+value[1]+" label"):continue
		editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row);await key(surface,value[2])
		check(service.pending.normal.values[value[0]]!=service.active.normal.values[value[0]],"Physical remap remains pending until the editor closes")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	var saved:=ConfigFile.new()
	check(saved.load(service.path)==OK and int(saved.get_value("Keymapping","Action105",0))==service.active.normal.values[105] and int(saved.get_value("Keymapping","Action106",0))==service.active.normal.values[106],"Both backpack remaps persist in the shared binding file")
	await key(surface,KEY_BRACKETLEFT);await key(surface,KEY_BRACKETRIGHT)
	check(commands.size()==count,"Bracket defaults stop changing tabs after remap")
	await key(surface,KEY_G);await key(surface,KEY_F)
	check(commands.slice(count).map(func(value):return value.page)==[3,2],"New physical chords use the existing backpack page requests immediately")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	await click(surface,editor.buttons.defaultbutton)
	check(service.pending.normal.values[105]==70 and service.pending.normal.values[106]==71,"Defaults stages the original brackets for both shortcuts")
	await click(surface,editor.buttons.cancelbutton);await key(surface,KEY_O)
	check(service.active.normal.values[105]!=70 and service.active.normal.values[106]!=71,"Cancel keeps both working backpack remaps")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	await click(surface,editor.buttons.defaultbutton);await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	await key(surface,KEY_BRACKETRIGHT)
	check(commands.back().page==3 and service.active.normal.values[105]==70 and service.active.normal.values[106]==71,"Closing with Defaults restores both original brackets")
	inventory.close_inventory()
func test_inventory_shortcut(surface: SubViewport,ui,menu) -> void:
	var native=ui.inventory
	var panel=native.ui
	var service=ui.key_bindings
	var access=ui.gui_panel_access
	var desktop=ui.desktop
	ui.area_id=desktop.area_id;ui.generation=desktop.generation;ui.controlled_id=desktop.actor_id
	native.controlled_id=desktop.actor_id;native.objects[desktop.actor_id]=desktop.objects[desktop.actor_id]
	panel.native_icon_gate=false
	var commands: Array=[]
	var blocked: Array=[]
	native.request.connect(func(message): commands.append(message))
	desktop.request.connect(func(message):
		if message.get("guiPanelId")==4:blocked.append(message))
	check(service.active.normal.values[63]==87,"Installed Inventory defaults to physical I")
	var modal:=Node.new();surface.add_child(modal)
	var ticket: Dictionary=ui.modal_order.activate(modal,"other",1)
	await key(surface,KEY_I)
	check(not panel.wanted and commands.is_empty(),"Inventory cannot open through another modal")
	ui.modal_order.retire(ticket);modal.free()
	var editor_focus:=LineEdit.new();surface.add_child(editor_focus);editor_focus.grab_focus()
	await key(surface,KEY_I)
	check(not panel.wanted and commands.is_empty(),"Text entry owns the Inventory chord while focused")
	editor_focus.release_focus();editor_focus.free()
	access.policy.disabled[4]={2130706432:"received"}
	await key(surface,KEY_I)
	check(not panel.wanted and commands.is_empty() and blocked.size()==1 and blocked[0].panel=="blocked-attempt","Server-disabled Inventory sends stock panel-4 attempt")
	access.policy.disabled.erase(4)
	await key(surface,KEY_I);native.refresh();await frames()
	check(panel.wanted and panel.is_visible_in_tree() and commands.size()==1 and commands[0].kind=="inventory-open","Default Inventory opens through the existing request owner")
	var view_id: int=panel.view_id
	var equipment: Control=panel.equipment
	var position: Vector2=panel.get_global_transform_with_canvas().origin
	await key(surface,KEY_H)
	check(panel.wanted and not panel.is_visible_in_tree() and ui.gui_suspended,"Hide/Show GUI suspends the current inventory without closing it")
	await key(surface,KEY_I)
	check(panel.wanted and panel.is_visible_in_tree() and ui.inventory_revealed() and not ui.layer.visible and not ui.chat.is_visible_in_tree(),"Inventory can reveal just its existing window while HUD stays hidden")
	check(panel.view_id==view_id and panel.equipment==equipment and panel.get_global_transform_with_canvas().origin.is_equal_approx(position),"Selective reveal retains position, equipment, and current inventory view")
	check(commands.size()==2 and commands.back().kind=="inventory-open" and commands.back().windowOnly==true,"Stock reveal refreshes the window without asking for a replacement backpack page")
	check(ui.blocks_pointer(position+Vector2(10,10)) and not ui.blocks_pointer(Vector2(1099,799)),"Only revealed UI blocks pointer input")
	await key(surface,KEY_BRACKETRIGHT)
	check(commands.back().kind=="inventory-page","A selectively revealed backpack still changes pages")
	await key(surface,KEY_H)
	check(panel.get_parent()==ui.controls and panel.is_visible_in_tree() and ui.layer.visible,"Second H restores the inventory's ordinary window stack without hiding it")
	await key(surface,KEY_H);await key(surface,KEY_I);await key(surface,KEY_I)
	check(not panel.wanted and not panel.is_visible_in_tree() and ui.gui_suspended and commands.back().kind=="inventory-close","Pressing the chord again closes just the revealed inventory")
	await key(surface,KEY_H);await key(surface,KEY_I)
	native.containers["C"]=501
	await key(surface,KEY_I)
	check(panel.wanted and commands.back().kind=="inventory-container" and commands.back().operation=="use" and commands.back().targetId==501,"With an active container, Inventory invokes the existing container without closing the backpack")
	native.containers.erase("C")
	await key(surface,KEY_I)
	var original_actor: Dictionary=native.objects[desktop.actor_id]
	var familiar:=original_actor.duplicate(true)
	familiar.replicated.field908=3
	native.objects[desktop.actor_id]=familiar
	var original_rules: Variant=ui.text.tables.get("ruleset")
	ui.text.tables.ruleset={"orderedRows":[{"Label":"ALL_ASSOCIATES_CAN_INTERACT","Value":"0"}]}
	var before_familiar:=commands.size()
	await key(surface,KEY_I)
	check(not panel.wanted and commands.size()==before_familiar and ui.chat.rows.back().text==ui.text.raw({"strRef":68708}),"Stock ruleset denial for a controlled familiar emits the original message and no inventory request")
	ui.text.tables.ruleset={"orderedRows":[{"Label":"ALL_ASSOCIATES_CAN_INTERACT","Value":"1"}]}
	await key(surface,KEY_I)
	check(panel.wanted and commands.back().kind=="inventory-open","The module ruleset can allow inventory for the controlled familiar")
	await key(surface,KEY_I)
	native.objects[desktop.actor_id]=original_actor
	if original_rules==null:ui.text.tables.erase("ruleset")
	else:ui.text.tables.ruleset=original_rules
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab1)
	var row: Button=editor.row_buttons.get("normal:63")
	if not check(is_instance_valid(row) and not row.disabled and editor.row_labels["normal:63"].text.text=="Inventory","Game page exposes the exact editable Inventory label"):return
	editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row);await key(surface,KEY_G)
	check(service.pending.normal.values[63]!=87 and service.active.normal.values[63]==87,"Key capture stages Inventory without changing its live binding")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	var reloaded=service.get_script().new()
	surface.add_child(reloaded);reloaded.configure(service.path);reloaded.install(service.table,service.language)
	check(reloaded.active.normal.values[63]==service.active.normal.values[63] and reloaded.active.normal.values[63]!=87,"A new key owner restores the saved Inventory chord")
	reloaded.close();reloaded.free()
	await key(surface,KEY_I);check(not panel.wanted,"The removed physical I no longer opens Inventory")
	await key(surface,KEY_H);await key(surface,KEY_G)
	check(panel.is_visible_in_tree() and ui.inventory_revealed(),"Saved remap opens the same inventory while the HUD is hidden")
	ui.set_gameplay_visible(false)
	check(panel.get_parent()==ui.controls and not panel.is_visible_in_tree() and not ui.inventory_revealed(),"Area loading retires the reveal before input is admitted again")
	panel.reset()
	ui.set_gameplay_visible(true);await key(surface,KEY_G)
	check(panel.is_visible_in_tree() and ui.inventory_revealed(),"The remap works after the new scope is admitted")
	await key(surface,KEY_G);await key(surface,KEY_H)
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	check(service.pending.normal.values[63]==87 and service.active.normal.values[63]!=87,"Defaults stages the installed Inventory chord")
	await click(surface,editor.buttons.cancelbutton);await key(surface,KEY_O)
	check(service.active.normal.values[63]!=87,"Cancel preserves the saved Inventory remap")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O);await key(surface,KEY_I)
	check(panel.wanted and service.active.normal.values[63]==87,"Closing Defaults restores physical I")
	await key(surface,KEY_I)
func test_spells_shortcut(surface: SubViewport,ui,menu) -> void:
	var desktop=ui.desktop
	var book=desktop.book
	var access=ui.gui_panel_access
	var service=ui.key_bindings
	check(service.active.normal.values[67]==80,"Installed Game keymap defaults Spells to B")
	var deadline:=Time.get_ticks_msec()+3000
	while not ui.panel_ready("spells") and Time.get_ticks_msec()<deadline: await process_frame
	if not check(ui.panel_ready("spells"),"Actual spellbook widget reaches its ready state"):return
	ui.area_id=desktop.area_id;ui.generation=desktop.generation
	var requests: Array=[]
	desktop.request.connect(func(value): requests.append(value))
	var toggle: Array=[]
	book.request.connect(func(value):
		if value.kind in ["spellbook-open","spellbook-close"]:toggle.append(value.kind))
	await key(surface,KEY_B)
	check(book.wanted and toggle==["spellbook-open"],"Physical B opens the installed spellbook through the shared owner")
	await key(surface,KEY_B)
	check(not book.wanted and not book.visible and toggle==["spellbook-open","spellbook-close"],"Second B goes through the normal close and drag cleanup")
	var modal:=Node.new();surface.add_child(modal)
	var ticket: Dictionary=ui.modal_order.activate(modal,"other",1)
	await key(surface,KEY_B)
	check(not book.wanted and toggle.size()==2,"An active GUI modal blocks Spells input")
	ui.modal_order.retire(ticket);modal.free()
	access.policy.disabled[7]={2130706432:"received"}
	await key(surface,KEY_B)
	check(not book.wanted and requests.size()==1 and requests[0].panel=="blocked-attempt" and requests[0].guiPanelId==7,"Blocked new spellbook sends the original panel-7 attempt without opening")
	access.policy.disabled.erase(7)
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab1)
	var row: Button=editor.row_buttons.get("normal:67")
	if not check(is_instance_valid(row) and not row.disabled and editor.row_labels["normal:67"].text.text=="Spells","Game tab exposes the exact editable Spells label"):return
	editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
	await key(surface,KEY_G)
	check(service.pending.normal.values[67]!=80 and service.active.normal.values[67]==80,"Physical capture stages the spellbook chord without applying it")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	var saved:=ConfigFile.new()
	check(saved.load(service.path)==OK and int(saved.get_value("Keymapping","Action67",0))==service.active.normal.values[67],"Spellbook remap persists through the shared profile")
	await key(surface,KEY_B)
	check(not book.wanted,"The old B chord stops opening the book after remap")
	await key(surface,KEY_G);check(book.wanted,"Remapped physical chord opens the same spellbook")
	await key(surface,KEY_G);check(not book.wanted,"Remapped key also closes the same spellbook")
	var edit:=LineEdit.new();surface.add_child(edit);edit.grab_focus()
	await key(surface,KEY_G);edit.release_focus();edit.free()
	check(not book.wanted,"Focused input preserves the remapped key as text")
	var reloaded:=preload("res://systems/native_key_bindings.gd").new()
	surface.add_child(reloaded);reloaded.configure(service.path);reloaded.install(service.table,service.language)
	check(reloaded.active.normal.values[67]==service.active.normal.values[67],"A fresh binding owner reloads the saved Spellbook chord")
	reloaded.close();reloaded.free()
	ui.set_gameplay_visible(false);await key(surface,KEY_G)
	check(not book.wanted,"Gameplay retirement blocks the old Spellbook context")
	desktop.generation+=1;ui.generation=desktop.generation;ui.set_gameplay_visible(true)
	await key(surface,KEY_G);check(book.wanted,"The saved Spellbook shortcut works in the new scope")
	await key(surface,KEY_G)
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	check(service.pending.normal.values[67]==80 and service.active.normal.values[67]!=80,"Defaults stages the stock Spellbook chord")
	await click(surface,editor.buttons.cancelbutton);await key(surface,KEY_O)
	check(service.active.normal.values[67]!=80,"Cancel retains the saved Spellbook chord")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O);await key(surface,KEY_B)
	check(book.wanted and service.active.normal.values[67]==80,"Close commits the restored B binding")
	await key(surface,KEY_B)
func test_hud_panel_shortcuts(surface: SubViewport,ui,menu) -> void:
	var desktop=ui.desktop
	var bindings=ui.key_bindings
	var rows:=[
		[65,"Journal",88,KEY_J,KEY_G,desktop.journal],
		[66,"Character Sheet",81,KEY_C,KEY_K,desktop.sheet],
		[68,"Map",91,KEY_M,KEY_U,desktop.area_map],
		[69,"Player List",94,KEY_P,KEY_Y,desktop.players],
	]
	var modal:=Node.new();surface.add_child(modal)
	var ticket: Dictionary=ui.modal_order.activate(modal,"other",1)
	for row in rows:
		check(bindings.active.normal.values[row[0]]==row[2],"Installed Game default for "+row[1])
		await key(surface,row[3])
		check(not row[5].wanted,"The modal stack blocks "+row[1])
	ui.modal_order.retire(ticket);modal.free()
	for row in rows:
		await key(surface,row[3])
		check(row[5].wanted,"Shipped physical key opens "+row[1])
		await key(surface,row[3])
		check(not row[5].wanted,"Second press closes "+row[1]+" through its existing owner")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab1)
	for row in rows:
		var id:="normal:%d"%row[0]
		var button: Button=editor.row_buttons.get(id)
		if not check(is_instance_valid(button) and not button.disabled and editor.row_labels[id].text.text==row[1],"Editable Game row for "+row[1]):continue
		editor.scroller.scroll_vertical=maxi(0,int(button.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,button)
		await key(surface,row[4])
		check(bindings.pending.normal.values[row[0]]!=row[2] and bindings.active.normal.values[row[0]]==row[2],"Capture stages the new "+row[1]+" chord")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	var fresh=bindings.get_script().new()
	surface.add_child(fresh);fresh.configure(bindings.path);fresh.install(bindings.table,bindings.language)
	for row in rows:
		check(fresh.active.normal.values[row[0]]==bindings.active.normal.values[row[0]] and fresh.active.normal.values[row[0]]!=row[2],"New owner reloads the committed "+row[1]+" binding")
		await key(surface,row[3])
		check(not row[5].wanted,"The removed shortcut leaves "+row[1]+" closed")
		await key(surface,row[4])
		check(row[5].wanted,"Remap opens the same "+row[1]+" panel")
		await key(surface,row[4])
		check(not row[5].wanted,"Remap closes the same "+row[1]+" panel")
	fresh.close();fresh.free()
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	check(rows.all(func(row):return bindings.pending.normal.values[row[0]]==row[2] and bindings.active.normal.values[row[0]]!=row[2]),"Defaults stages the four shipped chords")
	await click(surface,editor.buttons.cancelbutton);await key(surface,KEY_O)
	check(rows.all(func(row):return bindings.active.normal.values[row[0]]!=row[2]),"Cancel preserves all four panel remaps")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	check(rows.all(func(row):return bindings.active.normal.values[row[0]]==row[2]),"Closing Defaults restores all four panel shortcuts")
func key(surface: SubViewport,code: int) -> void:
	for pressed in [true,false]:
		var event:=InputEventKey.new();event.keycode=code;event.physical_keycode=code;event.pressed=pressed;surface.push_input(event,true);await frames()
func test_exit_confirmations(surface: SubViewport,ui,menu) -> void:
	var view=menu.native_frame
	var decisions: Array=[]
	menu.disconnect_requested.connect(func(save_character: bool):decisions.append(save_character))
	for local_allowed in [false,true]:
		menu.observe_lobby({"connected":true,"busy":false,"phase":"playing","localAllowed":local_allowed})
		menu.open(true);await frames()
		await click(surface,view.buttons.exitbutton)
		check(view.confirmation.is_visible_in_tree() and view.confirm_body.text==ui.text.raw({"strRef":0x2844}) and decisions.is_empty(),"Exit opens the stock confirmation without disconnecting")
		await click(surface,view.confirm_buttons.cancelbutton)
		check(menu.panel.visible and view.stage.visible and decisions.is_empty(),"First No restores Options and preserves the session")
		await click(surface,view.buttons.exitbutton);await key(surface,KEY_ESCAPE)
		check(menu.panel.visible and view.stage.visible and decisions.is_empty(),"First Escape restores Options and preserves the session")
		await click(surface,view.buttons.exitbutton);await click(surface,view.confirm_buttons.okbutton)
		if not local_allowed:
			check(decisions==[false] and not menu.panel.visible,"Server-vault Yes requests one direct leave")
			decisions.clear();continue
		check(decisions.is_empty() and view.confirmation.is_visible_in_tree() and view.confirm_body.text==ui.text.raw({"strRef":0xe393}),"Local-vault Yes opens the stock save-character decision")
		await click(surface,view.confirm_buttons.cancelbutton)
		check(decisions==[false] and not menu.panel.visible,"Second No leaves without saving the character")
		decisions.clear()
		menu.open(true);await click(surface,view.buttons.exitbutton);await click(surface,view.confirm_buttons.okbutton)
		await key(surface,KEY_ESCAPE)
		check(decisions==[false] and not menu.panel.visible,"Escape on the save prompt follows stock No and leaves")
		decisions.clear()
		menu.open(true);await click(surface,view.buttons.exitbutton);await click(surface,view.confirm_buttons.okbutton)
		await click(surface,view.confirm_buttons.okbutton)
		check(decisions==[true] and not menu.panel.visible and not ui.modal_order.has_live_top(),"Second Yes requests export before leave exactly once")
		decisions.clear()
		menu.open(true);await click(surface,view.buttons.exitbutton);await click(surface,view.confirm_buttons.okbutton)
		await pointer(surface,view.confirm_buttons.okbutton,true)
		menu.set_native_scope([7,3,77,99])
		await pointer(surface,view.confirm_buttons.okbutton,false)
		check(decisions.is_empty() and not menu.panel.visible,"A pressed save decision retires with its connection scope")
	menu.observe_lobby({"connected":true,"busy":false,"phase":"playing"})
func test_export_character_button(surface: SubViewport,ui,menu) -> void:
	var view=menu.native_frame
	var requests: Array=[]
	menu.export_requested.connect(func():requests.append("export"))
	check(view.captions.savecharbutton.text==ui.text.raw({"strRef":0x19a0}),"Save Character uses the installed runtime label")
	for local_allowed in [false,true]:
		menu.observe_lobby({"connected":true,"busy":false,"phase":"playing","localAllowed":local_allowed})
		menu.open(true);await frames()
		var before:=requests.size()
		await key(surface,KEY_ESCAPE)
		check(requests.size()==before and not menu.panel.visible,"Closing Options before Save Character issues no export")
		menu.open(true);await click(surface,view.buttons.savecharbutton)
		check(requests.size()==before+1 and not menu.panel.visible and not view.confirmation.visible,"Save Character directly exports and closes Options under either vault policy")
	menu.observe_lobby({"connected":true,"busy":true,"phase":"playing"})
	menu.open(true);await click(surface,view.buttons.savecharbutton)
	check(view.buttons.savecharbutton.disabled and requests.size()==2,"Busy session suppresses duplicate exports")
	menu.observe_lobby({"connected":false,"busy":false,"phase":"menu"})
	await click(surface,view.buttons.savecharbutton)
	check(view.buttons.savecharbutton.disabled and requests.size()==2,"Retired session has no export action")
	menu.dismiss()
func test_tooltip_shortcut(surface: SubViewport,ui,menu) -> void:
	var service=ui.key_bindings
	check(service.active.normal.values[97]==68,"Installed Tool Tip defaults to Tab")
	var highlight: Array=[]
	service.highlight_changed.connect(func(value):highlight.append(value))
	await key(surface,KEY_TAB)
	check(highlight==[true,false] and not service.highlighted,"Physical Tab changes Tool Tip on hold and releases it on key-up")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab2)
	var row: Button=editor.row_buttons.get("normal:97")
	if not check(is_instance_valid(row) and not row.disabled and editor.row_labels["normal:97"].text.text=="Tool Tip","Misc. page exposes the exact editable Tool Tip label"):return
	editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
	await key(surface,KEY_G)
	check(service.pending.normal.values[97]!=68 and service.active.normal.values[97]==68,"The Tool Tip remap is pending until Close")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	var saved:=ConfigFile.new()
	check(saved.load(service.path)==OK and int(saved.get_value("Keymapping","Action97",0))==service.active.normal.values[97],"Tool Tip uses the shared persisted keys")
	var reloaded:=preload("res://systems/native_key_bindings.gd").new()
	surface.add_child(reloaded);reloaded.configure(service.path);reloaded.install(service.table,service.language)
	check(reloaded.active.normal.values[97]==service.active.normal.values[97],"Tool Tip remap survives creating a fresh binding owner")
	reloaded.close();reloaded.free()
	highlight.clear();await key(surface,KEY_TAB);await key(surface,KEY_G)
	check(highlight==[true,false],"Only the assigned Tool Tip chord activates and releases highlighting")
	var edit:=LineEdit.new();surface.add_child(edit);edit.grab_focus()
	highlight.clear();await key(surface,KEY_G)
	check(highlight.is_empty(),"Typing the remapped key cannot activate the highlight")
	edit.release_focus();edit.free()
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	check(service.pending.normal.values[97]==68 and service.active.normal.values[97]!=68,"Defaults stages the original Tool Tip binding")
	await click(surface,editor.buttons.cancelbutton);await key(surface,KEY_O)
	check(service.active.normal.values[97]!=68,"Cancel keeps the saved Tool Tip binding")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	highlight.clear();await key(surface,KEY_TAB)
	check(service.active.normal.values[97]==68 and highlight==[true,false],"Close saves the restored Tool Tip default and reactivates Tab")
func test_rest_shortcut(surface: SubViewport,ui,menu) -> void:
	var desktop=ui.desktop
	var service=ui.key_bindings
	var actor: Dictionary=desktop.objects[desktop.actor_id]
	var actor_state: Dictionary=actor.get("playerState",{})
	var header: Dictionary=desktop.state
	desktop.state={"area":{"id":desktop.area_id,"fields":{"100":0}}}
	actor.playerState={"playerFlags":0}
	var sent: Array=[]
	desktop.request.connect(func(value):
		if value.get("kind")=="native-rest": sent.append(value))
	check(service.active.normal.values[107]==96,"Shipped Rest shortcut defaults to physical R")
	await key(surface,KEY_R)
	check(sent.size()==1 and sent[0].areaId==desktop.area_id and sent[0].actorId==desktop.actor_id and sent[0].generation==desktop.generation,"R sends one unchanged authoritative rest request in the playing scope")
	actor.playerState.playerFlags=0x1800
	await key(surface,KEY_R)
	check(sent.size()==1 and ui.chat.rows.back().system and ui.chat.rows.back().text==ui.text.raw({"strRef":7951}),"Replicated bit 12 stops the request and displays the installed exertion feedback")
	desktop.state.area.fields["100"]=1
	await key(surface,KEY_R)
	check(sent.size()==1 and ui.chat.rows.back().text==ui.text.raw({"strRef":10492}),"Area NoRest takes precedence over the exertion flag")
	var feedback_count: int=ui.chat.rows.size()
	desktop.party.request.emit({"kind":"rest"})
	check(sent.size()==1 and ui.chat.rows.size()==feedback_count+1 and ui.chat.rows.back().text==ui.text.raw({"strRef":10492}),"HUD Rest uses the same client restriction and localized feedback")
	desktop.state.area.fields["100"]=0
	actor.playerState.playerFlags=0x800
	await key(surface,KEY_R)
	check(sent.size()==2,"Other player flags do not block Rest once the server clears bit 12")
	desktop.state.area.id=-1
	await key(surface,KEY_R)
	check(sent.size()==2,"The old or missing area cannot issue a Rest request")
	desktop.state.area.id=desktop.area_id
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab1)
	var row: Button=editor.row_buttons.get("normal:107")
	if not check(is_instance_valid(row) and not row.disabled and editor.row_labels["normal:107"].text.text=="Rest","Game tab exposes the original editable Rest row"):return
	editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
	await key(surface,KEY_G)
	check(service.active.normal.values[107]==96 and service.pending.normal.values[107]!=96 and sent.size()==2,"Rest capture stages the new binding without issuing any command")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	var reloaded:=preload("res://systems/native_key_bindings.gd").new()
	surface.add_child(reloaded);reloaded.configure(service.path);reloaded.install(service.table,service.language)
	check(reloaded.active.normal.values[107]==service.active.normal.values[107],"Rest remap reloads from the persistent key profile")
	reloaded.close();reloaded.free()
	var edit:=LineEdit.new();surface.add_child(edit);edit.grab_focus()
	await key(surface,KEY_G);edit.release_focus();edit.free()
	await key(surface,KEY_R)
	check(sent.size()==2,"Text focus and the retired default cannot send Rest")
	ui.set_gameplay_visible(false);await key(surface,KEY_G)
	check(sent.size()==2,"Rest is suppressed during gameplay retirement")
	desktop.generation+=1;ui.generation=desktop.generation;ui.set_gameplay_visible(true)
	await key(surface,KEY_G)
	check(sent.size()==3 and sent.back().generation==desktop.generation,"The remapped key works after readmission with the new gameplay scope")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	check(service.active.normal.values[107]!=96 and service.pending.normal.values[107]==96,"Defaults stages the installed Rest chord")
	await click(surface,editor.buttons.cancelbutton);await key(surface,KEY_O)
	check(service.active.normal.values[107]!=96,"Cancel preserves the saved Rest binding")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O);await key(surface,KEY_R)
	check(service.active.normal.values[107]==96 and sent.size()==4,"Close saves the restored default and R sends Rest again")
	desktop.state=header;actor.playerState=actor_state
func test_screen_capture_shortcut(surface: SubViewport,ui,menu) -> void:
	var service=ui.key_bindings
	check(service.active.normal.values[94]==48,"Installed Screen Capture action defaults to Print Screen")
	var calls: Array=[]
	service.screen_capture_requested.connect(func():calls.append(true))
	await key(surface,KEY_PRINT)
	check(calls.size()==1,"Physical Print Screen schedules one capture on the press only")
	await key(surface,KEY_O);await key(surface,KEY_PRINT)
	check(menu.playing_options_active and calls.size()==2,"Screen Capture is available while gameplay Options owns the screen")
	await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab2)
	var row: Button=editor.row_buttons.get("normal:94")
	if not check(is_instance_valid(row) and not row.disabled and editor.row_labels["normal:94"].text.text=="Screen Capture","Misc. page exposes the installed Screen Capture action"):return
	editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
	await key(surface,KEY_G)
	check(calls.size()==2 and service.active.normal.values[94]==48 and service.pending.normal.values[94]!=48,"Capturing a new binding stages it without taking a screenshot")
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O)
	var reloaded:=preload("res://systems/native_key_bindings.gd").new()
	surface.add_child(reloaded);reloaded.configure(service.path);reloaded.install(service.table,service.language)
	check(reloaded.active.normal.values[94]==service.active.normal.values[94],"Screen Capture's custom input reloads from the shared profile")
	reloaded.close();reloaded.free()
	await key(surface,KEY_PRINT)
	var edit:=LineEdit.new();surface.add_child(edit);edit.grab_focus()
	await key(surface,KEY_G);edit.release_focus();edit.free()
	check(calls.size()==2,"Text focus and the retired Print Screen chord leave capture idle")
	await key(surface,KEY_G);check(calls.size()==3,"The remapped key schedules a real capture request")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	check(service.pending.normal.values[94]==48 and service.active.normal.values[94]!=48,"Defaults stages the original capture chord")
	await click(surface,editor.buttons.cancelbutton);await key(surface,KEY_O)
	check(service.active.normal.values[94]!=48,"Cancel retains the current capture chord")
	await key(surface,KEY_O);await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.defaultbutton)
	await click(surface,editor.buttons.closebutton);await key(surface,KEY_O);await key(surface,KEY_PRINT)
	check(service.active.normal.values[94]==48 and calls.size()==4,"Close commits the restored physical Print Screen chord")
func test_gui_options_shortcuts(surface: SubViewport,ui,menu) -> void:
	menu.dismiss()
	ui.process_mode=Node.PROCESS_MODE_INHERIT
	menu.options_key_query=func():return ui.presentation_admitted
	menu.playing_options_changed.connect(ui.set_playing_options_active)
	var service=ui.key_bindings
	check(service.active.normal.values[61]==86 and service.active.normal.values[70]==93,"Installed Keymap defaults are H for GUI and O for Options")
	var manager=ui.nui.view
	var frame:={"kind":"nui-frame","windowId":41,"version":1,"rootId":-1,"title":"Fixture NUI","closable":true,"collapsible":false,"collapsed":false,"header":true,"transparent":false,"border":true,"acceptsInput":true,"resizable":false,"geometry":{"x":30,"y":40,"w":220,"h":100}}
	manager.receive(frame)
	manager.receive({"kind":"nui-commit","windowId":41,"version":1})
	var nui_window: Control=manager.windows[41]
	var nui_inputs: Array=[]
	manager.request.connect(func(message):nui_inputs.append(message))
	await frames()
	check(ui.layer.visible and nui_window.is_visible_in_tree() and ui.blocks_pointer(Vector2(70,80)),"Admitted HUD and real NUI window present before toggling")
	await key(surface,KEY_H)
	check(ui.presentation_admitted and ui.gui_suspended and not ui.layer.visible and not nui_window.is_visible_in_tree() and not ui.blocks_pointer(Vector2(70,80)),"Physical H suspends the existing HUD and NUI and releases pointer blocking")
	await click(surface,nui_window.close)
	check(nui_inputs.is_empty(),"Suspended NUI cannot receive a click")
	frame.version=2;frame.title="Updated while hidden"
	manager.receive(frame)
	manager.receive({"kind":"nui-commit","windowId":41,"version":2})
	check(manager.windows[41]==nui_window and not nui_window.is_visible_in_tree(),"Server NUI update retains the same suspended window")
	var echo:=InputEventKey.new();echo.keycode=KEY_H;echo.physical_keycode=KEY_H;echo.pressed=true;echo.echo=true;surface.push_input(echo,true)
	check(ui.gui_suspended,"OS repeat leaves GUI suspension unchanged")
	await key(surface,KEY_H)
	check(ui.layer.visible and nui_window.is_visible_in_tree() and nui_window.title.text=="Updated while hidden","Second H restores HUD and latest installed NUI state")
	var edit:=LineEdit.new();surface.add_child(edit);edit.grab_focus()
	await key(surface,KEY_H);await key(surface,KEY_O)
	check(ui.layer.visible and not menu.playing_options_active,"Text entry protects both physical chords")
	edit.release_focus();edit.free()
	await key(surface,KEY_H)
	await key(surface,KEY_O)
	check(menu.playing_options_active and menu.panel.visible and not ui.layer.visible,"O opens Options while GUI is manually hidden")
	await key(surface,KEY_H)
	check(menu.panel.visible and not ui.layer.visible,"H is ignored while the Options context owns input")
	await key(surface,KEY_O)
	check(not menu.playing_options_active and not menu.panel.visible and ui.layer.visible and nui_window.is_visible_in_tree(),"Second O closes Options and restores the HUD and NUI")
	await key(surface,KEY_O)
	await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	check(menu.playing_options_active and editor.visible and not ui.layer.visible,"Options retains suspension while the key editor is the active child")
	await click(surface,editor.buttons.tab1)
	var options_row: Button=editor.row_buttons.get("normal:70")
	if check(is_instance_valid(options_row) and not options_row.disabled and editor.row_labels["normal:70"].text.text=="Options","Original Game tab has editable Options"):
		editor.scroller.scroll_vertical=maxi(0,int(options_row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,options_row)
		await key(surface,KEY_Y)
		check(service.active.normal.values[70]==93 and service.pending.normal.values[70]!=93,"Physical capture stages Options remap without changing live input")
	await click(surface,editor.buttons.tab2)
	var h_row: Button=editor.row_buttons.get("normal:61")
	if check(is_instance_valid(h_row) and not h_row.disabled and editor.row_labels["normal:61"].text.text=="Hide/Show GUI","Original Misc. tab has editable Hide/Show GUI"):
		editor.scroller.scroll_vertical=maxi(0,int(h_row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,h_row)
		await key(surface,KEY_U)
		check(service.active.normal.values[61]==86 and service.pending.normal.values[61]!=86,"Physical capture stages H remap without applying it")
	await key(surface,KEY_O)
	check(not editor.visible and not menu.playing_options_active and ui.layer.visible and service.active.normal.values[61]==86,"Options shortcut closes the child and discards its pending draft")
	var prefs:=preload("res://systems/native_render_settings.gd").new()
	surface.add_child(prefs);prefs.setup(service.path+".settings.cfg",service.path,false)
	var stock:=preload("res://systems/native_stock_options.gd").new()
	surface.add_child(stock);stock.setup(prefs,service.path)
	menu.options_requested.connect(stock.open)
	stock.visibility_changed.connect(func():
		if not stock.visible: menu.child_closed())
	var close_child:=func(active: bool):
		if not active and stock.visible:stock.hide()
	menu.playing_options_changed.connect(close_child)
	await key(surface,KEY_O)
	await click(surface,menu.native_frame.buttons.gamebutton)
	check(menu.playing_options_active and not menu.panel.visible and stock.visible and not ui.layer.visible,"Game Options inherits the root suspension while its settings are visible")
	await key(surface,KEY_O)
	check(not stock.visible and not menu.playing_options_active and ui.layer.visible,"Second Options press closes Game Options and restores gameplay")
	menu.options_requested.disconnect(stock.open);menu.playing_options_changed.disconnect(close_child);stock.free();prefs.free()
	var transaction: int=service.begin()
	check(service.assign("normal",61,{"key":KEY_U,"modifiers":0},transaction) and service.assign("normal",70,{"key":KEY_Y,"modifiers":0},transaction) and service.commit(transaction),"Both remaps persist through the existing key owner")
	await key(surface,KEY_H);await key(surface,KEY_O)
	check(ui.layer.visible and not menu.playing_options_active,"Old defaults do not activate remapped shortcuts")
	await key(surface,KEY_U)
	check(ui.gui_suspended and not ui.layer.visible,"Saved GUI remap takes effect immediately")
	ui.set_gameplay_visible(false)
	await key(surface,KEY_U);await key(surface,KEY_Y)
	check(not ui.presentation_admitted and ui.gui_suspended and not menu.playing_options_active,"Loading rejects both runtime shortcuts without losing existing GUI state")
	ui.set_gameplay_visible(true)
	await key(surface,KEY_Y)
	check(menu.playing_options_active and not ui.layer.visible,"Options remap opens after area admission while the GUI remains suspended")
	await key(surface,KEY_Y)
	check(not menu.playing_options_active and ui.layer.visible,"Options remap restores ordinary gameplay")
	var fresh=service.get_script().new()
	surface.add_child(fresh);fresh.configure(service.path);fresh.install(service.table,service.language)
	check(fresh.active.normal.values[61]==service.active.normal.values[61] and fresh.active.normal.values[70]==service.active.normal.values[70],"Fresh binding owner reads both saved remaps")
	fresh.queue_free()
	transaction=service.begin();service.defaults(transaction)
	check(service.commit(transaction) and service.active.normal.values[61]==86 and service.active.normal.values[70]==93,"Committing Defaults restores both shipped chords")
	await key(surface,KEY_H);await key(surface,KEY_O);await key(surface,KEY_O)
	check(ui.layer.visible and not menu.playing_options_active and nui_window.is_visible_in_tree(),"Restored shipped defaults reach the same production input path")
func test_self_radial_shortcut(surface: SubViewport,ui,menu) -> void:
	var desktop=ui.desktop
	var wheel=desktop.radial
	var service=ui.key_bindings
	var actor:={"id":42,"objectType":5,"areaId":77,"replicated":{"field8D4":128,"field8D6":0,"field8E0":0,"position":[1,2,3],"stats":{"classes":[{"id":4,"level":1}]}}}
	ui.controlled_id=42;desktop.actor_id=42;desktop.area_id=77;desktop.generation=1
	surface.size=Vector2i(1101,801)
	await frames()
	check(service.active.normal.values[62]==53,"Installed Game keymap defaults self radial to Numpad 0")
	await key(surface,KEY_KP_0)
	check(not wheel.active,"Self radial requires a controlled creature")
	desktop.objects[42]=actor
	var attempts: Array=[]
	desktop.request.connect(func(message):
		if message.get("kind")=="radial-open" or message.get("panel")=="context-attempt":attempts.append(message))
	var motion:=InputEventMouseMotion.new();motion.position=Vector2(220,230);motion.global_position=motion.position
	surface.push_input(motion,true)
	wheel.use_screen_center=true
	await key(surface,KEY_KP_0)
	check(wheel.active and wheel.origin==Vector2(550,400) and desktop.radial_target==42 and desktop.world_radial_coverage.get("origin")=="keyboard","Physical Numpad 0 opens the local self radial at the stock integer viewport center")
	check(attempts.is_empty() and desktop.radial_entries.has(7),"Keyboard self radial uses the self menu without sending a world GUI26 attempt")
	var request_id: int=wheel.request_id
	await key(surface,KEY_KP_0)
	check(wheel.active and wheel.request_id==request_id,"Repeated shortcut cannot replace an active radial")
	await key(surface,KEY_ESCAPE)
	check(not wheel.active,"Native wheel Escape retires the keyboard-opened radial")
	ui.mouse_cursor.set_hardware_enabled(false)
	await key(surface,KEY_KP_0)
	check(wheel.active and ui.mouse_cursor.software_anchor==Vector2(550,400),"Stock software cursor mode keeps the logical pointer at the same self-radial center")
	surface.push_input(motion,true);await frames()
	check(ui.mouse_cursor.software_anchor==null,"The software cursor returns to actual pointer input on mouse motion")
	await key(surface,KEY_ESCAPE)
	ui.mouse_cursor.set_hardware_enabled(true)
	var item_context=ui.inventory.item_context
	var item_wheel=item_context.wheel
	item_wheel.set_drawer_style(true)
	ui.inventory.objects[1]={"id":1,"objectType":6,"item":{"baseItem":1,"stackSize":1,"name":{"text":"Fixture item"}}}
	item_context.open_quickbar(1,Vector2(500,400),func():return true,Callable())
	await key(surface,KEY_KP_0)
	check(item_wheel.active and not wheel.active,"An active item wheel blocks opening the self radial")
	await key(surface,KEY_KP_5)
	check(not item_wheel.active and item_context.selection.is_empty(),"The real item context accepts the shared stock Back shortcut")
	item_wheel.set_drawer_style(false)
	item_context.cancel()
	desktop.target={"type":45}
	await key(surface,KEY_KP_0)
	check(not wheel.active and desktop.target=={"type":45},"Action62 cannot interrupt existing script targeting")
	desktop.target.clear()
	var edit:=LineEdit.new();surface.add_child(edit);edit.grab_focus()
	await key(surface,KEY_KP_0)
	check(not wheel.active,"Focused text entry receives its numeric key without opening a radial")
	edit.release_focus();edit.free()
	await key(surface,KEY_O)
	await key(surface,KEY_KP_0)
	check(menu.playing_options_active and not wheel.active,"Active gameplay Options modal blocks the self radial")
	await click(surface,menu.native_frame.buttons.controlsbutton)
	var editor=menu.key_owner
	await click(surface,editor.buttons.tab1)
	var directions := ["Bottom Left","Bottom","Bottom Right","Left","Back","Right","Top Left","Top","Top Right"]
	var remaps := [KEY_B,KEY_F,KEY_G,KEY_J,KEY_K,KEY_L,KEY_N,KEY_U,KEY_V]
	for index in directions.size():
		var id:="normal:%d" % (47+index)
		var direction_button: Button=editor.row_buttons.get(id)
		if not check(is_instance_valid(direction_button) and not direction_button.disabled and editor.row_labels[id].text.text=="Radial Menu "+directions[index] and service.active.normal.values[47+index]==54+index,"Game keymap enables original radial action "+directions[index]):continue
		editor.scroller.scroll_vertical=maxi(0,int(direction_button.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,direction_button)
		await key(surface,remaps[index])
		check(editor.row_labels[id].binding.text==OS.get_keycode_string(remaps[index]) and service.active.normal.values[47+index]==54+index,"Physical row capture stages the selected radial direction "+directions[index])
	await click(surface,editor.buttons.defaultbutton)
	var row: Button=editor.row_buttons.get("normal:62")
	if check(is_instance_valid(row) and not row.disabled and editor.row_labels["normal:62"].text.text=="Radial Menu on Self","Installed Game tab exposes the exact editable self radial label"):
		editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
		await key(surface,KEY_Y)
		check(service.pending.normal.values[62]!=53 and service.active.normal.values[62]==53,"Real self radial capture stages the mapping")
		await click(surface,editor.buttons.cancelbutton)
		check(service.active.normal.values[62]==53 and service.pending.is_empty(),"Cancel abandons the staged self radial mapping")
		await click(surface,menu.native_frame.buttons.controlsbutton);await click(surface,editor.buttons.tab1)
		row=editor.row_buttons["normal:62"]
		editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
		await key(surface,KEY_Y)
		await click(surface,editor.buttons.closebutton)
		check(service.active.normal.values[62]!=53 and service.pending.is_empty(),"Physical Close commits the self radial key")
		await key(surface,KEY_O)
		await key(surface,KEY_KP_0)
		check(not wheel.active,"Old self radial binding becomes inactive after commit")
		await key(surface,KEY_Y)
		check(wheel.active and wheel.origin==Vector2(550,400),"Committed self radial binding opens the actual self radial")
		await key(surface,KEY_ESCAPE)
		var fresh=service.get_script().new();surface.add_child(fresh);fresh.configure(service.path);fresh.install(service.table,service.language)
		check(fresh.active.normal.values[62]==service.active.normal.values[62],"Fresh key owner reloads the saved self radial binding")
		fresh.free()
		var draft: int=service.begin();service.defaults(draft)
		check(service.commit(draft) and service.active.normal.values[62]==53,"Committed Defaults restores the shipped self radial binding")
		await key(surface,KEY_KP_0)
		check(wheel.active and wheel.origin==Vector2(550,400),"Restored Numpad 0 reaches the same production opener")
	wheel.reset()
func test_focus_loss_option(surface: SubViewport,ui,menu,profile_path: String) -> void:
	var settings:=StockOptions.ClientOptions.new(); surface.add_child(settings); settings.setup(profile_path,"")
	var stock:=StockOptions.new(); surface.add_child(stock); stock.setup(settings,"")
	menu.dismiss(); menu.options_requested.connect(stock.open)
	var requests: Array[Dictionary]=[]
	var watch:=func(message: Dictionary): requests.append(message)
	ui.request.connect(watch)
	for admission in [0,1,2]:
		ui.set_gameplay_visible(false)
		if admission==0:
			stock.open()
		else:
			menu.set_native_scope([admission,admission,55,42])
			menu.observe_lobby({"connected":true,"busy":false,"phase":"playing"})
			ui.set_gameplay_visible(true); menu.open(true); await frames()
			await click(surface,menu.native_frame.buttons.gamebutton)
		await frames()
		var toggle: CheckBox=stock.controls.focus_loss
		var reason: Label=stock.controls.focus_loss_reason
		check(toggle.is_visible_in_tree() and toggle.disabled and reason.is_visible_in_tree() and reason.text=="Single-player only","Focus-loss pause displays the restriction in scope %d"%admission)
		var request_count:=requests.size()
		var initially_paused:=paused
		await click(surface,toggle)
		await key(surface,KEY_SPACE)
		surface.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		surface.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
		await frames()
		check(stock.visible and not toggle.has_focus() and not toggle.button_pressed and paused==initially_paused and requests.size()==request_count,"Focus changes and disabled input leave the multiplayer owner unchanged in scope %d"%admission)
		await click(surface,stock.controls.save)
		check(not FileAccess.file_exists(profile_path),"Disabled focus-loss pause never saves a preference in scope %d"%admission)
	ui.request.disconnect(watch)
	menu.options_requested.disconnect(stock.open)
	stock.free(); settings.free()

func test_stock_options_escape(surface: SubViewport,ui,menu,profile_path: String) -> void:
	var settings:=StockOptions.ClientOptions.new(); surface.add_child(settings); settings.setup(profile_path,"")
	var stock:=StockOptions.new(); surface.add_child(stock); stock.setup(settings,"")
	menu.dismiss(); menu.options_requested.connect(stock.open)
	var previous_escape: Callable=menu.escape_override
	menu.escape_override=func(): return stock.visible and stock.escape()
	stock.visibility_changed.connect(func():
		if not stock.visible: menu.child_closed())
	menu.set_native_scope([3,3,55,42])
	menu.observe_lobby({"connected":true,"busy":false,"phase":"playing"})
	ui.set_gameplay_visible(true); menu.open(true); await frames()
	await click(surface,menu.native_frame.buttons.gamebutton)
	stock.controls.categories.current_tab=2
	await frames()
	var toggle: CheckBox=stock.controls.mouseover_feedback
	await click(surface,toggle)
	check(stock.visible and not settings.mouseover_feedback_enabled and not settings.stock_edit_originals.is_empty(),"The real in-game Game Options button opens a staged transaction with live preview")
	await key(surface,KEY_ESCAPE)
	check(settings.mouseover_feedback_enabled and settings.stock_edit_originals.is_empty() and not FileAccess.file_exists(profile_path),"Escape rolls back the live preview without writing a preference")
	check(not stock.visible and menu.panel.visible and menu.playing_options_active,"Closing Game Options restores the exact parent Options lifetime")
	menu.escape_override=previous_escape
	menu.options_requested.disconnect(stock.open)
	stock.free(); settings.free()

func run() -> void:
	var args: Dictionary={}
	for arg in OS.get_cmdline_user_args():
		var pair:=arg.trim_prefix("--").split("=",true,1)
		if pair.size()==2:args[pair[0]]=pair[1]
	if not args.has_all(["report","install"]) or FileAccess.file_exists(args.report):quit(2);return
	var catalog:=Catalog.new();check(catalog.mount_install(args.install),"Installed Video/Key source resources mount read-only")
	var surface:=SubViewport.new();surface.size=Vector2i(1100,800);surface.disable_3d=true;surface.gui_disable_input=false;surface.handle_input_locally=true;surface.render_target_update_mode=SubViewport.UPDATE_DISABLED;root.add_child(surface);surface.notify_mouse_entered()
	var ui=make_ui(surface,catalog,args.install,args.report)
	var painter:=Painter.new();painter.art=SourceFixture.ControlledArt.new();painter.fonts=ReadyFonts.new();painter.add_child(painter.art);painter.add_child(painter.fonts);surface.add_child(painter)
	check(ui.text.base.open_file(str(args.install).path_join("lang/en/data/dialog.tlk")),"Actual installed TLK captions open")
	ui.key_bindings.install(Table.new().parse(catalog.read_resource("keymap",2017).get_string_from_ascii()),ui.text.base.language)
	# The parent fixture pauses the world. Keep the actual capture owner active.
	ui.key_bindings.process_mode=Node.PROCESS_MODE_ALWAYS
	check(ui.key_bindings.bindings_ready,"Actual installed Keymap supplies the existing transaction owner")
	var settings:=TestSettings.new();surface.add_child(settings)
	var witness:=InputWitness.new();surface.add_child(witness)
	var menu:=MainMenu.new();surface.add_child(menu);menu.layout_path="";menu.window_settings=settings;menu.key_bindings=ui.key_bindings;menu.playing_query=func():return true;menu.connection_query=func():return true
	menu.set_modal_order(ui.modal_order,ui.modal_surfaces)
	menu.configure_native(painter,ui.text,catalog,str(args.report)+".source-cache",[1,1,55,42]);menu.observe_lobby({"connected":true,"busy":false,"phase":"playing"})
	var video=menu.video_owner;var editor=menu.key_owner
	check(ui.modal_order.snapshot().records.is_empty() and video.modal_lease.ticket.is_empty() and editor.modal_lease.ticket.is_empty(),"Configure/prewarm creates no Video/Key modal membership")
	var loaded:=check(await ready(menu.native_frame) and await ready(video) and await ready(editor),"Actual original menu, Video and Key geometry prepare through existing model workers")
	check(ui.modal_order.snapshot().records.is_empty(),"Asynchronous source completion still creates no modal lifetime")
	var popup_canvas:=CanvasLayer.new();popup_canvas.layer=101;surface.add_child(popup_canvas)
	var info:=SourcePopup.new();info.configure_mode(true);popup_canvas.add_child(info);info.position=Vector2(20,20);info.configure(painter,ui.text,catalog,str(args.report)+".info-cache");info.set_modal_order(ui.modal_order);ui.modal_surfaces.bind_layer(info,popup_canvas);info.start()
	var popup_loaded:=check(await ready(info),"Actual installed information popup prepares independently")
	var wheel:=Wheel.new();surface.add_child(wheel);wheel.set_modal_owner(ui.modal_order,func(id):
		if wheel.request_id!=id:return false
		wheel.reset();return true)
	ui.modal_surfaces.bind_layer(wheel,wheel);wheel.set_process_input(true)
	if loaded and popup_loaded:
		wheel_open(wheel);action_menu(wheel);menu.open(true);await frames()
		check(not wheel.active and wheel.is_processing_input() and menu.modal_lease.admits(),"Logical Options open retires prior radial with its real input processing enabled")
		var actions: Array=[]
		menu.native_frame.action_requested.connect(func(tag): actions.append(tag))
		for tag in ["loadbutton","savebutton"]:
			var local_host_action: Button=menu.native_frame.buttons[tag]
			check(local_host_action.is_visible_in_tree() and local_host_action.disabled and not local_host_action.tooltip_text.is_empty(),"Connected Options shows the disabled local-host control and its reason "+tag)
			await click(surface,local_host_action)
		check(actions.is_empty() and menu.panel.visible,"Neither disabled local-host control emits an action or closes Options")
		var returns: Array=[]
		var resume_observer:=func(value):
			returns.append(value);ui.set_playing_options_active(value)
		menu.playing_options_changed.connect(resume_observer)
		ui.set_playing_options_active(true)
		for tag in ["resumegamebutton","xbutton","escape"]:
			returns.clear()
			if tag=="escape":await key(surface,KEY_ESCAPE)
			else:await click(surface,menu.native_frame.buttons[tag])
			check(not menu.panel.visible and menu.modal_lease.ticket.is_empty() and not menu.playing_options_active and ui.layer.visible and returns==[false],"Options "+tag+" restores gameplay exactly once")
			menu.open(true);await frames()
		menu.playing_options_changed.disconnect(resume_observer)
		ui.set_playing_options_active(false)
		await click(surface,menu.native_frame.buttons.videooptionsbutton)
		check(video.visible and not menu.panel.visible and video.modal_lease.admits() and video.modal_lease.ticket.owner==video.get_instance_id(),"Physical Video click replaces parent membership with actual Video Control")
		var first: Dictionary=video.modal_lease.ticket.duplicate(true);var rows: Array=ui.modal_order.snapshot().records
		menu.set_modal_order(ui.modal_order,ui.modal_surfaces);video.settings_changed();video.prepared.emit()
		check(video.modal_lease.ticket==first and ui.modal_order.snapshot().records==rows,"Setup/settings/duplicate prepared boundaries never promote or replace an open Video lifetime")
		var before: float=video.pending_scale;await click(surface,video.buttons.intupbutton)
		check(video.pending_scale>before and settings.applies==0,"Actual source scale arrow edits only pending state")
		video.arrow=1;video.held["applybutton"]=video.revision;video.dragging=true
		info.set_context({"ready":true,"name":"Modal fixture","description":"Received help"},ui.text,painter.art,[1]);info.open();await frames()
		check(not video.modal_lease.admits() and video.arrow==0 and video.held.is_empty() and not video.dragging and info.available(),"Higher actual popup synchronously retires only private Video held/repeat/drag input")
		await click(surface,video.buttons.applybutton)
		check(video.visible and info.wanted and settings.applies==0 and not menu.panel.visible,"Physical lower Video Apply cannot act through a live higher popup")
		var escape:=InputEventKey.new();escape.keycode=KEY_ESCAPE;escape.pressed=true;menu._input(escape);menu._unhandled_key_input(escape)
		check(video.visible and not menu.panel.visible and info.wanted,"Hidden parent Escape paths cannot dismiss or reopen a lower Video owner")
		await click(surface,info.buttons.closebutton)
		check(video.modal_lease.admits() and video.modal_lease.ticket==first,"Physical top Close restores the same lower Video lifetime")
		await click(surface,video.buttons.applybutton)
		check(settings.applies==1 and video.applied and video.visible,"Admitted physical Apply retains existing transaction semantics")
		await key(surface,KEY_ESCAPE)
		check(not video.visible and video.modal_lease.ticket.is_empty() and menu.panel.visible and menu.modal_lease.admits() and settings.commits==1,"Physical Escape retires Video, commits already-applied value and restores parent once")
		await click(surface,menu.native_frame.buttons.controlsbutton)
		check(editor.visible and editor.modal_lease.admits() and not menu.panel.visible and ui.key_bindings.valid_transaction(editor.ticket),"Physical Controls click registers actual Key owner and keeps original pending transaction")
		var key_ticket: Dictionary=editor.modal_lease.ticket.duplicate(true)
		await click(surface,editor.buttons.tab1)
		check(editor.page==1 and editor.row_buttons.has("hotbar:0"),"Actual key tab exposes the existing editable hotbar rows")
		var row: Button=editor.row_buttons["hotbar:0"];editor.scroller.scroll_vertical=maxi(0,int(row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,row)
		check(ui.key_bindings.capturing,"Physical source row enters the existing key capture owner")
		var pending: Dictionary=ui.key_bindings.pending.duplicate(true);var transaction: int=editor.ticket
		info.open();await frames()
		check(not editor.modal_lease.admits() and not ui.key_bindings.capturing and ui.key_bindings.valid_transaction(transaction) and ui.key_bindings.pending==pending,"Higher popup cancels private capture without discarding or committing the key transaction")
		var movement:=witness.movement;await key(surface,KEY_W)
		check(witness.movement==movement+1 and ui.key_bindings.pending==pending,"Off-menu movement still passes and lower Key capture cannot steal or assign it")
		menu._input(escape);menu._unhandled_key_input(escape)
		check(editor.visible and not menu.panel.visible and info.wanted,"Lower Key owner and hidden parent cannot consume higher popup Escape")
		await click(surface,info.buttons.closebutton)
		check(editor.modal_lease.admits() and editor.modal_lease.ticket==key_ticket,"Physical top Close restores the exact Key lifetime")
		await key(surface,KEY_ESCAPE)
		check(not editor.visible and editor.modal_lease.ticket.is_empty() and ui.key_bindings.pending.is_empty() and menu.panel.visible,"Admitted Key Escape preserves original discard and parent return semantics")
		await click(surface,menu.native_frame.buttons.controlsbutton)
		var camera_actions := [37,38,39,40,41,42,56,57,58,59,60]
		var camera_labels := ["Rotate Camera Left","Rotate Camera Right","Zoom Camera In","Zoom Camera Out","Camera Up","Camera Down","Zoom in full","Zoom out full","Camera up full","Camera down full","Toggle Camera Mode"]
		var camera_defaults := [40,41,42,43,44,45,51,52,49,50,64]
		var camera_remaps := [KEY_H,KEY_J,KEY_K,KEY_L,KEY_B,KEY_Y,KEY_X,KEY_U,KEY_M,KEY_C,KEY_V]
		for index in camera_actions.size():
			var action: int=camera_actions[index]
			var id := "normal:%d" % action
			var camera_row: Button=editor.row_buttons.get(id)
			if not check(is_instance_valid(camera_row) and not camera_row.disabled and editor.row_labels[id].text.text==camera_labels[index],"Original Move/Cam tab exposes "+camera_labels[index]):continue
			editor.scroller.scroll_vertical=maxi(0,int(camera_row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,camera_row)
			await key(surface,camera_remaps[index])
			check(editor.row_labels[id].binding.text==OS.get_keycode_string(camera_remaps[index]) and ui.key_bindings.active.normal.values[action]==camera_defaults[index],"Pointer capture stages an editable binding for "+camera_labels[index])
		var drive_labels:=["Drive Mode Step Left","Drive Mode Step Right","Drive Mode Forward","Drive Mode Forward Run","Drive Mode Backward","Drive Mode Left","Drive Mode Right"]
		var drive_defaults:=[95,83,0,101,97,79,82]
		var drive_remaps:=[KEY_G,KEY_I,KEY_N,KEY_T,KEY_F,KEY_P,KEY_R]
		for index in drive_labels.size():
			var id:="normal:%d"%(87+index)
			var drive_row: Button=editor.row_buttons.get(id)
			if not check(is_instance_valid(drive_row) and not drive_row.disabled and editor.row_labels[id].text.text==drive_labels[index],"Original Move/Cam row exposes "+drive_labels[index]):continue
			editor.scroller.scroll_vertical=maxi(0,int(drive_row.position.y-editor.scroller.size.y*0.5));await frames();await click(surface,drive_row)
			await key(surface,drive_remaps[index])
			check(editor.row_labels[id].binding.text==OS.get_keycode_string(drive_remaps[index]) and ui.key_bindings.active.normal.values[87+index]==drive_defaults[index],"Pointer capture stages "+drive_labels[index])
		await key(surface,KEY_ESCAPE)
		await click(surface,menu.native_frame.buttons.controlsbutton);var stale: Dictionary=editor.modal_lease.ticket.duplicate(true);menu.set_native_scope([2,2,77,99]);await frames()
		check(not editor.visible and editor.modal_lease.ticket.is_empty() and not ui.modal_order.retire(stale) and ui.key_bindings.pending.is_empty(),"Scope retirement invalidates exact old Key lifetime and its pending transaction")
		menu.open(true);await click(surface,menu.native_frame.buttons.videooptionsbutton)
		check(video.modal_lease.ticket!=first and video.modal_lease.ticket.scope==[2,2,77,99],"Reopened Video obtains a fresh exact scope instead of reusing an old ticket")
		check(not ui.modal_order.snapshot().membership_available,"Additional verified owners do not silently claim complete53/2 membership")
		await test_gui_options_shortcuts(surface,ui,menu)
		await test_self_radial_shortcut(surface,ui,menu)
		await test_quick_chat_shortcut(surface,ui,menu)
		await test_inventory_tab_shortcuts(surface,ui,menu)
		await test_inventory_shortcut(surface,ui,menu)
		await test_spells_shortcut(surface,ui,menu)
		await test_hud_panel_shortcuts(surface,ui,menu)
		await test_tooltip_shortcut(surface,ui,menu)
		await test_rest_shortcut(surface,ui,menu)
		await test_screen_capture_shortcut(surface,ui,menu)
		await test_exit_confirmations(surface,ui,menu)
		await test_export_character_button(surface,ui,menu)
		await test_focus_loss_option(surface,ui,menu,str(args.report)+".focus.cfg")
		await test_stock_options_escape(surface,ui,menu,str(args.report)+".transaction.cfg")
	menu.dismiss();menu.detach_native();menu.free();wheel.reset();wheel.free();info.close();info.free();popup_canvas.free();settings.free();witness.free();painter.close();painter.free();ui.close();ui.free();surface.queue_free();await frames(4)
	var result:={"success":failures.is_empty(),"checks":checks,"failures":failures,"scope":"Actual installed menu/Video/Key and popup geometry, physical pointer/key and existing transaction owners; lower radial input remains enabled; controlled rasters/fonts and authored display-mode provider; no original pixels, server, monitor changes or complete modal membership claim","gameServerConnections":0,"gpu":false,"nativeBuilds":0}
	var file:=FileAccess.open(args.report,FileAccess.WRITE);file.store_string(JSON.stringify(result,"  ")+"\n");file.close();print("NATIVE_MODAL_OPTIONS ",JSON.stringify(result));quit(0 if failures.is_empty() else 1)
