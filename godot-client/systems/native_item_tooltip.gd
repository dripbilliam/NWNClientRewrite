extends Node
# Shared source bubble for a painter's original controls. One viewport router
# owns the timing/hit policy across painters; no per-item workers or rendering.
const Plate=preload("res://systems/native_nameplate.gd")
const Source=preload("res://systems/native_nameplate_resources.gd")
const Data=preload("res://systems/native_data/item_tooltip.gd")
const Preferences=preload("res://systems/native_data/tooltip_preferences.gd")
const Router=preload("res://systems/native_tooltip_router.gd")
const Rich=preload("res://systems/native_data/rich_text.gd")
const Text = preload("res://systems/server_text.gd")
var source
var plate
var layer
var router
var frame
var catalog
var cache_path:=""
var controls: Dictionary={}
var display_control: WeakRef
var anchor_point:=Vector2.ZERO
var display_below:=false
var target: WeakRef
var elapsed:=0.0
var wait_usec:=Preferences.DEFAULT_USEC
var last_signature:=0
var closed:=false
var comparison_provider: Callable
var comparison_panel: Panel
var comparison_left: RichTextLabel
var comparison_right: RichTextLabel
var comparison_divider: VSeparator
var display_comparison := false
func configure(_parent: Control,resources,path: String,painter) -> void:
	catalog=resources; cache_path=path; frame=painter
	router=Router.acquire(get_viewport()); router.register_controller(self); set_process(false)
func prepare() -> void:
	if closed or is_instance_valid(plate) or (is_instance_valid(router) and router.alloy_bound()): return
	source=Source.new(); add_child(source); source.configure(catalog,cache_path)
	layer=CanvasLayer.new(); layer.layer=99; add_child(layer)
	plate=Plate.new(); layer.add_child(plate); plate.configure(frame.art,frame.fonts,source); plate.resized.connect(reposition)
func register_control(control: Control) -> void:
	if not closed and is_instance_valid(router): router.register_control(self,control)
func unregister_control(control: Control) -> void:
	if not closed and is_instance_valid(router): router.unregister_control(self,control)
func prune_control(identifier: int) -> void:
	# Reparenting also exits the tree. Keep live controls registered so closing
	# the scope can restore their engine behavior; remove freed weak entries.
	if controls.has(identifier) and not is_instance_valid(controls[identifier].get_ref()): controls.erase(identifier)
static func label_content(control: Control) -> Dictionary:
	if control.tooltip_text.is_empty(): return {}
	var rich:=Rich.parse(control.tooltip_text)
	return {"rich":rich,"owner":control.get_instance_id(),"identity":[control.get_instance_id(),hash(rich)],"below":false}

func content(control: Control) -> Dictionary:
	if closed or not control.is_visible_in_tree(): return {}
	var value: Dictionary={}
	if control.has_method("native_tooltip_content"): value=control.native_tooltip_content()
	else: value=label_content(control)
	if value.is_empty(): return {}
	if not value.get("alloy_party",false) and comparison_provider.is_valid():
		var comparison: Dictionary = comparison_provider.call(control)
		if not comparison.is_empty():
			value.comparison = comparison
			value.identity = value.identity + [comparison]
	value.controller=self; value.control=control; return value
func set_comparison_provider(provider: Callable) -> void:
	if comparison_provider == provider: return
	comparison_provider = provider
	cancel()

func _prepare_comparison() -> void:
	if is_instance_valid(comparison_panel): return
	comparison_panel = Panel.new()
	comparison_panel.name = "ItemComparisonTooltip"
	comparison_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var background := StyleBoxFlat.new()
	background.bg_color = Color(0.045, 0.04, 0.03, 0.98)
	background.border_color = Color(0.53, 0.44, 0.22)
	background.set_border_width_all(1)
	comparison_panel.add_theme_stylebox_override("panel", background)
	comparison_left = _comparison_label()
	comparison_panel.add_child(comparison_left)
	comparison_divider = VSeparator.new()
	comparison_divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	comparison_panel.add_child(comparison_divider)
	comparison_right = _comparison_label()
	comparison_panel.add_child(comparison_right)
	layer.add_child(comparison_panel)
	comparison_panel.hide()
	if is_instance_valid(frame) and is_instance_valid(frame.fonts): frame.fonts.loaded.connect(_comparison_font_loaded)

func _comparison_label() -> RichTextLabel:
	var label := Text.label({}, 0.0)
	label.focus_mode = Control.FOCUS_NONE
	label.fit_content = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("normal_font_size", 13)
	if is_instance_valid(frame) and is_instance_valid(frame.fonts): frame.fonts.bind(label, Plate.FONT)
	return label

func _show_comparison(info: Dictionary) -> void:
	_prepare_comparison()
	display_comparison = true
	plate.hide()
	comparison_left.clear()
	comparison_right.clear()
	var control: Control = info.control
	var scale_value := maxf(0.01, absf(control.get_global_transform_with_canvas().get_scale().x))
	var logical_width := control.get_viewport_rect().size.x / scale_value
	var column_width := minf(235.0, maxf(1.0, (logical_width - 40.0) * 0.5))
	comparison_left.size.x = column_width
	comparison_right.size.x = column_width
	comparison_content(info, _comparison_line)
	_layout_comparison()
	comparison_panel.show()

# Both presentations consume the same disclosed descriptions. Item names
# retain their original, possibly colour-marked caption bytes.
func comparison_content(info: Dictionary, write: Callable) -> void:
	write.call(0, "Hovered item\n", Color.WHEAT)
	write.call(0, info.rich)
	var comparison: Dictionary = info.comparison
	if not str(comparison.hovered_hand).is_empty(): write.call(0, "\n" + str(comparison.hovered_hand))
	write.call(1, "Equipped\n", Color.WHEAT)
	var entries: Array = comparison.equipped
	for entry in entries:
		var detail: Dictionary = entry.details
		write.call(1, str(entry.slot) + "\n", Color.WHEAT)
		write.call(1, entry.name)
		if not detail.hovered.is_empty() and entries.size() > 1:
			write.call(0, "\n\nCompared with " + str(entry.slot), Color.WHEAT)
		for line in detail.hovered:
			write.call(0, "\n" + line)
		for line in detail.equipped:
			write.call(1, "\n" + line)
		if not str(detail.note).is_empty():
			write.call(1, "\n" + str(detail.note), Color(0.66, 0.63, 0.57))
		if entry != entries.back(): write.call(1, "\n\n")

func _comparison_font_loaded(font_name: String) -> void:
	if font_name != Plate.FONT or not display_comparison: return
	_layout_comparison.call_deferred()

func _layout_comparison() -> void:
	if not display_comparison or closed: return
	var column_width := comparison_left.size.x
	var height := maxf(comparison_left.get_content_height(), comparison_right.get_content_height())
	comparison_left.size.y = height
	comparison_right.size.y = height
	comparison_left.position = Vector2(8.0, 8.0)
	comparison_divider.position = Vector2(column_width + 16.0, 8.0)
	comparison_divider.size.y = height
	comparison_right.position = Vector2(column_width + 24.0, 8.0)
	comparison_panel.size = Vector2(2.0 * column_width + 32.0, height + 16.0)
	reposition()

func _comparison_line(column: int, value: Variant, color: Color = Color(0.90, 0.88, 0.78)) -> void:
	var label := comparison_left if column == 0 else comparison_right
	if value is Dictionary:
		Text.append(label, value)
		return
	label.push_color(color)
	label.add_text(value)
	label.pop()

func enter(button: Control) -> void:
	if closed: return
	if is_instance_valid(router): register_control(button); router.note_entry(); return
	# Standalone input/lifetime checks may configure the passive view directly.
	target=weakref(button); elapsed=0.0; wait_usec=Preferences.delay_usec; last_signature=0
	if is_instance_valid(plate): plate.hide()
	if is_instance_valid(comparison_panel): comparison_panel.hide()
func leave(button: Control) -> void:
	if not is_instance_valid(router) and target!=null and target.get_ref()==button: cancel()
func cancel() -> void:
	if is_instance_valid(router): router.cancel_controller(self)
	clear_observation(); hide_bubble()
func clear_observation() -> void: target=null; elapsed=0.0
func observe(info: Dictionary,seconds: float,delay: int) -> void:
	target=weakref(info.control); elapsed=seconds; wait_usec=delay
func show_content(info: Dictionary,point: Vector2) -> void:
	if is_instance_valid(router) and router.alloy_bound(): return
	prepare(); var rich: Dictionary=info.rich
	display_control=weakref(info.control); anchor_point=point; display_below=bool(info.get("below",false)); last_signature=hash(rich)
	if info.has("comparison"):
		_show_comparison(info)
		return
	display_comparison = false
	if is_instance_valid(comparison_panel): comparison_panel.hide()
	plate.set_content({"available":not str(rich.text).is_empty(),"creature":false,"name":rich,"caption":rich,"caption_color":Color.WHITE,"color":Color.WHITE,"portrait":""})
	if str(rich.text).is_empty(): plate.hide(); return
	reposition(); plate.show()
func hide_bubble() -> void:
	display_control=null
	display_comparison = false
	if is_instance_valid(comparison_panel): comparison_panel.hide()
	if is_instance_valid(plate): plate.hide(); plate.caption.clear()
func reposition() -> void:
	if closed or display_control==null or not is_instance_valid(plate): return
	var control: Object=display_control.get_ref()
	if not is_instance_valid(control): hide_bubble(); return
	var scale_value:=maxf(0.01,absf(control.get_global_transform_with_canvas().get_scale().x))
	if display_comparison:
		var viewport_size: Vector2 = control.get_viewport_rect().size
		var fit := viewport_size / comparison_panel.size.max(Vector2.ONE)
		scale_value = minf(scale_value, minf(fit.x, fit.y))
		comparison_panel.scale = Vector2.ONE * scale_value
		var bound := (viewport_size - comparison_panel.size * scale_value).max(Vector2.ZERO)
		comparison_panel.position = Data.position_at(anchor_point, viewport_size, comparison_panel.size, display_below, scale_value).clamp(Vector2.ZERO, bound)
		return
	plate.scale=Vector2.ONE*scale_value
	plate.position=Data.position_at(anchor_point,control.get_viewport_rect().size,plate.size,display_below,scale_value)
func close() -> void:
	if closed: return
	closed=true
	if is_instance_valid(router): router.remove_controller(self)
	router=null; comparison_provider = Callable(); clear_observation(); hide_bubble()
	if is_instance_valid(plate): plate.close()
	if is_instance_valid(source): source.close()
	catalog=null; frame=null
func _exit_tree() -> void: close()
