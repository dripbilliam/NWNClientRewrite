extends Node
const Timing=preload("res://systems/native_data/tooltip_timing.gd")
const Preferences=preload("res://systems/native_data/tooltip_preferences.gd")
const Managed=preload("res://systems/native_tooltip_control.gd")
const StockSlider=preload("res://systems/native_option_slider.gd")
const TooltipContent=preload("res://tools/alloy/tooltip_content.gd")
const Appearance = preload("res://systems/native_data/window_appearance.gd")
const META="native_tooltip_router"
var policy:=Timing.new()
var controllers: Dictionary={}
var current: Dictionary={}
var displayed: Dictionary={}
var moved:=false
var pointer:=Vector2i(-1,-1)
var last_tick:=0
var started:=0
var captured_delay:=Preferences.DEFAULT_USEC
var closed:=false
var plain_enabled:=false
var plain_pointer_down:=false
var is_instant := false
var plain_claims: Array[Control]=[]
var plain_panel: PanelContainer
var plain_label: Label
var _alloy_ui: WeakRef
static func acquire(viewport: Viewport):
	if viewport.has_meta(META):
		var existing: Object=viewport.get_meta(META).get_ref()
		if is_instance_valid(existing) and not existing.is_queued_for_deletion(): return existing
	var router=load("res://systems/native_tooltip_router.gd").new(); viewport.add_child(router); viewport.set_meta(META,weakref(router)); return router
func _ready() -> void:
	last_tick=Time.get_ticks_usec(); started=last_tick; pointer=Vector2i(get_viewport().get_mouse_position()); policy.configure(Preferences.delay_usec)

func bind_alloy(ui: Node) -> void:
	if alloy_bound() and _alloy_ui.get_ref()==ui: return
	_reset_display()
	_alloy_ui=weakref(ui)
	ui.tree_exiting.connect(unbind_alloy.bind(ui),CONNECT_ONE_SHOT)

func unbind_alloy(ui: Node) -> void:
	if not alloy_bound() or _alloy_ui.get_ref()!=ui: return
	_reset_display()
	_alloy_ui=null
	_retire_if_unused()

func _reset_display() -> void:
	apply_events(policy.remove(policy.active),{})
	hide_displayed()
	current={}
	moved=true

func alloy_bound() -> bool:
	return _alloy_ui!=null

func active_alloy_input(party: Control) -> Dictionary:
	if closed or not alloy_bound() or not displayed.has("alloy_input"): return {}
	var ui: Node=_alloy_ui.get_ref()
	if not is_instance_valid(ui) or ui.is_queued_for_deletion() or not ui.is_ancestor_of(party): return {}
	if not is_instance_valid(displayed.control) or not is_instance_valid(displayed.controller): return {}
	var control: Control=displayed.control
	if control.is_queued_for_deletion() or not control.is_visible_in_tree() or get_viewport().gui_is_dragging(): return {}
	if displayed.get("alloy_party",false):
		if party.active_alloy_tooltip().is_empty(): return {}
	elif displayed.controller==self:
		if not plain_claims.has(control) or plain_pointer_down or control.tooltip_text.strip_edges()!=displayed.text: return {}
	elif displayed.controller.closed or not displayed.controller.controls.has(control.get_instance_id()):
		return {}
	elif control.has_method("current") and not control.current():
		return {}
	var tip: Dictionary=displayed.alloy_input.duplicate()
	if not tip.is_empty() and not tip.has("error"):
		tip.scale=absf(control.get_global_transform_with_canvas().get_scale().x)
	return tip

func register_controller(controller) -> void: controllers[controller.get_instance_id()]=weakref(controller)
func register_control(controller,control: Control) -> bool:
	if not is_instance_valid(control): return false
	if control.has_meta("native_tooltip_controller"):
		var previous: Object=control.get_meta("native_tooltip_controller").get_ref()
		if previous==controller and controller.controls.has(control.get_instance_id()): return true
		if is_instance_valid(previous): unregister_control(previous,control)
	if control.get_script()==null: control.set_script(Managed)
	elif control.get_script()!=Managed and not control.has_method("native_tooltip_content"): return false
	control.set_meta("native_tooltip_managed",true); control.set_meta("native_tooltip_controller",weakref(controller))
	var identifier:=control.get_instance_id(); var reference: WeakRef=weakref(controller)
	controller.controls[identifier]=weakref(control)
	control.tree_exiting.connect(func():
		var owner: Object=reference.get_ref()
		if is_instance_valid(owner): owner.call_deferred("prune_control",identifier))
	return true
func unregister_control(controller,control: Control) -> void:
	if not is_instance_valid(control) or not control.has_meta("native_tooltip_controller") or control.get_meta("native_tooltip_controller").get_ref()!=controller: return
	if current.get("control")==control:
		apply_events(policy.remove(owner_id(current)),{}); current={}
	if displayed.get("control")==control:
		apply_events(policy.remove(owner_id(displayed)),{}); hide_displayed()
	if controller.target!=null and controller.target.get_ref()==control: controller.clear_observation()
	controller.controls.erase(control.get_instance_id()); control.remove_meta("native_tooltip_controller"); control.remove_meta("native_tooltip_managed")
func enable_plain_tooltips() -> void:
	plain_enabled=true

func resolve() -> Dictionary:
	var control: Control=get_viewport().gui_get_hovered_control()
	var fallback_path:=plain_enabled
	var claims: Array[Control]=[]
	var managed: Dictionary={}
	var plain_owner: Control
	while is_instance_valid(control):
		if control.has_meta("native_tooltip_controller"):
			if managed.is_empty():
				var controller: Object=control.get_meta("native_tooltip_controller").get_ref()
				if is_instance_valid(controller) and not controller.closed:
					managed=controller.content(control)
		elif fallback_path:
			var script: Script=control.get_script()
			var text:=control.tooltip_text.strip_edges()
			var cell_tooltip:=control is Tree or control is ItemList or control is TabBar
			var plain: bool=not cell_tooltip and (script==null or script==Managed or script==StockSlider)
			if plain:
				if not text.is_empty():
					if not is_instance_valid(plain_owner): plain_owner=control
					claims.append(control)
			elif not text.is_empty() or cell_tooltip or control.has_method("_get_tooltip") or control.has_method("_make_custom_tooltip"):
				# Leave custom and native per-cell tooltip owners on their own presentation path.
				claims.clear()
				plain_owner=null
				fallback_path=false
		if fallback_path and (control.get_mouse_filter_with_override()==Control.MOUSE_FILTER_STOP or control.top_level):
			fallback_path=false
		if not fallback_path and not managed.is_empty(): break
		control=control.get_parent() as Control
	if plain_enabled: set_plain_claims(claims)
	if not managed.is_empty(): return managed
	if not is_instance_valid(plain_owner) or plain_pointer_down: return {}
	var text:=plain_owner.tooltip_text.strip_edges()
	var id:=plain_owner.get_instance_id()
	return {"controller":self,"control":plain_owner,"owner":id,"identity":[id,text],"text":text}

func set_plain_claims(controls: Array[Control]) -> void:
	if controls==plain_claims: return
	for control in plain_claims:
		if is_instance_valid(control) and not controls.has(control) and not control.has_meta("native_tooltip_controller"):
			control.remove_meta("native_tooltip_managed")
	for control in controls:
		if control.get_script()==null: control.set_script(Managed)
		control.set_meta("native_tooltip_managed",true)
	plain_claims=controls

func show_content(info: Dictionary, point: Vector2) -> void:
	if alloy_bound(): return
	var control: Control=info.control
	if not is_instance_valid(control) or not control.is_visible_in_tree(): return
	if not is_instance_valid(plain_panel):
		var layer:=CanvasLayer.new()
		layer.layer=99
		add_child(layer)
		plain_panel=PanelContainer.new()
		plain_panel.mouse_filter=Control.MOUSE_FILTER_IGNORE
		layer.add_child(plain_panel)
		plain_label=Label.new()
		plain_label.mouse_filter=Control.MOUSE_FILTER_IGNORE
		plain_label.theme_type_variation=&"TooltipLabel"
		plain_panel.add_child(plain_label)
	plain_panel.add_theme_stylebox_override("panel",control.get_theme_stylebox("panel","TooltipPanel"))
	plain_label.add_theme_font_override("font",control.get_theme_font("font","TooltipLabel"))
	plain_label.add_theme_font_size_override("font_size",control.get_theme_font_size("font_size","TooltipLabel"))
	plain_label.add_theme_color_override("font_color",control.get_theme_color("font_color","TooltipLabel"))
	plain_label.auto_translate_mode=control.tooltip_auto_translate_mode
	plain_label.text=info.text
	var area:=get_viewport().get_visible_rect()
	var offset: Vector2=ProjectSettings.get_setting("display/mouse_cursor/tooltip_position_offset",Vector2(10,10))
	var extent:=plain_panel.get_combined_minimum_size()
	var start:=point+offset
	if start.x+extent.x>area.end.x: start.x=point.x-offset.x-extent.x
	if start.y+extent.y>area.end.y: start.y=point.y-offset.y-extent.y
	plain_panel.position=start.clamp(area.position,(area.end-extent).max(area.position))
	plain_panel.size=extent
	plain_panel.show()

func hide_bubble() -> void:
	if is_instance_valid(plain_panel): plain_panel.hide()

func owner_id(info: Dictionary) -> int: return int(info.get("owner",0))
func apply_events(event: Dictionary,info: Dictionary) -> void:
	if int(event.finish)!=0: hide_displayed()
	if event.reset: started=Time.get_ticks_usec(); captured_delay=policy.delay
	if int(event.trigger)!=0 and not info.is_empty():
		displayed=info
		if alloy_bound() or displayed.get("alloy_party",false):
			displayed.point=Vector2(policy.point)
			if alloy_bound(): displayed.alloy_input=TooltipContent.admit(displayed)
		else: info.controller.show_content(info,Vector2(policy.point))
func hide_displayed() -> void:
	if not displayed.has("alloy_input") and not displayed.get("alloy_party",false) and is_instance_valid(displayed.get("controller")):
		displayed.controller.hide_bubble()
	displayed={}
func cancel_controller(controller) -> void:
	if current.get("controller")==controller:
		apply_events(policy.remove(owner_id(current)),{}); current={}
	if displayed.get("controller")==controller: hide_displayed()
	controller.clear_observation()
func remove_controller(controller) -> void:
	cancel_controller(controller); controllers.erase(controller.get_instance_id())
	for reference in controller.controls.values():
		var control: Object=reference.get_ref()
		if is_instance_valid(control) and control.has_meta("native_tooltip_controller") and control.get_meta("native_tooltip_controller").get_ref()==controller:
			control.remove_meta("native_tooltip_controller"); control.remove_meta("native_tooltip_managed")
	controller.controls.clear()
	_retire_if_unused()
func _retire_if_unused() -> void:
	if controllers.is_empty() and not plain_enabled and not alloy_bound():
		closed=true; hide_displayed()
		if get_viewport().has_meta(META) and get_viewport().get_meta(META).get_ref()==self: get_viewport().remove_meta(META)
		queue_free()
func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		# CGuiMan saves the integer coordinates supplied by HandleMouseMove.
		# Sampling a later transformed cursor can drift a pixel at scaled edges.
		pointer=Vector2i(event.position); moved=true
		plain_pointer_down=event.button_mask!=0
	elif plain_enabled and event is InputEventMouseButton:
		plain_pointer_down=event.button_mask!=0
		if event.pressed and current.get("controller")==self:
			apply_events(policy.remove(owner_id(current)),{})
			hide_displayed()
			current={}
func note_entry() -> void: moved=true
func _process(_delta: float) -> void:
	if closed: return
	var now:=Time.get_ticks_usec(); var delta:=now-last_tick; last_tick=now
	var next:=resolve(); var id:=owner_id(next)
	var delay := Preferences.delay_usec
	if get_tree().has_meta(Appearance.META):
		var window_delay := Appearance.tool_delay(next.get("control"))
		if window_delay >= 0:
			delay = maxi(1, window_delay * 1000)
	if policy.saved != delay:
		policy.configure(delay)
		if is_instant:
			policy.delay = 1
	# Repository882000 removes the current tooltip when the hovered item or
	# its dirty presentation changes, while retaining the repository hit owner.
	if not current.is_empty() and owner_id(current)==id and current.get("identity")!=next.get("identity"):
		apply_events(policy.remove(id),{})
	if moved or owner_id(current)!=id:
		apply_events(policy.motion(id,pointer),next); moved=false
	current=next
	if get_viewport().gui_is_dragging():
		apply_events(policy.remove(id),{}); hide_displayed(); return
	apply_events(policy.advance(delta,id,true,int(next.get("flags",0))),next)
	for reference in controllers.values():
		var controller: Object=reference.get_ref()
		if not is_instance_valid(controller): continue
		if next.get("controller")==controller:
			controller.observe(next,float(maxi(0,now-started))/1000000.0,captured_delay)
		else: controller.clear_observation()
func instant_mode(enabled: bool) -> void:
	is_instant = enabled
	var info:=resolve(); apply_events(policy.instant(enabled,not displayed.is_empty(),owner_id(info),true,int(info.get("flags",0))),info)
func trigger_tooltip() -> void:
	var info:=resolve(); apply_events(policy.trigger(not displayed.is_empty(),owner_id(info),true,int(info.get("flags",0))),info)

func _exit_tree() -> void:
	set_plain_claims([])
