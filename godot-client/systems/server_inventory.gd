extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)
signal menu_requested(entry_id: int, point: Vector2)
signal presentation_status(phase: StringName)
signal backpack_search_changed(query: String)
const Caption = preload("res://systems/server_text.gd")
const Slot = preload("res://systems/inventory_slot.gd")
const DialogFont = preload("res://systems/native_data/large_dialog_font.gd")
const Repository = preload("res://systems/inventory_repository.gd")
const Images = preload("res://systems/runtime_image.gd")
const SceneHost = preload("res://systems/native_item_icon_panel_host.gd")
const BackpackOverview = preload("res://systems/inventory_backpack_overview.gd")
const LootWindow = preload("res://systems/inventory_loot_window.gd")
const TakeAllControls = preload("res://systems/inventory_take_all_controls.gd")
const LootPlacement=preload("res://systems/native_data/client_options_layout.gd").LootPlacement
var state: Dictionary = {}
var items: Dictionary = {}
var buttons: Dictionary = {}
var textures: Dictionary = {}
var scene_host
var backpack_scroll_icon_host
var store_icon_host
var scene_icon_source
var scene_icon_backend_selected:=false
var scene_icon_bindings: Dictionary={}
var scene_icon_sealed:=false
var scene_icon_failure:=""
var view_id := -1
var wanted := false
var cx_inventory := false
var alloy_notify := false
var deferred_window := false
var retain_backpack_on_close := false
var retained_backpack := false
var backpack_reopen_pending := false
var window_host: Node
var changing_visibility_parent := false
var native_icon_gate := false
var item_commands_enabled:=true
var selected := -1
var creature_slots := false
var combined_backpack:=false
var continuous_backpack:=false
var overview: BackpackOverview
var loot_window: LootWindow
var loot_placement: int=LootPlacement.DOCKED:
	set(value):
		if loot_placement==value: return
		loot_placement=value
		if wanted and has_combined_view(): render()
var equipment: Control
var repository
var container_box: VBoxContainer
var container_repository
var container_title: Label
var container_page: Label
var container_controls: Dictionary = {}
var take_all_controls: TakeAllControls
var take_all_view: Array = []
var notice: Label
var footer: Label
var ac: Label
var pages: Array = []
var drag_tab_timer: Timer
var drag_tab := -1
var click_pickup:=false:
	set(enabled):
		if not enabled and click_pickup and active_item_drag().get("clickPickup",false): cancel_item_drag()
		click_pickup=enabled
var click_tab_pressed:=false
var examine_mode := false
var item_controls: Dictionary = {}
var blocked_container_serial := -1
var blocked_store_generation := -1
var store_panel
var native_store
var layout_storage := ""
var native_equipment
var native_frame
var item_count_font_options
var item_count_fonts
func bind_item_count_font(label: Label) -> void:
	if not is_instance_valid(item_count_fonts) or not is_instance_valid(item_count_font_options): return
	var high_resolution := bool(item_count_font_options.values.get(DialogFont.KEY,DialogFont.DEFAULT))
	item_count_fonts.track_item_count(label)
	item_count_fonts.bind(label,DialogFont.font_name(high_resolution))

func unbind_item_count_font(label: Label) -> void:
	if is_instance_valid(item_count_fonts) and is_instance_valid(item_count_font_options): item_count_fonts.untrack_item_count(label)
var gold_owner
var barter_owner
var item_tooltips
var structural_key: Variant=null
var equipment_controls: Dictionary={}
var repository_controls: Dictionary={}
var backpack_search_enabled := false
var backpack_search_query := ""
var backpack_search_row: HBoxContainer
var backpack_search_input: LineEdit
var backpack_search_status: Label
var backpack_search_tabs: Array[Label] = []
var backpack_search_results: Array = []
var backpack_search_matches: Dictionary = {}
var backpack_search_counts := PackedInt32Array([0, 0, 0, 0, 0, 0])
var backpack_search_pages: Dictionary = {}
var backpack_search_checking := false
var backpack_search_selected := -1
var backpack_search_stock_heading_width := -1.0

func set_backpack_search_enabled(enabled: bool) -> void:
	if backpack_search_enabled == enabled: return
	backpack_search_enabled = enabled
	if enabled and not is_instance_valid(backpack_search_row):
		backpack_search_row = HBoxContainer.new()
		backpack_search_row.add_theme_constant_override("separation", 4)
		title_bar.add_child(backpack_search_row)
		title_bar.move_child(backpack_search_row, close_button.get_index())
		backpack_search_input = LineEdit.new()
		backpack_search_input.placeholder_text = "Search items"
		backpack_search_input.tooltip_text = "Search all backpack pages by item name. Enter jumps to the next match."
		backpack_search_input.max_length = 80
		backpack_search_input.clear_button_enabled = true
		backpack_search_input.keep_editing_on_text_submit = true
		backpack_search_input.custom_minimum_size.x = 100
		backpack_search_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		backpack_search_input.add_theme_font_size_override("font_size", 12)
		backpack_search_row.add_child(backpack_search_input)
		backpack_search_input.text_changed.connect(_edit_backpack_search)
		backpack_search_input.text_submitted.connect(func(_text: String): _jump_to_backpack_match())
		backpack_search_input.gui_input.connect(func(event: InputEvent):
			if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
				backpack_search_input.release_focus()
				get_viewport().set_input_as_handled())
		backpack_search_status = Label.new()
		backpack_search_status.add_theme_font_size_override("font_size", 10)
		backpack_search_row.add_child(backpack_search_status)
		for tab: Button in pages:
			var count := Label.new()
			count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			count.mouse_filter = Control.MOUSE_FILTER_IGNORE
			count.add_theme_font_size_override("font_size", 11)
			count.add_theme_color_override("font_outline_color", Color.BLACK)
			count.add_theme_constant_override("outline_size", 3)
			tab.add_child(count)
			count.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			backpack_search_tabs.append(count)
	if not enabled: _clear_backpack_search()
	_layout_backpack_search()
	_apply_backpack_search_style()

func _edit_backpack_search(value: String) -> void:
	var query := value.strip_edges().to_lower()
	if query == backpack_search_query: return
	backpack_search_query = query
	backpack_search_selected = -1
	backpack_search_changed.emit(query)

func _clear_backpack_search() -> void:
	if is_instance_valid(backpack_search_input):
		backpack_search_input.release_focus()
		backpack_search_input.clear()
	_edit_backpack_search("")
	update_backpack_search([], {}, false)

func _layout_backpack_search() -> void:
	if not is_instance_valid(backpack_search_row): return
	var shown: bool = backpack_search_enabled and not bool(state.get("store", {}).get("open", false))
	var frame_ready: bool = native_frame != null and native_frame.layout_ready
	var combined := is_instance_valid(overview) and overview.visible
	var parent: Control = overview.header if combined else native_frame.stage if frame_ready else title_bar
	if backpack_search_row.get_parent() != parent:
		backpack_search_row.reparent(parent, false)
		if not frame_ready and not combined: title_bar.move_child(backpack_search_row, close_button.get_index())
	if combined:
		var last := parent.get_child_count() - 1
		var search_index := last - 1 if overview.continuous_layout else last
		if backpack_search_row.get_index() != search_index: parent.move_child(backpack_search_row, search_index)
	if frame_ready:
		if backpack_search_stock_heading_width < 0.0:
			backpack_search_stock_heading_width = heading.size.x
		if not combined and shown:
			var right: float = close_button.position.x - 4.0
			var left := maxf(heading.position.x + 68.0, right - 181.0)
			backpack_search_row.position = Vector2(left, heading.position.y)
			backpack_search_row.size = Vector2(maxf(20.0, right - left), 20.0)
			heading.size.x = maxf(0.0, left - heading.position.x - 4.0)
		else:
			heading.size.x = backpack_search_stock_heading_width
	backpack_search_row.visible = shown

func update_backpack_search(rows: Array, page_receipts: Dictionary, checking: bool) -> void:
	if not is_instance_valid(backpack_search_row): return
	backpack_search_results.clear()
	backpack_search_matches.clear()
	backpack_search_counts.fill(0)
	backpack_search_pages = page_receipts.duplicate()
	backpack_search_checking = checking
	if not backpack_search_query.is_empty():
		for row: Dictionary in rows:
			if not str(row.name).contains(backpack_search_query): continue
			backpack_search_results.append(row)
			backpack_search_matches[int(row.id)] = true
			backpack_search_counts[int(row.page)] += 1
		if not backpack_search_matches.has(backpack_search_selected): backpack_search_selected = -1
	_apply_backpack_search_style()

func _jump_to_backpack_match() -> void:
	if backpack_reopen_pending or backpack_search_results.is_empty(): return
	var index := 0
	for i in backpack_search_results.size():
		if int(backpack_search_results[i].id) == backpack_search_selected:
			index = (i + 1) % backpack_search_results.size()
			break
	var target: Dictionary = backpack_search_results[index]
	backpack_search_selected = int(target.id)
	if has_continuous_view():
		overview.reveal_backpack_page(int(target.page), buttons.get(backpack_search_selected))
	elif not has_combined_view() and int(target.page) != int(state.get("page", -1)):
		_request_page(int(target.page))
	_apply_backpack_search_style()

func backpack_item_alpha(entry: int) -> float:
	if not backpack_search_enabled or backpack_search_query.is_empty() or not backpack_search_row.visible: return 1.0
	if items.get(entry, {}).get("channel") != "R": return 1.0
	return 1.0 if backpack_search_matches.has(entry) else 0.38

func _apply_backpack_search_style() -> void:
	if not is_instance_valid(backpack_search_row): return
	var active := backpack_search_row.visible and not backpack_search_query.is_empty()
	var confirmed := 0
	for index in pages.size():
		var known := bool(backpack_search_pages.get(index, false))
		if known: confirmed += 1
		var count := backpack_search_counts[index]
		var amount := str(count) if known else "?" if count == 0 else "%d+" % count
		var tab: Button = pages[index]
		backpack_search_tabs[index].text = amount
		backpack_search_tabs[index].visible = active
		var frame_ready: bool = native_frame != null and native_frame.layout_ready
		if not frame_ready: tab.text = "" if active else str(index + 1)
		tab.tooltip_text = "Backpack page %d" % (index + 1)
		if active: tab.tooltip_text += " (%s matches)" % amount
		if is_instance_valid(overview):
			overview.set_page_caption(index, amount if active else "")
	backpack_search_status.visible = active
	if active:
		backpack_search_status.text = "%d+" % backpack_search_results.size() if confirmed < 6 else str(backpack_search_results.size())
		var summary := "%d of 6 pages confirmed" % confirmed
		backpack_search_status.tooltip_text = "Checking backpack pages. " + summary if backpack_search_checking else summary
	var hosts := scene_icon_hosts()
	for host in hosts: host.begin_batch()
	for id: int in buttons:
		var button = buttons[id]
		if button.row.get("channel") != "R": continue
		var alpha := backpack_item_alpha(id)
		if not is_equal_approx(button.modulate.a, alpha):
			button.modulate.a = alpha
			if scene_icon_bindings.has(id): position_scene_icon(id)
		button.set_backpack_search_selected(active and id == backpack_search_selected)
	for host in hosts: host.end_batch()

func setup(storage: String = "user://native-menu-layout.cfg",window_key: String="inventory") -> void:
	if deferred_window:
		deferred_window=false
		_ready()
		set_process_input(true)
	window_host = get_parent()
	layout_storage = storage
	configure("Inventory", window_key, Vector2(80,95) if window_key=="inventory" else Vector2(560,95), storage)
	custom_minimum_size = Vector2(450, 660)
	equipment = Control.new()
	equipment.custom_minimum_size = Vector2(420, 240)
	content.add_child(equipment)
	ac = Label.new()
	ac.position = Vector2(85, 132)
	ac.mouse_filter = Control.MOUSE_FILTER_IGNORE
	equipment.add_child(ac)
	container_box = VBoxContainer.new()
	content.add_child(container_box)
	container_title = Label.new()
	container_box.add_child(container_title)
	var controls := HBoxContainer.new()
	container_box.add_child(controls)
	for definition in [["Previous", "previous"], ["Next", "next"], ["Close container", "close"]]:
		var button := Button.new()
		button.text = definition[0]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(func(): request.emit({"kind": "inventory-container", "viewId": view_id, "operation": definition[1]}))
		controls.add_child(button)
		container_controls[definition[1]] = button
	container_page = Label.new()
	controls.add_child(container_page)
	container_repository = Repository.new()
	container_repository.inventory = self
	container_repository.channel = "C"
	container_repository.columns = 7
	container_repository.rows = 5
	container_repository.custom_minimum_size = Vector2(280, 200)
	container_repository.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	container_box.add_child(container_repository)
	take_all_controls = TakeAllControls.new()
	container_box.add_child(take_all_controls)
	take_all_controls.setup()
	take_all_controls.requested.connect(request_take_all)
	container_box.hide()
	var row := HBoxContainer.new()
	content.add_child(row)
	repository = Repository.new()
	repository.inventory = self
	repository.custom_minimum_size = Vector2(400, 240)
	row.add_child(repository)
	var pager := VBoxContainer.new()
	row.add_child(pager)
	drag_tab_timer=Timer.new()
	drag_tab_timer.one_shot=true
	drag_tab_timer.wait_time=0.35
	drag_tab_timer.timeout.connect(_switch_drag_tab)
	add_child(drag_tab_timer)
	for page in 6:
		var button := Button.new()
		button.text = str(page + 1)
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_request_page.bind(page))
		button.mouse_entered.connect(func(): _hover_drag_tab(page))
		button.mouse_exited.connect(func():
			if drag_tab==page: drag_tab_timer.stop())
		pager.add_child(button)
		pages.append(button)
	footer = Label.new()
	content.add_child(footer)
	var actions := HBoxContainer.new()
	content.add_child(actions)
	for entry in [["Examine", "examine"], ["Use / equip", "activate"], ["Drop", "drop"]]:
		var button := Button.new()
		button.text = entry[0]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(func():
			if backpack_reopen_pending: return
			if entry[1]=="examine" and native_frame!=null and native_frame.layout_ready:
				examine_mode=not examine_mode; button.set_pressed_no_signal(examine_mode); return
			if selected >= 0: operation(selected, entry[1]))
		actions.add_child(button)
		item_controls[entry[1]] = button
	notice = Label.new()
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice.custom_minimum_size = Vector2(420, 30)
	notice.add_theme_font_size_override("font_size", 12)
	content.add_child(notice)
	close_requested.connect(close_inventory)
	reset()

func _ready() -> void:
	if deferred_window:
		window_host=get_parent()
		hide()
		set_process_input(false)
		return
	super._ready()
	if window_host==null: window_host=get_parent()
	get_viewport().size_changed.connect(func():
		if is_instance_valid(overview) and overview.is_visible_in_tree(): render())

func reset() -> void:
	alloy_notify=false
	_clear_backpack_search()
	cancel_item_drag()
	view_id = -1; selected = -1; wanted = false
	examine_mode=false
	blocked_container_serial = -1
	blocked_store_generation = -1
	if is_instance_valid(take_all_controls): update_take_all_controls(false, false, false, "")
	if is_instance_valid(store_panel): store_panel.reset()
	state.clear(); items.clear(); textures.clear(); buttons.clear()
	retire_scene_icons()
	structural_key=null
	equipment_controls.clear(); repository_controls.clear()
	if equipment != null:
		wipe(equipment); wipe(repository)
		wipe(container_repository)
		if is_instance_valid(loot_window):
			wipe(loot_window.repository)
			loot_window.hide()
		if is_instance_valid(overview):
			for repo in overview.repositories: wipe(repo)
		container_box.hide()
		equipment.show()
	hide()

func wipe(node: Node) -> void:
	for child in node.get_children():
		if child == ac or child.has_meta("native_inventory_art"): continue
		node.remove_child(child)
		child.queue_free()

func has_combined_view() -> bool:
	return (combined_backpack or continuous_backpack) and view_id>=0 and state.get("combinedBackpack",false)

func has_continuous_view() -> bool:
	return has_combined_view() and state.get("continuousBackpack", false) and is_instance_valid(overview) and overview.continuous_layout

func continuous_visible_pages() -> int:
	return overview.visible_backpack_pages if has_continuous_view() else 1

func cycle_continuous_page(direction: int) -> void:
	if has_continuous_view():
		overview.reveal_backpack_page(posmod(overview.first_visible_backpack_page() + direction, 6))

func can_retain_backpack() -> bool:
	return retain_backpack_on_close and visible and view_id >= 0 and scene_icon_sealed \
		and not state.get("combinedBackpack", false) and not state.get("store", {}).get("open", false) \
		and int(state.get("container", {}).get("ownerId", 2130706432)) == 2130706432 \
		and (native_frame == null or native_frame.layout_ready) \
		and scene_icon_failure.is_empty() and is_instance_valid(scene_host) and scene_host.presentation_ready()

func show_retained_backpack() -> bool:
	if not retained_backpack or not is_instance_valid(scene_host) or not scene_host.presentation_ready(): return false
	backpack_reopen_pending = true
	show()
	move_to_front()
	return true

func discard_retained_backpack() -> void:
	if retained_backpack: retire_scene_icons()

func set_visibility_parent(parent: Control) -> void:
	if parent == get_parent(): return
	# A GUI reveal changes presentation without ending the inventory lifetime.
	changing_visibility_parent = true
	# Retain the frame's painted buttons through their temporary tree exit
	# without resetting this draggable window's position or minimum size.
	if is_instance_valid(native_frame):
		native_frame.reparent_control(self, parent)
	else:
		reparent(parent, false)
	changing_visibility_parent = false
	# Icon hosts clear their models on tree exit. A reveal can move a
	# sealed view without a resize or another inventory update to rebuild it.
	if scene_icon_backend_selected:
		sync_scene_icon_host()

func open() -> void:
	if cx_inventory:
		if not wanted:
			wanted=true
			alloy_notify=true
			presentation_status.emit(&"open")
		return
	wanted = true
	presentation_status.emit(&"open")
	if not native_icon_gate: show(); move_to_front()
	if not has_combined_view() and not retained_backpack: notice.text = "Waiting for server inventory…"
	request.emit({"kind": "inventory-open"})

func present_received(opened: bool) -> void:
	# Server13/1 is a visibility instruction, not a user input to echo back.
	var changed := wanted != opened
	wanted = opened
	if cx_inventory:
		alloy_notify=false
		if changed: presentation_status.emit(&"server-open" if opened else &"server-close")
		return
	if deferred_window: return
	if changed: presentation_status.emit(&"server-open" if opened else &"server-close")
	if changed and not opened: _clear_backpack_search()
	if opened:
		if changed: discard_retained_backpack()
		# A server refresh can arrive while a complete view is already on screen.
		# Preserve that view while any replacement waits for its icon bindings.
		if not native_icon_gate:
			show()
			move_to_front()
		elif not visible:
			try_admit_scene_icons()
		return
	cancel_item_drag()
	retire_scene_icons()
	if is_instance_valid(loot_window): loot_window.hide()
	examine_mode = false
	hide()

func close_inventory() -> void:
	if cx_inventory:
		if wanted:
			wanted=false
			alloy_notify=true
			presentation_status.emit(&"close")
		return
	presentation_status.emit(&"close")
	_clear_backpack_search()
	cancel_item_drag()
	examine_mode=false
	blocked_container_serial = int(state.get("container", {}).get("serial", -1))
	blocked_store_generation = int(state.get("store", {}).get("generation", -1))
	if is_instance_valid(store_panel): store_panel.hide()
	if is_instance_valid(loot_window) and loot_window.floating: loot_window.hide()
	retained_backpack = can_retain_backpack()
	if retained_backpack: item_controls.examine.set_pressed_no_signal(false)
	backpack_reopen_pending = false
	wanted = false
	if not has_combined_view() and not retained_backpack: retire_scene_icons()
	hide()
	request.emit({"kind": "inventory-close"})

func receive(message: Dictionary) -> void:
	if deferred_window: return
	match message.kind:
		"inventory-closed":
			var serial := blocked_container_serial
			var store_generation := blocked_store_generation
			reset()
			blocked_container_serial = serial
			blocked_store_generation = store_generation
		"inventory-notice":
			notice.text = str(message.text)
			if has_continuous_view():
				notice.visible = not notice.text.is_empty()
				_refit_continuous_overview()
		"inventory-view":
			if not wanted:
				var store: Dictionary = message.get("store", {})
				var new_store: bool = store.get("open", false) and int(store.get("generation", -1)) > blocked_store_generation
				var container: Dictionary = message.get("container", {})
				var new_container := int(container.get("ownerId", 2130706432)) != 2130706432 and int(container.get("serial", -1)) > blocked_container_serial
				if not message.get("automatic", false) or not (new_store or new_container): return
				wanted = true
				if not native_icon_gate: show(); move_to_front()
			var drag:=active_item_drag()
			retained_backpack = false
			var retain_drag: bool=not drag.is_empty() and int(drag.viewId)==view_id and int(drag.entryId)==int(message.get("dragEntry",-1))
			if not drag.is_empty() and not retain_drag: cancel_item_drag()
			var selected_item: int = int(items[selected].itemId) if items.has(selected) else -1
			view_id = int(message.viewId)
			var old_container: Dictionary = state.get("container", {})
			var new_container: Dictionary = message.get("container", {})
			if old_container.get("serial") != new_container.get("serial") or old_container.get("ownerId") != new_container.get("ownerId"):
				update_take_all_controls(false, false, false, "")
			state = message.duplicate(true)
			items.clear(); textures.clear()
			# Keep the last complete icon image and its model instances while the
			# new view is installed. seal_scene_icon_view removes only departed items.
			scene_icon_bindings.clear(); scene_icon_sealed=false; scene_icon_failure=""
			for item in message.items: items[int(item.entryId)] = item
			if retain_drag:
				var carried: Dictionary=message.get("carriedDragRow",{})
				if not carried.is_empty(): items[int(carried.entryId)]=carried
				drag.viewId=view_id
			selected = -1
			for id in items:
				if int(items[id].itemId) == selected_item: selected = id; break
			render()
			if native_icon_gate and wanted and (not scene_icon_backend_selected or has_combined_view()):
				if is_instance_valid(scene_host): scene_host.move_to_front()
				if not visible or not has_combined_view():
					show(); move_to_front()
					if is_instance_valid(loot_window) and loot_window.floating and loot_window.visible: loot_window.move_to_front()
		"inventory-icon":
			if scene_icon_backend_selected: return
			if int(message.viewId) != view_id: return
			var texture: Texture2D = Images.png(str(message.image), 512)
			if texture == null: return
			textures[int(message.entryId)] = texture
			if buttons.has(int(message.entryId)):
				buttons[int(message.entryId)].set_icon(texture)

func _resize_overview() -> void:
	if not is_instance_valid(overview) or not overview.visible: return
	size=overview.get_combined_minimum_size()
	_clamp()
	if scene_icon_backend_selected: sync_scene_icon_host()

func _refit_continuous_overview() -> void:
	if not has_continuous_view(): return
	overview.fit_grids(equipment.custom_minimum_size, loot_window, loot_placement)
	for button in repository_controls.values():
		var grid: Control = button.get_parent()
		button.position = grid.item_position(button.row)
		button.size = grid.item_size(button.row)
	_resize_overview()

func _set_overview(active: bool) -> void:
	var frame_ready: bool=native_frame!=null and native_frame.layout_ready
	if active:
		if not is_instance_valid(overview):
			overview=BackpackOverview.new()
			add_child(overview)
			overview.setup(self)
			overview.minimum_size_changed.connect(_resize_overview)
			overview.backpack_scrolled.connect(_sync_backpack_scroll_icons)
		overview.set_continuous_layout(bool(state.get("continuousBackpack", false)))
		if overview.continuous_layout: _prepare_backpack_scroll_icon_host()
		window_column.hide()
		if frame_ready: native_frame.stage.hide()
		if equipment.get_parent()!=overview.equipment_host: equipment.reparent(overview.equipment_host,false)
		if notice.get_parent()!=overview.column: notice.reparent(overview.column,false)
		equipment.custom_minimum_size.x=native_equipment.definition.bounds.size.x if frame_ready else 420.0
		notice.custom_minimum_size=Vector2.ZERO
		overview.show()
		custom_minimum_size=Vector2.ZERO
	elif is_instance_valid(overview) and overview.visible:
		overview.hide()
		var old_parent: Control=native_frame.stage if frame_ready else content
		equipment.reparent(old_parent,false)
		notice.reparent(old_parent,false)
		equipment.custom_minimum_size.x=0.0 if frame_ready else 420.0
		if frame_ready: native_frame.stage.show()
		else:
			content.move_child(equipment,0)
			notice.custom_minimum_size=Vector2(420,30)
			custom_minimum_size=Vector2(450,660)
			window_column.show()
			size=custom_minimum_size

func equipment_layout(fallback: Array) -> Array:
	var rows: Array = native_equipment.rows(creature_slots) if native_equipment != null and native_equipment.layout_ready else fallback
	if creature_slots: return rows
	return rows.filter(func(row: Dictionary) -> bool: return int(row.slot) < 16384)

func render() -> void:
	if deferred_window: return
	if state.is_empty(): return
	var show_overview: bool=state.get("combinedBackpack",false)
	_set_overview(show_overview)
	var layouts := equipment_layout(state.layout)
	# Backpack page changes replace repository slots below; equipment and frame
	# controls retain the same structure and need no full-panel rebuild.
	var container: Dictionary = state.get("container", {})
	var stock_container_key: Array=[] if show_overview else [container.get("ownerId"),container.get("page")]
	var next_key:=hash([layouts,creature_slots,show_overview,stock_container_key,state.get("store",{}).get("open",false),native_frame.layout_ready if native_frame!=null else false])
	var rebuild: bool=structural_key!=next_key
	structural_key=next_key
	if rebuild:
		wipe(equipment); wipe(repository); wipe(container_repository); buttons.clear(); equipment_controls.clear(); repository_controls.clear()
		if is_instance_valid(loot_window): wipe(loot_window.repository)
		if is_instance_valid(overview):
			for repo in overview.repositories: wipe(repo)
	title = Caption.set_caption(heading, "Inventory" + (": " + str(state.title) if not str(state.title).is_empty() else ""))
	equipment.custom_minimum_size.y = 320 if creature_slots else 240
	if native_equipment!=null and native_equipment.layout_ready:
		equipment.custom_minimum_size.y=native_equipment.definition.bounds.size.y+(80 if creature_slots else 0)
		native_equipment.apply_label()
	var opened := int(container.get("ownerId", 2130706432)) != 2130706432
	_sync_loot_window(show_overview,opened,container)
	if show_overview and overview.continuous_layout:
		notice.hide()
	elif native_frame == null or not native_frame.layout_ready:
		notice.show()
	if show_overview: overview.fit_grids(equipment.custom_minimum_size,loot_window,loot_placement)
	container_box.visible = opened and not show_overview
	var store: Dictionary = state.get("store", {})
	equipment.visible = (show_overview or not opened) and not store.get("open", false)
	for key in ["activate", "drop"]: item_controls[key].visible = not store.get("open", false)
	if native_frame == null or not native_frame.layout_ready:
		Caption.set_caption(container_title, str(container.get("title", "Container")))
	container_page.text = "%s / %s" % [int(container.get("page", 0)) + 1, int(container.get("pageCount", 1))]
	for key in ["previous", "next"]: container_controls[key].disabled = int(container.get("pageCount", 1)) <= 1
	for layout in layouts:
		var item := {}
		for value in items.values():
			if value.channel == "I" and int(value.slot) == int(layout.slot): item = value; break
		var button=equipment_controls.get(int(layout.slot))
		var changed: bool=button==null or int(button.row.get("entryId",-1))!=int(item.get("entryId",-1))
		if button==null:
			button=Slot.new(); button.setup(self,item,int(layout.slot)); equipment_controls[int(layout.slot)]=button
			button.position=Vector2(layout.x,layout.y); button.size=Vector2(layout.w,layout.h); equipment.add_child(button)
		else:
			var old_id:=int(button.row.get("entryId",-1))
			if buttons.get(old_id)==button: buttons.erase(old_id)
			if changed:
				if native_equipment!=null: native_equipment.art.unbind(button.image)
				button.image.texture=null
			if show_overview and button.row==item: button.bound_view=view_id
			else: button.refresh_row(item,view_id)
		if item.is_empty(): button.tooltip_text = layout.label
		if native_equipment!=null and (rebuild or changed): native_equipment.bind_slot(button,layout)
		if item.has("entryId"): register_button(item, button)
	if ac.get_parent() == null: equipment.add_child(ac)
	ac.move_to_front()
	ac.text = "AC: " + (str(int(state.armorClass)) if state.armorClass != null else "—")
	var visible_rows: Dictionary={}
	var destinations: Dictionary={}
	for item in state.items:
		if item.channel not in ["R","C"]: continue
		var page: int=int(container.get("page",0)) if item.channel=="C" else int(state.page)
		var page_rows:=5 if item.channel=="C" else 6
		var item_page:=floori(float(item.y)/page_rows)
		var target=container_repository if item.channel=="C" else repository
		if item.channel=="C" and show_overview and opened: target=loot_window.repository
		if show_overview and item.channel=="R":
			if item_page<0 or item_page>=overview.repositories.size(): continue
			target=overview.repositories[item_page]
			if not target.fits_page(item): continue
		elif item_page!=page or item.channel=="C" and not opened: continue
		var entry:=int(item.entryId)
		visible_rows[entry]=item
		destinations[entry]=target
	for id in repository_controls.keys():
		var item: Dictionary=visible_rows.get(id,{})
		var target=destinations.get(id)
		var button: Control=repository_controls[id]
		if not item.is_empty() and button.get_parent()==target:
			var next_position: Vector2 = target.item_position(item)
			var next_size: Vector2 = target.item_size(item)
			if button.position.is_equal_approx(next_position) and button.size.is_equal_approx(next_size): continue
			if show_overview:
				button.position = next_position
				button.size = next_size
				continue
		if buttons.get(id)==button: buttons.erase(id)
		repository_controls.erase(id); button.get_parent().remove_child(button); button.queue_free()
	for item in visible_rows.values():
		var target = destinations[int(item.entryId)]
		var button=repository_controls.get(int(item.entryId))
		if button==null:
			button=Slot.new(); button.setup(self,item); repository_controls[int(item.entryId)]=button
			button.position=target.item_position(item); button.size=target.item_size(item); target.add_child(button)
			if native_frame!=null and (not is_instance_valid(loot_window) or target!=loot_window.repository): native_frame.decorate_item(button,target,item)
		elif show_overview and button.row==item: button.bound_view=view_id
		else: button.refresh_row(item,view_id)
		register_button(item, button)
	for index in pages.size(): pages[index].disabled = index == int(state.page)
	render_store(store)
	var summary: Dictionary = state.summary
	footer.text = "%s / %s lbs.                  GP: %s" % [str(int(summary.weight)) if summary.weight != null else "—", str(int(summary.capacity)) if summary.capacity != null else "—", str(int(summary.gold)) if summary.gold != null else "—"]
	notice.text = "Click or drag an item to select Buy / Sell." if store.get("open", false) else "Double-click: use / equip · Drag: move / equip · Right-click: actions"
	if show_overview:
		overview.synchronize()
		_resize_overview()
	elif native_frame!=null: native_frame.refresh()
	if backpack_search_enabled:
		_layout_backpack_search()
		_apply_backpack_search_style()
	if not item_commands_enabled:
		for control in item_controls.values():control.disabled=true
		notice.text=""
	_clamp()
	if scene_icon_backend_selected: sync_scene_icon_host()

func render_store(store: Dictionary) -> void:
	if store.get("open", false) and not is_instance_valid(store_panel):
		store_panel = preload("res://systems/server_store.gd").new()
		store_panel.setup(self, layout_storage)
		window_host.add_child(store_panel)
		if native_store!=null: native_store.attach(store_panel)
		_prepare_store_icon_host()
	if is_instance_valid(store_panel): store_panel.render(store)

func request_take_all() -> void:
	var container: Dictionary = state.get("container", {})
	request.emit({"kind":"inventory-take-all", "containerSerial":container.get("serial", -1), "targetId":container.get("ownerId", 2130706432)})

func update_take_all_controls(shown: bool, available: bool, active: bool, status: String) -> void:
	var next_view := [shown, available, active, status]
	if take_all_view == next_view: return
	take_all_view = next_view
	take_all_controls.refresh(shown, available, active, status)
	if is_instance_valid(loot_window): loot_window.take_all_controls.refresh(shown, available, active, status)

func _sync_loot_window(combined: bool, opened: bool, container: Dictionary) -> void:
	var continuous := combined and overview.continuous_layout
	if not combined or (not opened and (continuous or loot_placement != LootPlacement.INLINE)):
		if is_instance_valid(loot_window): loot_window.hide()
		return
	if not is_instance_valid(loot_window):
		loot_window=LootWindow.new()
		window_host.add_child(loot_window)
		loot_window.setup(self,layout_storage)
		loot_window.minimum_size_changed.connect(func():
			if has_continuous_view() and loot_window.visible and overview.body.vertical:
				_refit_continuous_overview())
		if not take_all_view.is_empty():
			loot_window.take_all_controls.callv("refresh", take_all_view)
		_prepare_loot_icon_host()
	var parent: Control=window_host
	if loot_placement == LootPlacement.DOCKED or (continuous and loot_placement == LootPlacement.INLINE):
		parent = overview.body
	elif loot_placement == LootPlacement.INLINE:
		parent = overview.inline_loot_host
	loot_window.attach(parent, loot_placement == LootPlacement.FLOATING)
	loot_window.set_compact_layout(continuous)
	loot_window.repository.cell_art = overview.cell_art if continuous else null
	loot_window.refresh(container)
	if not loot_window.visible:
		loot_window.show()
		if loot_window.floating: loot_window.move_to_front()

func register_button(item: Dictionary, button) -> void:
	var id := int(item.entryId)
	buttons[id] = button
	if not item_commands_enabled:button.disabled=true
	if not scene_icon_backend_selected and textures.has(id): button.set_icon(textures[id])
	if scene_icon_bindings.has(id):
		button.image.texture=null; button.caption.hide(); button.count.z_index=1
		position_scene_icon(id)

func install_native_icon(view: int,entry: int,texture: Texture2D) -> bool:
	if scene_icon_backend_selected or view!=view_id or texture==null or not items.has(entry): return false
	textures[entry]=texture
	if buttons.has(entry) and (not has_combined_view() or buttons[entry].image.texture!=texture): buttons[entry].set_icon(texture)
	return true

func configure_scene_icons(source) -> bool:
	scene_icon_backend_selected=true
	if is_instance_valid(scene_host) or not is_instance_valid(source): return false
	scene_icon_source=source
	scene_host=SceneHost.new(); scene_host.name="InventoryItemIconScene"
	add_child(scene_host); scene_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not scene_host.configure(source.pool):
		scene_icon_failure=str(scene_host.failure); return false
	resized.connect(sync_scene_icon_host)
	scene_host.presented.connect(func(_revision): try_admit_scene_icons())
	sync_scene_icon_host(); return true

func _prepare_loot_icon_host() -> void:
	if not scene_icon_backend_selected or not is_instance_valid(scene_icon_source): return
	var host:=SceneHost.new()
	loot_window.add_child(host)
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not host.configure(scene_icon_source.pool):
		scene_icon_failure=str(host.failure)
		host.queue_free()
		return
	loot_window.icon_host=host
	loot_window.resized.connect(sync_scene_icon_host)
	host.presented.connect(func(_revision): try_admit_scene_icons())

func _prepare_store_icon_host() -> void:
	if not scene_icon_backend_selected or not is_instance_valid(scene_icon_source): return
	var host:=SceneHost.new()
	host.name="MerchantItemIconScene"
	store_panel.add_child(host)
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not host.configure(scene_icon_source.pool):
		scene_icon_failure=str(host.failure)
		host.queue_free()
		return
	store_icon_host=host
	store_panel.resized.connect(sync_scene_icon_host)
	host.presented.connect(func(_revision): try_admit_scene_icons())

func _prepare_backpack_scroll_icon_host() -> void:
	if is_instance_valid(backpack_scroll_icon_host) or not scene_icon_backend_selected or not is_instance_valid(scene_icon_source): return
	var host := SceneHost.new()
	host.name = "BackpackScrollItemIconScene"
	overview.scroll_icon_clip.add_child(host)
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not host.configure(scene_icon_source.pool):
		scene_icon_failure = str(host.failure)
		host.queue_free()
		return
	backpack_scroll_icon_host = host

func _sync_backpack_scroll_icons() -> void:
	if not has_continuous_view() or not is_instance_valid(backpack_scroll_icon_host): return
	var host = backpack_scroll_icon_host
	host.begin_batch()
	for id in scene_icon_bindings:
		if items.get(id, {}).get("channel", "") == "R": position_scene_icon(int(id))
	host.end_batch()

func _continuous_backpack_item_hidden(entry: int) -> bool:
	if not has_continuous_view(): return false
	var item: Dictionary = items.get(entry, {})
	return item.get("channel", "") == "R" and not (int(overview.visible_backpack_pages) & (1 << (int(item.y) / 6)))

func scene_icon_hosts() -> Array:
	var hosts: Array=[]
	if is_instance_valid(scene_host): hosts.append(scene_host)
	if is_instance_valid(backpack_scroll_icon_host): hosts.append(backpack_scroll_icon_host)
	if is_instance_valid(loot_window) and is_instance_valid(loot_window.icon_host): hosts.append(loot_window.icon_host)
	if is_instance_valid(store_icon_host): hosts.append(store_icon_host)
	return hosts

func scene_icon_host_for(entry: int):
	var channel := str(items.get(entry, {}).get("channel", ""))
	if channel == "M": return store_icon_host
	if channel == "R" and has_continuous_view(): return backpack_scroll_icon_host
	if is_instance_valid(loot_window) and buttons.has(entry) and buttons[entry].get_parent()==loot_window.repository: return loot_window.icon_host
	return scene_host

func retire_scene_icons() -> void:
	for host in scene_icon_hosts(): host.clear()
	scene_icon_bindings.clear(); scene_icon_sealed=false; scene_icon_failure=""
	retained_backpack = false
	backpack_reopen_pending = false

func sync_scene_icon_host() -> void:
	for host in scene_icon_hosts():
		var panel_size: Vector2=host.get_parent().size
		var pixels:=Vector2i(maxi(2,roundi(panel_size.x)),maxi(2,roundi(panel_size.y)))
		if host.viewport!=null and host.viewport.size!=pixels: host.resize_panel(panel_size)
	for id in scene_icon_bindings: position_scene_icon(int(id))
	try_admit_scene_icons()

func position_scene_icon(entry: int) -> bool:
	if not buttons.has(entry) or not scene_icon_bindings.has(entry): return false
	var host=scene_icon_host_for(entry)
	if not is_instance_valid(host): return false
	if _equipment_icon_hidden(entry) or _continuous_backpack_item_hidden(entry):
		host.unbind_slot(str(entry))
		return true
	var row: Dictionary=scene_icon_bindings[entry]
	var button=buttons[entry]
	var local: Vector2=button.native_icon_center if button.native_icon_center!=null else button.size*0.5
	var anchor: Vector2=host.get_global_transform().affine_inverse()*(button.get_global_transform()*local)
	row.anchor=anchor; scene_icon_bindings[entry]=row
	# bind_slot reuses an unchanged model, repositions a moved one, or replaces
	# an item whose visual resource changed without clearing the whole panel.
	return host.bind_slot(str(entry),str(row.key),row.bundle,anchor,backpack_item_alpha(entry))

func install_scene_icon(view: int,entry: int,key: String,bundle: Dictionary) -> bool:
	if view!=view_id or not is_instance_valid(store_icon_host if cx_inventory else scene_host) or not items.has(entry) or key.is_empty() or bundle.is_empty(): return false
	scene_icon_bindings[entry]={"key":key,"bundle":bundle}
	if buttons.has(entry):
		buttons[entry].image.texture=null; buttons[entry].caption.hide()
		buttons[entry].count.z_index=1
		if not position_scene_icon(entry):
			var host=scene_icon_host_for(entry)
			scene_icon_failure=str(host.failure) if is_instance_valid(host) else "Item icon panel is unavailable"
			return false
	return true

func seal_scene_icon_view(expected: int) -> void:
	if scene_icon_bindings.size()!=expected:
		scene_icon_failure="Original item icon scene is incomplete (%d/%d)"%[scene_icon_bindings.size(),expected]
	for host in scene_icon_hosts():
		for binding_id in host.slots.keys():
			if not scene_icon_bindings.has(int(binding_id)) or scene_icon_host_for(int(binding_id))!=host: host.unbind_slot(str(binding_id))
		if not scene_icon_failure.is_empty(): host.presentation.visible=false
	scene_icon_sealed=true; try_admit_scene_icons()

func try_admit_scene_icons() -> void:
	if cx_inventory: return
	if retained_backpack or not scene_icon_sealed or not wanted or view_id<0: return
	if not is_instance_valid(scene_host) or not scene_icon_failure.is_empty():
		if not visible: presentation_status.emit(&"icon-bindings-unavailable")
		return
	for id in scene_icon_bindings:
		if not buttons.has(id) or _equipment_icon_hidden(id) or _continuous_backpack_item_hidden(id): continue
		var host=scene_icon_host_for(id)
		if not is_instance_valid(host) or not host.binding_ready(str(id)):
			if not visible: presentation_status.emit(&"waiting-for-icon-draw")
			return
	# The frame art is a later sibling of the host. Put the transparent icon
	# image above it so its dark overlay cannot tint the models or cover hover.
	for host in scene_icon_hosts(): host.move_to_front()
	backpack_reopen_pending = false
	if not has_combined_view(): show(); move_to_front()

func _equipment_icon_hidden(entry: int) -> bool:
	if not buttons.has(entry) or buttons[entry].slot <= 0: return false
	# The icon viewport is a sibling of the equipment controls. Follow the
	# panel's local visibility even while the inventory awaits its first draw.
	return not equipment.visible or (is_instance_valid(overview) and overview.visible and not overview.equipment_host.visible)

func select_item(id: int) -> void:
	if backpack_reopen_pending or cx_inventory and not items.has(id): return
	if examine_mode and items.has(id):
		examine_mode=false
		if item_controls.has("examine"): item_controls.examine.set_pressed_no_signal(false)
		if is_instance_valid(overview): overview.examine.set_pressed_no_signal(false)
		operation(id,"examine"); return
	selected = id
	if is_instance_valid(notice) and items.has(id): notice.text = str(items[id].name)
	if is_instance_valid(store_panel) and state.get("store", {}).get("open", false): store_panel.select_item(id)

func operation(id: int, action: String, fields: Dictionary = {}) -> void:
	if not item_commands_enabled or backpack_reopen_pending: return
	if not wanted or view_id < 0 or not items.has(id): return
	if state.get("store", {}).get("open", false) and action != "examine": select_item(id); return
	var message := {"kind": "inventory-activate" if action == "activate" else "inventory-action", "viewId": view_id, "entryId": id, "operation": action}
	message.merge(fields)
	request.emit(message)

func item_menu(id: int, point: Vector2) -> void:
	if not item_commands_enabled or backpack_reopen_pending: return
	select_item(id)
	menu_requested.emit(id, point)

func can_drop(data: Variant, slot: int) -> bool:
	if not wanted or not item_commands_enabled or backpack_reopen_pending: return false
	if not data is Dictionary or data.get("kind") != "native-inventory-item" or int(data.get("viewId", -1)) != view_id or not items.has(int(data.get("entryId", -1))): return false
	if int(data.get("dragOwner",get_instance_id()))!=get_instance_id(): return false
	var item: Dictionary = items[int(data.entryId)]
	if state.get("store", {}).get("open", false) and slot != 0: return false
	return not item.pending and (slot == 0 or (int(item.slotMask) & slot) != 0)

static func stack_merge_available(source: Dictionary, target: Dictionary) -> bool:
	var maximum := int(target.get("maxStack", 0))
	var target_count := int(target.get("stack", 0))
	return source.get("channel") == "R" and target.get("channel") == "R" \
		and source.get("entryId") != target.get("entryId") \
		and int(source.get("baseItem", -1)) >= 0 and source.get("baseItem") == target.get("baseItem") \
		and maximum > 1 and int(source.get("stack", 0)) > 0 \
		and target_count > 0 and target_count < maximum \
		and not source.get("pending", false) and not target.get("pending", false)

func can_merge_stack(data: Dictionary, target: Dictionary) -> bool:
	return has_continuous_view() and not state.get("store", {}).get("open", false) \
		and can_drop(data, 0) and stack_merge_available(items[int(data.entryId)], target)

func can_shortcut(data: Dictionary) -> bool:
	if not can_drop(data,0): return false
	var item: Dictionary = items[int(data.entryId)]
	return item.get("channel", "") in ["R", "I"]

func drop_slot(data: Dictionary, slot: int) -> void:
	if can_drop(data,slot): operation(int(data.entryId), "equip", {"slot": slot})

func active_item_drag() -> Dictionary:
	if not is_inside_tree() or not get_viewport().gui_is_dragging(): return {}
	var data: Variant=get_viewport().gui_get_drag_data()
	if data is Dictionary and data.get("kind")=="native-inventory-item" and int(data.get("dragOwner",-1))==get_instance_id(): return data
	return {}

func can_click_pickup() -> bool:
	return click_pickup and item_commands_enabled and not examine_mode and not state.get("store",{}).get("open",false)

func _input(event: InputEvent) -> void:
	super._input(event)
	if event is InputEventMouseButton and is_visible_in_tree() and has_continuous_view() and overview.scroll_held_item(event):
		get_viewport().set_input_as_handled()
		return
	if not click_pickup and not click_tab_pressed: return
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if not event.pressed:
			if click_tab_pressed:
				click_tab_pressed=false
				get_viewport().set_input_as_handled()
			return
		click_tab_pressed=false
		var drag:=active_item_drag()
		if not drag.get("clickPickup",false): return
		var viewport:=get_viewport()
		# Consume the press so a destination button cannot also activate.
		# Godot still routes mouse-up through its normal drop handling.
		viewport.set_input_as_handled()
		var hovered:=viewport.gui_get_hovered_control()
		var tab:=pages.find(hovered)
		if tab>=0:
			click_tab_pressed=true
			if tab!=int(state.get("page",-1)) and can_drop(drag,0): _request_page(tab)
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode==KEY_ESCAPE and active_item_drag().get("clickPickup",false):
		cancel_item_drag()
		get_viewport().set_input_as_handled()

func _request_page(page: int) -> void:
	if backpack_reopen_pending: return
	request.emit({"kind":"inventory-page","viewId":view_id,"page":page})

func cancel_item_drag() -> void:
	if is_instance_valid(drag_tab_timer): drag_tab_timer.stop()
	if not active_item_drag().is_empty(): get_viewport().gui_cancel_drag()

func _hover_drag_tab(page: int) -> void:
	var drag:=active_item_drag()
	if drag.get("clickPickup",false) or not can_drop(drag,0) or int(state.get("page",-1))==page or state.get("store",{}).get("open",false): return
	drag_tab=page
	drag_tab_timer.start()

func _switch_drag_tab() -> void:
	var drag:=active_item_drag()
	if drag_tab>=0 and not drag.get("clickPickup",false) and pages[drag_tab].is_hovered() and can_drop(drag,0) and int(state.get("page",-1))!=drag_tab:
		_request_page(drag_tab)

func _exit_tree() -> void:
	if changing_visibility_parent: return
	if is_instance_valid(store_panel): store_panel.queue_free()
	if is_instance_valid(loot_window) and loot_window.floating: loot_window.queue_free()

func blocks_pointer(point: Vector2) -> bool:
	return (is_visible_in_tree() and (get_global_transform_with_canvas()*Rect2(Vector2.ZERO,size)).has_point(point)) or (is_instance_valid(store_panel) and store_panel.is_visible_in_tree() and store_panel.blocks_pointer(point)) or (is_instance_valid(loot_window) and loot_window.is_visible_in_tree() and loot_window.get_global_rect().has_point(point))
