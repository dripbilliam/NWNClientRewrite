extends CanvasLayer
# Presentation only. Area-ready acknowledgements and server control gates never
# depend on the overlay or on the optional early-dismiss shortcut.
signal back_requested
signal area_loading_started(generation: int)
const Game=preload("res://systems/native_data/game_ui_rules.gd")
const Rich=preload("res://systems/native_data/rich_text.gd")
const MINIMUM_VISIBLE_MS:=3000
var alloy := false
var compact: bool:
	get: return _show_world_while_loading and error.is_empty() and (not _require_world_present or milestones.get("presented",false) == true)
var native_title := ""
var native_description: String:
	get: return _description if art_error.is_empty() else _description + "\n" + art_error
var native_tip := ""
var native_percent := 0.0
var _description := ""
var _native_covered := false
var _art_counted := false
var veil: Control
var _show_world_while_loading := false
var _require_world_present := false
var _dismiss_pending := false
var _backdrop: ColorRect
var _center: CenterContainer
var _badge: PanelContainer
var _badge_cancel: Button
var image: TextureRect
var heading: Label
var status: Label
var progress: ProgressBar
var details: Label
var art_notice: Label
var loading_hint: Label
var back: Button
var ui
var table: Dictionary={}
var table_job:=-1
var hint_rows: Array=[]
var hint_job:=-1
var hint_ref:=-1
var hint_chosen:=false
var hint_campaign:=0
var hint_for_chat: Callable
var log_loading_hint:=true
var epoch:=-1
var active:=false
var dismissed:=false
var error:=""
var screen_id:=-1
var chosen_row:=-1
var art_resource:=""
var art_key:=""
var art_error:=""
var table_error:=""
var started:=0
var visible_started:=-1
var milestones: Dictionary={}
var history: Array=[]
var stats:={"shown":0,"completed":0,"early_dismissals":0,"errors":0,"art_loaded":0}
var modal_lease=preload("res://systems/native_data/modal_lease.gd").new()
func _ready() -> void:
	if alloy:
		# A live CX presentation supplies the first-frame receipt. Only a
		# pending custom TLK hint needs a process callback on this owner.
		set_process(false)
		return
	layer=25; veil=Control.new(); veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); veil.mouse_filter=Control.MOUSE_FILTER_STOP; add_child(veil)
	_backdrop=ColorRect.new(); _backdrop.color=Color("060a0b"); _backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); veil.add_child(_backdrop)
	image=TextureRect.new(); image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); image.expand_mode=TextureRect.EXPAND_IGNORE_SIZE; image.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_COVERED; image.mouse_filter=Control.MOUSE_FILTER_IGNORE; veil.add_child(image)
	_center=CenterContainer.new(); _center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); _center.mouse_filter=Control.MOUSE_FILTER_IGNORE; veil.add_child(_center)
	var panel:=PanelContainer.new(); panel.custom_minimum_size=Vector2(580,0); _center.add_child(panel)
	var style:=StyleBoxFlat.new(); style.bg_color=Color("081010ee"); style.border_color=Color("b7a06a"); style.set_border_width_all(1); style.set_content_margin_all(24); panel.add_theme_stylebox_override("panel",style)
	var column:=VBoxContainer.new(); column.add_theme_constant_override("separation",14); panel.add_child(column)
	heading=Label.new(); heading.text="Loading area"; heading.add_theme_font_size_override("font_size",26); column.add_child(heading)
	status=Label.new(); column.add_child(status)
	progress=ProgressBar.new(); progress.show_percentage=false; progress.custom_minimum_size=Vector2(520,12); progress.max_value=1; column.add_child(progress)
	details=Label.new(); details.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART; details.custom_minimum_size.x=520; column.add_child(details)
	art_notice=Label.new(); art_notice.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART; art_notice.custom_minimum_size.x=520; art_notice.add_theme_color_override("font_color",Color("e5b66d")); art_notice.hide(); column.add_child(art_notice)
	loading_hint=Label.new()
	loading_hint.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	loading_hint.custom_minimum_size.x=520
	loading_hint.hide()
	column.add_child(loading_hint)
	var hint:=Label.new(); hint.text=""; column.add_child(hint)
	back=Button.new(); back.text="Back to server selection"; back.focus_mode=Control.FOCUS_NONE; back.pressed.connect(func():back_requested.emit()); column.add_child(back)
	_badge = PanelContainer.new()
	_badge.position = Vector2(16,16)
	veil.add_child(_badge)
	var badge_style := style.duplicate() as StyleBoxFlat
	badge_style.set_content_margin_all(8)
	_badge.add_theme_stylebox_override("panel",badge_style)
	var badge_row := HBoxContainer.new()
	badge_row.add_theme_constant_override("separation",12)
	_badge.add_child(badge_row)
	var badge_label := Label.new()
	badge_label.text = "Loading area…"
	badge_row.add_child(badge_label)
	_badge_cancel = Button.new()
	_badge_cancel.text = "Cancel"
	_badge_cancel.focus_mode = Control.FOCUS_NONE
	_badge_cancel.pressed.connect(func():back_requested.emit())
	badge_row.add_child(_badge_cancel)
	_refresh_loading_presentation()
	veil.hide()

func set_show_world_while_loading(enabled: bool) -> void:
	if _show_world_while_loading == enabled: return
	_show_world_while_loading = enabled
	if not alloy: _refresh_loading_presentation()

func require_world_present(enabled: bool) -> void:
	_require_world_present = enabled
	if not alloy: _refresh_loading_presentation()

func _refresh_loading_presentation() -> void:
	if not is_instance_valid(_badge): return
	# The full-window veil remains the modal and the first-frame timer owner.
	_backdrop.visible = not compact
	image.visible = not compact
	_center.visible = not compact
	_badge.visible = compact

func configure(owner) -> void:
	ui=owner; table={}; table_error=""; table_job=ui.assets.request("loadscreens",2017,"2da"); ui.assets.completed.connect(prepared)
	if table_job<0: table_error="Original loadscreens table could not be prepared: "+str(ui.assets.failure)
	hint_rows=[]
	hint_job=ui.assets.request("loadhints",2017,"2da",{"immutable_source":true})
	ui.assets.prioritize([table_job,hint_job])
	if alloy:
		modal_lease.configure(self,modal_lease.property(owner,"modal_order"))
		if active: art_error=table_error
		if blocks_input(): modal_lease.activate([epoch])
		return
	modal_lease.configure(self,modal_lease.property(owner,"modal_order"),modal_lease.property(owner,"modal_surfaces"),self);modal_lease.bind_input(veil)
	if active and not dismissed:modal_lease.activate([epoch])
	ui.desktop.art.loaded.connect(art_ready)
	# The fallback panel is installed content. Area replacement names are only
	# known after the received area record and loadscreens table resolve.
	ui.desktop.art.request_model("pnl_loadscreen","up",{"gui_replace01":"ls_load"},0,"gui_replace01")
	veil.theme=ui.skin_owner.theme()
func prepared(id: int,result: Dictionary) -> void:
	if id==hint_job:
		hint_job=-1
		if str(result.error).is_empty():
			hint_rows=result.value.get("orderedRows",[])
			publish_loading_hint()
		return
	if id!=table_job: return
	table_job=-1
	if str(result.error).is_empty(): table=result.value
	else: table_error="Original loadscreens table could not be prepared: "+str(result.error)
	if active:
		art_error=table_error
		select_art()
func art_ready(name: String,texture: Texture2D,_bounds: Dictionary) -> void:
	if name==art_key and active: image.texture=texture; stats.art_loaded+=1
func update_art_notice() -> void:
	if not is_instance_valid(art_notice): return
	art_notice.text=art_error; art_notice.visible=active and not art_error.is_empty()
func _process(_delta: float) -> void:
	if hint_ref>=0: publish_loading_hint()
	if alloy: return
	if not active or not art_error.is_empty() or art_key.is_empty() or image.texture!=null or not is_instance_valid(ui): return
	if ui.desktop.art.failed.has(art_key):
		var shared=ui.desktop.art.ui_assets
		var reason: String=shared.failure("model",art_key) if shared!=null else "Original model or replacement bitmap could not be prepared"
		art_error="Original loading art unavailable: "+art_resource+" ("+reason+")"; update_art_notice()
func publish_loading_hint() -> void:
	# The provisional lobby update and the accepted snapshot come from the
	# same area receipt. Select once after the real generation is known.
	if not active or epoch<0 or not is_instance_valid(ui): return
	if not hint_chosen:
		if hint_rows.is_empty(): return
		hint_chosen=true
		# Stock retries at most ten times the physical row count, accepting
		# general hints and hints for the received official campaign byte.
		for attempt in hint_rows.size()*10:
			var row: Dictionary=hint_rows[(randi()&0x7fff)%hint_rows.size()]
			var hint_id:=str(Game.cell(row,"HINT",""))
			var campaign:=str(Game.cell(row,"CAMPAIGNONLY",""))
			if campaign.is_valid_int() and int(campaign) in [0,hint_campaign] and hint_id.is_valid_int():
				hint_ref=int(hint_id)
				break
	if hint_ref<0: return
	if (hint_ref&0x01000000)!=0 and not ui.tlk_jobs.is_empty():
		if alloy: set_process(true)
		return
	var body: String=ui.text.raw({"strRef":hint_ref})
	hint_ref=-1
	var prefix: String=ui.text.raw({"strRef":7166}) if not body.is_empty() and log_loading_hint else ""
	if alloy:
		set_process(false)
		native_tip=body
		if not body.is_empty() and log_loading_hint:
			ui.chat.append_message({"system":true,"chat_mask":0x80,"category":"loadscreen-hint","color":"#ffff01","cx_raw":body if prefix in [""," "] else prefix+": "+body})
		return
	var rich: Dictionary=Rich.parse(body)
	loading_hint.text=rich.text
	loading_hint.visible=not loading_hint.text.is_empty()
	if body.is_empty() or not log_loading_hint: return
	if not prefix in [""," "]:
		rich=Rich.parse(prefix+": "+body)
	ui.chat.append_message({"system":true,"chat_mask":0x80,"category":"loadscreen-hint","color":"#ffff01","text":rich.text,"rich":rich})
func select_art() -> void:
	if not is_instance_valid(ui) or not active or table_job>=0: return
	var rows: Array=table.get("orderedRows",[]); var name:="ls_load"
	if chosen_row<0 and not rows.is_empty():
		# Native receiver treats 0 as random rows 2+, and 1 as custom text.
		# Randomness here is presentation-only, never canonical gameplay state.
		chosen_row=randi_range(2,rows.size()-1) if screen_id==0 and rows.size()>2 else screen_id
	if chosen_row>=2 and chosen_row<rows.size(): name=str(Game.cell(rows[chosen_row],"BMPResRef","" if alloy else "ls_load"))
	elif screen_id>=2 and table_error.is_empty(): art_error="Original loading screen row unavailable: "+str(screen_id)
	if name in ["","****"]:
		if chosen_row>=2 and table_error.is_empty(): art_error="Original loading screen bitmap name is missing at row "+str(chosen_row)
		name="ls_load"
	if alloy:
		# CX resolves the bitmap in the session catalog and owns the actual
		# gui_replace01 binding, model, residency and release.
		art_resource=name
		return
	if art_error.is_empty() and ui.desktop.art.catalog.raster_location(name).is_empty(): art_error="Original loading screen bitmap is missing: "+name
	update_art_notice()
	if name==art_resource: return
	art_resource=name; replace_image()
	# LOAD_SCREEN.GUI selects pnl_loadscreen. The original handler replaces
	# its gui_replace01 bitmap with the selected loading artwork.
	# Its UVs select the artwork from the packed bitmap; displaying the raw
	# atlas repeats/misplaces parts of the loading screen.
	art_key=ui.desktop.art.request_model("pnl_loadscreen","up",{"gui_replace01":name.to_lower()},0,"gui_replace01")
	if art_key.is_empty(): art_error="Original loading panel could not be requested: "+name; update_art_notice(); return
	if ui.desktop.art.textures.has(art_key): art_ready(art_key,ui.desktop.art.textures[art_key],{})
func replace_image() -> void:
	if is_instance_valid(image): veil.remove_child(image); image.queue_free()
	image=TextureRect.new(); image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); image.expand_mode=TextureRect.EXPAND_IGNORE_SIZE; image.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_COVERED; image.mouse_filter=Control.MOUSE_FILTER_IGNORE; veil.add_child(image); veil.move_child(image,1)
	_refresh_loading_presentation()
func note_first_visible_frame() -> void:
	if blocks_input() and veil.is_visible_in_tree():visible_started=Time.get_ticks_msec()
func native_presented(art_ready: bool) -> void:
	if not alloy or not blocks_input(): return
	_native_covered=art_ready and not compact
	if visible_started<0 and (_native_covered or compact): visible_started=Time.get_ticks_msec()
	if art_ready and not _art_counted and epoch>=0 and table_job<0 and not table.is_empty() and art_error.is_empty():
		_art_counted=true
		stats.art_loaded+=1
func native_lost() -> void:
	_native_covered=false
func stop_visible_frame_wait() -> void:
	if alloy: return
	if RenderingServer.frame_post_draw.is_connected(note_first_visible_frame):
		RenderingServer.frame_post_draw.disconnect(note_first_visible_frame)
func visible_elapsed_ms() -> int:
	return Time.get_ticks_msec()-visible_started if visible_started>=0 else 0
func minimum_visible_time_met() -> bool:
	return visible_elapsed_ms()>=MINIMUM_VISIBLE_MS
func world_ready() -> bool:
	# CPU readiness still drives publication budgets and the cancel action.
	return milestones.get("terrain",false) and milestones.get("player",false) and milestones.get("camera",false)
func begin(generation: int,area: String,entry: Dictionary={},official_campaign: int=0) -> void:
	# The lobby announces entry before the actual area snapshot arrives.
	var continue_visible:=blocks_input() and epoch==-2 and generation>=0 and (visible_started>=0 if alloy else veil.visible)
	# Clear a held press from the old area even when the loading veil stays visible.
	if not alloy and active and epoch>=0 and generation>=0 and generation!=epoch and not back.disabled:
		back.disabled=true
		_badge_cancel.disabled=true
		back.disabled=false
		_badge_cancel.disabled=false
	modal_lease.retire()
	_dismiss_pending=false
	epoch=generation; active=true; dismissed=false; error=""; milestones={}; started=Time.get_ticks_msec(); stats.shown+=1
	# A new target makes delayed archive-image callbacks harmless on transition.
	art_key=""; art_error=table_error; chosen_row=-1
	if alloy:
		native_lost()
		_art_counted=false
		art_resource="ls_load"
		native_title="Loading "+area
		native_percent=0.0
	else:
		replace_image(); art_resource=""; update_art_notice()
		heading.text="Loading "+area
		progress.value=0
		veil.show()
	clear_loading_hint()
	hint_campaign=official_campaign
	log_loading_hint=not hint_for_chat.is_valid() or hint_for_chat.call()
	screen_id=int(entry.get("loadingScreen",-1))
	_set_status("Preparing terrain…","")
	select_art()
	publish_loading_hint()
	modal_lease.activate([epoch])
	if not continue_visible:
		stop_visible_frame_wait()
		visible_started=-1
		if not alloy:
			if DisplayServer.get_name()=="headless":visible_started=Time.get_ticks_msec()
			else:RenderingServer.frame_post_draw.connect(note_first_visible_frame,CONNECT_ONE_SHOT)
	if generation >= 0: area_loading_started.emit(generation)
func _set_status(phase: String, detail: String) -> void:
	if alloy:
		_description=phase if detail.is_empty() else phase+"\n"+detail
	else:
		status.text=phase
		details.text=detail
func advance(generation: int,values: Dictionary) -> void:
	if generation!=epoch or not active:return
	var errors: Array=values.get("errors",[])
	var terrain:=bool(values.get("terrain",false)); var player:=bool(values.get("player",false)); var camera:=bool(values.get("camera",false))
	var presented: bool=not _require_world_present or values.get("presented",false) == true
	var can_reveal: bool=terrain and player and camera and presented and errors.is_empty() and (dismissed or _dismiss_pending or bool(values.get("entities",false)) or minimum_visible_time_met())
	if milestones!=values:
		milestones=values.duplicate(true)
		if not errors.is_empty():
			if error.is_empty():stats.errors+=1
			error="\n".join(errors)
			_set_status("Unable to finish loading this area",error)
			if not alloy: veil.visible=not dismissed
		else:
			error=""
			var tiles:=int(values.get("tiles",0)); var total:=int(values.get("total_tiles",0))
			var fraction:=0.6*(float(tiles)/maxi(1,total))+0.25*int(player)+0.15*int(camera)
			if alloy: native_percent=100.0*fraction
			else: progress.value=fraction
			var phase:="Preparing terrain…" if not terrain else "Loading your character…" if not player else "Positioning camera…" if not camera else "Loading area objects…"
			if terrain and player and camera and not presented: phase="Preparing the first view…"
			_set_status(phase,"Terrain %d / %d · Character %s · Camera %s"%[tiles,total,"ready" if player else "loading","ready" if camera else "waiting"])
		if not alloy: _refresh_loading_presentation()
	if not can_reveal:return
	if _dismiss_pending:
		_dismiss_pending=false
		dismissed=true
		stats.early_dismissals+=1
	stats.completed+=1
	if history.size()<32:
		var receipt:={"generation":epoch,"elapsed_ms":Time.get_ticks_msec()-started,"dismissed_early":dismissed,"milestones":milestones.duplicate(true)}
		if not dismissed:receipt.visible_ms=visible_elapsed_ms()
		history.append(receipt)
	stop_visible_frame_wait()
	modal_lease.retire();active=false; hint_ref=-1
	if alloy:
		set_process(false)
		native_lost()
	else: veil.hide()
func dismiss_early() -> void:
	if active and not dismissed:
		# A request can arrive before the first advance, or between a window
		# change and the next frame. Recheck this generation on advance.
		if _require_world_present:
			_dismiss_pending=true
			return
		stop_visible_frame_wait()
		modal_lease.retire();dismissed=true; stats.early_dismissals+=1
		if alloy: native_lost()
		else: veil.hide()
func blocks_input() -> bool: return active and not dismissed

func has_opaque_loading_cover(generation: int) -> bool:
	if epoch!=generation or not blocks_input() or not error.is_empty() or visible_started<0: return false
	if alloy: return _native_covered and not compact
	return veil.is_visible_in_tree() and _backdrop.is_visible_in_tree() and _backdrop.color.a==1.0
func clear_loading_hint() -> void:
	hint_ref=-1
	hint_chosen=false
	if alloy:
		set_process(false)
		native_tip=""
		return
	loading_hint.text=""
	loading_hint.hide()
func reset() -> void:
	stop_visible_frame_wait()
	visible_started=-1
	_dismiss_pending=false
	milestones={}
	modal_lease.retire()
	clear_loading_hint()
	hint_job=-1
	hint_rows=[]
	if alloy:
		if is_instance_valid(ui) and is_instance_valid(ui.assets) and ui.assets.completed.is_connected(prepared):
			ui.assets.completed.disconnect(prepared)
		native_lost()
		native_title=""
		_description=""
		native_percent=0.0
		_art_counted=false
	else:
		veil.hide(); image.texture=null; art_notice.hide()
	epoch=-1; active=false; dismissed=false; error=""; art_error=""; table_error=""; art_key=""; art_resource=""; table_job=-1; ui=null; table={}
	if not alloy: _refresh_loading_presentation()
func snapshot() -> Dictionary:
	var result:=stats.duplicate(true); result.merge({"active":active,"generation":epoch,"dismissed":dismissed,"error":error,"art_error":art_error,"art_resource":art_resource,"art_key":art_key,"milestones":milestones.duplicate(true),"history":history.duplicate(true),"shortcut":"Ctrl+Shift+L"}); return result
func _input(event: InputEvent) -> void:
	if active and modal_lease.admits() and event is InputEventKey and event.pressed and not event.echo and event.ctrl_pressed and event.shift_pressed and event.keycode==KEY_L:
		dismiss_early(); get_viewport().set_input_as_handled()
func _exit_tree() -> void:
	stop_visible_frame_wait()
	modal_lease.close()
