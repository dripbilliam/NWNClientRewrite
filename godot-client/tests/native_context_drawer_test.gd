extends SceneTree

const Wheel=preload("res://systems/server_radial.gd")
const Settings=preload("res://systems/native_render_settings.gd")
const Catalog=preload("res://systems/native_data/resource_catalog.gd")
const Art=preload("res://systems/native_ui_art.gd")
const ModalOrder=preload("res://systems/native_data/modal_order.gd")
var surface: SubViewport
var wheel
var messages: Array=[]
var failures: Array[String]=[]
var checks:=0

func _initialize() -> void: run.call_deferred()

func check(condition: bool,label: String) -> void:
	checks+=1
	if not condition: failures.append(label)

func push_mouse(point: Vector2,button: MouseButton,pressed: bool) -> void:
	var event:=InputEventMouseButton.new()
	event.position=point
	event.global_position=point
	event.button_index=button
	event.pressed=pressed
	event.button_mask=(MOUSE_BUTTON_MASK_LEFT if button==MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if pressed else 0
	surface.push_input(event,true)
	await process_frame

func click(button: Control) -> void:
	var point:=button.get_global_rect().get_center()
	await push_mouse(point,MOUSE_BUTTON_LEFT,true)
	await push_mouse(point,MOUSE_BUTTON_LEFT,false)

func show_entries(id: int,depth: int=0) -> void:
	var entries: Array=[{"slot":0,"label":"Inspect target","canDrag":true,"uses":2},
		{"slot":1,"label":"Special abilities","submenu":true},{"slot":3,"label":"Unavailable","disabled":true}]
	if depth>0: entries=[{"slot":0,"label":"Use ability"}]
	wheel.receive({"kind":"action-menu","requestId":wheel.request_id,"menuId":id,"depth":depth,
		"title":"Actions" if depth==0 else "Special abilities","entries":entries})

func request(message: Dictionary) -> void:
	messages.append(message.duplicate(true))
	if message.kind=="radial-back": show_entries(12)
	if message.kind=="radial-select" and message.slot==1: show_entries(11,1)

func run() -> void:
	var output:=""
	var install:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.substr(9)
		if arg.begins_with("--install="): install=arg.substr(10)
	if output.is_empty() or FileAccess.file_exists(output): quit(2);return
	surface=SubViewport.new()
	surface.size=Vector2i(940,700)
	root.add_child(surface)
	surface.notify_mouse_entered()
	if DisplayServer.get_name()!="headless":
		root.set_flag(Window.FLAG_NO_FOCUS,true)
		for screen in DisplayServer.get_screen_count():
			if screen==DisplayServer.get_primary_screen(): continue
			root.current_screen=screen
			root.position=DisplayServer.screen_get_position(screen)+Vector2i(45,45)
			break
		root.size=surface.size
		surface.render_target_update_mode=SubViewport.UPDATE_ALWAYS
		var display:=TextureRect.new()
		display.texture=surface.get_texture()
		display.mouse_filter=Control.MOUSE_FILTER_IGNORE
		root.add_child(display)
	var settings:=Settings.new()
	surface.add_child(settings)
	settings.setup(output+".cfg","")
	wheel=Wheel.new()
	surface.add_child(wheel)
	wheel.request.connect(request)
	var order:=ModalOrder.new()
	wheel.set_modal_owner(order,func(id: int):
		if id!=wheel.request_id: return false
		wheel.reset()
		return true)
	var art: Art
	if not install.is_empty():
		var catalog:=Catalog.new()
		check(catalog.mount_install(install),"Owned installed game data supplies the action artwork")
		art=Art.new()
		surface.add_child(art)
		art.configure(catalog,output.get_base_dir().path_join("art-cache"))
		wheel.configure_art(art)
	settings.drawer_context_menu_changed.connect(wheel.set_drawer_style)
	var enhancements := settings.sections.get_node("Enhancements")
	var drawer_toggle: CheckBox
	for toggle in enhancements.find_children("*", "CheckBox", true, false):
		if toggle.text == "Use drawer-style context menus":
			drawer_toggle = toggle
			break
	if not is_instance_valid(drawer_toggle):
		push_error("Enhancements has no drawer-style context menu toggle")
		quit(1)
		return
	check(not drawer_toggle.button_pressed and not wheel.drawer_style,"The Enhancement starts with the radial default")
	drawer_toggle.button_pressed=true
	var reloaded:=Settings.new()
	surface.add_child(reloaded)
	reloaded.setup(output+".cfg","")
	check(wheel.drawer_style and reloaded.drawer_context_menu,"The drawer preference applies immediately and persists")
	var point:=Vector2(930,690)
	wheel.open_at(point,7,Vector3.ZERO,false)
	await push_mouse(point,MOUSE_BUTTON_RIGHT,false)
	check(wheel.active and messages.is_empty(),"Releasing the right-click that opened the drawer leaves it open")
	show_entries(10)
	await process_frame
	await process_frame
	var drawer=wheel.drawer
	check(drawer.visible and not wheel.stage.visible and wheel.blocks_pointer(drawer.get_global_rect().get_center()),"The active pointer region belongs to the drawer")
	check(wheel.modal_input.input_root==drawer and order.snapshot().records.size()==1,"The existing modal lease admits the drawer control")
	check(surface.get_visible_rect().encloses(drawer.get_global_rect()),"The drawer stays inside the viewport when opened near an edge")
	check(drawer.buttons[3].disabled and drawer.details[0].text=="2" and drawer.details[1].text=="›","Disabled actions, use counts, and nested actions remain visible")
	if is_instance_valid(art):
		wheel.bind_action_icon(0,"ir_examine")
		wheel.bind_action_icon(1,"ir_xability")
		wheel.bind_action_icon(3,"ir_attack")
		var deadline:=Time.get_ticks_msec()+8000
		while drawer.icons.values().any(func(icon):return icon.texture==null) and Time.get_ticks_msec()<deadline: await process_frame
		check(drawer.icons.values().all(func(icon):return icon.texture!=null),"The drawer loads its action icons through the normal artwork service")
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		surface.get_texture().get_image().save_png(output.trim_suffix(".json")+"-drawer.png")
	await click(drawer.buttons[3])
	check(messages.is_empty(),"A disabled drawer action sends no request")
	var payload: Dictionary=drawer.buttons[0].payload.duplicate()
	check(wheel.can_shortcut(payload),"Shortcut drag payload is admitted by the existing menu owner")
	await click(drawer.buttons[1])
	check(messages.size()==1 and messages.back().menuId==10 and wheel.menu_id==11 and drawer.heading.text=="Special abilities" and not wheel.can_shortcut(payload),"One click opens a live submenu and retires its parent shortcut payload")
	await click(drawer.back_button)
	check(messages.size()==2 and messages.back().kind=="radial-back" and wheel.menu_id==12 and wheel.depth==0,"Back returns through the existing menu stack")
	await click(drawer.buttons[0])
	check(messages.size()==3 and messages.back().kind=="radial-select" and messages.back().slot==0 and messages.back().menuId==12,"A leaf uses the original authoritative action request")
	var escape:=InputEventKey.new()
	escape.keycode=KEY_ESCAPE
	escape.pressed=true
	surface.push_input(escape,true)
	await process_frame
	check(not wheel.active and not drawer.visible and messages.back().kind=="radial-cancel","Escape dismisses a drawer even while an action is pending")
	check(order.snapshot().records.is_empty(),"Closing the drawer retires its modal lease")
	wheel.open_at(Vector2(400,200),7,Vector3.ZERO,false)
	show_entries(13)
	await push_mouse(Vector2(10,10),MOUSE_BUTTON_LEFT,true)
	await push_mouse(Vector2(10,10),MOUSE_BUTTON_LEFT,false)
	check(not wheel.active and messages.back().kind=="radial-cancel","Clicking outside dismisses the drawer")
	drawer_toggle.button_pressed=false
	wheel.open_at(Vector2(400,200),7,Vector3.ZERO,false)
	show_entries(14)
	check(not wheel.drawer_style and not drawer.visible and wheel.menu_art_pending,"Disabling the Enhancement returns to the original radial presentation")
	wheel.reset()
	if is_instance_valid(art): art.close()
	var file:=FileAccess.open(output,FileAccess.WRITE)
	file.store_string(JSON.stringify({"checks":checks,"passed":failures.is_empty(),"failures":failures},"  "))
	file.close()
	quit(0 if failures.is_empty() else 1)
