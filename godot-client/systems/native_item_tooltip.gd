extends Node
# The viewport router owns pointer timing and hit selection. Registered controls
# supply caption and comparison data for the CX tooltip.
const Preferences=preload("res://systems/native_data/tooltip_preferences.gd")
const Router=preload("res://systems/native_tooltip_router.gd")
const Rich=preload("res://systems/native_data/rich_text.gd")
var router
var controls: Dictionary={}
var target: WeakRef
var elapsed:=0.0
var wait_usec:=Preferences.DEFAULT_USEC
var closed:=false
var comparison_provider: Callable

func configure() -> void:
	router=Router.acquire(get_viewport()); router.register_controller(self); set_process(false)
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

# Preserve original colour-marked captions in the disclosed item descriptions.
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

func enter(button: Control) -> void:
	if closed: return
	if is_instance_valid(router): register_control(button); router.note_entry(); return
	# Standalone input/lifetime checks may configure the passive view directly.
	target=weakref(button); elapsed=0.0; wait_usec=Preferences.delay_usec
func leave(button: Control) -> void:
	if not is_instance_valid(router) and target!=null and target.get_ref()==button: cancel()
func cancel() -> void:
	if is_instance_valid(router): router.cancel_controller(self)
	clear_observation()
func clear_observation() -> void: target=null; elapsed=0.0
func observe(info: Dictionary,seconds: float,delay: int) -> void:
	target=weakref(info.control); elapsed=seconds; wait_usec=delay
func close() -> void:
	if closed: return
	closed=true
	if is_instance_valid(router): router.remove_controller(self)
	router=null; comparison_provider = Callable(); clear_observation()
func _exit_tree() -> void: close()
