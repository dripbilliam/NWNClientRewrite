extends CanvasLayer

signal request(message: Dictionary)
const Images = preload("res://systems/runtime_image.gd")
const DragButton = preload("res://systems/radial_button.gd")
const Layout=preload("res://systems/native_data/radial_layout.gd")
const Numbers=preload("res://systems/native_data/game_numbers.gd")
const DialogFont=preload("res://systems/native_data/large_dialog_font.gd")
const GuiIcons=preload("res://systems/native_item_icons.gd")
const Bubble=preload("res://systems/native_data/radial_text.gd")
const ActionDrawer=preload("res://systems/context_action_drawer.gd")
const DrawerPreferences = preload("res://systems/native_data/context_drawer_preferences.gd")
const DRAWER_SCOPE_DEPTH_LIMIT := 32
var stage: Control
var drawer: ActionDrawer
var drawer_style:=false
var drawer_customization := false
var drawer_hover_expand := false
var drawer_profile := ""
var drawer_context := ""
var next_drawer_context := ""
var drawer_branch: Array[String] = []
var art
var key_bindings
const KEY_ACTION_SLOTS := {47:5,48:4,49:3,50:6,51:-1,52:2,53:7,54:0,55:1}
var layout_job:=-1
var layout_ready:=false
var hooks: Dictionary={}
var frames: Dictionary={}
var skin_errors: Array=[]
var center_image: TextureRect
var center_frame: TextureRect
var selection: TextureRect
var title: Label
var hint: Label
var text_fonts
var count_font_options
var count_fonts
var text_backgrounds: Dictionary={}
var center: Button
var buttons: Dictionary = {}
var icons: Dictionary = {}
var captions: Dictionary = {}
var counts: Dictionary = {}
var entries: Array = []
var request_id := 0
var menu_id := -1
var active := false
var pending := false
var menu_art_pending:=false
var menu_art_failure:=""
var queued_keyboard_action := -1
var center_resource:=""
var center_portrait:=false
var modal_owner_order
var modal_owner_ticket: Dictionary={}
var modal_owner_retire: Callable
var modal_input=preload("res://systems/native_data/modal_lease.gd").new()
var depth := 0
var origin := Vector2.ZERO
var gesture_start := Vector2.ZERO
var dragged := false
var initial_gesture := false
var click_mode := true
var selected := -1
var shortcut_kind:="radial-entry"
var preview_provider: Callable
var arrows: Dictionary={}
var arrow_offset:=Vector2(-16,-16)
var arrow_size:=Vector2(32,32)
var arrow_bounds: Dictionary={}
var preview_layer: Control
var preview_icons: Dictionary={}
var preview_frames: Dictionary={}
var preview_counts: Dictionary={}
var preview_groups: Dictionary={}
var hover_menu:=-1
var hover_slot:=-1
var hover_at:=0
var last_motion: Dictionary={}
var submenu_previews:=true
var submenu_preview_mode:=1 # Original g_rmSubmenuPreviewMode012: off/hover/all.
var text_preview_mode:=1
var hide_icons:=false
var text_in_center:=false
var center_align_text:=false
var use_screen_center:=false
var left_mirrors_right:=true # Original g_rmLeftMouseMirrorsRight initializer1.
var left_gesture:=false
var suppress_gui_activation:=false
var submenu_delay_usec:=150000 # Original g_rmTimeoutToSubMenu initializer.

func _ready() -> void:
	layer = 100
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	stage=Control.new(); stage.size=Vector2(310,310); stage.mouse_filter=Control.MOUSE_FILTER_IGNORE; root.add_child(stage)
	title=Label.new(); title.hide(); stage.add_child(title)
	hint=Label.new(); hint.size=Vector2(240,48); hint.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	hint.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER; hint.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
	hint.add_theme_color_override("font_color",Color(1,0.95,0.8)); hint.add_theme_color_override("font_outline_color",Color.BLACK); hint.add_theme_constant_override("outline_size",4)
	hint.add_theme_font_size_override("font_size",16); hint.mouse_filter=Control.MOUSE_FILTER_IGNORE; hint.hide(); stage.add_child(hint)
	prepare_text(hint)
	center=Button.new(); center.position=Vector2(127,127); center.size=Vector2(56,56); center.focus_mode=Control.FOCUS_NONE
	style_button(center); center.tooltip_text="Close menu"; center.pressed.connect(func():
		if not suppress_gui_activation: back())
	stage.add_child(center)
	center_image=image_rect(center,Vector2(12,12),Vector2(32,32))
	center_frame=image_rect(center,Vector2.ZERO,Vector2(56,56)); center.move_child(center_frame,0)
	selection=image_rect(stage,Vector2.ZERO,Vector2(56,56)); selection.hide()
	for slot in 8:
		var button:=DragButton.new(); button.radial=self; button.size=Vector2(56,56); button.focus_mode=Control.FOCUS_NONE; style_button(button)
		var frame:=image_rect(button,Vector2.ZERO,Vector2(56,56)); button.frame=frame; frames[slot]=frame
		var icon:=image_rect(button,Vector2(12,12),Vector2(32,32))
		var caption:=Label.new(); style_text(caption); caption.hide(); button.add_child(caption)
		var count:=Label.new(); count.position=Vector2(28,0); count.size=Vector2(28,22)
		count.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT; count.add_theme_font_size_override("font_size",14)
		count.add_theme_color_override("font_color",Color.YELLOW); count.add_theme_color_override("font_outline_color",Color.BLACK); count.add_theme_constant_override("outline_size",4); count.mouse_filter=Control.MOUSE_FILTER_IGNORE; button.add_child(count)
		button.pressed.connect(func():
			if not suppress_gui_activation: choose(slot))
		button.mouse_entered.connect(func():highlight(slot))
		stage.add_child(button); buttons[slot]=button; icons[slot]=icon; captions[slot]=caption; counts[slot]=count
		prepare_text(caption)
		var angle:=slot*PI/4.0
		hooks[str(slot)+"hook"]=Vector2(sin(angle),-cos(angle))*100
		hooks[str(slot)+"submenu"]=Vector2(sin(angle),-cos(angle))*155
	hooks.center=Vector2.ZERO; hooks.text=Vector2(0,40)
	for slot in 8:
		var arrow:=image_rect(stage,Vector2.ZERO,Vector2(32,32)); arrow.pivot_offset=Vector2(16,16); arrow.rotation=slot*PI/4.0; arrow.hide(); arrows[slot]=arrow
	preview_layer=Control.new(); preview_layer.mouse_filter=Control.MOUSE_FILTER_IGNORE; preview_layer.hide(); stage.add_child(preview_layer)
	use_preview_group(0)
	layout_controls()
	stage.move_child(selection,stage.get_child_count()-1); stage.move_child(hint,stage.get_child_count()-1)
	stage.hide()
	get_viewport().size_changed.connect(reset)

func use_preview_group(parent_slot: int) -> Control:
	if preview_groups.has(parent_slot):
		var saved: Dictionary=preview_groups[parent_slot]; preview_icons=saved.icons; preview_frames=saved.frames; preview_counts=saved.counts; return saved.layer
	var group:=Control.new(); group.mouse_filter=Control.MOUSE_FILTER_IGNORE; group.hide(); preview_layer.add_child(group)
	preview_icons={}; preview_frames={}; preview_counts={}
	for slot in 8:
		var frame:=image_rect(group,Vector2.ZERO,Vector2(22,22)); frame.hide(); preview_frames[slot]=frame
		var icon:=image_rect(group,Vector2.ZERO,Vector2(16,16)); icon.hide(); preview_icons[slot]=icon
		var count:=Label.new(); count.hide(); count.add_theme_font_size_override("font_size",11); count.add_theme_color_override("font_outline_color",Color.BLACK); count.add_theme_constant_override("outline_size",3); count.mouse_filter=Control.MOUSE_FILTER_IGNORE; group.add_child(count); preview_counts[slot]=count
	preview_groups[parent_slot]={"layer":group,"icons":preview_icons,"frames":preview_frames,"counts":preview_counts}
	return group

static func style_text(label: Label) -> void:
	label.add_theme_font_size_override("font_size",16); label.add_theme_color_override("font_color",Color(1,0.95,0.8)); label.add_theme_color_override("font_outline_color",Color.BLACK); label.add_theme_constant_override("outline_size",4); label.mouse_filter=Control.MOUSE_FILTER_IGNORE
func prepare_text(label: Label) -> void:
	label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER; label.vertical_alignment=VERTICAL_ALIGNMENT_CENTER; label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	var background:=image_rect(label,Vector2.ZERO,Vector2.ZERO); background.show_behind_parent=true; text_backgrounds[label.get_instance_id()]=background
func configure_text(source) -> void:
	text_fonts=source; text_fonts.loaded.connect(text_font_ready)
	for label in [hint]+captions.values(): text_fonts.bind(label,Bubble.DIALOG_FONT)
func configure_count_font(options, font_owner) -> void:
	count_font_options=options
	count_fonts=font_owner
func bind_count_font(label: Label) -> void:
	if label.text.is_empty() or not is_instance_valid(count_font_options) or not is_instance_valid(count_fonts): return
	var name:=DialogFont.font_name(bool(count_font_options.values.get(DialogFont.KEY,DialogFont.DEFAULT)))
	if str(label.get_meta("native_font_resource","")) != name: count_fonts.bind(label,name)
func text_font_ready(name: String) -> void:
	if name!=Bubble.DIALOG_FONT: return
	refresh_text()
	if selected>=0: highlight(selected)
func fit_text(label: Label) -> void:
	var font: Font=label.get_theme_font("font"); var size:=label.get_theme_font_size("font_size")
	var signature: Array=[label.text,font.get_rid(),size]
	if label.get_meta("radial_bubble_signature",[])!=signature:
		var selected_bubble:=Bubble.choose(font,size,label.text)
		label.set_meta("native_bubble_dimensions",Vector2(float(selected_bubble[0]),float(selected_bubble[1])))
		label.set_meta("radial_bubble_signature",signature)
		var background: TextureRect=text_backgrounds[label.get_instance_id()]; background.size=label.get_meta("native_bubble_dimensions")
		background.set_meta("native_bubble_model",str(selected_bubble[2]))
		bind_text_background(background)
	var dimensions: Vector2=label.get_meta("native_bubble_dimensions")
	if label.size!=dimensions:
		# Shape at the chosen width before shrinking height: Control otherwise
		# clamps against the previous wrap's minimum and retains that old height.
		label.size=Vector2(dimensions.x,label.size.y); label.size=dimensions
		if label.size!=dimensions: label.set_deferred("size",dimensions)
func bind_text_background(background: TextureRect) -> void:
	var resource:=str(background.get_meta("native_bubble_model",""))
	if resource.is_empty() or not is_instance_valid(art): return
	art.bind(background,resource,"texture",true,"")
	var key:=GuiIcons.model_key(resource,"")
	if art.bounds.has(key): apply_text_bounds(background,art.bounds[key])
func apply_text_bounds(background: TextureRect,bounds: Dictionary) -> void:
	var low: Array=bounds.get("min",[]); var high: Array=bounds.get("max",[])
	if low.size()!=2 or high.size()!=2: return
	var offset:=Vector2(float(low[0]),-float(high[1]))*100.0
	var extent:=Vector2(float(high[0])-float(low[0]),float(high[1])-float(low[1]))*100.0
	if not offset.is_finite() or not extent.is_finite() or extent.x<=0 or extent.y<=0: return
	background.position=offset; background.size=extent

static func style_button(button: Button) -> void:
	for state in ["normal","hover","pressed","disabled","focus"]:
		button.add_theme_stylebox_override(state,StyleBoxEmpty.new())
	button.add_theme_color_override("font_outline_color",Color.BLACK); button.add_theme_constant_override("outline_size",4)

static func image_rect(parent: Node,point: Vector2,dimensions: Vector2) -> TextureRect:
	var image:=TextureRect.new(); image.position=point; image.size=dimensions
	image.expand_mode=TextureRect.EXPAND_IGNORE_SIZE; image.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED; image.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(image); return image

func configure_art(source) -> void:
	art=source
	art.assets.completed.connect(layout_prepared)
	art.loaded.connect(art_ready)
	for frame in frames.values(): art.bind(frame,"gui_ra_circle56","texture",true,"")
	art.bind(center_frame,"gui_ra_circle56","texture",true,"")
	art.bind(selection,"gui_ra_clearring","texture",true,"")
	for arrow in arrows.values(): art.bind(arrow,"gui_ra_more","texture",true,"")
	var arrow_key:=GuiIcons.model_key("gui_ra_more","")
	if art.bounds.has(arrow_key): apply_arrow_bounds(art.bounds[arrow_key])
	for frame in preview_frames.values(): art.bind(frame,"gui_ra_circle56","texture",true,"")
	for background in text_backgrounds.values(): bind_text_background(background)
	layout_job=art.assets.request("gui_ra_menu",2002,"mdl-original")
	if layout_job<0: skin_errors.append("Original radial layout could not be requested")

func layout_prepared(id: int,result: Dictionary) -> void:
	if id!=layout_job: return
	layout_job=-1
	if not str(result.error).is_empty(): skin_errors.append(str(result.error)); return
	var parsed:=Layout.parse(result.value)
	if not str(parsed.error).is_empty(): skin_errors.append(str(parsed.error)); return
	hooks=parsed.hooks; layout_ready=true; layout_controls()

func art_ready(key: String,_texture: Texture2D,bounds: Dictionary) -> void:
	if key==GuiIcons.model_key("gui_ra_more",""): apply_arrow_bounds(bounds)
	if center_portrait and key==center_resource:
		# NativeUiArt assigns waiting TextureRects after emitting loaded.
		update_center_presentation.call_deferred()
	for background in text_backgrounds.values():
		if key==GuiIcons.model_key(str(background.get_meta("native_bubble_model","")),""): apply_text_bounds(background,bounds)
	for button in buttons.values(): button.queue_redraw()
func apply_arrow_bounds(bounds: Dictionary) -> void:
	var low: Array=bounds.get("min",[]); var high: Array=bounds.get("max",[])
	if low.size()!=2 or high.size()!=2: return
	var offset:=Vector2(float(low[0]),-float(high[1]))*100.0; var extent:=Vector2(float(high[0])-float(low[0]),float(high[1])-float(low[1]))*100.0
	if not offset.is_finite() or not extent.is_finite() or extent.x<=0 or extent.y<=0: return
	arrow_offset=offset; arrow_size=extent; arrow_bounds=bounds.duplicate(true); layout_controls()

func layout_controls() -> void:
	center.position=Vector2(155,155)+hooks.center-center.size*0.5
	for slot in buttons: buttons[slot].position=Vector2(155,155)+hooks[str(slot)+"hook"]-Vector2(28,28)
	for slot in arrows:
		arrows[slot].size=arrow_size; arrows[slot].pivot_offset=-arrow_offset; arrows[slot].position=Vector2(155,155)+hooks[str(slot)+"submenu"]+arrow_offset
	if selected>=0: highlight(selected)

func set_center(resource: String,portrait: bool=false) -> void:
	if drawer_style: return
	center_portrait=portrait
	center_resource=(art.portrait_resource(resource) if portrait and not resource.is_empty() and is_instance_valid(art) else resource).to_lower()
	center_image.texture=null; center_image.flip_v=false
	if is_instance_valid(art): art.bind(center_image,center_resource,"texture",false,"up",portrait)
	update_center_presentation()

func update_center_presentation() -> void:
	var show_portrait:=center_portrait and center_image.texture!=null
	center.size=Vector2(64,100) if show_portrait else Vector2(56,56)
	center_image.position=Vector2.ZERO if show_portrait else Vector2(12,12)
	center_image.size=Vector2(64,100) if show_portrait else Vector2(32,32)
	center_frame.visible=not show_portrait
	center.text="" if show_portrait else ("↩" if depth else "×")
	layout_controls()

func skin_snapshot() -> Dictionary:
	return {"native_only":true,"layout_ready":layout_ready,"frame_ready":center_frame.texture!=null,"selection_ready":selection.texture!=null,"arrow_bounds":arrow_bounds.duplicate(true),"errors":skin_errors.duplicate(),"menu_art":menu_art_snapshot(),"menu_art_failure":menu_art_failure,"left_mirrors_right":left_mirrors_right,"scope":"Original GUI hooks/art, native bubble-root edge alignment and mirrored left/right navigation; complete font wrapping, DPI and DM parity remain separate"}
func menu_art_snapshot() -> Dictionary:
	var result:={"scope":"radial_current_menu","ready":false,"images_expected":0,"images_ready":0,"fonts_expected":0,"fonts_ready":0,"pending":[],"failures":[]}
	if not active or menu_id<0:result.pending.append("Current radial menu");return result
	if not skin_errors.is_empty():result.failures.append(str(skin_errors[0]))
	if not layout_ready:result.pending.append("Original radial layout")
	if not is_instance_valid(art):result.failures.append("Original radial artwork owner is unavailable");return result
	var pictures: Array=[[center_frame,"gui_ra_circle56"],[selection,"gui_ra_clearring"]]
	for entry in entries:
		var slot:=int(entry.get("slot",-1))
		if slot<0 or slot>7:result.failures.append("Invalid radial slot: "+str(slot));continue
		pictures.append([frames[slot],"gui_ra_circle56"])
		if bool(entry.get("submenu",false)) and not hide_icons:pictures.append([arrows[slot],"gui_ra_more"])
	for pair in pictures:
		result.images_expected+=1
		var key:=GuiIcons.model_key(str(pair[1]),"")
		if pair[0].texture!=null and art.textures.has(key):result.images_ready+=1
		elif art.failed.has(key):result.failures.append("Radial frame "+key+": original artwork failed")
		else:result.pending.append("image:"+key)
	# The portrait is an optional overlay. Missing or slow portrait art never
	# delays the current page's action buttons or its mouse capture.
	if not center_portrait and not center_resource.is_empty() and not center_resource.replace("*","").is_empty():
		result.images_expected+=1
		if center_image.texture!=null and art.textures.has(center_resource):result.images_ready+=1
		elif art.failed.has(center_resource):result.failures.append("Radial center "+center_resource+": original artwork failed")
		else:result.pending.append("image:"+center_resource)
	for entry in entries:
		var slot:=int(entry.get("slot",-1))
		if slot<0 or slot>7:continue
		var key:=str(entry.get("icon","")).to_lower()
		if key.is_empty() or key.replace("*","").is_empty():continue
		result.images_expected+=1
		if icons[slot].texture!=null and art.textures.has(key):result.images_ready+=1
		elif art.failed.has(key):result.failures.append("Radial icon "+key+": original artwork failed")
		else:result.pending.append("image:"+key)
	if not is_instance_valid(text_fonts):result.failures.append("Original radial font owner is unavailable")
	else:
		for label in [hint]+captions.values():
			result.fonts_expected+=1
			if str(label.get_meta("native_font_applied",""))==Bubble.DIALOG_FONT:result.fonts_ready+=1
			elif text_fonts.failed.has(Bubble.DIALOG_FONT):result.failures.append("Radial font "+Bubble.DIALOG_FONT+": "+str(text_fonts.failed[Bubble.DIALOG_FONT]))
			else:result.pending.append("font:"+Bubble.DIALOG_FONT)
	for label in [hint]+captions.values():
		if not label.visible:continue
		var background: TextureRect=text_backgrounds[label.get_instance_id()]
		var resource:=str(background.get_meta("native_bubble_model",""))
		if resource.is_empty():result.pending.append("Radial text bubble selection");continue
		var key:=GuiIcons.model_key(resource,"")
		result.images_expected+=1
		if background.texture!=null and art.textures.has(key):result.images_ready+=1
		elif art.failed.has(key):result.failures.append("Radial text bubble "+key+": original artwork failed")
		else:result.pending.append("image:"+key)
	result.ready=result.failures.is_empty() and result.pending.is_empty()
	return result

func set_drawer_style(enabled: bool) -> void:
	if drawer_style==enabled: return
	if active: dismiss_menu()
	drawer_style=enabled

func set_drawer_customization(enabled: bool, hover_expand: bool = false) -> void:
	if drawer_customization == enabled and drawer_hover_expand == hover_expand: return
	if active and drawer_style: dismiss_menu()
	drawer_customization = enabled
	drawer_hover_expand = hover_expand

func set_drawer_profile(profile: String) -> void:
	if drawer_profile == profile: return
	if active and drawer_style and drawer_customization: dismiss_menu()
	drawer_profile = profile

func set_drawer_context(context: String) -> void:
	next_drawer_context = context

func drawer_scope() -> String:
	if not drawer_customization or drawer_branch.size() != depth: return ""
	return DrawerPreferences.stable_scope(drawer_profile, drawer_context, drawer_branch)

func action_icon(slot: int) -> TextureRect:
	return drawer.icons.get(slot) if drawer_style and is_instance_valid(drawer) else icons.get(slot)

func bind_action_icon(slot: int,resource: String) -> void:
	var target:=action_icon(slot)
	if is_instance_valid(art) and is_instance_valid(target) and (not drawer_style or not hide_icons):
		art.bind(target,resource)

func clear_drawer_icons() -> void:
	if not is_instance_valid(drawer): return
	for icon in drawer.icons.values():
		if is_instance_valid(art): art.bind(icon,"")
		icon.texture=null

func reset() -> void:
	retire_modal_owner()
	request_id += 1
	active = false
	pending = false
	menu_art_pending=false;menu_art_failure="";center_resource="";center_portrait=false
	queued_keyboard_action=-1
	menu_id = -1
	entries.clear()
	selected=-1
	left_gesture=false
	hover_slot=-1; hover_menu=-1
	if is_instance_valid(preview_layer): clear_preview()
	for arrow in arrows.values(): arrow.hide()
	if is_instance_valid(selection): selection.hide()
	if is_instance_valid(art):
		art.bind(center_image,"")
		for icon in icons.values(): art.bind(icon,"")
	if is_instance_valid(stage):
		stage.hide()
	drawer_context = ""
	next_drawer_context = ""
	drawer_branch.clear()
	if is_instance_valid(drawer):
		clear_drawer_icons()
		drawer.clear_live_actions()
		drawer.hide()

func open_at(point: Vector2, target_id: Variant, position: Vector3, emit_request: bool = true, exact_position: bool = false) -> void:
	retire_modal_owner()
	drawer_context = next_drawer_context
	next_drawer_context = ""
	drawer_branch.clear()
	request_id += 1
	active = true
	pending = true
	menu_art_pending=false;menu_art_failure="";center_resource="";center_portrait=false
	queued_keyboard_action=-1
	menu_id = -1
	selected = -1
	entries.clear()
	gesture_start = point
	dragged = false
	initial_gesture = true
	click_mode = not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	var size := get_viewport().get_visible_rect().size
	origin = point
	if not exact_position:
		origin = size*0.5 if use_screen_center else point.clamp(Vector2(155,155), (size-Vector2(156,156)).max(Vector2(155,155)))
	stage.position = origin-Vector2(155,155)
	title.text = "Loading actions…"
	hint.text = "Esc: close · movement keys remain available"
	center_image.texture=null
	if is_instance_valid(art): art.bind(center_image,"")
	update_center_presentation()
	selection.hide(); hint.hide()
	for button in buttons.values():
		button.hide()
	stage.hide()
	if drawer_style:
		if not is_instance_valid(drawer):
			drawer=ActionDrawer.new()
			stage.get_parent().add_child(drawer)
			drawer.setup(self)
		drawer.theme=stage.theme
		drawer.anchor=point
		clear_drawer_icons()
		drawer.show_message("Loading actions…")
	if is_instance_valid(modal_owner_order): modal_input.bind_input(drawer if drawer_style else stage)
	register_modal_owner()
	if emit_request: emit_request({"kind": "radial-open", "requestId": request_id, "targetId": target_id, "position": [position.x, position.y, position.z]})

func set_modal_owner(order,retire: Callable) -> void:
	retire_modal_owner(); modal_owner_order=order; modal_owner_retire=retire
	modal_input.configure(self,order);modal_input.bind_input(drawer if drawer_style and is_instance_valid(drawer) else stage)
	if active: register_modal_owner()
func register_modal_owner() -> void:
	if not active or not is_instance_valid(modal_owner_order) or not modal_owner_retire.is_valid(): return
	var ticket: Dictionary=modal_owner_order.activate(self,"Rmnu",request_id,[],deactivate_modal_owner,superseded_modal_owner)
	modal_owner_ticket=ticket if ticket.has("registry") else {}
	modal_input.active=true;modal_input.ticket=modal_owner_ticket;modal_input.update_input()
	publish_pointer_capture()
func retire_modal_owner() -> void:
	if is_instance_valid(modal_owner_order):modal_owner_order.release_pointer(self)
	if is_instance_valid(modal_owner_order) and not modal_owner_ticket.is_empty(): modal_owner_order.retire(modal_owner_ticket)
	modal_owner_ticket.clear()
	modal_input.active=false;modal_input.ticket={};modal_input.update_input()
func deactivate_modal_owner(ticket: Dictionary) -> bool:
	if not active or ticket!=modal_owner_ticket or int(ticket.get("lifetime",-1))!=request_id or not modal_owner_retire.is_valid(): return false
	return bool(modal_owner_retire.call(request_id))
func superseded_modal_owner(ticket: Dictionary) -> void:
	if is_instance_valid(modal_owner_order) and not modal_owner_order.callback_owner(ticket):deactivate_modal_owner(ticket)
func modal_admitted() -> bool:
	return not is_instance_valid(modal_owner_order) or modal_owner_order.admits(modal_owner_ticket)
func has_pointer_capture() -> bool:
	# Stock ActivateInternal installs CaptureMouse with flags 0 when the
	# wheel is ready, independent of the button or key that opened it.
	if not active or not visible or menu_art_pending or not menu_art_failure.is_empty() or menu_id<0 or not modal_admitted(): return false
	var body: Control=drawer if drawer_style else stage
	return is_instance_valid(body) and body.is_visible_in_tree()
func publish_pointer_capture() -> void:
	if is_instance_valid(modal_owner_order) and has_pointer_capture():
		modal_owner_order.acquire_pointer(self,lose_pointer_capture,modal_input)
func lose_pointer_capture() -> void:
	# An admitted wheel can retire on takeover. A lower wheel retained by
	# its own popup callback keeps that existing modal lifetime.
	if is_instance_valid(modal_owner_order) and modal_admitted() and not modal_owner_order.callback_owner(modal_owner_ticket):
		deactivate_modal_owner(modal_owner_ticket)
func emit_request(message: Dictionary) -> void:
	if is_instance_valid(modal_owner_order):modal_owner_order.with_callback(modal_owner_ticket,func():request.emit(message))
	else:request.emit(message)

func receive(message: Dictionary) -> void:
	if not active or int(message.get("requestId", -1)) != request_id:
		return
	match message.kind:
		"action-close": reset()
		"action-error":
			pending = false
			menu_art_pending=false
			if drawer_style:
				entries.clear()
				menu_id=-1
				if is_instance_valid(modal_owner_order):modal_owner_order.release_pointer(self)
				clear_drawer_icons()
				drawer.show_message(str(message.text))
				return
			hint.text = str(message.text)
			hint.position=Vector2(35,200); hint.show();stage.show()
		"action-menu":
			if is_instance_valid(modal_owner_order):modal_owner_order.release_pointer(self)
			if menu_id!=int(message.menuId): queued_keyboard_action=-1
			menu_id = int(message.menuId)
			depth = int(message.depth)
			pending = false
			if drawer_style:
				menu_art_pending=false
				entries=message.entries.duplicate()
				if depth >= 0 and depth <= DRAWER_SCOPE_DEPTH_LIMIT: drawer_branch.resize(depth)
				else: drawer_branch.clear()
				clear_drawer_icons()
				drawer.show_actions(str(message.title), depth, entries, drawer_scope())
				publish_pointer_capture()
				return
			menu_art_pending=true;menu_art_failure="";stage.hide()
			center_resource="";center_portrait=false;center_image.texture=null
			if is_instance_valid(art):art.bind(center_image,"")
			# Reset owns this Array header. Never clear the caller's retained
			# menu/page when backing out or reopening a wheel.
			entries = message.entries.duplicate()
			selected=-1; selection.hide(); hint.hide(); clear_preview(); hover_slot=-1; hover_menu=-1
			title.text = str(message.title)
			update_center_presentation()
			center.tooltip_text=("Back — " if depth else "Close — ")+str(message.title)
			hint.text = "Click to use · Drag a power to a shortcut · Esc" if entries.any(func(entry): return entry.get("canDrag", false)) else "Click an action · center: back · Esc"
			for slot in buttons:
				var button: DragButton = buttons[slot]
				button.hide()
				arrows[slot].hide()
				button.payload = {}
				icons[slot].texture = null
				for entry in entries:
					if int(entry.slot) == slot:
						icons[slot].set_meta("original_resource",str(entry.get("icon","")).to_lower())
						captions[slot].text = str(entry.label)
						counts[slot].text = Numbers.text(entry.get("uses"), "")
						bind_count_font(counts[slot])
						button.tooltip_text = captions[slot].text + (" · uses: " + counts[slot].text if entry.get("uses") != null else "") + (" · drag to a shortcut" if entry.get("canDrag",false) and not entry.get("submenu",false) else "")
						button.disabled = bool(entry.get("disabled", false))
						arrows[slot].visible=not hide_icons and bool(entry.get("submenu",false)); arrows[slot].modulate.a=0.4 if button.disabled else 1.0
						if entry.get("canDrag", false) and not entry.get("submenu", false) and not button.disabled:
							button.payload = {"kind":shortcut_kind,"requestId":request_id,"menuId":menu_id,"slot":slot}
						icons[slot].modulate = Color(1, 1, 1, 0.4 if button.disabled else 1.0)
						icons[slot].visible=not hide_icons; frames[slot].visible=not hide_icons; counts[slot].visible=not hide_icons
						button.show()
			refresh_text(); refresh_previews()
		"action-icon":
			if int(message.get("menuId", -1)) == menu_id:
				var target:=action_icon(int(message.slot))
				if is_instance_valid(target): target.texture=Images.png(str(message.image),512)

func choose(slot: int) -> void:
	if not active or pending or menu_art_pending or not menu_art_failure.is_empty() or not modal_admitted():
		return
	if drawer_style and is_instance_valid(drawer) and not drawer.profile_scope.is_empty() and not drawer.can_choose(slot): return
	for entry in entries:
		if int(entry.slot) == slot and not entry.get("disabled", false):
			if drawer_style and not drawer.profile_scope.is_empty() and entry.get("submenu", false):
				drawer_branch.resize(maxi(0, depth))
				drawer_branch.append(str(drawer.live_keys.get(slot, "")))
			pending = true
			emit_request({"kind": "radial-select", "requestId": request_id, "menuId": menu_id, "slot": slot})
			return

func can_shortcut(data: Dictionary) -> bool:
	if not active or pending or menu_art_pending or not menu_art_failure.is_empty() or not modal_admitted() or int(data.get("requestId", -1)) != request_id or int(data.get("menuId", -1)) != menu_id: return false
	if drawer_style and is_instance_valid(drawer) and not drawer.profile_scope.is_empty() and not drawer.can_choose(int(data.get("slot", -1))): return false
	for entry in entries:
		if int(entry.slot) == int(data.get("slot", -1)):
			return entry.get("canDrag", false) and not entry.get("submenu", false) and not entry.get("disabled", false)
	return false

func back() -> void:
	if not active or not modal_admitted():
		return
	if drawer_style and is_instance_valid(drawer) and drawer.back_local(): return
	if depth == 0 or menu_id < 0:
		dismiss_menu()
	elif not pending:
		pending = true
		emit_request({"kind": "radial-back", "requestId": request_id, "menuId": menu_id})

func dismiss_menu() -> void:
	emit_request({"kind":"radial-cancel","requestId":request_id})
	if active: reset()

func highlight(slot: int) -> void:
	var changed:=selected!=slot
	selected = slot
	selection.hide(); hint.hide()
	for entry in entries:
		if int(entry.slot) == slot:
			hint.text = str(entry.label) + (" · unavailable in current state" if entry.get("disabled", false) else "")
			selection.position=buttons[slot].position; selection.visible=not hide_icons and (not entry.get("submenu",false) or preview_mode()==0)
			fit_text(hint); position_text(hint,slot)
			hint.visible=text_preview_mode==1
			refresh_text()
			if changed: show_preview(entry)
			return
	if preview_mode()!=2: clear_preview()
func position_text(label: Label,slot: int) -> void:
	var anchor: Vector2=Vector2(155,155)+hooks.text if text_in_center else Vector2(155,155)+hooks[str(slot)+("hook" if hide_icons else "submenu")]
	var screen:=get_viewport().get_visible_rect().size
	var local_origin: Vector2=buttons[slot].position if label==captions[slot] else Vector2.ZERO
	var dimensions: Vector2=label.get_meta("native_bubble_dimensions",label.size)
	var signature: Array=[anchor,dimensions,stage.position,screen,local_origin,slot,hide_icons,center_align_text,text_in_center,text_preview_mode]
	if label.get_meta("radial_alignment_signature",[])==signature: return
	var center_position:=stage.position+Vector2(155,155)
	var alignment:=Bubble.alignment(slot,Vector2(center_position.x,screen.y-center_position.y),screen,dimensions,hide_icons,center_align_text or text_in_center,text_preview_mode)
	var model_offset:=Bubble.root_offset(alignment,dimensions)
	label.position=anchor+Vector2(model_offset.x,-model_offset.y)*100.0-local_origin
	label.set_meta("radial_alignment_signature",signature)
func refresh_text() -> void:
	for slot in captions:
		var label: Label=captions[slot]; label.visible=buttons[slot].visible and text_preview_mode==2
		if label.visible:
			fit_text(label); label.add_theme_color_override("font_color",Color.YELLOW if selected==slot else Color(1,1,1,0.4 if buttons[slot].disabled else 1.0)); position_text(label,slot)
func preview_mode() -> int: return submenu_preview_mode if submenu_previews and not hide_icons else 0
func refresh_previews() -> void:
	clear_preview()
	if preview_mode()==2:
		for entry in entries: build_preview(entry)
func clear_preview() -> void:
	preview_layer.hide()
	for group in preview_groups.values():
		group.layer.hide()
		for slot in group.icons:
			group.icons[slot].hide(); group.frames[slot].hide(); group.counts[slot].hide(); group.icons[slot].texture=null
			if is_instance_valid(art): art.bind(group.icons[slot],"")
func show_preview(entry: Dictionary) -> void:
	if preview_mode()==2: return
	clear_preview()
	if preview_mode()==1: build_preview(entry)
func build_preview(entry: Dictionary) -> void:
	if preview_mode()==0 or not bool(entry.get("submenu",false)) or not preview_provider.is_valid() or not is_instance_valid(art): return
	var values: Variant=preview_provider.call(int(entry.slot),request_id,menu_id)
	if not values is Array: return
	var group:=use_preview_group(int(entry.slot)); group.show()
	var anchor: Vector2=buttons[int(entry.slot)].position+Vector2(28,28)
	for index in mini(8,values.size()):
		var child: Dictionary=values[index]; var slot:=int(child.get("slot",index))
		if slot<0 or slot>7: continue
		var angle:=slot*PI/4.0; var point:=anchor+Vector2(int(sin(angle)*30.0),-int(cos(angle)*30.0)) # BuildSubMenuIcons truncates each30px component.
		var frame: TextureRect=preview_frames[slot]; var icon: TextureRect=preview_icons[slot]; var count: Label=preview_counts[slot]
		frame.position=point-Vector2(11,11); icon.position=point-Vector2(8,8); count.position=point+Vector2(1,0)
		frame.modulate.a=0.4 if entry.get("disabled",false) or child.get("disabled",false) else 1.0; icon.modulate.a=frame.modulate.a
		frame.hide(); icon.size=Vector2(22,22); icon.position=point-Vector2(11,11); icon.show(); count.text=Numbers.text(child.get("uses"),""); count.visible=not count.text.is_empty()
		var resource:=str(child.get("icon",""))
		# Native micro previews use GUI_ICON_1X1MRNG with the child icon in
		# gui_replace01; they are not full-sized icons laid over another circle.
		art.bind(icon,"gui_icon_1x1mrng" if not resource.is_empty() else "gui_ra_multisub8","texture",true,"",false,{"gui_replace01":resource} if not resource.is_empty() else {})
	preview_layer.show()
func _process(_delta: float) -> void:
	if drawer_style: return
	if menu_art_pending:
		var cohort: Dictionary=menu_art_snapshot()
		if cohort.ready:
			menu_art_pending=false;stage.show()
			publish_pointer_capture()
			var action:=queued_keyboard_action
			queued_keyboard_action=-1
			if action>=0 and is_instance_valid(key_bindings) and not key_bindings.blocked() and modal_admitted():
				dispatch_keyboard_action(action)
		elif not cohort.failures.is_empty():
			menu_art_pending=false;menu_art_failure=str(cohort.failures[0]);pending=true
			queued_keyboard_action=-1
			for button in buttons.values():button.hide()
			for arrow in arrows.values():arrow.hide()
			hint.text="Original radial art unavailable: "+menu_art_failure
			hint.position=Vector2(35,200);hint.show();stage.show()
	if active and not pending and not click_mode and not get_viewport().gui_is_dragging() and hover_menu==menu_id and hover_slot>=0 and Time.get_ticks_usec()-hover_at>submenu_delay_usec:
		var slot:=hover_slot; hover_slot=-1; choose(slot)

static func hit(point: Vector2) -> Dictionary:
	var squared := floori(point.length_squared() + 0.5)
	var slot := posmod(int(floor((PI / 2 - atan2(-point.y, point.x)) / TAU * 8 + 0.5)), 8)
	return {"slot": slot, "zone": "center" if squared <= 400 else ("cancel" if squared <= 3136 else ("select" if squared <= 22500 else ("submenu" if squared <= 90000 else "exit")))}

func clear_gui_activation_suppression() -> void:
	suppress_gui_activation=false
func on_button(point: Vector2) -> bool:
	if center.get_global_rect().has_point(point): return true
	for button in buttons.values():
		if button.visible and button._has_point(point-button.global_position): return true
	return false
func _input(event: InputEvent) -> void:
	if not active or not modal_admitted():
		return
	if event is InputEventKey:
		_menu_key_input(event)
		return
	if drawer_style:
		_drawer_input(event)
		return
	if menu_art_pending or not menu_art_failure.is_empty():
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not blocks_pointer(event.position):
		# Leave this press unhandled so it can still click-move in the world.
		emit_request({"kind": "radial-cancel", "requestId": request_id})
		reset()
		return
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if not left_mirrors_right:
			if event.pressed: back()
			else: click_mode=true
			get_viewport().set_input_as_handled(); return
		if event.pressed:
			left_gesture=true; suppress_gui_activation=false; click_mode=false; initial_gesture=false
			gesture_start=event.position; dragged=false
			# Real icon buttons retain their GUI press so power dragging works.
			# Angular gaps belong to the wheel, not the world underneath it.
			if not on_button(event.position): get_viewport().set_input_as_handled()
			return
		if left_gesture:
			left_gesture=false; click_mode=true
			if get_viewport().gui_is_dragging(): return
			# Let Godot release its pressed button, but suppress its second action
			# if the first selection synchronously replaced the submenu contents.
			suppress_gui_activation=true; call_deferred("clear_gui_activation_suppression")
			var hovered:=hit(event.position-origin)
			if hovered.zone in ["select","submenu"]: choose(int(hovered.slot))
			else: back()
			return
	if event is InputEventMouseMotion:
		if get_viewport().gui_is_dragging(): hover_slot=-1; return
		dragged = dragged or event.position.distance_to(gesture_start) > 5
		var hovered := hit(event.position - origin)
		last_motion={"position":event.position,"origin":origin,"sector":hovered,"click_mode":click_mode,"menu_id":menu_id}
		if hovered.zone in ["select", "submenu"]:
			highlight(int(hovered.slot))
			if not click_mode and hovered.zone=="submenu" and entries.any(func(entry):return int(entry.slot)==int(hovered.slot) and entry.get("submenu",false) and not entry.get("disabled",false)):
				if hover_slot!=int(hovered.slot) or hover_menu!=menu_id: hover_slot=int(hovered.slot); hover_menu=menu_id; hover_at=Time.get_ticks_usec()
			else: hover_slot=-1
		else:
			selected=-1; selection.hide(); hint.hide(); refresh_text(); hover_slot=-1
			if preview_mode()!=2: clear_preview()
	if event is InputEventMouseButton and not event.pressed and event.button_index==MOUSE_BUTTON_LEFT and blocks_pointer(event.position):
		# The original wheel accepts its angular sector between icon discs too.
		# Let real Button clicks/drag-and-drop retain their normal Godot path.
		if not on_button(event.position):
			var hovered:=hit(event.position-origin)
			if hovered.zone in ["select","submenu"]: choose(int(hovered.slot))
			elif hovered.zone=="cancel": back()
			get_viewport().set_input_as_handled()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			click_mode = false
		else:
			var hovered := hit(event.position - origin)
			if initial_gesture and not dragged:
				click_mode = true
			elif hovered.zone in ["select", "submenu"]:
				choose(int(hovered.slot))
			else:
				back()
			initial_gesture = false
		get_viewport().set_input_as_handled()

func _drawer_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index==MOUSE_BUTTON_RIGHT:
			if event.pressed:
				var inside:=blocks_pointer(event.position)
				dismiss_menu()
				if inside: get_viewport().set_input_as_handled()
			elif initial_gesture:
				initial_gesture=false
				get_viewport().set_input_as_handled()
			return
		if event.pressed and event.button_index==MOUSE_BUTTON_LEFT and not blocks_pointer(event.position):
			dismiss_menu()
		return

func _menu_key_input(event: InputEventKey) -> void:
	if not event.pressed or event.echo: return
	if event.keycode == KEY_ESCAPE and drawer_style and is_instance_valid(drawer) and drawer.back_local():
		get_viewport().set_input_as_handled()
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit: return
	if drawer_style and is_instance_valid(drawer) and drawer.editing and focus == drawer.folder_picker: return
	if is_instance_valid(key_bindings) and key_bindings.blocked(): return
	if event.keycode==KEY_ESCAPE:
		dismiss_menu()
	elif is_instance_valid(key_bindings):
		var action: int=key_bindings.action(event,KEY_ACTION_SLOTS.keys())
		if action<0: return
		if menu_art_pending and not pending: queued_keyboard_action=action
		elif menu_art_failure.is_empty(): dispatch_keyboard_action(action)
	elif menu_art_pending or not menu_art_failure.is_empty():
		return
	elif event.keycode in [KEY_BACKSPACE,KEY_0]:
		back()
	elif event.keycode>=KEY_1 and event.keycode<=KEY_8:
		choose(int(event.keycode)-KEY_1)
	else:
		return
	get_viewport().set_input_as_handled()

func dispatch_keyboard_action(action: int) -> void:
	var slot: int=KEY_ACTION_SLOTS[action]
	if slot<0: back()
	else: choose(slot)

func blocks_pointer(point: Vector2) -> bool:
	if drawer_style:
		return active and visible and modal_admitted() and is_instance_valid(drawer) and drawer.blocks_pointer(point)
	return active and modal_admitted() and point.distance_squared_to(origin) <= 155 * 155

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and active:
		emit_request({"kind": "radial-cancel", "requestId": request_id})
		reset()
func _exit_tree() -> void:
	retire_modal_owner();modal_input.close(); modal_owner_order=null; modal_owner_retire=Callable()
