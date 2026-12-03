extends "res://tests/native_portrait_chooser_test.gd"
const Desktop=preload("res://systems/native_game_desktop.gd")
const Gameplay=preload("res://systems/native_gameplay_ui.gd")
const Context=preload("res://systems/native_quickbar_context.gd")
const Quickbar=preload("res://systems/server_quickbar.gd")
const QuickbarFrame=preload("res://systems/native_quickbar_frame.gd")
const KeyBindings=preload("res://systems/native_key_bindings.gd")
class DialogArt extends HeadlessArt:
	func close() -> void:pass
class TestInventory extends RefCounted:
	var frame_skin
	var closed:=false
	func close() -> void:closed=true;frame_skin.close()
class QuickbarPainter extends RefCounted:
	var art: HeadlessArt
	var fonts: HeadlessFonts
	func button(target: Button,entry: Dictionary,parent: Control,_models: Dictionary,_focus: bool) -> void:
		if target.get_parent()!=parent: target.reparent(parent,false)
		target.text=""
		target.focus_mode=Control.FOCUS_NONE
		var rect: Rect2=entry.rect
		target.position=rect.position
		target.size=rect.size
var sent: Array=[]
var chat_sent: Array=[]
var timeline: Array=[]
func key_event(code: int,pressed: bool,shift: bool=false,ctrl: bool=false) -> void:
	var event:=InputEventKey.new()
	event.keycode=code; event.physical_keycode=code; event.pressed=pressed
	event.shift_pressed=shift; event.ctrl_pressed=ctrl
	surface.push_input(event,true); await frames()
func key(code: int,shift: bool=false,ctrl: bool=false) -> void:
	for pressed in [true,false]: await key_event(code,pressed,shift,ctrl)
func exercise_quickbar_reset() -> Array:
	var bar:=Quickbar.new()
	surface.add_child(bar); bar.setup()
	var activations: Array=[]
	var observations: Array=[]
	bar.request.connect(func(message): activations.append(message))
	var rows: Array=[]
	for index in 36:
		rows.append({"empty":false,"label":"Shortcut %d"%index,"enabled":true,"uses":null})
	var view:=100
	for test in [[KEY_SHIFT,12],[KEY_CTRL,24]]:
		var modifier:=int(test[0]); var offset:=int(test[1])
		var shift:=modifier==KEY_SHIFT; var ctrl:=modifier==KEY_CTRL
		bar.receive({"kind":"quickbar-view","quickbarId":view,"rows":rows.duplicate(true)})
		await frames()
		await key_event(modifier,true,shift,ctrl)
		check(bar.buttons.has(offset) and not bar.buttons.has(0),"Modifier shows bank starting at %d"%offset)
		bar.reset()
		await key_event(modifier,false)
		view+=1
		bar.receive({"kind":"quickbar-view","quickbarId":view,"rows":rows.duplicate(true)})
		await frames()
		var displayed: int=bar.shown_page*12
		activations.clear()
		await click(bar.buttons[displayed])
		await key(KEY_F1)
		var expected:={"kind":"quickbar-activate","quickbarId":view,"index":0}
		observations.append({"retired_bank":offset,"first_displayed_slot":displayed,"click_and_f1":activations.duplicate(true)})
		check(displayed==0 and activations==[expected,expected],"Reset from bank %d aligns first displayed button and F1 on base slot"%offset)
		await key_event(modifier,true,shift,ctrl)
		check(bar.buttons.has(offset) and not bar.buttons.has(0),"Modifier still displays bank %d after reset"%offset)
		activations.clear()
		await key(KEY_F1,shift,ctrl)
		await key_event(modifier,false)
		await key(KEY_F1)
		var modified:=expected.merged({"index":offset},true)
		check(bar.buttons.has(0) and activations==[modified,expected],"Modifier release restores base display and F1 after bank %d"%offset)
		view+=1
	bar.free()
	return observations
func publish_artwork_view(bar,view: int,icon: String) -> void:
	var rows: Array=[]
	for index in 36:
		rows.append({"empty":false,"label":"Shortcut %d"%index,"enabled":true,"uses":null,"icon":icon})
	bar.receive({"kind":"quickbar-view","quickbarId":view,"rows":rows})
func exercise_deferred_quickbar_artwork() -> Array:
	var panel:=Control.new()
	panel.size=Vector2(surface.size)
	surface.add_child(panel)
	var bar:=Quickbar.new()
	panel.add_child(bar); bar.setup()
	var bindings:=KeyBindings.new()
	panel.add_child(bindings)
	bindings.active={"hotbar":bindings.hotbar_defaults(),"normal":{"values":{}}}
	bindings.bindings_ready=true
	bar.set_key_bindings(bindings)
	var art:=HeadlessArt.new()
	panel.add_child(art)
	var skin:=QuickbarFrame.new()
	panel.add_child(skin); skin.set_process(false)
	bar.native_skin=skin
	skin.panel=bar
	skin.frame=QuickbarPainter.new()
	skin.frame.art=art
	skin.layout_ready=true
	skin.definition={"width":900,"bounds":Rect2(0,-96,900,96)}
	skin.endcaps=TextureRect.new()
	skin.add_child(skin.endcaps)
	art.textures.ready=true

	var activations: Array=[]
	var observations: Array=[]
	bar.request.connect(func(message): activations.append(message))
	var view:=200
	publish_artwork_view(bar,view,"ready")
	await frames()
	check(bar.visible,"Initial native quickbar view admits ready artwork")
	for modifier in [KEY_SHIFT,KEY_CTRL]:
		var offset:=12 if modifier==KEY_SHIFT else 24
		var shift: bool=modifier==KEY_SHIFT
		var ctrl: bool=modifier==KEY_CTRL
		for hold in [false,true]:
			if not hold: await key_event(modifier,true,shift,ctrl)
			view+=1
			var icon:="deferred_icon_%d"%view
			publish_artwork_view(bar,view,icon)
			await frames()
			check(not bar.visible and skin.current_icons.has(icon) and art.calls.back()[0]==icon,"Replacement view waits for its newly requested icon")
			await key_event(modifier,hold,hold and shift,hold and ctrl)
			activations.clear()
			await key(KEY_F1,hold and shift,hold and ctrl)
			check(not bar.visible and activations.is_empty(),"Artwork admission keeps hidden shortcuts inactive")
			art.textures[icon]=true
			skin.try_admit()
			await frames()
			var displayed: int=bar.shown_page*12
			await click(bar.buttons[displayed])
			await key(KEY_F1,hold and shift,hold and ctrl)
			var expected_index: int=offset if hold else 0
			var expected:={"kind":"quickbar-activate","quickbarId":view,"index":expected_index}
			observations.append({"modifier_bank":offset,"held_on_admission":hold,"displayed":displayed,"click_and_f1":activations.duplicate(true)})
			check(bar.visible and displayed==expected_index and activations==[expected,expected],"Artwork admission keeps quickbar display and activation on slot %d"%expected_index)
			await key_event(modifier,false)
			check(bar.buttons.has(0),"A visible modifier release still restores the base bank")

	bar.set_quickbar_layout(2,false,1.0,false,false,Vector2(-1,-1))
	check(bar.visible_banks==[1,0] and bar.buttons.size()==24,"Two banks display the Shift and plain slots in a stack")
	# The retained icon presenter hides the panel after rebuilding visible slots.
	bar.rendered.connect(func():bar.hide(),CONNECT_ONE_SHOT)
	await key_event(KEY_CTRL,true)
	check(not bar.visible and bar.visible_banks==[1,2] and bar.buttons.has(24) and not bar.buttons.has(0),"Ctrl swaps the plain bank during same-view artwork rebuild")
	activations.clear()
	await key(KEY_F5,false,true)
	check(activations==[{"kind":"quickbar-activate","quickbarId":view,"index":28}],"An already-admitted view accepts the next Ctrl shortcut while its slots redraw")
	await key_event(KEY_CTRL,false)
	check(bar.visible_banks==[1,0],"Ctrl release restores the plain bank")
	skin.try_admit()

	bar.set_quickbar_layout(3,true,1.0,false,false,Vector2(-1,-1))
	check(bar.visible_banks==[0,1,2] and bar.buttons.size()==36 and bar.cells.columns==36,"Three horizontal banks display all 36 slots")
	var plain_button: Button=bar.buttons.get(0)
	var ctrl_button: Button=bar.buttons.get(24)
	activations.clear()
	await key_event(KEY_SHIFT,true)
	await key(KEY_F1,true)
	await key_event(KEY_SHIFT,false)
	await key_event(KEY_CTRL,true)
	await key(KEY_F1,false,true)
	await key_event(KEY_CTRL,false)
	check(is_instance_valid(plain_button) and is_instance_valid(ctrl_button) and bar.buttons.get(0)==plain_button and bar.buttons.get(24)==ctrl_button and bar.shown_page==0,"Modifiers leave all three visible banks in place without rebuilding slot controls")
	check(activations==[{"kind":"quickbar-activate","quickbarId":view,"index":12},{"kind":"quickbar-activate","quickbarId":view,"index":24}],"Three-bank input uses absolute Shift and Ctrl slots")
	bar.set_quickbar_layout(1,false,1.0,false,false,Vector2(-1,-1))

	var editor:=LineEdit.new()
	panel.add_child(editor); editor.grab_focus()
	await frames()
	activations.clear()
	await key_event(KEY_SHIFT,true,true)
	await key(KEY_F1,true)
	await key_event(KEY_SHIFT,false)
	check(editor.has_focus() and bar.shown_page==0 and activations.is_empty(),"Focused text edit still blocks quickbar bank changes and activation")
	panel.free()
	return observations
func point_mouse(point: Vector2,button: bool,pressed: bool) -> void:
	var event: InputEventMouse
	if button:
		var edge:=InputEventMouseButton.new()
		edge.button_index=MOUSE_BUTTON_LEFT
		edge.pressed=pressed
		event=edge
	else:
		event=InputEventMouseMotion.new()
	event.position=point
	event.global_position=point
	event.button_mask=MOUSE_BUTTON_MASK_LEFT if pressed else 0
	surface.push_input(event,true)
	await process_frame
func drag_quickbar_grip(grip: Control,delta: Vector2,moves: Array) -> int:
	var start:=grip.get_global_transform_with_canvas()*Vector2(8,6)
	await point_mouse(start,false,false)
	await point_mouse(start,true,true)
	await point_mouse(start+delta,false,true)
	var moves_before_release:=moves.size()
	await point_mouse(start+delta,true,false)
	await frames()
	return moves_before_release
func exercise_positioned_quickbars(text_owner) -> void:
	var host:=Control.new()
	host.size=Vector2(surface.size)
	host.mouse_filter=Control.MOUSE_FILTER_IGNORE
	surface.add_child(host)
	var bar:=Quickbar.new()
	host.add_child(bar)
	bar.setup()
	var skin:=QuickbarFrame.new()
	host.add_child(skin)
	skin.set_process(false)
	skin.panel=bar
	bar.native_skin=skin
	skin.frame=QuickbarPainter.new()
	skin.frame.art=HeadlessArt.new()
	skin.add_child(skin.frame.art)
	skin.dialog_fonts=HeadlessFonts.new()
	skin.add_child(skin.dialog_fonts)
	skin.text_owner=text_owner
	skin.retained_item_icons=true
	skin.item_icon_pool=RefCounted.new()
	var geometry:=Rect2(0,0,576,48)
	var slots: Array=[]
	var rows: Array=[]
	for index in 12:
		var offset:=Vector2(index*48,0)
		var hooks:={"icon":Vector2(24,24),"text":Vector2(6,24),"count0":Vector2(24,0),"count1":Vector2(47,18)}
		slots.append({"rect":Rect2(offset,Vector2(48,48)),"offset":offset,"model":{"hooks":hooks}})
	for index in 36:
		rows.append({"empty":index%12==1,"label":"Shortcut %d"%index,"enabled":true,"uses":null})
	skin.definition={"width":geometry.size.x,"bounds":geometry,"origin":Vector2.ZERO,"models":{"pnl_quick_bar":{"bounds":geometry},"gui_qbar_ends":{"bounds":geometry}},"slots":slots}
	bar.rendered.connect(skin.render)
	skin.activate()
	var positions:={0:Vector2(0.1,0.12),1:Vector2(0.5,0.45),2:Vector2(0.85,0.75)}
	bar.set_quickbar_layout(3,false,1.0,false,false,Vector2(-1,-1),positions,true)
	bar.receive({"kind":"quickbar-view","quickbarId":301,"rows":rows})
	await frames()
	check(skin.keys[0].is_visible_in_tree() and skin.keys[1].is_visible_in_tree() and skin.keys[13].is_visible_in_tree(),"Always mode displays primary and secondary labels for empty slots")
	bar.set_quickbar_layout(3,false,1.0,false,false,Vector2(-1,-1),positions,false)
	await frames()
	check(skin.keys[0].is_visible_in_tree() and skin.keys[12].is_visible_in_tree() and not skin.keys[1].is_visible_in_tree() and not skin.keys[13].is_visible_in_tree(),"Occupied mode hides empty-slot key labels across independently placed banks")

	var moves: Array=[]
	bar.quickbar_position_changed.connect(func(bank,value):moves.append([bank,value]))
	var primary: Control=skin.bank_surfaces[0].root
	var shift: Control=skin.bank_surfaces[1].root
	var ctrl: Control=skin.bank_surfaces[2].root
	var icon_size:=Vector2i(geometry.size+Vector2.ONE*(QuickbarFrame.BANK_INSET*2.0))
	var icon_viewports: Array[SubViewport]=[]
	for bank in 3: icon_viewports.append(skin.bank_surfaces[bank].icon_host.viewport)
	check(icon_viewports.all(func(view):return view.size==icon_size),"Retained item icons allocate one slot-row-sized viewport per bank")
	var primary_before:=primary.position
	var shift_before:=shift.position
	var ctrl_before:=ctrl.position
	var before_primary_release:=await drag_quickbar_grip(skin.bank_surfaces[0].grip,Vector2(88,44),moves)
	check(before_primary_release==0 and moves.size()==1 and moves[0][0]==0 and moves[0][1]==bar.quickbar_positions[0] and primary.position!=primary_before and shift.position==shift_before and ctrl.position==ctrl_before,"Dragging primary through viewport input persists only its bank")
	var moved_primary:=primary.position
	var before_shift_release:=await drag_quickbar_grip(skin.bank_surfaces[1].grip,Vector2(-74,37),moves)
	check(before_shift_release==1 and moves.size()==2 and moves[1][0]==1 and moves[1][1]==bar.quickbar_positions[1] and shift.position!=shift_before and primary.position==moved_primary and ctrl.position==ctrl_before,"Dragging Shift preserves the moved primary and untouched Ctrl bank")

	check(icon_viewports.all(func(view):return view.size==icon_size),"Dragging independent quickbars never grows their retained icon viewports")
	var activations: Array=[]
	bar.request.connect(func(message):activations.append(message))
	await click(bar.buttons[12])
	var gap:=Vector2(surface.size.x*0.5, (primary.get_global_rect().end.y+shift.get_global_rect().position.y)*0.5)
	await point_mouse(gap,false,false)
	var gap_control:=surface.gui_get_hovered_control()
	await point_mouse(gap,true,true)
	await point_mouse(gap,true,false)
	check(activations==[{"kind":"quickbar-activate","quickbarId":301,"index":12}],"The moved bank stays clickable and the inter-bank gap emits no shortcut")
	check(gap_control==null or (gap_control!=bar and not bar.is_ancestor_of(gap_control)),"The space between moved banks has no quickbar hit target")

	var saved:=bar.quickbar_positions.duplicate()
	bar.set_quickbar_layout(2,false,1.0,false,false,Vector2(-1,-1),saved,false)
	await key_event(KEY_CTRL,true)
	check(bar.visible_banks==[1,2] and bar.quickbar_positions==saved,"The temporary Ctrl swap preserves each bank's saved position")
	await key_event(KEY_CTRL,false)
	check(bar.visible_banks==[1,0] and bar.quickbar_positions==saved,"Releasing Ctrl restores primary without replacing any saved position")
	host.free()
func type_command(value: String) -> void:
	for character in value:
		var unicode:=character.unicode_at(0);var physical: int=unicode-32 if unicode>=97 and unicode<=122 else unicode
		for pressed in [true,false]:
			var event:=InputEventKey.new();event.keycode=physical;event.physical_keycode=physical;event.unicode=unicode if pressed else 0;event.pressed=pressed;surface.push_input(event,true);await process_frame
func macro_snapshot(owner,ui) -> Dictionary:
	var focus=surface.gui_get_focus_owner()
	var result: Dictionary={"stage":owner.stage,"scopeValid":not owner.scope.is_empty() and ui.desktop.shortcut_scope_valid(owner.scope),"wanted":owner.edit.wanted,"visible":owner.edit.is_visible_in_tree(),"focused":owner.edit.edit.has_focus(),"chatFocused":ui.chat.entry.has_focus(),"focusClass":focus.get_class() if is_instance_valid(focus) else "","focusPath":str(focus.get_path()) if is_instance_valid(focus) else "","identity":owner.identity(),"editorScope":owner.edit.scope.duplicate(),"text":owner.edit.edit.text,"caption":owner.edit.message.text,"requests":sent.size()}
	if owner.edit.edit.has_method("is_editing"):result.internalEditing=owner.edit.edit.call("is_editing")
	for property in owner.edit.edit.get_property_list():
		if str(property.name)=="keep_editing_on_text_submit":result.keepEditingOnSubmit=owner.edit.edit.get(property.name)
	return result
func run() -> void:
	create_timer(60).timeout.connect(func():quit(3))
	var args: Dictionary={}
	for arg in OS.get_cmdline_user_args():
		var pair:=arg.trim_prefix("--").split("=",true,1)
		if pair.size()==2:args[pair[0]]=pair[1]
	if not args.has_all(["report","install"]) or FileAccess.file_exists(args.report):quit(2);return
	var catalog:=Catalog.new();check(catalog.mount_install(args.install),"Installed source macro resources mount read-only")
	surface=SubViewport.new();surface.size=Vector2i(1100,800);surface.disable_3d=true;surface.render_target_update_mode=SubViewport.UPDATE_DISABLED;surface.handle_input_locally=true;root.add_child(surface);surface.notify_mouse_entered()
	var painter:=Painter.new();var art:=DialogArt.new();var fonts:=HeadlessFonts.new();painter.art=art;painter.fonts=fonts;painter.add_child(art);painter.add_child(fonts);art.loaded.connect(painter.art_loaded);surface.add_child(painter)
	var ui:=Gameplay.new();surface.add_child(ui);ui.set_process(false);ui.creator=null;ui.key_bindings=null;ui.inventory=TestInventory.new();ui.inventory.frame_skin=painter
	check(ui.text.base.open_file(args.install.path_join("lang/en/data/dialog.tlk")),"Original source dialog captions open")
	ui.chat=preload("res://systems/server_chat.gd").new();surface.add_child(ui.chat);ui.chat.setup();ui.chat.position=Vector2(0,530);ui.chat.entry.text="UNSUBMITTED_CHAT";ui.chat.request.connect(func(value):chat_sent.append(value.duplicate(true)))
	var desktop:=Desktop.new();ui.add_child(desktop);desktop.set_process(false);ui.desktop=desktop;desktop.owner_ui=ui;desktop.art=art;desktop.rules.text=ui.text;desktop.shortcut_rules.rules=desktop.rules
	desktop.actor_id=99;desktop.area_id=7;desktop.generation=1;desktop.objects={99:{"id":99,"objectType":5}}
	for index in 36:desktop.quick_bindings.append({"type":0})
	desktop.request.connect(func(value):sent.append(value.duplicate(true)))
	var owner:=Context.new();desktop.add_child(owner);desktop.shortcut_dialogs=owner;owner.configure(desktop,catalog,"")
	owner.edit_macro({"generation":1,"area":7,"actor":99,"index":35,"binding":{"type":0}})
	var deadline:=Time.get_ticks_msec()+15000
	while not owner.edit.layout_ready and owner.edit.failure.is_empty() and Time.get_ticks_msec()<deadline:await process_frame
	check(owner.edit.layout_ready and owner.edit.failure.is_empty(),"Actual original macro editor prepares without rendering")
	if owner.edit.layout_ready:
		await frames();check(owner.edit.edit.has_focus() and not ui.chat.entry.has_focus(),"Real Gameplay owner initially leaves focus with Enter Label")
		owner.edit.finished.connect(func(accepted,value,ticket):timeline.append({"event":"finished-after-owner","accepted":accepted,"value":value,"ticket":ticket,"state":macro_snapshot(owner,ui)}))
		owner.edit.edit.text="Native macro";timeline.append({"event":"before-label-enter","state":macro_snapshot(owner,ui)});await key(KEY_ENTER);timeline.append({"event":"after-label-enter","state":macro_snapshot(owner,ui)})
		check(owner.stage=="line" and owner.edit.message.text=="Input Command","Real Gameplay input preserves the original second macro stage")
		check(owner.edit.edit.has_focus() and not ui.chat.entry.has_focus(),"Real Gameplay Enter cannot steal the newly reopened command editor focus")
		check(bool(owner.edit.edit.call("is_editing")),"The reopened command stage retains real LineEdit editing, not only focus")
		owner.edit.edit.text="/tk NATIVE_QUICKBAR_MACRO_ACK";timeline.append({"event":"before-command-enter","state":macro_snapshot(owner,ui)});await key(KEY_ENTER);timeline.append({"event":"after-command-enter","state":macro_snapshot(owner,ui)})
		check(sent.size()==1 and sent[0].kind=="native-quickbar-assign" and sent[0].index==35 and sent[0].button=={"type":18,"commandLabel":"Native macro","commandLine":"/tk NATIVE_QUICKBAR_MACRO_ACK"},"Two real Gameplay Enter events emit the correct scoped macro assignment")
		check(owner.scope.is_empty() and not owner.edit.wanted and owner.edit.held.is_empty() and not ui.chat.entry.has_focus(),"Final macro Enter retires its source scope/held input and does not open chat")
		check(chat_sent.is_empty() and ui.chat.entry.text=="UNSUBMITTED_CHAT","Macro creation cannot submit or clear unrelated chat input")
		owner.edit_macro({"generation":1,"area":7,"actor":99,"index":35,"binding":{"type":0}});owner.edit.edit.text="Typed macro";await key(KEY_ENTER)
		timeline.append({"event":"before-physical-command-typing","state":macro_snapshot(owner,ui)})
		await type_command("typed command");timeline.append({"event":"after-physical-command-typing","state":macro_snapshot(owner,ui)})
		check(owner.edit.edit.text=="typed command","The first and later physical command characters survive the stage transition")
		var before:=sent.size();await key(KEY_ENTER);timeline.append({"event":"after-typed-command-enter","state":macro_snapshot(owner,ui)})
		check(sent.size()==before+1 and sent[-1].button=={"type":18,"commandLabel":"Typed macro","commandLine":"typed command"},"Physically typed second-stage text submits through the real Gameplay owner")
		check(owner.scope.is_empty() and not owner.edit.wanted and chat_sent.is_empty() and ui.chat.entry.text=="UNSUBMITTED_CHAT" and not ui.chat.entry.has_focus(),"Typed-command final Enter closes only its source dialog and preserves unrelated chat")
	var bank_resets:=await exercise_quickbar_reset()
	var deferred_banks:=await exercise_deferred_quickbar_artwork()
	await exercise_positioned_quickbars(ui.text)
	ui.close();check(ui.inventory.closed and painter.closed and owner.closed,"Actual Gameplay close retires desktop dialogs, dummy inventory ownership and source painter normally")
	ui.free();painter.free();surface.queue_free();await frames(6)
	var file:=FileAccess.open(args.report,FileAccess.WRITE);file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"timeline":timeline,"sent":sent,"chatSent":chat_sent,"bankResets":bank_resets,"deferredBanks":deferred_banks,"sourceArtworkDouble":true,"graphical":false,"scope":"Actual NativeGameplayUi unhandled-key owner, server chat LineEdit, original UTIL_EDITPOPUP, two-stage macro controller and quickbar reset/artwork admission input; controlled raster/fonts, no server/GPU/pixel acceptance."},"\t"));file.close();quit(0 if failures.is_empty() else 1)
