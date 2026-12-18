extends Node
signal context_prepared
# CGuiInGameChatWindow/Prompt source geometry over the received native chat owner.
const Assets=preload("res://systems/native_data/asset_service.gd")
const Plan=preload("res://systems/native_data/chat_hud_layout.gd")
const Prompt=preload("res://systems/native_data/chat_prompt.gd")
const Text=preload("res://systems/server_text.gd")
const Scrollbar=preload("res://systems/native_scrollbar.gd")
const Preferences=preload("res://systems/native_data/chat_preferences.gd")
const DialogFont=preload("res://systems/native_data/large_dialog_font.gd")
const Options=preload("res://systems/native_chat_options.gd")
const Backdrop=preload("res://systems/native_chat_backdrop.gd")
const Categories=preload("res://systems/native_data/chat_categories.gd")
const Reply=preload("res://systems/native_data/chat_reply.gd")
const ReplyLayout=preload("res://systems/native_data/chat_reply_layout.gd")
const ReplyButton=preload("res://systems/native_chat_reply_button.gd")
const BOTH_HISTORY_PANES := 0b11
const EnhancementUI = preload("res://systems/native_chat_enhancement_ui.gd")
var owner_ui
var panel
var frame
var dialog_fonts
var assets
var models: Dictionary={}
var jobs: Dictionary={}
var definition: Dictionary={}
var stage: Control
var panes: Array=[]
var mode_button: Button
var mode_label: Label
var popup: Control
var popup_background: TextureRect
var mode_options: Array=[]
var prompt_background: TextureRect
var entry_clip: Control
var notice: Label
var requested:=false
var layout_ready:=false
var closed:=false
var failure:=""
var mode:=2
var split:=false
var heights: Array=[134.0,134.0]
var expanded: Array=[134.0,134.0]
var hud_layout_baseline: Dictionary = {}
var drag: Dictionary={}
var storage:=""
var revision:=-1
var epoch:=0
var scroll_restore: Array=[]
var preferences: Dictionary=Preferences.DEFAULTS.duplicate()
var options_window
var context
var context_pane:=-1
var context_epoch:=-1
var admitted: Array=[{},{}]
var reply_plan: Dictionary={}
var rendering_history:=false
var chat_activation_probe:=OS.get_cmdline_user_args().has("--nwn62-chat-activation-phases")
var activation_probe_active:=false
var activation_history_us:=0
var activation_history_calls:=0
var static_art_keys: Array[String]=[]
var art_pending:=true
var art_error:=""
var art_notice: Label
var chat_enhancement: Node
var _chat_enhancement_enabled := false
var _chat_profile := ""

func set_chat_enhancement(enabled: bool, profile: String) -> void:
	var changed_profile := _chat_profile != profile
	var changed_setting := _chat_enhancement_enabled != enabled
	_chat_enhancement_enabled = enabled
	_chat_profile = profile
	if closed or not layout_ready or (not enabled and not is_instance_valid(chat_enhancement)):
		return
	if is_instance_valid(chat_enhancement) and not changed_profile and not changed_setting:
		return
	if not is_instance_valid(chat_enhancement):
		chat_enhancement = EnhancementUI.new()
		add_child(chat_enhancement)
		chat_enhancement.configure(self)
	elif changed_profile and not chat_enhancement.profile.is_empty():
		# No search, prompt or reader should reveal another account's history.
		panel.rows.clear()
		chat_enhancement.original_entry.clear()
		for pane in panes:
			pane.follow_end = true
		scroll_restore.clear()
	chat_enhancement.set_profile(enabled, profile)
	refresh_chat_tab()

func refresh_chat_tab(positions: Array = []) -> void:
	if not layout_ready or closed:
		return
	if is_instance_valid(context):
		context.reset()
	refresh_modes()
	rebuild_admission()
	if not positions.is_empty():
		scroll_restore.clear()
		for index in panes.size():
			panes[index].follow_end = positions[index].follow_end
			scroll_restore.append(positions[index].snapshot)
	place(false)
	render_history()

func chat_tab() -> String:
	return chat_enhancement.model.active if is_instance_valid(chat_enhancement) and chat_enhancement.model != null else "all"

func history_split() -> bool:
	return split and chat_tab() == "all"
func configure(ui,catalog,cache_path: String,layout: String) -> void:
	owner_ui=ui; panel=ui.chat; panel.native_skin=self; frame=ui.inventory.frame_skin; storage=layout
	dialog_fonts=ui.get("popup_fonts")
	preferences=Preferences.load_settings(storage); split=bool(preferences.split); panel.history_limit=int(preferences.history)
	options_window=Options.acquire(panel.get_viewport(),storage); options_window.settings_changed.connect(apply_preferences); options_window.latest_requested.connect(jump_latest)
	options_window.original_requested.connect(original_preset)
	frame.fonts.loaded.connect(font_loaded)
	if is_instance_valid(dialog_fonts): dialog_fonts.loaded.connect(font_loaded)
	var saved:=ConfigFile.new()
	if not storage.is_empty() and saved.load(storage)==OK:
		split=bool(saved.get_value("chat-hud","split",false))
		for index in 2: heights[index]=float(saved.get_value("chat-hud","height%d"%index,134.0)); expanded[index]=heights[index]
	assets=Assets.new(); add_child(assets); assets.configure(catalog); assets.cache_directory=cache_path; assets.maximum_workers=2; assets.completed.connect(prepared)
	art_notice=Label.new(); panel.add_child(art_notice); art_notice.position=Vector2(80,24); art_notice.size=Vector2(600,48); art_notice.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART; art_notice.mouse_filter=Control.MOUSE_FILTER_IGNORE; art_notice.hide()
	request_models()
	request_static_art()
	panel.get_viewport().size_changed.connect(place)
	panel.entry.focus_entered.connect(focused.bind(true)); panel.entry.focus_exited.connect(focused.bind(false)); panel.entry.gui_input.connect(entry_input)
	panel.get_child(0).hide()
func _process(_delta: float) -> void:
	if closed: return
	if art_pending:admit_art()
	if layout_ready and revision!=int(owner_ui.text.revision): refresh_modes()
func request_models() -> void:
	if requested or closed:return
	requested=true
	for name in Plan.RESOURCES:
		var id: int=assets.request(name,2002,"actor-model" if name in ["scrollbar_simple","but_chat_reply"] else "mdl-original")
		if id<0:failure=str(assets.failure);return
		jobs[id]=name
func request_static_art() -> void:
	if closed or not is_instance_valid(frame) or not is_instance_valid(frame.art):return
	for name in ["ctl_lst_chatmode","but_chat_bar360","but_chat_bar720"]:static_art_keys.append(frame.art.request_model(name,""))
	for clip in ["up","hilite","down"]:static_art_keys.append(frame.art.request_model("ctl_btn_chatmode",clip))
	for name in ["pb_scrl_up","pb_scrl_down"]:
		for clip in ["up","hilite","down"]:static_art_keys.append(frame.art.request_model(name,clip))
	static_art_keys.append(frame.art.request_model("pnl_chat_prompt","",{},0,"",[],Rect2(0,-20,2040,23)))
	for name in ["edit_chat_left","edit_chat_right","edit_chat_main"]:
		static_art_keys.append(frame.art.request_model(name,"",{},0,"",[],Rect2(0,-10,720.0 if name=="edit_chat_main" else 360.0,2048)))
	frame.fonts.request(Plan.FONT)
	chat_fonts().request(DialogFont.font_name(false))
	chat_fonts().request(DialogFont.font_name(true))
	chat_fonts().request(message_font_name())
func art_snapshot() -> Dictionary:
	var result:={"ready":false,"models_expected":Plan.RESOURCES.size(),"models_ready":models.size(),"images_expected":0,"images_ready":0,"fonts_expected":0,"fonts_ready":0,"pending":[],"failures":[]}
	if not failure.is_empty():result.failures.append(failure)
	if not is_instance_valid(frame) or not is_instance_valid(frame.art):result.failures.append("Original chat artwork owner is unavailable");return result
	for key in static_art_keys:
		result.images_expected+=1
		if key.is_empty():result.failures.append("Original chat artwork could not be requested")
		elif frame.art.textures.has(key):result.images_ready+=1
		elif frame.art.failed.has(key):result.failures.append("Chat artwork "+key+": "+str(frame.art.failed[key]))
		else:result.pending.append("image:"+key)
	if not layout_ready:
		if result.failures.is_empty():result.pending.append("Original chat layout")
		return result
	if models.size()!=Plan.RESOURCES.size():result.failures.append("Original chat model cohort is incomplete")
	for control in [panel.entry,mode_label,notice]+mode_options:
		var expected_font := Plan.FONT if control == notice else dialog_font_name()
		var font_owner = frame.fonts if control == notice else chat_fonts()
		result.fonts_expected+=1
		if str(control.get_meta("native_font_applied",""))==expected_font:result.fonts_ready+=1
		elif font_owner.failed.has(expected_font):result.failures.append("Chat font: "+str(font_owner.failed[expected_font]))
		else:result.pending.append("font:"+expected_font)
	var message_font := message_font_name()
	for pane in panes:
		result.fonts_expected+=1
		if str(pane.label.get_meta("native_font_applied",""))==message_font:result.fonts_ready+=1
		elif chat_fonts().failed.has(message_font):result.failures.append("Chat message font: "+str(chat_fonts().failed[message_font]))
		else:result.pending.append("font:"+message_font)
	for background in [prompt_background]+panes.map(func(pane):return pane.background):
		result.images_expected+=1
		if background.source_texture!=null and background.texture!=null:result.images_ready+=1
		else:result.pending.append("chat-background")
	result.images_expected+=1
	if popup_background.texture!=null:result.images_ready+=1
	else:result.pending.append("chat-mode-popup")
	var button_data: Dictionary=frame.button_geometry.get(mode_button.get_instance_id(),{})
	if button_data.is_empty():result.failures.append("Original chat mode button is unavailable")
	for pair in button_data.get("styles",{}).values():
		result.images_expected+=1
		if pair[0].texture!=null:result.images_ready+=1
		else:result.pending.append("chat-mode-button")
	for pane in panes:
		result.images_expected+=1
		if pane.handle_image.texture!=null:result.images_ready+=1
		else:result.pending.append("chat-handle")
		if pane.container.visible:
			if not str(pane.bar.failure).is_empty():result.failures.append("Chat scrollbar: "+str(pane.bar.failure))
			elif not pane.bar.art_ready:result.pending.append("chat-scrollbar")
			for arrow in [pane.bar.up,pane.bar.down]:
				var arrow_data: Dictionary=frame.button_geometry.get(arrow.get_instance_id(),{}) if is_instance_valid(arrow) else {}
				if arrow_data.is_empty():result.failures.append("Original chat scrollbar button is unavailable");continue
				for pair in arrow_data.styles.values():
					result.images_expected+=1
					if pair[0].texture!=null:result.images_ready+=1
					else:result.pending.append("chat-scrollbar-button")
	result.ready=result.failures.is_empty() and result.pending.is_empty() and result.models_ready==result.models_expected
	return result
func admit_art() -> void:
	var snapshot: Dictionary=art_snapshot()
	if snapshot.ready:
		art_pending=false;art_error="";art_notice.hide();stage.show()
	elif not snapshot.failures.is_empty():
		art_pending=false;art_error=str(snapshot.failures[0]);art_notice.text="Chat art unavailable: "+art_error;art_notice.show()
func prepared(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var name: String=jobs[id]; jobs.erase(id)
	if not str(result.get("error","")).is_empty(): failure=name+": "+str(result.error); return
	models[name]=result.value
	if jobs.is_empty() and failure.is_empty(): activate()
func image(resource: String,parent: Control) -> TextureRect:
	var target:=TextureRect.new(); parent.add_child(target); target.mouse_filter=Control.MOUSE_FILTER_IGNORE; target.expand_mode=TextureRect.EXPAND_IGNORE_SIZE; target.stretch_mode=TextureRect.STRETCH_SCALE; return target
func activate() -> void:
	var activation_started:=Time.get_ticks_usec() if chat_activation_probe else 0
	var phase_started:=activation_started
	var phases: Dictionary={}
	definition=Plan.parse(models)
	if not str(definition.error).is_empty(): failure=str(definition.error); return
	reply_plan=ReplyLayout.parse(models.but_chat_reply)
	if not str(reply_plan.error).is_empty(): failure=str(reply_plan.error); return
	if chat_activation_probe:
		phases.parse_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
		activation_probe_active=true;activation_history_us=0;activation_history_calls=0
	var bind_started:=0
	var direct_bind_us:=0
	var dialog_name := dialog_font_name()
	layout_ready=true; panel.add_theme_stylebox_override("panel",StyleBoxEmpty.new()); panel.mouse_filter=Control.MOUSE_FILTER_IGNORE; panel.custom_minimum_size=Vector2.ZERO
	if chat_activation_probe:phases.layout_setup_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	context=preload("res://systems/server_radial.gd").new()
	if chat_activation_probe:phases.context_new_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	panel.add_child(context)
	if chat_activation_probe:
		phases.context_add_us=Time.get_ticks_usec()-phase_started
		phases.context_create_us=phases.context_new_us+phases.context_add_us;phase_started=Time.get_ticks_usec()
	context.configure_art(frame.art); context.configure_text(frame.fonts); context.request.connect(context_request)
	context.configure_count_font(options_window,chat_fonts())
	if chat_activation_probe:phases.context_bind_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	stage=Control.new(); panel.add_child(stage); stage.mouse_filter=Control.MOUSE_FILTER_IGNORE; stage.hide()
	if chat_activation_probe:
		phases.stage_create_us=Time.get_ticks_usec()-phase_started
		phases.context_stage_us=phases.layout_setup_us+phases.context_create_us+phases.context_bind_us+phases.stage_create_us
		phase_started=Time.get_ticks_usec();phases.pane_us=[]
	for index in 2:
		var container:=Control.new(); stage.add_child(container); container.mouse_filter=Control.MOUSE_FILTER_IGNORE
		var background:=Backdrop.new(); container.add_child(background); var handle:=Control.new(); container.add_child(handle); handle.mouse_filter=Control.MOUSE_FILTER_STOP; handle.mouse_default_cursor_shape=Control.CURSOR_VSIZE; handle.gui_input.connect(handle_input.bind(index))
		var handle_image:=NinePatchRect.new(); handle.add_child(handle_image); handle_image.mouse_filter=Control.MOUSE_FILTER_IGNORE; handle_image.patch_margin_left=12; handle_image.patch_margin_right=12
		var scroll:=ScrollContainer.new(); container.add_child(scroll); scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED; scroll.mouse_filter=Control.MOUSE_FILTER_STOP; scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_NEVER
		var body:=Control.new(); scroll.add_child(body); body.mouse_filter=Control.MOUSE_FILTER_PASS; body.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		var label: RichTextLabel=panel.messages if index==0 else panel.system_messages
		label.reparent(body,false); label.fit_content=true; label.scroll_active=false; label.custom_minimum_size=Vector2.ZERO; label.mouse_filter=Control.MOUSE_FILTER_PASS; label.selection_enabled=true; label.context_menu_enabled=false; label.add_theme_constant_override("outline_size",0)
		label.gui_input.connect(pane_input.bind(index)); scroll.gui_input.connect(pane_input.bind(index))
		label.minimum_size_changed.connect(sync_content.bind(index))
		var bar:=Scrollbar.new(); container.add_child(bar)
		var grip:=Control.new(); container.add_child(grip); grip.size=Vector2(12,12); grip.mouse_default_cursor_shape=Control.CURSOR_HSIZE; grip.gui_input.connect(width_input.bind(index))
		panes.append({"container":container,"background":background,"handle":handle,"handle_image":handle_image,"scroll":scroll,"body":body,"label":label,"replies":{},"wanted_replies":{},"bar":bar,"grip":grip,"resource":"","background_resource":"","handle_resource":""})
		var range_control:=scroll.get_v_scroll_bar()
		panes[index].follow_end=true
		panes[index].scroll_bounds=Vector2(range_control.max_value,range_control.page)
		panes[index].writing_scroll=false
		range_control.value_changed.connect(scroll_position_changed.bind(index))
		range_control.changed.connect(scroll_bounds_changed.bind(index))
		if chat_activation_probe:phases.pane_us.append(Time.get_ticks_usec()-phase_started);phase_started=Time.get_ticks_usec()
	prompt_background=Backdrop.new(); stage.add_child(prompt_background)
	if chat_activation_probe:bind_started=Time.get_ticks_usec()
	prompt_background.configure(frame.art,"pnl_chat_prompt",Rect2(0,-20,2040,23))
	if chat_activation_probe:direct_bind_us+=Time.get_ticks_usec()-bind_started
	entry_clip=Control.new(); stage.add_child(entry_clip); entry_clip.clip_contents=true; entry_clip.mouse_filter=Control.MOUSE_FILTER_IGNORE
	panel.entry.reparent(entry_clip,false); panel.entry.placeholder_text=""; panel.entry.max_length=0; panel.entry.custom_minimum_size=Vector2.ZERO; panel.entry.add_theme_font_size_override("font_size",14)
	for state in ["normal","focus","read_only"]: panel.entry.add_theme_stylebox_override(state,StyleBoxEmpty.new())
	if chat_activation_probe:bind_started=Time.get_ticks_usec()
	chat_fonts().bind(panel.entry,dialog_name)
	if chat_activation_probe:direct_bind_us+=Time.get_ticks_usec()-bind_started
	panel.entry.minimum_size_changed.connect(place_entry)
	if chat_activation_probe:phases.prompt_entry_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	mode_button=Button.new(); stage.add_child(mode_button); var rect: Rect2=definition.models.ctl_btn_chatmode.bounds
	if chat_activation_probe:bind_started=Time.get_ticks_usec()
	frame.button(mode_button,{"resource":"ctl_btn_chatmode","rect":rect,"offset":Vector2.ZERO},stage,models,false)
	if chat_activation_probe:direct_bind_us+=Time.get_ticks_usec()-bind_started
	mode_button.pressed.connect(toggle_modes)
	if chat_activation_probe:bind_started=Time.get_ticks_usec()
	mode_label=frame.button_caption(mode_button,"",14)
	if chat_activation_probe:direct_bind_us+=Time.get_ticks_usec()-bind_started
	if chat_activation_probe:bind_started=Time.get_ticks_usec()
	chat_fonts().bind(mode_label,dialog_name)
	if chat_activation_probe:direct_bind_us+=Time.get_ticks_usec()-bind_started
	mode_label.modulate.a=0.65
	popup=Control.new(); stage.add_child(popup); popup.mouse_filter=Control.MOUSE_FILTER_IGNORE; popup.hide()
	popup_background=image("",popup); var popup_rect: Rect2=definition.models.ctl_lst_chatmode.bounds; popup_background.position=popup_rect.position; popup_background.size=popup_rect.size
	if chat_activation_probe:bind_started=Time.get_ticks_usec()
	frame.art.bind(popup_background,"ctl_lst_chatmode","texture",true,"")
	if chat_activation_probe:direct_bind_us+=Time.get_ticks_usec()-bind_started
	var lo: Vector2=definition.models.ctl_lst_chatmode.hooks.text0; var hi: Vector2=definition.models.ctl_lst_chatmode.hooks.text1
	for index in Prompt.MODES.size():
		var option:=Button.new(); popup.add_child(option); option.focus_mode=Control.FOCUS_NONE; option.position=Vector2(lo.x,lo.y+index*17); option.size=Vector2(hi.x-lo.x,17)
		for state in ["normal","hover","pressed","disabled","focus"]: option.add_theme_stylebox_override(state,StyleBoxEmpty.new())
		if chat_activation_probe:bind_started=Time.get_ticks_usec()
		chat_fonts().bind(option,dialog_name)
		if chat_activation_probe:direct_bind_us+=Time.get_ticks_usec()-bind_started
		option.alignment=HORIZONTAL_ALIGNMENT_LEFT; option.pressed.connect(select_mode.bind(index)); mode_options.append(option)
	notice=Label.new(); stage.add_child(notice); notice.mouse_filter=Control.MOUSE_FILTER_IGNORE
	if chat_activation_probe:bind_started=Time.get_ticks_usec()
	frame.fonts.bind(notice,Plan.FONT)
	if chat_activation_probe:direct_bind_us+=Time.get_ticks_usec()-bind_started
	notice.add_theme_color_override("font_color",Color(1,0.8,0.3)); notice.hide()
	panel.set_meta("native_window_omit_body",true)
	var regions: Array=[weakref(prompt_background),weakref(entry_clip),weakref(mode_button),weakref(popup_background)]
	for pane in panes:
		for control in [pane.background,pane.handle,pane.scroll,pane.grip]: regions.append(weakref(control))
	panel.set_meta("native_window_extras",regions)
	if chat_activation_probe:
		phases.mode_popup_meta_us=Time.get_ticks_usec()-phase_started
		phases.construct_bind_us=phases.context_stage_us+phases.pane_us[0]+phases.pane_us[1]+phases.prompt_entry_us+phases.mode_popup_meta_us
		phases.direct_bind_us=direct_bind_us;phase_started=Time.get_ticks_usec()
	refresh_modes()
	if chat_activation_probe:phases.refresh_modes_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	apply_message_font()
	if chat_activation_probe:phases.font_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	place()
	if chat_activation_probe:phases.place_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	rebuild_admission()
	if chat_activation_probe:phases.admission_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	render_history()
	if chat_activation_probe:phases.final_history_call_us=Time.get_ticks_usec()-phase_started;phase_started=Time.get_ticks_usec()
	if _chat_enhancement_enabled:
		set_chat_enhancement(_chat_enhancement_enabled, _chat_profile)
	context_prepared.emit()
	if chat_activation_probe:
		phases.notify_us=Time.get_ticks_usec()-phase_started
		phases.history_all_us=activation_history_us;phases.history_calls=activation_history_calls
		phases.total_us=Time.get_ticks_usec()-activation_started
		phases.rows=panel.rows.size();phases.panes=panes.size();phases.models=models.size()
		activation_probe_active=false
		print("NWN62_CHAT_ACTIVATION_PHASES ",JSON.stringify(phases))
func refresh_modes() -> void:
	if not layout_ready or closed: return
	revision=int(owner_ui.text.revision)
	for index in mode_options.size(): mode_options[index].text=owner_ui.text.raw({"strRef":int(Prompt.MODES[index].ref)})
	var tab := chat_tab()
	mode_button.disabled = tab != "all"
	mode_label.text = (owner_ui.text.raw({"strRef":int(Prompt.MODES[mode].ref)}) if tab == "all" else chat_enhancement.tabs.get_tab_title(chat_enhancement.tabs.current_tab)) + ":"
	if is_instance_valid(context) and context.active and not context.pending: fill_context()
func set_split(value: bool) -> void:
	if closed or split==value: return
	split=value
	preferences.split=value
	preferences.mask_combined=Categories.ALL; preferences.mask_left=Categories.LEFT; preferences.mask_right=Categories.RIGHT
	if is_instance_valid(context): context.reset()
	for pane in panes: pane.resource="" # Reconfigure original edit/rail hooks.
	rebuild_admission(); place(); render_history(); save(); options_window.reflect(preferences)
func place(update_history: bool = true) -> void:
	if not layout_ready or closed or not panel.get_parent() is Control: return
	var inverse: Transform2D=panel.get_parent().get_global_transform_with_canvas().affine_inverse(); var viewport: Rect2=panel.get_viewport_rect(); var lo: Vector2=inverse*viewport.position; var hi: Vector2=inverse*viewport.end; var extent:=hi-lo
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT); panel.position=lo; panel.size=extent; stage.size=extent
	var total_width:=minf(float(preferences.width),extent.x)
	var offset_x:=clampf(float(preferences.x),0,maxf(0,extent.x-total_width)); var offset_bottom:=clampf(float(preferences.bottom),0,maxf(0,extent.y-67))
	var prompt:=Vector2(offset_x,extent.y-36-offset_bottom)
	prompt_background.position=prompt+Vector2(0,-20); prompt_background.resize_background(Vector2(total_width,23))
	var entry: Rect2=Rect2(definition.models.edit_chat_prompt.hooks.text0,definition.models.edit_chat_prompt.hooks.text1-definition.models.edit_chat_prompt.hooks.text0); entry.position+=prompt; entry.size.x=minf(entry.size.x,maxf(1,total_width-definition.models.edit_chat_prompt.hooks.text0.x)); entry_clip.position=entry.position; entry_clip.size=entry.size; place_entry()
	var mode_rect: Rect2=definition.models.ctl_btn_chatmode.bounds; mode_rect.position+=prompt; mode_button.position=mode_rect.position; mode_button.size=mode_rect.size
	frame.button_geometry[mode_button.get_instance_id()].offset=prompt; frame.button_geometry[mode_button.get_instance_id()].rect=mode_rect
	popup.position=prompt; notice.position=Vector2(80,maxf(0,prompt.y-38))
	var reflow:=false
	var separate := history_split()
	for index in 2:
		var pane: Dictionary=panes[index]; pane.container.visible=index==0 or separate
		heights[index]=clampf(float(heights[index]),67,maxf(67,extent.y-offset_bottom)); var plan:=Plan.pane(definition,index==1,not separate,float(heights[index])); var pane_width:=total_width*0.5 if separate else total_width
		var shift:=pane_width-float(plan.width); plan.model.hooks.scrollmin.x+=shift; plan.model.hooks.scrollmax.x+=shift; plan.model.hooks.text1.x+=shift; plan.rect.size.x+=shift; plan.width=pane_width; plan.handle.size.x+=shift
		pane.container.position=Vector2(offset_x+(pane_width if index==1 else 0),extent.y-heights[index]-offset_bottom); pane.grip.position=Vector2(pane_width-12,0); pane.grip.visible=not bool(preferences.locked); pane.handle.mouse_default_cursor_shape=Control.CURSOR_ARROW if preferences.locked else Control.CURSOR_VSIZE
		pane.handle.position=plan.handle.position; pane.handle.size=plan.handle.size; pane.handle_image.position=Vector2.ZERO; pane.handle_image.size=plan.handle.size
		if pane.handle_resource!=plan.bar: pane.handle_resource=plan.bar; frame.art.bind(pane.handle_image,plan.bar,"texture",true,"")
		pane.background.position=Vector2(0,2); pane.background.visible=heights[index]>67; pane.background.modulate.a=float(preferences.opacity)
		if pane.background_resource!=plan.resource:
			pane.background.close(); pane.background_resource=plan.resource; var source_width:=720.0 if plan.resource=="edit_chat_main" else 360.0; pane.background.configure(frame.art,plan.resource,Rect2(0,-10,source_width,2048))
		pane.background.resize_background(Vector2(pane_width,maxf(1,float(heights[index])-58)))
		var rect: Rect2=plan.rect; rect.size.y=maxf(1,rect.size.y); pane.scroll.position=Vector2(0,rect.position.y); pane.scroll.size=Vector2(rect.end.x,rect.size.y); pane.scroll.visible=heights[index]>67
		reflow=reflow or not is_equal_approx(pane.label.size.x,maxf(1,rect.size.x)); pane.body.custom_minimum_size.x=rect.end.x; pane.label.position=Vector2(rect.position.x,0); pane.label.custom_minimum_size.x=maxf(1,rect.size.x); pane.label.size.x=maxf(1,rect.size.x)
		if pane.resource!=plan.resource:
			pane.bar.close(); pane.bar.queue_free(); pane.bar=Scrollbar.new(); pane.container.add_child(pane.bar); pane.bar.configure(frame,models,plan,pane.scroll,14); pane.resource=plan.resource
		else: pane.bar.relayout(plan)
		pane.bar.visible=heights[index]>67
	prompt_background.modulate.a=float(preferences.opacity)
	if is_instance_valid(chat_enhancement):
		chat_enhancement.place(offset_x, panes[0].container.position.y, total_width)
	if reflow and update_history: render_history()
func render_history(affected_panes: int = BOTH_HISTORY_PANES, received: Dictionary = {}) -> void:
	if not layout_ready or closed or rendering_history: return
	var retained: Dictionary = {}
	for row in panel.rows: retained[int(row.chat_sequence)] = true
	var trimmed_panes := 0
	var append_panes := affected_panes if retained.has(int(received.get("chat_sequence", -1))) else 0
	var removed: Array = [[], []]
	for index in admitted.size():
		var accepted: Dictionary = admitted[index]
		for serial in accepted.keys():
			if retained.has(serial): continue
			accepted.erase(serial)
			var pane_bit := 1 << index
			trimmed_panes |= pane_bit
			if panes[index].row_starts.has(serial):
				affected_panes |= pane_bit
				removed[index].append(serial)

	if affected_panes == 0: return
	var activation_history_started:=Time.get_ticks_usec() if chat_activation_probe and activation_probe_active else 0
	rendering_history=true
	# Capture before the first rebuild of a burst, while the previous label
	# still describes the history the reader can see.
	var capture_scroll:=scroll_restore.is_empty()
	var separate := history_split()
	if not separate: panes[1].follow_end=true
	for index in panes.size():
		var pane: Dictionary = panes[index]
		if capture_scroll: scroll_restore.append(scroll_snapshot(pane))
		if trimmed_panes & (1 << index): scroll_restore[index].trimmed = true
	if not edit_retained_history(received, affected_panes, append_panes, removed, separate):
		var character_offsets: Array[int] = [0, 0]
		for index in panes.size():
			if not affected_panes & (1 << index):
				continue
			var pane: Dictionary = panes[index]
			pane.label.clear()
			pane.wanted_replies = {}
			pane.row_starts = {}
		for row in panel.rows:
			if not Preferences.visible(row, preferences):
				continue
			for index in (2 if separate else 1):
				if affected_panes & (1 << index) and admitted[index].has(int(row.chat_sequence)):
					character_offsets[index] = append_history_row(row, index, character_offsets[index])
	rendering_history=false
	for index in 2:
		if not affected_panes & (1 << index): continue
		var pane: Dictionary=panes[index]
		for serial in pane.replies.keys():
			if not pane.wanted_replies.has(serial): pane.replies[serial].button.close(); pane.replies[serial].button.queue_free(); pane.replies.erase(serial)
		sync_content(index)
	if not get_tree().process_frame.is_connected(restore_scroll): get_tree().process_frame.connect(restore_scroll,CONNECT_ONE_SHOT)
	if chat_activation_probe and activation_probe_active:activation_history_us+=Time.get_ticks_usec()-activation_history_started;activation_history_calls+=1

func append_history_row(row: Dictionary, index: int, first_character: int) -> int:
	var pane: Dictionary = panes[index]
	var label: RichTextLabel = pane.label
	var name: Dictionary = row.get("name", {})
	var reply := row.get("reply") is Dictionary
	var first_line := maxi(0, label.get_line_count() - 1) if reply else 0
	var characters := first_character
	pane.row_starts[int(row.chat_sequence)] = first_character
	var received_at := str(row.get("received_at", ""))
	if preferences.timestamps and not received_at.is_empty():
		var prefix := "[" + (received_at if preferences.seconds else received_at.left(5)) + "] "
		characters += Text.append(label, {"text": prefix}, Color(0.55, 0.55, 0.55), true)
	if not str(name.get("text", "")).is_empty() or row.get("nativeNameResolved") == true and not row.get("system", false):
		characters += Text.append(label, name, Color(0.65, 0.65, 1), true) + 2
		Text.append(label, {"text": ": "})
	var color := str(row.get("color", ""))
	var fallback := Color.html(color) if color.length() == 7 and color.begins_with("#") and color.substr(1).is_valid_hex_number(false) else Color(0.9, 0.88, 0.78)
	characters += Text.append(label, row.get("rich", {"text": row.get("text", "")}), fallback, true) + 1
	Text.append(label, {"text": "\n"})
	if reply:
		# Original879080 reserves two text lines for an attached portrait.
		if label.get_line_count() - 1 - first_line < 2:
			Text.append(label, {"text": "\n"})
			characters += 1
		# Smaller user-selected text still leaves the unscaled portrait above the next row.
		var required: float = label.get_theme_font("normal_font").get_ascent(label.get_theme_font_size("normal_font_size")) + reply_plan.bounds.end.y
		for padding in 8:
			if label.get_line_offset(label.get_line_count() - 1) - label.get_line_offset(first_line) >= required:
				break
			Text.append(label, {"text": "\n"})
			characters += 1
		var serial := int(row.chat_sequence)
		pane.wanted_replies[serial] = true
		if not pane.replies.has(serial):
			var button := ReplyButton.new()
			pane.body.add_child(button)
			button.configure(reply_plan, frame.art, str(row.reply.get("portrait", "")))
			button.button_down.connect(capture_reply.bind(index, serial))
			button.pressed.connect(reply_clicked.bind(index, serial, epoch))
			button.tooltip_provider = reply_tooltip.bind(index, serial, epoch)
			pane.replies[serial] = {"button": button, "row": row, "character": first_character}
		pane.replies[serial].character = first_character
	return characters

func edit_retained_history(row: Dictionary, affected_panes: int, append_panes: int, removed: Array, separate: bool) -> bool:
	if row.is_empty() or not separate and affected_panes & 2:
		return false
	# Appending after the final newline leaves every earlier character and
	# portrait in place. Only trimming needs a one-row-to-one-paragraph map.
	var append_only: bool = affected_panes == append_panes and removed[0].is_empty() and removed[1].is_empty()
	if not append_only and row.get("reply") is Dictionary:
		return false
	var edits := []
	for index in panes.size():
		if not affected_panes & (1 << index):
			continue
		var pane: Dictionary = panes[index]
		var label: RichTextLabel = pane.label
		var starts: Dictionary = pane.row_starts
		if not append_only and (not pane.replies.is_empty() or label.get_paragraph_count() != starts.size() + 1):
			return false
		if not label.get_selected_text().is_empty():
			return false
		if removed[index].size() > 1 or starts.has(int(row.chat_sequence)):
			return false
		var characters := label.get_total_character_count()
		var trim_index := -1
		var removed_characters := 0
		var keys := []
		if not removed[index].is_empty():
			keys = starts.keys()
			# Cache-preserving removal needs current paragraph lengths.
			if not label.is_finished():
				return false
			var serial: int = removed[index][0]
			trim_index = keys.find(serial)
			if trim_index < 0:
				return false
			var next: int = int(starts[keys[trim_index + 1]]) if trim_index + 1 < keys.size() else characters
			removed_characters = next - int(starts[serial])
			if removed_characters <= 0:
				return false
		edits.append({"pane": index, "characters": characters, "trim_index": trim_index,
			"removed_characters": removed_characters, "keys": keys})
	for edit in edits:
		var index: int = edit.pane
		var pane: Dictionary = panes[index]
		var label: RichTextLabel = pane.label
		var starts: Dictionary = pane.row_starts
		var characters: int = edit.characters
		if edit.trim_index >= 0:
			var trim_index: int = edit.trim_index
			var keys: Array = edit.keys
			if not label.remove_paragraph(trim_index, true):
				return false
			starts.erase(keys[trim_index])
			for moved in range(trim_index + 1, keys.size()):
				var serial: int = keys[moved]
				starts[serial] = int(starts[serial]) - int(edit.removed_characters)
			characters -= int(edit.removed_characters)
			if label.get_total_character_count() != characters:
				return false
		if append_panes & (1 << index):
			append_history_row(row, index, characters)
			if not append_only and label.get_paragraph_count() != starts.size() + 1:
				return false
	return true


func sync_content(index: int) -> void:
	if closed or rendering_history or index>=panes.size(): return
	var pane: Dictionary=panes[index]; var label: RichTextLabel=pane.label
	pane.body.custom_minimum_size.y=label.get_combined_minimum_size().y
	var baseline:=label.get_theme_font("normal_font").get_ascent(label.get_theme_font_size("normal_font_size"))
	for record in pane.replies.values():
		var line:=label.get_character_line(int(record.character))
		if line<0: record.button.hide(); continue
		record.button.show(); record.button.position=Vector2(label.position.x+reply_plan.bounds.position.x,label.get_line_offset(line)+baseline+reply_plan.bounds.position.y)
func player_roster() -> Array:
	return owner_ui.desktop.state.get("players",[]) if is_instance_valid(owner_ui.desktop) else []
func interaction_scope() -> Array:
	return [owner_ui.desktop.generation,owner_ui.desktop.area_id,owner_ui.desktop.actor_id] if is_instance_valid(owner_ui.desktop) else []
func reply_tooltip(index: int,serial: int,owned_epoch: int) -> String:
	if closed or owned_epoch!=epoch or not owner_ui.presentation_enabled or not panel.is_visible_in_tree() or index>=panes.size() or not panes[index].replies.has(serial) or not is_instance_valid(owner_ui.desktop): return ""
	var row: Dictionary=panes[index].replies[serial].row; var player:=Reply.current_player(player_roster(),row.reply)
	if player.is_empty(): return ""
	var target:=int(player.get("objectId",Reply.INVALID))
	return owner_ui.desktop.party_details.tooltip(target,owner_ui.desktop.state.get("module",{}))
func capture_reply(index: int,serial: int) -> void:
	if closed or not owner_ui.presentation_enabled or not panel.is_visible_in_tree() or index>=panes.size() or not panes[index].replies.has(serial): return
	panes[index].replies[serial].held_scope=interaction_scope()
func reply_clicked(index: int,serial: int,owned_epoch: int) -> void:
	if closed or owned_epoch!=epoch or not owner_ui.presentation_enabled or not panel.is_visible_in_tree() or index>=panes.size() or not panes[index].replies.has(serial): return
	var record: Dictionary=panes[index].replies[serial]; var held: Array=record.get("held_scope",[]); record.erase("held_scope")
	if held.is_empty() or held!=interaction_scope(): return
	var id:=int(record.row.reply.get("player_id",Reply.NO_PLAYER)); var player:=Reply.current_player(player_roster(),record.row.reply)
	if player.is_empty(): return
	panel.request.emit({"kind":"native-panel","panel":"chat-reply","open":true,"playerId":id,"targetId":int(player.get("objectId",Reply.INVALID))})
	prime_player(str(player.get("name","")))
func admit(row: Dictionary) -> int:
	if is_instance_valid(chat_enhancement) and chat_enhancement.model != null:
		var tab := chat_tab()
		if not chat_enhancement.model.accepts(tab, row):
			return 0
		if tab != "all":
			admitted[0][int(row.chat_sequence)] = true
			return 1
	var category := Categories.bits(row)
	var admitted_panes := 0
	for index in 2:
		if category & Categories.mask(preferences,index):
			admitted[index][int(row.chat_sequence)]=true
			admitted_panes |= 1 << index
	return admitted_panes
func rebuild_admission() -> void:
	admitted=[{},{}]
	for row in panel.rows: admit(row)
func receive_row(row: Dictionary) -> void:
	if closed or not layout_ready: return
	var admitted_panes := admit(row)
	if is_instance_valid(chat_enhancement):
		chat_enhancement.received(row)
	# Full preference and layout changes rebuild both panes. A received row
	# can change only its visible panes and any panes that lost a retained row.
	var visible_panes := BOTH_HISTORY_PANES if history_split() else 1
	render_history(admitted_panes & visible_panes if Preferences.visible(row,preferences) else 0, row)
func pane_input(event: InputEvent,index: int) -> void:
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_RIGHT and event.pressed:
		open_context(index,event.global_position); panes[index].scroll.accept_event()
func open_context(index: int,point: Vector2) -> void:
	if closed or not layout_ready or not owner_ui.presentation_enabled or not panel.is_visible_in_tree() or index not in [0,1] or index==1 and not history_split(): return
	context.set_drawer_context("chat:%d" % index)
	context_pane=index; context_epoch=epoch; context.open_at(point,2130706432,Vector3.ZERO,false); fill_context()
func fill_context() -> void:
	if closed or not is_instance_valid(context) or not context.active: return
	var entries:=Categories.menu(owner_ui.text,preferences,context_pane)
	for entry in entries:
		entry.drawerKey = "chat-filter:%d" % int(entry.bit)
	context.receive({"kind":"action-menu","requestId":context.request_id,"menuId":context.request_id,"depth":0,"title":owner_ui.text.raw({"strRef":66754}),"entries":entries}); context.set_center("ir_chat")
	for row in entries: context.bind_action_icon(int(row.slot),str(row.icon))
func context_request(message: Dictionary) -> void:
	if closed or not is_instance_valid(context) or not context.active or not owner_ui.presentation_enabled or not panel.is_visible_in_tree() or context_epoch!=epoch or int(message.get("requestId",-1))!=context.request_id: return
	if message.kind=="radial-cancel": context.reset(); return
	if message.kind!="radial-select" or int(message.get("menuId",-1))!=context.menu_id: return
	var slot:=int(message.get("slot",-1)); var entries:=Categories.menu(owner_ui.text,preferences,context_pane)
	for row in entries:
		if int(row.slot)!=slot: continue
		context.reset()
		if slot==0: set_split(not split)
		else:
			var key: String="mask_right" if context_pane==1 else "mask_left" if split else "mask_combined"
			preferences[key]=int(preferences[key])^int(row.bit); save(); options_window.reflect(preferences)
		return
func place_entry() -> void:
	if closed or not is_instance_valid(entry_clip): return
	# Preserve font pixels when the engine edit's intrinsic height exceeds the
	# original16px text region; clip and center, never scale the glyphs.
	panel.entry.size=Vector2(entry_clip.size.x,maxf(entry_clip.size.y,panel.entry.get_combined_minimum_size().y))
	panel.entry.position=Vector2(0,(entry_clip.size.y-panel.entry.size.y)*0.5)
func message_top(label: RichTextLabel,character: int) -> float:
	return label.get_line_offset(label.get_character_line(character))
func reader_anchor(pane: Dictionary,position: float) -> Dictionary:
	var starts: Dictionary=pane.get("row_starts",{})
	if starts.is_empty(): return {}
	var serials:=starts.keys()
	var lower:=0
	var upper:=serials.size()
	while lower+1<upper:
		var middle:=(lower+upper)>>1
		if message_top(pane.label,starts[serials[middle]])<=position: lower=middle
		else: upper=middle
	var serial: int=serials[lower]
	return {"sequence":serial,"inset":position-message_top(pane.label,starts[serial])}
func scroll_snapshot(pane: Dictionary) -> Dictionary:
	var position: float=pane.scroll.get_v_scroll_bar().value
	var following:=bool(preferences.autoscroll) and bool(pane.follow_end)
	var anchor:=reader_anchor(pane,position) if not following and position>0 else {}
	return {"position":position,"anchor":anchor,"trimmed":false}
func at_scroll_end(range_control: VScrollBar) -> bool:
	return range_control.value>=range_control.max_value-range_control.page-1.0
func scroll_position_changed(_value: float,index: int) -> void:
	if closed: return
	var pane: Dictionary=panes[index]
	var range_control: VScrollBar=pane.scroll.get_v_scroll_bar()
	# Range can clamp the value before emitting changed for new layout bounds.
	if pane.writing_scroll or pane.scroll_bounds!=Vector2(range_control.max_value,range_control.page): return
	pane.follow_end=at_scroll_end(range_control)
	cancel_latest_jump(index)
	if not scroll_restore.is_empty(): scroll_restore[index]=scroll_snapshot(pane)
func scroll_bounds_changed(index: int) -> void:
	if closed: return
	var pane: Dictionary=panes[index]
	var range_control: VScrollBar=pane.scroll.get_v_scroll_bar()
	pane.scroll_bounds=Vector2(range_control.max_value,range_control.page)
	if preferences.autoscroll and pane.follow_end:
		write_scroll(pane,range_control.max_value)
func write_scroll(pane: Dictionary,position: float) -> void:
	pane.writing_scroll=true
	pane.scroll.get_v_scroll_bar().value=position
	pane.writing_scroll=false
func restore_scroll() -> void:
	var restore: Array=scroll_restore; scroll_restore=[]
	if closed or restore.is_empty(): return
	for index in 2:
		var pane: Dictionary=panes[index]
		var saved: Dictionary=restore[index]
		var range_control: VScrollBar=pane.scroll.get_v_scroll_bar()
		if saved.get("jump",false):
			var scroll: ScrollContainer=pane.scroll
			var finish:=finish_latest_jump.bind(index)
			if not scroll.sort_children.is_connected(finish): scroll.sort_children.connect(finish,CONNECT_ONE_SHOT)
			scroll.queue_sort()
			continue
		if preferences.autoscroll and pane.follow_end:
			write_scroll(pane,range_control.max_value)
			continue
		var position: float=saved.position
		var anchor: Dictionary=saved.anchor
		if saved.trimmed and not anchor.is_empty():
			var starts: Dictionary=pane.row_starts
			position=message_top(pane.label,starts[anchor.sequence])+float(anchor.inset) if starts.has(anchor.sequence) else 0.0
		write_scroll(pane,position)
func finish_latest_jump(index: int) -> void:
	if closed: return
	var pane: Dictionary=panes[index]
	write_scroll(pane,pane.scroll.get_v_scroll_bar().max_value)
	if not scroll_restore.is_empty(): scroll_restore[index]=scroll_snapshot(pane)
func cancel_latest_jump(index: int) -> void:
	var scroll: ScrollContainer=panes[index].scroll
	var finish:=finish_latest_jump.bind(index)
	if scroll.sort_children.is_connected(finish): scroll.sort_children.disconnect(finish)
func select_mode(index: int) -> void:
	if closed or index<0 or index>=Prompt.MODES.size(): return
	mode=index; popup.hide(); refresh_modes()
func toggle_modes() -> void:
	if closed: return
	popup.visible=not popup.visible
func focused(active: bool) -> void:
	if closed or not owner_ui.presentation_enabled: return
	panel.request.emit({"kind":"native-panel","panel":"chat-focus","open":active,"mode":mode})
func submit(value: String) -> void:
	if closed or not owner_ui.presentation_enabled: return
	var enhanced := is_instance_valid(chat_enhancement) and chat_enhancement.model != null
	var message: Dictionary = chat_enhancement.model.compose(value, mode, player_roster(), owner_ui.text) if enhanced else Prompt.dispatch(value, mode, player_roster(), owner_ui.text)
	# Preserve a draft if the enhancement cannot resolve the selected route.
	if not enhanced or (not message.has("error") and not message.has("error_ref") and not message.is_empty()):
		panel.entry.clear()
		panel.entry.release_focus()
	if message.has("error") or message.has("error_ref"):
		if message.has("error_ref"):
			# Original87b0d0 clears/releases the prompt before dispatch; missing
			# account lookup queues local combat feedback106/TLK61899.
			var rich:=preload("res://systems/native_data/rich_text.gd").parse(owner_ui.text.raw({"strRef":int(message.error_ref)}))
			panel.append_message({"system":true,"category":"combat-feedback","color":"#ffff01","rich":rich,"text":rich.text})
			if is_instance_valid(notice): notice.hide()
			return
		if is_instance_valid(notice): notice.text=str(message.error); notice.show()
		return
	if is_instance_valid(notice): notice.hide()
	if not message.is_empty():
		panel.request.emit(message)
		if enhanced and message.kind == "chat":
			chat_enhancement.sent(value)
func prime_tell(name: String) -> void:
	if closed or not owner_ui.presentation_enabled: return
	var was_focused: bool=panel.entry.has_focus(); panel.entry.text='/t "'+name+'" '; panel.entry.grab_focus(); panel.entry.caret_column=panel.entry.text.length()
	if was_focused: focused(true)
func prime_player(account: String) -> void:
	if closed or not owner_ui.presentation_enabled: return
	if is_instance_valid(chat_enhancement) and chat_enhancement.activate_tell(account):
		return
	var was_focused: bool=panel.entry.has_focus(); panel.entry.text='/tp "'+account+'" '; panel.entry.grab_focus(); panel.entry.caret_column=panel.entry.text.length()
	if was_focused: focused(true)
func entry_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed: return
	if event.keycode==KEY_ESCAPE:
		if is_instance_valid(chat_enhancement) and chat_enhancement.model != null:
			chat_enhancement.dismiss_entry()
		else:
			panel.entry.clear()
		panel.entry.release_focus()
		if is_instance_valid(popup): popup.hide()
		panel.entry.accept_event()
	elif owner_ui.presentation_enabled and is_instance_valid(chat_enhancement) and chat_enhancement.handle_entry_key(event):
		panel.entry.accept_event()
	elif owner_ui.presentation_enabled and event.keycode in [KEY_UP,KEY_DOWN] and not (event.shift_pressed or event.ctrl_pressed or event.alt_pressed or event.meta_pressed):
		# The original single-line prompt leaves the caret in place on Up and Down.
		panel.entry.accept_event()
func handle_input(event: InputEvent,index: int) -> void:
	if closed: return
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_RIGHT and event.pressed:
		if event.shift_pressed: open_settings()
		else: open_context(index,event.global_position)
		panes[index].handle.accept_event(); return
	if preferences.locked: return
	var control: Control=panes[index].handle
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if event.pressed:
			if event.alt_pressed: drag={"kind":"move","index":index,"x":event.global_position.x,"y":event.global_position.y,"left":preferences.x,"bottom":preferences.bottom,"moved":true}
			else: drag={"kind":"height","index":index,"y":event.global_position.y,"height":heights[index],"moved":false}
		elif not drag.is_empty() and int(drag.index)==index:
			if not drag.moved: heights[index]=float(expanded[index]) if heights[index]<=67.1 else 67.0; place()
			drag.clear(); save(); options_window.reflect(preferences)
		control.accept_event()
	elif event is InputEventMouseMotion and not drag.is_empty() and int(drag.index)==index:
		if not event.button_mask&MOUSE_BUTTON_MASK_LEFT: drag.clear(); return
		var scale_y: float=control.get_global_transform_with_canvas().get_scale().y
		if drag.get("kind","")=="move":
			var scale_x: float=control.get_global_transform_with_canvas().get_scale().x
			preferences.x=clampi(int(float(drag.left)+(event.global_position.x-float(drag.x))/maxf(0.001,scale_x)),0,maxi(0,int(panel.size.x)-mini(int(preferences.width),int(panel.size.x))))
			preferences.bottom=clampi(int(float(drag.bottom)+(float(drag.y)-event.global_position.y)/maxf(0.001,scale_y)),0,maxi(0,int(panel.size.y)-67))
			place(); control.accept_event(); return
		var delta: float=(float(drag.y)-event.global_position.y)/maxf(0.001,scale_y)
		if absf(delta)>2: drag.moved=true
		heights[index]=clampf(float(drag.height)+delta,67,maxf(67,panel.size.y))
		if heights[index]>67.1: expanded[index]=heights[index]
		place(); control.accept_event()
func width_input(event: InputEvent,index: int) -> void:
	if closed: return
	var control: Control=panes[index].grip
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_RIGHT and event.pressed: open_settings(); control.accept_event(); return
	if preferences.locked: return
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if event.pressed: drag={"kind":"width","index":index,"x":event.global_position.x,"width":preferences.width}
		else: drag.clear(); save(); options_window.reflect(preferences)
		control.accept_event()
	elif event is InputEventMouseMotion and drag.get("kind","")=="width":
		if not event.button_mask&MOUSE_BUTTON_MASK_LEFT: drag.clear(); return
		var factor:=2.0 if history_split() and int(drag.index)==0 else 1.0
		var scale_x: float=control.get_global_transform_with_canvas().get_scale().x
		preferences.width=clampi(int(float(drag.width)+(event.global_position.x-float(drag.x))*factor/maxf(0.001,scale_x)),320,2040)
		place(); control.accept_event()
func open_settings() -> void:
	if not closed: options_window.open_settings()
func hud_layout_snapshot() -> Dictionary:
	return {"width":preferences.width, "x":preferences.x, "bottom":preferences.bottom,
		"split":split, "height0":heights[0], "height1":heights[1], "expanded0":expanded[0], "expanded1":expanded[1]}

func set_hud_chat_layout(value: Dictionary) -> void:
	if closed: return
	if value.is_empty():
		if hud_layout_baseline.is_empty(): return
		value = hud_layout_baseline
		hud_layout_baseline = {}
	elif hud_layout_baseline.is_empty():
		hud_layout_baseline = hud_layout_snapshot()
	for key in ["width", "x", "bottom", "split"]:
		preferences[key] = value[key]
	split = value.split
	heights = [float(value.height0), float(value.height1)]
	expanded = [float(value.expanded0), float(value.expanded1)]
	drag.clear()
	if is_instance_valid(options_window):
		options_window.hud_layout_baseline = hud_layout_baseline
		options_window.reflect(preferences)
	if layout_ready:
		rebuild_admission()
		place()
		render_history()

func apply_preferences(value: Dictionary) -> void:
	if closed: return
	var prior_split:=split
	var prior_dialog_font := dialog_font_name()
	var prior_message_font := message_font_name()
	var was_autoscrolling:=bool(preferences.autoscroll)
	preferences=Preferences.clean(value); split=bool(preferences.split); panel.history_limit=int(preferences.history); panel.trim_history(); scroll_restore.clear()
	restore_autoscroll_preference(was_autoscrolling)
	if split!=prior_split:
		preferences.mask_combined=Categories.ALL; preferences.mask_left=Categories.LEFT; preferences.mask_right=Categories.RIGHT; save(); options_window.reflect(preferences)
	drag.clear()
	if is_instance_valid(context): context.reset()
	if layout_ready:
		rebuild_admission()
		if prior_dialog_font != dialog_font_name(): apply_prompt_font()
		if prior_message_font != message_font_name(): apply_message_font()
		place()
		render_history()
func restore_autoscroll_preference(was_autoscrolling: bool) -> void:
	if was_autoscrolling or not preferences.autoscroll: return
	for pane in panes: pane.follow_end=at_scroll_end(pane.scroll.get_v_scroll_bar())
func dialog_font_name() -> String:
	return DialogFont.font_name(bool(preferences[DialogFont.KEY]))
func chat_fonts():
	return dialog_fonts if is_instance_valid(dialog_fonts) else frame.fonts
func message_font_name() -> String:
	var override_height := int(preferences.font_size)
	if override_height == int(Preferences.DEFAULTS.font_size): override_height = 0
	return DialogFont.font_name(bool(preferences[DialogFont.KEY]),override_height)
func apply_prompt_font() -> void:
	var name := dialog_font_name()
	for control in [panel.entry,mode_label]+mode_options: chat_fonts().bind(control,name)
	if is_instance_valid(chat_enhancement):
		chat_enhancement.refresh_font()
func apply_message_font() -> void:
	if not layout_ready or closed: return
	var name := message_font_name()
	for pane in panes:
		chat_fonts().bind(pane.label,name)
func font_loaded(name: String) -> void:
	if closed or not layout_ready or name != message_font_name(): return
	render_history()
func jump_latest() -> void:
	if closed or not layout_ready: return
	for pane in panes: pane.follow_end=true
	scroll_restore=[{"jump":true},{"jump":true}]
	if not get_tree().process_frame.is_connected(restore_scroll): get_tree().process_frame.connect(restore_scroll,CONNECT_ONE_SHOT)
func original_preset() -> void:
	if closed: return
	var was_autoscrolling:=bool(preferences.autoscroll)
	heights=[134.0,134.0]; expanded=heights.duplicate(); preferences=Preferences.DEFAULTS.duplicate(); split=false; panel.history_limit=200; panel.trim_history()
	restore_autoscroll_preference(was_autoscrolling)
	if layout_ready: rebuild_admission(); apply_prompt_font(); apply_message_font(); place(); render_history()
	save()
func _input(event: InputEvent) -> void:
	if closed or not layout_ready: return
	if not panel.is_visible_in_tree(): popup.hide(); drag.clear(); context.reset(); return
	if event is InputEventMouseButton and event.pressed and popup.visible and not mode_options.any(func(button):return button.get_global_rect().has_point(event.position)) and not mode_button.get_global_rect().has_point(event.position): popup.hide()
func blocks_pointer(point: Vector2) -> bool:
	if is_instance_valid(options_window) and options_window.is_visible_in_tree() and options_window.get_global_rect().has_point(point): return true
	if not layout_ready or closed or not panel.is_visible_in_tree(): return false
	if context.blocks_pointer(point): return true
	if is_instance_valid(chat_enhancement) and chat_enhancement.blocks_pointer(point):
		return true
	if entry_clip.get_global_rect().has_point(point) or mode_button.get_global_rect().has_point(point): return true
	if popup.visible:
		for button in mode_options:
			if button.get_global_rect().has_point(point): return true
	for pane in panes:
		if not pane.container.visible: continue
		for control in [pane.handle,pane.scroll,pane.bar,pane.grip]:
			if control.visible and control.get_global_rect().has_point(point): return true
	return false
func reset() -> void:
	epoch+=1; drag.clear(); scroll_restore.clear(); mode=2
	if is_instance_valid(chat_enhancement):
		chat_enhancement.tab_scroll.clear()
	for index in panes.size():
		cancel_latest_jump(index)
		panes[index].follow_end=true
	admitted=[{},{}]
	if layout_ready: context.reset(); popup.hide(); notice.hide(); refresh_modes(); render_history()
func save() -> void:
	if storage.is_empty(): return
	var saved_preferences := preferences
	if not hud_layout_baseline.is_empty():
		if is_instance_valid(options_window): options_window.reflect(preferences)
		saved_preferences = preferences.duplicate()
		for key in ["width", "x", "bottom", "split"]: saved_preferences[key] = hud_layout_baseline[key]
	Preferences.save_settings(storage,saved_preferences,not is_instance_valid(options_window) or not options_window.has_stock_preferences())
	var config:=ConfigFile.new(); config.load(storage); config.set_value("chat-hud","split",saved_preferences.split)
	for index in 2:
		var stored_height: float = expanded[index] if hud_layout_baseline.is_empty() else hud_layout_baseline["expanded%d" % index]
		config.set_value("chat-hud","height%d"%index,stored_height)
	config.save(storage)
func close() -> void:
	if closed: return
	closed=true; epoch+=1; drag.clear()
	if is_instance_valid(chat_enhancement):
		chat_enhancement.close()
	art_pending=false
	if is_instance_valid(art_notice):art_notice.hide()
	if get_tree()!=null and get_tree().process_frame.is_connected(restore_scroll): get_tree().process_frame.disconnect(restore_scroll)
	scroll_restore.clear()
	if is_instance_valid(assets): assets.close()
	if is_instance_valid(panel) and panel.get_viewport()!=null and panel.get_viewport().size_changed.is_connected(place): panel.get_viewport().size_changed.disconnect(place)
	if layout_ready:
		context.reset(); context.visible=false; admitted=[{},{}]
		for label in [context.hint]+context.captions.values(): frame.fonts.unbind(label)
		context.queue_free()
		for pane in panes:
			for record in pane.replies.values(): record.button.close(); record.button.queue_free()
			pane.replies.clear()
			pane.bar.close(); pane.background.close(); frame.art.unbind(pane.handle_image); chat_fonts().unbind(pane.label)
		for control in [panel.entry,mode_label]+mode_options: chat_fonts().unbind(control)
		frame.fonts.unbind(notice)
		prompt_background.close(); frame.art.unbind(popup_background)
		for pair in frame.button_geometry.get(mode_button.get_instance_id(),{}).get("styles",{}).values(): frame.art.unbind(pair[0])
		if is_instance_valid(stage): stage.hide()
	jobs.clear(); models={}; definition={}
	if is_instance_valid(options_window):
		if options_window.settings_changed.is_connected(apply_preferences): options_window.settings_changed.disconnect(apply_preferences)
		if options_window.latest_requested.is_connected(jump_latest): options_window.latest_requested.disconnect(jump_latest)
		if options_window.original_requested.is_connected(original_preset): options_window.original_requested.disconnect(original_preset)
	if is_instance_valid(frame.fonts) and frame.fonts.loaded.is_connected(font_loaded): frame.fonts.loaded.disconnect(font_loaded)
	if is_instance_valid(dialog_fonts) and dialog_fonts.loaded.is_connected(font_loaded): dialog_fonts.loaded.disconnect(font_loaded)
func _exit_tree() -> void: close()
