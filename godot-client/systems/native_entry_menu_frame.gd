extends Control
# Source-model menu presentation. The controller supplies capabilities and owns
# actions; this view never sends a protocol packet or predicts a game outcome.
signal prepared
signal artwork_ready
signal action_requested(tag: String)
signal button_sound_requested
signal title_input(event: InputEvent)
const Assets=preload("res://systems/native_data/asset_service.gd")
const Plan=preload("res://systems/native_data/entry_menu_layout.gd")
const ModalButtons=preload("res://systems/native_data/modal_button_capture.gd")
const MenuStyle=preload("res://systems/native_client_menu_style.gd")
const EXIT_PROMPT:=0x2844
const SAVE_LOCAL_PROMPT:=0xe393
var frame
var text_owner
var assets
var models: Dictionary={}
var jobs: Dictionary={}
var requested: Dictionary={}
var definition: Dictionary={}
var source: Dictionary={}
var confirm_source: Dictionary={}
var confirm_definition: Dictionary={}
var confirmation: Control
var confirm_body: Label
var confirm_buttons: Dictionary={}
var confirm_capture: Dictionary={}
var kind:="options_main"
var failure:=""
var layout_ready:=false
var closed:=false
var started:=false
var stage: Control
var stage_background: TextureRect
var confirmation_background: TextureRect
var recovered_backgrounds: Dictionary={}
var fallback_panel: StyleBoxFlat
var buttons: Dictionary={}
var captions: Dictionary={}
var enabled: Dictionary={}
var colors: Dictionary={}
var scope: Array=[]
var held: Dictionary={}
var button_capture:=ModalButtons.new()
var revision:=0
var build_text:="NWN · Native Godot"
var art_announced:=false
var failed_button_faces: Dictionary={}
var confirmation_lease=preload("res://systems/native_data/modal_lease.gd").new()
var modal_order
var modal_surfaces
var modal_canvas: CanvasLayer
var menu_admission: Callable
func set_modal_order(order,surfaces=null,canvas: CanvasLayer=null,admission: Callable=Callable()) -> void:
	modal_order=order;modal_surfaces=surfaces;modal_canvas=canvas;menu_admission=admission
	if is_instance_valid(confirmation):
		confirmation_lease.configure(confirmation,order,surfaces,canvas);confirmation_lease.bind_input(confirmation)
func menu_admitted() -> bool:return not menu_admission.is_valid() or menu_admission.call()
func configure(shared_frame,text,catalog,cache_path: String,menu_kind: String="options_main") -> void:
	frame=shared_frame; text_owner=text; kind=menu_kind; mouse_filter=Control.MOUSE_FILTER_IGNORE
	assets=Assets.new(); add_child(assets); assets.configure(catalog); assets.cache_directory=cache_path; assets.maximum_workers=2; assets.completed.connect(received)
	hide(); set_process(false)
func start() -> void:
	if closed or started: return
	started=true; set_process(true); jobs[assets.request(kind,2047,"gff")]="@layout"; jobs[assets.request("okcancelpanel",2047,"gff")]="@confirm"
func request_models(node: Dictionary) -> void:
	var name:=str(node.get("Obj_ResRef","")).to_lower()
	if not name.is_empty() and not requested.has(name): requested[name]=true; jobs[assets.request(name,2002,"actor-model")]=name
	for child in node.get("Obj_ChildList",[]): request_models(child)
func received(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var name: String=jobs[id]; jobs.erase(id)
	if not str(result.get("error","")).is_empty(): failure=name+": "+str(result.error); return
	if name=="@layout": source=result.value.root; request_models(source)
	elif name=="@confirm": confirm_source=result.value.root; request_models(confirm_source)
	else: models[name]=result.value
	if not jobs.is_empty() or source.is_empty() or confirm_source.is_empty() or not failure.is_empty(): return
	definition=Plan.parse(kind,source,models)
	if not str(definition.error).is_empty(): failure=str(definition.error); return
	var resource:=str(confirm_source.get("Obj_ResRef","")).to_lower(); var geometry:=Plan.Geometry.model(models.get(resource,{}))
	if not str(geometry.error).is_empty() or not geometry.drawn: failure="Missing original exit-confirmation geometry"; return
	var entries:=Plan.Gui.elements(confirm_source,models,-geometry.bounds.position)
	if not str(entries.error).is_empty(): failure=str(entries.error); return
	for tag in ["okbutton","cancelbutton","messagelabel"]:
		if not entries.entries.has(tag): failure="Missing original exit-confirmation control: "+tag; return
	confirm_definition={"resource":resource,"size":geometry.bounds.size,"entries":entries.entries}
	build()
func build() -> void:
	if closed or layout_ready: return
	size=definition.size; custom_minimum_size=definition.size
	stage=Control.new(); add_child(stage); stage.size=size; stage.mouse_filter=Control.MOUSE_FILTER_IGNORE
	stage_background=frame.image(definition.resource,definition.main.rect,stage)
	for tag in Plan.MENUS[kind].buttons:
		var entry: Dictionary=definition.entries[tag]
		# Current original initializers remove these model-owned controls; the
		# callbacks are literal RET0. Do not turn legacy source data into a new
		# active Sound button. Direct original-window comparison remains open.
		if entry.get("model_deleted_after_init",false): continue
		var button: Button=frame.create_button(entry,stage,models); buttons[tag]=button
		var caption: Label=frame.button_caption(button,caption_text(entry)); captions[tag]=caption
		if authority_only(tag):
			button.focus_mode = Control.FOCUS_NONE
			button.tooltip_text = entry.applicability_reason
			continue
		button_capture.bind(button,button_admitted.bind(tag))
		button.button_down.connect(button_down.bind(tag))
		button.pressed.connect(func():invoke(tag))
	for tag in Plan.MENUS[kind].labels:
		var entry: Dictionary=definition.entries[tag]; var label: Label=frame.create_label(entry,stage); label.text=build_text if entry.get("runtime_text_kind","")=="build-version" else caption_text(entry)
		if tag=="tguilabel": label.mouse_filter=Control.MOUSE_FILTER_STOP; label.gui_input.connect(title_input.emit)
		if entry.has("runtime_color"): label.add_theme_color_override("font_color",entry.runtime_color)
	confirmation=Control.new(); add_child(confirmation); confirmation.mouse_filter=Control.MOUSE_FILTER_IGNORE; confirmation.size=confirm_definition.size; confirmation.position=(size-confirmation.size)*0.5
	confirmation_background=frame.image(confirm_definition.resource,Rect2(Vector2.ZERO,confirmation.size),confirmation)
	confirm_body=frame.create_label(confirm_definition.entries.messagelabel,confirmation); confirm_body.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART; confirm_body.text=text_owner.raw({"strRef":EXIT_PROMPT})
	for pair in [["okbutton",0x2052],["cancelbutton",0x2053]]:
		var button: Button=frame.create_button(confirm_definition.entries[pair[0]],confirmation,models); frame.button_caption(button,text_owner.raw({"strRef":pair[1]})); confirm_buttons[pair[0]]=button
		var confirm_tag: String=pair[0]
		button_capture.bind(button,confirmation_admitted)
		button.button_down.connect(confirmation_down.bind(confirm_tag))
		button.pressed.connect(confirm_result.bind(confirm_tag=="okbutton"))
	confirmation.hide()
	set_modal_order(modal_order,modal_surfaces,modal_canvas,menu_admission)
	layout_ready=true
	if allows_art_fallback():
		frame.art.load_failed.connect(install_failed_artwork)
		install_failed_artwork()
	refresh()
	prepared.emit()

func allows_art_fallback() -> bool:
	return kind in ["pre_main", "pre_multiplayer", "options_pregame"]

func install_failed_artwork(failed_key: String = "") -> void:
	if closed or not layout_ready: return
	install_failed_backgrounds(failed_key)
	# Keep authored geometry, the caption, and admission for the real button.
	# Substitute only a paint state whose artwork has definitively failed.
	for button in buttons.values() + confirm_buttons.values():
		var data: Dictionary = frame.button_geometry.get(button.get_instance_id(), {})
		if data.is_empty(): continue
		for state in data.styles:
			var pose: Array = data.styles[state]
			if pose[0].texture != null: continue
			var key: String = frame.art.models.model_key(str(data.resource), str(pose[1]), data.overrides)
			if (not failed_key.is_empty() and key != failed_key) or not frame.art.failed.has(key): continue
			if not failed_button_faces.has(state):
				var fill := Color("141713")
				var border := Color("746137")
				match state:
					"hover":
						fill = Color("27291c")
						border = Color("c3a56a")
					"pressed":
						fill = Color("302a1a")
					"disabled":
						fill = Color("151713")
						border = Color("4a4637")
				failed_button_faces[state] = MenuStyle.flat(fill, border)
			button.add_theme_stylebox_override(state, failed_button_faces[state])

func install_failed_backgrounds(failed_key: String) -> void:
	# Only these two registered paint surfaces are optional. Their MDL bounds
	# and the authored controls over them still participate in admission.
	for image in [stage_background, confirmation_background]:
		if image.texture != null or recovered_backgrounds.has(image): continue
		var key := str(image.get_meta("native_gui_art_key", ""))
		if (not failed_key.is_empty() and key != failed_key) or not frame.art.failed.has(key): continue
		var logo: bool = image == stage_background and kind in ["pre_main", "pre_multiplayer"]
		if not logo and fallback_panel == null:
			fallback_panel = MenuStyle.flat(Color("11130f"), Color("746137"))
		recovered_backgrounds[image] = true
		image.draw.connect(draw_fallback_background.bind(image, logo))
		image.queue_redraw()

func draw_fallback_background(image: TextureRect, logo: bool) -> void:
	if image.texture != null: return
	if not logo:
		image.draw_style_box(fallback_panel, Rect2(Vector2.ZERO, image.size))
		return
	var font := image.get_theme_font("font", "Label")
	var font_size := clampi(roundi(image.size.y * 0.25), 12, 32)
	var baseline := (image.size.y - font.get_height(font_size)) * 0.5 + font.get_ascent(font_size)
	image.draw_string(font, Vector2(0, baseline), "NWNAnalog", HORIZONTAL_ALIGNMENT_CENTER,
		image.size.x, font_size, MenuStyle.WHITE)

func caption_text(entry: Dictionary) -> String:
	if entry.has("runtime_text"): return str(entry.runtime_text)
	var caption: Dictionary=entry.get("caption",{}); var reference:=int(caption.get("Obj_StrRef",4294967295))
	return text_owner.raw({"strRef":reference}) if reference>=0 and reference!=4294967295 else str(caption.get("AurString_Text",""))
func set_context(value: Array,availability: Dictionary,caption_colors: Dictionary={}) -> void:
	if scope==value and enabled==availability and colors==caption_colors: return
	if scope!=value: revision+=1; cancel_confirmation()
	scope=value.duplicate(); enabled=availability.duplicate(); colors=caption_colors.duplicate(); refresh()
func authority_only(tag: String) -> bool:
	return definition.entries[tag].get("applicability", "") in ["host_only", "singleplayer_only"]

func refresh() -> void:
	if not layout_ready or closed: return
	for tag in buttons:
		var button: Button=buttons[tag]
		# Esc keeps its fixed stock slots for disabled host actions.
		button.disabled = authority_only(tag) or not bool(enabled.get(tag, false))
		captions[tag].add_theme_color_override("font_color",colors.get(tag,Color(0.5,0.5,0.5,1) if button.disabled else Color.WHITE))
func button_admitted(tag: String) -> bool:
	return not closed and layout_ready and is_visible_in_tree() and menu_admitted() and buttons.has(tag) and not buttons[tag].disabled
func has_pointer_capture() -> bool:
	return button_capture.active()
func button_down(tag: String) -> void:
	if not button_admitted(tag): return
	held[tag]={"scope":scope.duplicate(),"revision":revision}
	button_sound_requested.emit()
func invoke(tag: String) -> void:
	if not button_admitted(tag): return
	var capture: Dictionary=held.get(tag,{"scope":scope,"revision":revision}); held.erase(tag)
	if int(capture.revision)!=revision or capture.scope!=scope: return
	action_requested.emit(tag)
func dismiss() -> void:
	revision+=1; button_capture.cancel(); cancel_confirmation()
	# Godot4.7 visibility retirement clears press_attempt but leaves the
	# pressed_down_with_focus latch. Disabling resets both through the public
	# API and emits the corresponding button_up; toggled-state setters cannot
	# reset a non-toggle press. Keep each real disabled state and stale guard.
	for button in buttons.values(): release_button(button)
	for button in confirm_buttons.values(): release_button(button)
	hide()
func release_button(button: Button) -> void:
	var unavailable:=button.disabled; button.disabled=true; button.disabled=unavailable
func ask_exit(save_local: bool=false) -> void:
	if not layout_ready or not menu_admitted() or not bool(enabled.get("exitbutton",false)): return
	revision+=1; confirm_capture={"scope":scope.duplicate(),"revision":revision,"save_local":save_local}
	confirm_body.text=text_owner.raw({"strRef":SAVE_LOCAL_PROMPT if save_local else EXIT_PROMPT})
	stage.hide(); confirmation.show()
	confirmation_lease.activate(scope)
func cancel_confirmation() -> bool:
	var was_open:=is_instance_valid(confirmation) and confirmation.visible
	if was_open: revision+=1; button_capture.cancel()
	confirmation_lease.retire()
	confirm_capture.clear()
	if is_instance_valid(confirmation): confirmation.hide()
	if is_instance_valid(stage): stage.show()
	return was_open
func confirm_result(accepted: bool) -> void:
	if not confirmation_admitted(): return
	var tag: String="@okbutton" if accepted else "@cancelbutton"
	var press: Dictionary=held.get(tag,confirm_capture); held.erase(tag)
	var valid: bool=confirm_capture.get("scope",[])==scope and int(confirm_capture.get("revision",-1))==revision and press.get("scope",[])==scope and int(press.get("revision",-1))==revision and bool(enabled.get("exitbutton",false))
	var save_local: bool=confirm_capture.get("save_local",false)
	cancel_confirmation()
	if not valid: return
	if save_local: action_requested.emit("exit-save-local" if accepted else "exit-without-save")
	elif accepted: action_requested.emit("exit-confirmed")
func confirmation_admitted() -> bool:
	return not closed and is_instance_valid(confirmation) and confirmation.is_visible_in_tree() and confirmation_lease.admits()
func confirmation_down(tag: String) -> void:
	if not confirmation_admitted() or not confirm_buttons.has(tag) or confirm_buttons[tag].disabled: return
	if confirm_capture.get("scope",[])!=scope or int(confirm_capture.get("revision",-1))!=revision or not bool(enabled.get("exitbutton",false)): return
	held["@"+tag]={"scope":scope.duplicate(),"revision":revision}
	button_sound_requested.emit()
func cohort_snapshot() -> Dictionary:
	# This is the constructed page plus okcancelpanel cohort, including the
	# hidden confirmation. Dynamic child pages have separate gates.
	var result:={"scope":kind+"+okcancelpanel","sealed":layout_ready,"ready":false,"models_expected":requested.size(),"models_ready":models.size(),"images_expected":0,"images_ready":0,"fonts_expected":0,"fonts_ready":0,"pending":[],"failures":[],"fallback_button_images":[],"fallback_background_images":[]}
	if not failure.is_empty(): result.failures.append(failure)
	if closed: result.failures.append("Page owner is closed")
	if not layout_ready:
		if result.failures.is_empty(): result.pending.append("GFF/model layout")
		return result
	if not is_instance_valid(frame) or not is_instance_valid(frame.art) or not is_instance_valid(frame.fonts):
		result.failures.append("Page artwork/font owners are unavailable"); return result
	if models.size()!=requested.size(): result.failures.append("Resolved page model cohort is incomplete")
	for owner in [stage,confirmation]:
		if not is_instance_valid(owner): result.failures.append("Page image owner is unavailable"); continue
		for node in owner.find_children("*","TextureRect",true,false):
			result.images_expected+=1
			var key:=str(node.get_meta("native_gui_art_key",""))
			if key.is_empty(): result.failures.append("Unregistered page image: "+str(node.name)); continue
			if node.texture!=null: result.images_ready+=1
			elif frame.art.failed.has(key):
				var reason := "Page image "+key+": "+art_failure(key)
				if recovered_backgrounds.has(node): result.fallback_background_images.append(reason)
				else: result.failures.append(reason)
			else: result.pending.append("image:"+key)
		for node in owner.find_children("*","Label",true,false):
			var name:=str(node.get_meta("native_font_resource",""))
			if name.is_empty():
				if not node.text.is_empty(): result.failures.append("Unregistered page font: "+str(node.name))
				continue
			result.fonts_expected+=1
			if str(node.get_meta("native_font_applied",""))==name: result.fonts_ready+=1
			elif frame.fonts.failed.has(name): result.failures.append("Page font "+name+": "+str(frame.fonts.failed[name]))
			else: result.pending.append("font:"+name)
	for button in buttons.values()+confirm_buttons.values():
		var data: Dictionary=frame.button_geometry.get(button.get_instance_id(),{})
		if data.is_empty(): result.failures.append("Unregistered page button: "+str(button.name)); continue
		for state in data.styles:
			var pair: Array = data.styles[state]
			result.images_expected+=1
			var key: String=frame.art.models.model_key(str(data.resource),str(pair[1]),data.overrides)
			if pair[0].texture!=null: result.images_ready+=1
			elif frame.art.failed.has(key):
				var reason := "Page image "+key+": "+art_failure(key)
				if allows_art_fallback() and failed_button_faces.has(state) and button.get_theme_stylebox(state) == failed_button_faces[state]:
					result.fallback_button_images.append(reason)
				else:
					result.failures.append(reason)
			else: result.pending.append("image:"+key)
	result.ready=result.failures.is_empty() and result.pending.is_empty() and result.models_ready==result.models_expected
	return result
func art_failure(key: String) -> String:
	if frame.art.ui_assets!=null:
		var reason: String=frame.art.ui_assets.failure("model" if key.begins_with("gui:") else "raster",key)
		if not reason.is_empty(): return reason
	return "Original UI image could not be prepared"
func art_ready() -> bool:
	if allows_art_fallback(): return bool(cohort_snapshot().ready)
	# Other pages retain their existing admission rule until their own
	# installed-content cohorts have separate readiness gates.
	if not layout_ready or closed or not is_instance_valid(frame) or not failure.is_empty(): return false
	for owner in [stage,confirmation]:
		for node in owner.find_children("*","TextureRect",true,false):
			if node.texture==null: return false
		for node in owner.find_children("*","Label",true,false):
			if not node.text.is_empty() and not node.has_meta("native_font_applied"): return false
	for button in buttons.values()+confirm_buttons.values():
		var data: Dictionary=frame.button_geometry.get(button.get_instance_id(),{})
		if data.is_empty(): return false
		for pair in data.styles.values():
			if pair[0].texture==null: return false
	return true
func _process(_delta: float) -> void:
	if art_announced: return
	if not allows_art_fallback():
		if art_ready(): art_announced=true; set_process(false); artwork_ready.emit()
		return
	var cohort: Dictionary=cohort_snapshot()
	if cohort.ready or not cohort.failures.is_empty(): art_announced=true; set_process(false); artwork_ready.emit()
func snapshot() -> Dictionary:
	return {"ready":layout_ready,"art_ready":art_ready(),"failure":failure,"kind":kind,"size":[size.x,size.y],"buttons":buttons.keys(),"confirmation":is_instance_valid(confirmation) and confirmation.visible,"scope":scope.duplicate(),"jobs":jobs.size(),"cohort":cohort_snapshot(),"native_only":true,"full_entry_menu_parity":false}
func close() -> void:
	if closed: return
	closed=true; dismiss()
	confirmation_lease.close()
	if is_instance_valid(frame):
		if is_instance_valid(frame.art) and frame.art.load_failed.is_connected(install_failed_artwork):
			frame.art.load_failed.disconnect(install_failed_artwork)
		for button in buttons.values(): frame.button_geometry.erase(button.get_instance_id())
		for button in confirm_buttons.values(): frame.button_geometry.erase(button.get_instance_id())
	if is_instance_valid(assets): assets.close()
	jobs.clear(); models.clear(); buttons.clear(); captions.clear(); text_owner=null; frame=null
func _exit_tree() -> void: close()
