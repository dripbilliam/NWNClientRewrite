extends CanvasLayer
const Numbers=preload("res://systems/native_data/game_numbers.gd")
const MenuStyle=preload("res://systems/native_client_menu_style.gd")
const JOIN_DIALOG_WIDTH := 430.0
const JOIN_DIALOG_SCREEN_MARGIN := 16.0

signal request(message: Dictionary)
signal creation_requested
signal resource_progress(value: Dictionary)
var connection := 0
var state: Dictionary = {}
var panel: PanelContainer
var choices: ItemList
var preview: Label
var message: Label
var download_label: Label
var download_bar: ProgressBar
var join_button: Button
var play_button: Button
var create_button: Button
var cancel_button: Button
var disconnect_button: Button
var export_button: Button
var save_on_disconnect: CheckBox
var keys: Array[String] = []
var displayed_choice_rows: Array=[]
var last_auto_join := -1
var last_auto_choose := -1
var last_auto_play := -1
var preferred_auto_key := "installed:wizard.bic"
var window_column: VBoxContainer
var native_chooser
var native_catalog
var native_base_only:=false
var native_frontend:=false
var alloy := false
var connect_status
var native_wait: VBoxContainer
var native_wait_style: StyleBoxFlat
var native_wait_heading: Label
var native_wait_text: Label
var native_wait_cancel: Button
var native_sync_bar: ProgressBar
var native_prepared_at:=-1
var native_selection: Dictionary={}
var native_serial:=0
var native_preview
var preferences=preload("res://systems/native_data/character_lobby_preferences.gd").new()
var dialog_font_options
var local_catalog
var picker
var render_cloaks_query: Callable
var appearance_cache=preload("res://systems/native_data/character_appearance_cache.gd").new()
var appearance_identity: Array=[]
var appearance_connection:=-1
var confirmation
var confirmation_catalog
var delete_lease: Dictionary={}
var delete_serial:=0
var post_delete_index:=-1
var local_notice:=""

func _ready() -> void:
	local_catalog=preload("res://systems/native_local_character_catalog.gd").new(); add_child(local_catalog); local_catalog.completed.connect(func():
		_refresh_chooser()
		if is_instance_valid(picker): picker.sync()
		settle_local_delete())
	native_preview=preload("res://systems/native_character_preview.gd").new(); add_child(native_preview); native_preview.completed.connect(func():
		if alloy:
			_refresh_chooser()
			return
		preview.text=_preview(record_preview())
		if is_instance_valid(native_chooser): native_chooser.preview_signature=""; native_chooser.sync()
		if is_instance_valid(picker): picker.sync())
	layer = 20
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	panel = PanelContainer.new()
	panel.custom_minimum_size = Vector2(760, 550)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.035, 0.04, 0.98)
	style.border_color = Color(0.65, 0.56, 0.32)
	style.set_border_width_all(1)
	style.set_content_margin_all(18)
	panel.add_theme_stylebox_override("panel", style)
	root.add_child(panel)
	if alloy:
		# Only the separate NWSync downloader uses this container.
		panel.hide()
		native_frontend = true
		native_base_only = true
		get_viewport().size_changed.connect(_place)
		state = {"phase":"menu", "canJoin":false}
		return
	var column := VBoxContainer.new(); window_column=column
	panel.add_child(column)
	var heading := Label.new()
	heading.text = "Multiplayer · Characters"
	heading.add_theme_font_size_override("font_size", 24)
	column.add_child(heading)
	message = Label.new()
	message.text = "127.0.0.1:5121 · Existing protected login\nConnect, choose a local or server character, then Play."
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.custom_minimum_size = Vector2(700, 65)
	column.add_child(message)
	download_label = Label.new(); download_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(download_label)
	download_bar = ProgressBar.new(); download_bar.custom_minimum_size = Vector2(700,20); download_bar.show_percentage = false
	column.add_child(download_bar)
	var row := HBoxContainer.new()
	column.add_child(row)
	choices = ItemList.new()
	choices.custom_minimum_size = Vector2(310, 310)
	choices.item_selected.connect(_choose)
	row.add_child(choices)
	preview = Label.new()
	preview.custom_minimum_size = Vector2(375, 310)
	preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(preview)
	save_on_disconnect = CheckBox.new()
	save_on_disconnect.text = "Save character when disconnecting"
	save_on_disconnect.button_pressed = true
	save_on_disconnect.focus_mode = Control.FOCUS_NONE
	column.add_child(save_on_disconnect)
	var buttons := HBoxContainer.new()
	column.add_child(buttons)
	join_button = _button("Connect to local server", func(): _send({"kind": "lobby-join"}))
	buttons.add_child(join_button)
	play_button = _button("Play selected", _play)
	buttons.add_child(play_button)
	create_button = _button("Create character", request_create)
	buttons.add_child(create_button)
	export_button = _button("Export character", func(): _send({"kind": "lobby-export"}))
	buttons.add_child(export_button)
	disconnect_button = _button("Disconnect", func(): _send({"kind": "lobby-disconnect", "saveCharacter": save_on_disconnect.button_pressed and can_save()}))
	buttons.add_child(disconnect_button)
	cancel_button = _button("Cancel connection", func(): _send({"kind":"lobby-cancel-join"}))
	column.add_child(cancel_button)
	column.add_child(_button("Return to game", func(): panel.hide()))
	get_viewport().size_changed.connect(_place)
	_place()
	apply_state({"connection": 0, "state": {"phase": "menu", "canJoin": false}})

func _button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(callback)
	return button

func _place() -> void:
	if not is_instance_valid(panel) or not is_inside_tree(): return
	var dimensions := get_viewport().get_visible_rect().size
	if is_instance_valid(native_wait) and native_wait.visible:
		var width := minf(JOIN_DIALOG_WIDTH, maxf(1.0, dimensions.x - 2.0 * JOIN_DIALOG_SCREEN_MARGIN))
		panel.custom_minimum_size = Vector2(width, 0.0)
		panel.size = Vector2(width, panel.get_combined_minimum_size().y)
		panel.position = ((dimensions - panel.size) * 0.5).max(Vector2.ZERO)
		return
	panel.position = ((dimensions - panel.get_combined_minimum_size()) * 0.5).max(Vector2.ZERO if is_instance_valid(native_chooser) and native_chooser.visible else Vector2(0,70))

func _send(value: Dictionary) -> void:
	value["connection"] = connection
	request.emit(value)

func _choose(index: int) -> void:
	if index >= 0 and index < keys.size() and can_select():
		_send({"kind": "lobby-choose", "key": keys[index]})

func _play() -> void:
	if not native_selection.is_empty(): return
	var selected: Variant = state.get("selected")
	var visible_keys: Array=picker.row_keys if is_instance_valid(picker) else native_chooser.row_keys if is_instance_valid(native_chooser) else keys
	if selected != null and can_select() and visible_keys.has(selected):
		if is_instance_valid(picker) and is_instance_valid(picker.stage):
			picker.stage.arm_preview_handoff(connection,str(selected))
		_send({"kind": "lobby-play", "key": str(selected)})

func resume_lobby() -> void:
	if alloy: _apply_alloy_state({}, str(state.get("phase", "")))
	else: panel.show()

func selecting_character() -> bool:
	return state.get("phase") in ["character-selection", "character-rejected"] and not state.get("creating", false)

func _chooser_active() -> bool:
	if not alloy: return panel.visible
	return selecting_character() and is_instance_valid(native_chooser) and native_chooser.visible and native_chooser.is_current()

func _refresh_chooser() -> void:
	if not is_instance_valid(native_chooser): return
	if alloy: native_chooser.refresh()
	else: native_chooser.sync()

func request_create() -> void:
	if not state.get("canCreate", false): return
	if alloy:
		if not _chooser_active(): return
		native_selection.clear()
		native_chooser.leave_for_creation()
	else: panel.hide()
	creation_requested.emit()

func _apply_alloy_state(value: Dictionary, phase: String) -> void:
	var selecting := selecting_character()
	# A lobby update can precede the server's creating acknowledgement.
	var gameplay=get_tree().get("gameplay_ui")
	if selecting and is_instance_valid(gameplay) and gameplay.creator.phase!="closed": selecting=false
	# Only disclosed keys are eligible. No ItemList, selected index or
	# display label mirrors either the server selection or its preview.
	keys.clear()
	if selecting:
		for row in state.get("choices", []): keys.append(str(row.key))
	else:
		native_selection.clear()
		if native_chooser.visible: native_chooser.dismiss()
	if is_instance_valid(confirmation) and confirmation.visible and (not selecting or not confirmation.is_current()):
		confirmation.dismiss()
		delete_lease.clear()
	native_preview.observe(connection, state.get("selected"), state.get("preview"), selecting and native_catalog != null)
	if phase == "resources":
		show_sync_wait()
		var progress: Variant = state.get("resourceProgress")
		if progress is Dictionary:
			resource_progress.emit({"connection":connection, "phase":progress.get("phase"),
				"completed":int(progress.get("completed", 0)), "total":int(progress.get("total", 0)),
				"downloadedBytes":int(progress.get("downloadedBytes", 0)),
				"canCancel":state.get("canCancelJoin", false), "canPlay":state.get("canSelect", false)})
		return
	if is_instance_valid(native_wait): native_wait.hide()
	panel.hide()
	if phase in ["connecting", "resources-unavailable"] or (selecting and native_catalog == null):
		connect_status.show_status()
		return
	if connect_status.visible: connect_status.dismiss()
	if selecting:
		if not native_chooser.visible: native_chooser.show_chooser()
		else: native_chooser.refresh()
		finish_native_selection()
		settle_local_delete()
	if value.get("auto", false): _auto()

func bind_chooser(text, catalog, cache_path: String) -> void:
	if not alloy or native_catalog == catalog or not selecting_character(): return
	native_catalog = catalog
	native_base_only = false
	native_preview.language = int(text.base.language)
	if is_instance_valid(confirmation):
		confirmation.close()
		confirmation.queue_free()
		delete_lease.clear()
	confirmation = load("res://tools/alloy/cx_character_confirmation.gd").new()
	add_child(confirmation)
	confirmation.setup(get_tree(), get_tree()._alloy_renderer)
	confirmation.answered.connect(confirm_delete)
	native_chooser.bind_data(text, catalog, cache_path)
	_apply_alloy_state({}, str(state.phase))

func apply_state(value: Dictionary) -> void:
	var previous_phase := str(state.get("phase", ""))
	var connection_changed:=connection!=int(value.connection)
	if connection_changed:
		native_selection.clear(); delete_lease={}; post_delete_index=-1
		if is_instance_valid(confirmation): confirmation.dismiss()
	connection = int(value.connection)
	state = value.state
	if value.get("localCharacterRoots") is Array: local_catalog.configure(value.localCharacterRoots)
	local_catalog.observe(connection,state.get("choices",[]))
	var phase := str(state.get("phase", "menu"))
	# These transitions retire the chooser. It can stay allocated to reuse its artwork.
	if preferences.chooser_preview!=null and (connection_changed or phase in ["playing","menu","closed"]):
		if not preferences.save_chooser_preview(): push_warning(preferences.failure)
	if phase=="playing":
		var scope:=appearance_cache.identity(state)
		if not scope.is_empty(): appearance_identity=scope; appearance_connection=connection
	if alloy:
		_apply_alloy_state(value, phase)
		return
	var endpoint = state.get("endpoint")
	var address := "%s:%s" % [endpoint.host, int(endpoint.port)] if endpoint is Dictionary else "127.0.0.1:5121"
	message.text = "%s · %s%s\n%s" % [address, phase, " · Working…" if state.get("busy", false) else "", state.get("error", "")]
	var progress: Variant = state.get("resourceProgress")
	var loading: bool = phase == "resources" and progress is Dictionary
	download_label.visible = loading; download_bar.visible = loading
	if loading:
		var total := int(progress.get("total",0)); var completed := int(progress.get("completed",0)); var bytes := int(progress.get("downloadedBytes",0))
		download_bar.indeterminate = progress.get("phase") == "server-manifest" or total == 0
		download_bar.max_value = maxi(1,total); download_bar.value = completed
		download_label.text = "Reading server content manifest…" if progress.get("phase") == "server-manifest" else "%s · %s / %s resources · %.1f MiB received" % ["Downloading server content" if bytes > 0 else "Checking cached server content",completed,total,bytes/1048576.0]
		resource_progress.emit({"connection":connection,"phase":progress.get("phase"),"completed":completed,"total":total,"downloadedBytes":bytes,"canCancel":state.get("canCancelJoin",false),"canPlay":state.get("canSelect",false)})
	var visible_rows: Array=[]
	var next_keys: Array[String]=[]
	var selected_index: int=-1
	var selected_key: Variant=state.get("selected")
	for row in state.get("choices", []):
		next_keys.append(str(row.key))
		visible_rows.append([next_keys[-1],str(row.label)])
		if row.key==selected_key: selected_index=next_keys.size()-1
	if visible_rows!=displayed_choice_rows:
		displayed_choice_rows=visible_rows
		keys=next_keys
		choices.clear()
		for row in visible_rows: choices.add_item(row[1])
	var selected_items:=choices.get_selected_items()
	if selected_index>=0:
		if selected_items.size()!=1 or selected_items[0]!=selected_index: choices.select(selected_index)
	elif not selected_items.is_empty(): choices.deselect_all()
	choices.mouse_filter = Control.MOUSE_FILTER_STOP
	cancel_button.visible = state.get("canCancelJoin", false)
	cancel_button.disabled = not state.get("canCancelJoin", false)
	join_button.disabled = not state.get("canJoin", false)
	play_button.disabled = not state.get("canSelect", false) or state.get("selected") == null
	create_button.disabled = not state.get("canCreate", false)
	disconnect_button.disabled = not state.get("connected", false) or phase == "disconnecting"
	save_on_disconnect.visible = can_save()
	export_button.disabled = phase not in ["playing", "area-loading"] or state.get("busy", false)
	native_preview.observe(connection,state.get("selected"),state.get("preview"),phase in ["character-selection","character-rejected"])
	preview.text = _preview(record_preview())
	call_deferred("_place")
	if state.get("creating", false) or native_frontend and phase in ["menu","disconnecting","closed"]: panel.hide()
	elif phase not in ["playing", "area-loading", "character"]:
		panel.show()
	elif phase != previous_phase:
		panel.hide()
	sync_native()
	finish_native_selection()
	if value.get("auto", false):
		_auto()

func prepare_native_frontend(painter,text,catalog,cache_path: String) -> void:
	native_frontend=true
	if not is_instance_valid(native_chooser): configure_native(painter,text,catalog,cache_path,true)
func configure_native(painter,text,catalog,cache_path: String,base_only: bool=false,_icon_names: Array=[]) -> void:
	if is_instance_valid(native_chooser) and native_catalog==catalog and native_base_only==base_only:
		return
	native_preview.language=int(text.base.language)
	native_preview.observe(connection,state.get("selected"),state.get("preview"),str(state.get("phase","")) in ["character-selection","character-rejected"])
	if is_instance_valid(native_chooser):
		if native_catalog!=catalog or native_base_only!=base_only:
			native_catalog=catalog; native_base_only=base_only
			native_chooser.hide()
			native_chooser.bind_data(text,catalog,cache_path,painter.art)
			print("NATIVE_CHOOSER_DATA_BOUND base_only=",base_only," ticks_ms=",Time.get_ticks_msec())
			sync_native()
		return
	configure_confirmation(painter,text,catalog,cache_path)
	native_catalog=catalog; native_base_only=base_only
	native_chooser=preload("res://systems/native_character_lobby.gd").new(); panel.add_child(native_chooser)
	native_chooser.configure(self,painter,text,catalog,cache_path); native_chooser.prepared.connect(sync_native); native_chooser.artwork_ready.connect(native_art_ready)
	print("NATIVE_CHOOSER_PREPARE base_only=",base_only," ticks_ms=",Time.get_ticks_msec())
	if not panel.visibility_changed.is_connected(native_panel_visibility): panel.visibility_changed.connect(native_panel_visibility)
	sync_native()
func native_panel_visibility() -> void:
	if not panel.visible: native_selection.clear()
func native_art_ready() -> void:
	native_prepared_at=Time.get_ticks_msec(); print("NATIVE_CHOOSER_READY base_only=",native_base_only," ticks_ms=",native_prepared_at); sync_native()
func _build_native_wait() -> void:
	native_wait_style = MenuStyle.flat(Color("090b09"), MenuStyle.GOLD, 16)
	native_wait = VBoxContainer.new()
	native_wait.add_theme_constant_override("separation", 10)
	panel.add_child(native_wait)
	native_wait_heading = Label.new()
	native_wait_heading.add_theme_color_override("font_color", MenuStyle.PICKER_GOLD)
	native_wait_heading.add_theme_font_size_override("font_size", 18)
	native_wait.add_child(native_wait_heading)
	native_wait_text = Label.new()
	native_wait_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	native_wait.add_child(native_wait_text)
	native_sync_bar = ProgressBar.new()
	native_sync_bar.show_percentage = false
	native_sync_bar.custom_minimum_size.y = 10.0
	native_sync_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	native_wait.add_child(native_sync_bar)
	native_wait_cancel = _button("Cancel", func():
		if state.get("canCancelJoin",false): _send({"kind":"lobby-cancel-join"})
		elif state.get("connected",false) and not state.get("busy",false): _send({"kind":"lobby-disconnect","saveCharacter":false}))
	native_wait_cancel.custom_minimum_size = Vector2(116, 32)
	native_wait_cancel.size_flags_horizontal = Control.SIZE_SHRINK_END
	native_wait.add_child(native_wait_cancel)
	panel.minimum_size_changed.connect(func():
		if native_wait.visible: _place())

func _open_native_wait(heading: String) -> void:
	if is_instance_valid(native_chooser) and native_chooser.visible:
		if alloy: native_chooser.dismiss()
		else: native_chooser.hide()
	if is_instance_valid(picker): picker.hide()
	if not is_instance_valid(native_wait): _build_native_wait()
	if is_instance_valid(window_column): window_column.hide()
	native_wait.theme = MenuStyle.for_tree(get_tree())
	panel.add_theme_stylebox_override("panel", native_wait_style)
	native_wait_heading.text = heading
	native_wait_cancel.disabled = not state.get("canCancelJoin",false) and (not state.get("connected",false) or state.get("busy",false))
	native_wait.show()

func show_native_wait() -> void:
	_open_native_wait("Character selection")
	native_wait_text.text = "Preparing character selection…"
	if is_instance_valid(native_chooser) and not native_chooser.failure.is_empty():
		native_wait_text.text = "Character selection unavailable: " + native_chooser.failure
	native_sync_bar.hide()
	_place()

func show_sync_wait() -> void:
	if is_instance_valid(connect_status) and state.get("phase") != "resources":
		# This includes the interval between browser submit and the first
		# authoritative lobby receipt. Only that receipt can enable Cancel.
		if is_instance_valid(native_wait): native_wait.hide()
		if is_instance_valid(native_chooser) and native_chooser.visible: native_chooser.dismiss()
		if is_instance_valid(picker): picker.hide()
		panel.hide()
		connect_status.show_status()
		return
	if alloy and connect_status.visible: connect_status.dismiss()
	panel.show()
	_open_native_wait("Joining server")
	var phase := str(state.get("phase",""))
	native_sync_bar.visible = phase == "resources"
	if phase == "resources-unavailable":
		native_wait_text.text = str(state.get("error",""))
		if native_wait_text.text.is_empty(): native_wait_text.text = "Required server content could not be loaded."
	elif phase == "resources":
		var progress: Variant = state.get("resourceProgress")
		if progress is Dictionary:
			var total := int(progress.get("total",0))
			var completed := int(progress.get("completed",0))
			var bytes := int(progress.get("downloadedBytes",0))
			var manifest: bool = progress.get("phase") == "server-manifest"
			native_sync_bar.indeterminate = manifest or total <= 0
			native_sync_bar.max_value = maxi(1,total)
			native_sync_bar.value = completed
			if manifest:
				native_wait_text.text = "Reading server content manifest…"
			elif total > 0:
				var activity := "Downloading server content" if bytes > 0 else "Checking cached server content"
				native_wait_text.text = "%s\n%d / %d resources" % [activity, completed, total]
				if bytes > 0: native_wait_text.text += " · %.1f MiB received" % (bytes / 1048576.0)
			else:
				native_wait_text.text = "Checking required server content…"
		else:
			native_sync_bar.indeterminate = true
			native_wait_text.text = "Checking required server content…"
	else:
		native_wait_text.text = "Connecting to server…"
	_place()

func enable_picker() -> void:
	if is_instance_valid(picker): return
	picker=preload("res://systems/native_character_picker.gd").new(); add_child(picker); picker.configure(self)
	panel.visibility_changed.connect(sync_native); sync_native()
func sync_native() -> void:
	if alloy:
		if selecting_character() and native_catalog != null: _refresh_chooser()
		return
	if native_frontend and panel.visible and str(state.get("phase","")) in ["connecting","resources","resources-unavailable"]:
		show_sync_wait(); return
	var selecting: bool=str(state.get("phase","")) in ["character-selection","character-rejected"] and not state.get("creating",false)
	if not is_instance_valid(picker) and native_frontend and selecting and (not is_instance_valid(native_chooser) or not native_chooser.art_announced and not native_chooser.art_ready()):
		show_native_wait(); return
	if is_instance_valid(native_wait) and native_wait.visible:
		native_wait.hide()
		panel.add_theme_stylebox_override("panel", fallback_style())
		panel.custom_minimum_size = Vector2(760,550)
		panel.size = panel.custom_minimum_size
	if is_instance_valid(picker):
		picker.sync()
		var detailed: bool=picker.visible and picker.details_page>=0 and is_instance_valid(native_chooser) and native_chooser.layout_ready
		window_column.visible=not picker.visible
		panel.add_theme_stylebox_override("panel",StyleBoxEmpty.new() if picker.visible else fallback_style())
		if is_instance_valid(native_chooser):
			native_chooser.automatic_selection={}; native_chooser.visible=detailed
			if detailed:
				native_chooser.sync(); native_chooser.automatic_selection={}
				if native_chooser.page_index!=picker.details_page: native_chooser.select_page(picker.details_page)
		if detailed: panel.custom_minimum_size=native_chooser.definition.size; panel.size=panel.custom_minimum_size
		_place(); settle_local_delete(); return
	if not is_instance_valid(native_chooser) or not native_chooser.layout_ready: window_column.show(); return
	var show_native: bool=str(state.get("phase","")) in ["character-selection","character-rejected"] and not state.get("creating",false)
	native_chooser.visible=show_native; window_column.visible=not show_native
	panel.add_theme_stylebox_override("panel",StyleBoxEmpty.new() if show_native else fallback_style())
	panel.custom_minimum_size=native_chooser.definition.size if show_native else Vector2(760,550); panel.size=panel.custom_minimum_size
	if show_native: native_chooser.sync()
	else: native_selection.clear()
	_place()
func configure_confirmation(painter,text,catalog,cache_path: String) -> void:
	if confirmation_catalog==catalog and is_instance_valid(confirmation): return
	if is_instance_valid(confirmation): confirmation.close(); confirmation.queue_free()
	confirmation_catalog=catalog; confirmation=preload("res://systems/native_confirmation.gd").new(); add_child(confirmation); confirmation.configure(painter,text,catalog,cache_path); confirmation.prepared.connect(sync_native); confirmation.artwork_ready.connect(sync_native); confirmation.answered.connect(confirm_delete)
func selected_local_row() -> Dictionary:
	for row in state.get("choices",[]):
		if row.key==state.get("selected"):
			var value: Dictionary=row.duplicate(true); value.isDM=local_catalog.values.get(row.key,{}).get("isDM",false); return value
	return {}
func delete_reason() -> String:
	if not can_select() or not native_selection.is_empty(): return "Select an available local character first."
	var visible_keys: Array=picker.row_keys if is_instance_valid(picker) else native_chooser.row_keys if is_instance_valid(native_chooser) else []
	if not visible_keys.has(state.get("selected")): return "Select a visible local character first."
	var reason:=preload("res://systems/native_data/local_character_mutation.gd").reason(selected_local_row(),local_catalog.roots)
	if not reason.is_empty(): return reason
	if is_instance_valid(confirmation) and not confirmation.failure.is_empty(): return "The original confirmation dialog is unavailable: "+confirmation.failure
	if alloy: return "" if is_instance_valid(confirmation) and native_catalog != null else "Preparing character selection."
	if not is_instance_valid(confirmation) or not confirmation.layout_ready: return "Preparing the original confirmation dialog."
	var cohort: Dictionary=confirmation.cohort_snapshot()
	if not cohort.failures.is_empty(): return "The original confirmation artwork is unavailable: "+str(cohort.failures[0])
	if not cohort.ready: return "Preparing the original confirmation artwork."
	return ""
func begin_delete() -> void:
	if not delete_reason().is_empty(): return
	delete_serial+=1; local_notice=""; var row:=selected_local_row().duplicate(true); var visible_keys: Array=picker.row_keys if is_instance_valid(picker) else native_chooser.row_keys
	delete_lease={"connection":connection,"key":str(row.key),"row":row,"requestId":delete_serial,"index":visible_keys.find(row.key)}
	if not confirmation.ask(0x2910,0x42,0x43,[connection,delete_serial,str(row.key),str(row.nativeFile.sha256)]): delete_lease={}
	sync_native()
func confirm_delete(result: int,capture: Array) -> void:
	if delete_lease.is_empty(): return
	var lease: Dictionary=delete_lease
	if capture!=[lease.connection,lease.requestId,lease.key,str(lease.row.nativeFile.sha256)] or connection!=int(lease.connection) or state.get("selected")!=lease.key or not state.get("canSelect",false) or not _chooser_active(): delete_lease={}; sync_native(); return
	if not preload("res://systems/native_data/local_character_mutation.gd").accepted(result): delete_lease={}; sync_native(); return
	var removed:=preload("res://systems/native_data/local_character_mutation.gd").remove(lease.row,local_catalog.roots)
	if not removed.success: local_notice=str(removed.error); delete_lease={}; sync_native(); return
	if removed.get("dismissInstalled",false): local_notice="Installed character hidden from this list; original game files were not deleted."
	post_delete_index=int(lease.index); delete_lease.refreshing=true
	_send({"kind":"lobby-local-refresh","key":lease.key,"sha256":str(lease.row.nativeFile.sha256),"requestId":int(lease.requestId),"dismissInstalled":bool(removed.get("dismissInstalled",false))})
func settle_local_delete() -> void:
	if not delete_lease.is_empty():
		var ack: Variant=state.get("localRefreshAck")
		if not ack is Dictionary or ack.get("connection")!=connection or ack.get("requestId")!=delete_lease.requestId or ack.get("key")!=delete_lease.key: return
		if ack.get("accepted",true)==false: local_notice=str(state.get("error","The local character list could not be refreshed.")); post_delete_index=-1
		delete_lease={}
		if post_delete_index<0:
			if is_instance_valid(picker): picker.sync()
			_refresh_chooser()
			return
	if post_delete_index<0 or not can_select() or not local_catalog.ready(): return
	var visible_keys: Array=picker.available_rows().map(func(row):return str(row.key)) if is_instance_valid(picker) else native_chooser.row_keys
	var index:=preload("res://systems/native_data/local_character_mutation.gd").next_selection(post_delete_index,visible_keys.size()); post_delete_index=-1
	if is_instance_valid(native_chooser): native_chooser.automatic_selection={}
	if index>=0:
		var notice:=local_notice; choose_native(str(visible_keys[index])); local_notice=notice
		if is_instance_valid(picker): picker.sync()
	elif is_instance_valid(picker): picker.sync()
func fallback_style() -> StyleBoxFlat:
	var style:=StyleBoxFlat.new(); style.bg_color=Color(0.025,0.035,0.04,0.98); style.border_color=Color(0.65,0.56,0.32); style.set_border_width_all(1); style.set_content_margin_all(18); return style
func choose_native(key: String,activate: bool=false) -> void:
	if not can_select() or not keys.has(key) or not _chooser_active(): return
	if alloy and not native_chooser.row_keys.has(key): return
	local_notice=""
	if not native_selection.is_empty() and native_selection.key==key:
		if activate: native_selection.activate=true
		return
	if activate and state.get("selected")==key and native_selection.is_empty(): _play(); return
	native_serial+=1; native_selection={"connection":connection,"key":key,"requestId":native_serial,"activate":activate}
	_send({"kind":"lobby-choose","key":key,"requestId":native_serial})
	_refresh_chooser()
	if is_instance_valid(picker): picker.sync()
func finish_native_selection() -> void:
	if native_selection.is_empty(): return
	if native_selection.connection!=connection or not _chooser_active() or not state.get("canSelect",false) or not keys.has(native_selection.key): native_selection.clear(); return
	var ack: Variant=state.get("selectionAck")
	if not ack is Dictionary or ack.get("requestId")!=native_selection.requestId: return
	var activate: bool=native_selection.activate and ack.get("key")==native_selection.key and state.get("selected")==native_selection.key
	native_selection.clear()
	_refresh_chooser()
	if is_instance_valid(picker): picker.sync()
	if activate: _play()
func close_native() -> void:
	if is_instance_valid(connect_status): connect_status.dismiss()
	delete_lease={}; post_delete_index=-1; local_notice=""
	if is_instance_valid(confirmation): confirmation.close(); confirmation.queue_free()
	confirmation=null; confirmation_catalog=null
	native_selection.clear()
	if is_instance_valid(native_preview): native_preview.observe(connection,null,null,false)
	if alloy:
		if is_instance_valid(native_chooser):
			native_chooser.dismiss()
			if native_catalog != null: native_chooser.bind_data(null, null, "")
		native_catalog = null
		native_base_only = true
		keys.clear()
		if is_instance_valid(native_wait): native_wait.hide()
		panel.hide()
		return
	if is_instance_valid(picker): picker.clear_source(not is_instance_valid(native_chooser))
	if is_instance_valid(native_chooser):
		native_chooser.close(); panel.remove_child(native_chooser); native_chooser.queue_free()
	native_chooser=null; native_catalog=null; native_base_only=false; window_column.show(); panel.add_theme_stylebox_override("panel",fallback_style()); panel.custom_minimum_size=Vector2(760,550)
	if is_instance_valid(native_wait): native_wait.hide()
func save_last_seen(actor: Dictionary) -> bool:
	if appearance_connection!=connection or appearance_identity.is_empty(): return false
	var saved: bool=appearance_cache.save_seen(appearance_identity,actor); appearance_identity=[]; appearance_connection=-1; return saved
func _exit_tree() -> void:
	close_native()
	if is_instance_valid(picker): picker.close()
	if is_instance_valid(local_catalog): local_catalog.close()
	if is_instance_valid(native_preview): native_preview.close()

func can_save() -> bool:
	return state.get("connected",false) and state.get("localAllowed",false) and str(state.get("phase","")) in ["playing","area-loading"]

func _auto() -> void:
	# Bounded integration tests use the same native UI requests as a player.
	if state.get("canJoin", false) and last_auto_join == -1:
		last_auto_join = connection
		_send({"kind": "lobby-join"})
	elif state.get("canSelect", false) and last_auto_choose != connection:
		var index := keys.find(preferred_auto_key)
		if index >= 0:
			last_auto_choose = connection
			_choose(index)
	elif state.get("canSelect", false) and state.get("selected") == preferred_auto_key and state.get("preview") != null and last_auto_play != connection:
		last_auto_play = connection
		_play()

func configure_preview(directory: String) -> void: native_preview.configure(directory)
func needs_local_metadata() -> bool: return state.get("choices",[]).any(func(row):return row.get("source")!="server" and row.get("nativeFile") is Dictionary)
func failure_text(text_owner=null) -> String:
	var rejection: Variant=state.get("characterRejection")
	if text_owner!=null and rejection is Dictionary and (rejection.get("strRef") is float or rejection.get("strRef") is int):
		var resolved: String=text_owner.raw(rejection)
		if not resolved.is_empty(): return resolved
	var result: String=str(state.get("error",""))
	if result.is_empty() and not alloy and is_instance_valid(confirmation):
		var cohort: Dictionary=confirmation.cohort_snapshot()
		if not cohort.failures.is_empty(): result="Original confirmation artwork unavailable: "+str(cohort.failures[0])
	return result
func can_select() -> bool:
	if not delete_lease.is_empty(): return false
	if not state.get("canSelect",false) or not local_catalog.ready(): return false
	if needs_local_metadata():
		if native_frontend and native_base_only: return false
		var source_text=picker.text if is_instance_valid(picker) and picker.catalog!=null else native_chooser.text_owner if is_instance_valid(native_chooser) else null
		if source_text==null or not source_text.tables.has("pregen"): return false
	return true
func catalog_choices(text) -> Array:
	var result: Array=[]
	for row in state.get("choices",[]):
		var item: Dictionary=row.duplicate(true)
		if row.get("source")!="server" and row.get("nativeFile") is Dictionary:
			if not local_catalog.ready() or not local_catalog.values.has(row.key): continue
			item.merge(local_catalog.values[row.key],true)
			item.pregenerated=preload("res://systems/native_data/local_character_metadata.gd").pregenerated(str(row.get("catalogStem","")),text.tables.get("pregen",{}))
			for field in ["firstName","lastName"]: item[field]=preload("res://systems/native_data/character_preview.gd").localized(item[field],int(text.base.language),0)
			item.label=text.name(item,-1)
			var ordinal: int=preload("res://systems/native_data/local_character_metadata.gd").ordinal(str(row.get("catalogStem",""))) if row.source!="vault" else 0
			if ordinal>0: item.label+=" ("+str(ordinal)+")"
		elif row.has("firstName") or row.has("lastName"):
			for field in ["firstName","lastName"]:
				if item.get(field) is Dictionary and item[field].has("entries"): item[field]=preload("res://systems/native_data/character_preview.gd").localized(item[field],int(text.base.language),0)
			item.label=text.name(item,-1)
		result.append(item)
	return result
func record_preview() -> Variant:
	var source: Variant=state.get("preview")
	return native_preview.value if source is Dictionary and source.get("format","")=="native-bic-file-v1" else source
func _preview(value: Variant) -> String:
	if not value is Dictionary:
		return "Select a character to inspect its server or local record.\n\nLocal-vault characters appear only when the server permits them."
	var first: Dictionary = value.get("firstName", {})
	var last: Dictionary = value.get("lastName", {})
	var lines: Array[String] = ["%s %s" % [first.get("text", ""), last.get("text", "")], "HP: %s / %s · XP: %s" % [Numbers.text(value.get("currentHitPoints"), "?"), Numbers.text(value.get("hitPoints"), "?"), Numbers.text(value.get("experience"), "?")]]
	for entry in value.get("classes", []):
		lines.append("Class %s · level %s" % [Numbers.text(entry.get("id"), "?"), Numbers.text(entry.get("level"), "?")])
	var abilities: Dictionary = value.get("abilities", {})
	for key in ["Str", "Dex", "Con", "Int", "Wis", "Cha"]:
		if abilities.has(key):
			lines.append("%s: %s" % [key, Numbers.text(abilities[key])])
	lines.append("Feats: %s · Known spells: %s" % [value.get("feats", []).size(), value.get("spells", []).size()])
	return "\n".join(lines)

func blocks_pointer(point: Vector2) -> bool:
	if is_instance_valid(connect_status) and connect_status.visible: return true
	if alloy and is_instance_valid(native_chooser) and native_chooser.visible: return true
	return (is_instance_valid(picker) and picker.visible) or (panel.visible and panel.get_global_rect().has_point(point))
