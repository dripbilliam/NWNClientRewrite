extends RefCounted
# Stock buttons capture on left down. Keyboard focus and hover do not capture.
const ModalLease=preload("res://systems/native_data/modal_lease.gd")
var held_button: BaseButton

func bind(button: BaseButton, admits: Callable) -> void:
	button.gui_input.connect(observe.bind(button,admits))
	button.button_up.connect(release.bind(button))
	button.visibility_changed.connect(release.bind(button))
	button.tree_exiting.connect(release.bind(button))

func observe(event: InputEvent,button: BaseButton,admits: Callable) -> void:
	if not event is InputEventMouseButton or event.button_index!=MOUSE_BUTTON_LEFT:return
	if not event.pressed:
		release(button)
	elif not button.disabled and button.is_visible_in_tree() and (button.button_mask & MOUSE_BUTTON_MASK_LEFT)!=0 and admits.call():
		held_button=button
		if not ModalLease.acquire_gui_pointer(button,cancel_button.bind(button)):
			release(button)
			button.accept_event()

func release(button: BaseButton) -> void:
	if held_button!=button:return
	held_button=null
	ModalLease.release_gui_pointer(button)

func active() -> bool:
	return is_instance_valid(held_button) and not held_button.disabled and held_button.is_visible_in_tree()

func cancel() -> void:
	if is_instance_valid(held_button):cancel_button(held_button)
	else:held_button=null

func cancel_button(button: BaseButton) -> void:
	release(button)
	# Lose the underlying press too, so bringing a lower modal back to the
	# top cannot deliver the release of an old press to its action.
	if is_instance_valid(button) and not button.disabled:
		button.disabled=true
		button.disabled=false
