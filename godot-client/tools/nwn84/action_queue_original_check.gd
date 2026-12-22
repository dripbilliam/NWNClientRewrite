extends SceneTree
const Catalog=preload("res://systems/native_data/resource_catalog.gd")
const Art=preload("res://systems/native_ui_art.gd")
const Queue=preload("res://systems/server_action_queue.gd")
const Table=preload("res://systems/native_data/two_da.gd")
# Exercise the real notice owner without booting the gameplay desktop.
const Desktop=preload("res://systems/native_game_desktop.gd")
func _initialize() -> void:call_deferred("run")
func run() -> void:
	var install:="";var graphical:=false;var report:="";var cold_replacement_only:=false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--install="):install=arg.trim_prefix("--install=")
		elif arg=="--graphical":graphical=true
		elif arg.begins_with("--report="):report=arg.trim_prefix("--report=")
		elif arg=="--cold-replacement-only":cold_replacement_only=true
	if install.is_empty() or cold_replacement_only and (graphical or report.is_empty() or FileAccess.file_exists(report)):quit(2);return
	if graphical:
		root.set_flag(Window.FLAG_NO_FOCUS,true)
		var primary:=DisplayServer.get_primary_screen()
		for screen in DisplayServer.get_screen_count():
			if screen!=primary:
				root.current_screen=screen;root.position=DisplayServer.screen_get_position(screen)+Vector2i(80,80);break
		root.size=Vector2i(900,700)
	var catalog:=Catalog.new()
	if not catalog.mount_install(install):quit(3);return
	if cold_replacement_only:
		await check_cold_replacement(catalog,report)
		return
	catalog.build_resource_index()
	var source: Dictionary=Table.new().parse(catalog.get_resource("actions",2017).get_string_from_ascii())
	var icons: Array[String]=[]
	for row in source.get("orderedRows",[]):
		for column in row:
			if str(column).to_lower()=="iconresref":
				var candidate:=str(row[column]).to_lower()
				if not catalog.raster_location(candidate).is_empty() and candidate not in icons:icons.append(candidate)
				break
		if icons.size()>=2:break
	if icons.size()<2:quit(4);return
	var icon: String=icons[0]
	var art:=Art.new();root.add_child(art);art.configure(catalog,"")
	var owner:=Desktop.new();owner.art=art;owner.target_prompt=Label.new();root.add_child(owner.target_prompt);owner.target_prompt.hide()
	var queue:=Queue.new();root.add_child(queue);queue.setup(owner)
	queue.present([{"widgetSerial":1,"type":1,"group":1,"special":false,"icon":icon,"label":"Installed action"}])
	var shown_before_ready: bool=queue.visible and not queue.cohort_snapshot().ready
	var deadline:=Time.get_ticks_msec()+30000
	while Time.get_ticks_msec()<deadline and not queue.visible and queue.artwork_failure.is_empty() and queue.failure.is_empty():await process_frame
	var cohort: Dictionary=queue.cohort_snapshot()
	var shared: Dictionary=catalog.ui_asset_owner().lookup("raster",icon)
	var success: bool=graphical and not shown_before_ready and cohort.ready and queue.visible and cohort.images_ready==cohort.images_expected and not shared.is_empty() and shared.texture!=null
	queue.present([{"widgetSerial":1,"type":1,"group":1,"special":false,"icon":icons[1],"label":"Changed installed action"}])
	var rebind_gated: bool=not queue.visible
	deadline=Time.get_ticks_msec()+30000
	while Time.get_ticks_msec()<deadline and not queue.visible and queue.artwork_failure.is_empty():await process_frame
	var second_shared: Dictionary=catalog.ui_asset_owner().lookup("raster",icons[1])
	success=success and rebind_gated and queue.visible and queue.cohort_snapshot().ready and not second_shared.is_empty()
	queue.present([{"widgetSerial":1,"type":1,"group":1,"special":false,"icon":"nwn84_absent_action_icon","label":"Missing original action"}])
	deadline=Time.get_ticks_msec()+3000
	while Time.get_ticks_msec()<deadline and queue.artwork_failure.is_empty():await process_frame
	var missing_gated: bool=not queue.visible and not queue.artwork_failure.is_empty() and owner.target_prompt.visible and owner.target_prompt.text.contains("nwn84_absent_action_icon")
	missing_gated=missing_gated and owner.target_notice==owner.target_prompt.text and queue.artwork_notice==owner.target_notice
	owner.show_notice("Newer notice")
	queue.reset()
	var retained: bool=owner.target_prompt.visible and owner.target_prompt.text=="Newer notice" and owner.target_notice=="Newer notice"
	owner.clear_notice("Newer notice")
	success=success and missing_gated and retained and not owner.target_prompt.visible and owner.target_notice.is_empty() \
			and not queue.visible and queue.rows.is_empty() and queue.artwork_notice.is_empty()
	print(JSON.stringify({"success":success,"icons":icons,"cohort":cohort,"shown_before_ready":shown_before_ready,"rebind_gated":rebind_gated,"missing_gated":missing_gated,"newer_notice_retained":retained,"shared_raster":not shared.is_empty() and not second_shared.is_empty(),"failure":queue.failure}))
	queue.close();queue.free();art.close();art.free();owner.target_prompt.free();owner.free()
	quit(0 if success else 1)

func check_cold_replacement(catalog,report: String) -> void:
	var art:=Art.new();root.add_child(art);art.configure(catalog,"")
	var owner:=Desktop.new();owner.art=art
	var queue:=Queue.new();root.add_child(queue);queue.setup(owner)
	var initially_cold:=not queue.requested and not queue.layout_ready and queue.is_processing()
	queue.reset();queue.present([])
	var empty_reset_quiet: bool=not queue.requested and not queue.is_processing() and queue.assets.serial==0
	var replacement: Array=[{"widgetSerial":1,"type":1,"group":3,"special":false,"icon":"ir_use","label":"Replacement"}]
	queue.present(replacement)
	var resumed:=queue.is_processing() and queue.rows.size()==1
	var deadline:=Time.get_ticks_msec()+5000
	while not queue.layout_ready and queue.failure.is_empty() and Time.get_ticks_msec()<deadline:await process_frame
	var layout_ready:=queue.layout_ready and queue.failure.is_empty() and queue.jobs.is_empty() and queue.buttons.has(1)
	var model_requests:=int(queue.assets.serial)
	queue.present(replacement)
	await process_frame
	var starts_once:=model_requests==Queue.Plan.RESOURCES.size() and int(queue.assets.serial)==model_requests
	var retained_cancel_identity:=false
	if layout_ready:
		var cancels: Array=[]
		queue.cancel_requested.connect(func(type,group):cancels.append([type,group]))
		var prior: Button=queue.buttons[1]
		replacement[0].group=4
		queue.present(replacement)
		prior.pressed.emit()
		queue.buttons[1].pressed.emit()
		retained_cancel_identity=cancels==[[1,4]]
	var success: bool=initially_cold and empty_reset_quiet and resumed and layout_ready and starts_once and retained_cancel_identity
	var result:={"success":success,"initiallyCold":initially_cold,"emptyResetQuiet":empty_reset_quiet,"replacementResumed":resumed,"layoutReady":layout_ready,"modelRequests":model_requests,"startsOnce":starts_once,"replacementCancelIdentity":retained_cancel_identity}
	queue.close();queue.free();art.close();art.free();owner.free()
	await process_frame
	var file:=FileAccess.open(report,FileAccess.WRITE)
	file.store_string(JSON.stringify(result,"  ")+"\n")
	file.close()
	quit(0 if success else 1)
