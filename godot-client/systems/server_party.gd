extends Control
signal rest_requested
signal panel_requested(id: String)
signal portrait_selected(entry_id: int, point: Vector2)
signal portrait_menu(entry_id: int, point: Vector2)
var group_selection: Callable
var portrait_click: Callable
var view_id := -1
var actor_id := -1
var rows: Array = []
var cards: Dictionary = {}
var actions: Array = []
var action_buttons: Dictionary = {}
var scroll: ScrollContainer
var column: VBoxContainer
var retired: Array = []
var native_skin
var alloy_party_pick: Callable
var art_pending:=false

# Godot retains focus, input routing and tooltip timing. Only an authored CX
# control in the current player's scene can claim a pointer event.
class AlloyButton extends BaseButton:
	var owner_id: int
	var entry_id: int
	var model_name: String
	var bounds_ready:=false
	var pick: Callable
	var release_ctrl := -1

	func _init(id: int, query: Callable, entry: int=0) -> void:
		owner_id=id
		entry_id=entry
		pick=query
		focus_mode=Control.FOCUS_NONE
		gui_input.connect(_check_release)
		visibility_changed.connect(func():
			if not is_visible_in_tree(): bounds_ready=false)

	# BaseButton can activate from its last motion even when the release
	# targets a different CX model. Recheck that exact edge before it fires.
	func _check_release(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			release_ctrl = -1
			if not event.pressed and button_pressed:
				if not _has_point(event.position): _cancel_press()
				else: release_ctrl = int(event.ctrl_pressed)

	func _notification(what: int) -> void:
		if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
			_cancel_press()

	func _cancel_press() -> void:
		release_ctrl = -1
		if disabled or not button_pressed: return
		# Disabling a held momentary button ends its press without activation.
		disabled = true
		disabled = false

	func native_tooltip_content() -> Dictionary:
		if not bounds_ready or tooltip_text.is_empty(): return {}
		var id:=get_instance_id()
		return {"alloy_party":true,"owner":id,"identity":[id,model_name,tooltip_text],
			"model":model_name,"label":tooltip_text,"below":false}

	func _get_tooltip(_position: Vector2) -> String:
		return ""

	func _has_point(local: Vector2) -> bool:
		if not bounds_ready or not is_visible_in_tree() or not pick.is_valid(): return false
		return pick.call(owner_id,get_global_transform_with_canvas()*local)==model_name

# The scroll container owns the range and wheel events. Its invisible
# content must not intercept clicks outside the native member controls.
class AlloyScroll extends ScrollContainer:
	func _has_point(local: Vector2) -> bool:
		var panel=get_parent()
		if not is_visible_in_tree() or panel.rows.size()<2 or not panel.alloy_party_pick.is_valid(): return false
		var model: String=panel.alloy_party_pick.call(panel.actor_id,get_global_transform_with_canvas()*local)
		return model.begins_with("pb_mbr_") or model.begins_with("pb_pnl_member") or model.begins_with("pb_nametag") or model.begins_with("ctl_party_health")

func _button(row: Dictionary) -> AlloyButton:
	return AlloyButton.new(actor_id,alloy_party_pick,int(row.entryId))

# Register the gameplay controls before presentation. Their availability and
# button state drive CX admission, so the art gate cannot wait on their bounds.
func prepare_alloy_button(control: AlloyButton,entry: Dictionary) -> void:
	control.model_name=str(entry.resource)
	if control.entry_id>0: control.model_name+=":"+str(control.entry_id)
	control.bounds_ready=false

func _alloy_card(entry_id: int=0) -> Control:
	if not is_visible_in_tree() or art_pending: return null
	if not is_instance_valid(native_skin) or native_skin.closed or not native_skin.layout_ready: return null
	if rows.is_empty() or not rows[0].self or not rows[0].available or int(rows[0].id)!=actor_id: return null
	if entry_id<0 or entry_id>=rows.size() or int(rows[entry_id].entryId)!=entry_id: return null
	var card: Control=cards.get(entry_id)
	if not is_instance_valid(card) or card.is_queued_for_deletion() or int(card.get_meta("object_id",-1))!=int(rows[entry_id].id): return null
	return card

# The viewport router owns the sole active tooltip and its original trigger
# point. A replaced card or a changed label immediately revokes that display.
func active_alloy_tooltip() -> Dictionary:
	if not is_instance_valid(native_skin): return {}
	var tips=native_skin.tooltips
	if not is_instance_valid(tips) or tips.closed or not is_instance_valid(tips.router) or tips.router.closed: return {}
	var info: Dictionary=tips.router.displayed
	if not info.get("alloy_party",false) or info.get("controller")!=tips or not is_instance_valid(info.get("control")): return {}
	var control:=info.control as AlloyButton
	if control==null or control.is_queued_for_deletion() or not control.is_visible_in_tree() or not control.bounds_ready: return {}
	var card:=_alloy_card(control.entry_id)
	if card==null or control.owner_id!=actor_id or not card.is_ancestor_of(control) or not control.pick.is_valid(): return {}
	if info.owner!=control.get_instance_id() or not tips.controls.has(info.owner): return {}
	if info.model!=control.model_name or info.label!=control.tooltip_text: return {}
	return {"model":info.model,"label":info.label,"point":info.point,"below":info.below}

func active_alloy_tooltip_input() -> Dictionary:
	if not is_instance_valid(native_skin): return {}
	var tips=native_skin.tooltips
	if not is_instance_valid(tips) or tips.closed or not is_instance_valid(tips.router): return {}
	return tips.router.active_alloy_input(self)

func _apply_bounds(card: Control,control: AlloyButton,rect: Rect2) -> bool:
	if not rect.has_area() or not rect.position.is_finite() or not rect.end.is_finite(): return false
	if control.owner_id!=actor_id or not control.is_visible_in_tree() or not card.is_ancestor_of(control): return false
	if not control.bounds_ready or control.get_rect()!=rect:
		control.position=rect.position
		control.size=rect.size
		control.bounds_ready=true
	return true

func apply_alloy_member_bounds(entry_id: int,rect: Rect2) -> bool:
	if entry_id<=0: return false
	var card:=_alloy_card(entry_id)
	if card==null: return false
	var control:=card.get_node_or_null("Box/Portrait") as AlloyButton
	if control==null or control.entry_id!=entry_id or control.model_name!="pb_mbr_pic:"+str(entry_id): return false
	return _apply_bounds(card,control,rect)

func apply_alloy_bounds(model: String,rect: Rect2) -> bool:
	if model.is_empty(): return false
	var card:=_alloy_card()
	if card==null: return false
	var controls:=action_buttons.values()
	controls.append(card.get_node_or_null("Box/Portrait"))
	controls.append(card.get_node_or_null("Box/Level"))
	for candidate in controls:
		var control:=candidate as AlloyButton
		if not is_instance_valid(control) or control.model_name!=model: continue
		return _apply_bounds(card,control,rect)
	return false

func setup() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll = AlloyScroll.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(scroll)
	column = VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll.add_child(column)
	get_viewport().size_changed.connect(place)
	reset()

func _retire_card(index: int) -> void:
	var card: Control = cards[index]
	cards.erase(index)
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.retire_card(card)
	card.get_parent().remove_child(card)
	card.queue_free()

func reset() -> void:
	art_pending = false
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.reset_view()
	if not cards.is_empty(): retired = cards.values().map(func(card): return weakref(card))
	for index in cards.keys(): _retire_card(index)
	action_buttons.clear()
	rows.clear()
	actions.clear()
	view_id = -1
	actor_id = -1
	hide()

func retired_alive() -> int: return retired.filter(func(value): return value.get_ref() != null).size()

func set_roster(serial: int, owner_id: int, new_rows: Array, controls: Array) -> void:
	if serial <= view_id: return
	var previous := rows
	var owner_changed: bool = actor_id != owner_id or \
			(not previous.is_empty() and not new_rows.is_empty() and previous[0].identity != new_rows[0].identity)
	if owner_changed and is_instance_valid(native_skin): native_skin.reset_view()
	view_id = serial
	actor_id = owner_id
	rows = new_rows
	actions = controls
	for index in cards.keys():
		if owner_changed or index >= rows.size() or previous[index].identity != rows[index].identity \
				or int(cards[index].get_meta("object_id")) != int(rows[index].id) \
				or bool(cards[index].get_meta("self")) != bool(rows[index].self):
			_retire_card(index)
	action_buttons.clear()
	for row in rows:
		var index := int(row.entryId)
		if not cards.has(index):
			cards[index] = make_card(row)
			var parent: Node = native_skin.card_parent(row) if is_instance_valid(native_skin) and native_skin.layout_ready else column
			parent.add_child(cards[index])
		if cards[index].get_parent() == column: column.move_child(cards[index], column.get_child_count() - 1)
		update_card(row)
	art_pending = not rows.is_empty() and (not is_instance_valid(native_skin) or not native_skin.layout_ready)
	visible = not rows.is_empty() and not art_pending
	if visible: native_skin.place()
	call_deferred("place")

func make_card(row: Dictionary) -> Control:
	var index := int(row.entryId)
	var card := Control.new()
	card.name = "Member%s" % index
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.set_meta("object_id", int(row.id))
	card.set_meta("self", bool(row.self))
	var box := Control.new()
	box.name = "Box"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var button := _button(row)
	button.name = "Portrait"
	box.add_child(button)
	var identity: Array = row.get("identity", [])
	button.pressed.connect(func():
		var edge := button.release_ctrl
		button.release_ctrl = -1
		if cards.get(index) != card or index >= rows.size() or not rows[index].available: return
		var ctrl: bool
		if edge >= 0 and portrait_click.is_valid():
			if rows[index].identity != identity: return
			ctrl = edge != 0
			if portrait_click.call(self, index, card, identity, ctrl): return
		else:
			ctrl = Input.is_key_pressed(KEY_CTRL)
		if ctrl and group_selection.is_valid() and group_selection.call(int(rows[index].id)): return
		portrait_selected.emit(index, button.get_global_rect().get_center()))
	button.gui_input.connect(func(event):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			if cards.get(index) == card and index < rows.size() and rows[index].available:
				portrait_menu.emit(index, button.get_global_transform_with_canvas() * event.position)
			button.accept_event())
	if row.self:
		var grid := Control.new()
		grid.name = "Actions"
		# Only a button picked by CX may intercept the portrait underneath.
		grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(grid)
		for action in actions:
			var control := _button(row)
			control.name = "Action%s" % int(action.index)
			control.pressed.connect(func():
				if cards.get(index) != card or index >= rows.size() or not rows[index].available: return
				if str(action.id) == "rest": rest_requested.emit()
				else: panel_requested.emit(str(action.id)))
			grid.add_child(control)
		var level := _button(row)
		level.name = "Level"
		level.pressed.connect(func():
			if cards.get(index) == card and index < rows.size() and rows[index].available and rows[index].canLevelUp:
				panel_requested.emit("level-up"))
		box.add_child(level)
	return card

func update_card(row: Dictionary) -> void:
	var card: Control = cards[int(row.entryId)]
	var box: Control = card.get_node("Box")
	var button: AlloyButton = box.get_node("Portrait")
	button.disabled = not row.available
	if row.self:
		box.get_node("Level").visible = bool(row.canLevelUp) and bool(row.available)
		for action in actions:
			var control: AlloyButton = box.get_node("Actions/Action%s" % int(action.index))
			control.disabled = not row.available
			action_buttons[int(action.index)] = control
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.update_card(row)

func place() -> void:
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.place()

func blocks_pointer(point: Vector2) -> bool:
	return is_instance_valid(native_skin) and native_skin.layout_ready and native_skin.blocks_pointer(point)
