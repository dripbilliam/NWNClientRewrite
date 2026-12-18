extends Node
# Original programmatic in-game chat dialog, over received reply ownership.
const Assets=preload("res://systems/native_data/asset_service.gd")
const Plan=preload("res://systems/native_data/conversation_layout.gd")
const DialogFont=preload("res://systems/native_data/large_dialog_font.gd")
const Text=preload("res://systems/server_text.gd")
const Bar=preload("res://systems/native_scrollbar.gd")
const ViewportFit=preload("res://systems/native_data/conversation_viewport.gd")
const Appearance = preload("res://systems/native_data/window_appearance.gd")
const FALLBACK_PORTRAIT:="po_hu_m_99_m"
var ui
var view
var frame
var assets
var models: Dictionary={}
var jobs: Dictionary={}
var definition: Dictionary={}
var requested:=false
var layout_ready:=false
var closed:=false
var failure:=""
var stage: Control
var background: TextureRect
var portrait: TextureRect
var name_label: RichTextLabel
var entry_scroll: ScrollContainer
var reply_scroll: ScrollContainer
var entry_bar
var reply_bar
var entry_bar_host: Control
var reply_bar_host: Control
var background_key:=""
var metrics: Array=[]
var speaker_signature: Array=[]
var geometry: Dictionary={}
var flow_count:=0
var reply_metrics_dirty:=true
var canvas_space: Dictionary={}
var portrait_key:=""
var fallback_portrait_preload:=StyleBoxTexture.new()
var rendered_serial:=-1
var dialog_font:=Plan.FONT
var dialog_font_pinned:=false
var text_shadow_enabled:=false
var text_shadow_thickness := 1
var design: Dictionary = {}
var window_design: Dictionary = {}
var designed_background: Panel
var open_transition: Tween
var design_gutter := 20.0
var pre_anchor_position: Variant

func set_dialogue_enhancements(values: Dictionary) -> void:
	var normalized := Appearance.clean(values)
	var next: Dictionary = normalized.dialogue if normalized.enabled else {}
	var window_next: Dictionary = normalized.windows if normalized.enabled else {}
	if next == design and window_next == window_design:
		return
	var was_anchored := int(design.get("placement", 0)) != 0
	var will_anchor := int(next.get("placement", 0)) != 0
	if is_instance_valid(view) and not view.custom_panel_active():
		if not was_anchored and will_anchor and pre_anchor_position == null:
			pre_anchor_position = view.manual_window_position()
		elif was_anchored and not will_anchor and pre_anchor_position is Vector2:
			if view.stock_window_position:
				view._manual_window_position = pre_anchor_position
			else:
				view.position = pre_anchor_position
				pre_anchor_position = null
	design = next
	window_design = window_next
	if not layout_ready or closed:
		return
	_configure_design_layout()
	apply_text_shadows()
	for index in view.replies.get_child_count():
		style_reply(index)
	_measure_number_gutter()
	speaker_signature.clear()
	reply_metrics_dirty = true
	metrics.clear()
	geometry.clear()
	_stop_open_transition()

func _configure_design_layout() -> void:
	var enhanced := not design.is_empty()
	for scroller in [entry_scroll, reply_scroll]:
		scroller.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS if enhanced else ScrollContainer.SCROLL_MODE_SHOW_NEVER
	view.replies.add_theme_constant_override("separation", int(design.get("reply_gap", 0)))
	view.set_meta(Appearance.DELAY_META, int(window_design.get("tooltip_delay", -1)))
	background.visible = not enhanced and background.texture != null
	if enhanced:
		if not is_instance_valid(designed_background):
			designed_background = Panel.new()
			designed_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
			stage.add_child(designed_background)
			stage.move_child(designed_background, 0)
		designed_background.add_theme_stylebox_override("panel", Appearance.panel_box(window_design, 0.0))
		designed_background.show()
		entry_bar_host.hide()
		reply_bar_host.hide()
	elif is_instance_valid(designed_background):
		designed_background.hide()

func _stop_open_transition() -> void:
	if is_instance_valid(open_transition):
		open_transition.kill()
	if is_instance_valid(stage):
		stage.modulate.a = 1.0

func _on_visibility() -> void:
	_stop_open_transition()
	if not closed and view.opened and not view.custom_panel_active() and view.is_visible_in_tree() and design.get("transition", false):
		stage.modulate.a = 0.0
		open_transition = stage.create_tween()
		open_transition.tween_property(stage, "modulate:a", 1.0, 0.15)

func _design_position() -> void:
	if canvas_space.is_empty() or view.stock_window_position or view.custom_panel_active():
		return
	var mode := int(design.get("placement", 0)) if not view._stock_window_drag_locked and not view.dragging else 0
	var next := ViewportFit.placement(canvas_space, view.size, mode, view.position)
	if next != view.position:
		view.position = next

func _design_font(label: Control, resource: String) -> void:
	var face := Appearance.font(int(window_design.get("font", 0)))
	if face == null:
		if not label.has_meta("conversation_custom_font"):
			return
		label.remove_meta("conversation_custom_font")
		frame.fonts.bind(label, resource)
		return
	if label.get_meta("conversation_custom_font", -1) == int(window_design.font):
		return
	frame.fonts.unbind(label)
	frame.fonts.restore_bitmap_style(label)
	label.set_meta("conversation_custom_font", int(window_design.font))
	var keys := ["normal_font", "bold_font", "italics_font", "bold_italics_font", "mono_font"] if label is RichTextLabel else ["font"]
	for key in keys:
		label.add_theme_font_override(key, face)

func configure(owner,catalog,cache_path: String) -> void:
	ui=owner; view=ui.conversation; view.native_skin=self; frame=ui.inventory.frame_skin
	view.modal_order=ui.modal_order
	assets=Assets.new(); add_child(assets); assets.configure(catalog); assets.cache_directory=cache_path; assets.maximum_workers=2; assets.completed.connect(prepared)
	view.rendered.connect(changed); frame.art.loaded.connect(art_loaded); frame.fonts.loaded.connect(font_loaded)
	# These installed models and fonts do not depend on a received dialogue.
	requested=true
	for name in Plan.RESOURCES:
		var id: int=assets.request(name,2002,"actor-model" if name in ["scrollbar_simple","pnl_dialog"] else "mdl-original")
		if id<0: failure=name+": "+str(assets.failure); break
		jobs[id]=name
	if frame.fonts.has_method("request"):
		frame.fonts.request(Plan.FONT); frame.fonts.request("fnt_galahad14")
		if is_instance_valid(ui.get("popup_options")): frame.fonts.request(DialogFont.font_name(true))
	# Warm the installed fallback without creating a control outside the dialogue.
	frame.art.bind(fallback_portrait_preload,frame.art.portrait_resource(FALLBACK_PORTRAIT))
func _process(_delta: float) -> void:
	if closed: return
	if not view.opened or view.custom_panel_active(): return
	if not failure.is_empty():
		if not view.visible: view.present_if_ready()
		return
	if not layout_ready:
		if not view.visible: view.present_if_ready()
		return
	refresh_speaker()
	if pre_anchor_position is Vector2 and not view.stock_window_position and int(design.get("placement", 0)) == 0:
		# A taller stock-slot frame can clamp the latent manual position on
		# release. Restore its anchor before measuring ordinary-mode height.
		view.position = pre_anchor_position
		pre_anchor_position = null
	canvas_space=viewport_space()
	if not canvas_space.is_empty() and view.scale!=Vector2.ONE*float(canvas_space.scale):view.scale=Vector2.ONE*float(canvas_space.scale)
	if sync_text_widths():reply_metrics_dirty=true
	if reply_metrics_dirty:
		reply_metrics_dirty=false
		for index in view.replies.get_child_count():refresh_reply_height(index,view.serial)
	var clearance := ViewportFit.clearance(canvas_space, view.position)
	if not design.is_empty() and not canvas_space.is_empty():
		clearance = float(canvas_space.bounds.size.y) / float(canvas_space.scale)
	var measured: Array=[view.body.get_content_height(),view.replies.get_combined_minimum_size().y,clearance,canvas_space]
	if metrics.is_empty() or absf(float(measured[0])-float(metrics[0]))>0.1 or absf(float(measured[1])-float(metrics[1]))>0.1 or absf(float(measured[2])-float(metrics[2]))>0.1 or measured[3]!=metrics[3]:
		metrics=measured; reflow(float(measured[0]),float(measured[1]),float(measured[2]))
	_design_position()
	if not view.visible: view.present_if_ready()
func prepared(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var name: String=jobs[id]; jobs.erase(id)
	if not str(result.get("error","")).is_empty(): failure=name+": "+str(result.error); view.present_if_ready(); return
	models[name]=result.value
	if not jobs.is_empty() or not failure.is_empty(): return
	definition=Plan.parse(models)
	if not str(definition.error).is_empty(): failure=str(definition.error); view.present_if_ready(); return
	activate()
	view.present_if_ready()
func control(parent: Control) -> Control:
	var value:=Control.new(); parent.add_child(value); value.mouse_filter=Control.MOUSE_FILTER_IGNORE; return value
func scroll(parent: Control) -> ScrollContainer:
	# DISABLED propagates the child's previous minimum width, so a smaller
	# viewport cannot reach sync_text_widths() to rewrap its text. Keep the rail
	# hidden while letting our measured viewport width own the child minimum.
	var value:=ScrollContainer.new(); parent.add_child(value); value.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_NEVER; value.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_NEVER; return value
func activate() -> void:
	layout_ready=true; view.window_column.hide(); view.add_theme_stylebox_override("panel",StyleBoxEmpty.new())
	if not view.custom_panel_active():
		view.custom_minimum_size=Vector2(360,258); view.size=view.custom_minimum_size
	stage=control(view); stage.clip_contents=true
	if view.custom_panel_active():
		stage.hide()
	background=TextureRect.new(); stage.add_child(background); background.expand_mode=TextureRect.EXPAND_IGNORE_SIZE; background.stretch_mode=TextureRect.STRETCH_SCALE; background.mouse_filter=Control.MOUSE_FILTER_IGNORE
	portrait=TextureRect.new(); stage.add_child(portrait); portrait.expand_mode=TextureRect.EXPAND_IGNORE_SIZE; portrait.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED; portrait.mouse_filter=Control.MOUSE_FILTER_IGNORE
	name_label=RichTextLabel.new(); stage.add_child(name_label); Text.style(name_label); name_label.mouse_filter=Control.MOUSE_FILTER_STOP; name_label.gui_input.connect(view._title_input); frame.font_style(name_label,{"AurString_Font":"fnt_galahad14","AurString_ColorR":0.4,"AurString_ColorG":0.7,"AurString_ColorB":1.0})
	entry_scroll=scroll(stage); view.body.reparent(entry_scroll,false); view.body.custom_minimum_size=Vector2(261,0); view.body.size_flags_horizontal=Control.SIZE_EXPAND_FILL; view.body.fit_content=true; view.body.scroll_active=false; view.body.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART; frame.font_style(view.body,{"AurString_Font":Plan.FONT})
	view.body.set_meta("native_text_color",Color.WHITE); Text.set_text(view.body,view.entry_rich)
	reply_scroll=scroll(stage); view.replies.reparent(reply_scroll,false); view.replies.custom_minimum_size=Vector2(331,0); view.replies.add_theme_constant_override("separation",0)
	entry_bar_host=control(stage); reply_bar_host=control(stage)
	view.visibility_changed.connect(_on_visibility)
	if not design.is_empty():
		_configure_design_layout()
	apply_text_shadows()
	changed("dialog-replies")
func changed(kind: String) -> void:
	if closed or not layout_ready or view.custom_panel_active(): return
	if view.opened and not dialog_font_pinned:
		dialog_font_pinned=true
		var options=ui.get("popup_options")
		if is_instance_valid(options):
			dialog_font=DialogFont.font_name(bool(options.values.get(DialogFont.KEY,DialogFont.DEFAULT)))
			frame.fonts.bind(view.body,dialog_font)
			view.body.remove_meta("conversation_custom_font")
			style_text_shadow(view.body)
	if kind in ["dialog-entry","dialog-replies","dialog-selected"]:
		for index in view.replies.get_child_count(): style_reply(index)
		_measure_number_gutter()
		geometry.clear(); background_key=""
		metrics.clear(); reply_metrics_dirty=true
	rendered_serial=view.serial
	refresh_speaker()
	view.present_if_ready()
func set_text_shadow(enabled: bool, thickness: int) -> void:
	if text_shadow_enabled == enabled and text_shadow_thickness == thickness: return
	text_shadow_enabled = enabled
	text_shadow_thickness = thickness
	apply_text_shadows()

func style_text_shadow(label: Control) -> void:
	frame.fonts.style_text_shadow(label, text_shadow_enabled, text_shadow_thickness)
	_design_font(label, "fnt_galahad14" if label == name_label else dialog_font)
	if not design.is_empty():
		if not label.has_meta("conversation_outline"):
			label.set_meta("conversation_outline", [label.has_theme_constant_override("outline_size"), label.get_theme_constant("outline_size")])
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", int(design.outline))
	elif label.has_meta("conversation_outline"):
		var saved: Array = label.get_meta("conversation_outline")
		if saved[0]:
			label.add_theme_constant_override("outline_size", int(saved[1]))
		else:
			label.remove_theme_constant_override("outline_size")
		label.remove_meta("conversation_outline")

func apply_text_shadows() -> void:
	if not layout_ready: return
	style_text_shadow(name_label)
	style_text_shadow(view.body)
	for button in view.replies.get_children():
		if button.get_child_count()>0: style_text_shadow(button.get_child(0))
		if button.has_meta("native_dialog_number"): style_text_shadow(button.get_meta("native_dialog_number"))

func font_loaded(name: String) -> void:
	if name in [dialog_font,"fnt_galahad14"]:
		apply_text_shadows()
		_measure_number_gutter()
		metrics.clear();reply_metrics_dirty=true
		if view.opened and not view.visible: view.call_deferred("present_if_ready")
func style_reply(index: int) -> void:
	var button: Button=view.replies.get_child(index); var label: RichTextLabel=button.get_child(0)
	if button.has_meta("native_dialog_number"):
		var existing_number: Label = button.get_meta("native_dialog_number")
		existing_number.visible = design.get("numbers", true)
		paint_reply(index,view.serial,button.is_hovered(),existing_number); return
	for connection in label.resized.get_connections(): label.resized.disconnect(connection.callable)
	button.custom_minimum_size=Vector2(331,0); button.focus_mode=Control.FOCUS_NONE
	for state in ["normal","hover","pressed","disabled","focus"]: button.add_theme_stylebox_override(state,StyleBoxEmpty.new())
	label.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT); label.position=Vector2(20,0); label.custom_minimum_size=Vector2(311,0); label.size=Vector2(311,0); label.size_flags_horizontal=0; label.fit_content=true; label.scroll_active=false;label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART; frame.font_style(label,{"AurString_Font":dialog_font,"AurString_ColorR":0.4,"AurString_ColorG":0.7,"AurString_ColorB":1.0})
	var number:=Label.new(); button.add_child(number); number.position=Vector2.ZERO; number.size=Vector2(16,20); number.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT; number.vertical_alignment=VERTICAL_ALIGNMENT_TOP; number.mouse_filter=Control.MOUSE_FILTER_IGNORE; number.text=str(index+1)+"."; frame.font_style(number,{"AurString_Font":dialog_font,"AurString_ColorR":0.4,"AurString_ColorG":0.7,"AurString_ColorB":1.0})
	button.set_meta("native_dialog_number",number)
	number.visible = design.get("numbers", true)
	style_text_shadow(label)
	style_text_shadow(number)
	var bound: int=view.serial
	label.resized.connect(func():if not closed and view.serial==bound and is_instance_valid(button):reply_metrics_dirty=true)
	label.minimum_size_changed.connect(func():if not closed and view.serial==bound and is_instance_valid(button):reply_metrics_dirty=true)
	button.mouse_entered.connect(func():paint_reply(index,bound,true,number))
	button.mouse_exited.connect(func():paint_reply(index,bound,false,number))
	paint_reply(index,bound,false,number)
func _measure_number_gutter() -> void:
	design_gutter = float(design.get("gutter", 20))
	if design.is_empty() or not design.get("numbers", true) or view.replies.get_child_count() == 0:
		return
	var last: Node = view.replies.get_child(view.replies.get_child_count() - 1)
	var number: Label = last.get_meta("native_dialog_number", null)
	if is_instance_valid(number):
		var face := number.get_theme_font("font")
		var font_size := number.get_theme_font_size("font_size")
		design_gutter = maxf(design_gutter, ceilf(face.get_string_size(number.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x) + 6.0)

func viewport_space() -> Dictionary:
	var parent=view.get_parent()
	var canvas: Transform2D=parent.get_global_transform_with_canvas() if parent is CanvasItem else Transform2D.IDENTITY
	var minimum:=Vector2(maxf(ViewportFit.NATIVE_MINIMUM.x,view.custom_minimum_size.x),ViewportFit.NATIVE_MINIMUM.y)
	if not design.is_empty():
		minimum = Vector2(design.width, minf(float(design.height), 280.0))
	return ViewportFit.space(view.get_viewport_rect(),canvas,minimum)
func sync_text_widths() -> bool:
	var changed_width:=false
	var entry_width: float=maxf(1,entry_scroll.size.x) if not geometry.is_empty() else 261.0
	if not design.is_empty() and not geometry.is_empty():
		entry_width = maxf(1.0, entry_width - entry_scroll.get_v_scroll_bar().get_combined_minimum_size().x)
	if view.body.custom_minimum_size.x!=entry_width:
		view.body.custom_minimum_size=Vector2(entry_width,0);view.body.size.x=entry_width;changed_width=true
	var reply_width := reply_scroll.size.x if not geometry.is_empty() else 331.0
	if not design.is_empty() and not geometry.is_empty():
		reply_width = maxf(1.0, reply_width - reply_scroll.get_v_scroll_bar().get_combined_minimum_size().x)
	var widths := ViewportFit.reply_width(reply_width, design_gutter, bool(design.get("numbers", true)))
	if view.replies.custom_minimum_size.x!=float(widths.total):view.replies.custom_minimum_size.x=float(widths.total);changed_width=true
	for button in view.replies.get_children():
		if not button is Button or button.get_child_count()==0:continue
		var label: RichTextLabel=button.get_child(0)
		if button.custom_minimum_size.x!=float(widths.total):button.custom_minimum_size.x=float(widths.total);changed_width=true
		if label.custom_minimum_size.x!=float(widths.text):
			label.custom_minimum_size=Vector2(float(widths.text),0);label.size.x=float(widths.text);changed_width=true
		label.position=Vector2(float(widths.indent),0)
		if button.has_meta("native_dialog_number"):
			var number: Label=button.get_meta("native_dialog_number");number.size.x=float(widths.number)
	return changed_width
func refresh_reply_height(index: int,bound: int) -> void:
	if closed or view.serial!=bound or index>=view.replies.get_child_count():return
	var button: Button=view.replies.get_child(index)
	if button.get_child_count()==0:return
	var label: RichTextLabel=button.get_child(0)
	var height:=maxf(1,label.get_content_height())
	if button.custom_minimum_size.y!=height:button.custom_minimum_size.y=height
func paint_reply(index: int,bound: int,hover: bool,number: Label) -> void:
	if closed or view.serial!=bound or index>=view.rows.size() or not is_instance_valid(number): return
	var button: Button=view.replies.get_child(index); var label: RichTextLabel=button.get_child(0); var row: Dictionary=view.rows[index]
	var reply_color := Plan.COLOR
	if int(window_design.get("palette", 0)) != 0:
		reply_color = Appearance.PALETTES[int(window_design.palette)][3]
	var color: Color=Color.WHITE if hover and not button.disabled or row.get("selected",false) else reply_color
	label.set_meta("native_text_color",color); number.add_theme_color_override("font_color",color); Text.set_text(label,row.get("rich",{}));refresh_reply_height(index,bound);reply_metrics_dirty=true;label.modulate.a=1.0 if row.get("available",true) else 0.5
func refresh_speaker() -> void:
	if not layout_ready: return
	var object: Dictionary=ui.text.objects.get(view.speaker_id,{}); var name: String=ui.text.name(null,view.speaker_id); var resource: String=ui.desktop.rules.portrait(object,3) if not object.is_empty() else ""
	if name.is_empty(): name=ui.text.raw({"strRef":0x1445})
	if resource.is_empty(): resource=FALLBACK_PORTRAIT
	var signature: Array=[view.speaker_id,name,resource]
	if speaker_signature==signature: return
	speaker_signature=signature
	if int(window_design.get("palette", 0)) != 0:
		name_label.set_meta("native_text_color", Appearance.PALETTES[int(window_design.palette)][3])
	else:
		name_label.set_meta("native_text_color", Plan.COLOR)
	Text.set_text(name_label,ui.text.rich({"text":name},view.speaker_id))
	portrait.hide()
	if int(design.get("portrait", 0)) == 2:
		portrait_key = ""
		frame.art.unbind(portrait)
		return
	frame.art.bind_portrait(portrait,resource)
	portrait_key=frame.art.portrait_resource(resource).to_lower() if frame.art.has_method("portrait_resource") else resource.to_lower()
	sync_portrait()
func sync_portrait() -> void:
	if not is_instance_valid(portrait) or portrait_key.is_empty(): return
	var current: Texture2D=frame.art.textures.get(portrait_key)
	var correct: bool=current!=null and portrait.texture is AtlasTexture and portrait.texture.atlas==current
	portrait.visible=correct and int(design.get("portrait", 0)) != 2
	var art_failures: Variant=frame.art.get("failed")
	name_label.tooltip_text="Original speaker portrait unavailable: "+portrait_key if art_failures is Dictionary and art_failures.has(portrait_key) else ""
func reflow(entry_height: float,reply_height: float,clearance: float) -> void:
	if not design.is_empty():
		var result := ViewportFit.enhanced_layout(design, entry_height, reply_height, clearance)
		geometry = result
		flow_count += 1
		view.custom_minimum_size = result.size
		view.size = result.size
		stage.size = result.size
		designed_background.size = result.size
		for pair in [[name_label, result.name], [portrait, result.portrait], [entry_scroll, result.entry], [reply_scroll, result.replies]]:
			pair[0].position = pair[1].position
			pair[0].size = pair[1].size
		if sync_text_widths():
			reply_metrics_dirty = true
		_design_position()
		view.present_if_ready()
		return
	var result:=Plan.layout(models,definition,Plan.flow(entry_height,reply_height,clearance))
	if not str(result.get("error","")).is_empty(): failure=str(result.error); view.present_if_ready(); return
	geometry=result; flow_count+=1; view.custom_minimum_size=result.size; view.size=result.size; stage.size=result.size
	name_label.position=result.name.position; name_label.size=result.name.size; portrait.position=result.portrait.position; portrait.size=result.portrait.size
	entry_scroll.position=result.entry.position; entry_scroll.size=result.entry.size; reply_scroll.position=result.replies.position; reply_scroll.size=result.replies.size
	if sync_text_widths():reply_metrics_dirty=true
	# The original attaches scrollbars only for overflowing content. In
	# particular, entry-before-replies must never resize a hidden reply rail
	# to the short empty-list span, which is smaller than the model supports.
	if result.flow.entry_scroll:
		if not is_instance_valid(entry_bar):
			entry_bar=Bar.new(); entry_bar_host.add_child(entry_bar); entry_bar.configure(frame,models,result.entry_bar,entry_scroll,14)
		else: entry_bar.relayout(result.entry_bar)
	if result.flow.reply_scroll:
		if not is_instance_valid(reply_bar):
			reply_bar=Bar.new(); reply_bar_host.add_child(reply_bar); reply_bar.configure(frame,models,result.reply_bar,reply_scroll,14)
		else: reply_bar.relayout(result.reply_bar)
	entry_bar_host.visible=bool(result.flow.entry_scroll); reply_bar_host.visible=bool(result.flow.reply_scroll)
	background_key=frame.art.request_model("pnl_dialog","",{},0,"",result.flow.poses); background.position=result.background.position; background.size=result.background.size
	background.visible=frame.art.textures.has(background_key)
	if background.visible: background.texture=frame.art.textures[background_key]
	canvas_space=viewport_space()
	if not canvas_space.is_empty():
		if view.scale!=Vector2.ONE*float(canvas_space.scale):view.scale=Vector2.ONE*float(canvas_space.scale)
		if not view.stock_window_position:
			view.position=ViewportFit.clamp_position(canvas_space,view.position,view.size)
	view.present_if_ready()
func art_loaded(key: String,texture: Texture2D,_bounds: Dictionary) -> void:
	if closed: return
	if design.is_empty() and layout_ready and key==background_key:
		background.texture=texture; background.show()
	if key==portrait_key: call_deferred("sync_portrait")
	if view.opened and not view.visible: view.call_deferred("present_if_ready")
func art_failure() -> String:
	if not failure.is_empty(): return failure
	if not design.is_empty() and int(window_design.get("font", 0)) != 0: return ""
	var fonts_failed: Variant=frame.fonts.get("failed")
	if fonts_failed is Dictionary:
		for name in [dialog_font,"fnt_galahad14"]:
			if fonts_failed.has(name): return "Original conversation font could not be prepared: "+name
	if not design.is_empty(): return ""
	var art_failures: Variant=frame.art.get("failed")
	if art_failures is Dictionary and not background_key.is_empty() and art_failures.has(background_key): return "Original conversation artwork could not be prepared: "+background_key
	for bar in [entry_bar,reply_bar]:
		if is_instance_valid(bar) and not bar.failure.is_empty(): return "Original conversation scrollbar could not be prepared: "+bar.failure
	return ""
func display_ready() -> bool:
	if closed or not failure.is_empty() or not layout_ready or rendered_serial!=view.serial or geometry.is_empty(): return false
	var font_map: Variant=frame.fonts.get("fonts")
	if int(window_design.get("font", 0)) == 0 and font_map is Dictionary:
		for name in [dialog_font,"fnt_galahad14"]:
			if not font_map.has(name): return false
	if not design.is_empty(): return is_instance_valid(designed_background)
	if background_key.is_empty(): return false
	if not frame.art.textures.has(background_key) or background.texture!=frame.art.textures[background_key]: return false
	var shared_owner: Variant=frame.art.get("ui_assets")
	if shared_owner!=null:
		if shared_owner.lookup("model",background_key).is_empty(): return false
	for bar in [entry_bar,reply_bar]:
		if is_instance_valid(bar) and not bar.art_ready: return false
	return true
func snapshot() -> Dictionary:
	return {"ready":layout_ready,"failure":failure,"pending":jobs.size(),"reflows":flow_count,"speaker":view.speaker_id,"native_only":true,"canvas_space":canvas_space.duplicate(true),"full_conversation_parity":false}
func close() -> void:
	if closed: return
	closed=true; jobs.clear(); models.clear()
	_stop_open_transition()
	for bar in [entry_bar,reply_bar]:
		if is_instance_valid(bar): bar.close()
	if is_instance_valid(frame) and is_instance_valid(frame.art) and frame.art.loaded.is_connected(art_loaded): frame.art.loaded.disconnect(art_loaded)
	if is_instance_valid(frame) and is_instance_valid(frame.fonts) and frame.fonts.loaded.is_connected(font_loaded): frame.fonts.loaded.disconnect(font_loaded)
	if is_instance_valid(assets): assets.close()
func _exit_tree() -> void: close()
