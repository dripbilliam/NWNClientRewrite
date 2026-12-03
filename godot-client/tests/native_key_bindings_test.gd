extends SceneTree
const Bindings=preload("res://systems/native_key_bindings.gd")
const Catalog=preload("res://systems/native_data/resource_catalog.gd")
const Table=preload("res://systems/native_data/two_da.gd")
const Binary=preload("res://systems/native_data/binary_data.gd")
const Bar=preload("res://systems/server_quickbar.gd")
const Keyboard=preload("res://systems/native_keyboard.gd")
const CameraOwner=preload("res://systems/camera_controller.gd")
const WorldInput=preload("res://systems/world_input.gd")
const Radial=preload("res://systems/server_radial.gd")
class ReadyRadial extends Radial:
	var artwork_ready:=true
	func menu_art_snapshot() -> Dictionary:
		return {"ready":artwork_ready,"failures":[]}
var checks:=0
var failures: Array=[]
var sent: Array=[]
var drive: Array=[]
var drive_release_trace: Array=[]
var surface: SubViewport
func _initialize() -> void: call_deferred("run")
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok: failures.append(label); print("FAIL ",label)
func event(code: int,down: bool=true,modifiers: int=0) -> InputEventKey:
	var key:=InputEventKey.new(); key.keycode=code; key.physical_keycode=code; key.pressed=down; key.shift_pressed=bool(modifiers&Bindings.SHIFT); key.ctrl_pressed=bool(modifiers&Bindings.CTRL); key.alt_pressed=bool(modifiers&Bindings.ALT); key.meta_pressed=bool(modifiers&Bindings.META); return key
func push(code: int,down: bool=true,modifiers: int=0) -> void:
	surface.push_input(event(code,down,modifiers),true); await process_frame
func present_radial(radial: ReadyRadial,depth: int,entries: Array) -> void:
	radial.open_at(Vector2(500,300),42,Vector3.ZERO,false)
	radial.receive({"kind":"action-menu","requestId":radial.request_id,"menuId":1,"depth":depth,"title":"Directional shortcut fixture","entries":entries})
	radial._process(0)
func radial_directions(bindings: Bindings,radial: ReadyRadial,requests: Array) -> void:
	var positions := [5,4,3,6,-1,2,7,0,1]
	var entries: Array=[]
	for slot in 8:entries.append({"slot":slot,"label":"Slot "+str(slot)})
	for drawer in [false,true]:
		radial.set_drawer_style(drawer)
		for index in positions.size():
			present_radial(radial,1,entries)
			requests.clear()
			await push(KEY_KP_1+index,false)
			check(requests.is_empty(),"Directional release is inert "+str(index))
			await push(KEY_KP_1+index)
			var slot: int=positions[index]
			var packet: Dictionary=requests.back() if requests.size()==1 else {}
			check(packet.get("kind")==("radial-back" if slot<0 else "radial-select") and (slot<0 or packet.get("slot")==slot) and packet.get("requestId")==radial.request_id,"Default keypad direction reaches current modal wheel slot "+str(index)+" drawer="+str(drawer))
	radial.set_drawer_style(false)
	present_radial(radial,0,entries)
	requests.clear()
	await push(KEY_KP_5)
	check(requests.size()==1 and requests.back().kind=="radial-cancel" and not radial.active,"Back closes the root wheel")
	var disabled:=entries.duplicate(true)
	disabled[5].disabled=true
	present_radial(radial,0,disabled)
	requests.clear()
	await push(KEY_KP_1)
	check(requests.is_empty() and radial.active,"Directional key consumes the press without executing a disabled slot")
	radial.artwork_ready=false
	present_radial(radial,0,entries)
	await push(KEY_KP_1);await push(KEY_KP_8)
	check(requests.is_empty() and radial.menu_art_pending,"Direction waits on pending wheel art")
	radial.artwork_ready=true;radial._process(0)
	check(requests.size()==1 and requests.back().slot==0,"The current wheel consumes only the last queued direction on admission")
	radial.artwork_ready=false
	present_radial(radial,0,entries)
	requests.clear()
	await push(KEY_KP_1)
	radial.reset()
	radial.artwork_ready=true
	present_radial(radial,0,entries)
	check(requests.is_empty(),"Queued input never transfers to a replacement wheel")
	var remaps := [KEY_APOSTROPHE,KEY_TAB,KEY_BACKSPACE,KEY_BRACKETLEFT,KEY_BRACKETRIGHT,KEY_BACKSLASH,KEY_SEMICOLON,KEY_PERIOD,KEY_COMMA]
	var tx:=bindings.begin()
	for index in remaps.size():
		check(bindings.assign("normal",47+index,{"key":remaps[index],"modifiers":0},tx),"Stage a valid physical radial remap "+str(index))
	check(bindings.commit(tx),"Commit all nine radial remaps together")
	for index in remaps.size():
		present_radial(radial,1,entries)
		requests.clear()
		await push(KEY_KP_1+index)
		check(requests.is_empty(),"Removed directional chord is inactive after commit "+str(index))
		await push(remaps[index])
		var slot: int=positions[index]
		var packet: Dictionary=requests.back() if requests.size()==1 else {}
		check(packet.get("kind")==("radial-back" if slot<0 else "radial-select") and (slot<0 or packet.get("slot")==slot),"Saved radial remap activates its original direction "+str(index))
	var fresh:=Bindings.new();surface.add_child(fresh);fresh.configure(bindings.path);fresh.install(bindings.table)
	for index in remaps.size():
		check(fresh.active.normal.values[47+index]==bindings.active.normal.values[47+index] and fresh.active.normal.values[47+index]!=54+index,"A fresh binding owner reads saved radial mapping "+str(index))
	fresh.free()
	tx=bindings.begin()
	check(bindings.assign("normal",54,{"key":KEY_QUOTELEFT,"modifiers":0},tx) and bindings.pending.normal.values[54]==74 and bindings.commit(tx),"The stock editor allows capture and save of key code 74")
	present_radial(radial,1,entries)
	requests.clear(); await push(KEY_QUOTELEFT)
	check(requests.is_empty(),"Stock input installation filters code 74 even though the key editor displays the saved binding")
	tx=bindings.begin()
	bindings.defaults(tx)
	check(bindings.pending.normal.values[47]==54 and bindings.active.normal.values[47]!=54,"Defaults are staged and retain the live remap until commit")
	bindings.retire()
func camera_input_check(controller: CameraOwner,code: int,axis: String,rate: float) -> void:
	controller.follow_state.state.merge({"yaw":35.0,"pitch":50.0,"distance":15.0},true)
	var pose: Dictionary=controller.follow_state.state
	var start: float=pose[axis]
	var expected := start*pow(2.0,-0.025*rate) if axis=="distance" else start+0.05*rate
	await push(code)
	controller.follow_frame(Vector3.ZERO,0.0,0,0.05)
	check(absf(pose[axis]-expected)<0.0002,"Held viewport input matches stock camera rate for "+OS.get_keycode_string(code))
	await push(code,false)
	var released: float=pose[axis]
	controller.follow_frame(Vector3.ZERO,0.0,0,0.05)
	check(pose[axis]==released and controller.camera_keys.is_empty(),"Release stops the stock camera axis for "+OS.get_keycode_string(code))
func drive_bindings(bindings: Bindings,keyboard: Keyboard,context: Dictionary) -> void:
	var defaults:=[95,83,0,101,97,79,82]
	var keys:=[KEY_Q,KEY_E,0,KEY_W,KEY_S,KEY_A,KEY_D]
	var flags:=[4,8,1,3,2,16,32]
	for index in defaults.size():
		check(bindings.active.normal.values[87+index]==defaults[index],"Move/Cam binding matches the installed default "+str(87+index))
		if keys[index]==0: continue
		await push(keys[index])
		var translating: bool=flags[index]<16
		check(drive.back().operation==("drive" if translating else "turn") and keyboard.last_flags==flags[index],"Default drive input publishes its stock direction "+str(87+index))
		var count:=drive.size()
		await push(keys[index],false)
		check(drive.size()==count+int(translating) and (not translating or drive.back().operation=="stop") and keyboard.physical_held.is_empty(),"Default release sends only the stock movement abort "+str(87+index))
	var tx:=bindings.begin()
	var replacements:=[KEY_G,KEY_H,KEY_K,KEY_L,KEY_U,KEY_Y,KEY_Z]
	for index in replacements.size():
		check(bindings.start_capture("normal",87+index,tx),"Open editable drive binding "+str(87+index))
		await push(replacements[index])
		await push(replacements[index],false)
		check(bindings.active.normal.values[87+index]==defaults[index],"Drive capture leaves the active direction unchanged before Close")
	check(bindings.commit(tx),"All seven held directions commit through the shared binding file")
	var fresh:=Bindings.new();surface.add_child(fresh);fresh.configure(bindings.path);fresh.install(bindings.table)
	for index in replacements.size():
		check(fresh.action_matches(87+index,event(replacements[index])),"Fresh binding owner reads the saved key "+str(87+index))
		await push(replacements[index])
		check(keyboard.last_flags==flags[index],"Committed key invokes the same drive direction "+str(87+index))
		await push(replacements[index],false)
	fresh.close();fresh.free()
	await push(KEY_K);await push(KEY_L);await push(KEY_U)
	check(keyboard.last_flags==3,"Run wins while walk and backward are both held")
	var count:=drive.size()
	var old_serial:=keyboard.request_serial
	await push(KEY_L,false)
	check(drive.size()==count+2 and drive[-2].operation=="stop" and drive[-1].flags==1,"Run release aborts first, then Walk beats the remaining Backward")
	var old_acks: int=keyboard.stats.stale_acks
	keyboard.result({"actorId":context.id,"lifetime":context.state.lifetime,"requestId":old_serial,"sequence":10})
	check(keyboard.stats.stale_acks==old_acks+1,"A release and resumed direction reject the earlier drive acknowledgement")
	await push(KEY_K,false);await push(KEY_U,false)
	context.force_walk=true
	await push(KEY_L)
	check(keyboard.last_flags==1,"The replicated force-walk bit limits the Run binding")
	await push(KEY_L,false)
	context.force_walk=false
	keyboard.set_frame_input_admission(true)
	context.drive_allowed=false
	drive.clear()
	await push(KEY_L)
	keyboard.flush_input_frame(1,1000)
	check(drive.is_empty() and keyboard.held.has(KEY_W),"A disabled actor retains the key without sending drive")
	context.drive_allowed=true
	keyboard.flush_input_frame(2,1001)
	check(drive.size()==1 and drive[0].flags==3,"A readmitted actor resumes the direction already held")
	await push(KEY_G)
	await push(KEY_L,false)
	check(drive.size()==2 and drive.back().operation=="stop","Translation release aborts immediately before the next frame")
	keyboard.flush_input_frame(3,1002)
	check(drive.size()==3 and drive.back().flags==4,"Only the next frame sends the retained strafe")
	await push(KEY_G,false)
	keyboard.flush_input_frame(4,1003)
	check(drive.size()==4 and drive.back().operation=="stop","Last mapped release sends one abort")
	drive_release_trace=drive.map(func(command):return {"operation":command.operation,"flags":command.get("flags",0)})
	keyboard.set_frame_input_admission(false);keyboard.set_process(false)
	tx=bindings.begin();bindings.defaults(tx);bindings.retire()
	check(bindings.action_matches(89,event(KEY_K)),"Cancel preserves the saved Walk Forward binding")
	tx=bindings.begin();bindings.defaults(tx)
	check(bindings.commit(tx) and range(7).all(func(index):return bindings.active.normal.values[87+index]==defaults[index]),"Closing Defaults restores the original seven drive bindings")
func run() -> void:
	var output:=""; var install:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.substr(9)
		if arg.begins_with("--install="): install=arg.substr(10)
	if output.is_empty() or install.is_empty() or FileAccess.file_exists(output): quit(2); return
	var storage:=output+".preferences.cfg"
	if FileAccess.file_exists(storage): quit(2); return
	var unrelated:=ConfigFile.new(); unrelated.set_value("positions","barter",Vector2(23,45)); unrelated.set_value("interface","ui_scale",1.5); check(unrelated.save(storage)==OK,"Fixture preferences are private and preserve unrelated window/scale fields")
	var catalog:=Catalog.new(); check(catalog.mount_install(install),"Original key table mounts read-only")
	var bytes: PackedByteArray=catalog.get_resource("keymap",2017); var parser:=Table.new(); var table:=parser.parse(Binary.new(bytes).text(0,bytes.size()))
	check(parser.failure.is_empty() and catalog.failure.is_empty(),"Active original Keymap parses with named rows")
	surface=SubViewport.new(); surface.size=Vector2i(1280,800); root.add_child(surface); surface.handle_input_locally=true
	var bindings:=Bindings.new(); surface.add_child(bindings); bindings.configure(storage); bindings.install(table)
	check(bindings.bindings_ready and bindings.active.hotbar.size()==36,"Native binding owner admits source actions and all36 hotbar slots")
	var bar:=Bar.new(); surface.add_child(bar); bar.setup(); bar.set_key_bindings(bindings); bar.request.connect(func(message):sent.append(message.duplicate(true)))
	var rows: Array=[]
	for index in 36: rows.append({"label":"Slot"+str(index+1),"uses":1,"empty":false,"enabled":true})
	bar.receive({"kind":"quickbar-view","quickbarId":7,"rows":rows})
	var keyboard:=Keyboard.new(); surface.add_child(keyboard); keyboard.require_focus=false; keyboard.set_process(false); keyboard.set_key_bindings(bindings)
	var context:={"identity":"owned-test/1/1","id":42,"state":{"orientation":Vector3.RIGHT,"position":Vector3(2,3,0),"lifetime":1}}
	keyboard.context_query=func():return context
	keyboard.transmit=func(message):drive.append(message.duplicate(true))
	var camera:=Camera3D.new(); surface.add_child(camera); camera.position=Vector3(5,10,15); camera.look_at(Vector3.ZERO)
	var controller:=CameraOwner.new(); surface.add_child(controller); controller.configure(camera,Vector3.ZERO); controller.enable_follow(1,Vector3.ZERO); controller.set_key_bindings(bindings)
	var pointer:=WorldInput.new(); surface.add_child(pointer); pointer.set_key_bindings(bindings); pointer.set_physics_process(false)
	for index in 36:
		var before:=sent.size(); var modifiers:=Bindings.CTRL if index>=24 else Bindings.SHIFT if index>=12 else 0
		await push(KEY_F1+index%12,true,modifiers)
		check(sent.size()==before+1 and sent.back().kind=="quickbar-activate" and sent.back().index==index,"Default key activates its actual quickbar request slot: "+str(index))
	bar.page=1; bar.render(1); await push(KEY_F1)
	check(sent.back().index==12,"Unmodified F keys preserve the original selected-page alias")
	await push(KEY_F1,true,Bindings.CTRL|Bindings.SHIFT); check(sent.back().index==24,"Unchanged F defaults preserve native Ctrl precedence over Shift")
	bar.page=0; bar.render(0)
	var before_modifiers:=sent.size()
	await push(KEY_SHIFT)
	check(bar.shown_page==1,"Windows Shift keydown without its own modifier flag shows the Shift bar")
	var physical_ctrl:=event(KEY_CTRL,true,Bindings.SHIFT)
	physical_ctrl.keycode=0
	surface.push_input(physical_ctrl,true)
	await process_frame
	check(bar.shown_page==2,"Physical Ctrl keydown takes precedence when Shift is held")
	await push(KEY_CTRL,false,Bindings.SHIFT)
	check(bar.shown_page==1,"Releasing Ctrl restores the held Shift bar")
	await push(KEY_SHIFT,false)
	check(bar.shown_page==0 and sent.size()==before_modifiers,"Releasing Shift restores the selected bar without firing a slot")
	await push(KEY_W); check(not drive.is_empty() and drive.back().operation=="drive" and drive.back().flags==3,"Source W mapping reaches original-compatible run flags")
	await push(KEY_S); check(drive.back().flags==3 and keyboard.physical_held.size()==2,"Stock Forward beats Backward while both keys remain held")
	await push(KEY_S,false); check(drive[-2].operation=="stop" and drive.back().operation=="drive","Releasing Backward aborts before resuming Forward")
	await push(KEY_W,false); check(drive.back().operation=="stop" and keyboard.physical_held.is_empty(),"Mapped release cannot leave a canonical movement key stuck")
	await push(KEY_W,true,Bindings.SHIFT); check(drive.back().flags==3,"Stock Shift preserves the independently bound Run Forward gait")
	await push(KEY_W,false,Bindings.SHIFT)
	await drive_bindings(bindings,keyboard,context)
	await push(KEY_LEFT); check(controller.camera_keys.has(KEY_HOME) and keyboard.held.is_empty(),"Original Left Arrow camera action does not also turn or move the actor")
	await push(KEY_LEFT,false); check(controller.camera_keys.is_empty(),"Physical camera release clears its mapped axis")
	var camera_codes := [KEY_LEFT,KEY_RIGHT,KEY_UP,KEY_DOWN,KEY_PAGEUP,KEY_PAGEDOWN]
	var axis_names := ["yaw","yaw","distance","distance","pitch","pitch"]
	var rates := [150.0,-150.0,7.5,-7.5,-75.0,75.0]
	controller.turn_speed=2.0; controller.wheel_sensitivity=9.0
	for index in 6:
		check(bindings.active.normal.values[37+index]==40+index,"Original Keymap camera binding matches action "+str(37+index))
		await camera_input_check(controller,camera_codes[index],axis_names[index],rates[index])
	var camera_pose: Dictionary=controller.follow_state.state
	camera_pose.pitch=64.0
	await push(KEY_PAGEDOWN)
	controller.follow_frame(Vector3.ZERO,0.0,0,0.05)
	check(camera_pose.pitch==67.75,"Stock Camera Down reaches the 65–70 degree range")
	controller.follow_frame(Vector3.ZERO,0.0,0,0.01)
	check(camera_pose.pitch==68.5,"Camera Down applies one last step as it enters the native stop range")
	controller.follow_frame(Vector3.ZERO,0.0,0,0.01)
	check(camera_pose.pitch==68.5 and controller.camera_keys.is_empty(),"The stock stop clears the held Camera Down action")
	await push(KEY_PAGEDOWN,false); await push(KEY_PAGEDOWN)
	controller.follow_frame(Vector3.ZERO,0.0,0,0.03)
	check(camera_pose.pitch==70.75,"A second physical press continues through the stock stop range")
	await push(KEY_PAGEDOWN,false)
	var camera_remaps := [KEY_H,KEY_J,KEY_K,KEY_L,KEY_B,KEY_Y]
	var camera_ticket:=bindings.begin()
	for index in 6:
		check(bindings.start_capture("normal",37+index,camera_ticket),"Open physical capture for camera action "+str(37+index))
		await push(camera_remaps[index]); await push(camera_remaps[index],false)
		check(not bindings.capturing and bindings.action_matches(37+index,event(camera_codes[index])),"Camera row capture is staged without mutating active bindings")
	check(bindings.commit(camera_ticket),"Camera row edits commit without restarting")
	var camera_reloaded:=Bindings.new(); surface.add_child(camera_reloaded); camera_reloaded.configure(storage); camera_reloaded.install(table)
	for index in 6:
		check(camera_reloaded.action_matches(37+index,event(camera_remaps[index])) and not bindings.action_matches(37+index,event(camera_codes[index])),"Reload restores the individual remap and retires the previous default")
		await camera_input_check(controller,camera_remaps[index],axis_names[index],rates[index])
	camera_reloaded.free()
	camera_ticket=bindings.begin();bindings.defaults(camera_ticket);bindings.retire()
	check(bindings.action_matches(37,event(camera_remaps[0])),"Cancel discards pending restored camera defaults")
	camera_ticket=bindings.begin();bindings.defaults(camera_ticket)
	check(bindings.commit(camera_ticket) and range(6).all(func(i):return bindings.action_matches(37+i,event(camera_codes[i]))),"Applying Defaults instantly restores all six original camera keys")
	await push(KEY_TAB); check(pointer.tab,"Source highlight binding reaches the native world input owner")
	await push(KEY_TAB,false); check(not pointer.tab,"Highlight release clears original hold behavior")
	var ticket:=bindings.begin(); var before_file:=FileAccess.get_sha256(storage)
	check(bindings.assign("hotbar",5,{"key":KEY_G,"modifiers":0},ticket),"Pending hotbar rebind accepts a physical key")
	var before:=sent.size(); await push(KEY_G)
	check(sent.size()==before and FileAccess.get_sha256(storage)==before_file,"Pending edits neither activate new bindings nor write preferences")
	bindings.retire(); check(bindings.active.hotbar[5].key==KEY_F6 and bindings.pending.is_empty(),"Cancel discards pending hotbar changes")
	ticket=bindings.begin(); await push(KEY_W)
	check(bindings.start_capture("hotbar",5,ticket) and drive.back().operation=="stop" and keyboard.held.is_empty(),"Entering assignment stops held movement and suppresses gameplay input")
	before=sent.size(); await push(KEY_F8,true,Bindings.CTRL|Bindings.SHIFT)
	check(not bindings.capturing and bindings.pending.hotbar[5]=={"key":KEY_F8,"modifiers":Bindings.CTRL|Bindings.SHIFT} and sent.size()==before and keyboard.held.is_empty(),"Actual viewport capture retains custom Ctrl+Shift without casting or moving")
	check(bindings.commit(ticket),"Close commits pending hotbar changes to replacement preferences")
	before=sent.size(); await push(KEY_F8,true,Bindings.CTRL|Bindings.SHIFT)
	check(sent.size()==before+1 and sent.back().index==5,"Committed custom chord activates the rebound slot through the real request signal")
	var editor:=LineEdit.new(); surface.add_child(editor); editor.grab_focus(); before=sent.size(); await push(KEY_F8,true,Bindings.CTRL|Bindings.SHIFT)
	check(sent.size()==before,"Text entry suppresses custom hotbar activation")
	editor.release_focus()
	ticket=bindings.begin(); check(bindings.assign("hotbar",8,{"key":KEY_R,"modifiers":0},ticket) and bindings.pending.normal.values[107]==0,"Hotbar rebinding clears the conflicting native Rest action")
	check(bindings.commit(ticket) and not bindings.action_matches(107,event(KEY_R)),"Cross-action conflict clearing becomes active only on commit")
	ticket=bindings.begin(); check(bindings.assign("normal",107,{"key":KEY_R,"modifiers":0},ticket) and bindings.pending.hotbar[8].key==0,"Reassigning a native action clears the conflicting custom hotbar key")
	check(bindings.assign("normal",90,{"key":KEY_T,"modifiers":0},ticket) and bindings.commit(ticket),"A native movement binding can be reassigned and committed")
	before=drive.size(); await push(KEY_W); check(drive.size()==before and keyboard.held.is_empty(),"Old W key no longer drives after reassignment")
	await push(KEY_T); check(drive.size()>before and drive.back().operation=="drive" and drive.back().flags==3,"Reassigned physical key drives with original run wire flags")
	await push(KEY_T,false)
	check(not bindings.assign("hotbar",1,{"key":KEY_Z,"modifiers":0},ticket),"A stale transaction cannot overwrite committed bindings")
	var reloaded:=Bindings.new(); surface.add_child(reloaded); reloaded.configure(storage); reloaded.install(table)
	check(reloaded.bindings_ready and reloaded.active.hotbar==bindings.active.hotbar and reloaded.active.normal.values[90]==98,"Fresh owner restores saved hotbar chords and the T movement mapping")
	var saved:=ConfigFile.new(); saved.load(storage)
	check(saved.get_value("positions","barter")==Vector2(23,45) and saved.get_value("interface","ui_scale")==1.5 and saved.get_section_keys("HotbarKeymapping").size()==36,"Saving all36 bindings preserves unrelated window and scale preferences")
	reloaded.close(); reloaded.free()
	ticket=bindings.begin(); bindings.defaults(ticket)
	check(bindings.pending.hotbar==Bindings.hotbar_defaults() and bindings.active.normal.values[90]!=101,"Defaults resets the pending transaction without changing active input")
	check(bindings.commit(ticket) and bindings.action_matches(90,event(KEY_W)),"Committed Defaults restores original movement and F-key defaults")
	ticket=bindings.begin()
	for index in 36:
		var code: int=KEY_A+index if index<26 else KEY_0+index-26
		check(bindings.assign("hotbar",index,{"key":code,"modifiers":0},ticket),"Hotbar slot is independently rebindable: "+str(index))
	check(bindings.commit(ticket),"All36 custom slot bindings commit together")
	for index in 36:
		var code: int=KEY_A+index if index<26 else KEY_0+index-26
		before=sent.size(); var drives_before:=drive.size(); await push(code)
		check(sent.size()==before+1 and sent.back().index==index and drive.size()==drives_before,"Rebound slot key activates its actual request without leaking movement: "+str(index))
		await push(code,false)
	ticket=bindings.begin(); bindings.start_capture("hotbar",0,ticket); bindings.cancel_requested.connect(bindings.retire); before=sent.size(); await push(KEY_ESCAPE)
	check(not bindings.capturing and bindings.pending.is_empty() and sent.size()==before,"Escape cancels the editor transaction without triggering a shortcut")
	var radial:=ReadyRadial.new(); surface.add_child(radial); radial.set_process(false); radial.key_bindings=bindings
	var radial_requests: Array=[]; radial.request.connect(func(message):radial_requests.append(message))
	present_radial(radial,0,[{"slot":0,"label":"Capture guard"}])
	ticket=bindings.begin(); bindings.start_capture("hotbar",0,ticket); await push(KEY_1)
	check(radial_requests.is_empty() and not radial.pending and bindings.pending.hotbar[0].key==KEY_1,"Assignment digits do not activate an already-open radial wheel before capture")
	bindings.retire()
	await radial_directions(bindings,radial,radial_requests)
	radial.reset(); radial.free()
	await keyhole_shortcut(bindings, storage, table)
	var state:=bindings.snapshot(); bindings.close(); keyboard.stop(); bar.reset(); pointer.free(); controller.free(); camera.free(); keyboard.free(); editor.free(); bar.free(); bindings.free(); surface.queue_free(); await process_frame; await process_frame
	var file:=FileAccess.open(output,FileAccess.WRITE); file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"bindings":state,"quickbar_requests":sent.size(),"drive_requests":drive.size(),"drive_release_trace":drive_release_trace,"preferences":storage,"physicalOSInputInjected":false,"logicalViewportInputInjected":true,"publicConnections":0,"fullKeySettingsParity":false,"scope":"Injected native SubViewport key routing,36 original and36 rebound hotbar request signals, cross-action conflicts, capture, movement/camera/highlight ownership and replacement preferences. No visible key editor, original-server acceptance or full UI parity."},"  ")+"\n"); file.close(); quit(0 if failures.is_empty() else 1)

func keyhole_shortcut(bindings: Bindings, storage: String, table: Dictionary) -> void:
	var policy := preload("res://systems/native_render/native_keyhole_policy.gd").new()
	var receipt := {"presses": 0}
	bindings.keyhole_toggle = func():
		receipt.presses += 1
		policy.toggle()
		return true
	bindings.highlight_changed.connect(policy.tooltip_edge)
	var ticket := bindings.begin()
	bindings.defaults(ticket)
	check(bindings.pending.normal.values[97] == 68 and bindings.pending.normal.values[108] == 68,
		"Defaults presents the installed competing Tab bindings")
	check(bindings.commit(ticket) and bindings.active.normal.values[97] == 68 and bindings.active.normal.values[108] == 0,
		"Installed active binding precedence keeps Tab for Tool Tip")
	policy.configure({"with-tooltip":true})
	await push(KEY_TAB)
	check(policy.active() and receipt.presses == 0, "The real instant-tooltip press enables the dissolve independently")
	await push(KEY_TAB,false)
	check(not policy.active(), "The instant-tooltip release disables the dissolve")
	policy.configure({"with-tooltip":false})
	ticket = bindings.begin()
	check(bindings.start_capture("normal",108,ticket), "The original dissolve action opens physical key capture")
	await push(KEY_BACKSPACE)
	await push(KEY_BACKSPACE,false)
	check(bindings.pending.normal.values[108] == 69 and receipt.presses == 0, "Physical capture stages the new mapping without toggling")
	bindings.retire()
	await push(KEY_BACKSPACE)
	await push(KEY_BACKSPACE,false)
	check(receipt.presses == 0, "Cancel keeps the dissolve action unbound")
	ticket = bindings.begin()
	check(bindings.start_capture("normal",108,ticket), "A new transaction captures the dissolve action")
	await push(KEY_BACKSPACE)
	await push(KEY_BACKSPACE,false)
	check(bindings.commit(ticket), "OK commits the new key")
	await push(KEY_BACKSPACE)
	var echoed := event(KEY_BACKSPACE)
	echoed.echo = true
	surface.push_input(echoed,true)
	await push(KEY_BACKSPACE,false)
	check(receipt.presses == 1 and not policy.active(), "The mapped press toggles once without toggling on repeat or release")
	var text_input := LineEdit.new()
	surface.add_child(text_input)
	text_input.grab_focus()
	await push(KEY_BACKSPACE)
	await push(KEY_BACKSPACE,false)
	check(receipt.presses == 1 and not policy.active(), "Focused text entry retains the mapped key")
	text_input.free()
	var reloaded := Bindings.new()
	surface.add_child(reloaded)
	reloaded.configure(storage)
	reloaded.install(table)
	check(reloaded.action_matches(108,event(KEY_BACKSPACE)) and reloaded.action_matches(97,event(KEY_TAB)),
		"The remap survives reload alongside its independent Tool Tip action")
	reloaded.free()
