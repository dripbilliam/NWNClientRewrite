extends Control
signal request(message: Dictionary)
signal panel_requested(id: String)
signal portrait_selected(entry_id: int, point: Vector2)
signal portrait_menu(entry_id: int, point: Vector2)
var group_selection: Callable
const Images = preload("res://systems/runtime_image.gd")
var view_id := -1
var actor_id := -1
var rows: Array = []
var cards: Dictionary = {}
var actions: Array = []
var action_buttons: Dictionary = {}
var art: Dictionary = {}
var scroll: ScrollContainer
var column: VBoxContainer
var retired: Array = []
var native_skin
var alloy_party:=false
var alloy_party_pick: Callable
var art_pending:=false
var art_error:=""
var art_notice: Label

# Godot retains focus, input routing and tooltip timing. Only an authored CX
# control in the current player's scene can claim a pointer event.
class AlloyButton extends Button:
	var owner_id: int
	var entry_id: int
	var model_name: String
	var bounds_ready:=false
	var pick: Callable

	func _init(id: int, query: Callable, entry: int=0) -> void:
		owner_id=id
		entry_id=entry
		pick=query
		gui_input.connect(_check_release)
		visibility_changed.connect(func():
			if not is_visible_in_tree(): bounds_ready=false)
		for state in ["normal","hover","pressed","hover_pressed","disabled","focus"]:
			add_theme_stylebox_override(state,StyleBoxEmpty.new())
		add_theme_font_size_override("font_size",1)

	# BaseButton can activate from its last motion even when the release
	# targets a different CX model. Recheck that exact edge before it fires.
	func _check_release(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT \
				and not event.pressed and button_pressed and not _has_point(event.position):
			_cancel_press()

	func _notification(what: int) -> void:
		if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
			_cancel_press()

	func _cancel_press() -> void:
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

func _button(row: Dictionary) -> Button:
	if alloy_party: return AlloyButton.new(actor_id,alloy_party_pick,int(row.entryId))
	return Button.new()

# Register the gameplay controls before presentation. Their availability and
# button state drive CX admission, so the art gate cannot wait on their bounds.
func prepare_alloy_button(control: AlloyButton,entry: Dictionary) -> void:
	control.model_name=str(entry.resource)
	if control.entry_id>0: control.model_name+=":"+str(control.entry_id)
	control.bounds_ready=false

func _alloy_card(entry_id: int=0) -> Control:
	if not alloy_party or not is_visible_in_tree() or art_pending or not art_error.is_empty(): return null
	if not is_instance_valid(native_skin) or native_skin.closed or not native_skin.layout_ready: return null
	if rows.is_empty() or not rows[0].self or not rows[0].available or int(rows[0].id)!=actor_id: return null
	if entry_id<0 or entry_id>=rows.size() or int(rows[entry_id].entryId)!=entry_id: return null
	var card: Control=cards.get(entry_id)
	if not is_instance_valid(card) or card.is_queued_for_deletion() or int(card.get_meta("object_id",-1))!=int(rows[entry_id].id): return null
	return card

# The viewport router owns the sole active tooltip and its original trigger
# point. A replaced card or a changed label immediately revokes that display.
func active_alloy_tooltip() -> Dictionary:
	if not alloy_party or not is_instance_valid(native_skin) or not is_instance_valid(native_skin.frame): return {}
	var tips=native_skin.frame.tooltips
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
	if not alloy_party or not is_instance_valid(native_skin) or not is_instance_valid(native_skin.frame): return {}
	var tips=native_skin.frame.tooltips
	if not is_instance_valid(tips) or tips.closed or not is_instance_valid(tips.router): return {}
	return tips.router.active_alloy_input(self)

func _apply_bounds(card: Control,control: AlloyButton,rect: Rect2) -> bool:
	if not rect.has_area() or not rect.position.is_finite() or not rect.end.is_finite(): return false
	if control.owner_id!=actor_id or not control.is_visible_in_tree() or not card.is_ancestor_of(control): return false
	if not control.bounds_ready or control.get_rect()!=rect:
		native_skin.frame.relocate(control,control.get_parent_control(),rect)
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

func alloy_player(row: Dictionary) -> bool:
	return alloy_party and bool(row.self)

func setup() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll = AlloyScroll.new() if alloy_party else ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS if alloy_party else Control.MOUSE_FILTER_IGNORE
	if alloy_party: scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_NEVER
	add_child(scroll)
	column = VBoxContainer.new(); column.add_theme_constant_override("separation", 5); column.mouse_filter = Control.MOUSE_FILTER_IGNORE; scroll.add_child(column)
	if not alloy_party:
		art_notice=Label.new();add_child(art_notice);art_notice.position=Vector2(-230,0);art_notice.size=Vector2(300,48);art_notice.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;art_notice.mouse_filter=Control.MOUSE_FILTER_IGNORE;art_notice.hide()
	get_viewport().size_changed.connect(place); reset()
func _process(_delta: float) -> void:
	if not art_pending or not is_instance_valid(native_skin):set_process(false);return
	var cohort: Dictionary=native_skin.cohort_snapshot()
	if cohort.ready:
		art_pending=false;art_error="";art_notice.hide();scroll.show()
		if is_instance_valid(native_skin.stage):native_skin.stage.show()
		visible=not rows.is_empty();set_process(false)
	elif not cohort.failures.is_empty():
		art_pending=false;art_error=str(cohort.failures[0]);art_notice.text="Party art unavailable: "+art_error;art_notice.show();scroll.hide()
		if is_instance_valid(native_skin.stage):native_skin.stage.hide()
		visible=true;set_process(false)
func request_art_admission() -> void:
	if alloy_party: return
	if rows.is_empty():hide();art_pending=false;set_process(false);return
	art_pending=true;art_error="";art_notice.hide();hide();set_process(true)

func reset() -> void:
	art_pending=false;art_error="";set_process(false)
	if is_instance_valid(art_notice):art_notice.hide()
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.reset_view()
	if not cards.is_empty(): retired = cards.values().map(func(card): return weakref(card))
	for card in cards.values():
		if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.retire_card(card)
		card.get_parent().remove_child(card); card.queue_free()
	cards.clear(); action_buttons.clear(); art.clear(); rows.clear(); actions.clear(); view_id = -1; actor_id = -1; hide()

func retired_alive() -> int: return retired.filter(func(value): return value.get_ref() != null).size()

func receive(message: Dictionary) -> void:
	if message.kind == "party-view":
		if int(message.viewId) <= view_id: return
		var new_rows: Array=message.rows
		var previous := rows
		var owner_changed: bool = alloy_party and (actor_id != int(message.actorId) or
			(not previous.is_empty() and not new_rows.is_empty() and previous[0].identity != new_rows[0].identity))
		var needs_art: bool=not alloy_party and is_instance_valid(native_skin) and (not native_skin.layout_ready or art_pending or not visible or not art_error.is_empty() or new_rows.size()!=rows.size())
		if not alloy_party and is_instance_valid(native_skin) and not needs_art:
			for row in new_rows:
				var id:=int(row.entryId)
				if not cards.has(id) or int(cards[id].get_meta("object_id",-1))!=int(row.id):needs_art=true;break
				if str(cards[id].get_meta("portrait_key",""))!=str(row.get("portraitKey","")):needs_art=true;break
				if id<rows.size() and not bool(row.self) and str(rows[id].get("indicators",{}).get("state",""))!=str(row.get("indicators",{}).get("state","")) and not str(row.get("indicators",{}).get("state","")).is_empty():needs_art=true;break
		if needs_art:hide()
		if owner_changed and is_instance_valid(native_skin): native_skin.reset_view()
		view_id = int(message.viewId); actor_id = int(message.actorId); rows = message.rows; actions = message.actions
		for entry_id in cards.keys():
			if owner_changed or entry_id >= rows.size() or (alloy_party and previous[entry_id].identity != rows[entry_id].identity) \
					or int(cards[entry_id].get_meta("object_id")) != int(rows[entry_id].id) or bool(cards[entry_id].get_meta("self")) != bool(rows[entry_id].self):
				if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.retire_card(cards[entry_id])
				cards[entry_id].get_parent().remove_child(cards[entry_id]); cards[entry_id].queue_free(); cards.erase(entry_id)
		action_buttons.clear()
		for row in rows:
			var index := int(row.entryId)
			if not cards.has(index):
				cards[index] = make_card(row)
				var parent: Node=native_skin.card_parent(row) if is_instance_valid(native_skin) and native_skin.layout_ready else column
				parent.add_child(cards[index])
			if cards[index].get_parent()==column: column.move_child(cards[index], column.get_child_count() - 1)
			update_card(row)
		if alloy_party:
			art_pending=not rows.is_empty() and (not is_instance_valid(native_skin) or not native_skin.layout_ready)
			visible=not rows.is_empty() and not art_pending
			if visible: native_skin.place()
		elif needs_art:request_art_admission()
		else:visible=not rows.is_empty()
		call_deferred("place")
	elif int(message.get("viewId", -2)) == view_id:
		if message.kind == "party-state":
			var first_health_art:=false
			for state in message.rows:
				var index := int(state.entryId)
				if index >= 0 and index < rows.size():
					if not alloy_party and is_instance_valid(native_skin) and not rows[index].health is Dictionary and state.health is Dictionary:first_health_art=true
					rows[index].health = state.health; rows[index].canLevelUp = state.canLevelUp; update_card(rows[index])
			if first_health_art:request_art_admission()
			call_deferred("place")
		elif message.kind == "party-art":
			if alloy_party: return
			var texture := Images.png(str(message.skin.url), 512)
			if texture != null:
				art["%s:%s" % [int(message.index), message.state]] = texture
				apply_art(int(message.index))
		else:
			var index := int(message.get("entryId", -1))
			if not cards.has(index): return
			if message.kind == "party-label":
				rows[index].label = str(message.label); update_card(rows[index])
			elif message.kind == "party-portrait":
				if alloy_party: return
				var texture := Images.png(str(message.image), 512)
				if texture != null: cards[index].get_node("Box/Portrait/Image").texture = texture; cards[index].get_node("Box/Portrait").text = ""

func make_card(row: Dictionary) -> PanelContainer:
	var card := PanelContainer.new(); card.name = "Member%s" % int(row.entryId); card.custom_minimum_size.x = 78; card.set_meta("object_id", int(row.id)); card.set_meta("self", bool(row.self))
	if not alloy_party:
		var style := StyleBoxFlat.new(); style.bg_color = Color("111912f0"); style.border_color = Color("b6a16a"); style.set_border_width_all(1); style.set_content_margin_all(3); card.add_theme_stylebox_override("panel", style)
	var box: Control=Control.new() if alloy_party else VBoxContainer.new()
	box.name = "Box"
	if not alloy_party: box.add_theme_constant_override("separation", 2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE; card.add_child(box)
	var button := _button(row); button.name = "Portrait"
	if not alloy_party: button.custom_minimum_size = Vector2(64, 100 if row.self else 64)
	button.focus_mode = Control.FOCUS_NONE; box.add_child(button)
	if not alloy_party:
		button.text = "?"
		var image := TextureRect.new(); image.name = "Image"; image.mouse_filter = Control.MOUSE_FILTER_IGNORE; image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; button.add_child(image); image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var index := int(row.entryId)
	button.pressed.connect(func():
		if cards.get(index) != card or index >= rows.size() or not rows[index].available: return
		if Input.is_key_pressed(KEY_CTRL) and group_selection.is_valid() and group_selection.call(int(rows[index].id)): return
		portrait_selected.emit(index,button.get_global_rect().get_center()))
	button.gui_input.connect(func(event):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			if cards.get(index)==card and index < rows.size() and rows[index].available: portrait_menu.emit(index, button.get_global_transform_with_canvas()*event.position)
			button.accept_event())
	if not alloy_party:
		var health := ProgressBar.new(); health.name = "Health"; health.custom_minimum_size = Vector2(64, 15); health.mouse_filter = Control.MOUSE_FILTER_IGNORE; health.show_percentage = false; box.add_child(health)
		var fill := StyleBoxFlat.new(); fill.bg_color = Color("9f302d"); health.add_theme_stylebox_override("fill", fill)
		var hp := Label.new(); hp.name = "Text"; hp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; hp.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; hp.add_theme_font_size_override("font_size", 11); hp.add_theme_color_override("font_shadow_color", Color.BLACK); hp.add_theme_constant_override("shadow_offset_x", 1); hp.add_theme_constant_override("shadow_offset_y", 1); hp.mouse_filter = Control.MOUSE_FILTER_IGNORE; health.add_child(hp); hp.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if row.self:
		var grid: Control=Control.new() if alloy_party else GridContainer.new()
		grid.name = "Actions"
		# In Alloy this is a layout parent only. Its transparent rectangle
		# overlaps the portrait, whose child control owns the CX hit.
		if alloy_party: grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if grid is GridContainer:
			grid.columns = 2; grid.add_theme_constant_override("h_separation", 1); grid.add_theme_constant_override("v_separation", 1)
		box.add_child(grid)
		for action in actions:
			var control := _button(row); control.name = "Action%s" % int(action.index)
			if not alloy_party:
				control.custom_minimum_size = Vector2(34, 22); control.text = str(action.label).left(1)
			control.tooltip_text = str(action.label) + (" (%s)" % str(action.key).to_upper() if action.key != null else ""); control.focus_mode = Control.FOCUS_NONE
			control.pressed.connect(func():
				if cards.get(index)!=card or index>=rows.size() or not rows[index].available: return
				if str(action.id) == "rest": request.emit({"kind":"party-rest","viewId":view_id})
				else: panel_requested.emit(str(action.id)))
			grid.add_child(control)
		var level := _button(row); level.name = "Level"
		if not alloy_party:
			level.text = "Level Up"; level.add_theme_font_size_override("font_size", 11)
		level.focus_mode = Control.FOCUS_NONE; level.pressed.connect(func(): if cards.get(index)==card and index<rows.size() and rows[index].available and rows[index].canLevelUp: panel_requested.emit("level-up")); box.add_child(level)
	if not alloy_party:
		var label := Label.new(); label.name = "Name"; label.custom_minimum_size.x = 64; label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; label.add_theme_font_size_override("font_size", 11); label.mouse_filter = Control.MOUSE_FILTER_IGNORE; box.add_child(label)
	return card

func update_card(row: Dictionary) -> void:
	var card: PanelContainer = cards[int(row.entryId)]; var box: Control = card.get_node("Box"); var button: Button = box.get_node("Portrait")
	button.disabled = not row.available; button.tooltip_text = str(row.label) + ("" if row.available else " · not currently available")
	if not alloy_party:
		card.modulate.a = 1.0 if row.available else 0.5; box.get_node("Name").text = str(row.label)
		if card.get_meta("portrait_key", "") != str(row.portraitKey): card.set_meta("portrait_key", str(row.portraitKey)); button.get_node("Image").texture = null; button.text = "?"
		var health: ProgressBar = box.get_node("Health"); var hp: Label = health.get_node("Text")
		if row.health == null: health.value = 0; hp.text = "—"; health.tooltip_text = "Hit points have not been received"
		else:
			health.max_value = maxf(1, float(row.health.maximum)); health.value = clampf(float(row.health.current), 0, health.max_value); hp.text = "%d/%d" % [row.health.current, row.health.maximum]; health.tooltip_text = hp.text
	if row.self:
		box.get_node("Level").visible = bool(row.canLevelUp) and bool(row.available)
		for action in actions:
			var control: Button = box.get_node("Actions/Action%s" % int(action.index)); control.disabled = not row.available; action_buttons[int(action.index)] = control
			if not alloy_party: apply_art(int(action.index))
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.update_card(row)

func apply_art(index: int) -> void:
	if not action_buttons.has(index): return
	var button: Button = action_buttons[index]
	for pair in [["up", "normal"], ["hilite", "hover"], ["down", "pressed"]]:
		if art.has("%s:%s" % [index, pair[0]]):
			var style := StyleBoxTexture.new(); style.texture = art["%s:%s" % [index, pair[0]]]; button.add_theme_stylebox_override(pair[1], style)
	if art.has("%s:up" % index): button.text = ""

func place() -> void:
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.place(); return
	if alloy_party or scroll == null: return
	var extent := get_viewport_rect().size
	size = Vector2(94, maxf(0, extent.y - 64)); scroll.size = size; position = Vector2(maxf(0, extent.x - size.x), 8)

func blocks_pointer(point: Vector2) -> bool:
	if is_instance_valid(native_skin) and native_skin.layout_ready: return native_skin.blocks_pointer(point)
	if alloy_party or not visible or not scroll.get_global_rect().has_point(point): return false
	if scroll.get_v_scroll_bar().visible and scroll.get_v_scroll_bar().get_global_rect().has_point(point): return true
	return cards.values().any(func(card): return card.get_global_rect().has_point(point))
