extends Node

signal selector_visibility_changed(displayed: bool)

const NUI_MEMBERSHIP := 1

var preference_enabled := false

var _build_selector: Callable
var _close_children: Callable
var _selector: Control
var _opened := false
var _close_requested := false

func configure(build_selector: Callable, close_children: Callable, saved_enabled: bool) -> void:
	_build_selector = build_selector
	_close_children = close_children
	apply_preference(saved_enabled)

func apply_preference(enabled: bool) -> void:
	preference_enabled = enabled
	if enabled:
		if is_instance_valid(_selector) or not _build_selector.is_valid():
			return
		_selector = _build_selector.call()
		if is_instance_valid(_selector):
			_selector.hide()
			add_child(_selector)
	elif _opened:
		_close_requested = true

func request_title_close() -> void:
	if is_displayed():
		_close_requested = true

func is_displayed() -> bool:
	return is_instance_valid(_selector) and _selector.visible

func current_selector() -> Control:
	return _selector if is_instance_valid(_selector) else null

# Nui::RenderAll only updates surviving members of the active window mask.
func update_nui_frame(active_mask: int) -> void:
	if not is_instance_valid(_selector):
		return
	if (active_mask & NUI_MEMBERSHIP) == 0:
		_set_displayed(false)
		return
	if _close_requested:
		_retire_selector()
		return
	_opened = true
	_set_displayed(true)

func _set_displayed(displayed: bool) -> void:
	if _selector.visible != displayed:
		_selector.visible = displayed
		selector_visibility_changed.emit(displayed)

func _retire_selector() -> void:
	if not is_instance_valid(_selector):
		return
	if _close_children.is_valid():
		_close_children.call(_selector)
	_set_displayed(false)
	_selector.queue_free()
	_selector = null
	_opened = false
	_close_requested = false

func _exit_tree() -> void:
	_retire_selector()
