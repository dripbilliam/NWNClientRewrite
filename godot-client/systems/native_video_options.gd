extends Control
signal prepared
signal artwork_ready
signal finished
const Assets=preload("res://systems/native_data/asset_service.gd")
const Plan=preload("res://systems/native_data/video_options_layout.gd")
const Repeat=preload("res://systems/native_data/gui_repeat.gd")
const ModalButtons=preload("res://systems/native_data/modal_button_capture.gd")
var frame
var text_owner
var settings
var assets
var models: Dictionary={}
var jobs: Dictionary={}
var requested: Dictionary={}
var source: Dictionary={}
var definition: Dictionary={}
var buttons: Dictionary={}
var labels: Dictionary={}
var scope: Array=[]
var held: Dictionary={}
var revision:=0
var layout_ready:=false
var artwork_announced:=false
var closed:=false
var failure:=""
var pending_scale:=1.0
var displayed_scale:=1.0
var applied:=false
var applying:=""
var close_after_apply:=false
var selected_mode: Dictionary={}
var attempted_mode_id: Array=[]
var local_error:=""
var row_buttons: Array[Button]=[]
var mode_list: VBoxContainer
var mode_scroll: ScrollContainer
var scrollbar
var repeat_clock:=Repeat.new()
var arrow:=0
var mode_signature: Array=[]
var mode_screen: int=-1
var layout_path:="user://native-menu-layout.cfg"
var retained_position:=Vector2.INF
var dragging:=false
var drag_offset:=Vector2.ZERO
var modal_lease=preload("res://systems/native_data/modal_lease.gd").new()
var button_capture:=ModalButtons.new()
var _entry_configuration: Dictionary={}
func set_modal_order(order,surfaces=null,canvas: CanvasLayer=null) -> void:
	modal_lease.configure(self,order,surfaces,canvas);modal_lease.bind_input(self)
	if not modal_lease.admission_changed.is_connected(modal_admission_changed):modal_lease.admission_changed.connect(modal_admission_changed)
	if visible and not scope.is_empty() and modal_lease.ticket.is_empty():modal_lease.activate(scope)
func modal_admission_changed(admitted: bool) -> void:
	if not admitted:
		dragging=false;held.clear();reset_pointer_capture()
func allows_pointer_capture() -> bool:
	return not closed and is_visible_in_tree() and modal_lease.admits()
func has_pointer_capture() -> bool:
	return allows_pointer_capture() and (button_capture.active() or is_instance_valid(scrollbar) and scrollbar.has_pointer_capture())
func reset_pointer_capture() -> void:
	button_capture.cancel()
	stop_arrow()
	if is_instance_valid(scrollbar):
		scrollbar.cancel_drag()
		scrollbar.stop_repeat()
func configure(painter,text,catalog,cache_path: String,service,placement_path: String="user://native-menu-layout.cfg") -> void:
	frame=painter; text_owner=text; settings=service; mouse_filter=Control.MOUSE_FILTER_STOP; hide()
	layout_path=placement_path
	var saved:=ConfigFile.new()
	if not layout_path.is_empty() and saved.load(layout_path)==OK:
		var value: Variant=saved.get_value("positions","video-options",Vector2.INF)
		if value is Vector2 and value.is_finite(): retained_position=value
	assets=Assets.new(); add_child(assets); assets.configure(catalog); assets.cache_directory=cache_path; assets.maximum_workers=2; assets.completed.connect(received)
	jobs[assets.request("options_vidmodes",2047,"gff")]="@layout"
	for name in ["scrollbar_simple","pb_scrl_up","pb_scrl_down"]: request_model(name)
	settings.changed.connect(settings_changed)
	if settings.has_signal("video_applied"): settings.video_applied.connect(video_result)
	get_viewport().size_changed.connect(place)
func begin_entry_configuration(painter,text,catalog,cache_path: String,service,placement_path: String="user://native-menu-layout.cfg") -> Dictionary:
	if closed or not _entry_configuration.is_empty():return {}
	_entry_configuration={"phase":0,"painter":painter,"text":text,"catalog":catalog,"cache_path":cache_path,"service":service,"placement_path":placement_path}
	return _entry_configuration
func entry_configuration_phase(state: Dictionary) -> String:
	const PHASES=["initialize","asset_service","layout_request","scrollbar_request","scroll_up_request","scroll_down_request","signals","complete"]
	return PHASES[clampi(int(state.get("phase",0)),0,PHASES.size()-1)]
func entry_configuration_step(state: Dictionary) -> Dictionary:
	if state.is_empty() or not is_same(_entry_configuration,state) or closed or is_queued_for_deletion():return {"done":true,"accepted":false}
	match int(state.phase):
		0:
			frame=state.painter; text_owner=state.text; settings=state.service; mouse_filter=Control.MOUSE_FILTER_STOP; hide()
			layout_path=str(state.placement_path)
			var saved:=ConfigFile.new()
			if not layout_path.is_empty() and saved.load(layout_path)==OK:
				var value: Variant=saved.get_value("positions","video-options",Vector2.INF)
				if value is Vector2 and value.is_finite():retained_position=value
		1:
			assets=Assets.new(); add_child(assets); assets.configure(state.catalog); assets.cache_directory=str(state.cache_path); assets.maximum_workers=2; assets.completed.connect(received)
		2:jobs[assets.request("options_vidmodes",2047,"gff")]="@layout"
		3:request_model("scrollbar_simple")
		4:request_model("pb_scrl_up")
		5:request_model("pb_scrl_down")
		6:
			settings.changed.connect(settings_changed)
			if settings.has_signal("video_applied"): settings.video_applied.connect(video_result)
			get_viewport().size_changed.connect(place)
		7:
			_entry_configuration={}
			return {"done":true,"accepted":true}
	if not is_same(_entry_configuration,state) or closed or is_queued_for_deletion():return {"done":true,"accepted":false}
	state.phase=int(state.phase)+1
	return {"done":false,"accepted":false}
func finish_entry_configuration() -> void:
	# A worker may finish before the last request is queued. Publish only after
	# the menu has installed its modal and prepared/finished connections.
	if closed or not _entry_configuration.is_empty() or not jobs.is_empty() or source.is_empty() or not failure.is_empty() or layout_ready:return
	definition=Plan.parse(source,models)
	if not str(definition.error).is_empty():failure=str(definition.error)
	else:build()
func request_model(name: String) -> void:
	if name.is_empty() or requested.has(name): return
	requested[name]=true; jobs[assets.request(name,2002,"actor-model")]=name
func request_tree(node: Dictionary) -> void:
	request_model(str(node.get("Obj_ResRef","")).to_lower())
	for child in node.get("Obj_ChildList",[]): request_tree(child)
func received(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var name: String=jobs[id]; jobs.erase(id)
	if not str(result.get("error","")).is_empty(): failure=name+": "+str(result.error); return
	if name=="@layout": source=result.value.root; request_tree(source)
	else: models[name]=result.value
	if not _entry_configuration.is_empty() or not jobs.is_empty() or source.is_empty() or not failure.is_empty(): return
	definition=Plan.parse(source,models)
	if not str(definition.error).is_empty(): failure=str(definition.error); return
	build()
func build() -> void:
	if closed or layout_ready: return
	size=definition.size; custom_minimum_size=size; frame.image(definition.resource,definition.main.rect,self)
	var scale_entry: Dictionary=definition.entries.intlabel
	frame.image(str(scale_entry.resource),scale_entry.rect,self)
	for tag in ["applybutton","okbutton","cancelbutton","xbutton","intupbutton","intdownbutton"]:
		var button: Button=frame.create_button(definition.entries[tag],self,models); buttons[tag]=button
		frame.button_caption(button,text_owner.raw({"strRef":int(definition.entries[tag].caption.get("Obj_StrRef",-1))}))
		button_capture.bind(button,allows_pointer_capture)
		button.button_down.connect(capture.bind(tag))
		button.button_up.connect(stop_arrow)
		if tag not in ["intupbutton","intdownbutton"]: button.pressed.connect(invoke.bind(tag))
	for tag in Plan.LABELS:
		var entry: Dictionary=definition.entries[tag]; var label: Label=frame.create_label(entry,self); label.clip_text=false
		labels[tag]=label
		if tag=="tguilabel": label.mouse_filter=Control.MOUSE_FILTER_STOP; label.gui_input.connect(title_input)
		label.text=text_owner.raw({"strRef":int(entry.caption.get("Obj_StrRef",-1))})
		if entry.get("floating",false): label.minimum_size_changed.connect(place_label.bind(tag)); place_label(tag)
		elif tag=="intlabel":
			label.position=entry.offset+entry.model.hooks.text-Vector2(0,9); label.size=Vector2(260,18)
	var entry: Dictionary=definition.entries.videomodelist
	frame.image(entry.resource,entry.rect,self)
	var lo: Vector2=entry.offset+entry.model.hooks.text0; var hi: Vector2=entry.offset+entry.model.hooks.text1
	mode_scroll=ScrollContainer.new(); add_child(mode_scroll); mode_scroll.position=lo.min(hi); mode_scroll.size=(hi-lo).abs(); mode_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	mode_list=VBoxContainer.new(); mode_list.add_theme_constant_override("separation",0); mode_scroll.add_child(mode_list)
	mode_list.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	scrollbar=preload("res://systems/native_scrollbar.gd").new(); add_child(scrollbar); scrollbar.configure(frame,models,entry,mode_scroll)
	visibility_changed.connect(func():
		if not is_visible_in_tree():reset_pointer_capture())
	if not scrollbar.failure.is_empty(): failure=scrollbar.failure; return
	layout_ready=true; settings_changed(); place(); prepared.emit()
func place_label(tag: String) -> void:
	if closed or not labels.has(tag): return
	var label: Label=labels[tag]; var entry: Dictionary=definition.entries[tag]; var extent:=label.get_combined_minimum_size()
	label.size=extent; label.position=entry.anchor-extent*Vector2(float(entry.caption.get("AurString_AlignH",0)),float(entry.caption.get("AurString_AlignV",0)))
func place() -> void:
	if not layout_ready or closed: return
	var maximum: Vector2=(get_viewport_rect().size-size).max(Vector2.ZERO)
	position=retained_position.clamp(Vector2.ZERO,maximum) if retained_position.is_finite() else maximum*0.5
func title_input(event: InputEvent) -> void:
	if not modal_lease.admits():return
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		dragging=event.pressed
		if dragging: drag_offset=event.global_position-global_position; move_to_front()
func save_position() -> void:
	retained_position=position
	if layout_path.is_empty(): return
	var saved:=ConfigFile.new(); saved.load(layout_path); saved.set_value("positions","video-options",position); saved.save(layout_path)
func _input(event: InputEvent) -> void:
	if closed or not visible or not modal_lease.admits(): return
	if dragging and event is InputEventMouseMotion: position=(event.position-drag_offset).clamp(Vector2.ZERO,(get_viewport_rect().size-size).max(Vector2.ZERO))
	if dragging and event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and not event.pressed: dragging=false; save_position()
func show_page(value: Array) -> void:
	if closed or not art_ready(): return
	revision+=1; scope=value.duplicate(); held.clear(); reset_pointer_capture()
	displayed_scale=settings.applied_scale; pending_scale=displayed_scale
	if applying.is_empty(): applied=false
	close_after_apply=false; local_error=""
	attempted_mode_id=Plan.mode_id(settings.active_selection)
	# CVideoModePanel only selects its current/nearest row on opening in
	# fullscreen. Ordinary windowed panels open without a selected row.
	selected_mode=settings.active_selection if not settings.current().windowed else {}
	if selected_mode.is_empty() and not settings.current().windowed:
		var mode: Dictionary=settings.current()
		selected_mode=Plan.mode_for_startup(settings.modes(),Vector2i(mode.width,mode.height),int(mode.refresh),settings.screen_info().get("current",{}))
	refresh(); show(); place()
	modal_lease.activate(scope)
func capture(tag: String) -> void:
	if not modal_lease.admits():return
	held[tag]=revision;if_arrow(tag)
func stop_arrow() -> void: repeat_clock.stop(); arrow=0
func if_arrow(tag: String) -> void:
	if tag not in ["intupbutton","intdownbutton"]: return
	arrow=1 if tag=="intupbutton" else -1; step_scale(); repeat_clock.begin()
func step_scale() -> void:
	if closed or not is_visible_in_tree() or arrow==0 or not modal_lease.admits() or settings.mode_change_pending(): return
	var current: Dictionary=settings.current()
	pending_scale=Plan.scale_step(pending_scale,arrow>0,float(current.minimum),draft_maximum(current)); refresh()
func draft_maximum(current: Dictionary) -> float:
	if selected_mode.is_empty(): return float(current.maximum)
	return Plan.desired_scale(int(selected_mode.width),int(selected_mode.height),current.unconstrained)
func select_mode(row: Dictionary) -> void:
	if closed or not is_visible_in_tree() or not modal_lease.admits() or settings.mode_change_pending() or row.is_empty() or mode_signature.is_empty(): return
	var selected_id := Plan.mode_id(row)
	var available_rows: Array = mode_signature[0]
	if not available_rows.any(func(available): return Plan.mode_id(available) == selected_id): return
	selected_mode=row
	local_error=""
	pending_scale=minf(pending_scale,draft_maximum(settings.current()))
	refresh()
func _process(delta: float) -> void:
	if not closed and not artwork_announced:
		var cohort: Dictionary=cohort_snapshot()
		if cohort.ready or not cohort.failures.is_empty(): artwork_announced=true; artwork_ready.emit()
	if not closed and is_visible_in_tree() and arrow!=0 and repeat_clock.tick(int(round(delta*1000000)),buttons.intupbutton.is_hovered() if arrow>0 else buttons.intdownbutton.is_hovered()): step_scale()
func invoke(tag: String) -> void:
	if closed or not is_visible_in_tree() or not modal_lease.admits() or int(held.get(tag,-1))!=revision: return
	held.erase(tag)
	if tag in ["cancelbutton","xbutton"]: finish_page(); return
	if tag in ["applybutton","okbutton"]:
		if settings.mode_change_pending(): return
		var selected_id:=Plan.mode_id(selected_mode)
		var changed_mode:=not selected_id.is_empty() and selected_id!=attempted_mode_id
		var previous_id:=attempted_mode_id
		if changed_mode or selected_id.is_empty(): local_error=""
		if changed_mode:
			attempted_mode_id=selected_id
		applying=tag
		if not settings.apply_video_choice(pending_scale,selected_mode if changed_mode else {}):
			attempted_mode_id=previous_id
			applying=""
func video_result(accepted: bool) -> void:
	if applying.is_empty(): return
	var tag:=applying
	applying=""
	if accepted:
		applied=true
		if not settings.display_error.is_empty(): local_error=settings.display_error
		pending_scale=settings.applied_scale
		refresh()
	var should_close:=close_after_apply or (accepted and tag=="okbutton")
	close_after_apply=false
	if should_close:
		if visible: finish_page()
		elif applied: settings.commit()
func finish_page() -> void:
	if closed: return
	if not applying.is_empty():
		close_after_apply=true
		return
	if dragging: dragging=false; save_position()
	if applied and settings.commit()!=OK:
		local_error="The display settings could not be saved"
		refresh()
		return
	applied=false; revision+=1; held.clear(); stop_arrow();modal_lease.retire(); hide(); finished.emit()
func retire_scope() -> void:
	if visible and applying.is_empty(): finish_page()
	elif visible:
		# A departing world or lobby no longer owns focus. The window owner
		# can settle this application-wide transaction without reopening it.
		modal_lease.retire(); hide(); close_after_apply=true
	else: modal_lease.retire()
	revision+=1; held.clear(); stop_arrow()
func settings_changed() -> void:
	if closed or not layout_ready: return
	artwork_announced=false # A new mode list can request a different thumb.
	if visible:
		# The original label refresh seeds New UI Scale again when the effective
		# scale changes by 0.09 or more, such as when an automatic scale resizes.
		if absf(Plan.f(displayed_scale-settings.applied_scale))>=0.09:
			displayed_scale=settings.applied_scale
			pending_scale=displayed_scale
		else:
			pending_scale=minf(pending_scale,draft_maximum(settings.current()))
	refresh()
func refresh() -> void:
	if not layout_ready or closed: return
	var current: Dictionary=settings.current()
	labels.currres.text="%s : %dx%d"%[text_owner.raw({"strRef":0x1b5a1 if current.windowed else 0x1b59c}),current.width,current.height]
	labels.currscale.text="%s : %.1f"%[text_owner.raw({"strRef":0x1b59d}),displayed_scale if visible else current.scale]
	labels.newres.text=text_owner.raw({"strRef":0x1b5a3 if current.windowed else 0x1b5a2})
	var state_error: String=local_error if not local_error.is_empty() else settings.display_error
	if not state_error.is_empty(): labels.newres.text=state_error
	mode_screen=get_window().current_screen if is_inside_tree() else -1
	var rows: Array=settings.modes(); var signature: Array=[rows,settings.error,settings.query_ready]
	if signature!=mode_signature:
		mode_signature=signature.duplicate(true)
		rebuild_modes(rows)
	var chosen:=Plan.mode_id(selected_mode)
	if not chosen.is_empty() and not rows.any(func(row): return Plan.mode_id(row)==chosen): selected_mode={}
	var maximum:=draft_maximum(current)
	pending_scale=minf(pending_scale,maximum)
	labels.intlabel.text="%s (%s:%.1f,%s:%.1f)"%[text_owner.raw({"strRef":0x1b59e}),text_owner.raw({"strRef":0x1b59f}),current.minimum,text_owner.raw({"strRef":0x1b5a0}),maximum]
	labels.intedit.text="%.1f"%pending_scale
	var pending: bool=settings.mode_change_pending()
	for tag in ["applybutton","okbutton","intupbutton","intdownbutton"]: buttons[tag].disabled=pending
	for index in row_buttons.size():
		var button:=row_buttons[index]
		button.disabled=pending
		button.set_pressed_no_signal(not selected_mode.is_empty() and Plan.mode_id(rows[index])==Plan.mode_id(selected_mode))
func rebuild_modes(rows: Array) -> void:
	for child in mode_list.get_children(): mode_list.remove_child(child); child.queue_free()
	row_buttons.clear()
	for row: Dictionary in rows:
		var button:=Button.new()
		button.text=str(row.label)
		button.alignment=HORIZONTAL_ALIGNMENT_LEFT
		button.flat=true
		button.toggle_mode=true
		# CGuiListBox invokes the selected row on its primary mouse-down edge.
		# It inherits CGuiEdit's passive capture handlers, unlike a GUI button.
		button.action_mode=BaseButton.ACTION_MODE_BUTTON_PRESS
		button.focus_mode=Control.FOCUS_NONE
		button.add_theme_font_size_override("font_size",14)
		mode_list.add_child(button)
		frame.font_style(button,definition.entries.videomodelist.caption)
		button.pressed.connect(select_mode.bind(row))
		row_buttons.append(button)
	if rows.is_empty():
		var status: String=settings.error
		if status.is_empty():
			status="No display modes available for this monitor." if settings.query_ready else "Reading display modes…"
		var label:=Label.new(); mode_list.add_child(label); frame.font_style(label,definition.entries.videomodelist.caption); label.text=status; label.mouse_filter=Control.MOUSE_FILTER_IGNORE
func cohort_snapshot() -> Dictionary:
	var result:={"scope":"video_options","ready":false,"models_expected":requested.size(),"models_ready":models.size(),"images_expected":0,"images_ready":0,"fonts_expected":0,"fonts_ready":0,"pending":[],"failures":[]}
	if closed: result.failures.append("Video page owner is closed")
	if not failure.is_empty(): result.failures.append(failure)
	if not layout_ready:
		if result.failures.is_empty(): result.pending.append("GFF/model layout")
		return result
	if not is_instance_valid(frame) or not is_instance_valid(frame.art) or not is_instance_valid(frame.fonts):
		result.failures.append("Video page artwork/font owners are unavailable"); return result
	if is_instance_valid(settings) and not settings.query_ready:result.pending.append("display modes")
	if models.size()!=requested.size(): result.failures.append("Resolved video model cohort is incomplete")
	for node in find_children("*","TextureRect",true,false):
		var key:=str(node.get_meta("native_gui_art_key",""))
		# ScrollContainer also creates Godot-owned TextureRects for its bars.
		if key.is_empty():
			if node.get_meta("native_gui_static_image",false): result.failures.append("Unregistered video image: "+str(node.name))
			continue
		result.images_expected+=1
		if node.texture!=null: result.images_ready+=1
		elif frame.art.failed.has(key): result.failures.append("Video image "+key+": original artwork failed")
		else: result.pending.append("image:"+key)
	for node in find_children("*","Label",true,false)+row_buttons:
		var name:=str(node.get_meta("native_font_resource",""))
		if name.is_empty(): continue # Source captions without a font use the existing default.
		result.fonts_expected+=1
		if str(node.get_meta("native_font_applied",""))==name: result.fonts_ready+=1
		elif frame.fonts.failed.has(name): result.failures.append("Video font "+name+": "+str(frame.fonts.failed[name]))
		else: result.pending.append("font:"+name)
	for button in buttons.values():
		var data: Dictionary=frame.button_geometry.get(button.get_instance_id(),{})
		if data.is_empty(): result.failures.append("Unregistered video button: "+str(button.name)); continue
		for pair in data.styles.values():
			result.images_expected+=1
			var key: String=frame.art.models.model_key(str(data.resource),str(pair[1]),data.overrides)
			if pair[0].texture!=null: result.images_ready+=1
			elif frame.art.failed.has(key): result.failures.append("Video button image "+key+": original artwork failed")
			else: result.pending.append("image:"+key)
	if not is_instance_valid(scrollbar): result.failures.append("Video scrollbar is unavailable")
	elif not scrollbar.failure.is_empty(): result.failures.append(scrollbar.failure)
	elif not scrollbar.art_ready or scrollbar.thumb_image_key!=scrollbar.thumb_key: result.pending.append("video scrollbar")
	result.ready=result.failures.is_empty() and result.pending.is_empty() and result.models_ready==result.models_expected
	return result
func art_ready() -> bool:
	return bool(cohort_snapshot().ready)
func snapshot() -> Dictionary:
	return {"ready":layout_ready,"failure":failure,"visible":visible,"pending_scale":pending_scale,"applied":applied,"applying":not applying.is_empty(),"mode_rows":row_buttons.size(),"mode_selection_enabled":not row_buttons.is_empty(),"selected_mode":Plan.mode_id(selected_mode),"scope":scope.duplicate(),"jobs":jobs.size(),"native_only":true}
func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT,NOTIFICATION_APPLICATION_FOCUS_OUT]:reset_pointer_capture()
	if what==NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if dragging: dragging=false; save_position()
	elif what==NOTIFICATION_WM_POSITION_CHANGED and not closed and layout_ready and is_visible_in_tree() and get_window().current_screen!=mode_screen:
		refresh()
func close() -> void:
	if closed: return
	_entry_configuration={}
	retire_scope(); closed=true
	modal_lease.close()
	if is_instance_valid(settings) and settings.changed.is_connected(settings_changed): settings.changed.disconnect(settings_changed)
	if is_instance_valid(settings) and settings.has_signal("video_applied") and settings.video_applied.is_connected(video_result): settings.video_applied.disconnect(video_result)
	if is_instance_valid(scrollbar): scrollbar.close()
	if is_instance_valid(assets): assets.close()
	jobs.clear(); frame=null; text_owner=null; settings=null
func _exit_tree() -> void: close()
