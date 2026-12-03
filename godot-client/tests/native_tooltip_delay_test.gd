extends SceneTree
const Preferences=preload("res://systems/native_data/tooltip_preferences.gd")
const Settings=preload("res://systems/native_render_settings.gd")
const StockOptions=preload("res://systems/native_stock_options.gd")
const Tooltip=preload("res://systems/native_item_tooltip.gd")
const Plate=preload("res://systems/native_nameplate.gd")
const Bindings=preload("res://systems/native_key_bindings.gd")
const WorldInput=preload("res://systems/world_input.gd")
const Catalog=preload("res://systems/native_data/resource_catalog.gd")
const Table=preload("res://systems/native_data/two_da.gd")
const Inventory=preload("res://systems/server_inventory.gd")
const InventoryEquipment=preload("res://systems/native_inventory_equipment.gd")
const InventoryFrame=preload("res://systems/native_inventory_frame.gd")
const TooltipData=preload("res://systems/native_data/item_tooltip.gd")

class FixtureText extends RefCounted:
	func raw(value: Dictionary,_actor: int=0) -> String:
		return str(value.get("text",""))

var checks:=0
var failures: Array=[]
var input_observations: Array=[]
func check(value: bool,label: String) -> void:
	checks+=1
	if not value: failures.append(label)
func frames() -> void: await process_frame; await process_frame
func point_at(surface: Viewport,point: Vector2) -> void:
	var motion:=InputEventMouseMotion.new()
	motion.position=point; motion.global_position=point
	surface.push_input(motion,true)
	await frames()
func press_key(surface: Viewport,code: int,down: bool) -> void:
	var event:=InputEventKey.new()
	event.keycode=code; event.physical_keycode=code; event.pressed=down
	surface.push_input(event,true)
	await process_frame
func enter_value(surface: Viewport,control: SpinBox,value: String) -> void:
	var ancestor := control.get_parent()
	while is_instance_valid(ancestor) and not ancestor is ScrollContainer:
		ancestor = ancestor.get_parent()
	if ancestor is ScrollContainer:
		ancestor.ensure_control_visible(control)
		await frames()
	var point:=control.get_line_edit().get_global_rect().get_center()
	var motion:=InputEventMouseMotion.new(); motion.position=point; motion.global_position=point; surface.push_input(motion,true); await frames()
	for down in [true,false]:
		var click:=InputEventMouseButton.new(); click.position=point; click.global_position=point; click.button_index=MOUSE_BUTTON_LEFT; click.button_mask=MOUSE_BUTTON_MASK_LEFT if down else 0; click.pressed=down; surface.push_input(click,true); await frames()
	for down in [true,false]:
		var select:=InputEventKey.new(); select.keycode=KEY_A; select.physical_keycode=KEY_A; select.ctrl_pressed=true; select.pressed=down; surface.push_input(select,true); await frames()
	for character in value:
		for down in [true,false]:
			var typed:=InputEventKey.new(); typed.keycode=character.unicode_at(0); typed.physical_keycode=typed.keycode; typed.unicode=character.unicode_at(0) if down else 0; typed.pressed=down; surface.push_input(typed,true); await frames()
	for down in [true,false]:
		var event:=InputEventKey.new(); event.keycode=KEY_ENTER; event.physical_keycode=KEY_ENTER; event.pressed=down; surface.push_input(event,true); await frames()
	input_observations.append({"requested":value,"value":control.value,"text":control.get_line_edit().text,"delay":ProjectSettings.get_setting("gui/timers/tooltip_delay_sec")})
func _initialize() -> void: call_deferred("run")
func shared_tooltip_checks(surface: SubViewport,parent: Control,options: Settings,install: String) -> void:
	var controller:=Tooltip.new()
	parent.add_child(controller)
	controller.configure(parent,null,"",null)
	controller.plate=Plate.new(); controller.add_child(controller.plate); controller.plate.configure()
	var target:=Button.new()
	target.tooltip_text="Menu hint"; target.position=Vector2(20,20); target.size=Vector2(100,32)
	target.focus_mode=Control.FOCUS_NONE
	parent.add_child(target); controller.register_control(target)
	options.set_tooltip_delay_usec(1000000)
	await point_at(surface,target.get_global_rect().get_center())
	check(controller.wait_usec==1000000 and not controller.plate.visible,"The real menu hover captures its configured delay without an immediate popup")
	options.set_tooltip_delay_usec(2000000)
	await frames()
	check(controller.router.policy.saved==2000000 and controller.wait_usec==1000000 and controller.router.policy.remaining<1000000,"An active GUI hover keeps its old countdown when the normal delay changes")
	await point_at(surface,Vector2(10,150))
	await point_at(surface,target.get_global_rect().get_center())
	check(controller.wait_usec==2000000 and not controller.plate.visible,"The next real menu hover captures the new normal delay")
	var catalog:=Catalog.new()
	check(catalog.mount_install(install),"Original source for the active highlight mapping mounts read-only")
	var table:=Table.new().parse(catalog.get_resource("keymap",2017).get_string_from_ascii())
	var bindings:=Bindings.new()
	parent.add_child(bindings)
	bindings.install(table)
	check(bindings.bindings_ready,"The actual shipped Keymap is installed in the active binding owner")
	var world:=WorldInput.new()
	parent.add_child(world); world.set_key_bindings(bindings); world.set_physics_process(false)
	await press_key(surface,KEY_TAB,true)
	check(bindings.highlighted and world.tab and controller.plate.visible,"Hold activates world highlighting and gives the real menu tooltip an instant trigger")
	await press_key(surface,KEY_TAB,false)
	check(not bindings.highlighted and not world.tab and controller.router.policy.delay==2000000,"Release restores the normal GUI delay and clears world highlighting")
	for down in [true,false,true,false]: await press_key(surface,KEY_TAB,down)
	check(bindings.highlight_policy.held==0 and bindings.highlight_policy.phase==0,"The saved zero threshold never latches two real key presses")
	options.set_tooltip_doubletap(200)
	for down in [true,false,true,false]: await press_key(surface,KEY_TAB,down)
	check(bindings.highlight_policy.held==1 and bindings.highlight_policy.phase==4,"The edited threshold enables the native double-tap latch through real input")
	await create_timer(0.2).timeout
	check(bindings.highlighted and world.tab,"A real key refresh keeps the native world highlight latched")
	var edit:=LineEdit.new()
	parent.add_child(edit); edit.grab_focus(); await frames()
	await press_key(surface,KEY_TAB,true)
	await press_key(surface,KEY_TAB,false)
	check(not bindings.highlighted and not world.tab and bindings.highlight_policy.held==0,"Text focus retires the latch and keeps key input out of gameplay")
	bindings.close(); controller.close()
	world.queue_free(); bindings.queue_free(); controller.queue_free(); target.queue_free(); edit.queue_free()

func plain_tooltip_checks(surface: SubViewport,parent: Control) -> void:
	var router=preload("res://systems/native_tooltip_router.gd").acquire(surface)
	var previous:=Preferences.delay_usec
	var button:=Button.new()
	button.position=Vector2(20,20)
	button.size=Vector2(180,34)
	button.tooltip_text="Plain button help"
	parent.add_child(button)
	surface.notify_mouse_entered()
	Preferences.apply(300000)
	await point_at(surface,button.get_global_rect().get_center())
	check(router.current.get("control")==button and router.captured_delay==300000 and router.displayed.is_empty(),"Plain Control hover captures the live delay")
	check(button.get_tooltip(Vector2.ZERO).is_empty() and button.tooltip_text=="Plain button help","The shared owner suppresses only the duplicate Godot popup")
	Preferences.apply(900000)
	await create_timer(0.35).timeout
	check(router.displayed.get("control")==button and router.plain_panel.visible and router.plain_label.text==button.tooltip_text,"Changing the setting preserves the plain hover already in progress")
	await point_at(surface,Vector2(400,160))
	check(router.displayed.is_empty() and button.get_tooltip(Vector2.ZERO)==button.tooltip_text,"Leaving the Control hides its popup and releases the tooltip claim")
	await point_at(surface,button.get_global_rect().get_center())
	check(router.current.get("control")==button and router.captured_delay==900000 and router.displayed.is_empty(),"The next plain Control hover uses the changed delay")
	var covering_modal:=Panel.new()
	covering_modal.position=button.position
	covering_modal.size=button.size
	parent.add_child(covering_modal)
	await point_at(surface,button.get_global_rect().get_center())
	check(router.current.is_empty() and not router.plain_panel.visible,"An overlapping panel retires an underlying plain hover")
	covering_modal.queue_free()
	button.queue_free()
	await frames()
	var slider:=preload("res://systems/native_option_slider.gd").new()
	slider.position=Vector2(20,80)
	slider.size=Vector2(180,34)
	slider.tooltip_text="Slider help"
	parent.add_child(slider)
	await point_at(surface,slider.get_global_rect().get_center())
	check(router.current.get("control")==slider and slider.get_tooltip(Vector2.ZERO).is_empty(),"The real stock slider routes its help through the same owner")
	slider.queue_free()
	await frames()
	Preferences.apply(previous)

func installed_inventory_checks(surface: SubViewport,parent: Control,options: Settings,install: String,cache: String) -> void:
	var catalog:=Catalog.new()
	if not catalog.mount_install(install):
		check(false,"Installed inventory resources mount")
		return
	var scene:=Control.new()
	scene.size=parent.size
	parent.add_child(scene)
	var panel:=Inventory.new()
	scene.add_child(panel)
	panel.setup("")
	var equipment:=InventoryEquipment.new()
	scene.add_child(equipment)
	panel.native_equipment=equipment
	equipment.configure(panel,catalog,cache)
	var frame:=InventoryFrame.new()
	scene.add_child(frame)
	panel.native_frame=frame
	var text_owner:=FixtureText.new()
	frame.configure(panel,catalog,cache,text_owner,equipment)
	panel.item_tooltips=frame.tooltips
	panel.item_tooltips.prepare()
	var tooltip: Tooltip=frame.tooltips
	var deadline:=Time.get_ticks_msec()+12000
	while (not frame.layout_ready or not tooltip.plate.caption.has_meta("native_font_applied")) and frame.failure.is_empty() and equipment.failure.is_empty() and Time.get_ticks_msec()<deadline:
		await process_frame
	var ready: bool=frame.layout_ready and equipment.layout_ready and tooltip.plate.caption.has_meta("native_font_applied")
	check(ready,"Installed inventory and popup font publish: "+str([frame.failure,equipment.failure,frame.fonts.failed]))
	if not ready:
		scene.queue_free()
		await frames()
		return
	panel.present_received(true)
	var carried_name:="Backpack"
	var equipped_name:="Equipped"
	panel.receive({"kind":"inventory-view","viewId":1,"title":"Fixture","layout":[],
		"page":0,"armorClass":10,"summary":{"gold":0,"weight":1,"capacity":10},"items":[
			{"entryId":1,"itemId":111,"channel":"R","x":0,"y":0,"width":1,"height":1,"name":carried_name,
				"tooltip":TooltipData.project({"name":{"text":carried_name}},text_owner,0)},
			{"entryId":2,"itemId":112,"channel":"I","slot":16,"name":equipped_name,
				"tooltip":TooltipData.project({"name":{"text":equipped_name}},text_owner,0)}
		]})
	panel.position=Vector2(50,40)
	await frames()
	await point_at(surface,Vector2(5,5))
	options.set_tooltip_delay_usec(500000)
	var carried: Control=panel.buttons[1]
	var equipped: Control=panel.buttons[2]
	await point_at(surface,carried.get_global_rect().get_center())
	check(tooltip.target!=null and tooltip.target.get_ref()==carried and tooltip.wait_usec==500000 and not tooltip.plate.visible,
		"Actual repository cell hover starts the chosen half-second delay")
	options.set_tooltip_delay_usec(2000000)
	deadline=Time.get_ticks_msec()+1400
	while not tooltip.plate.visible and Time.get_ticks_msec()<deadline:
		await process_frame
	var shown_text: String=tooltip.plate.caption.get_parsed_text().replace("\n"," ").strip_edges()
	check(tooltip.wait_usec==500000 and tooltip.plate.visible and shown_text==carried_name,
		"The installed backpack tooltip completes its original countdown after the preference changes: "+str([tooltip.wait_usec,tooltip.plate.visible,shown_text]))
	await point_at(surface,equipped.get_global_rect().get_center())
	check(tooltip.target!=null and tooltip.target.get_ref()==equipped and tooltip.wait_usec==2000000 and not tooltip.plate.visible,
		"The actual equipment slot starts a fresh countdown at the new configured delay")
	deadline=Time.get_ticks_msec()+2750
	while not tooltip.plate.visible and Time.get_ticks_msec()<deadline:
		await process_frame
	check(tooltip.plate.visible and tooltip.plate.caption.get_parsed_text()==equipped_name,
		"The equipped item's caption appears using the new delay")
	panel.close_inventory()
	await frames()
	check(tooltip.target==null and not tooltip.plate.visible,"Closing the installed inventory clears its pending popup")
	scene.queue_free()
	await frames()

func run() -> void:
	var output:=""; var oracle_path:=""; var install:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.trim_prefix("--report=")
		if arg.begins_with("--oracle="): oracle_path=arg.trim_prefix("--oracle=")
		if arg.begins_with("--install="): install=arg.trim_prefix("--install=")
	if output.is_empty() or oracle_path.is_empty() or FileAccess.file_exists(output): quit(2); return
	var observed: Variant=JSON.parse_string(FileAccess.get_file_as_string(oracle_path))
	check(observed is Dictionary and observed.get("binarySha256","")=="3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a" and observed.get("callbacks",[]).size()==4 and observed.get("clocks",[]).size()==5,"Tooltip observations pin unchanged original configuration/callback/clock instructions")
	if observed is Dictionary:
		check(int(observed.defaultUsec)==Preferences.DEFAULT_USEC and int(observed.minimumUsec)==Preferences.MIN_USEC and int(observed.maximumUsec)==Preferences.MAX_USEC,"Native preference default/range match executed original registration slices")
		check(observed.callbacks.all(func(row):return int(row.delay)==int(row.input) and int(row.saved)==int(row.input) and int(row.counter)==12345),"Executed original callback changes configured delays while preserving the active counter")
		check(observed.clocks.all(func(row):return int(row.observedMicrosecondDelta)==int(row.providedMicrosecondDelta) if int(row.fixedRate)==0 else int(row.observedMicrosecondDelta)==1000000/int(row.fixedRate)),"Executed original snapshot writer/getter establish real and fixed-rate microsecond units")
	var path:=output+".preferences.cfg"; var layout:=output+".layout.cfg"
	check(Preferences.DEFAULT_USEC==100000 and Preferences.MIN_USEC==1000 and Preferences.MAX_USEC==5000000,"Original registration default/range are represented in microseconds")
	for value in [null,"100000",true,NAN,INF,0.1]: check(Preferences.clean(value)==100000,"Malformed typed preference restores the original default: "+str(value))
	for value in [null,"200",true,NAN,INF,0.1]: check(Preferences.clean_doubletap(value)==200,"Malformed typed double-tap preference restores the original default: "+str(value))
	check(Preferences.clean_doubletap(-1)==0 and Preferences.clean_doubletap(9223372036854775807)==1000,"Double-tap preference uses the executed original zero-to-one-second range")
	check(Preferences.clean(-1)==1000 and Preferences.clean(9223372036854775807)==5000000,"Persisted integer values stay within the original range")
	var config:=ConfigFile.new(); config.set_value("unrelated","keep",42); config.set_value("interface","tooltip_delay_usec","bad"); config.set_value("interface","tooltip_doubletap_ms","bad"); config.save(path)
	var surface:=SubViewport.new(); surface.size=Vector2i(1024,800); root.add_child(surface)
	var parent:=Control.new(); parent.size=Vector2(1024,800); surface.add_child(parent)
	var options:=Settings.new(); parent.add_child(options); options.setup(path,layout); options.show(); await frames(); await frames()
	check(options.tooltip_delay_usec==100000 and options.tooltip_delay_control.value==100 and is_equal_approx(float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec")),0.1),"Actual Client Options startup applies the original100ms default to the shared tooltip setting")
	check(options.tooltip_doubletap_ms==200 and options.tooltip_doubletap_control.value==200 and Preferences.doubletap_ms==200,"Actual Client Options startup applies the original200ms double-tap default")
	await enter_value(surface,options.tooltip_delay_control,"275")
	config.load(path)
	check(options.tooltip_delay_usec==275000 and config.get_value("interface","tooltip_delay_usec")==275000 and is_equal_approx(float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec")),0.275),"Actual numeric Enter changes and persists the shared tooltip delay without losing milliseconds/microseconds")
	check(config.get_value("unrelated","keep")==42,"Saving tooltip delay preserves unrelated settings")
	await enter_value(surface,options.tooltip_doubletap_control,"350"); config.load(path)
	check(options.tooltip_doubletap_ms==350 and Preferences.doubletap_ms==350 and config.get_value("interface","tooltip_doubletap_ms")==350 and config.get_value("interface","tooltip_delay_usec")==275000 and config.get_value("unrelated","keep")==42,"Actual double-tap input persists independently without changing tooltip delay or unrelated settings")
	await enter_value(surface,options.tooltip_doubletap_control,"10000")
	check(options.tooltip_doubletap_control.value==1000 and Preferences.doubletap_ms==1000,"Actual double-tap input clamps to the original1000ms maximum")
	await enter_value(surface,options.tooltip_doubletap_control,"-10")
	check(options.tooltip_doubletap_control.value==0 and Preferences.doubletap_ms==0,"Actual double-tap input permits the original zero threshold that disables latching")
	var tooltip:=Tooltip.new(); parent.add_child(tooltip); tooltip.set_process(false)
	tooltip.plate=Plate.new(); tooltip.add_child(tooltip.plate); tooltip.plate.configure()
	var target:=Button.new(); parent.add_child(target); tooltip.enter(target)
	check(tooltip.wait_usec==275000,"Actual native tooltip owner captures the configured delay when hover begins")
	await enter_value(surface,options.tooltip_delay_control,"10000")
	check(options.tooltip_delay_control.value==5000 and options.tooltip_delay_usec==5000000 and is_equal_approx(float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec")),5.0),"Actual numeric input clamps to the original five-second maximum")
	check(tooltip.wait_usec==275000,"Changing configuration preserves the existing native hover countdown's delay")
	tooltip.enter(target); check(tooltip.wait_usec==5000000,"A subsequent native hover captures the new configured delay")
	tooltip.close(); tooltip.queue_free(); target.queue_free(); await frames()
	await enter_value(surface,options.tooltip_delay_control,"-10")
	check(options.tooltip_delay_control.value==1 and options.tooltip_delay_usec==1000 and is_equal_approx(float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec")),0.001),"Actual numeric input clamps to the original one-millisecond minimum")
	await enter_value(surface,options.tooltip_delay_control,"150")
	await enter_value(surface,options.tooltip_doubletap_control,"375")
	options.queue_free(); await frames()
	options=Settings.new(); parent.add_child(options); options.setup(path,layout); await frames()
	check(options.tooltip_delay_usec==150000 and options.tooltip_delay_control.value==150 and is_equal_approx(float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec")),0.15),"A new native Options owner immediately restores the saved shared tooltip preference")
	check(options.tooltip_doubletap_ms==375 and options.tooltip_doubletap_control.value==375 and Preferences.doubletap_ms==375,"A new native Options owner immediately restores the saved double-tap threshold")
	var stock:=StockOptions.new(); parent.add_child(stock); stock.setup(options,layout); stock.open()
	stock.submit_search("ui.tooltip-delay"); await frames()
	var delay: SpinBox=stock.controls.tooltip_delay
	var delay_slider: HSlider=stock.controls.tooltip_delay_slider
	check(delay.min_value==1000 and delay.max_value==5000000 and delay.step==1 and delay.value==150000,"The stock delay editor shows the original raw microseconds and bounds")
	check(delay_slider.min_value==delay.min_value and delay_slider.max_value==delay.max_value and delay_slider.step==delay.step,"The bounded delay editors use the same raw range")
	await enter_value(surface,delay,"275123")
	check(Preferences.delay_usec==275123 and delay_slider.value==275123 and is_equal_approx(options.tooltip_delay_control.value,275.123),"Real Enter input preserves microsecond precision through both stock and custom controls")
	await enter_value(surface,delay,"5000001")
	check(Preferences.delay_usec==5000000,"The stock delay input is bounded at five seconds")
	await enter_value(surface,delay,"0")
	check(Preferences.delay_usec==1000,"The stock delay input is bounded at one millisecond")
	stock.controls.tooltip_delay_reset.pressed.emit()
	check(Preferences.delay_usec==100000 and delay.value==100000 and delay_slider.value==100000,"Stock Reset previews the default in both controls")
	await enter_value(surface,delay,"275123")
	stock.submit_search("input.keyboard.tooltip-doubletap-threshold"); await frames()
	var threshold: SpinBox=stock.controls.tooltip_doubletap
	var threshold_slider: HSlider=stock.controls.tooltip_doubletap_slider
	check(threshold.min_value==0 and threshold.max_value==1000 and threshold.step==1 and threshold.value==375,"The advanced stock threshold uses the original millisecond bounds")
	await enter_value(surface,threshold,"1001")
	check(Preferences.doubletap_ms==1000 and threshold_slider.value==1000,"Actual stock threshold input is bounded at one second")
	await enter_value(surface,threshold,"-1")
	check(Preferences.doubletap_ms==0 and threshold_slider.value==0,"Actual stock threshold input previews the disabled latch")
	stock.controls.tooltip_doubletap_reset.pressed.emit()
	check(Preferences.doubletap_ms==200 and threshold.value==200 and threshold_slider.value==200,"Threshold Reset previews the shipped default")
	config.load(path)
	check(config.get_value("interface","tooltip_delay_usec")==150000 and config.get_value("interface","tooltip_doubletap_ms")==375,"Both previews leave committed values alone")
	stock.controls.cancel.pressed.emit()
	check(Preferences.delay_usec==150000 and Preferences.doubletap_ms==375,"Cancel restores the active tooltip preferences")
	stock.open(); stock.submit_search("ui.tooltip-delay"); await frames()
	await enter_value(surface,delay,"275123")
	stock.submit_search("input.keyboard.tooltip-doubletap-threshold"); await frames()
	await enter_value(surface,threshold,"0")
	stock.controls.save.pressed.emit(); config.load(path)
	check(not stock.visible and config.get_value("interface","tooltip_delay_usec")==275123 and config.get_value("interface","tooltip_doubletap_ms")==0 and config.get_value("unrelated","keep")==42,"One Save retains the exact raw delay and disabled latch while preserving existing preferences")
	await plain_tooltip_checks(surface,parent)
	stock.queue_free(); options.queue_free(); await frames()
	options=Settings.new(); parent.add_child(options); options.setup(path,layout)
	check(Preferences.delay_usec==275123 and is_equal_approx(options.tooltip_delay_control.value,275.123) and Preferences.doubletap_ms==0,"A fresh settings owner immediately applies both saved stock values at full precision")
	if not install.is_empty():
		await shared_tooltip_checks(surface,parent,options,install)
		await installed_inventory_checks(surface,parent,options,install,output.get_base_dir().path_join("tooltip-inventory-assets"))
	options.queue_free(); parent.queue_free(); surface.queue_free(); await frames()
	var file:=FileAccess.open(output,FileAccess.WRITE); file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"inputs":input_observations,"scope":"Actual native Client Options input, original-source delay units/default/range, persistence and shared engine/item tooltip setting; full movement/ownership/pixel policy remains separate."},"\t")); file.close(); quit(0 if failures.is_empty() else 1)
