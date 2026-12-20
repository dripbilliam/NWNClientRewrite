extends Node
const Draggable=preload("res://systems/draggable_panel.gd")
const Geometry=preload("res://systems/native_data/inventory_equipment_layout.gd")
const Gui=preload("res://systems/native_data/inventory_frame_layout.gd")
const Text=preload("res://systems/server_text.gd")
var owner_frame
var panel
var body: RichTextLabel
var check_button: Button
var checkbox_label: Label
var buttons: Dictionary={}
var state: Dictionary={}
var context: Array=[]
var seen:=-1
var wanted:=false
var enabled:=true
var preferences
var layout_ready:=false
var pending_id:=-1
var alloy
func configure(owner) -> void:
	owner_frame=owner; var config:=ConfigFile.new()
	if config.load(owner.panel.settings_path)==OK: enabled=bool(config.get_value("ui","party_invite_popup",true))
	if owner.panel.alloy_inputs!=null:
		alloy=preload("res://tools/alloy/cx_invitation.gd").new(self)
		set_process_input(false)
func bind_preferences(value) -> void:
	preferences=value
	# The stock HUD copies the setting when initialized. Its own checkbox
	# writes the live HUD value directly, independently of Game Options.
	enabled=preferences.party_invite_popup
func _lifetime() -> Array:
	var actor:Dictionary=owner_frame.desktop.actor()
	return [actor.get("nativeLifetime"),actor.get("clientKnownLifetime")]
func current_notice() -> bool:
	if not wanted or not is_instance_valid(owner_frame) or owner_frame.closed or owner_frame.desktop.closed \
			or state.get("scope",[])!=owner_frame.scope() or state.get("inviter",-1)!=owner_frame.invitation(): return false
	if alloy==null: return true
	var notice=owner_frame.desktop.state.get("partyInviteNotice")
	return notice is Dictionary and int(notice.get("serial",-1))==state.notice and state.lifetime==_lifetime() \
			and not owner_frame.desktop.actor().get("replicationRemoved",false) \
			and int(notice.get("inviter",-1))==state.inviter
func _withdraw() -> void:
	if pending_id>=0: owner_frame.pending.erase(pending_id)
	wanted=false; pending_id=-1; state.clear()
	if alloy!=null:
		alloy.cancel_input()
	elif is_instance_valid(panel): panel.hide()
func observe() -> void:
	var scope: Array=owner_frame.scope()
	if scope!=context: reset_view(); context=scope
	var notice=owner_frame.desktop.state.get("partyInviteNotice")
	var inviter: int=owner_frame.invitation()
	if alloy!=null and wanted and not current_notice(): _withdraw()
	if inviter<0 or inviter==2130706432:
		wanted=false
		if is_instance_valid(panel): panel.hide()
		return
	if not notice is Dictionary or int(notice.get("serial",-1))<=seen: return
	if alloy!=null and int(notice.get("inviter",-1))!=inviter: return
	if not enabled:
		seen=int(notice.serial)
		return
	wanted=true
	if alloy==null and not layout_ready: return
	seen=int(notice.serial); pending_id=-1; state={"scope":scope.duplicate(),"inviter":inviter,"notice":seen}
	if alloy!=null:
		state.lifetime=_lifetime()
		return
	panel.show(); panel.move_to_front(); panel._clamp()
	var resolved: String=owner_frame.desktop.owner_ui.text.resolve({"strRef":0x104d8},owner_frame.desktop.actor_id,{"localCustomTokens":{0:str(notice.get("name",""))}})
	body.clear(); body.push_paragraph(HORIZONTAL_ALIGNMENT_CENTER); Text.append(body,preload("res://systems/native_data/rich_text.gd").parse(resolved)); body.pop(); check_button.set_pressed_no_signal(not enabled)
	# Only a new notice reaches here. Disabling clears Godot's held press
	# before the same controls can send an answer to the new inviter.
	for button in buttons.values():
		button.disabled=true
		button.disabled=false
func activate(layout: Dictionary,models: Dictionary) -> void:
	var name:=str(layout.get("Obj_ResRef","")).to_lower(); var main:=Geometry.model(models[name]); var origin: Vector2=-main.bounds.position; var parsed:=Gui.elements(layout,models,origin)
	if not str(parsed.error).is_empty(): owner_frame.fail(str(parsed.error)); return
	for tag in ["okbutton","cancelbutton","rejectbutton","disablepartyinvitecheck"]:
		if not parsed.entries.has(tag): owner_frame.fail("Missing original invitation control: "+tag); return
	if not parsed.entries.has("messagelabel"): owner_frame.fail("Missing original invitation message label"); return
	panel=Draggable.new(); owner_frame.desktop.owner_ui.controls.add_child(panel); panel.configure("Party invitation","party-invitation",Vector2(260,180),owner_frame.panel.settings_path); panel.window_column.hide(); panel.add_theme_stylebox_override("panel",StyleBoxEmpty.new()); panel.custom_minimum_size=main.bounds.size; panel.size=main.bounds.size; panel.close_hides=false; panel.close_requested.connect(func():reply("ignore"))
	var stage:=Control.new(); panel.add_child(stage); stage.size=main.bounds.size; stage.mouse_filter=Control.MOUSE_FILTER_IGNORE; owner_frame.picture(stage,name,Rect2(Vector2.ZERO,main.bounds.size))
	var drag:=Control.new(); stage.add_child(drag); drag.position=Vector2(0,0); drag.size=Vector2(main.bounds.size.x,18); drag.mouse_filter=Control.MOUSE_FILTER_STOP; drag.gui_input.connect(panel._title_input)
	for tag in ["okbutton","cancelbutton","rejectbutton"]:
		var button:=Button.new(); stage.add_child(button); owner_frame.frame.button(button,parsed.entries[tag],stage,models,false)
		var ref:=0x104d6 if tag=="okbutton" else 0x1051a if tag=="cancelbutton" else int(parsed.entries[tag].caption.get("Obj_StrRef",-1)); owner_frame.frame.button_caption(button,owner_frame.desktop.owner_ui.text.raw({"strRef":ref})); buttons[tag]=button
	buttons.okbutton.pressed.connect(func():reply("accept")); buttons.cancelbutton.pressed.connect(func():reply("ignore")); buttons.rejectbutton.pressed.connect(func():reply("reject"))
	check_button=Button.new(); stage.add_child(check_button); check_button.toggle_mode=true; owner_frame.button(check_button,parsed.entries.disablepartyinvitecheck,stage,true); check_button.toggled.connect(func(value):set_enabled(not value))
	var entry: Dictionary=parsed.entries.messagelabel; body=Text.label({}); stage.add_child(body); body.position=entry.rect.position; body.size=entry.rect.size; body.fit_content=false; body.scroll_active=false; body.mouse_filter=Control.MOUSE_FILTER_IGNORE; owner_frame.frame.font_style(body,entry.caption)
	for child in layout.get("Obj_ChildList",[]):
		if str(child.get("Obj_Tag","")).to_lower()=="disablepartyinvitecheck":
			var nested:=Gui.elements(child,models,parsed.entries.disablepartyinvitecheck.offset)
			if not str(nested.error).is_empty() or not nested.entries.has("tguilabel"): owner_frame.fail("Missing original nested invitation preference caption"); return
			var label_entry: Dictionary=nested.entries.tguilabel; checkbox_label=owner_frame.make_label(stage,label_entry,owner_frame.desktop.owner_ui.text.raw({"strRef":int(label_entry.caption.get("Obj_StrRef",-1))})); checkbox_label.clip_text=false
	layout_ready=true; panel.hide()
func set_enabled(value: bool) -> void:
	if alloy!=null and not current_notice(): return
	var error: Error
	if is_instance_valid(preferences):
		error=preferences.save_party_invite_popup_now(value)
	else:
		var config:=ConfigFile.new()
		config.load(owner_frame.panel.settings_path)
		config.set_value("ui","party_invite_popup",value)
		error=config.save(owner_frame.panel.settings_path)
	if error!=OK:
		if is_instance_valid(check_button): check_button.set_pressed_no_signal(not enabled)
		owner_frame.set_help("Could not save the party invitation preference."); return
	enabled=value
func reply(operation: String) -> void:
	if pending_id>=0 or not current_notice(): return
	var request:={"operation":operation,"targetId":int(state.inviter)}
	if alloy!=null:
		request.noticeSerial=state.notice
		var player_id:=int(owner_frame.desktop.state.partyInviteNotice.get("inviterPlayerId",-1))
		if player_id>=0: request.inviterPlayerId=player_id
	owner_frame.send("native-party",request,true); pending_id=owner_frame.serial
	if alloy==null:
		for button in buttons.values(): button.disabled=true
func receive(message: Dictionary) -> void:
	if int(message.get("requestId",-1))!=pending_id: return
	pending_id=-1
	if message.get("accepted",false): _withdraw()
	elif alloy==null:
		for button in buttons.values(): button.disabled=false
func reset_view() -> void:
	_withdraw()
	# The last server notice stays in the header across area and owner changes.
	if alloy==null: seen=-1
func blocks_pointer(point: Vector2) -> bool:
	if alloy!=null: return alloy.pick(point)>=0
	return is_instance_valid(panel) and panel.visible and panel.get_global_rect().has_point(point)
func snapshot() -> Dictionary:
	var active=alloy.panel if alloy!=null else panel
	return {"ready":alloy.view>=0 if alloy!=null else layout_ready,"visible":is_instance_valid(active) and active.visible,"enabled":enabled,"pending":pending_id>=0}
func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or event.keycode!=KEY_ESCAPE: return
	if alloy!=null or not is_instance_valid(panel) or not panel.is_visible_in_tree() or not current_notice(): return
	var windows: Array=panel.get_parent().get_children(); windows.reverse()
	for window in windows:
		if window is Draggable and window.is_visible_in_tree():
			if window==panel: reply("ignore"); get_viewport().set_input_as_handled()
			return
func close() -> void:
	reset_view()
	if alloy!=null: alloy.close()
	if is_instance_valid(panel): panel.queue_free()
