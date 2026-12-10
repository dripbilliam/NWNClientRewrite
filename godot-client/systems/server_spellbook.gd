extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)
signal rendered
const Images = preload("res://systems/runtime_image.gd")
const Text = preload("res://systems/server_text.gd")
const Enhancements = preload("res://systems/spellbook_enhancements.gd")
const Loadouts = preload("res://systems/native_data/spellbook_loadouts.gd")
class Slot:
	extends "res://systems/spell_slot.gd"
	var sticky_pickup:=false
	var tracking_press:=false
	var click_can_pick_up:=false
	var press_position:=Vector2.ZERO
	var prepared_slot:=false
	var selected_entry: Callable
	var current: Callable
	var clear_prepared: Callable

	func _gui_input(event: InputEvent) -> void:
		if not sticky_pickup or payload.is_empty():
			return
		if event is InputEventMouseMotion:
			# Stock spellbook leaves specialize the drag source to 5 screen
			# pixels. Memorization cells retain the 4-pixel base threshold.
			var point: Vector2 = get_global_transform_with_canvas()*event.position
			if tracking_press and point.distance_squared_to(press_position)>=(16.0 if prepared_slot else 25.0):
				tracking_press=false
				pick_up()
			return
		if not event is InputEventMouseButton or event.button_index!=MOUSE_BUTTON_LEFT:
			return
		if event.pressed:
			tracking_press=true
			press_position=get_global_transform_with_canvas()*event.position
			# A first click on a book leaf selects it. A repeat click can
			# leave the spell attached to the cursor after release.
			click_can_pick_up=not event.double_click and (prepared_slot or selected_entry.call())
			return
		if tracking_press and click_can_pick_up and Rect2(Vector2.ZERO,size).has_point(event.position):
			# Finish the release before starting a carry or refreshing the book.
			if prepared_slot:
				clear_prepared.call_deferred()
			else:
				pick_up.call_deferred()
		tracking_press=false

	func _get_drag_data(point: Vector2) -> Variant:
		tracking_press=false
		if not current.is_valid() or not current.call():
			return null
		if not sticky_pickup:
			return super._get_drag_data(point)
		set_drag_preview(make_preview())
		return payload.duplicate(true)

	func pick_up() -> void:
		if is_visible_in_tree() and current.is_valid() and current.call() and not get_viewport().gui_is_dragging():
			force_drag(payload.duplicate(true),make_preview())

	func make_preview() -> Control:
		var preview:=Control.new()
		if image.texture!=null:
			var icon:=TextureRect.new()
			icon.texture=image.texture
			icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
			icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon.size=image.size
			icon.position=-image.size*0.5
			preview.add_child(icon)
		else:
			var label:=Label.new()
			label.text=tooltip_text
			preview.add_child(label)
		return preview

var view_id := -1
var state: Dictionary = {}
var rows: Dictionary = {}
var widgets: Dictionary = {}
var selected_id := -1
var classes: HBoxContainer
var levels: HBoxContainer
var meta: OptionButton
var lists: HBoxContainer
var family_box: VBoxContainer
var details: RichTextLabel
var notice: Label
var cast: Button
var memorize: Button
var clear: Button
var changing := false
var wanted := false
var _main_slot_retired := false
var scrolls: Dictionary = {}
var scroll_positions: Dictionary = {}
var native_skin
var pending_view: Dictionary={}
var enhancements_enabled := false
var enhancements_button: Button
var quickcast_button: Button
var enhancement_tools: Enhancements
var loadouts := Loadouts.new()
var search_jump: Dictionary = {}
func _process(_delta: float) -> void:
	if not wanted or pending_view.is_empty(): set_process(false); return
	if not is_instance_valid(native_skin):
		var ready_view:=pending_view; pending_view={}; present(ready_view); return
	if not str(native_skin.failure).is_empty():
		notice.text="Original spellbook frame could not be prepared: "+str(native_skin.failure)
		if main_window_wanted(): show()
		set_process(false); return
	if native_skin.view_icons_ready(pending_view):
		var ready_view:=pending_view; pending_view={}; present(ready_view)

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	configure("Spellbook", "spellbook", Vector2(70, 170), storage)
	custom_minimum_size = Vector2(700, 580)
	classes = HBoxContainer.new()
	content.add_child(classes)
	levels = HBoxContainer.new()
	content.add_child(levels)
	for level in 10:
		var button := Button.new()
		button.text = str(level)
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(func(): query({"level": level}))
		levels.add_child(button)
	meta = OptionButton.new()
	meta.focus_mode = Control.FOCUS_NONE
	meta.item_selected.connect(func(index):
		if not changing:
			query({"metamagic": meta.get_item_id(index)}))
	content.add_child(meta)
	enhancements_button = action_button(content, "Spellbook Tools", open_enhancement_tools)
	enhancements_button.visible = enhancements_enabled
	quickcast_button = action_button(content, "Quickcast", func(): request.emit({"kind":"book-quickcast-open"}))
	quickcast_button.hide()
	lists = HBoxContainer.new()
	content.add_child(lists)
	family_box = VBoxContainer.new()
	content.add_child(family_box)
	details = RichTextLabel.new()
	details.custom_minimum_size = Vector2(650, 76)
	details.scroll_active = true
	Text.style(details)
	content.add_child(details)
	var actions := HBoxContainer.new()
	content.add_child(actions)
	cast = action_button(actions, "Cast / target", func(): operation("book-activate"))
	memorize = action_button(actions, "Prepare in empty slot", func(): operation("book-prepare"))
	clear = action_button(actions, "Clear prepared slot", func(): operation("book-clear"))
	notice = Label.new()
	notice.text = "Select a spell · Double-click or Cast to target · Drag a variant to the quickbar"
	notice.add_theme_font_size_override("font_size", 12)
	content.add_child(notice)
	close_requested.connect(close_book)
	resized.connect(_fit_above_quickbar)
	reset()

func set_spellbook_enhancements_enabled(enabled: bool) -> void:
	enhancements_enabled = enabled
	if is_instance_valid(enhancements_button): enhancements_button.visible = enabled
	if not enabled:
		loadouts.stop("Spellbook tools disabled.")
		search_jump.clear()
		if is_instance_valid(enhancement_tools): enhancement_tools.hide()

func set_spellbook_loadout_identity(scope: String) -> void:
	loadouts.set_identity(scope)
	if enhancements_open(): request.emit({"kind":"book-tools-open"})

func enhancements_open() -> bool:
	return enhancements_enabled and is_instance_valid(enhancement_tools) and enhancement_tools.visible

func open_enhancement_tools() -> void:
	if not enhancements_enabled or not main_window_wanted() or state.is_empty(): return
	if not is_instance_valid(enhancement_tools):
		enhancement_tools = Enhancements.new()
		add_child(enhancement_tools)
		enhancement_tools.setup(settings_path)
		enhancement_tools.request.connect(request.emit)
	enhancement_tools.show()
	enhancement_tools.move_to_front()
	enhancement_tools._clamp()
	enhancement_tools.search.grab_focus()
	request.emit({"kind":"book-tools-open"})

func _show_search_location() -> void:
	if search_jump.is_empty(): return
	if int(state.level) != int(search_jump.level) or int(state.classIndex) != int(search_jump.classIndex): return
	for id in rows:
		var row: Dictionary = rows[id]
		if int(row.spellId) != int(search_jump.spellId) or int(row.slot) >= 0 or int(row.metamagic) != 0 or bool(row.domain) != bool(search_jump.domain):
			continue
		if not search_jump.family_path.is_empty() and not state.family.has(row): continue
		var widget: Control = widgets[id]
		var parent := widget.get_parent()
		while parent != null and not parent is ScrollContainer: parent = parent.get_parent()
		select_entry(id, true)
		if parent is ScrollContainer: parent.ensure_control_visible.call_deferred(widget)
		break
	search_jump.clear()

func _fit_above_quickbar() -> void:
	if is_instance_valid(native_skin) and native_skin.layout_ready: return
	# Growing a family panel should leave the docked drag destination visible.
	# This changes position only, never minimum size during a layout callback.
	position.y = minf(position.y, maxf(0, get_viewport_rect().size.y - 110 - size.y))

func action_button(parent: Node, label: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func reset() -> void:
	cancel_spell_drag()
	wanted = false
	_main_slot_retired = false
	loadouts.stop()
	loadouts.status = ""
	search_jump.clear()
	if is_instance_valid(enhancement_tools): enhancement_tools.hide()
	pending_view.clear()
	set_process(false)
	view_id = -1
	state.clear()
	rows.clear()
	widgets.clear()
	selected_id = -1
	scrolls.clear()
	scroll_positions.clear()
	if is_instance_valid(lists):
		wipe(lists)
		wipe(family_box)
		wipe(classes)
		details.clear()
	_hide_book_presentation()

func open() -> void:
	cancel_spell_drag()
	wanted = true
	_main_slot_retired = false
	pending_view.clear()
	if not is_instance_valid(native_skin):
		show()
		move_to_front()
	else: hide()
	notice.text = "Loading spellbook…"
	request.emit({"kind": "spellbook-open"})

func main_window_wanted() -> bool:
	return wanted and not _main_slot_retired

func close_main_slot() -> void:
	if not main_window_wanted(): return
	if not is_instance_valid(native_skin) or not native_skin.memory_slot_wanted():
		close_book()
		return
	# Stock overflow retires the book and leaves its independent memory panel.
	# Keep the shared spell rows and view receipt live for that panel's inputs.
	_main_slot_retired = true
	loadouts.stop("Spellbook closed.")
	if is_instance_valid(enhancement_tools): enhancement_tools.hide()
	_hide_book_presentation()

func close_book() -> void:
	cancel_spell_drag()
	wanted = false
	_main_slot_retired = false
	loadouts.stop("Spellbook closed.")
	search_jump.clear()
	if is_instance_valid(enhancement_tools): enhancement_tools.hide()
	pending_view = {}
	set_process(false)
	_hide_book_presentation()
	request.emit({"kind": "spellbook-close"})

func _hide_book_presentation() -> void:
	if visible:
		hide()
	elif is_instance_valid(native_skin):
		native_skin.owner_visibility()

func query(change: Dictionary) -> void:
	var value := {"kind": "spellbook-query", "classIndex": state.get("classIndex", 0), "level": state.get("level", 0), "metamagic": state.get("metamagic", 0)}
	value.merge(change, true)
	request.emit(value)

func wipe(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()

func receive(message: Dictionary) -> void:
	match message.kind:
		"book-notice": notice.text = str(message.text)
		"book-description":
			if int(message.viewId) == view_id and int(message.entryId) == selected_id:
				Text.set_text(details, message.rich)
		"book-icon":
			if int(message.viewId) == view_id and widgets.has(int(message.entryId)):
				widgets[int(message.entryId)].image.texture = Images.png(str(message.image), 512)
		"spellbook-view":
			if wanted:
				present(message)

func present(message: Dictionary) -> void:
	if int(message.viewId)!=view_id and carries_spell():
		# A successful drop can synchronously refresh the book before Godot
		# ends its drag. Leave that completion intact and retire stale carries.
		cancel_retired_drag.call_deferred(view_id)
	if is_instance_valid(native_skin) and not native_skin.view_icons_ready(message):
		pending_view=message
		_hide_book_presentation()
		set_process(true)
		return
	pending_view.clear()
	set_process(false)
	var old_key := str(rows.get(selected_id, {}).get("key", ""))
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.begin_render()
	for key in scrolls:
		scroll_positions[key] = scrolls[key].scroll_vertical
	scrolls.clear()
	view_id = int(message.viewId)
	state = message
	rows.clear()
	widgets.clear()
	selected_id = -1
	changing = true
	wipe(classes)
	for cls in message.classes:
		var button := action_button(classes, str(cls.label), func(): query({"classIndex": cls.index, "metamagic": 0}))
		button.disabled = int(cls.index) == int(message.classIndex)
	for level in 10:
		levels.get_child(level).disabled = level == int(message.level)
	meta.clear()
	for row in message.metas:
		meta.add_item(str(row.label), int(row.value))
		if int(row.value) == int(message.metamagic):
			meta.select(meta.item_count - 1)
	changing = false
	wipe(lists)
	make_list(lists, "Known spells", message.known)
	if message.prepared:
		make_list(lists, "Prepared · level %s" % int(message.level), message.memory)
	wipe(family_box)
	if not str(message.familyTitle).is_empty():
		action_button(family_box, "← " + str(message.familyTitle), func(): request.emit({"kind": "book-family-back", "viewId": view_id}))
		make_list(family_box, "Choose a variant; drag it to the quickbar", message.family, 110)
	cast.disabled = true
	memorize.disabled = true
	clear.disabled = true
	notice.text = "Select a spell · Double-click or Cast to target · Drag to the quickbar"
	var kept := false
	for id in rows:
		if not old_key.is_empty() and str(rows[id].get("key", "")) == old_key:
			select_entry(id, true)
			kept = true
			break
	if not kept:
		details.clear()
	if main_window_wanted(): show()
	if is_instance_valid(native_skin):
		var icon_error: String=native_skin.view_icon_error(message)
		if not icon_error.is_empty(): notice.text="Original spell icon unavailable: "+icon_error
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.render()
	_show_search_location()
	rendered.emit()

func make_list(parent: Node, caption: String, entries: Array, height: float = 220) -> void:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
	var heading := Label.new()
	heading.text = caption
	column.add_child(heading)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(280, height)
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var scroll_key := "%s:%s:%s:%s" % [state.classIndex, state.level, state.metamagic, caption]
	scrolls[scroll_key] = scroll
	scroll.set_deferred("scroll_vertical", scroll_positions.get(scroll_key, 0))
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for row in entries:
		var id := int(row.entryId)
		var owner_view := view_id
		rows[id] = row
		var button := Slot.new()
		if is_instance_valid(native_skin) and native_skin.layout_ready:
			button.right_click_activates=false
			button.sticky_pickup=true
			button.prepared_slot=int(row.get("slot",-1))>=0 and entries==state.get("memory",[])
			button.selected_entry=func(): return selected_id==id
		var ready_text := (" · Ready" if row.ready else " · Used / rest required") if entries == state.get("memory", []) and int(row.spellId) >= 0 else ""
		button.setup(str(row.label) + (" ›" if row.family else "") + ready_text + (" · waiting" if row.pending else ""), row.uses if int(row.spellId) >= 0 else null)
		if row.canDrag and not row.pending:
			button.payload = {"kind": "spell", "viewId": view_id, "entryId": id, "spellbookOwner":get_instance_id()}
		button.current=func(): return wanted and not loadouts.active() and view_id==owner_view and widgets.get(id)==button and not button.payload.is_empty()
		if button.prepared_slot:
			# Stock clears a filled memory cell on release without travel.
			# The server owns the new slot state after this request.
			button.clear_prepared=func():
				if button.current.call():
					request.emit({"kind":"book-clear","viewId":owner_view,"entryId":id})
		button.selected.connect(func():
			if wanted and view_id == owner_view and widgets.get(id)==button:
				select_entry(id))
		button.activated.connect(func():
			if not wanted or view_id != owner_view or widgets.get(id)!=button:
				return
			select_entry(id)
			if not row.family:
				operation("book-activate"))
		button.accepts = func(data):
			if not wanted or loadouts.active() or view_id!=owner_view or widgets.get(id)!=button or data.get("kind")!="spell" or int(data.get("viewId",-2))!=owner_view:
				return false
			var source: Dictionary=rows.get(int(data.get("entryId",-1)),{})
			return source.get("canDrag",false) and not source.get("pending",false) and not row.pending and int(source.classIndex)==int(row.classIndex) and int(source.level)==int(row.level) and int(row.get("slot",-1))>=0 and entries==state.get("memory",[])
		button.dropped.connect(func(data):
			if wanted and view_id == owner_view and widgets.get(id)==button:
				request.emit({"kind": "book-prepare", "viewId": owner_view, "entryId": data.entryId, "destinationId": id}))
		list.add_child(button)
		widgets[id] = button
	if entries.is_empty():
		var empty := Label.new()
		empty.text = "No spells at this level."
		list.add_child(empty)

func carries_spell() -> bool:
	if not is_inside_tree() or not get_viewport().gui_is_dragging():
		return false
	var data: Variant=get_viewport().gui_get_drag_data()
	return data is Dictionary and data.get("kind")=="spell" and data.get("spellbookOwner")==get_instance_id()

func lock_loadout_actions() -> void:
	cancel_spell_drag()
	cast.disabled = true
	memorize.disabled = true
	clear.disabled = true

func cancel_spell_drag() -> void:
	if carries_spell():
		get_viewport().gui_cancel_drag()

func cancel_retired_drag(retired_view: int) -> void:
	if carries_spell() and int(get_viewport().gui_get_drag_data().get("viewId",-1))==retired_view:
		get_viewport().gui_cancel_drag()

func _notification(what: int) -> void:
	super._notification(what)
	if what==NOTIFICATION_WM_WINDOW_FOCUS_OUT or what==NOTIFICATION_APPLICATION_FOCUS_OUT:
		cancel_spell_drag()

func _input(event: InputEvent) -> void:
	super._input(event)
	if not carries_spell():
		return
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		var viewport:=get_viewport()
		if event.pressed:
			# Let Godot deliver the release as a drop without pressing its target.
			viewport.set_input_as_handled()
		elif viewport.gui_get_hovered_control()==null:
			var drag: Dictionary=viewport.gui_get_drag_data()
			var entry:=int(drag.get("entryId",-1))
			var source: Dictionary=rows.get(entry,{})
			var clear_prepared: bool=wanted and int(drag.get("viewId",-1))==view_id and int(source.get("slot",-1))>=0 and not source.get("pending",false) and state.get("memory",[]).has(source)
			cancel_spell_drag()
			viewport.set_input_as_handled()
			if clear_prepared:
				request.emit({"kind":"book-clear","viewId":view_id,"entryId":entry})
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode==KEY_ESCAPE:
		cancel_spell_drag()
		get_viewport().set_input_as_handled()

func select_entry(id: int, restoring: bool = false) -> void:
	if not rows.has(id):
		return
	if not restoring and id != selected_id:
		details.clear()
	selected_id = id
	var row: Dictionary = rows[id]
	var applying := loadouts.active()
	cast.disabled = applying or not row.canCast or row.family or row.pending
	memorize.disabled = applying or not state.prepared or int(row.spellId) < 0 or int(row.get("slot",-1))>=0 or row.pending
	clear.disabled = applying or int(row.spellId) < 0 or not state.memory.any(func(w): return int(w.entryId) == id) or row.pending
	if not row.family or not restoring:
		request.emit({"kind": "book-family" if row.family else "book-inspect", "viewId": view_id, "entryId": id})
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.select_entry()

func operation(kind: String) -> void:
	if view_id >= 0 and selected_id >= 0:
		request.emit({"kind": kind, "viewId": view_id, "entryId": selected_id})
