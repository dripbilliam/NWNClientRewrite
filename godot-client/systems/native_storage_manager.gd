extends Control

signal finished

const Data = preload("res://systems/native_storage/storage_data.gd")
const Inventory = Data.Inventory
const GeneralWork = Data.GeneralWork
var _store := Data.new()
var stock_general_work: GeneralWork:
	get: return _store.stock_general_work
	set(value): _store.stock_general_work = value
var job: RefCounted:
	get: return _store.job
var task_owner: Object:
	get: return _store.task_owner
var operation_message: String:
	get: return _store.operation_message
var task: int:
	get: return _store.task
var checked: Dictionary:
	get: return _store.checked
var pending_delete: Array:
	get: return _store.pending_delete
var operation: String:
	get: return _store.operation
var result: Dictionary:
	get: return _store.result
var changed: bool:
	get: return _store.changed
var panel: PanelContainer
var heading: Label
var modules: CheckBox
var servers: CheckBox
var sort: OptionButton
var table: Tree
var status: Label
var summary: Label
var close_button: Button
var delete_button: Button
var housekeeping_button: Button
var progress: ProgressBar
var confirmation: ConfirmationDialog

func configure(source: Dictionary, text, layout: String) -> void:
	_store.configure(source, text, layout)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	panel = PanelContainer.new()
	add_child(panel)
	var stack := VBoxContainer.new()
	panel.add_child(stack)
	heading = Label.new()
	heading.text = caption(112122, "NWSync Storage Manager")
	stack.add_child(heading)
	var toolbar := HBoxContainer.new()
	stack.add_child(toolbar)
	modules = CheckBox.new()
	modules.text = caption(112133, "Modules")
	toolbar.add_child(modules)
	servers = CheckBox.new()
	servers.text = caption(112134, "Servers")
	toolbar.add_child(servers)
	sort = OptionButton.new()
	for choice in Inventory.SORT_CHOICES:
		sort.add_item(caption(choice[1], choice[2]), choice[0])
	toolbar.add_child(sort)
	table = Tree.new()
	table.columns = 4
	table.column_titles_visible = true
	table.hide_root = true
	table.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table.set_column_title(0, caption(112124,"Name/Manifest"))
	table.set_column_title(1, caption(112125,"Origin"))
	table.set_column_title(2, caption(112126,"Last Played"))
	table.set_column_title(3, caption(112127,"Unique Data"))
	table.set_column_expand_ratio(0, 2)
	table.set_column_expand_ratio(1, 2)
	stack.add_child(table)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(status)
	summary = Label.new()
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(summary)
	progress = ProgressBar.new()
	progress.hide()
	stack.add_child(progress)
	var controls := HBoxContainer.new()
	stack.add_child(controls)
	delete_button = Button.new()
	delete_button.text = caption(112130,"Delete selected")
	delete_button.disabled = true
	controls.add_child(delete_button)
	housekeeping_button = Button.new()
	housekeeping_button.text = caption(112141,"Housekeeping")
	housekeeping_button.disabled = true
	controls.add_child(housekeeping_button)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	controls.add_child(spacer)
	close_button = Button.new()
	close_button.text = caption(71,"Close")
	controls.add_child(close_button)
	confirmation = ConfirmationDialog.new()
	confirmation.title = caption(112131,"Delete all selected manifests")
	confirmation.get_ok_button().text = caption(66,"OK")
	confirmation.get_cancel_button().text = caption(67,"Cancel")
	add_child(confirmation)
	confirmation.confirmed.connect(confirm_delete)
	confirmation.canceled.connect(func(): pending_delete.clear())
	delete_button.pressed.connect(request_delete)
	housekeeping_button.pressed.connect(func(): start_maintenance("housekeeping",[]))
	table.item_edited.connect(update_selection)
	close_button.pressed.connect(finish)
	modules.toggled.connect(func(_enabled): change_query())
	servers.toggled.connect(func(_enabled): change_query())
	sort.item_selected.connect(func(_index): change_query())
	_apply_settings()
	get_viewport().size_changed.connect(place)
	set_process(false)
	hide()

func caption(id: int, fallback: String) -> String:
	return _store.caption(id, fallback)

func load_settings() -> void:
	_store.load_settings()
	_apply_settings()

func _apply_settings() -> void:
	modules.set_pressed_no_signal(_store.modules)
	servers.set_pressed_no_signal(_store.servers)
	sort.select(_store.sort)

func save_settings() -> void:
	_store.save_settings()

func place() -> void:
	panel.size = Vector2(760,430).min((size - Vector2(12,12)).max(Vector2.ZERO))
	panel.position = (size - panel.size) * 0.5

func show_storage() -> void:
	place()
	show()
	refresh()
	sort.grab_focus()

func change_query() -> void:
	_store.query(modules.button_pressed, servers.button_pressed, sort.selected)
	refresh_table()
	refresh()

func refresh() -> void:
	_store.refresh()
	if result.is_empty(): status.text = _store.status([])
	update_controls()
	set_process(task >= 0)

func _process(_delta: float) -> void:
	if task < 0: return
	if not _store.poll():
		if operation == "housekeeping": progress.value = _store.progress()
		return
	progress.hide()
	if visible: refresh_table()
	set_process(task >= 0)

func refresh_table() -> void:
	if result.is_empty(): return
	table.clear()
	var parent := table.create_item()
	var rows := _store.visible_rows()
	var now := int(Time.get_unix_time_from_system())
	for row in rows:
		var item := table.create_item(parent)
		var store := "Installed cache" if row.store == "stock" else "Client cache"
		if row.store == "client":
			item.set_cell_mode(0,TreeItem.CELL_MODE_CHECK)
			item.set_editable(0,true)
			item.set_checked(0,checked.has(row.hash))
		item.set_text(0,row.name)
		item.set_tooltip_text(0,store + "\n" + row.hash)
		item.set_text(1,row.origin if not row.origin.is_empty() else "—")
		item.set_tooltip_text(1,store)
		item.set_text(2, _store.played_caption(row, now))
		if not row.played_known:
			item.set_tooltip_text(2,"Last played is unavailable for this download.")
		item.set_text(3,bytes_caption(row.unique_bytes))
		item.set_metadata(0,{"hash":row.hash,"store":row.store})
	table.visible = not rows.is_empty()
	status.text = _store.status(rows)
	status.visible = not status.text.is_empty()
	summary.text = _store.summary()
	update_controls()

func update_selection() -> void:
	var row := table.get_edited()
	if row == null or table.get_edited_column() != 0: return
	var identity: Dictionary = row.get_metadata(0)
	_store.set_checked(identity, row.is_checked(0))
	update_controls()

func update_controls() -> void:
	var working := not operation.is_empty()
	delete_button.disabled = not _store.can_delete()
	housekeeping_button.disabled = not _store.can_clean()
	close_button.disabled = operation == "delete"
	close_button.text = _store.close_caption()
	modules.disabled = working
	servers.disabled = working
	sort.disabled = working

func request_delete() -> void:
	if delete_button.disabled: return
	_store.request_delete()
	if pending_delete.is_empty(): return
	confirmation.dialog_text = _store.confirmation()
	confirmation.popup_centered(Vector2i(420,0))

func confirm_delete() -> void:
	if pending_delete.is_empty(): return
	_store.confirm_delete()
	_maintenance_controls()

func start_maintenance(action: String, hashes: Array) -> void:
	_store.start_maintenance(action, hashes)
	_maintenance_controls()

func _maintenance_controls() -> void:
	status.text = _store.status(_store.visible_rows())
	status.visible = true
	progress.value = 0.0
	progress.visible = operation == "housekeeping"
	update_controls()
	set_process(task >= 0)

func bytes_caption(bytes: int) -> String:
	return _store.bytes_caption(bytes)

func elapsed(seconds: int) -> String:
	return _store.elapsed(seconds)

func dismiss() -> void:
	if is_instance_valid(confirmation):
		confirmation.hide()
		pending_delete.clear()
	save_settings()
	hide()

func finish() -> void:
	if is_instance_valid(confirmation) and confirmation.visible:
		confirmation.hide()
		pending_delete.clear()
		return
	if not operation.is_empty():
		if operation == "housekeeping": _store.job.abort()
		return
	dismiss()
	finished.emit()

func close() -> void:
	dismiss()
	_store.close()
	set_process(false)

func _exit_tree() -> void: close()
