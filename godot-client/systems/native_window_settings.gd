extends Node
# Settings and display-mode transactions for this game's window.
# Canvas-items scaling keeps the 3D render target at its original size.
signal changed
signal msaa_changed
signal video_applied(accepted: bool)
const Policy=preload("res://systems/native_data/video_options_layout.gd")
const DisplayBackend=preload("res://systems/native_data/window_display_backend.gd")
const BitmapFonts=preload("res://systems/native_bitmap_fonts.gd")
const WINDOW_MODE_NAMES := ["exclusive", "borderless", "windowed"]
enum { EXCLUSIVE, BORDERLESS, WINDOWED }
const WINDOW_MODE_DEFAULT := WINDOWED
const UI_SCALE_DEFAULT := 1.0
const STOCK_UI_SCALE_PREFERENCE_MAX := 8.0
const VSYNC_NAMES := ["off", "on", "adaptive"]
const VSYNC_DEFAULT := DisplayServer.VSYNC_ADAPTIVE
const MSAA_SAMPLES := [0, 2, 4, 8]
const MSAA_DEFAULT := 0
const FRAME_LIMIT_MIN := 1
const FRAME_LIMIT_MAX := 255
const FRAME_LIMIT_DEFAULTS := {
	"frame_limiter_enabled": false,
	"foreground_fps": 60,
	"background_fps": 10,
	"non_interactive_fps": 48
}
enum FrameLimitContext { NON_INTERACTIVE, INTERACTIVE, BYPASS }
var window: Window
var preference_path:="user://native-options.cfg"
var fixed_scale:=1.0
var applied_scale:=1.0
var maximum_scale:=1.0
var written_scale:=1.0
var unconstrained:=false
var vsync_mode: int=VSYNC_DEFAULT
var msaa_samples: int=MSAA_DEFAULT
var frame_limit_values := FRAME_LIMIT_DEFAULTS.duplicate()
var frame_limit_context: Callable
var frame_limit_timer: Timer
var startup_fps_limit := 0
var frame_limit_focused := false
var screens: Array=[]
var error:=""
var worker: Thread
var closed:=false
var query_ready:=false
var applies:=0
var resize_pending:=false
var resize_updates:=0
var query_sources: Dictionary={}
var query_binary:=""
var display_directory := DisplayBackend.DIRECTORY
var display_backend := DisplayBackend.new()
var preferred_window_mode := WINDOW_MODE_DEFAULT
var display_error := ""
var display_changes := 0
var display_request: Dictionary={}
var windowed_rect := Rect2i()
var windowed_borderless := false
var exclusive_lease := false
var exclusive_selection: Dictionary={}
var active_selection: Dictionary={}
var initial_video: Dictionary={}
var fullscreen_size := Vector2i.ZERO
var refresh_rate := 60
func configure(owner: Window,path: String="user://native-options.cfg",limit_context: Callable=Callable(),installed_profile: String="") -> void:
	window=owner; preference_path=path
	var saved:=ConfigFile.new(); saved.load(path)
	preferred_window_mode=window_mode()
	windowed_rect=Rect2i(window.position,window.size)
	windowed_borderless=window.borderless
	var mode_index:=WINDOW_MODE_NAMES.find(saved.get_value("graphics.window","mode",""))
	var stored_windowed:=saved_size(saved,"graphics.window.windowed")
	fullscreen_size=saved_size(saved,"graphics.window.fullscreen")
	var stored_refresh: Variant=saved.get_value("graphics.video","refresh_rate",60)
	refresh_rate=stored_refresh if stored_refresh is int and stored_refresh>0 else 60
	if mode_index>=0 or stored_windowed!=Vector2i.ZERO:
		initial_video={"mode":mode_index if mode_index>=0 else preferred_window_mode,"windowed":stored_windowed}
	var value: Variant=saved.get_value("interface","ui_scale","")
	var saved_unconstrained: Variant=saved.get_value("interface","ui_scale_unconstrained","")
	var has_saved_scale := valid_saved_ui_scale(value)
	var installed_ui: Dictionary={}
	if not has_saved_scale or not saved_unconstrained is bool:
		installed_ui=installed_ui_settings(installed_profile)
	fixed_scale=float(value) if has_saved_scale else float(installed_ui.scale)
	written_scale=fixed_scale
	unconstrained=saved_unconstrained if saved_unconstrained is bool else bool(installed_ui.unconstrained)
	value=saved.get_value("graphics.video","vsync_mode",VSYNC_NAMES[VSYNC_DEFAULT])
	vsync_mode=VSYNC_NAMES.find(value)
	if vsync_mode<0: vsync_mode=VSYNC_DEFAULT
	apply_vsync()
	value=saved.get_value("graphics.video","msaa_samples",MSAA_DEFAULT)
	# Old 16x selections rendered at 8x. Keep that effective setting.
	if value is int and value == 16:
		value = 8
	msaa_samples=value if value is int and MSAA_SAMPLES.has(value) else MSAA_DEFAULT
	apply_msaa()
	if limit_context.is_valid(): configure_frame_limit(saved,limit_context)
	apply_scale(fixed_scale,false)
	window.size_changed.connect(window_resized)
	worker=Thread.new(); var result:=worker.start(query_modes)
	if result!=OK: worker=null; error="Native mode query could not start"; query_ready=true
static func valid_saved_ui_scale(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value)>=UI_SCALE_DEFAULT and float(value)<=16.0

static func installed_ui_settings(installed_profile: String) -> Dictionary:
	var preferences := {"scale": UI_SCALE_DEFAULT, "unconstrained": false}
	if installed_profile.is_empty():
		return preferences
	var settings := FileAccess.open(installed_profile.path_join("settings.tml"),FileAccess.READ)
	if settings == null:
		return preferences
	var in_ui := false
	while not settings.eof_reached():
		var line := settings.get_line().get_slice("#",0).strip_edges()
		if line.begins_with("["):
			if in_ui:
				break
			in_ui=line=="[ui]"
			continue
		if not in_ui:
			continue
		var key := line.get_slice("=",0).strip_edges()
		var raw := line.get_slice("=",1).strip_edges()
		if key=="scale" and raw.is_valid_float():
			var scale := raw.to_float()
			if is_finite(scale) and scale>=UI_SCALE_DEFAULT and scale<=STOCK_UI_SCALE_PREFERENCE_MAX:
				preferences.scale=scale
		elif key=="unconstrain-scale" and raw in ["false","true"]:
			preferences.unconstrained=raw=="true"
	return preferences

func apply_vsync() -> void:
	if not is_instance_valid(window) or DisplayServer.get_name()=="headless": return
	var mode:=vsync_mode
	if mode==DisplayServer.VSYNC_ADAPTIVE and RenderingServer.get_current_rendering_driver_name()!="vulkan":
		mode=DisplayServer.VSYNC_ENABLED
	if DisplayServer.window_get_vsync_mode(window.get_window_id())!=mode:
		DisplayServer.window_set_vsync_mode(mode,window.get_window_id())
func effective_vsync() -> int:
	return int(DisplayServer.window_get_vsync_mode(window.get_window_id())) if is_instance_valid(window) and DisplayServer.get_name()!="headless" else -1
func apply_msaa() -> void:
	if not is_instance_valid(window):
		return
	# Godot exposes up through 8x. Its graphics driver further caps the
	# attachments to the sample counts supported by the device.
	var mode := MSAA_SAMPLES.find(msaa_samples) as Viewport.MSAA
	if window.msaa_3d != mode:
		window.msaa_3d = mode
		msaa_changed.emit()

func configure_frame_limit(saved: ConfigFile, context: Callable) -> void:
	startup_fps_limit=Engine.max_fps
	frame_limit_context=context
	frame_limit_focused=DisplayServer.window_is_focused(window.get_window_id())
	for field: String in FRAME_LIMIT_DEFAULTS:
		var value: Variant=saved.get_value("graphics.framelimiter",field,FRAME_LIMIT_DEFAULTS[field])
		frame_limit_values[field]=clean_frame_limit(field,value)
	# Stock refreshes its cached decision every two seconds and on focus changes.
	frame_limit_timer=Timer.new()
	frame_limit_timer.wait_time=2.0
	frame_limit_timer.ignore_time_scale=true
	frame_limit_timer.process_mode=Node.PROCESS_MODE_ALWAYS
	frame_limit_timer.timeout.connect(refresh_frame_limit)
	add_child(frame_limit_timer)
	frame_limit_timer.start()

static func clean_frame_limit(field: String, value: Variant) -> Variant:
	if field=="frame_limiter_enabled":
		return value if value is bool else FRAME_LIMIT_DEFAULTS[field]
	return clampi(value,FRAME_LIMIT_MIN,FRAME_LIMIT_MAX) if value is int else FRAME_LIMIT_DEFAULTS[field]

func _notification(what: int) -> void:
	if closed or not is_instance_valid(frame_limit_timer): return
	# An embedded options popup can change Window focus while the app stays in the background.
	if what==NOTIFICATION_APPLICATION_FOCUS_IN: frame_limit_focus_changed(true)
	elif what==NOTIFICATION_APPLICATION_FOCUS_OUT: frame_limit_focus_changed(false)

func frame_limit_focus_changed(focused: bool) -> void:
	if frame_limit_focused==focused: return
	frame_limit_focused=focused
	refresh_frame_limit()
	frame_limit_timer.start()

func refresh_frame_limit() -> void:
	var target:=startup_fps_limit
	if frame_limit_values.frame_limiter_enabled and frame_limit_context.is_valid():
		var context: int=frame_limit_context.call()
		if context!=FrameLimitContext.BYPASS:
			var field: String
			if not frame_limit_focused: field="background_fps"
			elif context==FrameLimitContext.INTERACTIVE: field="foreground_fps"
			else: field="non_interactive_fps"
			var requested: int=frame_limit_values[field]
			target=mini(target,requested) if target>0 else requested
	if Engine.max_fps!=target: Engine.max_fps=target

func query_modes() -> Dictionary:
	return DisplayBackend.query(display_directory)
func _process(_delta: float) -> void:
	if closed: return
	if worker!=null and not worker.is_alive():
		var value: Dictionary=worker.wait_to_finish()
		worker=null
		error=str(value.get("error",""))
		screens=value.get("screens",[])
		query_sources=value.get("sources",{})
		query_binary=str(value.get("binary",""))
		display_backend.executable=str(value.get("executable",""))
		query_ready=true
		apply_initial_video()
		changed.emit()
	if display_request.is_empty(): return
	var result:=display_backend.poll()
	if not result.is_empty(): finish_display_change(result)
static func saved_size(saved: ConfigFile, section: String) -> Vector2i:
	var width: Variant=saved.get_value(section,"width",0)
	var height: Variant=saved.get_value(section,"height",0)
	return Vector2i(width,height) if width is int and height is int and width>0 and height>0 else Vector2i.ZERO
func window_mode() -> int:
	if window.mode==Window.MODE_EXCLUSIVE_FULLSCREEN: return EXCLUSIVE
	if window.mode==Window.MODE_FULLSCREEN: return BORDERLESS
	return WINDOWED
func screen_info() -> Dictionary:
	if window==null: return {}
	if exclusive_lease and not exclusive_selection.is_empty():
		for screen: Dictionary in screens:
			if str(screen.get("device",""))==str(exclusive_selection.device): return screen
	var index:=window.current_screen
	if DisplayServer.get_name()=="headless":
		for screen: Dictionary in screens:
			if int(screen.index)==index: return screen
		return {}
	# Godot normalizes the virtual desktop by its minimum coordinate. Match
	# positions before relying on any implicit enumeration order.
	var origin:=Vector2i.ZERO
	for screen: Dictionary in screens: origin=origin.min(Vector2i(int(screen.position[0]),int(screen.position[1])))
	var position:=DisplayServer.screen_get_position(index)
	for screen: Dictionary in screens:
		if Vector2i(int(screen.position[0]),int(screen.position[1]))-origin==position: return screen
	return {}
func modes() -> Array:
	var screen:=screen_info()
	var rows:=Policy.display_modes(screen.get("modes",[]))
	for row: Dictionary in rows: row.device=str(screen.get("device",""))
	return rows
func mode_change_pending() -> bool: return not display_request.is_empty()
func window_mode_available(mode: int) -> bool:
	if not is_instance_valid(window) or DisplayServer.get_name()=="headless" or mode<EXCLUSIVE or mode>WINDOWED: return false
	return mode!=EXCLUSIVE or (query_ready and not display_backend.executable.is_empty() and not modes().is_empty())
func apply_initial_video() -> void:
	if initial_video.is_empty() or DisplayServer.get_name()=="headless": return
	var initial:=initial_video
	initial_video={}
	if initial.windowed!=Vector2i.ZERO:
		windowed_rect.size=initial.windowed
		if window_mode()==WINDOWED and window.mode==Window.MODE_WINDOWED: window.size=initial.windowed
	if not set_preferred_window_mode(initial.mode) and display_error.is_empty():
		display_error="The saved window mode is unavailable on this monitor"
func set_preferred_window_mode(mode: int) -> bool:
	if mode_change_pending() or not window_mode_available(mode): return false
	if preferred_window_mode==mode:
		if not display_error.is_empty():
			display_error=""
			changed.emit()
		return true
	var row: Dictionary={}
	if mode==EXCLUSIVE:
		row=Policy.mode_for_startup(modes(),fullscreen_size,refresh_rate,screen_info().get("current",{}))
		if row.is_empty(): return false
	return begin_display_change(mode,row)
func apply_video_choice(value: float,row: Dictionary) -> bool:
	if closed or not is_instance_valid(window) or mode_change_pending() or not is_finite(value) or value<1.0 or value>16.0: return false
	# Stock decides automatic scale against the current viewport, then
	# attempts the selected mode and recomputes against the real dimensions.
	written_scale=Policy.f(value)
	fixed_scale=Policy.fixed_override(written_scale,maximum_scale)
	if not row.is_empty():
		var selected:=Policy.mode_id(row)
		if not modes().any(func(mode): return Policy.mode_id(mode)==selected):
			display_error="The selected display mode is no longer available"
			finish_video_apply()
			return true
	begin_display_change(preferred_window_mode,row,true)
	return true
func begin_display_change(mode: int,row: Dictionary,video_apply: bool=false) -> bool:
	display_error=""
	display_request={"mode":mode,"row":row,"video_apply":video_apply}
	if mode==EXCLUSIVE and not row.is_empty() and Policy.mode_id(row)!=Policy.mode_id(exclusive_selection):
		if not display_backend.open(window) or not display_backend.select(row):
			fail_display_request("The exclusive display mode service is unavailable")
			return false
		changed.emit()
		return true
	if exclusive_lease and mode!=EXCLUSIVE:
		if not display_backend.send("restore"):
			fail_display_request("The desktop mode could not be restored")
			return false
		changed.emit()
		return true
	finish_display_change({"status":0,"leased":exclusive_lease})
	return true
func fail_display_request(message: String) -> void:
	var video: bool=display_request.video_apply
	display_error=message
	display_request={}
	if video: finish_video_apply()
	else: changed.emit()
func finish_video_apply() -> void:
	# The scale Apply remains staged if the mode could not be set. This
	# signal governs the options dialog transaction, independent of display_error.
	var accepted:=apply_scale(fixed_scale,false)
	video_applied.emit(accepted)
func finish_display_change(result: Dictionary) -> void:
	exclusive_lease=bool(result.leased)
	if int(result.status)!=0:
		if not exclusive_lease and preferred_window_mode==EXCLUSIVE:
			apply_window_geometry(WINDOWED,{})
			preferred_window_mode=WINDOWED
			exclusive_selection={}
		fail_display_request(str(result.get("error","Windows rejected the selected display mode (%d)"%int(result.status))))
		return
	var request:=display_request
	var row: Dictionary=request.row
	var mode: int=request.mode
	var previous:=preferred_window_mode
	var selected_changed:=not row.is_empty() and Policy.mode_id(row)!=Policy.mode_id(active_selection)
	var resize:=selected_changed and mode!=BORDERLESS
	if previous!=mode or resize:
		apply_window_geometry(mode,row if resize or mode==EXCLUSIVE else {})
		display_changes+=1
	preferred_window_mode=mode
	exclusive_selection=row if mode==EXCLUSIVE and not row.is_empty() else exclusive_selection if mode==EXCLUSIVE else {}
	if not row.is_empty():
		active_selection=row
		refresh_rate=int(row.refresh)
		if mode!=WINDOWED: fullscreen_size=Policy.size_for_mode(row)
	elif previous!=mode:
		active_selection={}
	if not exclusive_lease: display_backend.close()
	display_request={}
	if request.video_apply:
		finish_video_apply()
	else:
		changed.emit()
func apply_window_geometry(mode: int,row: Dictionary) -> void:
	var dimensions:=Policy.size_for_mode(row)
	var screen_index:=window.current_screen
	if window_mode()==WINDOWED and mode!=WINDOWED and window.mode==Window.MODE_WINDOWED:
		windowed_rect=Rect2i(window.position,window.size)
		windowed_borderless=window.borderless
	if mode==WINDOWED:
		var was_fullscreen:=window_mode()!=WINDOWED
		if window.mode!=Window.MODE_WINDOWED: window.mode=Window.MODE_WINDOWED
		if was_fullscreen:
			window.borderless=windowed_borderless
			window.size=windowed_rect.size
			window.position=windowed_rect.position
		if dimensions!=Vector2i.ZERO: window.size=dimensions
	elif mode==BORDERLESS:
		window.mode=Window.MODE_FULLSCREEN
	else:
		# Re-enter exclusive after a physical mode change so Godot refreshes
		# the window rectangle from the newly effective monitor dimensions.
		if window_mode()!=WINDOWED:
			window.mode=Window.MODE_WINDOWED
			if window.current_screen!=screen_index: window.current_screen=screen_index
		window.mode=Window.MODE_EXCLUSIVE_FULLSCREEN
func current() -> Dictionary:
	return {"width":window.size.x,"height":window.size.y,"scale":applied_scale,"maximum":maximum_scale,"minimum":1.0,"windowed":preferred_window_mode==WINDOWED,"unconstrained":unconstrained,"mode":preferred_window_mode,"refresh":refresh_rate}
func apply_scale(value: float,persist: bool=false) -> bool:
	if closed or window==null or not is_finite(value) or value<0 or value>16: return false
	fixed_scale=Policy.f(value)
	var state:=Policy.scale_update(window.size.x,window.size.y,fixed_scale,applied_scale,unconstrained)
	maximum_scale=state.maximum; applied_scale=state.scale
	# A matching base size prevents automatic fit from multiplying our explicit
	# scale. Canvas Items keeps the 3D target at the physical window resolution.
	if window.content_scale_mode!=Window.CONTENT_SCALE_MODE_CANVAS_ITEMS: window.content_scale_mode=Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	if window.content_scale_size!=window.size: window.content_scale_size=window.size
	if window.content_scale_factor != applied_scale:
		var old_filter := BitmapFonts.bitmap_filter_for_scale(window.content_scale_factor)
		window.content_scale_factor = applied_scale
		if old_filter != BitmapFonts.bitmap_filter_for_scale(window.content_scale_factor):
			BitmapFonts.refresh_bitmap_window(window)
	if persist: commit()
	applies+=1; changed.emit(); return true
func window_resized() -> void:
	# size_changed runs inside Window::_update_viewport_size(), before that
	# function attaches its calculated screen rectangle. Changing content scale
	# here recursively updates the viewport; the outer call then overwrites the
	# corrected attachment with its old-aspect rectangle. Logical hit testing
	# and visible pixels consequently disagree. Apply after the callback returns
	# and coalesce resize bursts using the final client size.
	if closed or resize_pending: return
	resize_pending=true
	call_deferred("settle_resize")
func settle_resize() -> void:
	resize_pending=false
	if closed or not is_instance_valid(window): return
	resize_updates+=1
	apply_scale(fixed_scale,false)
func apply_choice(value: float) -> bool:
	if not is_finite(value) or value<1.0 or value>maximum_scale: return false
	written_scale=value
	return apply_scale(Policy.fixed_override(value,maximum_scale),false)
func set_requested_ui_scale(value: float) -> bool:
	if closed or window==null or not is_finite(value) or value<UI_SCALE_DEFAULT:
		return false
	var limit:=Policy.desired_scale(window.size.x,window.size.y,unconstrained)
	if Policy.f(value)>limit:
		return false
	written_scale=value
	return apply_scale(value,false)

func restore_ui_scale(requested: float, fixed: float) -> void:
	if closed or window==null:
		return
	written_scale=requested
	apply_scale(fixed,false)

func commit() -> Error:
	if closed or mode_change_pending(): return ERR_BUSY
	if preference_path.is_empty(): return OK
	var saved:=ConfigFile.new()
	var load_error:=saved.load(preference_path)
	if load_error!=OK and load_error!=ERR_FILE_NOT_FOUND: return load_error
	saved.set_value("interface","ui_scale",written_scale)
	if display_changes>0 or not active_selection.is_empty():
		var section:="graphics.window.windowed" if preferred_window_mode==WINDOWED else "graphics.window.fullscreen"
		var dimensions:=Policy.size_for_mode(active_selection) if not active_selection.is_empty() else window.size
		saved.set_value(section,"width",dimensions.x)
		saved.set_value(section,"height",dimensions.y)
		saved.set_value("graphics.video","refresh_rate",refresh_rate)
	return saved.save(preference_path)
func snapshot() -> Dictionary:
	var geometry: Dictionary={}
	if is_instance_valid(window):
		var logical:=window.get_visible_rect().size; var transform:=window.get_final_transform()
		geometry={"physical":[window.size.x,window.size.y],"base":[window.content_scale_size.x,window.content_scale_size.y],"logical":[logical.x,logical.y],"transform":[transform.x.x,transform.x.y,transform.y.x,transform.y.y,transform.origin.x,transform.origin.y],"mode":window.mode,"screen":window.current_screen}
	return {"ready":query_ready,"error":error,"screens":screens.size(),"modes":modes().size(),"scale":applied_scale,"maximum":maximum_scale,"fixed":fixed_scale,"applies":applies,"resize_updates":resize_updates,"resize_pending":resize_pending,"geometry":geometry,"worker":worker!=null,"query_sources":query_sources.duplicate(),"query_binary":query_binary,"native_only":true,"display_changes":display_changes,"preferred_window_mode":preferred_window_mode,"mode_change_pending":mode_change_pending(),"display_error":display_error,"exclusive_lease":exclusive_lease}
func close() -> void:
	if closed: return
	closed=true
	display_backend.close()
	display_request={}
	if worker!=null: worker.wait_to_finish(); worker=null
	if is_instance_valid(window) and window.size_changed.is_connected(window_resized): window.size_changed.disconnect(window_resized)
	if is_instance_valid(frame_limit_timer):
		frame_limit_timer.stop()
		Engine.max_fps=startup_fps_limit
	window=null
func _exit_tree() -> void: close()
